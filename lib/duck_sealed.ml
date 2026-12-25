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
   implemented here. *)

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

let mode_of_byte = function
  | 0 -> Some None_mode
  | 1 -> Some Machine
  | 2 -> Some User_key
  | 3 -> Some Machine_user_key
  | _ -> None

let magic8 = "DUCKDB8\n"
let verifier_plain = "DUCKDB8-VERIFY-OK"
let default_iters = 120_000
let max_iters = 2_000_000

(* The one refusal for every factor/tamper failure. *)
let key_error_message =
  "file is not a database (incorrect key, passphrase, or \
   machine binding)"

let key_error = Error (D.classified D.Corrupt_file key_error_message)
let other message = Error (D.classified D.Other_error message)

let is_sealed_bytes data =
  String.length data >= 8 && String.sub data 0 8 = magic8

let read_file path =
  let ic = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in_noerr ic)
    (fun () -> In_channel.input_all ic)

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

type header = {
  h_mode : mode;
  h_iters : int;
  h_salt : string;
  h_verifier : (string * string * string) option;
  h_header_len : int;
}

let parse_header data =
  if not (is_sealed_bytes data) then key_error
  else if String.length data < 61 then key_error
  else
    match mode_of_byte (Char.code data.[8]) with
    | None -> key_error
    | Some mode ->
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
              h_header_len = 61 + vlen }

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

let seal_bytes ~mode ~passphrase ~machine_id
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
                Buffer.add_char buf (Char.chr (mode_byte mode));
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
                  let emit unit =
                    if not !failed then begin
                      let segment = is_segment_unit unit in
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
                  if !failed then
                    other "sealed mode: frame encryption failed"
                  else Ok (Buffer.contents buf))))

let unseal_bytes ~passphrase ~machine_id data =
  if not (is_sealed_bytes data) then Ok data
  else
    match parse_header data with
    | Error _ as e -> e
    | Ok hdr -> (
        match verify_key hdr ~passphrase ~machine_id with
        | Error _ as e -> e
        | Ok key ->
            let buf = Buffer.create (String.length data) in
            let pos = ref hdr.h_header_len in
            let n = String.length data in
            let err = ref false in
            while (not !err) && !pos < n do
              if !pos + 9 > n then err := true
              else begin
                let flags = Char.code data.[!pos] in
                let orig_len = get_u32 data (!pos + 1) in
                let stored_len = get_u32 data (!pos + 5) in
                pos := !pos + 9;
                let encrypted = flags land 2 <> 0 in
                let compressed = flags land 1 <> 0 in
                if
                  flags land lnot 7 <> 0 || orig_len < 0
                  || stored_len < 0
                  || encrypted <> (key <> None)
                then err := true
                else begin
                  let nonce_tag =
                    if encrypted then begin
                      if !pos + 28 > n then None
                      else
                        let nonce = String.sub data !pos 12 in
                        let tag = String.sub data (!pos + 12) 16 in
                        pos := !pos + 28;
                        Some (nonce, tag)
                    end
                    else None
                  in
                  if encrypted && nonce_tag = None then err := true
                  else if !pos + stored_len > n then err := true
                  else begin
                    let stored = String.sub data !pos stored_len in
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
                          else if String.length body = orig_len
                          then Some body
                          else None
                        in
                        match unit with
                        | Some u -> Buffer.add_string buf u
                        | None -> err := true)
                  end
                end
              end
            done;
            if !err then key_error else Ok (Buffer.contents buf))

type info = {
  info_mode : mode option; (* None = plaintext file *)
  info_iters : int;
  info_frames : int;
  info_compressed : int;
  info_bytes : int;
}

let info_bytes data =
  if not (is_sealed_bytes data) then
    Ok
      { info_mode = None; info_iters = 0; info_frames = 0;
        info_compressed = 0; info_bytes = String.length data }
  else
    match parse_header data with
    | Error _ as e -> e
    | Ok hdr ->
        let pos = ref hdr.h_header_len in
        let n = String.length data in
        let frames = ref 0 and comp = ref 0 and bad = ref false in
        while (not !bad) && !pos < n do
          if !pos + 9 > n then bad := true
          else begin
            let flags = Char.code data.[!pos] in
            let stored_len = get_u32 data (!pos + 5) in
            pos :=
              !pos + 9 + (if flags land 2 <> 0 then 28 else 0);
            if stored_len < 0 || !pos + stored_len > n then
              bad := true
            else begin
              incr frames;
              if flags land 1 <> 0 then incr comp;
              pos := !pos + stored_len
            end
          end
        done;
        if !bad then key_error
        else
          Ok
            { info_mode = Some hdr.h_mode;
              info_iters = hdr.h_iters; info_frames = !frames;
              info_compressed = !comp; info_bytes = n }

