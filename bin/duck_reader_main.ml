(* Phase 227: the slim read-only [duck-reader]
   binary, shipped beside [duck] (package/bin/
   {opencode,duck,duck-reader,sqrequest}).

   Why it exists: the full duck daemon links serve +
   fts + sealed + cli on top of Duck_db.  OCaml runs
   every linked module's initialiser at startup, so
   those modules' text and frametable (.data) pages
   are resident even for a hello / open / point query
   -- measured about 700-850 KiB of the daemon's peak
   (phase 226 reader prototype: point query 4128-4372
   KiB against the daemon's 4792, descriptors 11573
   against 15044).  This binary links only Duck_db's
   read path (no Duck_serve / Duck_fts / Duck_sealed /
   Duck_cli / Duck_client; test_duck_phase227 checks
   the linked symbol surface and an RSS budget), the
   way a read-only sqlite connection does not carry
   the writer's machinery.

   Semantics, honestly bounded:
   - Read-only snapshot: the file is loaded once at
     open (missing file = empty db, in memory only).
     Writes another process lands afterwards are NOT
     seen; reopen to refresh.  Nothing here ever
     writes the db file, takes the daemon lock, or
     runs transaction recovery -- a pending cross-file
     commit beside the file is left for the full duck
     to recover, and the snapshot may therefore be
     the pre-commit state.
   - Sealed (encrypted) files are refused classified
     [unsupported] by the loader: use the full [duck]
     binary.  Same for attached/qualified tables, FTS
     and every write op: refused, never silently
     approximated.
   - [serve] speaks the daemon frame protocol subset
     (hello/ping/identify/stats/row_get/row_list/
     row_list_stream/close/shutdown) so existing
     frame clients can point at it for reads; other
     ops get an [unsupported] error frame.  One
     connection at a time; further connections queue
     in the listen backlog.
   - One-shot [open]/[get]/[list] print tab-separated
     rows for shell use.

   Routing: Duck_client.resolve_reader_exe finds this
   binary (OPENCODE_DUCK_READER_EXE, else the sibling
   of the running executable); absence is not an
   error -- callers fall back to the full duck daemon
   and say so.  Auto-spawn for writes never uses the
   reader.

   Phase 228: ococ internal pure snapshot reads route
   here through a long-lived worker (one per client
   process, restarted by the client after a crash).
   The worker exits itself after
   OPENCODE_DUCK_READER_IDLE_MS without a request
   (default 60000; 0 or invalid = never), so a
   read-mostly process does not pin the snapshot
   forever; the client's next read respawns it at the
   then-current file generation.

   Phase 229: [reload] op reloads the snapshot in
   place when the file generation moved (write-after-
   read), saving kill+spawn+link+ctor; a failed
   reload keeps the old snapshot and returns the
   classified error, and the client falls back to
   restart/daemon exactly as before. *)

module D = Ocaml_opencode_lib.Duck_db

let help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Duck database -- slim read-only reader";
      "  (snapshot at open; writes by others are not seen;";
      "   sealed files and write ops need the full duck)";
      "";
      "USAGE";
      "  duck-reader serve <db> <socket>";
      "  duck-reader open <db>";
      "  duck-reader get <db> <table> <column> <value>";
      "  duck-reader list <db> <table>";
      "";
    ]

let cell_to_field = function
  | D.Null -> "N"
  | D.Int i -> "I" ^ Int64.to_string i
  | D.Text s -> "T" ^ s

let cell_of_field f =
  if f = "N" then Ok D.Null
  else if String.length f > 1 && f.[0] = 'I' then
    match
      Int64.of_string_opt (String.sub f 1 (String.length f - 1))
    with
    | Some i -> Ok (D.Int i)
    | None -> Error ("bad int cell: " ^ f)
  else if String.length f >= 1 && f.[0] = 'T' then
    Ok (D.Text (String.sub f 1 (String.length f - 1)))
  else Error ("bad cell field: " ^ f)

let cell_to_string = function
  | D.Null -> "NULL"
  | D.Int i -> Int64.to_string i
  | D.Text s -> s

(* Snapshot load: missing file is an empty db (never
   created); anything else goes through the classified
   loader, which refuses sealed/foreign formats. *)
let load_snapshot path =
  if Sys.file_exists path then D.load_classified path
  else Ok (D.open_db ())

let print_error e =
  prerr_string
    ("duck-reader: " ^ D.error_kind_to_string e.D.kind ^ ": "
   ^ e.D.message ^ "\n");
  flush stderr

(* ---- frame codec (daemon protocol subset) ---- *)

