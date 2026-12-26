(* Phase 214: cross-file two-phase commit.

   Phase 209/210/212 left one honest bound: commit saved
   each file in turn, so a crash between participant
   saves left one file new and another old (red fixture
   before this phase: mounts-first save, kill -9, reopen
   main=[1] aux=[1;2]).  This phase wraps a multi-dirty
   commit in an intent log ([<main>.duck-txn] preparing
   -> prepared -> committed, pointer file beside each
   participant, pre-commit backup or truncate-rollback
   per participant): crash before the commit marker
   recovers every participant to the old bytes, crash
   after it keeps every participant new -- sqlite's
   cross-database outcome set, both or neither, probed
   against sqlite3 below.  Crash points are injected by
   kill -9 in a forked child at each protocol point.
   Synthetic data and synthetic factors only. *)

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

let ids path =
  let db = die (D.load path) in
  List.map
    (function [ D.Int n; _ ] -> Int64.to_int n | _ -> -1)
    (die (D.select_all db "t"))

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

(* fork a child that loads [main], attaches [mounts],
   inserts id 2 everywhere and save_alls, dying by
   kill -9 at [point] (or completing when [point] is
   "never") *)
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
         diec
           (Duck_client.save_all_embedded db ~main_path:main);
         Unix._exit 0
       with _ -> Unix._exit 3)
  | pid -> ignore (Unix.waitpid [] pid)

let pass_a = "synthetic-passphrase-alpha-214"

let seal_copy src dst =
  match
    S.seal_file ~mode:S.User_key ~passphrase:(Some pass_a)
      ~machine_id:None ~iters:1000 src dst
  with
  | Ok () -> ()
  | Error e -> failwith e.D.message

let sealed_ids dir path =
  match
    S.unseal_bytes ~passphrase:(Some pass_a) ~machine_id:None
      (read_file path)
  with
  | Error e -> failwith e.D.message
  | Ok plain ->
      let check_path = Filename.concat dir "check214.duck" in
      write_file check_path plain;
      ids check_path

let wait_socket path =
  let rec go n =
    if Sys.file_exists path then true
    else if n = 0 then false
    else begin
      Unix.sleepf 0.01;
      go (n - 1)
    end
  in
  go 500

