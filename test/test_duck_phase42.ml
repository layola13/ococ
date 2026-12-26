(* Phase 42: domain layer eats the keyed/meta fast paths.
   Production init now declares the domain indexes and the
   typed getters/list-by-key probe persisted segments
   (overlay-merged) instead of materializing whole tables;
   with no segment/cache they keep the exact old scan.
   Synthetic data only, isolated temp dirs; credential rows
   are fake values, never real secrets. *)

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

let is_error = function Error _ -> true | Ok _ -> false
let die = function Ok x -> x | Error e -> failwith e

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let fresh () =
  let db = Duck_db.open_db () in
  ignore (die (Duck_backend.init_tables db));
  db

let row_of db table sets =
  match Duck_db.table_columns db table with
  | None -> failwith ("no table " ^ table)
  | Some columns ->
      List.map
        (fun c ->
          match List.assoc_opt c sets with
          | Some v -> Duck_db.Text v
          | None -> Duck_db.Null)
        columns

let raw_insert db table sets = Duck_db.insert db table (row_of db table sets)

let reload path =
  let db = die (Duck_db.open_file path) in
  ignore (die (Duck_backend.init_tables db));
  db

let lazy_table db name = not (Duck_db.table_materialized db name)

let () =
  let dir = temp_dir "duck_phase42" in
  let path = Filename.concat dir "db.duck" in
  (* ---- seed a domain-shaped db ---- *)
  let db = fresh () in
  check "domain indexes declared at init"
    (List.length (Duck_db.declared_indexes db)
     = List.length Duck_db.domain_indexes);
  die
    (Duck_domain.project_upsert db ~id:"prj1" ~worktree:"/tmp/prj1"
       ~vcs:None ~name:None ~now_ms:1L);
  for i = 0 to 199 do
    die
      (raw_insert db "session_v2"
         [ ("id", Printf.sprintf "ses%03d" i);
           ("project_id", "prj1");
           ("parent_id", if i < 10 then "ses000" else "ses001");
           ("title", Printf.sprintf "title-%d" i) ])
  done;
  for i = 0 to 199 do
    for j = 0 to 19 do
      let id = Printf.sprintf "msg%03d-%02d" i j in
      let seq =
        die
          (Duck_domain.session_message_append db ~id
             ~session_id:(Printf.sprintf "ses%03d" i) ~type_:"user"
             ~created:(Int64.of_int (1000 + j))
             ~data:
               (Printf.sprintf "{\"marker\":\"%s\",\"pad\":\"%s\"}" id
                  (String.make 400 'x')))
      in
      assert (seq = j);
      die
        (Duck_domain.session_part_insert db
           { Duck_domain.sp_message_id = id;
             sp_session_id = Printf.sprintf "ses%03d" i;
             sp_ordinal = 0; sp_type = "text"; sp_call_id = None;
             sp_created = 1000L; sp_updated = 1000L;
             sp_data = "part-" ^ id })
    done
  done;
  for i = 0 to 499 do
    die
      (Duck_db.kv_set db ~now_ms:1L
         (Printf.sprintf "key%03d" i)
         (Printf.sprintf "val%03d" i))
  done;
  for i = 0 to 49 do
    die
      (Duck_domain.credential_put db
         { Duck_domain.cr_id = Printf.sprintf "cred%02d" i;
           cr_integration_id =
             Some (if i mod 2 = 0 then "fake-a" else "fake-b");
           cr_label = ""; cr_value = "fake-value-" ^ string_of_int i;
           cr_connector_id = None; cr_method_id = None;
           cr_active = Some 1L;
           cr_created = Int64.of_int i; cr_updated = Int64.of_int i })
  done;
  die
    (Duck_db.insert db "event_sequence"
       [ Duck_db.Text "agg1"; Duck_db.Int 1L; Duck_db.Null ]);
  die
    (Duck_db.insert db "event"
       [ Duck_db.Text "ev1"; Duck_db.Text "agg1"; Duck_db.Int 1L;
         Duck_db.Int 1L; Duck_db.Text "t"; Duck_db.Text "{}" ]);
  die
    (Duck_domain.space_upsert db
       { Duck_domain.sp_space = "sp1"; sp_key = "k1";
         sp_value = Some "v1"; sp_revision = 3L });
  die
    (Duck_domain.blob_v2_put db
       { Duck_domain.bv2_id = "blob1"; bv2_session_id = None;
         bv2_hash = "hash1"; bv2_mime = "text/plain"; bv2_bytes = 3L;
         bv2_name = None; bv2_width = None; bv2_height = None;
         bv2_duration_ms = None; bv2_metadata = None;
         bv2_created = 1L; bv2_updated = 1L });
  die (Duck_db.save db path);
  let file_size = (Unix.stat path).Unix.st_size in
  check "seed file written" (file_size > 0);

  (* ---- cold reload: getters probe, nothing materializes ---- *)
  let db = reload path in
  check "indexes persisted across reload"
    (List.length (Duck_db.declared_indexes db)
     = List.length Duck_db.domain_indexes);
  check "kv_get cold"
    (Duck_db.kv_get db "key123" = Some "val123" && lazy_table db "kv");
  check "kv_get missing cold"
    (Duck_db.kv_get db "nope" = None && lazy_table db "kv");
  check "session_v2_get cold"
    (match Duck_domain.session_v2_get db "ses042" with
     | Some cells -> List.length cells = 37
     | None -> false);
  check "session_v2_exists meta cold"
    (Duck_domain.session_v2_exists db "ses042"
     && not (Duck_domain.session_v2_exists db "ses999")
     && lazy_table db "session_v2");
  check "session list by project keyed"
    (match
       Duck_db.keyed_rows_opt db "session_v2" "project_id"
         (Duck_db.Text "prj1")
     with
     | Some (Ok rows) -> List.length rows = 200
     | _ -> false);
  check "session list by parent keyed"
    (match
       Duck_db.keyed_rows_opt db "session_v2" "parent_id"
         (Duck_db.Text "ses000")
     with
     | Some (Ok rows) -> List.length rows = 10
     | _ -> false);
  check "project_get cold"
    (match Duck_domain.project_get db "prj1" with
     | Some r -> r.Duck_domain.pr_id = "prj1"
     | None -> false);
  let msgs = Duck_domain.session_message_list db "ses007" () in
  check "message list cold seq order"
    (List.length msgs = 20
     && List.map (fun r -> r.Duck_db.sm_seq) msgs
        = List.init 20 (fun i -> i)
     && lazy_table db "session_message");
  check "message get cold"
    (match Duck_domain.session_message_get db "msg007-03" with
     | Some r -> r.Duck_db.sm_seq = 3 && r.sm_session_id = "ses007"
     | None -> false);
  check "message list limit/type cold"
    (List.length
       (Duck_domain.session_message_list db "ses007" ~desc:true ~limit:5
          ~type_:"user" ())
     = 5
     && Duck_domain.session_message_list db "ses007" ~type_:"assistant" ()
        = []);
  check "part list_message cold"
    (match Duck_domain.session_part_list_message db "msg007-03" with
     | [ r ] -> r.Duck_domain.sp_data = "part-msg007-03"
     | _ -> false);
  check "part count cold no materialize"
    (Duck_domain.session_part_count db = 4000
     && lazy_table db "session_part");
  check "credential get cold"
    (match Duck_domain.credential_get db "cred04" with
     | Some r -> r.Duck_domain.cr_value = "fake-value-4"
     | None -> false);
  check "credential list integration cold"
    (List.length (Duck_domain.credential_list_integration db "fake-a") = 25
     && lazy_table db "credential");
  check "event list aggregate cold"
    (List.length (Duck_domain.event_list_aggregate db "agg1") = 1
     && lazy_table db "event");
  check "space get cold"
    (match Duck_domain.space_get db "sp1" "k1" with
     | Some r -> r.Duck_domain.sp_value = Some "v1"
     | None -> false);
  check "blob_v2 hash exists meta cold"
    (Duck_domain.blob_v2_hash_exists db "hash1"
     && not (Duck_domain.blob_v2_hash_exists db "hashX")
     && lazy_table db "blob_v2");

  (* ---- cold append via metadata: seq, dup, overlay reads ---- *)
  let seq =
    die
      (Duck_domain.session_message_append db ~id:"msg007-20"
         ~session_id:"ses007" ~type_:"user" ~created:2000L ~data:"{}")
  in
  check "cold append seq from meta" (seq = 20);
  check "cold append did not materialize"
    (lazy_table db "session_message");
  check "cold append duplicate rejected"
    (is_error
       (Duck_domain.session_message_append db ~id:"msg007-03"
          ~session_id:"ses007" ~type_:"user" ~created:2001L ~data:"{}"));
  check "overlay message readable keyed"
    (match Duck_domain.session_message_get db "msg007-20" with
     | Some r -> r.Duck_db.sm_seq = 20
     | None -> false);
  check "overlay in message list"
    (List.length (Duck_domain.session_message_list db "ses007" ()) = 21);
  let seq2 =
    die
      (Duck_domain.session_message_append db ~id:"msg007-21"
         ~session_id:"ses007" ~type_:"user" ~created:2002L ~data:"{}")
  in
  check "second cold append seq" (seq2 = 21);
  die (Duck_db.save db path);
  let db = reload path in
  check "appended rows survive journal replay keyed"
    (List.length (Duck_domain.session_message_list db "ses007" ()) = 22
     && lazy_table db "session_message");

  (* ---- malformed rows: shape rules match the old scan ---- *)
  die
    (Duck_db.insert db "session_message"
       [ Duck_db.Text "msg-bad"; Duck_db.Text "ses007";
         Duck_db.Text "user"; Duck_db.Int 99L; Duck_db.Int 1L;
         Duck_db.Int 1L; Duck_db.Int 5L ]);
  check "malformed row not a message"
    (Duck_domain.session_message_get db "msg-bad" = None);
  let seq3 =
    die
      (Duck_domain.session_message_append db ~id:"msg-bad"
         ~session_id:"ses007" ~type_:"user" ~created:2003L ~data:"{}")
  in
  check "append ignores malformed seq/id" (seq3 = 22);

  (* ---- live fallback: no segment, exact old scan ---- *)
  let live = fresh () in
  die (raw_insert live "project" [ ("id", "p1") ]);
  die
    (raw_insert live "session_v2"
       [ ("id", "s1"); ("project_id", "p1") ]);
  die (Duck_db.kv_set live ~now_ms:1L "a" "1");
  check "live kv_get scan fallback" (Duck_db.kv_get live "a" = Some "1");
  check "live session exists fallback" (Duck_domain.session_v2_exists live "s1");
  check "live keyed_rows_opt gated off"
    (Duck_db.keyed_rows_opt live "kv" "key" (Duck_db.Text "a") = None);
  let lseq =
    die
      (Duck_domain.session_message_append live ~id:"m1" ~session_id:"s1"
         ~type_:"user" ~created:1L ~data:"{}")
  in
  check "live append" (lseq = 0);
  check "live message get" (Duck_domain.session_message_get live "m1" <> None);

  (* ---- old file without indexes: declare, scan, then segment ---- *)
  let old_path = Filename.concat dir "old.duck" in
  let old = Duck_db.open_db () in
  (* table inits only, no domain indexes: pre-phase-42 shape *)
  List.iter
    (fun init -> ignore (die (init old)))
    [ Duck_db.kv_init; Duck_domain.session_v2_init; Duck_domain.project_init;
      Duck_domain.session_message_init ];
  die (raw_insert old "project" [ ("id", "p1") ]);
  die
    (raw_insert old "session_v2" [ ("id", "s1"); ("project_id", "p1") ]);
  for j = 0 to 9 do
    ignore
      (die
         (Duck_domain.session_message_append old
            ~id:(Printf.sprintf "om%d" j) ~session_id:"s1"
            ~type_:"user" ~created:1L ~data:"{}"))
  done;
  die (Duck_db.kv_set old ~now_ms:1L "k" "v");
  die (Duck_db.save old old_path);
  let old = reload old_path in
  check "old file gains declarations"
    (List.length (Duck_db.declared_indexes old)
     = List.length Duck_db.domain_indexes);
  check "old file get correct before segment"
    (Duck_db.kv_get old "k" = Some "v"
     && List.length (Duck_domain.session_message_list old "s1" ()) = 10);
  (* journal the declarations with a write, then compact *)
  die (Duck_db.kv_set old ~now_ms:2L "k2" "v2");
  die (Duck_db.set_journal_compaction old ~max_frames:1 ~max_bytes:1);
  die (Duck_db.save old old_path);
  let old = reload old_path in
  check "old file probes after compaction"
    (Duck_db.kv_get old "k2" = Some "v2" && lazy_table old "kv"
     && List.length (Duck_domain.session_message_list old "s1" ()) = 10
     && lazy_table old "session_message");

  (* ---- corruption: touched row errors to None, meta untouched ---- *)
  let data =
    let ic = open_in_bin path in
    Fun.protect
      ~finally:(fun () -> close_in_noerr ic)
      (fun () -> In_channel.input_all ic)
  in
  let marker = "{\"marker\":\"msg010-05\"" in
  let rec find i =
    if i + String.length marker > String.length data then -1
    else if String.sub data i (String.length marker) = marker then i
    else find (i + 1)
  in
  (* last occurrence is inside the row data text *)
  let rec find_last i acc =
    let j = find i in
    if j < 0 then acc else find_last (j + 1) j
  in
  let pos = find_last 0 (-1) in
  check "marker found in file" (pos > 0);
  let bytes = Bytes.of_string data in
  Bytes.set bytes (pos + 60)
    (Char.chr (Char.code (Bytes.get bytes (pos + 60)) lxor 0xff));
  let corrupt_path = Filename.concat dir "corrupt.duck" in
  let oc = open_out_bin corrupt_path in
  output_string oc (Bytes.unsafe_to_string bytes);
  close_out oc;
  let cdb = reload corrupt_path in
  check "corrupt row get answers None, no fabricated row"
    (Duck_domain.session_message_get cdb "msg010-05" = None);
  check "corrupt row meta exists still answers"
    (Duck_domain.session_v2_exists cdb "ses010");
  check "other session unaffected by corrupt row"
    (List.length (Duck_domain.session_message_list cdb "ses011" ()) = 20);


  (* ---- sync merge-join: packed + U, unchanged/changed ---- *)
  let spath = Filename.concat dir "sync.duck" in
  let sdb = Duck_db.open_db () in
  die (Duck_db.create_table sdb "defs" [ "def_id"; "name"; "hash" ]);
  die (Duck_db.create_table sdb "secs" [ "def_id"; "data" ]);
  die (Duck_db.create_index sdb "defs" "def_id");
  die (Duck_db.create_index sdb "secs" "def_id");
  let def_row i =
    [ Duck_db.Int (Int64.of_int i);
      Duck_db.Text (Printf.sprintf "name-%d" i);
      Duck_db.Text (Printf.sprintf "hash-%d" i) ]
  in
  let sec_row i =
    [ Duck_db.Int (Int64.of_int i);
      Duck_db.Text (String.make 3000 (Char.chr (33 + i mod 90))) ]
  in
  for i = 0 to 999 do die (Duck_db.insert sdb "defs" (def_row i)) done;
  for i = 0 to 99 do die (Duck_db.insert sdb "secs" (sec_row i)) done;
  die (Duck_db.save sdb spath);
  let sdb = die (Duck_db.load spath) in
  let cs = die (Duck_db.sync_rows sdb "defs" "def_id"
                  (List.init 1000 def_row)) in
  check "sync packed unchanged all"
    (cs.Duck_db.unchanged_count = 1000 && cs.added_keys = []
     && cs.modified_keys = [] && cs.deleted_keys = []
     && lazy_table sdb "defs");
  let cs = die (Duck_db.sync_rows sdb "secs" "def_id"
                  (List.init 100 sec_row)) in
  check "sync U unchanged all"
    (cs.Duck_db.unchanged_count = 100 && cs.modified_keys = []);
  (* unsorted candidates: added/modified in candidate order,
     deleted in key order *)
  let cand =
    [ def_row 1001;
      [ Duck_db.Int 5L; Duck_db.Text "name-5"; Duck_db.Text "hash-X" ];
      def_row 1000;
      [ Duck_db.Int 3L; Duck_db.Text "name-3"; Duck_db.Text "hash-Y" ] ]
    @ (List.init 996 (fun i -> def_row (i + 4))
       |> List.filter (fun r ->
              match r with
              | Duck_db.Int 5L :: _ -> false
              | _ -> true))
  in
  (* cand now: 1001,5(mod),1000,3(mod),4,6..999 ; missing 0,1,2 *)
  let cs = die (Duck_db.sync_rows sdb "defs" "def_id" cand) in
  check "sync changed sets and orders"
    (cs.Duck_db.added_keys = [ Duck_db.Int 1001L; Duck_db.Int 1000L ]
     && cs.modified_keys = [ Duck_db.Int 5L; Duck_db.Int 3L ]
     && cs.deleted_keys
        = [ Duck_db.Int 0L; Duck_db.Int 1L; Duck_db.Int 2L ]
     && cs.unchanged_count = 995);
  check "sync duplicate candidate errors, no write"
    (is_error
       (Duck_db.sync_rows sdb "defs" "def_id" [ def_row 7; def_row 7 ])
     && Duck_db.table_row_count sdb "defs" = 999);
  let cs =
    die (Duck_db.upsert_changed_rows sdb "defs" "def_id"
           [ def_row 7; def_row 2000 ])
  in
  check "upsert subset unchanged+added"
    (cs.Duck_db.unchanged_count = 1
     && cs.added_keys = [ Duck_db.Int 2000L ]
     && cs.deleted_keys = []);
  (* duplicate existing keys *)
  let dpath = Filename.concat dir "dup.duck" in
  let ddb = Duck_db.open_db () in
  die (Duck_db.create_table ddb "t" [ "id"; "v" ]);
  die (Duck_db.create_index ddb "t" "id");
  List.iter
    (fun (i, v) ->
      die (Duck_db.insert ddb "t"
             [ Duck_db.Int (Int64.of_int i); Duck_db.Text v ]))
    [ (1, "a"); (2, "b"); (2, "b2"); (3, "c") ];
  die (Duck_db.save ddb dpath);
  let ddb = die (Duck_db.load dpath) in
  check "sync duplicate existing errors"
    (is_error
       (Duck_db.sync_rows ddb "t" "id"
          [ [ Duck_db.Int 1L; Duck_db.Text "a" ] ]));
  check "upsert matching duplicate existing errors"
    (is_error
       (Duck_db.upsert_changed_rows ddb "t" "id"
          [ [ Duck_db.Int 2L; Duck_db.Text "b" ] ]));
  let cs =
    die (Duck_db.upsert_changed_rows ddb "t" "id"
           [ [ Duck_db.Int 1L; Duck_db.Text "a" ];
             [ Duck_db.Int 3L; Duck_db.Text "c" ];
             [ Duck_db.Int 4L; Duck_db.Text "d" ] ])
  in
  check "upsert stream ignores duplicate outside subset"
    (cs.Duck_db.unchanged_count = 2
     && cs.added_keys = [ Duck_db.Int 4L ]);

  (* ---- tail garbage semantics ---- *)
  let read_all path =
    let ic = open_in_bin path in
    Fun.protect ~finally:(fun () -> close_in_noerr ic)
      (fun () -> In_channel.input_all ic)
  in
  let write_all path data =
    let oc = open_out_bin path in
    output_string oc data;
    close_out oc
  in
  let base = read_all spath in
  let tail_case name extra =
    let p = Filename.concat dir (name ^ ".duck") in
    write_all p (base ^ extra);
    (p, Duck_db.load p)
  in
  let p, r = tail_case "tail_short" "xy" in
  check "torn tail short header drops" (not (is_error r));
  (match r with
   | Ok db ->
       die (Duck_db.insert db "defs" (def_row 5000));
       die (Duck_db.save db p);
       let db = die (Duck_db.load p) in
       check "save after torn tail truncates and appends"
         (Duck_db.table_row_count db "defs" = 1001)
   | Error _ -> check "save after torn tail truncates and appends" false);
  let _, r =
    tail_case "tail_incomplete" "\000\000\000\100short"
  in
  check "torn tail incomplete frame drops" (not (is_error r));
  let p, r = tail_case "tail_garbage" "GARBAGEGARBAGE" in
  check "tail garbage length errors with offset, file untouched"
    (match r with
     | Error msg ->
         let has sub =
           let rec go i =
             i + String.length sub <= String.length msg
             && (String.sub msg i (String.length sub) = sub || go (i + 1))
           in
           go 0
         in
         has "journal offset" && has "not auto-dropped"
         && read_all p = base ^ "GARBAGEGARBAGE"
     | Ok _ -> false);
  let _, r =
    tail_case "tail_badsum" "\000\000\000\004XXXX\000\000\000\000\000\000\000\000"
  in
  check "tail complete frame bad checksum errors" (is_error r);
  let payload = "Zgarbage" in
  let frame =
    let len = String.length payload in
    String.init 4 (fun i -> Char.chr ((len lsr (8 * (3 - i))) land 0xff))
    ^ payload ^ Duck_db.lane64_bytes payload
  in
  let _, r = tail_case "tail_badop" frame in
  check "tail valid-checksum garbage op errors" (is_error r);

  Printf.printf "phase42: %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