let put_u32 buf n =
  Buffer.add_char buf (Char.chr ((n lsr 24) land 0xff));
  Buffer.add_char buf (Char.chr ((n lsr 16) land 0xff));
  Buffer.add_char buf (Char.chr ((n lsr 8) land 0xff));
  Buffer.add_char buf (Char.chr (n land 0xff))

let write_all fd s =
  let rec go off =
    if off < String.length s then
      go (off + Unix.write_substring fd s off (String.length s - off))
  in
  go 0

(* Written field by field: a list chunk frame is about
   100 KiB and materialising it as one string first
   cost a second copy on the read peak. *)
let write_frame fd fields =
  let payload_len =
    List.fold_left (fun acc f -> acc + 4 + String.length f) 0 fields
  in
  let hdr = Buffer.create 8 in
  put_u32 hdr payload_len;
  write_all fd (Buffer.contents hdr);
  List.iter
    (fun f ->
      Buffer.clear hdr;
      put_u32 hdr (String.length f);
      write_all fd (Buffer.contents hdr);
      write_all fd f)
    fields

let read_exact fd buf off len =
  let rec go got =
    if got = len then true
    else
      match Unix.read fd buf (off + got) (len - got) with
      | 0 -> false
      | r -> go (got + r)
  in
  go 0

let u32_at buf i =
  (Char.code (Bytes.get buf i) lsl 24)
  lor (Char.code (Bytes.get buf (i + 1)) lsl 16)
  lor (Char.code (Bytes.get buf (i + 2)) lsl 8)
  lor Char.code (Bytes.get buf (i + 3))

let max_frame_bytes = 256 * 1024 * 1024

(* [None] on clean EOF at a frame boundary. *)
let read_frame fd =
  let hdr = Bytes.create 4 in
  if not (read_exact fd hdr 0 4) then None
  else
    let n = u32_at hdr 0 in
    if n < 0 || n > max_frame_bytes then
      raise (Failure "frame over size bound")
    else
      let payload = Bytes.create n in
      if not (read_exact fd payload 0 n) then
        raise (Failure "truncated frame")
      else
        let rec fields i acc =
          if i = n then List.rev acc
          else if i + 4 > n then raise (Failure "truncated field")
          else
            let len = u32_at payload i in
            if len < 0 || i + 4 + len > n then
              raise (Failure "truncated field")
            else
              fields (i + 4 + len)
                (Bytes.sub_string payload (i + 4) len :: acc)
        in
        Some (fields 0 [])

let unsupported op =
  Error
    (D.classified D.Unsupported_file
       ("read-only reader: op not supported: " ^ op
      ^ " (use the full duck binary)"))

let other message = Error (D.classified D.Other_error message)

let stats_payload db =
  let tables = D.table_names db in
  Ok
    (string_of_int (List.length tables)
    :: List.concat_map
         (fun name ->
           [ name; string_of_int (D.table_row_count db name) ])
         tables)

let row_get_payload db table nkeys_s rest =
  match int_of_string_opt nkeys_s with
  | Some 1 -> (
      match rest with
      | [ col; cell ] -> (
          match cell_of_field cell with
          | Error m -> other m
          | Ok key -> (
              match D.lookup_by_classified db table col key with
              | Error e -> Error e
              | Ok [] -> Ok [ "0" ]
              | Ok (row :: _) ->
                  Ok
                    ("1" :: string_of_int (List.length row)
                    :: List.map cell_to_field row)))
      | _ -> other "row_get needs nkeys col/cell pairs")
  | _ -> unsupported "row_get (multi-key)"

let idle_timeout_s () =
  match Sys.getenv_opt "OPENCODE_DUCK_READER_IDLE_MS" with
  | Some raw -> (
      match int_of_string_opt (String.trim raw) with
      | Some ms when ms > 0 ->
          float_of_int (min ms 86_400_000) /. 1000.0
      | _ -> -1.0)
  | None -> 60.0

(* [true] when [fd] is readable within the idle bound;
   [false] = idle-expired, the worker exits.  A
   negative bound waits forever (pre-228 shape). *)
let wait_readable fd =
  let timeout = idle_timeout_s () in
  if timeout < 0.0 then true
  else
    match Unix.select [ fd ] [] [] timeout with
    | [], _, _ -> false
    | _ -> true
    | exception Unix.Unix_error _ -> true

