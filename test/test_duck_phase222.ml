(* Phase 222: memory -- baseline composition and module
   splits.  The FTS5 tokenizer block moved verbatim from
   Sqlite_file to Duck_tokenizer (Sqlite_file keeps
   aliases under the historical names), and the
   identify-checked daemon stop core moved from
   Duck_client to Duck_serve (Duck_client wraps it with
   its cache bookkeeping and registers the wrapper, so
   Duck_cli reaches the wrapped version in a process
   that links the client and the core directly in the
   standalone duck binary, which links no client).
   These fixtures pin the semantics that must not move:
   tokenizer results through both names, unicode61
   options type identity across the alias, stop of a
   real daemon, wrong-db refusal leaving the daemon
   running, and no-daemon explicit error.  Synthetic
   data only. *)

open Ocaml_opencode_lib

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n%!" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n%!" name
  end

let tmpdir label =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck222-%s-%d" label (Unix.getpid ()))
  in
  (try Unix.mkdir base 0o700 with Unix.Unix_error _ -> ());
  base

let wait_socket sock =
  let rec go n =
    if Sys.file_exists sock then true
    else if n = 0 then false
    else begin
      Unix.sleepf 0.05;
      go (n - 1)
    end
  in
  go 100

let () =
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  (* ---- tokenizer: one semantics, two names ---- *)
  let words =
    [
      "running"; "relational"; "caresses"; "ponies"; "ties";
      "feed"; "agreed"; "disabled"; "matting"; "mating";
      "meeting"; "milling"; "messing"; "meetings"; "a"; "ab";
    ]
  in
  check "porter stem identical via both names"
    (List.for_all
       (fun w ->
         Duck_tokenizer.fts_porter_stem w
         = Sqlite_file.fts_porter_stem w)
       words);
  check "porter known stems"
    (Duck_tokenizer.fts_porter_stem "caresses" = "caress"
    && Duck_tokenizer.fts_porter_stem "ponies" = "poni"
    && Duck_tokenizer.fts_porter_stem "running" = "run");
  let opts : Duck_tokenizer.unicode61_options =
    {
      Duck_tokenizer.u61_remove_diacritics = 1;
      u61_categories = None;
      u61_overrides = [];
    }
  in
  (* the Sqlite_file alias is the same type: a value
     built through one name reads through the other *)
  let opts' : Sqlite_file.unicode61_options = opts in
  check "unicode61 options alias is one type"
    (opts'.Sqlite_file.u61_remove_diacritics = 1
    && opts'.Sqlite_file.u61_categories = None);
  check "unicode61 is_token identical via both names"
    (List.for_all
       (fun cp ->
         Duck_tokenizer.fts_unicode61_is_token opts cp
         = Sqlite_file.fts_unicode61_is_token opts' cp)
       [ 0x61; 0x30; 0x20; 0xe9; 0x4e2d; 0x300; 0x1f600 ]);
  check "fold identical via both names"
    (List.for_all
       (fun (rd, cp) ->
         Duck_tokenizer.fts_fold_cp rd cp
         = Sqlite_file.fts_fold_cp rd cp)
       [ (0, 0xc9); (1, 0xe9); (2, 0x1ea1); (1, 0x41) ]);
  check "categories entry validation identical"
    (List.for_all
       (fun e ->
         Duck_tokenizer.fts_categories_entry_ok e
         = Sqlite_file.fts_categories_entry_ok e)
       [ "L*"; "Lu"; "XX"; "L"; "Luu"; "" ]);
  check "override chars validation identical"
    (List.for_all
       (fun s ->
         Duck_tokenizer.fts_override_chars_ok s
         = Sqlite_file.fts_override_chars_ok s)
       [ "abc"; ""; "\xc3\xa9" ]);
  let buf = Buffer.create 8 in
  Duck_tokenizer.fts_utf8_encode buf 0x4e2d;
  check "utf8 encode/decode round trip"
    (Duck_tokenizer.fts_utf8_decode (Buffer.contents buf) 0
     = (0x4e2d, 3)
    && Sqlite_file.fts_utf8_decode (Buffer.contents buf) 0
       = (0x4e2d, 3));
  check "trigram decode identical via both names"
    (Duck_tokenizer.fts_trigram_decode "\xff\xfe" 0
     = Sqlite_file.fts_trigram_decode "\xff\xfe" 0);
  (* ---- daemon stop core + registered wrapper ---- *)
  (* shutdown is only enabled for a daemon process, so
     fork real serve processes (phase-191 shape) *)
  let fork_daemon db sock =
    match Unix.fork () with
    | 0 ->
        (try ignore (Unix.setsid ()) with Unix.Unix_error _ -> ());
        ignore
          (Duck_serve.serve ~db_path:db ~socket_path:sock
             ~busy_timeout_ms:0 ~max_clients:4
             ~install_signal_handlers:true ());
        exit 0
    | pid -> pid
  in
  let dir = tmpdir "stop" in
  let db = Filename.concat dir "a.duck" in
  let sock = db ^ ".sock" in
  let pid = fork_daemon db sock in
  check "daemon socket appears" (wait_socket sock);
  (* wrong-db: stop addressed at another file whose
     derived socket is this daemon's must refuse and
     leave the daemon running.  Point [other] at the
     same socket by symlinking the derived name. *)
  let other = Filename.concat dir "other.duck" in
  (try Unix.symlink sock (other ^ ".sock")
   with Unix.Unix_error _ -> ());
  (match Duck_serve.stop_daemon_file other with
   | Error e ->
       check "wrong-db stop refused, daemon left running"
         (Sys.file_exists sock
         && String.length e.Duck_db.message > 0)
   | Ok () -> check "wrong-db stop refused" false);
  check "daemon still answers after wrong-db refusal"
    (match Duck_serve.connect_tagged sock (Some db) with
     | Duck_serve.Connected client ->
         let ok =
           match Duck_serve.call client "stats" [] with
           | Ok _ -> true
           | Error _ -> false
         in
         (try Duck_serve.close_client client
          with Unix.Unix_error _ -> ());
         ok
     | _ -> false);
  (* the registered wrapper (Duck_client is linked into
     this test binary) stops it through Duck_cli's
     entry, exactly as embedded ococ does *)
  (match Duck_serve.stop_daemon_file db with
   | Ok () ->
       check "stop via Duck_serve dispatch (client wrapper)"
         (not (Sys.file_exists sock))
   | Error e ->
       Printf.printf "stop error: %s\n%!" e.Duck_db.message;
       check "stop via Duck_serve dispatch (client wrapper)" false);
  ignore (Unix.waitpid [] pid);
  check "second stop is an explicit error, not Ok"
    (match Duck_serve.stop_daemon_file db with
     | Error _ -> true
     | Ok () -> false);
  check "client wrapper agrees after stop"
    (match Duck_client.stop_daemon_file db with
     | Error _ -> true
     | Ok () -> false);
  (* core directly, no wrapper: a fresh daemon stopped
     through stop_daemon_file_core, the standalone
     duck binary's path *)
  let db2 = Filename.concat dir "b.duck" in
  let sock2 = db2 ^ ".sock" in
  let pid2 = fork_daemon db2 sock2 in
  check "second daemon socket appears" (wait_socket sock2);
  (match Duck_serve.stop_daemon_file_core db2 with
   | Ok () ->
       check "stop via core directly"
         (not (Sys.file_exists sock2))
   | Error e ->
       Printf.printf "core stop error: %s\n%!" e.Duck_db.message;
       check "stop via core directly" false);
  ignore (Unix.waitpid [] pid2);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
