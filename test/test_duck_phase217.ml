(* Phase 217: power-loss durability equivalence (torn-write
   injection at every persistence boundary not already
   covered by the phase-193 kill -9 / phase-214 crash-point
   / phase-201 sealed-journal work) and the Windows path
   guard review (separators, drive/UNC forms, reserved
   device names, trailing dot/space, long paths,
   case-insensitive collisions) across duck file, socket,
   attach/mount and derived sidecar/journal/intent paths.

   Torn-write model: a power cut can leave a prefix of an
   append, a zero-filled tail (delayed allocation), a
   complete-length frame whose bytes never landed, or a
   lost directory entry.  Each fixture below simulates one
   shape by truncating / zero-filling / bit-flipping /
   deleting exactly the bytes a cut could lose, then
   reopens: the outcome must be all-old, all-new, or a
   classified refusal that touches nothing -- never a
   silently mixed or silently emptied database.  Real
   power-cut media behaviour and real Windows behaviour
   cannot be verified on this machine and are not claimed;
   the Windows guard logic is verified with synthetic
   path-string fixtures.  Synthetic data only. *)

open Ocaml_opencode_lib
module D = Duck_db
module S = Duck_sealed

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n%!" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n%!" name
  end

let die = function Ok x -> x | Error e -> failwith e
let diec = function Ok x -> x | Error e -> failwith e.D.message

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let read_file path =
  let ic = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in_noerr ic)
    (fun () -> In_channel.input_all ic)

let write_file path contents =
  let oc = open_out_bin path in
  Fun.protect
    ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc contents)

let contains hay needle =
  let n = String.length hay and m = String.length needle in
  let rec go i =
    i + m <= n && (String.sub hay i m = needle || go (i + 1))
  in
  m = 0 || go 0

let seed path =
  let db = D.open_db () in
  die (D.create_table db "t" [ "id"; "body" ]);
  die (D.insert db "t" [ D.Int 1L; D.Text "v1" ]);
  die (D.save db path)

let ids_of db =
  List.map
    (function [ D.Int n; _ ] -> Int64.to_int n | _ -> -1)
    (die (D.select_all db "t"))

let ids path = ids_of (die (D.load path))

let leftovers dir =
  Sys.readdir dir |> Array.to_list
  |> List.filter (fun n ->
         contains n ".duck-txn" || contains n ".duck2pc-")

let kill_at point =
  D.txn_fault_hook :=
    fun p ->
      if p = point then begin
        Unix.kill (Unix.getpid ()) Sys.sigkill;
        exit 99
      end

let crash_commit ~main ~mounts ~point =
  match Unix.fork () with
  | 0 ->
      (try
         kill_at point;
         let db = die (D.load main) in
         List.iter
           (fun (name, path) ->
             die (D.attach_db db ~name ~path ()))
           mounts;
         die (D.insert db "t" [ D.Int 2L; D.Text "v2" ]);
         List.iter
           (fun (name, _) ->
             die
               (D.insert_qualified db (name ^ ".t")
                  [ D.Int 2L; D.Text "v2" ]))
           mounts;
         diec (Duck_client.save_all_embedded db ~main_path:main);
         Unix._exit 0
       with _ -> Unix._exit 3)
  | pid -> ignore (Unix.waitpid [] pid)


(* like crash_commit, but the main participant's save is a
   snapshot rewrite (hard-bound compaction), so phase 214
   backs it up by copy instead of truncate-rollback *)
let crash_commit_copy ~main ~aux ~point =
  match Unix.fork () with
  | 0 ->
      (try
         kill_at point;
         let db = die (D.load main) in
         die (D.attach_db db ~name:"aux" ~path:aux ());
         ignore (D.pragma db "user_version" (Some "7"));
         die (D.insert db "t" [ D.Int 2L; D.Text "v2" ]);
         die (D.insert_qualified db "aux.t" [ D.Int 2L; D.Text "v2" ]);
         diec (Duck_client.save_all_embedded db ~main_path:main);
         Unix._exit 0
       with _ -> Unix._exit 3)
  | pid -> ignore (Unix.waitpid [] pid)

let pass_a = "synthetic-passphrase-alpha-217"

let is_other_error = function
  | Error e -> e.D.kind = D.Other_error
  | Ok _ -> false

let is_corrupt = function
  | Error e -> e.D.kind = D.Corrupt_file
  | Ok _ -> false

