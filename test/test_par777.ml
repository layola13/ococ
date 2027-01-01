(* par777: serve credential.update/activate/remove event strip.

   Original (read-only text, ~/workspace/opencode):
   protocol/src/groups/credential.ts: credential.update is
   PATCH /api/credential/:credentialID with payload {label}
   only; server/src/handlers/credential.ts passes just
   {label} to core credential.update. core/src/credential.ts:
   - update: missing row or label unchanged (and no value)
     returns early; credential.updated is published only
     when the label actually changes. A stray value field in
     the PATCH body is not part of the payload and must not
     rewrite the stored secret.
   - activate: currentActive (active DESC, time_created DESC,
     id DESC) already naming the target returns without
     writing or publishing -- this includes a legacy NULL-
     active integration whose newest row is the selection,
     and excludes an older stored-active row of a
     multi-active integration. Otherwise switched only.
   - remove: missing row publishes nothing; otherwise
     credential.updated, plus credential.switched to the
     newest remaining row (or null) when the removed row was
     the currentActive selection -- again including a legacy
     selection with no stored active flag.
   Events are global, data {integrationID, credentialID},
   credentialID null only for switched-to-none.
   The gaps: ococ gates activate/remove on the stored flag
   (legacy selection emits a spurious switched on activate
   and misses the switched on remove; multi-active older
   row cannot switch), emits updated on a same-label PATCH,
   lets a PATCH value rewrite the secret, and the no-db
   remove promotes the first remaining row instead of the
   newest.
   Clone is 2.5.1-era text vs the 2.6.6 alignment target;
   handler/core shape is derived from that text, not from a
   dual-serve capture.
   Failures are collected so the red count shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i = i + n <= h && (String.sub haystack i n = needle || go (i + 1)) in
  n = 0 || go 0

let mkdir_p dir =
  let rec go path =
    if path <> "/" && path <> "." && path <> "" && not (Sys.file_exists path)
    then begin
      go (Filename.dirname path);
      Unix.mkdir path 0o755
    end
  in
  go dir

let () =
  let root = Filename.temp_file "par777" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  let xdg = Filename.concat root "xdg" in
  let data = Filename.concat xdg "opencode" in
  mkdir_p data;
  Unix.putenv "XDG_DATA_HOME" xdg;
  let db =
    match Sqlite_store.open_store (Filename.concat data "test.db") with
    | Ok db -> db
    | Error error -> failwith (Sqlite_store.error_to_string error)
  in
  Server_gap.default_state.Server_gap.directory <- root;
  Server_gap.default_state.Server_gap.project_id <- "proj_777";
  Server_gap.attach_db Server_gap.default_state db;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:root ~project_id:"proj_777"
      ~version:"2.6.6" store
  in
  let call method_ path ?(body = "") () =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "%s %s HTTP/1.1\r\nhost: localhost\r\ncontent-type: \
              application/json\r\ncontent-length: %d\r\n\r\n%s"
             method_ path (String.length body) body)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_handlers.handler ctx) request
  in
  let events () =
    Server_gap.drain_events Server_gap.default_state
    |> List.filter (fun (type_, _) ->
           String.length type_ >= 11 && String.sub type_ 0 11 = "credential.")
    |> List.map (fun (type_, data) ->
           ( type_,
             Json.find "integrationID" data,
             Json.find "credentialID" data ))
  in
  let ev type_ integration credential =
    ( type_,
      Some (Json.String integration),
      match credential with
      | Some id -> Some (Json.String id)
      | None -> Some Json.Null )
  in
  let seed id integration active created =
    let active_sql =
      match active with
      | None -> "NULL"
      | Some flag -> if flag then "1" else "0"
    in
    match
      Sqlite_store.exec db
        (Printf.sprintf
           "INSERT INTO credential (id, integration_id, label, value, \
            active, time_created, time_updated) VALUES ('%s', '%s', \
            '%s-label', '{\"type\":\"key\",\"key\":\"k-%s\"}', %s, %d, %d);"
           id integration id id active_sql created created)
    with
    | Ok _ -> ()
    | Error error -> failwith (Sqlite_store.error_to_string error)
  in
  (* int-a legacy NULL-active (a2 is the selection), int-b
     multi-active (b2 selection), int-c ordinary, int-d single
     legacy, int-f legacy pair. *)
  seed "cred_a1" "int-a" None 1;
  seed "cred_a2" "int-a" None 2;
  seed "cred_b1" "int-b" (Some true) 1;
  seed "cred_b2" "int-b" (Some true) 2;
  seed "cred_c1" "int-c" (Some false) 1;
  seed "cred_c2" "int-c" (Some true) 2;
  seed "cred_d1" "int-d" None 1;
  seed "cred_f1" "int-f" None 1;
  seed "cred_f2" "int-f" None 2;
  ignore (events ());
  (* --- credential.update --- *)
  let r =
    call "PATCH" "/api/credential/cred_c1" ~body:{|{"label":"cred_c1-label"}|} ()
  in
  check "update same label 204" (r.status = 204);
  check "update same label publishes nothing" (events () = []);
  let r =
    call "PATCH" "/api/credential/cred_c1" ~body:{|{"label":"c1-renamed"}|} ()
  in
  check "update changed label 204" (r.status = 204);
  check "update changed label publishes updated"
    (events () = [ ev "credential.updated" "int-c" (Some "cred_c1") ]);
  let r =
    call "PATCH" "/api/credential/cred_c1" ~body:{|{"label":"c1-renamed"}|} ()
  in
  check "update same label again publishes nothing"
    (r.status = 204 && events () = []);
  let r =
    call "PATCH" "/api/credential/cred_nope" ~body:{|{"label":"x"}|} ()
  in
  check "update missing id 204, no event" (r.status = 204 && events () = []);
  let r =
    call "PATCH" "/api/credential/cred_c1"
      ~body:
        {|{"label":"c1-again","value":{"type":"key","key":"k-rewritten"}}|} ()
  in
  check "update with stray value 204 + updated"
    (r.status = 204
    && events () = [ ev "credential.updated" "int-c" (Some "cred_c1") ]);
  let list = call "GET" "/api/credential" () in
  check "stray PATCH value does not rewrite the secret"
    (contains list.body {|"key":"k-cred_c1"|}
    && not (contains list.body "k-rewritten"));
  let r =
    call "PATCH" "/api/credential/cred_c2"
      ~body:
        {|{"label":"cred_c2-label","value":{"type":"key","key":"k-rewritten2"}}|}
      ()
  in
  check "update same label + stray value publishes nothing"
    (r.status = 204 && events () = []);
  let list = call "GET" "/api/credential" () in
  check "same-label stray value leaves secret intact"
    (contains list.body {|"key":"k-cred_c2"|}
    && not (contains list.body "k-rewritten2"));
  (* --- credential.activate --- *)
  let r = call "POST" "/api/credential/cred_a2/activate" () in
  check "activate legacy selection 204, no event"
    (r.status = 204 && events () = []);
  let r = call "POST" "/api/credential/cred_a1/activate" () in
  check "activate legacy older publishes switched"
    (r.status = 204
    && events () = [ ev "credential.switched" "int-a" (Some "cred_a1") ]);
  let r = call "POST" "/api/credential/cred_a1/activate" () in
  check "activate current again no event" (r.status = 204 && events () = []);
  let r = call "POST" "/api/credential/cred_b1/activate" () in
  check "activate multi-active older publishes switched"
    (r.status = 204
    && events () = [ ev "credential.switched" "int-b" (Some "cred_b1") ]);
  let r = call "POST" "/api/credential/cred_nope/activate" () in
  check "activate missing id 204, no event" (r.status = 204 && events () = []);
  let r = call "POST" "/api/credential/cred_c2/activate" () in
  check "activate stored active no event" (r.status = 204 && events () = []);
  (* --- credential.remove --- *)
  let r = call "DELETE" "/api/credential/cred_a1" () in
  check "remove active: updated then switched to replacement"
    (r.status = 204
    && events ()
       = [
           ev "credential.updated" "int-a" (Some "cred_a1");
           ev "credential.switched" "int-a" (Some "cred_a2");
         ]);
  let r = call "DELETE" "/api/credential/cred_f2" () in
  check "remove legacy selection: updated then switched to newest left"
    (r.status = 204
    && events ()
       = [
           ev "credential.updated" "int-f" (Some "cred_f2");
           ev "credential.switched" "int-f" (Some "cred_f1");
         ]);
  let r = call "DELETE" "/api/credential/cred_d1" () in
  check "remove single legacy selection: switched to null"
    (r.status = 204
    && events ()
       = [
           ev "credential.updated" "int-d" (Some "cred_d1");
           ev "credential.switched" "int-d" None;
         ]);
  let r = call "DELETE" "/api/credential/cred_c1" () in
  check "remove inactive: updated only"
    (r.status = 204
    && events () = [ ev "credential.updated" "int-c" (Some "cred_c1") ]);
  let r = call "DELETE" "/api/credential/cred_nope" () in
  check "remove missing id 204, no event" (r.status = 204 && events () = []);
  (* --- no-db collection path --- *)
  Server_gap.default_state.Server_gap.db <- None;
  let entry id integration label active =
    Json.Object
      [
        ("id", Json.String id);
        ("integrationID", Json.String integration);
        ("label", Json.String label);
        ("active", Json.Bool active);
        ( "value",
          Json.Object
            [ ("type", Json.String "key"); ("key", Json.String ("k-" ^ id)) ]
        );
      ]
  in
  Server_gap.seed Server_gap.default_state "credential"
    [
      entry "cred_g1" "int-g" "g1-label" true;
      entry "cred_g2" "int-g" "g2-label" false;
      entry "cred_g3" "int-g" "g3-label" false;
      entry "cred_h1" "int-h" "h1-label" false;
      entry "cred_h2" "int-h" "h2-label" false;
    ];
  ignore (events ());
  let r = call "DELETE" "/api/credential/cred_g1" () in
  check "no-db remove active switches to newest remaining"
    (r.status = 204
    && events ()
       = [
           ev "credential.updated" "int-g" (Some "cred_g1");
           ev "credential.switched" "int-g" (Some "cred_g3");
         ]);
  let r =
    call "PATCH" "/api/credential/cred_g3" ~body:{|{"label":"g3-label"}|} ()
  in
  check "no-db update same label publishes nothing"
    (r.status = 204 && events () = []);
  let r = call "POST" "/api/credential/cred_h2/activate" () in
  check "no-db activate legacy selection no event"
    (r.status = 204 && events () = []);
  let r = call "POST" "/api/credential/cred_h1/activate" () in
  check "no-db activate older publishes switched"
    (r.status = 204
    && events () = [ ev "credential.switched" "int-h" (Some "cred_h1") ]);
  let r = call "DELETE" "/api/credential/cred_h1" () in
  check "no-db remove active switches back"
    (r.status = 204
    && events ()
       = [
           ev "credential.updated" "int-h" (Some "cred_h1");
           ev "credential.switched" "int-h" (Some "cred_h2");
         ]);
  if !failures <> [] then begin
    Printf.eprintf "test_par777: %d/%d failed\n" (List.length !failures) !total;
    List.iter (fun name -> Printf.eprintf "  FAIL %s\n" name) (List.rev !failures);
    exit 1
  end;
  Printf.printf "test_par777 ok (%d checks)\n" !total
