(* Phase 180: daemon domain ops in the frame protocol.
   lease_acquire/lease_renew/lease_release/lease_get
   (kv carrier, Leader_lease rules: fresh key / same
   owner / expired may claim, invalid value never
   stolen, renew and release same-owner only),
   claim/claim_release/claim_append/claim_get
   (event_sequence owner claim, table auto-created,
   concurrent claim exactly one winner), and
   fts_create/fts_drop/fts_list/fts_search (registry
   table _duck_fts, AND terms / term* prefix /
   "phrase", tf-idf shaped ranking over a scan of the
   source table).  All batchable; classified errors
   pass through verbatim.  Synthetic data only. *)

open Ocaml_opencode_lib

let failures = ref 0
let total = ref 0
let check_mutex = Mutex.create ()

let check name cond =
  Mutex.lock check_mutex;
  incr total;
  if cond then Printf.printf "ok %s\n%!" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n%!" name
  end;
  Mutex.unlock check_mutex

let tmpdir () =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck180-%d" (Unix.getpid ()))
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

let () =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  let dir = tmpdir () in
  let db = Filename.concat dir "domain.duck" in
  let sock = Filename.concat dir "domain.sock" in
  let server_result = ref None in
  let _server =
    Thread.create
      (fun () ->
        server_result :=
          Some
            (try
               Duck_serve.serve ~db_path:db ~socket_path:sock
                 ~busy_timeout_ms:0 ~max_clients:64 ()
             with exn ->
               Error
                 (Duck_db.classified Duck_db.Other_error
                    (Printexc.to_string exn))))
      ()
  in
  ignore (wait_socket sock);
  let c = Duck_serve.connect sock in
  let call op args = Duck_serve.call c op args in
  check "hello" (kind_of (call "hello" [ "1" ]) = "ok");

  (* ---- lease ---- *)
  check "lease acquire fresh"
    (payload_of (call "lease_acquire" [ "lead"; "alice"; "1000"; "10000" ])
     = [ "1" ]);
  check "lease acquire foreign refused"
    (payload_of (call "lease_acquire" [ "lead"; "bob"; "1000"; "10500" ])
     = [ "0" ]);
  check "lease get"
    (payload_of (call "lease_get" [ "lead" ])
     = [ "1"; "alice"; "11000" ]);
  check "lease reacquire same owner"
    (payload_of (call "lease_acquire" [ "lead"; "alice"; "1000"; "10600" ])
     = [ "1" ]);
  check "lease renew foreign refused"
    (payload_of (call "lease_renew" [ "lead"; "bob"; "1000"; "10700" ])
     = [ "0" ]);
  check "lease renew same owner"
    (payload_of (call "lease_renew" [ "lead"; "alice"; "2000"; "10800" ])
     = [ "1" ]);
  check "lease get after renew"
    (payload_of (call "lease_get" [ "lead" ])
     = [ "1"; "alice"; "12800" ]);
  check "lease steal after expiry"
    (payload_of (call "lease_acquire" [ "lead"; "bob"; "1000"; "12800" ])
     = [ "1" ]);
  check "lease release foreign refused"
    (payload_of (call "lease_release" [ "lead"; "alice" ]) = [ "0" ]);
  check "lease release same owner"
    (payload_of (call "lease_release" [ "lead"; "bob" ]) = [ "1" ]);
  check "lease get absent"
    (payload_of (call "lease_get" [ "lead" ]) = [ "0" ]);
  check "lease renew absent refused"
    (payload_of (call "lease_renew" [ "lead"; "bob"; "1000"; "13000" ])
     = [ "0" ]);
  ignore (call "kv_set" [ "bad"; "not json" ]);
  check "lease invalid value never stolen"
    (payload_of (call "lease_acquire" [ "bad"; "alice"; "1000"; "99999" ])
     = [ "0" ]);

  (* ---- claim ---- *)
  check "claim fresh"
    (payload_of (call "claim" [ "agg1"; "alice" ]) = [ "1" ]);
  check "claim foreign refused"
    (payload_of (call "claim" [ "agg1"; "bob" ]) = [ "0" ]);
  check "claim same owner"
    (payload_of (call "claim" [ "agg1"; "alice" ]) = [ "1" ]);
  check "claim append first seq"
    (payload_of (call "claim_append" [ "agg1"; "alice" ]) = [ "0" ]);
  check "claim append foreign classified other"
    (kind_of (call "claim_append" [ "agg1"; "bob" ]) = "other");
  check "claim append advances"
    (payload_of (call "claim_append" [ "agg1"; "alice" ]) = [ "1" ]);
  check "claim get"
    (payload_of (call "claim_get" [ "agg1" ])
     = [ "1"; "1"; "Talice" ]);
  check "claim release foreign refused"
    (payload_of (call "claim_release" [ "agg1"; "bob" ]) = [ "0" ]);
  check "claim release same owner"
    (payload_of (call "claim_release" [ "agg1"; "alice" ]) = [ "1" ]);
  check "claim get ownerless"
    (payload_of (call "claim_get" [ "agg1" ]) = [ "1"; "1"; "N" ]);
  check "claim after release"
    (payload_of (call "claim" [ "agg1"; "bob" ]) = [ "1" ]);
  check "claim get absent"
    (payload_of (call "claim_get" [ "nope" ]) = [ "0" ]);
  (* concurrent claim: exactly one winner *)
  let wins = ref 0 in
  let threads =
    List.init 8 (fun i ->
        Thread.create
          (fun () ->
            let cc = Duck_serve.connect sock in
            ignore (Duck_serve.call cc "hello" [ "1" ]);
            (match
               Duck_serve.call cc "claim"
                 [ "race"; Printf.sprintf "owner%d" i ]
             with
             | Ok [ "1" ] ->
                 Mutex.lock check_mutex;
                 incr wins;
                 Mutex.unlock check_mutex
             | _ -> ());
            ignore (Duck_serve.call cc "close" []);
            Duck_serve.close_client cc)
          ())
  in
  List.iter Thread.join threads;
  check "concurrent claim exactly one winner" (!wins = 1);

  (* ---- fts ---- *)
  ignore (call "create_table" [ "docs"; "id"; "body" ]);
  let put id body =
    ignore (call "row_put" [ "docs"; "T" ^ id; "T" ^ body ])
  in
  put "d1" "the quick brown fox jumps";
  put "d2" "quick quick hare runs quick";
  put "d3" "a slow turtle sleeps";
  put "d4" "brown bear and brown fox";
  check "fts create"
    (kind_of (call "fts_create" [ "docs_fts"; "docs"; "body" ]) = "ok");
  check "fts create idempotent"
    (kind_of (call "fts_create" [ "docs_fts"; "docs"; "body" ]) = "ok");
  check "fts create conflict refused"
    (kind_of (call "fts_create" [ "docs_fts"; "docs"; "id" ]) = "other");
  check "fts list"
    (payload_of (call "fts_list" [])
     = [ "1"; "docs_fts"; "docs"; "body" ]);
  let search q =
    match call "fts_search" [ "docs_fts"; q ] with
    | Ok (n :: _ncols :: rest) ->
        (* [score; Tid; Tbody] per hit *)
        let rec ids acc = function
          | _score :: id :: _body :: rest -> ids (id :: acc) rest
          | _ -> List.rev acc
        in
        (int_of_string n, ids [] rest)
    | _ -> (-1, [])
  in
  check "fts AND terms" (search "quick fox" = (1, [ "Td1" ]));
  check "fts prefix" (search "qui*" = (2, [ "Td2"; "Td1" ]));
  check "fts phrase" (search "\"brown fox\"" = (2, [ "Td1"; "Td4" ]));
  check "fts ranking tf" (search "quick" = (2, [ "Td2"; "Td1" ]));
  check "fts no match" (search "zebra" = (0, []));
  check "fts unknown index classified other"
    (kind_of (call "fts_search" [ "nope"; "quick" ]) = "other");
  put "d5" "zebra crossing";
  check "fts new row visible" (search "zebra" = (1, [ "Td5" ]));

  (* ---- batch: domain ops atomic + read-your-writes ---- *)
  let batch ops =
    let fields =
      string_of_int (List.length ops)
      :: List.concat_map
           (fun (op, args) ->
             op :: string_of_int (List.length args) :: args)
           ops
    in
    call "batch" fields
  in
  check "batch lease+claim+fts"
    (match
       batch
         [ ("lease_acquire", [ "blead"; "carol"; "1000"; "20000" ]);
           ("claim", [ "bagg"; "carol" ]);
           ("fts_search", [ "docs_fts"; "turtle" ]) ]
     with
     | Ok ("3" :: _) -> true
     | _ -> false);
  check "batch lease visible after"
    (payload_of (call "lease_get" [ "blead" ])
     = [ "1"; "carol"; "21000" ]);
  check "batch read-your-writes fts"
    (match
       batch
         [ ("row_put", [ "docs"; "Td6"; "Tgiraffe neck" ]);
           ("fts_search", [ "docs_fts"; "giraffe" ]) ]
     with
     | Ok [ "2"; "0"; "5"; "1"; "2"; _score; "Td6"; _body ] -> true
     | _ -> false);
  check "failing batch rolls back lease"
    (kind_of
       (batch
          [ ("lease_acquire", [ "rlead"; "dave"; "1000"; "20000" ]);
            ("claim_append", [ "agg1"; "mallory" ]) ])
     = "other");
  check "rolled back lease absent"
    (payload_of (call "lease_get" [ "rlead" ]) = [ "0" ]);

  (* ---- persistence on disk ---- *)
  ignore (call "close" []);
  Duck_serve.close_client c;
  (match Duck_db.load_classified db with
   | Ok disk ->
       check "lease persisted on disk"
         (match Duck_db.kv_get_classified disk "blead" with
          | Ok (Some raw) ->
              raw = "{\"owner\":\"carol\",\"until\":21000}"
          | _ -> false);
       check "fts registry persisted on disk"
         (match Duck_db.select_all_classified disk "_duck_fts" with
          | Ok rows -> List.length rows = 1
          | Error _ -> false)
   | Error _ ->
       check "lease persisted on disk" false;
       check "fts registry persisted on disk" false);
  check "fts drop"
    (let c2 = Duck_serve.connect sock in
     ignore (Duck_serve.call c2 "hello" [ "1" ]);
     let r =
       payload_of (Duck_serve.call c2 "fts_drop" [ "docs_fts" ])
     in
     let gone =
       kind_of (Duck_serve.call c2 "fts_search" [ "docs_fts"; "quick" ])
     in
     ignore (Duck_serve.call c2 "close" []);
     Duck_serve.close_client c2;
     r = [ "1" ] && gone = "other");

  Printf.printf "phase180: %d/%d\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
