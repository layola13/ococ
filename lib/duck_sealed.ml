(* Phase 197: sealed (encrypted) duck files for the
   daemon.  Byte-compatible with the standalone
   prototype's DUCKDB8 envelope (duck-standalone
   ENCRYPTION.md / sealed.ml): magic, mode byte,
   PBKDF2 iteration count, salt, verifier (AES-256-GCM
   of a known constant, so a wrong factor is refused
   before any data frame is touched), then one record
   per original frame -- flags (compressed / encrypted
   / segment), original length, stored length, and
   nonce+tag when encrypted.  Segment frames are
   zlib-1 compressed first, then encrypted
   (compress-then-encrypt); a frame that does not
   shrink is stored raw; journal frames are never
   compressed but are encrypted.  Unsealing
   reconstructs the plaintext DUCKDB bytes exactly,
   and a plaintext file unseals as itself (old files
   keep reading).

   Modes compose as in the prototype: [machine]
   (machine code), [user-key] (passphrase),
   [machine+user-key] (both factors derive the key,
   either missing/wrong fails), [none] (envelope
   without encryption).  There is no embedded key
   anywhere in this build: every factor is supplied
   by the operator through the environment or a key
   file (see [config_of_env]), never argv -- argv is
   world-readable in /proc/<pid>/cmdline, the
   environment only to the same user / root in
   /proc/<pid>/environ, and a 0600 key file to
   whoever can read that file.

   Error semantics follow sqlite/SQLCipher: wrong
   passphrase, foreign machine code, missing factor,
   mode mismatch and tampering are indistinguishable
   -- all classified [corrupt] with the one message
   [key_error_message].  Configuration mistakes that
   reveal nothing about the file (unknown mode name,
   unreadable key file, sealing a new file in a
   user-key mode with no key supplied) are [other].

   Crypto and compression go through libcrypto /
   libz C stubs in duck_stubs.c; no algorithm is
   implemented here.

   Phase 201: incremental journal encryption.  A
   sealed file is the envelope header + base records
   (exactly the phase 197 whole-seal content) +
   append-only journal frames (flag bit 3).  A daemon
   commit whose work-file change is a pure append
   (the common Duck_db journal save) appends ONE
   journal frame -- flags, payload length, stored
   length, sequence number, plaintext base length,
   then nonce+tag when encrypted, then the stored
   payload [MD5(delta) || seq || base_len || delta]
   (zlib-1 first when that shrinks, then AES-256-GCM
   under the session key with a fresh nonce; the
   inner seq/base_len copy means GCM authenticates
   them, the outer copy lets a torn tail be told
   from tampering before decrypting) -- and fsyncs
   before the ack, so commit IO is O(delta), not
   O(file size).  Opening verifies the key against
   the verifier first, then replays journal frames
   in sequence onto the base plaintext; sequence,
   base-length, MD5 or GCM mismatch on a complete
   frame is the unified refusal.  A torn trailing
   journal frame (incomplete header/payload with a
   well-formed header: crash mid-append, hence never
   acked -- the ack follows the fsync of the whole
   frame) is discarded on read and truncated by the
   daemon at open/reload before serving, mirroring
   the plaintext DUCKDB journal torn tail; truncating
   into the base records is the unified refusal.
   Honest bound, same as any WAL: cutting the file
   exactly at a journal-frame boundary (or mid-frame,
   which is indistinguishable from a crash) rolls
   back to the last complete frame, and replacing
   the whole file with an older copy is undetectable
   without an external anchor.  Compaction: when the
   journal already holds >= 1024 frames or >= 8 MiB
   (the plaintext journal defaults), when a single
   delta exceeds 8 MiB, or when the work file changed
   non-append-only (snapshot rewrite: inode change
   or shrink), the commit whole-reseals with a fresh
   salt (atomic rename) and the journal resets to
   zero.  Base-only DUCKDB8 files (phase 197 /
   prototype) read unchanged and gain journal frames
   on their first append commit.  The derived key is
   cached in the daemon session's memory only (same
   sensitivity as the passphrase it already holds);
   it never reaches argv, the log, or disk.

   Phase 212: sealed attached databases.  Every mount
   gets its own session (work file, journal state,
   derived key) through [attach_mount] below; the
   factor source follows main (see [factors]), flush
   and cleanup ride the Duck_db attachment hooks, so
   commit / save-before-ack / save_schema / detach seal
   the mount exactly as main seals, reload re-attaches
   from the acked sealed file, and detach / reload /
   shutdown drop the private work dir.  Rollback and
   disconnect never touch the sealed file: uncommitted
   mount writes live only in the attached db value
   until a flush, and save_schema refuses
   mid-transaction (phase 209), so there is no path
   that lands an uncommitted write or a plaintext copy
   beside the sealed mount. *)

module D = Duck_db

external zlib_compress : string -> string option
  = "ocaml_duck_zlib_compress"

external zlib_uncompress : string -> int -> string option
  = "ocaml_duck_zlib_uncompress"

external random_bytes : int -> string option
  = "ocaml_duck_random_bytes"

external pbkdf2 : string -> string -> int -> string option
  = "ocaml_duck_pbkdf2"

external aes_encrypt :
  string -> string -> string -> (string * string) option
  = "ocaml_duck_aes_gcm_encrypt"

external aes_decrypt :
  string -> string -> string -> string -> string option
  = "ocaml_duck_aes_gcm_decrypt"

(* Phase 220: incremental MD5 (the terminator checksum)
   so streaming seal/unseal never copies the plaintext
   for [Digest.string].  [None] when libcrypto is
   unavailable; callers fall back to the whole-buffer
   path, which needs no stub. *)
type md5_ctx

external md5_init : unit -> md5_ctx option
  = "ocaml_duck_md5_init"

external md5_update : md5_ctx -> string -> bool
  = "ocaml_duck_md5_update"

external md5_final : md5_ctx -> string option
  = "ocaml_duck_md5_final"

type mode = None_mode | Machine | User_key | Machine_user_key

let mode_to_string = function
  | None_mode -> "none"
  | Machine -> "machine"
  | User_key -> "user-key"
  | Machine_user_key -> "machine+user-key"

let mode_of_string = function
  | "none" -> Some None_mode
  | "machine" -> Some Machine
  | "user-key" -> Some User_key
  | "machine+user-key" -> Some Machine_user_key
  | _ -> None

let mode_byte = function
  | None_mode -> 0
  | Machine -> 1
  | User_key -> 2
  | Machine_user_key -> 3

let mode_of_byte b =
  match b land 3 with
  | 0 -> Some None_mode
  | 1 -> Some Machine
  | 2 -> Some User_key
  | _ -> Some Machine_user_key

(* Phase 217: mode-byte bit 2 marks a base-section
   completeness terminator (see [seal_bytes_internal]).
   A pre-217 reader rejects the unknown mode byte with
   the unified refusal instead of silently returning a
   partial plaintext. *)
let terminator_flag = 4
let terminator_magic = "DUCKDB8-END"

let magic8 = "DUCKDB8\n"
let verifier_plain = "DUCKDB8-VERIFY-OK"
let default_iters = 120_000
let max_iters = 2_000_000

(* Phase 201 journal frames: flag bit 3 marks a
   journal frame (bits 0/1/2 keep their base-record
   meaning: compressed / encrypted / segment, segment
   never set on a journal frame). *)
let journal_flag = 8
let default_journal_max_frames = 1024
let default_journal_max_bytes = 8 * 1024 * 1024
let max_journal_delta_bytes = 8 * 1024 * 1024
(* payload prefix: MD5(delta) 16 + seq u32 + base_len u64 *)
let journal_payload_prefix = 28
let journal_header_len = 21

(* The one refusal for every factor/tamper failure. *)
let key_error_message =
  "file is not a database (incorrect key, passphrase, or \
   machine binding)"

let key_error = Error (D.classified D.Corrupt_file key_error_message)
let other message = Error (D.classified D.Other_error message)

let is_sealed_bytes data =
  String.length data >= 8 && String.sub data 0 8 = magic8

let read_file path = D.read_file_regular path

let machine_code () =
  match Sys.getenv_opt "DUCK_MACHINE_ID" with
  | Some s when s <> "" -> s
  | _ ->
      let try_read p =
        try
          let s = String.trim (read_file p) in
          if s = "" then None else Some s
        with _ -> None
      in
      (match try_read "/etc/machine-id" with
       | Some s -> s
       | None -> (
           match try_read "/var/lib/dbus/machine-id" with
           | Some s -> s
           | None -> Unix.gethostname ()))

(* Factor material, domain-separated per mode exactly
   as the prototype, so machine+user-key is not
   equivalent to either factor alone and prototype
   files open here (and vice versa).  [None] when a
   factor the mode needs was not supplied. *)
let derive_key mode ~passphrase ~machine_id ~salt ~iters =
  let material =
    match mode with
    | None_mode -> None
    | Machine -> (
        match machine_id with
        | Some m -> Some ("duck-machine\000" ^ m)
        | None -> None)
    | User_key -> (
        match passphrase with
        | Some p -> Some ("duck-user-key\000" ^ p)
        | None -> None)
    | Machine_user_key -> (
        match (machine_id, passphrase) with
        | Some m, Some p ->
            Some ("duck-machine+user-key\000" ^ m ^ "\000" ^ p)
        | _ -> None)
  in
  match material with
  | None -> None
  | Some material -> pbkdf2 material salt iters

let put_u32 buf n =
  Buffer.add_char buf (Char.chr ((n lsr 24) land 0xff));
  Buffer.add_char buf (Char.chr ((n lsr 16) land 0xff));
  Buffer.add_char buf (Char.chr ((n lsr 8) land 0xff));
  Buffer.add_char buf (Char.chr (n land 0xff))

let get_u32 data pos =
  (Char.code data.[pos] lsl 24)
  lor (Char.code data.[pos + 1] lsl 16)
  lor (Char.code data.[pos + 2] lsl 8)
  lor Char.code data.[pos + 3]

let put_u64 buf n =
  put_u32 buf (n lsr 32);
  put_u32 buf (n land 0xffffffff)

(* Phase 305: bound the high word like Duck_db.get_u64
   -- an unbounded shift wraps in OCaml's 63-bit int
   and could alias a small plain/base length.  Every
   caller equality-checks the result against a real
   length, so -1 refuses. *)
let get_u64 data pos =
  let hi = get_u32 data pos in
  if hi > 0x1fffff then -1
  else (hi lsl 32) lor get_u32 data (pos + 4)

type header = {
  h_mode : mode;
  h_iters : int;
  h_salt : string;
  h_verifier : (string * string * string) option;
  h_header_len : int;
  h_terminator : bool;
}

let parse_header data =
  if not (is_sealed_bytes data) then key_error
  else if String.length data < 61 then key_error
  else
    if Char.code data.[8] land lnot 7 <> 0 then key_error
    else
      let mode =
        match mode_of_byte (Char.code data.[8]) with
        | Some m -> m
        | None -> assert false
      in
        let iters = get_u32 data 9 in
        let vlen = get_u32 data 57 in
        if
          vlen < 0 || vlen > 4096
          || String.length data < 61 + vlen
          || (mode <> None_mode
              && (iters <= 0 || iters > max_iters))
        then key_error
        else
          Ok
            { h_mode = mode;
              h_iters = iters;
              h_salt = String.sub data 13 16;
              h_verifier =
                (if vlen = 0 then None
                 else
                   Some
                     ( String.sub data 29 12,
                       String.sub data 41 16,
                       String.sub data 61 vlen ));
              h_header_len = 61 + vlen;
              h_terminator =
                Char.code data.[8] land terminator_flag <> 0 }