let serve db_path socket_path =
  if String.length socket_path > 100 then begin
    prerr_string "duck-reader: socket path too long\n";
    1
  end
  else
    match load_snapshot db_path with
    | Error e ->
        print_error e;
        1
    | Ok db0 -> (
        let db = ref db0 in
        (match D.unlink_stale_socket socket_path with
         | Ok () -> ()
         | Error e ->
             print_error e;
             exit 1);
        let listen_fd = Unix.socket Unix.PF_UNIX Unix.SOCK_STREAM 0 in
        Unix.bind listen_fd (Unix.ADDR_UNIX socket_path);
        (* Phase 313: HUP/QUIT/XCPU clean exit, same
           rationale as the daemon/helper: no stale
           socket, no SIGQUIT core dump of the snapshot
           rows.  The client respawns the reader on the
           next snapshot read.  TERM/INT keep the
           default disposition (the client's stop path
           owns those). *)
        let on_signal _ =
          ignore (D.unlink_stale_socket socket_path);
          exit 0
        in
        Sys.set_signal Sys.sighup (Sys.Signal_handle on_signal);
        Sys.set_signal Sys.sigquit (Sys.Signal_handle on_signal);
        Sys.set_signal Sys.sigxcpu (Sys.Signal_handle on_signal);
        Unix.listen listen_fd 16;
        let shutdown = ref false in
        while not !shutdown do
          if not (wait_readable listen_fd) then shutdown := true
          else
          let fd, _ = Unix.accept listen_fd in
          let greeted = ref false in
          let keep = ref true in
          (try
             while !keep do
               if not (wait_readable fd) then begin
                 keep := false;
                 shutdown := true
               end
               else
               match read_frame fd with
               | None -> keep := false
               | Some (id :: op :: args) -> (
                   (* Phase 312: allocation failure serving
                      a read is a classified error frame,
                      not a dead reader process.  The
                      snapshot is read-only and a failed
                      reload keeps the old snapshot, so
                      the reader stays up; a streamed
                      reply may already have sent chunks,
                      and the error frame is its valid
                      terminator. *)
                   try
                   let reply =
                     if not !greeted then
                       if op = "hello" then
                         match args with
                         | [ "1" ] ->
                             greeted := true;
                             Some (Ok [ "duck-daemon/1"; "proto=1" ])
                         | _ ->
                             Some
                               (Error
                                  (D.classified D.Unsupported_file
                                     "unsupported protocol version \
                                      (want 1)"))
                       else
                         Some
                           (Error
                              (D.classified D.Unsupported_file
                                 "hello required before other ops"))
                     else
                       match (op, args) with
                       | "hello", _ -> Some (other "already greeted")
                       | "ping", [] -> Some (Ok [ "pong" ])
                       | "identify", [] -> Some (Ok [ db_path ])
                       | "reload", [] -> (
                           match load_snapshot db_path with
                           | Ok fresh ->
                               db := fresh;
                               Some
                                 (Ok
                                    [
                                      "reloaded";
                                      string_of_int
                                        (List.length
                                           (D.table_names fresh));
                                    ])
                           | Error e -> Some (Error e))
                       | "stats", [] -> Some (stats_payload !db)
                       | "row_get", table :: nkeys :: rest ->
                           Some (row_get_payload !db table nkeys rest)
                       | "row_list", [ table ] -> (
                           match D.select_all_classified !db table with
                           | Error e -> Some (Error e)
                           | Ok rows ->
                               let ncols =
                                 match rows with
                                 | [] -> 0
                                 | r :: _ -> List.length r
                               in
                               Some
                                 (Ok
                                    (string_of_int (List.length rows)
                                    :: string_of_int ncols
                                    :: List.concat_map
                                         (List.map cell_to_field)
                                         rows)))
                       | "row_list_stream", [ table ] ->
                           (* streamed chunks, then the ok frame;
                              [None] means already written *)
                           let chunk = ref [] in
                           let chunk_rows = ref 0 in
                           let ncols =
                             ref
                               (match D.table_columns !db table with
                                | Some cols -> List.length cols
                                | None -> 0)
                           in
                           let flush () =
                             if !chunk_rows > 0 then begin
                               write_frame fd
                                 (id :: "chunk"
                                 :: string_of_int !chunk_rows
                                 :: string_of_int !ncols
                                 :: List.concat (List.rev !chunk));
                               chunk := [];
                               chunk_rows := 0
                             end
                           in
                           (match
                              D.fold_rows_classified !db table 0
                                (fun total row ->
                                  if !ncols = 0 then
                                    ncols := List.length row;
                                  chunk :=
                                    List.map cell_to_field row
                                    :: !chunk;
                                  incr chunk_rows;
                                  if !chunk_rows >= 128 then flush ();
                                  total + 1)
                            with
                            | Ok total ->
                                flush ();
                                write_frame fd
                                  [
                                    id;
                                    "ok";
                                    string_of_int total;
                                    string_of_int !ncols;
                                  ]
                            | Error e ->
                                flush ();
                                write_frame fd
                                  [
                                    id;
                                    "err";
                                    D.error_kind_to_string e.D.kind;
                                    e.D.message;
                                  ]);
                           None
                       | "close", [] ->
                           keep := false;
                           Some (Ok [])
                       | "shutdown", [] ->
                           keep := false;
                           shutdown := true;
                           Some (Ok [ "shutting down" ])
                       | _ -> Some (unsupported op)
                   in
                   (match reply with
                    | None -> ()
                    | Some (Ok payload) ->
                        write_frame fd (id :: "ok" :: payload)
                    | Some (Error e) ->
                        write_frame fd
                          [
                            id;
                            "err";
                            D.error_kind_to_string e.D.kind;
                            e.D.message;
                          ])
                   with (Out_of_memory | Stack_overflow) as exn ->
                     (try
                        Gc.compact ();
                        write_frame fd
                          [ id; "err";
                            (match exn with
                             | Out_of_memory ->
                                 "out-of-memory"
                             | _ -> "other");
                            (match exn with
                             | Out_of_memory ->
                                 "out of memory in reader"
                             | _ ->
                                 "stack overflow in reader") ]
                      with _ -> ()))
               | Some _ ->
                   write_frame fd
                     [ "0"; "err"; "other"; "malformed request frame" ]
             done
           with
           | Unix.Unix_error _ | Failure _ -> ()
           | Out_of_memory | Stack_overflow ->
               (* frame read/decode OOM: drop this
                  connection, reader stays up *)
               ());
          (try Unix.close fd with Unix.Unix_error _ -> ())
        done;
        ignore (D.unlink_stale_socket socket_path);
        0)

