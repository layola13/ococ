(* Phase 195: persistent FTS index + bm25 daemon op.
   The phase-180 daemon FTS scanned the source table
   per query with tf-idf shaped scores.  This phase
   keeps a posting index in a sidecar file next to
   the duck file ([<db>.ftsidx], fingerprint-checked,
   rebuilt when corrupt or stale -- never silently
   wrong), updates it incrementally by row diff on
   insert/delete/update, and ranks with FTS5 bm25
   (per-leaf df/idf floored at 1e-6, k1 1.2, b 0.75,
   sqlite-signed scores from [fts_bm25]).
   Expected orders/scores below are a synthetic
   fixture generated with python3 sqlite3 3.45.1
   FTS5 [bm25(ft)] over the same 12 documents
   (test-side generation only, no sqlite in product
   code).  Synthetic data only. *)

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

let tmpdir () =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck195-%d" (Unix.getpid ()))
  in
  (try Unix.mkdir base 0o700 with Unix.Unix_error _ -> ());
  base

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

let kind_of = function
  | Ok _ -> "ok"
  | Error (e : Duck_db.classified_error) ->
      Duck_db.error_kind_to_string e.kind

let payload_of = function Ok p -> p | Error _ -> [ "<err>" ]

let docs =
  [ ("d01", "the quick brown fox jumps over the lazy dog");
    ("d02", "quick quick hare runs quick through fields");
    ("d03", "a slow turtle sleeps under warm stones");
    ("d04", "brown bear and brown fox share the forest");
    ("d05", "database systems store database records safely");
    ("d06", "the database index speeds database queries daily");
    ("d07", "quick database fox database quick");
    ("d08", "gardens grow quiet herbs and quiet flowers");
    ("d09", "the fox and the hare race through quick fields");
    ("d10", "stone bridges cross quiet rivers near stone towns");
    ( "d11", "database" );
    ( "d12",
      "a very long document about nothing in particular with \
       many ordinary words filling space and time and more \
       ordinary words again" ) ]

(* sqlite3 3.45.1 FTS5 bm25(ft) fixture *)
let fixture =
  [ ("quick",
     [ ("d02", -1.0248392617); ("d07", -0.9755717596);
       ("d01", -0.6022730052); ("d09", -0.6022730052) ]);
    ("database",
     [ ("d11", -0.9897368); ("d07", -0.9755717596);
       ("d05", -0.9383808842); ("d06", -0.9039214706) ]);
    ("quick fox",
     [ ("d07", -1.7244261384); ("d01", -1.2045460104);
       ("d09", -1.2045460104) ]);
    ("qui*",
     [ ("d02", -1.6114e-06); ("d07", -1.5339e-06);
       ("d08", -1.4213e-06); ("d10", -9.957e-07);
       ("d01", -9.47e-07); ("d09", -9.47e-07) ]);
    ("\"brown fox\"",
     [ ("d04", -1.4289312329); ("d01", -1.3590061884) ]);
    ("quiet",
     [ ("d08", -2.0396645072); ("d10", -1.4289312329) ]);
    ("stone", [ ("d10", -2.7924455415) ]);
    ("the",
     [ ("d01", -0.842075719); ("d09", -0.842075719);
       ("d06", -0.6676125176); ("d04", -0.633261802) ]);
    ("database quick", [ ("d07", -1.9511435192) ]);
    ("fox",
     [ ("d07", -0.7488543788); ("d04", -0.633261802);
       ("d01", -0.6022730052); ("d09", -0.6022730052) ]) ]

let approx a b = abs_float (a -. b) <= 1e-6 +. (1e-6 *. abs_float b)

