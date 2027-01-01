(* par776: serve credential.list active shaping.
   Original (read-only text, ~/workspace/opencode):
   server/src/handlers/credential.ts entries() derives the
   public active flag, it does not echo the stored one:
   selected is built by overwriting per integrationID while
   walking credential.all(), so the last row per integration
   in all() order (core/src/credential.ts rows(): active ASC,
   time_created ASC, id ASC) is the selected one, and
   active = (selected === item.id). Exactly one entry per
   integration reports active=true: the newest stored-active
   row when one exists, otherwise the newest row overall
   (legacy rows carry active NULL and the newest is selected,
   per the create() pin comment). credential.create answers
   through the same entries() projection over
   credential.list(integrationID).
   The true gap: ococ credential.list echoes the stored flag
   (NULL and 0 both read false, every stored 1 reads true),
   so a legacy integration reports no active credential and
   a multi-active integration reports several.
   Clone is 2.5.1-era text vs the 2.6.6 alignment target;
   schema/handler shape is derived from that text, not from
   a dual-serve capture.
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
    if path <> "/" && path <> "." && path <> ""
       && not (Sys.file_exists path)
    then begin
      go (Filename.dirname path);
      Unix.mkdir path 0o755
    end
  in
  go dir

let () =
  let root = Filename.temp_file "par776" "" in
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
  Server_gap.default_state.Server_gap.project_id <- "proj_776";
  Server_gap.attach_db Server_gap.default_state db;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:root ~project_id:"proj_776"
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
            'default', '{\"type\":\"key\",\"key\":\"k-%s\"}', %s, %d, %d);"
           id integration id active_sql created created)
    with
    | Ok _ -> ()
    | Error error -> failwith (Sqlite_store.error_to_string error)
  in
  (* Legacy integration: active NULL on every row. *)
  seed "cred_a1" "int-a" None 1;
  seed "cred_a2" "int-a" None 2;
  (* Multi-active integration: two stored 1 flags. *)
  seed "cred_b1" "int-b" (Some true) 1;
  seed "cred_b2" "int-b" (Some true) 2;
  (* Ordinary integration: one stored active. *)
  seed "cred_c1" "int-c" (Some false) 1;
  seed "cred_c2" "int-c" (Some true) 2;
  (* Single stored-inactive row. *)
  seed "cred_d1" "int-d" (Some false) 1;
  let list = call "GET" "/api/credential" () in
  check
    (Printf.sprintf "credential.list 200 (got %d %s)" list.status list.body)
    (list.status = 200);
  let entries =
    match Json.parse list.body with
    | Ok json -> (
        match Json.find "data" json with
        | Some (Json.Array items) -> items
        | _ -> [])
    | Error _ -> []
  in
  let active_of id =
    List.find_map
      (fun item ->
        match Json.find "id" item with
        | Some (Json.String found) when found = id -> (
            match Json.find "active" item with
            | Some (Json.Bool flag) -> Some flag
            | _ -> None)
        | _ -> None)
      entries
  in
  check "list carries all seven seeded entries"
    (List.length entries = 7);
  check "legacy older row inactive" (active_of "cred_a1" = Some false);
  check "legacy newest row selected active"
    (active_of "cred_a2" = Some true);
  check "multi-active older row inactive"
    (active_of "cred_b1" = Some false);
  check "multi-active newest row active" (active_of "cred_b2" = Some true);
  check "ordinary inactive stays inactive" (active_of "cred_c1" = Some false);
  check "ordinary active stays active" (active_of "cred_c2" = Some true);
  check "single stored-inactive row selected active"
    (active_of "cred_d1" = Some true);
  check "entry field order id,integrationID,label,active,value"
    (contains list.body
       "{\"id\":\"cred_c2\",\"integrationID\":\"int-c\",\"label\":\
        \"default\",\"active\":true,\"value\":{\"type\":\"key\",\
        \"key\":\"k-cred_c2\"}}");
  (* credential.create answers through the same projection. *)
  let create id activate =
    call "POST" "/api/credential"
      ~body:
        (Json.to_string
           (Json.Object
              [
                ("id", Json.String id);
                ("integrationID", Json.String "int-e");
                ( "value",
                  Json.Object
                    [
                      ("type", Json.String "key");
                      ("key", Json.String ("k-" ^ id));
                    ] );
                ("activate", Json.Bool activate);
              ]))
      ()
  in
  let first = create "cred_e1" false in
  check
    (Printf.sprintf "create first activate=false still active (got %d %s)"
       first.status first.body)
    (first.status = 200 && contains first.body "\"active\":true");
  let second = create "cred_e2" false in
  check
    (Printf.sprintf "create second activate=false inactive (got %d %s)"
       second.status second.body)
    (second.status = 200 && contains second.body "\"active\":false");
  let dup = create "cred_e1" true in
  check
    (Printf.sprintf "duplicate id conflicts (got %d %s)" dup.status dup.body)
    (dup.status = 409
    && contains dup.body "Credential already exists: cred_e1");
  let list = call "GET" "/api/credential" () in
  let entries =
    match Json.parse list.body with
    | Ok json -> (
        match Json.find "data" json with
        | Some (Json.Array items) -> items
        | _ -> [])
    | Error _ -> []
  in
  let active_of id =
    List.find_map
      (fun item ->
        match Json.find "id" item with
        | Some (Json.String found) when found = id -> (
            match Json.find "active" item with
            | Some (Json.Bool flag) -> Some flag
            | _ -> None)
        | _ -> None)
      entries
  in
  check "after creates e1 active, e2 inactive"
    (active_of "cred_e1" = Some true && active_of "cred_e2" = Some false);
  if !failures <> [] then begin
    Printf.eprintf "test_par776: %d/%d failed\n" (List.length !failures)
      !total;
    List.iter (fun name -> Printf.eprintf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end;
  Printf.printf "test_par776 ok (%d checks)\n" !total