let one_shot_open path =
  match load_snapshot path with
  | Error e ->
      print_error e;
      1
  | Ok db ->
      List.iter
        (fun name ->
          print_string
            (name ^ "\t"
            ^ string_of_int (D.table_row_count db name)
            ^ "\n"))
        (D.table_names db);
      flush stdout;
      0

let one_shot_get path table column value =
  match load_snapshot path with
  | Error e ->
      print_error e;
      1
  | Ok db -> (
      match D.lookup_by_classified db table column (D.Text value) with
      | Error e ->
          print_error e;
          1
      | Ok [] -> 1
      | Ok rows ->
          List.iter
            (fun row ->
              print_string
                (String.concat "\t" (List.map cell_to_string row)
                ^ "\n"))
            rows;
          flush stdout;
          0)

let one_shot_list path table =
  match load_snapshot path with
  | Error e ->
      print_error e;
      1
  | Ok db -> (
      match
        D.fold_rows_classified db table 0 (fun total row ->
            print_string
              (String.concat "\t" (List.map cell_to_string row)
              ^ "\n");
            total + 1)
      with
      | Error e ->
          print_error e;
          1
      | Ok _ ->
          flush stdout;
          0)

let () =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  (* Same GC tuning as the duck daemon (bin/duck_main.ml):
     small minor heap + tight space overhead keep the
     read peak down; explicit OCAMLRUNPARAM wins. *)
  (match Sys.getenv_opt "OCAMLRUNPARAM" with
   | Some _ -> ()
   | None ->
       Gc.set
         {
           (Gc.get ()) with
           Gc.space_overhead = 7;
           Gc.max_overhead = 500;
           Gc.minor_heap_size = 2048;
         });
  (* Second cold-page pass (the constructor ran the
     first before module init); mask knob as in duck. *)
  ignore
    (D.drop_cold_pages_mask
       (match Sys.getenv_opt "OPENCODE_DUCK_DROP_MASK" with
        | Some m -> (
            match int_of_string_opt m with
            | Some n -> n
            | None -> -1)
        | None -> -1));
  let args = Array.to_list Sys.argv |> List.tl in
  let code =
    try
    match args with
    | [ "serve"; db; socket ] -> serve db socket
    | [ "open"; db ] -> one_shot_open db
    | [ "get"; db; table; column; value ] ->
        one_shot_get db table column value
    | [ "list"; db; table ] -> one_shot_list db table
    | [ ("--help" | "-h" | "help") ] ->
        print_string help;
        flush stdout;
        0
    | _ ->
        prerr_string help;
        1
    with
    | Out_of_memory ->
        prerr_string "duck-reader: out-of-memory: out of memory\n";
        flush stderr;
        1
    | Stack_overflow ->
        prerr_string
          "duck-reader: other: stack overflow\n";
        flush stderr;
        1
  in
  exit code