let () =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  let dir = tmpdir () in
  let db = Filename.concat dir "fts.duck" in
  let sock = Filename.concat dir "fts.sock" in
  let sidecar = db ^ ".ftsidx" in
  let _server =
    Thread.create
      (fun () ->
        ignore
          (try
             Duck_serve.serve ~db_path:db ~socket_path:sock
               ~busy_timeout_ms:0 ~max_clients:64 ()
           with _ ->
             Error
               (Duck_db.classified Duck_db.Other_error "serve")))
      ()
  in
  ignore (wait_socket sock);
  let c = Duck_serve.connect sock in
  let call op args = Duck_serve.call c op args in
  ignore (call "hello" [ "1" ]);
  ignore (call "create_table" [ "docs"; "id"; "body" ]);
  List.iter
    (fun (id, body) ->
      ignore (call "row_put" [ "docs"; "T" ^ id; "T" ^ body ]))
    docs;
  check "fts create"
    (kind_of (call "fts_create" [ "docs_fts"; "docs"; "body" ])
     = "ok");
  check "sidecar persisted on create" (Sys.file_exists sidecar);
  let bm25 q =
    match call "fts_bm25" [ "docs_fts"; q ] with
    | Ok (n :: _ncols :: rest) ->
        let rec go acc = function
          | score :: id :: _body :: rest ->
              go
                (( String.sub id 1 (String.length id - 1),
                   float_of_string score )
                 :: acc)
                rest
          | _ -> List.rev acc
        in
        (int_of_string n, go [] rest)
    | _ -> (-1, [])
  in
  List.iter
    (fun (q, expected) ->
      let n, hits = bm25 q in
      check
        (Printf.sprintf "bm25 order %s" q)
        (n = List.length expected
         && List.map fst hits = List.map fst expected);
      check
        (Printf.sprintf "bm25 scores %s" q)
        (List.length hits = List.length expected
         && List.for_all2
              (fun (_, got) (_, want) -> approx got want)
              hits expected))
    fixture;
  (* fts_search keeps its shape, now bm25-ordered with
     positive magnitude scores *)
  let search_ids q =
    match call "fts_search" [ "docs_fts"; q ] with
    | Ok (_n :: _ncols :: rest) ->
        let rec go acc = function
          | score :: id :: _body :: rest ->
              go
                (( String.sub id 1 (String.length id - 1),
                   float_of_string score )
                 :: acc)
                rest
          | _ -> List.rev acc
        in
        go [] rest
    | _ -> []
  in
  check "fts_search bm25 order + positive scores"
    (search_ids "database"
     |> List.map fst = [ "d11"; "d07"; "d05"; "d06" ]
     && List.for_all (fun (_, s) -> s > 0.0)
          (search_ids "database"));
  check "fts_bm25 limit"
    (match call "fts_bm25" [ "docs_fts"; "quick"; "2" ] with
     | Ok ("2" :: _) -> true
     | _ -> false);
  check "fts_bm25 unknown index other"
    (kind_of (call "fts_bm25" [ "nope"; "quick" ]) = "other");
  check "fts_bm25 bad limit other"
    (kind_of (call "fts_bm25" [ "docs_fts"; "quick"; "x" ])
     = "other");
  check "fts stats docs"
    (match payload_of (call "fts_stats" [ "docs_fts" ]) with
     | "12" :: _terms :: _added :: _removed :: _src :: _ -> true
     | _ -> false);
  (* incremental: add / update / delete one row each *)
  ignore
    (call "row_put" [ "docs"; "Td13"; "Tzebra database zebra" ]);
  check "incremental add visible + stats added=1"
    (List.map fst (snd (bm25 "zebra")) = [ "d13" ]
     && (match payload_of (call "fts_stats" [ "docs_fts" ]) with
         | "13" :: _ :: "1" :: "0" :: _ -> true
         | _ -> false));
  ignore
    (call "row_replace"
       [ "docs"; "1"; "id"; "Td13"; "Tgiraffe plains" ]);
  check "incremental update visible"
    (snd (bm25 "zebra") = []
     && List.map fst (snd (bm25 "giraffe")) = [ "d13" ]);
  ignore
    (call "row_delete_keys" [ "docs"; "1"; "id"; "Td13" ]);
  check "incremental delete visible + stats removed"
    (snd (bm25 "giraffe") = []
     && (match payload_of (call "fts_stats" [ "docs_fts" ]) with
         | "12" :: _ :: _ :: removed :: _ ->
             int_of_string removed >= 1
         | _ -> false));
  check "bm25 fixture intact after churn"
    (List.map fst (snd (bm25 "database"))
     = [ "d11"; "d07"; "d05"; "d06" ]);
  (* batch read-your-writes with the new op *)
  let batch ops =
    call "batch"
      (string_of_int (List.length ops)
       :: List.concat_map
            (fun (op, args) ->
              op :: string_of_int (List.length args) :: args)
            ops)
  in
  check "batch fts_bm25 read-your-writes"
    (match
       batch
         [ ("row_put", [ "docs"; "Td14"; "Tquokka den" ]);
           ("fts_bm25", [ "docs_fts"; "quokka" ]) ]
     with
     | Ok [ "2"; "0"; "5"; "1"; "2"; _score; "Td14"; _body ] ->
         true
     | _ -> false);
  ignore
    (call "row_delete_keys" [ "docs"; "1"; "id"; "Td14" ]);
  (* ---- thin client helpers ---- *)
  let client_call =
    Duck_client.call (Filename.concat dir "fts") sock
  in
  check "client fts_bm25 = daemon fixture"
    (match Duck_client.fts_bm25 client_call "docs_fts" "database" 10 with
     | Ok hits ->
         List.map
           (fun (_, cells) ->
             match cells with
             | Duck_db.Text id :: _ -> id
             | _ -> "?")
           hits
         = [ "d11"; "d07"; "d05"; "d06" ]
         && List.for_all (fun (score, _) -> score < 0.0) hits
     | Error _ -> false);
  check "client fts_search positive magnitudes"
    (match Duck_client.fts_search client_call "docs_fts" "quick" 2 with
     | Ok [ (s1, _); (s2, _) ] -> s1 > s2 && s2 > 0.0
     | _ -> false);
  check "client fts_list + fts_stats"
    (Duck_client.fts_list client_call
     = Ok [ ("docs_fts", "docs", "body") ]
     && (match Duck_client.fts_stats client_call "docs_fts" with
         | Ok st ->
             st.Duck_fts.docs = 12 && st.Duck_fts.persisted
         | Error _ -> false));
  (* ---- embedded twin: stale sidecar healed, then
     sidecar load, then corrupt sidecar rebuilt ---- *)
  let embedded_ids q =
    match Duck_db.load_classified db with
    | Error _ -> []
    | Ok disk -> (
        match
          Duck_fts.search_embedded ~db_path:db disk "docs_fts" q
            1000
        with
        | Ok (_, hits) ->
            List.map
              (fun (score, cells) ->
                ( (match cells with
                   | Duck_db.Text id :: _ -> id
                   | _ -> "?"),
                  score ))
              hits
        | Error _ -> [])
  in
  check "embedded bm25 = daemon (stale sidecar healed)"
    (List.map fst (embedded_ids "database")
     = [ "d11"; "d07"; "d05"; "d06" ]
     && List.for_all2
          (fun (_, got) (_, want) -> approx got want)
          (embedded_ids "database")
          [ ("d11", -0.9897368); ("d07", -0.9755717596);
            ("d05", -0.9383808842); ("d06", -0.9039214706) ]);
  check "embedded stats source=sidecar after heal"
    (match Duck_db.load_classified db with
     | Ok disk -> (
         match
           Duck_fts.stats_embedded ~db_path:db disk "docs_fts"
         with
         | Ok st ->
             st.Duck_fts.source = "sidecar"
             && st.Duck_fts.docs = 12
             && st.Duck_fts.last_added = 0
         | Error _ -> false)
     | Error _ -> false);
  let oc = open_out_bin sidecar in
  output_string oc "DUCKFTS1\ngarbage-not-a-digest-or-payload";
  close_out oc;
  check "corrupt sidecar rebuilt, results correct"
    (List.map fst (embedded_ids "quick")
     = [ "d02"; "d07"; "d01"; "d09" ]);
  let oc = open_out_bin sidecar in
  output_string oc "x";
  close_out oc;
  check "truncated sidecar rebuilt, results correct"
    (List.map fst (embedded_ids "stone") = [ "d10" ]);
  Unix.unlink sidecar;
  check "missing sidecar rebuilt + repersisted"
    (List.map fst (embedded_ids "quiet") = [ "d08"; "d10" ]
     && Sys.file_exists sidecar);
  (* ---- embedded manager incremental ---- *)
  (match Duck_db.load_classified db with
   | Error _ -> check "embedded manager incremental" false
   | Ok disk ->
       let mgr = Duck_fts.create_manager db in
       let search q =
         match Duck_fts.search mgr disk "docs_fts" q 1000 with
         | Ok (_, hits) -> hits
         | Error _ -> []
       in
       ignore (search "database");
       ignore
         (Duck_db.insert_classified disk "docs"
            [ Duck_db.Text "d15";
              Duck_db.Text "quokka embedded den" ]);
       let hits = search "quokka" in
       check "embedded manager incremental add"
         (List.length hits = 1
          && (match Duck_fts.stats mgr disk "docs_fts" with
              | Ok st ->
                  st.Duck_fts.last_added = 1
                  && st.Duck_fts.docs = 13
              | Error _ -> false)));
  (* restore sidecar to the on-disk corpus *)
  ignore (embedded_ids "database");
  (* ---- duplicates + empty doc, embedded-only file ---- *)
  let db2 = Filename.concat dir "dup.duck" in
  let seed = Duck_db.open_db () in
  let must = function
    | Ok () -> ()
    | Error e -> failwith e.Duck_db.message
  in
  must (Duck_db.create_table_classified seed "docs" [ "id"; "body" ]);
  List.iter
    (fun (id, body) ->
      must
        (Duck_db.insert_classified seed "docs"
           [ Duck_db.Text id; Duck_db.Text body ]))
    [ ("a", "same words here"); ("b", "same words here");
      ("c", ""); ("d", "other text entirely") ];
  (match Duck_fts.create seed "dup_fts" "docs" "body" with
   | Ok true -> ()
   | _ -> failwith "dup fts create");
  must (Duck_db.save_classified seed db2);
  check "duplicate rows both hit, empty doc counted"
    (match
       Duck_fts.search_embedded ~db_path:db2 seed "dup_fts"
         "same" 1000
     with
     | Ok (_, hits) ->
         List.map
           (fun (_, cells) ->
             match cells with
             | Duck_db.Text id :: _ -> id
             | _ -> "?")
           hits
         = [ "a"; "b" ]
     | Error _ -> false);
  check "embedded drop + unknown after drop"
    (match Duck_fts.drop seed "dup_fts" with
     | Ok 1 -> (
         match
           Duck_fts.search_embedded ~db_path:db2 seed "dup_fts"
             "same" 1000
         with
         | Error e ->
             Duck_db.error_kind_to_string e.kind = "other"
         | Ok _ -> false)
     | _ -> false);
  ignore (call "close" []);
  Duck_serve.close_client c;
  Printf.printf "phase195: %d/%d\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