let verify_key hdr ~passphrase ~machine_id =
  match (hdr.h_mode, hdr.h_verifier) with
  | None_mode, _ -> Ok None
  | _, None -> key_error
  | mode, Some (nonce, tag, ct) -> (
      match
        derive_key mode ~passphrase ~machine_id ~salt:hdr.h_salt
          ~iters:hdr.h_iters
      with
      | None -> key_error
      | Some key -> (
          match aes_decrypt key nonce ct tag with
          | Some pt when pt = verifier_plain -> Ok (Some key)
          | _ -> key_error))

(* Split a plaintext duck file into (magic, frame
   units, torn tail).  A unit is length+payload+
   trailer exactly as stored, so reconstruction is
   byte-identical; a journal tail past the last
   complete frame rides as a final raw unit. *)
let split_frames data =
  if String.length data < 8 || String.sub data 0 6 <> "DUCKDB"
  then other "not a duck database file"
  else
    let magic = String.sub data 0 8 in
    let trailer = if magic = "DUCKDB3\n" then 16 else 8 in
    let units = ref [] in
    let pos = ref 8 in
    let n = String.length data in
    let ok = ref true in
    while !ok && !pos + 4 <= n do
      let len = get_u32 data !pos in
      if len < 0 || !pos + 4 + len + trailer > n then ok := false
      else begin
        units := String.sub data !pos (4 + len + trailer) :: !units;
        pos := !pos + 4 + len + trailer
      end
    done;
    let tail =
      if !pos < n then Some (String.sub data !pos (n - !pos))
      else None
    in
    Ok (magic, List.rev !units, tail)

let is_segment_unit unit =
  String.length unit > 4
  &&
  match unit.[4] with
  | 'T' | 'S' | 'W' | 'X' | 'Y' | 'V' -> true
  | _ -> false

(* Whole-seal [plain] as envelope + base records (no
   journal frames); also returns the derived key,
   salt and iteration count so a daemon session can
   encrypt journal frames under the same key and
   preserve [iters] across compactions. *)
