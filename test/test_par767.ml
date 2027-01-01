(* par764: serve experimental.secret.list ordering tiebreak /
   global-row project_id filter strip.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): core/src/env-secret.ts listCondition -- a
   projectID-only list is (scope="global" AND project_id IS NULL)
   OR (scope="project" AND project_id = id); scope="global" alone
   is plain eq(scope,"global") with no null requirement, and
   scope="project" (+ optional id) matches scope first. list
   orders by asc(name), asc(scope), asc(time_created).
   handlers/env-secret.ts passes query projectID/scope through
   behind the env_secrets flag gate.
   ococ gaps: the projectID-only filter was scope="global" OR
   projectID=id, so a stored global row carrying a project_id
   (same or other project) and any non-project row carrying the
   id leaked into a project's list; and both load_secrets and
   the handler sort stopped at (name, scope), so same name+scope
   rows kept storage order instead of time_created order.
   Failures are collected so the red-probe count shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let get_ok = function Ok value -> value | Error _ -> failwith "get_ok"

let () =
  let dir = Filename.temp_file "serveq65" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  Unix.putenv "HOME" dir;
  let db = get_ok (Sqlite_store.open_store (Filename.concat dir "test.db")) in
  List.iter
    (fun id -> get_ok (Sqlite_store.upsert_project db ~id ~worktree:dir ()))
    [ "proj_a"; "proj_b"; "proj_c"; "proj_other" ];
  let insert ~id ~name ~scope ~scope_key ~project_id ~created =
    let project_sql =
      match project_id with
      | Some p -> Printf.sprintf "'%s'" p
      | None -> "NULL"
    in
    ignore
      (get_ok
         (Sqlite_store.exec db
            (Printf.sprintf
               "INSERT INTO env_secret (id, name, scope, scope_key, \
                project_id, value, time_created, time_updated) VALUES \
                ('%s', '%s', '%s', '%s', %s, 'v-%s', %d, %d);"
               id name scope scope_key project_sql id created created)))
  in
  (* Stored rows inserted out of time_created order on purpose. *)
  insert ~id:"sec_tie_a" ~name:"TIE_KEY" ~scope:"project"
    ~scope_key:"project:proj_a" ~project_id:(Some "proj_a") ~created:3000;
  insert ~id:"sec_tie_b" ~name:"TIE_KEY" ~scope:"project"
    ~scope_key:"project:proj_b" ~project_id:(Some "proj_b") ~created:1000;
  insert ~id:"sec_tie_c" ~name:"TIE_KEY" ~scope:"project"
    ~scope_key:"project:proj_c" ~project_id:(Some "proj_c") ~created:2000;
  insert ~id:"sec_g_null" ~name:"GLOB_NULL" ~scope:"global"
    ~scope_key:"global" ~project_id:None ~created:100;
  insert ~id:"sec_g_other" ~name:"GLOB_OTHER" ~scope:"global"
    ~scope_key:"global-other" ~project_id:(Some "proj_other") ~created:200;
  insert ~id:"sec_g_same" ~name:"GLOB_SAME" ~scope:"global"
    ~scope_key:"global-same" ~project_id:(Some "proj_a") ~created:300;
  insert ~id:"sec_p_a" ~name:"PROJ_A" ~scope:"project"
    ~scope_key:"project:proj_a" ~project_id:(Some "proj_a") ~created:400;
  insert ~id:"sec_weird" ~name:"WEIRD_A" ~scope:"weird"
    ~scope_key:"weird:proj_a" ~project_id:(Some "proj_a") ~created:500;
  (* Scope sorts before time_created: global SAME_KEY is newer
     than project SAME_KEY but still lists first. *)
  insert ~id:"sec_same_g" ~name:"SAME_KEY" ~scope:"global"
    ~scope_key:"global" ~project_id:None ~created:5000;
  insert ~id:"sec_same_p" ~name:"SAME_KEY" ~scope:"project"
    ~scope_key:"project:proj_a" ~project_id:(Some "proj_a") ~created:1;
  let state = Server_gap.make_state ~directory:dir ~project_id:"proj_a" () in
  Server_gap.attach_db state db;
  Server_gap.set_flags state
    (Json.Object [ ("env_secrets", Json.Bool true) ]);
  let call_on state path =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "GET %s HTTP/1.1\r\nhost: localhost\r\ncontent-length: 0\r\n\r\n"
             path)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_gap.handler state) request
  in
  let call path = call_on state path in
  let items_of response =
    match Json.parse response.Http_server.body with
    | Ok json -> (
        match Json.find "data" json with
        | Some (Json.Array items) -> items
        | _ -> [])
    | Error e -> failwith (Json.error_to_string e)
  in
  let field name json =
    match Json.find name json with Some (Json.String s) -> s | _ -> ""
  in
  let ids items = List.map (field "id") items in
  let names items = List.map (field "name") items in
  (* projectID-only: global rows need null project_id, project
     rows need scope+id; stored global rows carrying a project_id
     (other or same) and non-project rows carrying the id stay
     out. *)
  let response = call "/api/experimental/secret?projectID=proj_a" in
  check "projectID list 200" (response.Http_server.status = 200);
  let items = items_of response in
  check "projectID list exact ids"
    (ids items
    = [ "sec_g_null"; "sec_p_a"; "sec_same_g"; "sec_same_p"; "sec_tie_a" ]);
  check "projectID list excludes global-other"
    (not (List.mem "sec_g_other" (ids items)));
  check "projectID list excludes global-same"
    (not (List.mem "sec_g_same" (ids items)));
  check "projectID list excludes weird scope"
    (not (List.mem "sec_weird" (ids items)));
  check "projectID list summaries carry no value"
    (List.for_all (fun item -> Json.find "value" item = None) items);
  (* scope=global alone has no null requirement in the original:
     stored global rows with a project_id still list, with their
     projectID in the summary. *)
  let items = items_of (call "/api/experimental/secret?scope=global") in
  check "scope=global exact ids"
    (ids items = [ "sec_g_null"; "sec_g_other"; "sec_g_same"; "sec_same_g" ]);
  check "scope=global keeps stored projectID"
    (match
       List.find_opt (fun item -> field "id" item = "sec_g_other") items
     with
     | Some item -> field "projectID" item = "proj_other"
     | None -> false);
  (* scope=project (+id) guards. *)
  let items =
    items_of (call "/api/experimental/secret?scope=project&projectID=proj_a")
  in
  check "scope=project+id exact ids"
    (ids items = [ "sec_p_a"; "sec_same_p"; "sec_tie_a" ]);
  let items = items_of (call "/api/experimental/secret?scope=project") in
  check "scope=project exact ids"
    (ids items
    = [ "sec_p_a"; "sec_same_p"; "sec_tie_b"; "sec_tie_c"; "sec_tie_a" ]);
  (* Tiebreak: same name+scope orders by time_created, not
     storage order. *)
  check "tiebreak time_created order"
    (List.filter
       (fun id -> String.length id >= 8 && String.sub id 0 8 = "sec_tie_")
       (ids items)
    = [ "sec_tie_b"; "sec_tie_c"; "sec_tie_a" ]);
  (* No filter: every stored row, name then scope then
     time_created (global SAME_KEY before newer/older project
     SAME_KEY proves scope precedes the tiebreak). *)
  let items = items_of (call "/api/experimental/secret") in
  check "unfiltered exact ids"
    (ids items
    = [
        "sec_g_null";
        "sec_g_other";
        "sec_g_same";
        "sec_p_a";
        "sec_same_g";
        "sec_same_p";
        "sec_tie_b";
        "sec_tie_c";
        "sec_tie_a";
        "sec_weird";
      ]);
  check "unfiltered names sorted" (names items = List.sort String.compare (names items));
  (* No-db collection: the handler sort/filter must hold on its
     own, with seeded rows in reverse time_created order and a
     stored global row carrying a project_id. *)
  let mem_state = Server_gap.make_state ~directory:dir () in
  Server_gap.set_flags mem_state
    (Json.Object [ ("env_secrets", Json.Bool true) ]);
  let seeded ~id ~name ~scope ?project_id ~created () =
    Json.Object
      ([ ("id", Json.String id); ("name", Json.String name);
         ("scope", Json.String scope) ]
      @ (match project_id with
         | Some p -> [ ("projectID", Json.String p) ]
         | None -> [])
      @ [ ("value", Json.String "v");
          ("timeCreated", Json.Number (string_of_int created));
          ("timeUpdated", Json.Number (string_of_int created)) ])
  in
  Server_gap.seed mem_state "secret"
    [
      seeded ~id:"mem_tie_a" ~name:"TIE_KEY" ~scope:"project"
        ~project_id:"proj_a" ~created:3000 ();
      seeded ~id:"mem_tie_b" ~name:"TIE_KEY" ~scope:"project"
        ~project_id:"proj_b" ~created:1000 ();
      seeded ~id:"mem_tie_c" ~name:"TIE_KEY" ~scope:"project"
        ~project_id:"proj_c" ~created:2000 ();
      seeded ~id:"mem_g_other" ~name:"GLOB_OTHER" ~scope:"global"
        ~project_id:"proj_other" ~created:200 ();
      seeded ~id:"mem_g_null" ~name:"GLOB_NULL" ~scope:"global" ~created:100
        ();
    ];
  let items =
    items_of (call_on mem_state "/api/experimental/secret?scope=project")
  in
  check "no-db tiebreak time_created order"
    (ids items = [ "mem_tie_b"; "mem_tie_c"; "mem_tie_a" ]);
  let items =
    items_of (call_on mem_state "/api/experimental/secret?projectID=proj_a")
  in
  check "no-db projectID excludes global-other"
    (ids items = [ "mem_g_null"; "mem_tie_a" ]);
  if !failures <> [] then begin
    Printf.printf "par764: %d/%d failed: %s\n" (List.length !failures) !total
      (String.concat ", " (List.rev !failures));
    exit 1
  end;
  Printf.printf "par764: %d checks ok\n" !total