let () =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  List.iter
    (fun k -> Unix.putenv k "")
    [ "OPENCODE_DUCK_SEALED_MODE"; "OPENCODE_DUCK_KEY";
      "OPENCODE_DUCK_KEY_FILE"; "DUCK_MACHINE_ID";
      "OPENCODE_KV_DUCK_PATH" ];
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  let dir = temp_dir "duck_phase217" in
  let sub name =
    let d = Filename.concat dir name in
    (try Unix.mkdir d 0o700 with Unix.Unix_error _ -> ());
    d
  in

  (* ---- Windows path guard: write entry points ---- *)
  let d = sub "winwrite" in
  let try_save name =
    let path = Filename.concat d name in
    let db = D.open_db () in
    die (D.create_table db "t" [ "id" ]);
    (D.save_classified db path, path)
  in
  let r, p = try_save "trailing.duck " in
  check "save trailing-space name refused, no file"
    (is_other_error r && not (Sys.file_exists p));
  let r, p = try_save "trailing.duck." in
  check "save trailing-dot name refused, no file"
    (is_other_error r && not (Sys.file_exists p));
  let r, p = try_save "ads:stream.duck" in
  check "save ADS colon name refused, no file"
    (is_other_error r && not (Sys.file_exists p));
  let r, p = try_save "bad|name.duck" in
  check "save invalid-char name refused, no file"
    (is_other_error r && not (Sys.file_exists p));
  let r, p = try_save "bad?name.duck" in
  check "save question-mark name refused, no file"
    (is_other_error r && not (Sys.file_exists p));
  let dotdir = Filename.concat d "dir." in
  (try Unix.mkdir dotdir 0o700 with Unix.Unix_error _ -> ());
  let db = D.open_db () in
  die (D.create_table db "t" [ "id" ]);
  let p = Filename.concat dotdir "ok.duck" in
  check "save under trailing-dot directory refused"
    (is_other_error (D.save_classified db p)
    && not (Sys.file_exists p));
  let r, p = try_save (String.make 211 'a' ^ ".duck") in
  check "save basename without derived-name headroom refused"
    (is_other_error r && not (Sys.file_exists p));
  let r, p = try_save (String.make 210 'a' ^ ".duck") in
  check "save basename at headroom bound succeeds"
    (r = Ok () && Sys.file_exists p);
  List.iter
    (fun name ->
      let r, p = try_save name in
      check ("save portable name ok: " ^ name)
        (r = Ok () && Sys.file_exists p))
    [ "with space.duck"; "COM10.duck"; ".hidden.duck";
      "foo..duck"; "aux.duck" ];

  (* attach: reserved-shape, trailing, case collision *)
  let d = sub "winattach" in
  let main = Filename.concat d "Main.duck" in
  seed main;
  let db = die (D.load main) in
  let lower = Filename.concat d "main.duck" in
  seed lower;
  check "attach case-colliding mount refused"
    (is_other_error (D.attach_db_classified db ~name:"m1" ~path:lower ()));
  let upper = Filename.concat d "UPPER.duck" in
  seed upper;
  check "attach distinct mount ok"
    (D.attach_db_classified db ~name:"up" ~path:upper () = Ok ());
  let upper2 = Filename.concat d "upper.duck" in
  seed upper2;
  check "attach second case-colliding mount refused"
    (is_other_error
       (D.attach_db_classified db ~name:"up2" ~path:upper2 ()));
  let trail = Filename.concat d "mount.duck " in
  check "attach trailing-space path refused, no file"
    (is_other_error
       (D.attach_db_classified db ~name:"tr" ~path:trail ())
    && not (Sys.file_exists trail));

  (* derived destinations: backup / recover / import / dump /
     sqlite export / sealed seal *)
  let d = sub "windst" in
  let src = Filename.concat d "src.duck" in
  seed src;
  let dst = Filename.concat d "backup.duck " in
  check "backup trailing-space destination refused"
    (is_other_error (D.backup_file src dst)
    && not (Sys.file_exists dst));
  let dst = Filename.concat d "recover:ads.duck" in
  check "recover ADS destination refused"
    (is_other_error (D.recover_file src dst)
    && not (Sys.file_exists dst));
  let dump_src = Filename.concat d "in.dump" in
  ignore (Duck_cli.run [ "dump"; src; dump_src ]);
  let dst = Filename.concat d "import|bad.duck" in
  check "import invalid-char destination refused"
    (is_other_error (D.import_dump_file dump_src dst)
    && not (Sys.file_exists dst));
  let dst = Filename.concat d "dump.duck." in
  check "dump trailing-dot destination refused rc=1"
    (Duck_cli.run [ "dump"; src; dst ] = 1
    && not (Sys.file_exists dst));
  let duck = die (D.load src) in
  let dst = Filename.concat d "export?.db" in
  check "sqlite export invalid-char destination refused"
    (is_other_error (Sqlite_file.write_sqlite_file_classified duck dst)
    && not (Sys.file_exists dst));
  let dst = Filename.concat d "sealed.duck " in
  check "seal trailing-space destination refused"
    (is_other_error
       (S.seal_file ~mode:S.None_mode ~passphrase:None
          ~machine_id:None ~iters:1000 src dst)
    && not (Sys.file_exists dst));

  (* socket paths: explicit client socket, serve socket,
     auto-derived socket from an unsafe duck file name *)
  let d = sub "winsock" in
  let bad_sock = Filename.concat d "daemon.sock " in
  (match Duck_client.call "phase217-store" bad_sock "ping" [] with
   | Error e ->
       check "explicit trailing-space socket classified refusal"
         (e.D.kind = D.Other_error && contains e.D.message "windows")
   | Ok _ ->
       check "explicit trailing-space socket classified refusal" false);
  let dbfile = Filename.concat d "ok.duck" in
  seed dbfile;
  let serve_sock = Filename.concat d "serve|bad.sock" in
  let result_file = Filename.concat d "serve-result" in
  (match Unix.fork () with
   | 0 ->
       let r =
         Duck_serve.serve ~db_path:dbfile ~socket_path:serve_sock
           ~busy_timeout_ms:0 ~max_clients:1 ()
       in
       write_file result_file
         (match r with
          | Ok () -> "ok"
          | Error e -> "err " ^ e.D.message);
       Unix._exit 0
   | pid ->
       let exited = ref false in
       for _ = 1 to 100 do
         if not !exited then begin
           match Unix.waitpid [ Unix.WNOHANG ] pid with
           | 0, _ -> Unix.sleepf 0.01
           | _ -> exited := true
           | exception Unix.Unix_error _ -> exited := true
         end
       done;
       if not !exited then begin
         (try Unix.kill pid Sys.sigkill with Unix.Unix_error _ -> ());
         ignore (Unix.waitpid [] pid)
       end;
       check "serve invalid-char socket refused before bind"
         (!exited && Sys.file_exists result_file
         && contains (read_file result_file) "windows"
         && not (Sys.file_exists serve_sock)));
  Unix.putenv "OPENCODE_KV_DUCK_PATH"
    (Filename.concat d "auto.duck ");
  Unix.putenv "OPENCODE_DUCK_DAEMON_AUTO_TIMEOUT_MS" "300";
  Duck_client.disconnect ();
  (match Duck_client.call "phase217-store" "auto" "ping" [] with
   | Error e ->
       check "auto socket from trailing-space duck file refused"
         (contains e.D.message "windows")
   | Ok _ ->
       check "auto socket from trailing-space duck file refused" false);
  Unix.putenv "OPENCODE_KV_DUCK_PATH" "";
  Duck_client.disconnect ();

  (* sealed session open of an unsafe path *)
  let d = sub "winsealed" in
  Unix.putenv "OPENCODE_DUCK_SEALED_MODE" "user-key";
  Unix.putenv "OPENCODE_DUCK_KEY" pass_a;
  let bad = Filename.concat d "sess.duck " in
  (match S.open_session bad with
   | Error e ->
       check "sealed open trailing-space path refused"
         (e.D.kind = D.Other_error && contains e.D.message "windows")
   | Ok None ->
       check "sealed open trailing-space path refused" false
   | Ok (Some session) ->
       S.cleanup_session session;
       check "sealed open trailing-space path refused" false);
  Unix.putenv "OPENCODE_DUCK_SEALED_MODE" "";
  Unix.putenv "OPENCODE_DUCK_KEY" "";

  (* ---- torn plain journal ---- *)
  let d = sub "journal" in
  let path = Filename.concat d "j.duck" in
  seed path;
  let snap_len = (Unix.stat path).Unix.st_size in
  let db = die (D.load path) in
  die (D.insert db "t" [ D.Int 2L; D.Text "v2" ]);
  die (D.save db path);
  let full = read_file path in
  let frame_len = String.length full - snap_len in
  let torn_ok = ref true in
  for cut = 1 to frame_len - 1 do
    write_file path (String.sub full 0 (snap_len + cut));
    match D.load_classified path with
    | Ok db ->
        if ids_of db <> [ 1 ] || D.incomplete_tail_dropped_bytes db <> cut
        then torn_ok := false
    | Error _ -> torn_ok := false
  done;
  check "journal frame truncated at every offset drops to old"
    (!torn_ok && frame_len > 12);
  write_file path full;
  check "journal complete frame replays new" (ids path = [ 1; 2 ]);
  (* zero-filled tail: length header never landed *)
  let zeroed = Bytes.of_string full in
  Bytes.fill zeroed snap_len frame_len '\000';
  write_file path (Bytes.to_string zeroed);
  let before = read_file path in
  check "journal zero-filled tail is corrupt refusal, untouched"
    (is_corrupt (D.load_classified path) && read_file path = before);
  (* complete length, payload zero-filled (delayed alloc) *)
  let zeroed = Bytes.of_string full in
  Bytes.fill zeroed (snap_len + 4) (frame_len - 4) '\000';
  write_file path (Bytes.to_string zeroed);
  check "journal zero payload complete frame is corrupt refusal"
    (is_corrupt (D.load_classified path));
  (* bit flip in payload *)
  let flipped = Bytes.of_string full in
  Bytes.set flipped (snap_len + 6)
    (Char.chr (Char.code (Bytes.get flipped (snap_len + 6)) lxor 1));
  write_file path (Bytes.to_string flipped);
  check "journal bit-flipped frame is corrupt refusal"
    (is_corrupt (D.load_classified path));
  write_file path full;

  (* ---- torn snapshot: never silently partial ---- *)
  let d = sub "snapshot" in
  let path = Filename.concat d "s.duck" in
  seed path;
  let snap = read_file path in
  let snap_ok = ref true in
  List.iter
    (fun cut ->
      write_file path (String.sub snap 0 cut);
      match D.load_classified path with
      | Error e ->
          if e.D.kind <> D.Corrupt_file
             && e.D.kind <> D.Unsupported_file
          then snap_ok := false
      | Ok db -> (
          match D.select_all db "t" with
          | Ok rows -> if rows <> [] then snap_ok := false
          | Error _ -> ()))
    [ 0; 4; 8; 12; 20; String.length snap / 2;
      String.length snap - 1 ];
  check "snapshot truncated at boundaries never yields rows" !snap_ok;
  let flipped = Bytes.of_string snap in
  let mid = String.length snap / 2 in
  Bytes.set flipped mid
    (Char.chr (Char.code (Bytes.get flipped mid) lxor 0xff));
  write_file path (Bytes.to_string flipped);
  check "snapshot bit flip never yields the row silently"
    (match D.load_classified path with
     | Error _ -> true
     | Ok db -> (
         match D.select_all db "t" with
         | Ok rows -> rows = []
         | Error _ -> true));
  write_file path snap;
  check "snapshot intact replays" (ids path = [ 1 ]);

  (* ---- intent / pointer / backup loss shapes ---- *)
  let intent_case name tamper expect =
    let d = sub name in
    let main = Filename.concat d "main.duck" in
    let aux = Filename.concat d "aux.duck" in
    seed main;
    seed aux;
    crash_commit ~main ~mounts:[ ("aux", aux) ] ~point:"saved:aux";
    tamper d main aux;
    expect d main aux
  in
  intent_case "intentlost"
    (fun _ main _ -> Unix.unlink (main ^ ".duck-txn"))
    (fun d _ aux ->
      let before = read_file aux in
      check "lost intent with pointer present refuses, untouched"
        (is_corrupt (D.load_classified aux)
        && read_file aux = before && leftovers d <> []));
  intent_case "ptrtrunc"
    (fun _ main aux ->
      write_file (aux ^ ".duck-txn-ptr")
        (String.sub (main ^ ".duck-txn") 0 10))
    (fun d _ aux ->
      let before = read_file aux in
      check "torn pointer refuses, untouched"
        (is_corrupt (D.load_classified aux)
        && read_file aux = before && leftovers d <> []));
  let d = sub "orphanbackup" in
  let main = Filename.concat d "main.duck" in
  let aux = Filename.concat d "aux.duck" in
  seed main;
  seed aux;
  crash_commit_copy ~main ~aux ~point:"saved:aux";
  Unix.unlink (main ^ ".duck-txn");
  Unix.unlink (aux ^ ".duck-txn-ptr");
  (try Unix.unlink (main ^ ".duck-txn-ptr")
   with Unix.Unix_error _ -> ());
  check "orphan backup alone refuses reopen"
    (is_corrupt (D.load_classified main) && leftovers d <> []);
  (* copy-participant backup torn / bit-flipped *)
  let d = sub "backupflip" in
  let main = Filename.concat d "main.duck" in
  let aux = Filename.concat d "aux.duck" in
  seed main;
  seed aux;
  crash_commit_copy ~main ~aux ~point:"saved:aux";
  List.iter
    (fun n ->
      if contains n ".duck2pc-" then begin
        let p = Filename.concat d n in
        let b = Bytes.of_string (read_file p) in
        if Bytes.length b > 0 then
          Bytes.set b 0
            (Char.chr (Char.code (Bytes.get b 0) lxor 1));
        write_file p (Bytes.to_string b)
      end)
    (Sys.readdir d |> Array.to_list);
  check "bit-flipped backup refuses, intent left"
    (is_corrupt (D.load_classified main) && leftovers d <> []);
  intent_case "intenttrunc"
    (fun _ main _ ->
      let lines =
        String.split_on_char '\n' (read_file (main ^ ".duck-txn"))
      in
      let kept = List.filteri (fun i _ -> i < 4) lines in
      write_file (main ^ ".duck-txn")
        (String.concat "\n" kept ^ "\n"))
    (fun d main _ ->
      check "truncated intent refuses, files left"
        (is_corrupt (D.load_classified main) && leftovers d <> []));
  (* participant torn inside prepared: rollback still lands *)
  intent_case "parttorn"
    (fun _ _ aux ->
      let data = read_file aux in
      write_file aux (String.sub data 0 (String.length data - 3)))
    (fun d main aux ->
      check "torn participant rolls back to all-old"
        (ids main = [ 1 ] && ids aux = [ 1 ] && leftovers d = []));
  (* committed, cleanup partially done by hand *)
  let d = sub "commitcleanup" in
  let main = Filename.concat d "main.duck" in
  let aux = Filename.concat d "aux.duck" in
  seed main;
  seed aux;
  crash_commit ~main ~mounts:[ ("aux", aux) ] ~point:"cleanup";
  List.iter
    (fun n ->
      if contains n ".duck-txn-ptr" || contains n ".duck2pc-" then
        Unix.unlink (Filename.concat d n))
    (Sys.readdir d |> Array.to_list);
  check "committed partial cleanup recovers all-new"
    (ids main = [ 1; 2 ] && ids aux = [ 1; 2 ] && leftovers d = []);

  (* ---- sealed journal torn shapes ---- *)
  let d = sub "sealed" in
  let plain_path = Filename.concat d "plain.duck" in
  seed plain_path;
  let sealed_path = Filename.concat d "sealed.duck" in
  (match
     S.seal_file ~mode:S.User_key ~passphrase:(Some pass_a)
       ~machine_id:None ~iters:1000 plain_path sealed_path
   with
   | Ok () -> ()
   | Error e -> failwith e.D.message);
  Unix.putenv "OPENCODE_DUCK_SEALED_MODE" "user-key";
  Unix.putenv "OPENCODE_DUCK_KEY" pass_a;
  let session =
    match S.open_session sealed_path with
    | Ok (Some s) -> s
    | _ -> failwith "open_session sealed"
  in
  let work = S.session_work_path session in
  let wdb = die (D.load work) in
  die (D.insert wdb "t" [ D.Int 2L; D.Text "v2" ]);
  die (D.save wdb work);
  diec (S.commit_work session sealed_path);
  S.cleanup_session session;
  Unix.putenv "OPENCODE_DUCK_SEALED_MODE" "";
  Unix.putenv "OPENCODE_DUCK_KEY" "";
  let sealed_full = read_file sealed_path in
  let unseal data =
    S.unseal_bytes ~passphrase:(Some pass_a) ~machine_id:None data
  in
  let plain_new = diec (unseal sealed_full) in
  (* find journal frame start by truncating: every cut that
     still unseals must yield the old or the new plaintext *)
  let sealed_ok = ref true in
  let saw_old = ref false in
  for cut = String.length sealed_full - 1 downto 8 do
    match unseal (String.sub sealed_full 0 cut) with
    | Ok plain ->
        if plain = plain_new then ()
        else if contains plain "v1" && not (contains plain "v2")
        then saw_old := true
        else sealed_ok := false
    | Error e ->
        if not (contains e.D.message "not a database") then
          sealed_ok := false
  done;
  check "sealed truncated at every offset: old, new, or unified refusal"
    (!sealed_ok && !saw_old);
  let zeroed = Bytes.of_string sealed_full in
  Bytes.fill zeroed (String.length sealed_full - 40) 40 '\000';
  check "sealed zero-filled journal tail unified refusal or old"
    (match unseal (Bytes.to_string zeroed) with
     | Error e -> contains e.D.message "not a database"
     | Ok plain -> not (contains plain "v2"));
  let flipped = Bytes.of_string sealed_full in
  let at = String.length sealed_full - 5 in
  Bytes.set flipped at
    (Char.chr (Char.code (Bytes.get flipped at) lxor 1));
  check "sealed bit-flipped journal frame unified refusal"
    (match unseal (Bytes.to_string flipped) with
     | Error e -> contains e.D.message "not a database"
     | Ok _ -> false);

  (* ---- FTS sidecar torn / symlink / mode ---- *)
  let d = sub "sidecar" in
  let path = Filename.concat d "fts.duck" in
  let db = D.open_db () in
  die (D.create_table db "docs" [ "id"; "body" ]);
  die (D.insert db "docs" [ D.Int 1L; D.Text "alpha beta" ]);
  die (D.insert db "docs" [ D.Int 2L; D.Text "gamma delta" ]);
  die (D.save db path);
  diec (Duck_fts.create db "docs_fts" "docs" "body" |> Result.map ignore);
  die (D.save db path);
  let search_alpha () =
    match Duck_fts.search_embedded ~db_path:path db "docs_fts" "alpha" 10 with
    | Ok (_, hits) -> List.length hits = 1
    | Error _ -> false
  in
  check "sidecar search baseline" (search_alpha ());
  let sidecar = path ^ ".ftsidx" in
  check "sidecar persisted" (Sys.file_exists sidecar);
  let sidecar_bytes = read_file sidecar in
  write_file sidecar
    (String.sub sidecar_bytes 0 (String.length sidecar_bytes / 2));
  check "sidecar truncated rebuilds correct search" (search_alpha ());
  let flipped = Bytes.of_string sidecar_bytes in
  Bytes.set flipped (Bytes.length flipped - 1)
    (Char.chr (Char.code (Bytes.get flipped (Bytes.length flipped - 1)) lxor 1));
  write_file sidecar (Bytes.to_string flipped);
  check "sidecar bit flip rebuilds correct search" (search_alpha ());
  (* predictable temp symlink must not be followed *)
  let victim = Filename.concat d "victim" in
  write_file victim "sentinel-do-not-clobber";
  let predictable_tmp =
    Printf.sprintf "%s.tmp-%d" sidecar (Unix.getpid ())
  in
  (try Unix.unlink predictable_tmp with Unix.Unix_error _ -> ());
  Unix.symlink victim predictable_tmp;
  let old_umask = Unix.umask 0 in
  let mgr = Duck_fts.create_manager path in
  Duck_fts.forget mgr "docs_fts";
  Unix.umask old_umask |> ignore;
  check "sidecar persist does not follow planted temp symlink"
    (read_file victim = "sentinel-do-not-clobber");
  check "sidecar mode 0600 under umask 0"
    ((Unix.stat sidecar).Unix.st_perm land 0o777 = 0o600);
  (try Unix.unlink predictable_tmp with Unix.Unix_error _ -> ());

  (* ---- atomic-write modes under hostile umask ---- *)
  let d = sub "modes" in
  let old_umask = Unix.umask 0o777 in
  let p1 = Filename.concat d "atomic.bin" in
  let r1 = D.write_atomic p1 "payload" in
  let p2 = Filename.concat d "snap.duck" in
  let db2 = D.open_db () in
  die (D.create_table db2 "t" [ "id" ]);
  let r2 = D.save_classified db2 p2 in
  let p3 = Filename.concat d "export.db" in
  let r3 = Sqlite_file.write_sqlite_file_classified db2 p3 in
  Unix.umask old_umask |> ignore;
  check "write_atomic mode 0600 under umask 0777"
    (r1 = Ok ()
    && (Unix.stat p1).Unix.st_perm land 0o777 = 0o600);
  check "snapshot mode 0600 under umask 0777"
    (r2 = Ok ()
    && (Unix.stat p2).Unix.st_perm land 0o777 = 0o600);
  check "sqlite export mode 0600 under umask 0777"
    (Result.is_ok r3
    && (Unix.stat p3).Unix.st_perm land 0o777 = 0o600);
  (* export temp symlink planted at the predictable name *)
  let victim = Filename.concat d "victim2" in
  write_file victim "sentinel-do-not-clobber";
  let p4 = Filename.concat d "export2.db" in
  Unix.symlink victim
    (Printf.sprintf "%s.tmp-%d" p4 (Unix.getpid ()));
  check "sqlite export ignores planted temp symlink"
    (Result.is_ok (Sqlite_file.write_sqlite_file_classified db2 p4)
    && read_file victim = "sentinel-do-not-clobber"
    && Sys.file_exists p4);


  (* ---- Windows path guard: pure synthetic fixtures ---- *)
  let strict_ok path = D.windows_path_error path = None in
  let strict_bad path = D.windows_path_error path <> None in
  List.iter
    (fun path ->
      check ("windows strict accepts: " ^ path) (strict_ok path))
    [ "foo.duck"; "dir/sub/foo.duck"; "/abs/path/foo.duck";
      "C:\\Users\\op\\foo.duck"; "C:/Users/op/foo.duck";
      "\\\\server\\share\\foo.duck";
      "//server/share/foo.duck";
      "\\\\?\\C:\\very\\long\\foo.duck";
      "COM10.duck"; "console.duck"; ".hidden.duck";
      "foo..duck"; "with space.duck"; "../up.duck";
      "./here.duck"; "a\\b\\c.duck" ];
  List.iter
    (fun path ->
      check ("windows strict refuses: " ^ path) (strict_bad path))
    [ ""; "CON.duck"; "con"; "PRN.txt"; "AUX.duck"; "nul.duck";
      "COM1.duck"; "com9"; "LPT1.duck"; "lpt9.db";
      "CONIN$.duck"; "dir/CON.duck"; "foo.duck "; "foo.duck.";
      "dir./foo.duck"; "dir /foo.duck"; "ads:stream.duck";
      "bad|name.duck"; "bad?name.duck"; "bad*name.duck";
      "bad<name.duck"; "bad>name.duck"; "bad\"name.duck";
      "C:foo.duck"; "C:"; "\\foo.duck";
      "\\\\.\\PhysicalDrive0"; "\\\\serveronly";
      "\\\\?\\relative\\foo.duck";
      String.make 256 'a' ^ ".duck";
      String.make 260 'a' ];
  check "windows strict long total path refused, extended ok"
    (strict_bad
       ("C:\\" ^ String.make 250 'a' ^ "\\foo.duck")
    && strict_ok
         ("\\\\?\\C:\\" ^ String.make 250 'a'
          ^ "\\foo.duck"));
  check "windows headroom bound exact"
    (D.windows_path_error ~headroom:40
       (String.make 210 'a' ^ ".duck")
     = None
    && D.windows_path_error ~headroom:40
         (String.make 211 'a' ^ ".duck")
       <> None);
  check "windows path key folds case and separators"
    (D.windows_path_key "Dir\\Sub\\Foo.DUCK"
     = D.windows_path_key "dir/sub/foo.duck"
    && D.windows_path_key "a/b/../Foo.duck"
       = D.windows_path_key "a/foo.duck"
    && D.windows_path_key "a/foo.duck"
       <> D.windows_path_key "a/bar.duck");
  (* reserved stems: strict check flags them; POSIX write
     enforcement deliberately allows existing names like
     aux.duck (Windows enforces, untested on real
     Windows) *)
  check "reserved stem flagged strict, aux.duck writable on POSIX"
    (strict_bad "aux.duck"
    && (Sys.win32
        || D.validate_write_path "aux.duck" = Ok ()));

  Printf.printf "phase217: %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