let seal_bytes_internal ~mode ~passphrase ~machine_id
    ?(iters = default_iters) plain =
  if is_sealed_bytes plain then
    other "file is already sealed (DUCKDB8)"
  else
    match split_frames plain with
    | Error _ as e -> e
    | Ok (magic, units, tail) -> (
        let iters = if mode = None_mode then 0 else iters in
        match random_bytes 16 with
        | None ->
            other
              "sealed mode unavailable: crypto library \
               (libcrypto/libz) not usable on this platform"
        | Some salt -> (
            let key =
              if mode = None_mode then Ok None
              else
                match
                  derive_key mode ~passphrase ~machine_id ~salt
                    ~iters
                with
                | Some k -> Ok (Some k)
                | None ->
                    other
                      (Printf.sprintf
                         "sealed mode %s needs %s (set \
                          OPENCODE_DUCK_KEY or \
                          OPENCODE_DUCK_KEY_FILE; never argv)"
                         (mode_to_string mode)
                         (match mode with
                          | User_key -> "a user key"
                          | Machine -> "a machine code"
                          | Machine_user_key ->
                              "a machine code and a user key"
                          | None_mode -> "nothing"))
            in
            match key with
            | Error _ as e -> e
            | Ok key -> (
                let buf =
                  Buffer.create (String.length plain + 1024)
                in
                Buffer.add_string buf magic8;
                Buffer.add_char buf
                  (Char.chr (mode_byte mode lor terminator_flag));
                put_u32 buf iters;
                Buffer.add_string buf salt;
                let header_ok =
                  match key with
                  | None ->
                      Buffer.add_string buf (String.make 12 '\000');
                      Buffer.add_string buf (String.make 16 '\000');
                      put_u32 buf 0;
                      true
                  | Some k -> (
                      match random_bytes 12 with
                      | None -> false
                      | Some nonce -> (
                          match aes_encrypt k nonce verifier_plain with
                          | None -> false
                          | Some (ct, tag) ->
                              Buffer.add_string buf nonce;
                              Buffer.add_string buf tag;
                              put_u32 buf (String.length ct);
                              Buffer.add_string buf ct;
                              true))
                in
                if not header_ok then
                  other "sealed mode: verifier encryption failed"
                else
                  let failed = ref false in
                  (* Phase 220: a base record is one chunk
                     of at most 64 KiB of plaintext, not
                     one whole duck frame.  Readers
                     concatenate base records, so splitting
                     a large unit is format-compatible both
                     ways, and streaming unseal peak stops
                     scaling with the largest segment frame. *)
                  let rec emit unit =
                    if String.length unit > 65536 then begin
                      emit_seg (is_segment_unit unit)
                        (String.sub unit 0 65536);
                      emit_seg (is_segment_unit unit)
                        (String.sub unit 65536
                           (String.length unit - 65536))
                    end
                    else emit_seg (is_segment_unit unit) unit
                  and emit_seg segment unit =
                    if String.length unit > 65536 then begin
                      emit_seg segment
                        (String.sub unit 0 65536);
                      emit_seg segment
                        (String.sub unit 65536
                           (String.length unit - 65536))
                    end
                    else if not !failed then begin
                      let body, compressed =
                        if segment then
                          match zlib_compress unit with
                          | Some c
                            when String.length c
                                 < String.length unit ->
                              (c, true)
                          | _ -> (unit, false)
                        else (unit, false)
                      in
                      let flags =
                        (if compressed then 1 else 0)
                        lor (if key <> None then 2 else 0)
                        lor (if segment then 4 else 0)
                      in
                      Buffer.add_char buf (Char.chr flags);
                      put_u32 buf (String.length unit);
                      match key with
                      | None ->
                          put_u32 buf (String.length body);
                          Buffer.add_string buf body
                      | Some k -> (
                          match random_bytes 12 with
                          | None -> failed := true
                          | Some nonce -> (
                              match aes_encrypt k nonce body with
                              | None -> failed := true
                              | Some (ct, tag) ->
                                  put_u32 buf (String.length ct);
                                  Buffer.add_string buf nonce;
                                  Buffer.add_string buf tag;
                                  Buffer.add_string buf ct))
                    end
                  in
                  emit magic;
                  List.iter emit units;
                  (match tail with
                   | Some t -> emit t
                   | None -> ());
                  (* phase 217 completeness terminator: the
                     final base record carries the plaintext
                     length and digest, so a base section
                     truncated exactly at a record boundary
                     (media loss past the atomic rename)
                     refuses instead of unsealing to a
                     partial plaintext.  Pre-217 files carry
                     no terminator and still read; their
                     record-boundary truncation bound is the
                     inner duck load's refusal. *)
                  let term = Buffer.create 35 in
                  Buffer.add_string term terminator_magic;
                  put_u64 term (String.length plain);
                  Buffer.add_string term (Digest.string plain);
                  emit (Buffer.contents term);
                  if !failed then
                    other "sealed mode: frame encryption failed"
                  else Ok (Buffer.contents buf, key, salt, iters))))

let seal_bytes ~mode ~passphrase ~machine_id ?iters plain =
  match
    seal_bytes_internal ~mode ~passphrase ~machine_id ?iters
      plain
  with
  | Ok (sealed, _, _, _) -> Ok sealed
  | Error _ as e -> e

type journal_meta = {
  jm_base_bytes : int; (* envelope + base records *)
  jm_journal_frames : int;
  jm_journal_bytes : int; (* complete journal frames *)
  jm_torn_bytes : int; (* discarded torn tail *)
  jm_plain_bytes : int;
}

let empty_meta plain_len =
  { jm_base_bytes = plain_len; jm_journal_frames = 0;
    jm_journal_bytes = 0; jm_torn_bytes = 0;
    jm_plain_bytes = plain_len }

(* Unseal to (plaintext, journal meta, derived key,
   header).  Base records reconstruct the base
   plaintext; journal frames then append their delta
   in sequence.  A torn trailing journal frame is
   discarded (see the phase 201 header note); every
   other structural or cryptographic failure is the
   unified key error. *)
let unseal_full ~passphrase ~machine_id data =
  if not (is_sealed_bytes data) then
    Ok (data, empty_meta (String.length data), None, None)
  else
    match parse_header data with
    | Error _ as e -> e
    | Ok hdr -> (
        match verify_key hdr ~passphrase ~machine_id with
        | Error _ as e -> e
        | Ok key ->
            let buf = Buffer.create (String.length data) in
            (* Phase 220: terminator digest fed
               incrementally as base units land, instead
               of copying the whole plaintext buffer for
               [Digest.string] at resolve time.  [None]
               (no libcrypto) keeps the copying check. *)
            let md5 = md5_init () in
            let append_base unit =
              Buffer.add_string buf unit;
              match md5 with
              | Some ctx -> ignore (md5_update ctx unit)
              | None -> ()
            in
            let pos = ref hdr.h_header_len in
            let n = String.length data in
            let err = ref false in
            let torn = ref 0 in
            let journal_start = ref None in
            let journal_frames = ref 0 in
            let expected_seq = ref 1 in
            (* phase 217: hold the latest base record back
               one step; at the journal start or EOF it is
               either the completeness terminator (flagged
               files: validate and drop) or ordinary
               plaintext (pre-217 files: append) *)
            let pending_base = ref None in
            (* Phase 220: idempotent -- a torn FIRST journal
               frame leaves journal_frames = 0, and the EOF
               resolve below used to run a second time and
               refuse a recoverable file. *)
            let resolved = ref false in
            let resolve_pending () =
              if !resolved then ()
              else begin
                resolved := true;
                match !pending_base with
              | None -> if hdr.h_terminator then err := true
              | Some unit ->
                  pending_base := None;
                  if hdr.h_terminator then begin
                    let digest_ok =
                      match md5 with
                      | Some ctx -> (
                          match md5_final ctx with
                          | Some d ->
                              String.length unit = 35
                              && String.sub unit 19 16 = d
                          | None -> false)
                      | None ->
                          String.length unit = 35
                          && String.sub unit 19 16
                             = Digest.string
                                 (Buffer.contents buf)
                    in
                    if
                      String.length unit <> 35
                      || String.sub unit 0 11 <> terminator_magic
                      || get_u64 unit 11 <> Buffer.length buf
                      || not digest_ok
                    then err := true
                  end
                  else append_base unit
              end
            in
            while (not !err) && !torn = 0 && !pos < n do
              let flags = Char.code data.[!pos] in
              let encrypted = flags land 2 <> 0 in
              let compressed = flags land 1 <> 0 in
              if flags land lnot 15 <> 0
                 || encrypted <> (key <> None)
              then err := true
              else if flags land journal_flag <> 0 then begin
                if !journal_start = None && !journal_frames = 0
                then resolve_pending ();
                (* journal frame *)
                if flags land 4 <> 0 then err := true
                else if n - !pos < journal_header_len then
                  torn := n - !pos
                else begin
                  let orig_len = get_u32 data (!pos + 1) in
                  let stored_len = get_u32 data (!pos + 5) in
                  let seq = get_u32 data (!pos + 9) in
                  let base_len = get_u64 data (!pos + 13) in
                  (* a torn prefix of a well-formed frame
                     carries a well-formed header; a bad
                     header is tampering, not a crash *)
                  if
                    orig_len < journal_payload_prefix
                    || stored_len < 0 || seq <> !expected_seq
                    || base_len <> Buffer.length buf
                  then err := true
                  else begin
                    let header_len =
                      journal_header_len
                      + if encrypted then 28 else 0
                    in
                    if n - !pos < header_len + stored_len then
                      torn := n - !pos
                    else begin
                      if !journal_start = None then
                        journal_start := Some !pos;
                      let payload_pos = !pos + header_len in
                      let stored =
                        String.sub data payload_pos stored_len
                      in
                      let body =
                        if encrypted then
                          match key with
                          | Some k ->
                              aes_decrypt k
                                (String.sub data
                                   (!pos + journal_header_len)
                                   12)
                                stored
                                (String.sub data
                                   (!pos + journal_header_len
                                   + 12)
                                   16)
                          | None -> None
                        else Some stored
                      in
                      (match body with
                       | None -> err := true
                       | Some body -> (
                           let payload =
                             if compressed then
                               zlib_uncompress body orig_len
                             else if
                               String.length body = orig_len
                             then Some body
                             else None
                           in
                           match payload with
                           | Some payload
                             when String.length payload
                                  = orig_len ->
                               let delta =
                                 String.sub payload
                                   journal_payload_prefix
                                   (orig_len
                                   - journal_payload_prefix)
                               in
                               if
                                 String.sub payload 0 16
                                 <> Digest.string delta
                                 || get_u32 payload 16 <> seq
                                 || get_u64 payload 20
                                    <> base_len
                               then err := true
                               else begin
                                 Buffer.add_string buf delta;
                                 incr journal_frames;
                                 incr expected_seq;
                                 pos :=
                                   payload_pos + stored_len
                               end
                           | _ -> err := true))
                    end
                  end
                end
              end
              else if !journal_start <> None then
                (* base record after journal frames *)
                err := true
              else if !pos + 9 > n then err := true
              else begin
                let orig_len = get_u32 data (!pos + 1) in
                let stored_len = get_u32 data (!pos + 5) in
                pos := !pos + 9;
                if orig_len < 0 || stored_len < 0 then
                  err := true
                else begin
                  let nonce_tag =
                    if encrypted then begin
                      if !pos + 28 > n then None
                      else
                        let nonce = String.sub data !pos 12 in
                        let tag =
                          String.sub data (!pos + 12) 16
                        in
                        pos := !pos + 28;
                        Some (nonce, tag)
                    end
                    else None
                  in
                  if encrypted && nonce_tag = None then
                    err := true
                  else if !pos + stored_len > n then
                    err := true
                  else begin
                    let stored =
                      String.sub data !pos stored_len
                    in
                    pos := !pos + stored_len;
                    let body =
                      match (key, nonce_tag) with
                      | Some k, Some (nonce, tag) ->
                          aes_decrypt k nonce stored tag
                      | None, None -> Some stored
                      | _ -> None
                    in
                    match body with
                    | None -> err := true
                    | Some body -> (
                        let unit =
                          if compressed then
                            zlib_uncompress body orig_len
                          else if
                            String.length body = orig_len
                          then Some body
                          else None
                        in
                        match unit with
                        | Some u -> (
                            match !pending_base with
                            | Some prev ->
                                append_base prev;
                                pending_base := Some u
                            | None -> pending_base := Some u)
                        | None -> err := true)
                  end
                end
              end
            done;
            if not !err && !journal_frames = 0 then
              resolve_pending ();
            if !err then key_error
            else
              let base_bytes =
                match !journal_start with
                | Some start -> start
                | None -> n - !torn
              in
              Ok
                ( Buffer.contents buf,
                  { jm_base_bytes = base_bytes;
                    jm_journal_frames = !journal_frames;
                    jm_journal_bytes =
                      n - !torn - base_bytes;
                    jm_torn_bytes = !torn;
                    jm_plain_bytes = Buffer.length buf },
                  key, Some hdr ))

let unseal_bytes_meta ~passphrase ~machine_id data =
  match unseal_full ~passphrase ~machine_id data with
  | Ok (plain, meta, _, _) -> Ok (plain, meta)
  | Error _ as e -> e

let unseal_bytes ~passphrase ~machine_id data =
  match unseal_bytes_meta ~passphrase ~machine_id data with
  | Ok (plain, _) -> Ok plain
  | Error _ as e -> e

type info = {
  info_mode : mode option; (* None = plaintext file *)
  info_iters : int;
  info_frames : int; (* base records *)
  info_compressed : int;
  info_bytes : int;
  info_journal_frames : int;
  info_journal_bytes : int;
  info_torn_bytes : int;
}

(* Structural scan without factors: counts base and
   journal frames and validates the journal sequence /
   base-length chain (outer header fields); a torn
   trailing journal frame is reported, not an error.
   Cryptographic validity needs the factors and is
   [unseal_bytes]'s job. *)
let info_bytes data =
  if not (is_sealed_bytes data) then
    Ok
      { info_mode = None; info_iters = 0; info_frames = 0;
        info_compressed = 0;
        info_bytes = String.length data;
        info_journal_frames = 0; info_journal_bytes = 0;
        info_torn_bytes = 0 }
  else
    match parse_header data with
    | Error _ as e -> e
    | Ok hdr ->
        let pos = ref hdr.h_header_len in
        let n = String.length data in
        let frames = ref 0 and comp = ref 0 in
        let bad = ref false and torn = ref 0 in
        let journal_start = ref None in
        let journal_frames = ref 0 in
        let expected_seq = ref 1 in
        let plain_len = ref 0 in
        let last_base_orig_len = ref 0 in
        let terminator_adjusted = ref false in
        let adjust_terminator () =
          if hdr.h_terminator && not !terminator_adjusted then begin
            terminator_adjusted := true;
            if !frames = 0 then bad := true
            else begin
              decr frames;
              plain_len := !plain_len - !last_base_orig_len
            end
          end
        in
        while (not !bad) && !torn = 0 && !pos < n do
          let flags = Char.code data.[!pos] in
          let encrypted = flags land 2 <> 0 in
          if
            flags land lnot 15 <> 0
            || encrypted <> (hdr.h_mode <> None_mode)
          then bad := true
          else if flags land journal_flag <> 0 then begin
            adjust_terminator ();
            if flags land 4 <> 0 then bad := true
            else if n - !pos < journal_header_len then
              torn := n - !pos
            else begin
              let orig_len = get_u32 data (!pos + 1) in
              let stored_len = get_u32 data (!pos + 5) in
              let seq = get_u32 data (!pos + 9) in
              let base_len = get_u64 data (!pos + 13) in
              if
                orig_len < journal_payload_prefix
                || seq <> !expected_seq
                || base_len <> !plain_len
              then bad := true
              else begin
                let header_len =
                  journal_header_len
                  + if encrypted then 28 else 0
                in
                if n - !pos < header_len + stored_len then
                  torn := n - !pos
                else begin
                  if !journal_start = None then
                    journal_start := Some !pos;
                  incr journal_frames;
                  incr expected_seq;
                  plain_len :=
                    !plain_len + orig_len
                    - journal_payload_prefix;
                  if flags land 1 <> 0 then incr comp;
                  pos := !pos + header_len + stored_len
                end
              end
            end
          end
          else if !journal_start <> None then bad := true
          else if !pos + 9 > n then bad := true
          else begin
            let orig_len = get_u32 data (!pos + 1) in
            let stored_len = get_u32 data (!pos + 5) in
            let start = !pos + 9 + if encrypted then 28 else 0 in
            if start + stored_len > n then bad := true
            else begin
              incr frames;
              if flags land 1 <> 0 then incr comp;
              plain_len := !plain_len + orig_len;
              last_base_orig_len := orig_len;
              pos := start + stored_len
            end
          end
        done;
        adjust_terminator ();
        if !bad then key_error
        else
          let base_bytes =
            match !journal_start with
            | Some start -> start
            | None -> n - !torn
          in
          Ok
            { info_mode = Some hdr.h_mode;
              info_iters = hdr.h_iters; info_frames = !frames;
              info_compressed = !comp; info_bytes = n;
              info_journal_frames = !journal_frames;
              info_journal_bytes = n - !torn - base_bytes;
              info_torn_bytes = !torn }

(* ---- Phase 220: streaming seal/unseal/info ----
   Whole-file unseal of a 20 MiB sealed database
   peaked at about 192 MiB RSS (sealed bytes +
   plaintext buffer + contents copy + terminator
   digest copy, times heap slack), seal at 112 MiB
   and sealed-info at 28 MiB -- the sealed path was
   the one place memory still scaled with file size
   several times over.  The streaming forms below
   process one base record / journal frame at a time
   (base records are at most 64 KiB of plaintext
   since this phase; older files carry whole duck
   frames, still bounded by the 256 MiB record cap),
   write plaintext/ciphertext straight to the sink
   fd, and feed the terminator MD5 incrementally.
   Semantics -- error classification, torn journal
   tail handling, terminator validation, plaintext
   passthrough -- mirror [unseal_full]/[info_bytes]
   exactly; the bytes APIs stay for callers that
   already hold the bytes.  When the MD5 stub is
   unavailable (no libcrypto) the stream entry
   points fall back to the whole-buffer path rather
   than weakening the terminator check. *)

let stream_chunk_bytes = 65536
let max_base_record_bytes = 256 * 1024 * 1024

let read_exact_fd fd buf off len =
  let rec go got =
    if got = len then got
    else
      match Unix.read fd buf (off + got) (len - got) with
      | 0 -> got
      | r -> go (got + r)
  in
  go 0

let read_string_at fd pos len =
  ignore (Unix.lseek fd pos Unix.SEEK_SET);
  let buf = Bytes.create len in
  if read_exact_fd fd buf 0 len = len then
    Some (Bytes.unsafe_to_string buf)
  else None

let write_string_fd fd s =
  let bytes = Bytes.unsafe_of_string s in
  let rec go off =
    if off < Bytes.length bytes then begin
      let n = Unix.write fd bytes off (Bytes.length bytes - off) in
      (* phase 296: a zero write (full disk on some
         filesystems) must fail, not spin *)
      if n = 0 then
        raise (Unix.Unix_error (Unix.ENOSPC, "write", ""));
      go (off + n)
    end
  in
  go 0

(* Unseal [src_path] into [out_fd] (already open,
   truncated by the caller).  Returns journal meta,
   derived key, header ([None] for a plaintext
   passthrough) and the sealed file length.  Mode
   pinning is checked from the header before any
   plaintext is written, as in [open_session_with]. *)
let unseal_stream ~passphrase ~machine_id ?pinned_mode
    ?declared_mode src_path out_fd =
  try
    let fd = D.open_read_regular src_path in
    Fun.protect
      ~finally:(fun () -> Unix.close fd)
      (fun () ->
        let n = (Unix.fstat fd).Unix.st_size in
        let head_len = min n (61 + 4096) in
        match read_string_at fd 0 head_len with
        | None -> key_error
        | Some head ->
            if not (is_sealed_bytes head) then begin
              (* plaintext passthrough, chunked copy *)
              ignore (Unix.lseek fd 0 Unix.SEEK_SET);
              let buf = Bytes.create stream_chunk_bytes in
              let rec copy () =
                match Unix.read fd buf 0 stream_chunk_bytes with
                | 0 -> ()
                | r ->
                    let rec wr off =
                      if off < r then begin
                        let n =
                          Unix.write out_fd buf off (r - off)
                        in
                        if n = 0 then
                          raise
                            (Unix.Unix_error
                               (Unix.ENOSPC, "write", ""));
                        wr (off + n)
                      end
                    in
                    wr 0;
                    copy ()
              in
              copy ();
              Ok (empty_meta n, None, None, n)
            end
            else
              match parse_header head with
              | Error _ as e -> e
              | Ok hdr ->
                  if
                    (pinned_mode <> None
                     && pinned_mode <> Some hdr.h_mode)
                    || (declared_mode <> None
                        && declared_mode <> Some hdr.h_mode)
                  then key_error
                  else
                    match
                      verify_key hdr ~passphrase ~machine_id
                    with
                    | Error _ as e -> e
                    | Ok key -> (
                        match md5_init () with
                        | None ->
                            (* no incremental MD5: whole-buffer
                               fallback, same semantics *)
                            let data = read_file src_path in
                            (match
                               unseal_full ~passphrase
                                 ~machine_id data
                             with
                             | Error _ as e -> e
                             | Ok (plain, meta, key, hdr) ->
                                 write_string_fd out_fd plain;
                                 Ok (meta, key, hdr, n))
                        | Some md5 ->
                            let pos = ref hdr.h_header_len in
                            let err = ref false in
                            let torn = ref 0 in
                            let journal_start = ref None in
                            let journal_frames = ref 0 in
                            let expected_seq = ref 1 in
                            let plain_len = ref 0 in
                            let pending_base = ref None in
                            let resolved = ref false in
                            let append_base unit =
                              write_string_fd out_fd unit;
                              ignore (md5_update md5 unit);
                              plain_len :=
                                !plain_len + String.length unit
                            in
                            let resolve_pending () =
                              if !resolved then ()
                              else begin
                                resolved := true;
                                match !pending_base with
                              | None ->
                                  if hdr.h_terminator then
                                    err := true
                              | Some unit ->
                                  pending_base := None;
                                  if hdr.h_terminator then begin
                                    let digest_ok =
                                      match md5_final md5 with
                                      | Some d ->
                                          String.length unit = 35
                                          && String.sub unit 19 16
                                             = d
                                      | None -> false
                                    in
                                    if
                                      String.length unit <> 35
                                      || String.sub unit 0 11
                                         <> terminator_magic
                                      || get_u64 unit 11
                                         <> !plain_len
                                      || not digest_ok
                                    then err := true
                                  end
                                  else append_base unit
                              end
                            in
                            while
                              (not !err) && !torn = 0 && !pos < n
                            do
                              match read_string_at fd !pos 1 with
                              | None -> err := true
                              | Some flag_s ->
                                  let flags = Char.code flag_s.[0] in
                                  let encrypted =
                                    flags land 2 <> 0
                                  in
                                  let compressed =
                                    flags land 1 <> 0
                                  in
                                  if
                                    flags land lnot 15 <> 0
                                    || encrypted <> (key <> None)
                                  then err := true
                                  else if
                                    flags land journal_flag <> 0
                                  then begin
                                    if
                                      !journal_start = None
                                      && !journal_frames = 0
                                    then resolve_pending ();
                                    if flags land 4 <> 0 then
                                      err := true
                                    else if
                                      n - !pos < journal_header_len
                                    then torn := n - !pos
                                    else
                                      match
                                        read_string_at fd !pos
                                          journal_header_len
                                      with
                                      | None -> err := true
                                      | Some jhdr ->
                                          let orig_len =
                                            get_u32 jhdr 1
                                          in
                                          let stored_len =
                                            get_u32 jhdr 5
                                          in
                                          let seq =
                                            get_u32 jhdr 9
                                          in
                                          let base_len =
                                            get_u64 jhdr 13
                                          in
                                          if
                                            orig_len
                                            < journal_payload_prefix
                                            || orig_len
                                               > max_journal_delta_bytes
                                                 + journal_payload_prefix
                                            || stored_len < 0
                                            || seq <> !expected_seq
                                            || base_len <> !plain_len
                                          then err := true
                                          else begin
                                            let header_len =
                                              journal_header_len
                                              + if encrypted then 28
                                                else 0
                                            in
                                            if
                                              n - !pos
                                              < header_len + stored_len
                                            then torn := n - !pos
                                            else begin
                                              if !journal_start = None
                                              then
                                                journal_start :=
                                                  Some !pos;
                                              let payload_pos =
                                                !pos + header_len
                                              in
                                              let nonce_tag =
                                                if encrypted then
                                                  read_string_at fd
                                                    (!pos
                                                     + journal_header_len)
                                                    28
                                                else Some ""
                                              in
                                              match
                                                ( nonce_tag,
                                                  read_string_at fd
                                                    payload_pos
                                                    stored_len )
                                              with
                                              | Some nt, Some stored ->
                                                  let body =
                                                    if encrypted then
                                                      match key with
                                                      | Some k ->
                                                          aes_decrypt k
                                                            (String.sub
                                                               nt 0 12)
                                                            stored
                                                            (String.sub
                                                               nt 12 16)
                                                      | None -> None
                                                    else Some stored
                                                  in
                                                  (match body with
                                                   | None ->
                                                       err := true
                                                   | Some body -> (
                                                       let payload =
                                                         if compressed
                                                         then
                                                           zlib_uncompress
                                                             body
                                                             orig_len
                                                         else if
                                                           String.length
                                                             body
                                                           = orig_len
                                                         then Some body
                                                         else None
                                                       in
                                                       match payload with
                                                       | Some payload
                                                         when
                                                           String.length
                                                             payload
                                                           = orig_len ->
                                                           let delta =
                                                             String.sub
                                                               payload
                                                               journal_payload_prefix
                                                               (orig_len
                                                                - journal_payload_prefix)
                                                           in
                                                           if
                                                             String.sub
                                                               payload 0
                                                               16
                                                             <> Digest
                                                                  .string
                                                                  delta
                                                             || get_u32
                                                                  payload
                                                                  16
                                                                <> seq
                                                             || get_u64
                                                                  payload
                                                                  20
                                                                <> base_len
                                                           then
                                                             err :=
                                                               true
                                                           else begin
                                                             write_string_fd
                                                               out_fd
                                                               delta;
                                                             plain_len :=
                                                               !plain_len
                                                               + String
                                                                   .length
                                                                   delta;
                                                             incr
                                                               journal_frames;
                                                             incr
                                                               expected_seq;
                                                             pos :=
                                                               payload_pos
                                                               + stored_len
                                                           end
                                                       | _ ->
                                                           err :=
                                                             true))
                                              | _ -> err := true
                                            end
                                          end
                                  end
                                  else if !journal_start <> None
                                  then err := true
                                  else if !pos + 9 > n then
                                    err := true
                                  else
                                    match
                                      read_string_at fd !pos 9
                                    with
                                    | None -> err := true
                                    | Some rhdr ->
                                        let orig_len =
                                          get_u32 rhdr 1
                                        in
                                        let stored_len =
                                          get_u32 rhdr 5
                                        in
                                        let start =
                                          !pos + 9
                                          + if encrypted then 28
                                            else 0
                                        in
                                        if
                                          orig_len < 0
                                          || orig_len
                                             > max_base_record_bytes
                                          || stored_len < 0
                                          || start + stored_len > n
                                        then err := true
                                        else begin
                                          let nonce_tag =
                                            if encrypted then
                                              read_string_at fd
                                                (!pos + 9) 28
                                            else Some ""
                                          in
                                          match
                                            ( nonce_tag,
                                              read_string_at fd start
                                                stored_len )
                                          with
                                          | Some nt, Some stored ->
                                              let body =
                                                match (key, encrypted)
                                                with
                                                | Some k, true ->
                                                    aes_decrypt k
                                                      (String.sub nt 0
                                                         12)
                                                      stored
                                                      (String.sub nt
                                                         12 16)
                                                | None, false ->
                                                    Some stored
                                                | _ -> None
                                              in
                                              (match body with
                                               | None -> err := true
                                               | Some body -> (
                                                   let unit =
                                                     if compressed
                                                     then
                                                       zlib_uncompress
                                                         body orig_len
                                                     else if
                                                       String.length
                                                         body
                                                       = orig_len
                                                     then Some body
                                                     else None
                                                   in
                                                   match unit with
                                                   | Some u
                                                     when
                                                       String.length
                                                         u
                                                       = orig_len ->
                                                       (match
                                                          !pending_base
                                                        with
                                                        | Some prev ->
                                                            append_base
                                                              prev;
                                                            pending_base :=
                                                              Some u
                                                        | None ->
                                                            pending_base :=
                                                              Some u);
                                                       pos :=
                                                         start
                                                         + stored_len
                                                   | _ ->
                                                       err := true))
                                          | _ -> err := true
                                        end
                            done;
                            if not !err && !journal_frames = 0
                            then resolve_pending ();
                            if !err then key_error
                            else
                              let base_bytes =
                                match !journal_start with
                                | Some start -> start
                                | None -> n - !torn
                              in
                              Ok
                                ( { jm_base_bytes = base_bytes;
                                    jm_journal_frames =
                                      !journal_frames;
                                    jm_journal_bytes =
                                      n - !torn - base_bytes;
                                    jm_torn_bytes = !torn;
                                    jm_plain_bytes = !plain_len },
                                  key, Some hdr, n )))
  with
  | D.Classified_error e -> Error e
  | Unix.Unix_error (e, _, _) ->
      Error (D.classified D.Io_error (Unix.error_message e))
  | Sys_error msg -> Error (D.classified D.Io_error msg)

(* Seal plaintext file [src_path] into [out_fd].
   Returns derived key, salt, iters, plaintext length
   and sealed bytes written.  Error messages mirror
   [seal_bytes_internal]. *)
let seal_stream ~mode ~passphrase ~machine_id
    ?(iters = default_iters) src_path out_fd =
  try
    let fd = D.open_read_regular src_path in
    Fun.protect
      ~finally:(fun () -> Unix.close fd)
      (fun () ->
        let n = (Unix.fstat fd).Unix.st_size in
        match read_string_at fd 0 (min n 8) with
        | Some magic when is_sealed_bytes magic ->
            other "file is already sealed (DUCKDB8)"
        | Some magic
          when String.length magic = 8
               && String.sub magic 0 6 = "DUCKDB" -> (
            match md5_init () with
            | None ->
                let plain = read_file src_path in
                (match
                   seal_bytes_internal ~mode ~passphrase
                     ~machine_id ~iters plain
                 with
                 | Error _ as e -> e
                 | Ok (sealed, key, salt, iters) ->
                     write_string_fd out_fd sealed;
                     Ok
                       ( key, salt, iters,
                         String.length plain,
                         String.length sealed ))
            | Some md5 ->
                let iters =
                  if mode = None_mode then 0 else iters
                in
                match random_bytes 16 with
                | None ->
                    other
                      "sealed mode unavailable: crypto library \
                       (libcrypto/libz) not usable on this platform"
                | Some salt -> (
                    let key =
                      if mode = None_mode then Ok None
                      else
                        match
                          derive_key mode ~passphrase
                            ~machine_id ~salt ~iters
                        with
                        | Some k -> Ok (Some k)
                        | None ->
                            other
                              (Printf.sprintf
                                 "sealed mode %s needs %s (set \
                                  OPENCODE_DUCK_KEY or \
                                  OPENCODE_DUCK_KEY_FILE; never argv)"
                                 (mode_to_string mode)
                                 (match mode with
                                  | User_key -> "a user key"
                                  | Machine -> "a machine code"
                                  | Machine_user_key ->
                                      "a machine code and a user key"
                                  | None_mode -> "nothing"))
                    in
                    match key with
                    | Error _ as e -> e
                    | Ok key ->
                        let sealed_len = ref 0 in
                        let emit_raw s =
                          write_string_fd out_fd s;
                          sealed_len :=
                            !sealed_len + String.length s
                        in
                        let header = Buffer.create 128 in
                        Buffer.add_string header magic8;
                        Buffer.add_char header
                          (Char.chr
                             (mode_byte mode lor terminator_flag));
                        put_u32 header iters;
                        Buffer.add_string header salt;
                        let header_ok =
                          match key with
                          | None ->
                              Buffer.add_string header
                                (String.make 12 '\000');
                              Buffer.add_string header
                                (String.make 16 '\000');
                              put_u32 header 0;
                              true
                          | Some k -> (
                              match random_bytes 12 with
                              | None -> false
                              | Some nonce -> (
                                  match
                                    aes_encrypt k nonce
                                      verifier_plain
                                  with
                                  | None -> false
                                  | Some (ct, tag) ->
                                      Buffer.add_string header nonce;
                                      Buffer.add_string header tag;
                                      put_u32 header
                                        (String.length ct);
                                      Buffer.add_string header ct;
                                      true))
                        in
                        if not header_ok then
                          other
                            "sealed mode: verifier encryption failed"
                        else begin
                          emit_raw (Buffer.contents header);
                          let failed = ref false in
                          let plain_len = ref 0 in
                          let emit_chunk ~segment chunk =
                            if not !failed then begin
                              let body, compressed =
                                if segment then
                                  match zlib_compress chunk with
                                  | Some c
                                    when String.length c
                                         < String.length chunk ->
                                      (c, true)
                                  | _ -> (chunk, false)
                                else (chunk, false)
                              in
                              let flags =
                                (if compressed then 1 else 0)
                                lor (if key <> None then 2 else 0)
                                lor (if segment then 4 else 0)
                              in
                              let rhdr = Buffer.create 37 in
                              Buffer.add_char rhdr (Char.chr flags);
                              put_u32 rhdr (String.length chunk);
                              match key with
                              | None ->
                                  put_u32 rhdr
                                    (String.length body);
                                  emit_raw (Buffer.contents rhdr);
                                  emit_raw body
                              | Some k -> (
                                  match random_bytes 12 with
                                  | None -> failed := true
                                  | Some nonce -> (
                                      match
                                        aes_encrypt k nonce body
                                      with
                                      | None -> failed := true
                                      | Some (ct, tag) ->
                                          put_u32 rhdr
                                            (String.length ct);
                                          Buffer.add_string rhdr
                                            nonce;
                                          Buffer.add_string rhdr
                                            tag;
                                          emit_raw
                                            (Buffer.contents rhdr);
                                          emit_raw ct))
                            end
                          in
                          (* feed one plaintext piece: digest,
                             length, chunked records *)
                          let feed ~segment_first data =
                            ignore (md5_update md5 data);
                            plain_len :=
                              !plain_len + String.length data;
                            let len = String.length data in
                            let rec go off first =
                              if off < len then begin
                                let take =
                                  min stream_chunk_bytes
                                    (len - off)
                                in
                                emit_chunk
                                  ~segment:
                                    (segment_first && first)
                                  (if take = len then data
                                   else
                                     String.sub data off take);
                                go (off + take) false
                              end
                            in
                            go 0 true
                          in
                          feed ~segment_first:false magic;
                          let trailer =
                            if magic = "DUCKDB3\n" then 16 else 8
                          in
                          let pos = ref 8 in
                          let stop = ref false in
                          while (not !stop) && !pos + 4 <= n do
                            match read_string_at fd !pos 4 with
                            | None -> stop := true
                            | Some len_s ->
                                let len = get_u32 len_s 0 in
                                if
                                  len < 0
                                  || !pos + 4 + len + trailer > n
                                then stop := true
                                else begin
                                  let unit_len =
                                    4 + len + trailer
                                  in
                                  let rec chunks off segment =
                                    if off < unit_len then begin
                                      let take =
                                        min stream_chunk_bytes
                                          (unit_len - off)
                                      in
                                      match
                                        read_string_at fd
                                          (!pos + off) take
                                      with
                                      | None -> failed := true
                                      | Some chunk ->
                                          let segment =
                                            match segment with
                                            | Some seg -> seg
                                            | None ->
                                                is_segment_unit chunk
                                          in
                                          ignore
                                            (md5_update md5 chunk);
                                          plain_len :=
                                            !plain_len + take;
                                          emit_chunk ~segment chunk;
                                          chunks (off + take)
                                            (Some segment)
                                    end
                                  in
                                  chunks 0 None;
                                  pos := !pos + unit_len
                                end
                          done;
                          if !pos < n then begin
                            (* torn tail rides as raw records *)
                            let rec tail off first =
                              if off < n then begin
                                let take =
                                  min stream_chunk_bytes (n - off)
                                in
                                match
                                  read_string_at fd off take
                                with
                                | None -> failed := true
                                | Some chunk ->
                                    feed
                                      ~segment_first:
                                        (first
                                         && is_segment_unit chunk)
                                      chunk;
                                    tail (off + take) false
                              end
                            in
                            tail !pos true
                          end;
                          (match md5_final md5 with
                           | None -> failed := true
                           | Some digest ->
                               let term = Buffer.create 35 in
                               Buffer.add_string term
                                 terminator_magic;
                               put_u64 term !plain_len;
                               Buffer.add_string term digest;
                               emit_chunk ~segment:false
                                 (Buffer.contents term));
                          if !failed then
                            other
                              "sealed mode: frame encryption failed"
                          else
                            Ok
                              ( key, salt, iters, !plain_len,
                                !sealed_len )
                        end))
        | _ -> other "not a duck database file")
  with
  | D.Classified_error e -> Error e
  | Unix.Unix_error (e, _, _) ->
      Error (D.classified D.Io_error (Unix.error_message e))
  | Sys_error msg -> Error (D.classified D.Io_error msg)

(* Streaming [info_bytes]: record headers only,
   payloads skipped by offset arithmetic. *)
let info_file path =
  try
    let fd = D.open_read_regular path in
    Fun.protect
      ~finally:(fun () -> Unix.close fd)
      (fun () ->
        let n = (Unix.fstat fd).Unix.st_size in
        let head_len = min n (61 + 4096) in
        match read_string_at fd 0 head_len with
        | None -> key_error
        | Some head ->
            if not (is_sealed_bytes head) then
              Ok
                { info_mode = None; info_iters = 0;
                  info_frames = 0; info_compressed = 0;
                  info_bytes = n; info_journal_frames = 0;
                  info_journal_bytes = 0; info_torn_bytes = 0 }
            else
              match parse_header head with
              | Error _ as e -> e
              | Ok hdr ->
                  let pos = ref hdr.h_header_len in
                  let frames = ref 0 and comp = ref 0 in
                  let bad = ref false and torn = ref 0 in
                  let journal_start = ref None in
                  let journal_frames = ref 0 in
                  let expected_seq = ref 1 in
                  let plain_len = ref 0 in
                  let last_base_orig_len = ref 0 in
                  let terminator_adjusted = ref false in
                  let adjust_terminator () =
                    if
                      hdr.h_terminator
                      && not !terminator_adjusted
                    then begin
                      terminator_adjusted := true;
                      if !frames = 0 then bad := true
                      else begin
                        decr frames;
                        plain_len :=
                          !plain_len - !last_base_orig_len
                      end
                    end
                  in
                  while (not !bad) && !torn = 0 && !pos < n do
                    match
                      read_string_at fd !pos
                        (min journal_header_len (n - !pos))
                    with
                    | None -> bad := true
                    | Some rhdr ->
                        let flags = Char.code rhdr.[0] in
                        let encrypted = flags land 2 <> 0 in
                        if
                          flags land lnot 15 <> 0
                          || encrypted <> (hdr.h_mode <> None_mode)
                        then bad := true
                        else if flags land journal_flag <> 0
                        then begin
                          adjust_terminator ();
                          if flags land 4 <> 0 then bad := true
                          else if n - !pos < journal_header_len
                          then torn := n - !pos
                          else begin
                            let orig_len = get_u32 rhdr 1 in
                            let stored_len = get_u32 rhdr 5 in
                            let seq = get_u32 rhdr 9 in
                            let base_len = get_u64 rhdr 13 in
                            if
                              orig_len < journal_payload_prefix
                              || seq <> !expected_seq
                              || base_len <> !plain_len
                            then bad := true
                            else begin
                              let header_len =
                                journal_header_len
                                + if encrypted then 28 else 0
                              in
                              if
                                n - !pos
                                < header_len + stored_len
                              then torn := n - !pos
                              else begin
                                if !journal_start = None then
                                  journal_start := Some !pos;
                                incr journal_frames;
                                incr expected_seq;
                                plain_len :=
                                  !plain_len + orig_len
                                  - journal_payload_prefix;
                                if flags land 1 <> 0 then
                                  incr comp;
                                pos :=
                                  !pos + header_len + stored_len
                              end
                            end
                          end
                        end
                        else if !journal_start <> None then
                          bad := true
                        else if !pos + 9 > n then bad := true
                        else begin
                          let orig_len = get_u32 rhdr 1 in
                          let stored_len = get_u32 rhdr 5 in
                          let start =
                            !pos + 9
                            + if encrypted then 28 else 0
                          in
                          if start + stored_len > n then
                            bad := true
                          else begin
                            incr frames;
                            if flags land 1 <> 0 then incr comp;
                            plain_len := !plain_len + orig_len;
                            last_base_orig_len := orig_len;
                            pos := start + stored_len
                          end
                        end
                  done;
                  adjust_terminator ();
                  if !bad then key_error
                  else
                    let base_bytes =
                      match !journal_start with
                      | Some start -> start
                      | None -> n - !torn
                    in
                    Ok
                      { info_mode = Some hdr.h_mode;
                        info_iters = hdr.h_iters;
                        info_frames = !frames;
                        info_compressed = !comp;
                        info_bytes = n;
                        info_journal_frames = !journal_frames;
                        info_journal_bytes =
                          n - !torn - base_bytes;
                        info_torn_bytes = !torn })
  with
  | D.Classified_error e -> Error e
  | Unix.Unix_error (e, _, _) ->
      Error (D.classified D.Io_error (Unix.error_message e))
  | Sys_error msg -> Error (D.classified D.Io_error msg)

(* Phase 220: file conversion streams through
   [D.write_atomic_with]; a failure mid-stream removes
   the temp and leaves [dst] untouched, and [src = dst]
   in-place conversion is safe because the rename
   lands after the source is fully read. *)
let seal_file ~mode ~passphrase ~machine_id ?iters src dst =
  match D.validate_write_path ~headroom:40 dst with
  | Error _ as e -> e
  | Ok () ->
      D.write_atomic_with dst (fun out_fd ->
          match
            seal_stream ~mode ~passphrase ~machine_id ?iters
              src out_fd
          with
          | Ok _ -> Ok ()
          | Error _ as e -> e)

let unseal_file ~passphrase ~machine_id src dst =
  match D.validate_write_path ~headroom:40 dst with
  | Error _ as e -> e
  | Ok () ->
      D.write_atomic_with dst (fun out_fd ->
          match
            unseal_stream ~passphrase ~machine_id src out_fd
          with
          | Ok _ -> Ok ()
          | Error _ as e -> e)

(* ---- operator configuration from the environment ---- *)

type config = {
  cfg_mode : mode option;
  cfg_passphrase : string option;
  cfg_machine_id : string;
}

(* [OPENCODE_DUCK_SEALED_MODE] declares the mode for a
   newly created file (and must match an existing
   sealed file's header); [OPENCODE_DUCK_KEY_FILE]
   (0600 file, one trailing newline stripped) takes
   precedence over [OPENCODE_DUCK_KEY];
   [DUCK_MACHINE_ID] overrides the machine code
   (prototype-compatible, for simulation/tests).
   Empty values count as unset. *)
let config_of_env () =
  let nonempty name =
    match Sys.getenv_opt name with
    | Some s when s <> "" -> Some s
    | _ -> None
  in
  let mode_result =
    match nonempty "OPENCODE_DUCK_SEALED_MODE" with
    | None -> Ok None
    | Some raw -> (
        match mode_of_string raw with
        | Some m -> Ok (Some m)
        | None ->
            other
              "OPENCODE_DUCK_SEALED_MODE must be machine, \
               user-key, machine+user-key or none")
  in
  let passphrase_result =
    match nonempty "OPENCODE_DUCK_KEY_FILE" with
    | Some path -> (
        try
          let raw = read_file path in
          let trimmed =
            let n = String.length raw in
            let n =
              if n > 0 && raw.[n - 1] = '\n' then n - 1 else n
            in
            let n =
              if n > 0 && raw.[n - 1] = '\r' then n - 1 else n
            in
            String.sub raw 0 n
          in
          if trimmed = "" then
            other
              (Printf.sprintf
                 "OPENCODE_DUCK_KEY_FILE %s is empty" path)
          else if String.length trimmed > 65536 then
            other
              (Printf.sprintf
                 "OPENCODE_DUCK_KEY_FILE %s exceeds the                   64KiB passphrase bound" path)
          else Ok (Some trimmed)
        with Sys_error _ | Unix.Unix_error _ | D.Classified_error _ ->
          other
            (Printf.sprintf
               "OPENCODE_DUCK_KEY_FILE %s cannot be read" path))
    | None -> Ok (nonempty "OPENCODE_DUCK_KEY")
  in
  match (mode_result, passphrase_result) with
  | Ok cfg_mode, Ok cfg_passphrase ->
      Ok
        { cfg_mode; cfg_passphrase;
          cfg_machine_id = machine_code () }
  | Error _ as e, _ -> e
  | _, (Error _ as e) -> e

(* A real daemon process clears the key from its own
   environment once read, so children it spawns do
   not inherit it.  In-process servers do not. *)
let scrub_env_key () = Unix.putenv "OPENCODE_DUCK_KEY" ""

(* ---- daemon session: sealed file <-> plaintext work
   file in a private temp directory ---- *)

type session = {
  s_mode : mode;
  s_passphrase : string option;
  s_machine_id : string;
  s_tmp_dir : string;
  s_work_path : string;
  (* Phase 201 incremental state.  [s_key] is the
     derived key for the current base envelope
     (memory only); [s_committed_len] / [s_work_ino]
     identify the work-file prefix the sealed file
     already represents, so a same-inode growth is a
     pure append delta (the Duck_db save_append /
     save_snapshot distinction: append keeps the
     inode, snapshot rewrite renames a fresh one over
     it); [s_sealed_len] is the sealed file size the
     session last wrote or verified, guarding the
     append against an external change. *)
  mutable s_key : string option;
  mutable s_iters : int;
  mutable s_has_base : bool;
  mutable s_committed_len : int;
  mutable s_work_ino : int option;
  mutable s_sealed_len : int;
  (* Phase 286: inode of the sealed file at the last
     verified / written state.  [s_sealed_len] alone
     guarded only the journal-append path; a whole
     reseal renamed over whatever another writer had
     acked in between (append or reseal), silently
     losing it.  [commit_work] now refuses when the
     sealed file's inode or size moved. *)
  mutable s_sealed_ino : int option;
  mutable s_journal_frames : int;
  mutable s_journal_bytes : int;
  mutable s_max_journal_frames : int;
  mutable s_max_journal_bytes : int;
  (* Phase 301: an attached mount session, set by
     [attach_mount].  A vanished mount envelope is
     an explicit io error and the mount drops
     (phase 210/212), unlike the main sealed file
     whose missing envelope reseals (phase 286). *)
  mutable s_is_mount : bool;
}

let session_mode s = s.s_mode
let session_work_path s = s.s_work_path
let session_has_base s = s.s_has_base

let session_journal_stats s =
  (s.s_journal_frames, s.s_journal_bytes)

(* Phase 229: plaintext bytes committed to the sealed
   file; the checkpoint-eviction clock (residency
   grows with plaintext, not with compressed journal
   bytes). *)
let session_committed_len s = s.s_committed_len

let journal_compaction_limits s =
  (s.s_max_journal_frames, s.s_max_journal_bytes)

(* Mirror of Duck_db.set_journal_compaction: lower
   the sealed-journal compaction thresholds (tests,
   operator tuning); values clamp to >= 1. *)
let set_journal_compaction_limits s ~max_frames ~max_bytes =
  s.s_max_journal_frames <- max 1 max_frames;
  s.s_max_journal_bytes <- max 1 max_bytes

let fresh_session ~mode ~passphrase ~machine_id ~tmp_dir =
  { s_mode = mode; s_passphrase = passphrase;
    s_machine_id = machine_id; s_tmp_dir = tmp_dir;
    s_work_path = Filename.concat tmp_dir "work.duck";
    s_key = None; s_iters = default_iters;
    s_has_base = false; s_committed_len = 0;
    s_work_ino = None; s_sealed_len = 0;
    s_sealed_ino = None;
    s_journal_frames = 0; s_journal_bytes = 0;
    s_max_journal_frames = default_journal_max_frames;
    s_max_journal_bytes = default_journal_max_bytes;
    s_is_mount = false }

(* Phase 309: sweep sealed session tmp dirs whose
   creating pid is dead.  A daemon killed by SIGHUP
   (before the phase-309 handler), SIGKILL, or a crash
   left the decrypted plaintext [work.duck] in
   [/dev/shm/.duck-sealed-<pid>-<rand>] indefinitely
   (0600 in a 0700 dir, but never reclaimed).  The
   next sealed open removes own-uid dirs whose pid no
   longer exists; a live pid (including pid reuse and
   our own) keeps its dir, so a running session is
   never swept.  Only [/dev/shm] is swept: it is a
   local tmpfs where the pid test is meaningful; the
   db-directory fallback may sit on a shared fs where
   a foreign machine's live pid looks dead here, so
   those leftovers stay (bound).  Best effort: every
   failure is ignored.  A still-running fts helper of
   a killed daemon may lose its work path and fail
   its next op; the respawned daemon starts its own
   helper, and plaintext reclamation wins. *)
let sweep_stale_tmp () =
  let prefix = ".duck-sealed-" in
  let plen = String.length prefix in
  let uid = Unix.getuid () in
  let self = Unix.getpid () in
  match Sys.readdir "/dev/shm" with
  | exception Sys_error _ -> ()
  | names ->
      Array.iter
        (fun name ->
          if
            String.length name > plen
            && String.sub name 0 plen = prefix
          then
            let rest =
              String.sub name plen (String.length name - plen)
            in
            match String.index_opt rest '-' with
            | None -> ()
            | Some dash -> (
                match
                  int_of_string_opt (String.sub rest 0 dash)
                with
                | None -> ()
                | Some pid when pid = self || pid <= 0 -> ()
                | Some pid -> (
                    let alive =
                      try
                        Unix.kill pid 0;
                        true
                      with
                      | Unix.Unix_error (Unix.ESRCH, _, _) ->
                          false
                      | Unix.Unix_error _ -> true
                    in
                    if not alive then
                      let dir = Filename.concat "/dev/shm" name in
                      match Unix.lstat dir with
                      | exception Unix.Unix_error _ -> ()
                      | st
                        when st.Unix.st_kind = Unix.S_DIR
                             && st.Unix.st_uid = uid -> (
                          (match Sys.readdir dir with
                           | exception Sys_error _ -> ()
                           | files ->
                               Array.iter
                                 (fun f ->
                                   try
                                     Unix.unlink
                                       (Filename.concat dir f)
                                   with Unix.Unix_error _ -> ())
                                 files);
                          try Unix.rmdir dir
                          with Unix.Unix_error _ -> ())
                      | _ -> ())))
        names

let make_tmp_dir db_path =
  sweep_stale_tmp ();
  let suffix =
    match random_bytes 6 with
    | Some raw ->
        String.concat ""
          (List.init (String.length raw) (fun i ->
               Printf.sprintf "%02x" (Char.code raw.[i])))
    | None -> string_of_int (Unix.getpid ())
  in
  let name =
    Printf.sprintf ".duck-sealed-%d-%s" (Unix.getpid ()) suffix
  in
  let candidates =
    [ "/dev/shm"; Filename.dirname db_path ]
  in
  let rec go = function
    | [] ->
        other
          "sealed mode: cannot create private temp directory"
    | dir :: rest -> (
        let path = Filename.concat dir name in
        match Unix.mkdir path 0o700 with
        | () -> Ok path
        | exception Unix.Unix_error _ -> go rest)
  in
  go candidates

let cleanup_session s =
  (try
     Array.iter
       (fun name ->
         try Unix.unlink (Filename.concat s.s_tmp_dir name)
         with Unix.Unix_error _ -> ())
       (Sys.readdir s.s_tmp_dir)
   with Sys_error _ -> ());
  try Unix.rmdir s.s_tmp_dir with Unix.Unix_error _ -> ()

let write_work s plain =
  try
    let fd =
      Unix.openfile s.s_work_path
        [ Unix.O_CLOEXEC; Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ]
        0o600
    in
    Fun.protect
      ~finally:(fun () -> Unix.close fd)
      (fun () ->
        write_string_fd fd plain;
        Unix.fsync fd);
    Ok ()
  with Unix.Unix_error (e, _, _) ->
    Error (D.classified D.Io_error (Unix.error_message e))

let write_all_fd fd data = write_string_fd fd data

(* Phase 220: unseal [db_path] streaming into the
   session work file via a temp sibling + rename, so
   a failed unseal (wrong factor, tampering) leaves
   the previous work file byte-identical, exactly as
   the whole-buffer path did. *)
let unseal_to_work s ~passphrase ~machine_id ?pinned_mode
    ?declared_mode db_path =
  let tmp_path = s.s_work_path ^ ".unseal-tmp" in
  try
    let fd =
      Unix.openfile tmp_path
        [ Unix.O_CLOEXEC; Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ]
        0o600
    in
    let result =
      Fun.protect
        ~finally:(fun () -> Unix.close fd)
        (fun () ->
          match
            unseal_stream ~passphrase ~machine_id ?pinned_mode
              ?declared_mode db_path fd
          with
          | Error _ as e -> e
          | Ok _ as ok ->
              Unix.fsync fd;
              ok)
    in
    (match result with
     | Error _ as e ->
         (try Unix.unlink tmp_path
          with Unix.Unix_error _ -> ());
         e
     | Ok _ ->
         Unix.rename tmp_path s.s_work_path;
         D.fsync_dir s.s_work_path;
         result)
  with Unix.Unix_error (e, _, _) ->
    (try Unix.unlink tmp_path with Unix.Unix_error _ -> ());
    Error (D.classified D.Io_error (Unix.error_message e))

(* Drop a torn journal tail from the sealed file
   (daemon open/reload recovery, after the key has
   verified): without this the next append would land
   after the torn bytes and corrupt the frame chain. *)
let truncate_sealed db_path len =
  (* phase 299: never truncate a read-only sealed file *)
  match D.check_append_writable db_path with
  | Error _ as e -> e
  | Ok () ->
  try
    let fd = D.open_write_regular db_path in
    Fun.protect
      ~finally:(fun () -> Unix.close fd)
      (fun () ->
        Unix.ftruncate fd len;
        Unix.fsync fd);
    Ok ()
  with
  | D.Classified_error e -> Error e
  | Unix.Unix_error (e, _, _) ->
      Error (D.classified D.Io_error (Unix.error_message e))

(* Adopt the state an unseal just verified: key,
   iters, journal statistics, committed plaintext
   length, sealed size (torn tail excluded), and the
   work file's inode. *)
let adopt_unsealed s db_path ~key ~iters ~meta ~sealed_len =
  s.s_sealed_ino <-
    (try Some (Unix.stat db_path).Unix.st_ino
     with Unix.Unix_error _ -> None);
  s.s_key <- key;
  s.s_iters <- iters;
  s.s_has_base <- true;
  s.s_committed_len <- meta.jm_plain_bytes;
  s.s_sealed_len <- sealed_len;
  s.s_journal_frames <- meta.jm_journal_frames;
  s.s_journal_bytes <- meta.jm_journal_bytes;
  s.s_work_ino <-
    (try Some (Unix.stat s.s_work_path).Unix.st_ino
     with Unix.Unix_error _ -> None)

(* Phase 212: the factor source a mount opens with.
   [f_pinned_mode] is [Some] when the main database is
   sealed: the mount must be the main mode and opens
   with the main session's exact factors, so a sealed
   main never silently extends to a differently-keyed
   mount.  [None] is a plaintext main (daemon or
   embedded): the operator config is the factor source
   (the daemon reads it once at startup, before the
   environment key is scrubbed), the mount header is
   authoritative, and a declared mode, when set, must
   match it -- the same decision [open_session] makes
   for main.  Either way factors never arrive by argv
   and there is no embedded key. *)
type factors = { f_cfg : config; f_pinned_mode : mode option }

let factors_of_config cfg = { f_cfg = cfg; f_pinned_mode = None }

let factors_of_session s =
  { f_cfg =
      { cfg_mode = None; cfg_passphrase = s.s_passphrase;
        cfg_machine_id = s.s_machine_id };
    f_pinned_mode = Some s.s_mode }

let factors_of_env () =
  Result.map factors_of_config (config_of_env ())

(* Decide sealed vs plaintext for [db_path] and, when
   sealed, verify the factors by unsealing into the
   work file.  The header is authoritative: an
   existing sealed file stays sealed (a pinned main
   mode, or the declared env mode when set, must match
   it -- mismatch is the unified key error); an
   existing plaintext file stays plaintext even when a
   sealed mode is configured (no silent conversion
   either way; [duck seal] converts explicitly); a
   missing file is created sealed only when a non-none
   mode is pinned or configured.  A readonly open never
   truncates a torn journal tail: the torn bytes are
   discarded in memory and the file is left exactly as
   found. *)
let open_session_with factors ~read_only db_path =
  match
    if read_only then Ok ()
    else D.validate_write_path ~headroom:40 db_path
  with
  | Error _ as e -> e
  | Ok () ->
  let cfg = factors.f_cfg in
  (* phase 214: opening a sealed participant recovers a
     pending cross-file transaction (sealed bytes restored
     as opaque bytes) before anything is unsealed *)
  match D.recover_txn_for_path db_path with
  | Error _ as e -> e
  | Ok () -> (

      (* Phase 218: decide sealed vs plaintext from the
         8-byte magic prefix only.  The whole-file read
         this replaces made every daemon/embedded open
         allocate the full database (peak RSS linear in
         file size even for a stats ping); a plaintext
         file is never read here at all, and a sealed
         file is read whole only on the sealed path
         below, where unsealing needs every byte. *)
      let existing_result =
        try
          Ok
            (if Sys.file_exists db_path then begin
               let fd = D.open_read_regular db_path in
               let prefix =
                 Fun.protect
                   ~finally:(fun () -> Unix.close fd)
                   (fun () ->
                     let buf = Bytes.create 8 in
                     let rec go got =
                       if got = 8 then got
                       else
                         match Unix.read fd buf got (8 - got) with
                         | 0 -> got
                         | n -> go (got + n)
                     in
                     Bytes.sub_string buf 0 (go 0))
               in
               Some prefix
             end
             else None)
        with
        | D.Classified_error e -> Error e
        | Unix.Unix_error (e, _, _) ->
            Error (D.classified D.Io_error (Unix.error_message e))
      in
      match existing_result with
      | Error _ as e -> e
      | Ok existing -> (
      match existing with
      | Some prefix when is_sealed_bytes prefix -> (
          (* Phase 220: stream-unseal into the private
             work file; mode pinning is checked from
             the header before any plaintext lands, and
             a wrong factor cleans the temp dir up.
             The session value is built once the header
             mode is known; the placeholder only owns
             the temp dir for cleanup. *)
          match make_tmp_dir db_path with
          | Error _ as e -> e
          | Ok tmp_dir ->
              let placeholder =
                fresh_session ~mode:Machine
                  ~passphrase:cfg.cfg_passphrase
                  ~machine_id:cfg.cfg_machine_id ~tmp_dir
              in
              (match
                 unseal_to_work placeholder
                   ~passphrase:cfg.cfg_passphrase
                   ~machine_id:(Some cfg.cfg_machine_id)
                   ?pinned_mode:factors.f_pinned_mode
                   ?declared_mode:cfg.cfg_mode db_path
               with
               | Error _ as e ->
                   cleanup_session placeholder;
                   e
               | Ok (meta, key, Some hdr, file_len) -> (
                   (* crash recovery: drop a torn journal
                      tail before serving (key already
                      verified, so a wrong factor never
                      truncates anything) *)
                   let sealed_len =
                     file_len - meta.jm_torn_bytes
                   in
                   let recovered =
                     if meta.jm_torn_bytes = 0 || read_only
                     then Ok ()
                     else truncate_sealed db_path sealed_len
                   in
                   match recovered with
                   | Error _ as e ->
                       cleanup_session placeholder;
                       e
                   | Ok () ->
                       let s =
                         fresh_session ~mode:hdr.h_mode
                           ~passphrase:cfg.cfg_passphrase
                           ~machine_id:cfg.cfg_machine_id
                           ~tmp_dir
                       in
                       adopt_unsealed s db_path ~key
                         ~iters:hdr.h_iters ~meta ~sealed_len;
                       Ok (Some s))
               | Ok (_, _, None, _) ->
                   cleanup_session placeholder;
                   key_error))
      | Some _ -> Ok None
      | None -> (
          match
            (match factors.f_pinned_mode with
             | Some _ as pinned -> pinned
             | None -> cfg.cfg_mode)
          with
          | None | Some None_mode -> Ok None
          | Some mode ->
              if
                (mode = User_key || mode = Machine_user_key)
                && cfg.cfg_passphrase = None
              then
                other
                  (Printf.sprintf
                     "sealed mode %s for a new database needs \
                      OPENCODE_DUCK_KEY or \
                      OPENCODE_DUCK_KEY_FILE (never argv)"
                     (mode_to_string mode))
              else
                match make_tmp_dir db_path with
                | Error _ as e -> e
                | Ok tmp_dir ->
                    Ok
                      (Some
                         (fresh_session ~mode
                            ~passphrase:cfg.cfg_passphrase
                            ~machine_id:cfg.cfg_machine_id
                            ~tmp_dir)))))

(* Re-unseal the sealed file into the work file (the
   daemon's reload / rollback path), replaying the
   journal and dropping any torn tail. *)
let reload_work s db_path =
  (* phase 214: a failed cross-file commit reloads through
     here; recover the prepared intent before unsealing *)
  match D.recover_txn_for_path db_path with
  | Error _ as e -> e
  | Ok () ->
  match
    unseal_to_work s ~passphrase:s.s_passphrase
      ~machine_id:(Some s.s_machine_id) db_path
  with
  | Error _ as e -> e
  | Ok (meta, key, hdr, file_len) -> (
      let sealed_len = file_len - meta.jm_torn_bytes in
      let recovered =
        if meta.jm_torn_bytes = 0 then Ok ()
        else truncate_sealed db_path sealed_len
      in
      match recovered with
      | Error _ as e -> e
      | Ok () ->
          adopt_unsealed s db_path ~key
            ~iters:
              (match hdr with
               | Some h -> h.h_iters
               | None -> s.s_iters)
            ~meta ~sealed_len;
          Ok ())

(* Whole reseal (first commit, compaction, or a
   non-append work-file change): fresh salt, atomic
   rename, journal resets to zero. *)
let reseal_work s db_path =
  (* Phase 220: stream the work file through the
     envelope into the atomic temp; peak is one
     record, not the whole database several times. *)
  let produced = ref None in
  match
    D.write_atomic_with ~follow_symlink:true db_path
      (fun out_fd ->
        match
          seal_stream ~mode:s.s_mode
            ~passphrase:s.s_passphrase
            ~machine_id:(Some s.s_machine_id) ~iters:s.s_iters
            s.s_work_path out_fd
        with
        | Error _ as e -> e
        | Ok stats ->
            produced := Some stats;
            Ok ())
  with
  | Error _ as e -> e
  | Ok () -> (
      match !produced with
      | None -> other "sealed mode: reseal produced nothing"
      | Some (key, _salt, iters, plain_len, sealed_len) ->
          s.s_key <- key;
          s.s_iters <- iters;
          s.s_has_base <- true;
          s.s_committed_len <- plain_len;
          s.s_sealed_len <- sealed_len;
          s.s_journal_frames <- 0;
          s.s_journal_bytes <- 0;
          s.s_sealed_ino <-
            (try Some (Unix.stat db_path).Unix.st_ino
             with Unix.Unix_error _ -> None);
          s.s_work_ino <-
            (try
               Some (Unix.stat s.s_work_path).Unix.st_ino
             with Unix.Unix_error _ -> None);
          Ok ())

(* Append one encrypted journal frame carrying the
   work file's growth since the last commit, fsync,
   and only then report success (the daemon acks
   after this returns).  On any write failure the
   file is truncated back to its pre-append size
   best-effort and the session state does not
   advance; a torn remainder, if truncation also
   fails, is dropped by the next reload/open and the
   size guard below refuses further appends until
   then. *)
let append_journal_frame s db_path delta =
  let seq = s.s_journal_frames + 1 in
  let payload_buf = Buffer.create (String.length delta + 28) in
  Buffer.add_string payload_buf (Digest.string delta);
  put_u32 payload_buf seq;
  put_u64 payload_buf s.s_committed_len;
  Buffer.add_string payload_buf delta;
  let payload = Buffer.contents payload_buf in
  let body, compressed =
    if String.length delta > 4096 then
      match zlib_compress payload with
      | Some c when String.length c < String.length payload ->
          (c, true)
      | _ -> (payload, false)
    else (payload, false)
  in
  (* Phase 220: header and tail are written as pieces;
     the whole-frame buffer + contents copy duplicated
     the delta (up to the 8 MiB journal cap) per commit. *)
  let frame =
    let flags =
      journal_flag
      lor (if compressed then 1 else 0)
      lor (if s.s_key <> None then 2 else 0)
    in
    let tail =
      match s.s_key with
      | None -> Some [ body ]
      | Some k -> (
          match random_bytes 12 with
          | None -> None
          | Some nonce -> (
              match aes_encrypt k nonce body with
              | None -> None
              | Some (ct, tag) -> Some [ nonce; tag; ct ]))
    in
    match tail with
    | None -> None
    | Some pieces ->
        let tail_len =
          List.fold_left
            (fun acc p -> acc + String.length p)
            0 pieces
        in
        let stored_len =
          tail_len - if s.s_key <> None then 28 else 0
        in
        let buf = Buffer.create journal_header_len in
        Buffer.add_char buf (Char.chr flags);
        put_u32 buf (String.length payload);
        put_u32 buf stored_len;
        put_u32 buf seq;
        put_u64 buf s.s_committed_len;
        Some (Buffer.contents buf, pieces, journal_header_len + tail_len)
  in
  match frame with
  | None -> other "sealed mode: journal frame encryption failed"
  | Some (header, pieces, frame_len) -> (
      (match D.check_append_writable db_path with
       | Error _ as e -> e
       | Ok () ->
      try
        let fd =
          D.open_regular db_path [ Unix.O_WRONLY; Unix.O_APPEND ]
        in
        let result =
          try
            let st = Unix.fstat fd in
            if
              st.Unix.st_size <> s.s_sealed_len
              || (match s.s_sealed_ino with
                  | Some ino -> st.Unix.st_ino <> ino
                  | None -> false)
            then
              other
                "sealed file changed under us; reload and \
                 retry"
            else begin
              write_all_fd fd header;
              List.iter (write_all_fd fd) pieces;
              Unix.fsync fd;
              Ok ()
            end
          with Unix.Unix_error (e, _, _) ->
            (try
               Unix.ftruncate fd s.s_sealed_len;
               Unix.fsync fd
             with Unix.Unix_error _ -> ());
            Error (D.classified D.Io_error (Unix.error_message e))
        in
        Unix.close fd;
        (match result with
         | Ok () ->
             s.s_journal_frames <- seq;
             s.s_journal_bytes <-
               s.s_journal_bytes + frame_len;
             s.s_sealed_len <- s.s_sealed_len + frame_len;
             s.s_committed_len <-
               s.s_committed_len + String.length delta;
             Ok ()
         | Error _ as e -> e)
      with
      | D.Classified_error e -> Error e
      | Unix.Unix_error (e, _, _) ->
          Error (D.classified D.Io_error (Unix.error_message e))))

let read_work_range s offset len =
  let fd = Unix.openfile s.s_work_path [ Unix.O_CLOEXEC; Unix.O_RDONLY ] 0 in
  Fun.protect
    ~finally:(fun () -> Unix.close fd)
    (fun () ->
      ignore (Unix.lseek fd offset Unix.SEEK_SET);
      let buf = Bytes.create len in
      let rec go off =
        if off < len then begin
          let got = Unix.read fd buf off (len - off) in
          if got = 0 then failwith "work file shrank mid-commit";
          go (off + got)
        end
      in
      go 0;
      Bytes.unsafe_to_string buf)

(* Commit the work file to the sealed path.  A pure
   append growth under the journal thresholds appends
   one journal frame (O(delta)); anything else --
   first commit, snapshot rewrite (inode change or
   shrink), journal at/over its compaction threshold,
   or a single delta over the cap -- whole-reseals
   and resets the journal.  A zero-growth commit
   writes nothing.  Either way the ack waits for the
   fsync that lands the sealed bytes. *)
(* Phase 286: refuse to commit over a sealed file
   another writer moved since this session last
   verified or wrote it -- an external append (size
   moved), an external reseal (inode moved, size may
   coincide), or a file created where the session
   opened none.  Before this, only the journal-append
   path compared sizes; the whole-reseal path renamed
   over the external acked state silently, and a
   zero-growth commit acked over it.  A missing file
   under an established session still reseals (the
   work file carries the full state; recreating is
   the recovery), and an empty placeholder where no
   base was opened is overwritten as before.  A
   same-size in-place flip keeps inode and size and
   is not detected here; it is tampering the next
   unseal's authentication refuses, stated as the
   bound (the plaintext digest has no sealed twin
   without hashing the envelope per commit). *)
(* Phase 295: identical-copy rename over the sealed
   file (inode moved, size exact) rebinds instead of
   refusing -- the envelope twin of phase 287.  The
   proof is authentication + state equality, paid
   only on the inode-move commit (a retained envelope
   digest hashed per open/append measurably lifted
   sealed-daemon RSS past the phase229 bound, so
   nothing is retained): the candidate must unseal
   under this session's factors to exactly the acked
   plaintext prefix of the work file, with the same
   derived key (the next journal frame is encrypted
   under it), mode, iters, journal frame count and
   journal bytes (the append seq chain continues),
   no torn tail, and a stat stable across the
   unseal.  A different-content same-size replacement
   fails authentication or equality and keeps the
   phase-286 refusal.  Bounds: FULL_DIGEST=off keeps
   the refusal (operator opted out of full-region
   proof work); torn tails (size past
   [s_sealed_len]) refuse in [sealed_stale] before
   this runs. *)
let sealed_rebind_identical s db_path old_ino =
  if D.env_is_off "OPENCODE_DUCK_FULL_DIGEST"
  then false
  else
    let tmp_path = s.s_work_path ^ ".rebind-tmp" in
    let cleanup () =
      try Unix.unlink tmp_path with Unix.Unix_error _ -> ()
    in
    try
      let before = Unix.stat db_path in
      if
        before.Unix.st_ino = old_ino
        || before.Unix.st_size <> s.s_sealed_len
      then false
      else
        let fd =
          Unix.openfile tmp_path
            [ Unix.O_CLOEXEC; Unix.O_WRONLY; Unix.O_CREAT;
              Unix.O_TRUNC ]
            0o600
        in
        let unsealed =
          Fun.protect
            ~finally:(fun () -> Unix.close fd)
            (fun () ->
              unseal_stream ~passphrase:s.s_passphrase
                ~machine_id:(Some s.s_machine_id) db_path fd)
        in
        let proven =
          match unsealed with
          | Ok (meta, key, Some hdr, file_len) ->
              file_len = s.s_sealed_len
              && meta.jm_torn_bytes = 0
              && meta.jm_plain_bytes = s.s_committed_len
              && meta.jm_journal_frames = s.s_journal_frames
              && meta.jm_journal_bytes = s.s_journal_bytes
              && key = s.s_key && hdr.h_mode = s.s_mode
              && hdr.h_iters = s.s_iters
              &&
              (* plaintext equality with the acked work
                 prefix, streamed in 64KiB chunks *)
              (try
                 let a =
                   Unix.openfile tmp_path
                     [ Unix.O_CLOEXEC; Unix.O_RDONLY ] 0
                 in
                 let b =
                   Unix.openfile s.s_work_path
                     [ Unix.O_CLOEXEC; Unix.O_RDONLY ] 0
                 in
                 Fun.protect
                   ~finally:(fun () ->
                     Unix.close a;
                     Unix.close b)
                   (fun () ->
                     let ba = Bytes.create 65536 in
                     let bb = Bytes.create 65536 in
                     let pos = ref 0 in
                     let eq = ref true in
                     while !eq && !pos < s.s_committed_len do
                       let want =
                         min 65536 (s.s_committed_len - !pos)
                       in
                       let rec fill fd buf got =
                         if got >= want then got
                         else
                           let n =
                             Unix.read fd buf got (want - got)
                           in
                           if n = 0 then got
                           else fill fd buf (got + n)
                       in
                       let ga = fill a ba 0 in
                       let gb = fill b bb 0 in
                       if
                         ga <> want || gb <> want
                         || Bytes.sub ba 0 want
                            <> Bytes.sub bb 0 want
                       then eq := false
                       else pos := !pos + want
                     done;
                     !eq)
               with Unix.Unix_error _ -> false)
          | _ -> false
        in
        cleanup ();
        if not proven then false
        else
          let after = Unix.stat db_path in
          if
            after.Unix.st_ino = before.Unix.st_ino
            && after.Unix.st_size = before.Unix.st_size
            && after.Unix.st_mtime = before.Unix.st_mtime
            && after.Unix.st_ctime = before.Unix.st_ctime
          then begin
            s.s_sealed_ino <- Some before.Unix.st_ino;
            true
          end
          else false
    with Unix.Unix_error _ ->
      cleanup ();
      false

let sealed_stale s db_path =
  match
    try Some (Unix.stat db_path)
    with Unix.Unix_error _ -> None
  with
  | None -> false
  | Some st ->
      if not s.s_has_base then st.Unix.st_size > 0
      else if st.Unix.st_size <> s.s_sealed_len then true
      else
        match s.s_sealed_ino with
        | Some ino when st.Unix.st_ino <> ino ->
            not (sealed_rebind_identical s db_path ino)
        | _ -> false

let commit_work s db_path =
  if sealed_stale s db_path then
    other "sealed file changed under us; reload and retry"
  else
  try
    let st = Unix.stat s.s_work_path in
    let size = st.Unix.st_size in
    (* Phase 301: the phase-286 contract above says a
       missing sealed file under an established
       session reseals (the work file carries the full
       state; recreating is the recovery), but the
       appendable arm below still tried to append a
       journal frame to the absent file and failed
       with a bare ENOENT, and a zero-growth commit
       acked over the absence.  Route missing to the
       whole reseal whatever the delta shape.  (The
       plaintext base refuses instead -- phase 301 in
       Duck_db -- because its lazy rows may exist only
       in the vanished file.) *)
    let sealed_missing =
      s.s_has_base
      &&
      match Unix.stat db_path with
      | _ -> false
      | exception
          Unix.Unix_error ((Unix.ENOENT | Unix.ENOTDIR), _, _) ->
          true
      | exception Unix.Unix_error _ -> false
    in
    let appendable =
      s.s_has_base && s.s_work_ino = Some st.Unix.st_ino
      && size >= s.s_committed_len
    in
    if sealed_missing && s.s_is_mount then
      Error
        (D.classified D.Io_error
           ("attached sealed database file vanished: "
            ^ db_path))
    else if sealed_missing || not appendable then
      reseal_work s db_path
    else
      let delta_len = size - s.s_committed_len in
      if delta_len = 0 then Ok ()
      else if
        delta_len > max_journal_delta_bytes
        || s.s_journal_frames >= s.s_max_journal_frames
        || s.s_journal_bytes >= s.s_max_journal_bytes
      then reseal_work s db_path
      else
        let delta =
          read_work_range s s.s_committed_len delta_len
        in
        append_journal_frame s db_path delta
  with
  | Unix.Unix_error (e, _, _) ->
      Error (D.classified D.Io_error (Unix.error_message e))
  | Failure msg -> other msg

let open_session db_path =
  try
    match config_of_env () with
    | Error _ as e -> e
    | Ok cfg ->
        open_session_with (factors_of_config cfg)
          ~read_only:false db_path
  with Sys_error msg ->
    Error (D.classified D.Io_error msg)

(* Phase 212: attach [path] as schema [name] on [db],
   sealed-aware.  Validation runs before the file is
   touched, so a duplicate / over-cap / same-file attach
   allocates no work dir and probes no factor.  A sealed
   file (or a missing file under a pinned/declared
   mode) gets its own session: the mount db value lives
   on the private work file, the flush hook saves the
   work file and seals the commit to [path] (journal
   frame or whole reseal, fsync before return, exactly
   the main-file commit), and the cleanup hook drops
   the work dir on detach / drop_attachments.  A
   plaintext file mounts through the phase-165 entry
   unchanged.  Every failure -- wrong factor, mode
   mismatch, tampering (the unified corrupt refusal),
   a corrupt inner file, a lost registration race --
   cleans the session up and leaves no half-mounted
   schema, so the same name can retry at once. *)
let attach_mount db ~factors ~name ~path ?(read_only = false) () =
  match D.attach_validate db ~name ~path with
  | Error _ as e -> e
  | Ok () ->
      if read_only && not (Sys.file_exists path) then
        Error
          (D.classified D.Io_error
             ("attach: no such file: " ^ path))
      else
        (match
           (try open_session_with factors ~read_only path
            with Sys_error msg ->
              Error (D.classified D.Io_error msg))
         with
         | Error _ as e -> e
         | Ok None ->
             D.attach_db_classified db ~name ~path ~read_only ()
         | Ok (Some session) ->
             session.s_is_mount <- true;
             let work = session_work_path session in
             let loaded =
               if Sys.file_exists work then D.load_classified work
               else
                 (* fresh sealed mount: create the empty
                    database on the work file and seal it
                    to [path] before registering, so an
                    acked attach means the sealed file
                    exists *)
                 let fresh = D.open_db () in
                 Result.bind (D.save_classified fresh work)
                   (fun () ->
                     Result.map (fun () -> fresh)
                       (commit_work session path))
             in
             (match loaded with
              | Error _ as e ->
                  cleanup_session session;
                  e
              | Ok attached ->
                  let flush attached_db =
                    Result.bind
                      (D.save_classified attached_db work)
                      (fun () -> commit_work session path)
                  in
                  (match
                     D.register_attachment db ~name ~path
                       ~read_only ~attached ~flush
                       ~cleanup:(fun () ->
                         cleanup_session session)
                       ~snap_path:work ()
                   with
                   | Ok () -> Ok ()
                   | Error _ as e ->
                       cleanup_session session;
                       e)))