let () =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  List.iter
    (fun k -> Unix.putenv k "")
    [ "OPENCODE_DUCK_SEALED_MODE"; "OPENCODE_DUCK_KEY";
      "OPENCODE_DUCK_KEY_FILE"; "DUCK_MACHINE_ID" ];
  let dir = temp_dir "duck_phase214" in
  let sub name =
    let d = Filename.concat dir name in
    (try Unix.mkdir d 0o700 with Unix.Unix_error _ -> ());
    d
  in

  (* ---- crash at every protocol point, plain 2-file ---- *)
  let points =
    [ ("preparing", [ 1 ]); ("backup:aux", [ 1 ]);
      ("backup:main", [ 1 ]); ("prepared", [ 1 ]);
      ("saved:aux", [ 1 ]); ("saved:main", [ 1 ]);
      ("committed", [ 1; 2 ]); ("cleanup", [ 1; 2 ]) ]
  in
  List.iteri
    (fun i (point, expected) ->
      let d = sub ("crash" ^ string_of_int i) in
      let main = Filename.concat d "main.duck" in
      let aux = Filename.concat d "aux.duck" in
      seed main;
      seed aux;
      crash_commit ~main ~mounts:[ ("aux", aux) ] ~point;
      let m = ids main and a = ids aux in
      check
        ("crash at " ^ point ^ " recovers consistent")
        (m = expected && a = expected && leftovers d = []))
    points;

  (* ---- reopen the mount first: pointer recovery ---- *)
  let d = sub "auxfirst" in
  let main = Filename.concat d "main.duck" in
  let aux = Filename.concat d "aux.duck" in
  seed main;
  seed aux;
  crash_commit ~main ~mounts:[ ("aux", aux) ] ~point:"saved:aux";
  let a = ids aux in
  check "reopen mount first recovers both to old"
    (a = [ 1 ] && ids main = [ 1 ] && leftovers d = []);

  (* ---- attach first: attach recovers ---- *)
  let d = sub "attachfirst" in
  let main = Filename.concat d "main.duck" in
  let aux = Filename.concat d "aux.duck" in
  seed main;
  seed aux;
  crash_commit ~main ~mounts:[ ("aux", aux) ] ~point:"saved:main";
  let db = D.open_db () in
  die (D.create_table db "x" [ "id" ]);
  check "attach of a participant recovers the transaction"
    (D.attach_db db ~name:"aux" ~path:aux () = Ok ()
    && ids main = [ 1 ] && ids aux = [ 1 ] && leftovers d = []);

  (* ---- three files ---- *)
  List.iter
    (fun (point, expected) ->
      let d = sub ("three" ^ String.map (fun c -> if c = ':' then '-' else c) point) in
      let main = Filename.concat d "main.duck" in
      let aux = Filename.concat d "aux.duck" in
      let aux2 = Filename.concat d "aux2.duck" in
      seed main;
      seed aux;
      seed aux2;
      crash_commit ~main
        ~mounts:[ ("aux", aux); ("aux2", aux2) ] ~point;
      check
        ("three-file crash at " ^ point)
        (ids main = expected && ids aux = expected
        && ids aux2 = expected && leftovers d = []))
    [ ("saved:aux2", [ 1 ]); ("saved:main", [ 1 ]);
      ("committed", [ 1; 2 ]) ];

  (* ---- normal commit: no leftovers, idle re-save ---- *)
  let d = sub "normal" in
  let main = Filename.concat d "main.duck" in
  let aux = Filename.concat d "aux.duck" in
  seed main;
  seed aux;
  let intent_seen = ref "" in
  let db = die (D.load main) in
  die (D.attach_db db ~name:"aux" ~path:aux ());
  die (D.insert db "t" [ D.Int 2L; D.Text "v2" ]);
  die (D.insert_qualified db "aux.t" [ D.Int 2L; D.Text "v2" ]);
  D.txn_fault_hook :=
    (fun p ->
      if p = "prepared" then
        intent_seen := read_file (main ^ ".duck-txn"));
  let saved = Duck_client.save_all_embedded db ~main_path:main in
  D.txn_fault_hook := (fun _ -> ());
  check "save_all commits both, no leftovers"
    (saved = Ok () && ids main = [ 1; 2 ] && ids aux = [ 1; 2 ]
    && leftovers d = []);
  check "intent log records state/txid/participants/digest"
    (contains !intent_seen "DUCKTXN1"
    && contains !intent_seen "state prepared"
    && contains !intent_seen "txid "
    && contains !intent_seen "participant aux 1 "
    && contains !intent_seen "participant main 1 ");
  check "idle save_all is a no-op success"
    (Duck_client.save_all_embedded db ~main_path:main = Ok ()
    && leftovers d = []);

  (* ---- single dirty participant: no intent log ---- *)
  let d = sub "single" in
  let main = Filename.concat d "main.duck" in
  let aux = Filename.concat d "aux.duck" in
  seed main;
  seed aux;
  let points_seen = ref [] in
  let db = die (D.load main) in
  die (D.attach_db db ~name:"aux" ~path:aux ());
  die (D.insert_qualified db "aux.t" [ D.Int 2L; D.Text "v2" ]);
  D.txn_fault_hook := (fun p -> points_seen := p :: !points_seen);
  let saved = Duck_client.save_all_embedded db ~main_path:main in
  D.txn_fault_hook := (fun _ -> ());
  check "single dirty file saves without an intent log"
    (saved = Ok ()
    && not (List.mem "preparing" !points_seen)
    && ids aux = [ 1; 2 ] && ids main = [ 1 ]
    && leftovers d = []);

  (* ---- readonly mount never participates ---- *)
  let d = sub "readonly" in
  let main = Filename.concat d "main.duck" in
  let aux = Filename.concat d "aux.duck" in
  let ro = Filename.concat d "ro.duck" in
  seed main;
  seed aux;
  seed ro;
  (match Unix.fork () with
   | 0 ->
       (try
          kill_at "saved:aux";
          let db = die (D.load main) in
          die (D.attach_db db ~name:"aux" ~path:aux ());
          die
            (D.attach_db db ~name:"ro" ~path:ro ~read_only:true ());
          die (D.insert db "t" [ D.Int 2L; D.Text "v2" ]);
          die
            (D.insert_qualified db "aux.t"
               [ D.Int 2L; D.Text "v2" ]);
          diec (Duck_client.save_all_embedded db ~main_path:main);
          Unix._exit 0
        with _ -> Unix._exit 3)
   | pid -> ignore (Unix.waitpid [] pid));
  check "readonly mount untouched by crash recovery"
    (ids main = [ 1 ] && ids aux = [ 1 ] && ids ro = [ 1 ]
    && leftovers d = []);

  (* ---- fresh main file created by the commit ---- *)
  List.iter
    (fun (point, main_exists, expected_aux) ->
      let d = sub ("fresh" ^ String.map (fun c -> if c = ':' then '-' else c) point) in
      let main = Filename.concat d "main.duck" in
      let aux = Filename.concat d "aux.duck" in
      seed aux;
      (match Unix.fork () with
       | 0 ->
           (try
              kill_at point;
              let db = D.open_db () in
              die (D.create_table db "t" [ "id"; "body" ]);
              die (D.insert db "t" [ D.Int 1L; D.Text "v1" ]);
              die (D.attach_db db ~name:"aux" ~path:aux ());
              die
                (D.insert_qualified db "aux.t"
                   [ D.Int 2L; D.Text "v2" ]);
              diec
                (Duck_client.save_all_embedded db ~main_path:main);
              Unix._exit 0
            with _ -> Unix._exit 3)
       | pid -> ignore (Unix.waitpid [] pid));
      (* open_file recovers even when main is absent *)
      let db = die (D.open_file main) in
      ignore db;
      check
        ("fresh main crash at " ^ point)
        (Sys.file_exists main = main_exists
        && ids aux = expected_aux && leftovers d = []))
    [ ("saved:aux", false, [ 1 ]); ("saved:main", false, [ 1 ]);
      ("committed", true, [ 1; 2 ]) ];

  (* ---- snapshot-save participant (backup copy path) ---- *)
  let d = sub "copy" in
  let main = Filename.concat d "main.duck" in
  let aux = Filename.concat d "aux.duck" in
  seed main;
  seed aux;
  (match Unix.fork () with
   | 0 ->
       (try
          kill_at "saved:main";
          let db = die (D.load main) in
          die (D.attach_db db ~name:"aux" ~path:aux ());
          (* user_version forces a snapshot rewrite of main,
             so main rolls back from a backup copy while
             aux rolls back by truncation *)
          ignore (D.pragma db "user_version" (Some "7"));
          die (D.insert db "t" [ D.Int 2L; D.Text "v2" ]);
          die
            (D.insert_qualified db "aux.t"
               [ D.Int 2L; D.Text "v2" ]);
          diec (Duck_client.save_all_embedded db ~main_path:main);
          Unix._exit 0
        with _ -> Unix._exit 3)
   | pid -> ignore (Unix.waitpid [] pid));
  check "snapshot participant restored from backup copy"
    (ids main = [ 1 ] && ids aux = [ 1 ] && leftovers d = []);

  (* ---- participant failure leaves intent for recovery ---- *)
  let d = sub "failure" in
  let main = Filename.concat d "main.duck" in
  let aux = Filename.concat d "aux.duck" in
  seed main;
  seed aux;
  let db = die (D.load main) in
  die (D.attach_db db ~name:"aux" ~path:aux ());
  die (D.insert db "t" [ D.Int 2L; D.Text "v2" ]);
  die (D.insert_qualified db "aux.t" [ D.Int 2L; D.Text "v2" ]);
  let failed =
    D.save_all_classified db ~main_path:main ~main_opaque:false
      ~main_flush:(fun () ->
        Error (D.classified D.Io_error "injected main failure"))
  in
  check "participant failure leaves intent prepared"
    (match failed with
     | Error e ->
         contains e.D.message "left prepared"
         && Sys.file_exists (main ^ ".duck-txn")
     | Ok () -> false);
  check "direct save refuses while recovery is pending"
    (match D.save_schema_classified db ~name:"aux" with
     | Error e -> contains e.D.message "recovery pending"
     | Ok () -> false);
  check "retry from same db value refuses until reopen"
    (match Duck_client.save_all_embedded db ~main_path:main with
     | Error e -> contains e.D.message "recovery pending"
     | Ok () -> false);
  check "reopen recovers the failed commit to old"
    (ids main = [ 1 ] && ids aux = [ 1 ] && leftovers d = []);

  (* ---- savepoint-active save_all refuses ---- *)
  let db = die (D.load main) in
  die (D.attach_db db ~name:"aux" ~path:aux ());
  die (D.begin_transaction db ());
  check "save_all inside a transaction refuses"
    (match Duck_client.save_all_embedded db ~main_path:main with
     | Error e -> contains e.D.message "savepoint"
     | Ok () -> false);
  die (D.rollback_transaction db);

  (* ---- corrupt intent / backup digest refusal ---- *)
  let d = sub "corrupt" in
  let main = Filename.concat d "main.duck" in
  let aux = Filename.concat d "aux.duck" in
  seed main;
  seed aux;
  (match Unix.fork () with
   | 0 ->
       (try
          kill_at "saved:main";
          let db = die (D.load main) in
          die (D.attach_db db ~name:"aux" ~path:aux ());
          ignore (D.pragma db "user_version" (Some "7"));
          die (D.insert db "t" [ D.Int 2L; D.Text "v2" ]);
          die
            (D.insert_qualified db "aux.t"
               [ D.Int 2L; D.Text "v2" ]);
          diec (Duck_client.save_all_embedded db ~main_path:main);
          Unix._exit 0
        with _ -> Unix._exit 3)
   | pid -> ignore (Unix.waitpid [] pid));
  let backup =
    Sys.readdir d |> Array.to_list
    |> List.find (fun n -> contains n ".duck2pc-")
    |> Filename.concat d
  in
  let original = read_file backup in
  let tampered = Bytes.of_string original in
  Bytes.set tampered 10
    (Char.chr (Char.code (Bytes.get tampered 10) lxor 0xff));
  write_file backup (Bytes.to_string tampered);
  check "backup digest mismatch refuses, touches nothing"
    (match D.load_classified main with
     | Error e ->
         e.D.kind = D.Corrupt_file
         && Sys.file_exists (main ^ ".duck-txn")
     | Ok _ -> false);
  write_file backup original;
  check "restored backup recovers to old"
    (ids main = [ 1 ] && ids aux = [ 1 ] && leftovers d = []);
  crash_commit ~main ~mounts:[ ("aux", aux) ] ~point:"saved:aux";
  write_file (main ^ ".duck-txn") "DUCKTXN1\nstate bogus\n";
  check "corrupt intent refuses as corrupt"
    (match D.load_classified main with
     | Error e -> e.D.kind = D.Corrupt_file
     | Ok _ -> false);
  Sys.remove (main ^ ".duck-txn");
  Sys.remove (aux ^ ".duck-txn-ptr");
  Sys.remove (main ^ ".duck-txn-ptr");

  (* ---- sealed mount + plain main (embedded twin) ---- *)
  List.iter
    (fun (point, expected) ->
      let d = sub ("sealedmount" ^ String.map (fun c -> if c = ':' then '-' else c) point) in
      let main = Filename.concat d "main.duck" in
      let aux_plain = Filename.concat d "aux_plain.duck" in
      let aux = Filename.concat d "aux.duck" in
      seed main;
      seed aux_plain;
      seal_copy aux_plain aux;
      (match Unix.fork () with
       | 0 ->
           (try
              Unix.putenv "OPENCODE_DUCK_KEY" pass_a;
              kill_at point;
              let db = die (D.load main) in
              diec
                (Duck_client.attach_embedded db ~name:"aux"
                   ~path:aux ());
              die (D.insert db "t" [ D.Int 2L; D.Text "v2" ]);
              die
                (D.insert_qualified db "aux.t"
                   [ D.Int 2L; D.Text "v2" ]);
              diec
                (Duck_client.save_all_embedded db ~main_path:main);
              Unix._exit 0
            with _ -> Unix._exit 3)
       | pid -> ignore (Unix.waitpid [] pid));
      (* reopen main first: recovery restores sealed bytes *)
      let m = ids main in
      check
        ("sealed mount crash at " ^ point)
        (m = expected && sealed_ids d aux = expected
        && leftovers d = []))
    [ ("saved:aux", [ 1 ]); ("saved:main", [ 1 ]);
      ("committed", [ 1; 2 ]) ];

  (* ---- daemon plain + sealed main, crash in commit ---- *)
  let daemon_crash ~label ~sealed_main ~point ~expected =
    let d = sub label in
    let main_plain = Filename.concat d "main_plain.duck" in
    let aux_plain = Filename.concat d "aux_plain.duck" in
    seed main_plain;
    seed aux_plain;
    let main =
      if sealed_main then begin
        let p = Filename.concat d "main.duck" in
        seal_copy main_plain p;
        p
      end
      else main_plain
    in
    let aux =
      if sealed_main then begin
        let p = Filename.concat d "aux.duck" in
        seal_copy aux_plain p;
        p
      end
      else aux_plain
    in
    let sock = Filename.concat d "srv.sock" in
    (match Unix.fork () with
     | 0 ->
         (try
            if sealed_main then begin
              Unix.putenv "OPENCODE_DUCK_SEALED_MODE" "user-key";
              Unix.putenv "OPENCODE_DUCK_KEY" pass_a
            end;
            kill_at point;
            ignore
              (Duck_serve.serve ~db_path:main ~socket_path:sock
                 ~busy_timeout_ms:0 ~max_clients:4 ());
            Unix._exit 0
          with _ -> Unix._exit 3)
     | pid ->
         ignore (wait_socket sock);
         let c = Duck_serve.connect sock in
         let call op args =
           try Duck_serve.call c op args
           with _ ->
             Error (D.classified D.Io_error "connection lost")
         in
         ignore (call "hello" [ "1" ]);
         ignore (call "attach" [ "aux"; aux ]);
         ignore (call "begin" []);
         ignore (call "row_put" [ "t"; "I2"; "Tv2" ]);
         ignore
           (call "row_put_qualified" [ "aux.t"; "I2"; "Tv2" ]);
         ignore (call "commit" []);
         (try Duck_serve.close_client c with _ -> ());
         ignore (Unix.waitpid [] pid));
    let main_ids =
      if sealed_main then begin
        (* opening the sealed main recovers first *)
        Unix.putenv "OPENCODE_DUCK_SEALED_MODE" "user-key";
        Unix.putenv "OPENCODE_DUCK_KEY" pass_a;
        let session =
          match S.open_session main with
          | Ok (Some s) -> s
          | Ok None -> failwith "main not sealed"
          | Error e -> failwith e.D.message
        in
        let work = S.session_work_path session in
        let result = ids work in
        S.cleanup_session session;
        Unix.putenv "OPENCODE_DUCK_SEALED_MODE" "";
        Unix.putenv "OPENCODE_DUCK_KEY" "";
        result
      end
      else ids main
    in
    let aux_ids =
      if sealed_main then sealed_ids d aux else ids aux
    in
    check
      (label ^ " crash at " ^ point)
      (main_ids = expected && aux_ids = expected
      && leftovers d = [])
  in
  daemon_crash ~label:"daemonplain" ~sealed_main:false
    ~point:"saved:aux" ~expected:[ 1 ];
  daemon_crash ~label:"daemonplain2" ~sealed_main:false
    ~point:"committed" ~expected:[ 1; 2 ];
  daemon_crash ~label:"daemonsealed" ~sealed_main:true
    ~point:"saved:main" ~expected:[ 1 ];
  daemon_crash ~label:"daemonsealed2" ~sealed_main:true
    ~point:"committed" ~expected:[ 1; 2 ];

  (* ---- sqlite differential: both or neither ---- *)
  let d = sub "sqlite" in
  let run_sqlite db_path sql =
    let cmd =
      Printf.sprintf "sqlite3 %s %s" (Filename.quote db_path)
        (Filename.quote sql)
    in
    let ic = Unix.open_process_in cmd in
    let out =
      Fun.protect
        ~finally:(fun () -> ignore (Unix.close_process_in ic))
        (fun () -> In_channel.input_all ic)
    in
    String.trim out
  in
  let sm = Filename.concat d "m.db" in
  let sa = Filename.concat d "a.db" in
  ignore (run_sqlite sm "create table t(id); insert into t values(1);");
  ignore (run_sqlite sa "create table t(id); insert into t values(1);");
  ignore
    (run_sqlite sm
       (Printf.sprintf
          "attach '%s' as aux; begin; insert into t values(2); \
           insert into aux.t values(2); commit;"
          sa));
  check "sqlite cross-db commit lands in both"
    (run_sqlite sm "select group_concat(id) from t" = "1,2"
    && run_sqlite sa "select group_concat(id) from t" = "1,2");
  ignore
    (run_sqlite sm
       (Printf.sprintf
          "attach '%s' as aux; begin; insert into t values(3); \
           insert into aux.t values(3); rollback;"
          sa));
  check "sqlite cross-db rollback lands in neither"
    (run_sqlite sm "select group_concat(id) from t" = "1,2"
    && run_sqlite sa "select group_concat(id) from t" = "1,2");
  (* kill -9 mid-transaction: neither, recovery on reopen *)
  let in_fd, out_fd = Unix.pipe () in
  (match Unix.fork () with
   | 0 ->
       Unix.dup2 in_fd Unix.stdin;
       Unix.close in_fd;
       Unix.close out_fd;
       Unix.execvp "sqlite3" [| "sqlite3"; sm |]
   | pid ->
       Unix.close in_fd;
       let oc = Unix.out_channel_of_descr out_fd in
       output_string oc
         (Printf.sprintf
            "attach '%s' as aux;\nbegin immediate;\n\
             insert into t values(4);\n\
             insert into aux.t values(4);\n"
            sa);
       flush oc;
       Unix.sleepf 0.3;
       Unix.kill pid Sys.sigkill;
       ignore (Unix.waitpid [] pid);
       close_out_noerr oc);
  check "sqlite kill mid-transaction lands in neither"
    (run_sqlite sa "select group_concat(id) from t" = "1,2"
    && run_sqlite sm "select group_concat(id) from t" = "1,2");

  Printf.printf "phase214: %d/%d ok\n%!" (!total - !failures)
    !total;
  if !failures > 0 then exit 1