let seal_file ~mode ~passphrase ~machine_id ?iters src dst =
  try
    let plain = read_file src in
    match seal_bytes ~mode ~passphrase ~machine_id ?iters plain with
    | Error _ as e -> e
    | Ok sealed -> D.write_atomic dst sealed
  with Sys_error msg ->
    Error (D.classified D.Io_error msg)

let unseal_file ~passphrase ~machine_id src dst =
  try
    let data = read_file src in
    match unseal_bytes ~passphrase ~machine_id data with
    | Error _ as e -> e
    | Ok plain -> D.write_atomic dst plain
  with Sys_error msg ->
    Error (D.classified D.Io_error msg)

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
          else Ok (Some trimmed)
        with Sys_error _ ->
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
}

let session_mode s = s.s_mode
let session_work_path s = s.s_work_path

let make_tmp_dir db_path =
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
        [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ]
        0o600
    in
    Fun.protect
      ~finally:(fun () -> Unix.close fd)
      (fun () ->
        let bytes = Bytes.of_string plain in
        let rec go off =
          if off < Bytes.length bytes then
            go (off + Unix.write fd bytes off (Bytes.length bytes - off))
        in
        go 0;
        Unix.fsync fd);
    Ok ()
  with Unix.Unix_error (e, _, _) ->
    Error (D.classified D.Io_error (Unix.error_message e))

(* Decide sealed vs plaintext for [db_path] and, when
   sealed, verify the factors by unsealing into the
   work file.  The header is authoritative: an
   existing sealed file stays sealed (env mode, when
   set, must match it -- mismatch is the unified key
   error); an existing plaintext file stays plaintext
   even when a sealed mode is configured (no silent
   conversion either way; [duck seal] converts
   explicitly); a missing file is created sealed only
   when a non-none mode is configured. *)
let open_session_inner db_path =
  match config_of_env () with
  | Error _ as e -> e
  | Ok cfg -> (
      let existing =
        if Sys.file_exists db_path then Some (read_file db_path)
        else None
      in
      match existing with
      | Some data when is_sealed_bytes data -> (
          match parse_header data with
          | Error _ as e -> e
          | Ok hdr ->
              if
                cfg.cfg_mode <> None
                && cfg.cfg_mode <> Some hdr.h_mode
              then key_error
              else
                (* verify before allocating anything *)
                match
                  unseal_bytes ~passphrase:cfg.cfg_passphrase
                    ~machine_id:(Some cfg.cfg_machine_id) data
                with
                | Error _ as e -> e
                | Ok plain -> (
                    match make_tmp_dir db_path with
                    | Error _ as e -> e
                    | Ok tmp_dir ->
                        let s =
                          { s_mode = hdr.h_mode;
                            s_passphrase = cfg.cfg_passphrase;
                            s_machine_id = cfg.cfg_machine_id;
                            s_tmp_dir = tmp_dir;
                            s_work_path =
                              Filename.concat tmp_dir "work.duck" }
                        in
                        (match write_work s plain with
                         | Ok () -> Ok (Some s)
                         | Error _ as e ->
                             cleanup_session s;
                             e)))
      | Some _ -> Ok None
      | None -> (
          match cfg.cfg_mode with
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
                         { s_mode = mode;
                           s_passphrase = cfg.cfg_passphrase;
                           s_machine_id = cfg.cfg_machine_id;
                           s_tmp_dir = tmp_dir;
                           s_work_path =
                             Filename.concat tmp_dir "work.duck" })))

(* Re-unseal the sealed file into the work file (the
   daemon's reload / rollback path). *)
let reload_work s db_path =
  try
    let data = read_file db_path in
    match
      unseal_bytes ~passphrase:s.s_passphrase
        ~machine_id:(Some s.s_machine_id) data
    with
    | Error _ as e -> e
    | Ok plain -> write_work s plain
  with Sys_error msg ->
    Error (D.classified D.Io_error msg)

(* Seal the work file back over [db_path] atomically
   (temp + fsync + rename + dir fsync, 0600), so a
   crash leaves either the old or the new sealed
   file, never a torn one.  Fresh salt/nonces per
   commit. *)
let commit_work s db_path =
  try
    let plain = read_file s.s_work_path in
    match
      seal_bytes ~mode:s.s_mode ~passphrase:s.s_passphrase
        ~machine_id:(Some s.s_machine_id) plain
    with
    | Error _ as e -> e
    | Ok sealed -> D.write_atomic db_path sealed
  with Sys_error msg ->
    Error (D.classified D.Io_error msg)

let open_session db_path =
  try open_session_inner db_path
  with Sys_error msg ->
    Error (D.classified D.Io_error msg)
