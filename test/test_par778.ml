(* par778: serve experimental.usage.limits credential selection.

   Original (read-only text, ~/workspace/opencode):
   core/src/usage-limits.ts get() reads
   integrations.connection.active("opencode") and resolves that
   one connection; no connection, an external credential, or a
   credential without metadata.orgID answers null, a resolution
   or Console failure is ServiceUnavailableError service
   "opencode" (handlers/usage.ts).
   core/src/integration.ts connection.active is
   resolveConnections(entry, own, shared)[0]: own credentials
   come from credentials.list (core/src/credential.ts rows:
   active ASC, time_created ASC, id ASC) reversed, so the
   selection is the newest stored-active row, or the newest
   row overall when none is stored active (legacy NULL-active
   rows) -- the same currentActive selection credential.list /
   activate / remove use (par776/par777).
   The gap: ococ picks the first opencode row after a stable
   active-first sort of the ascending collection, i.e. the
   OLDEST stored-active row of a multi-active integration and
   the OLDEST row of a legacy NULL-active integration. Usage
   limits then read the wrong workspace (or null / a spurious
   unavailable) whenever the rows differ.
   Rows are distinguished by metadata.orgID: the selected row
   carrying orgID + a dead local Console server answers 503,
   a selected row without orgID (or external) answers 200
   data null. Clone is 2.5.1-era text vs the 2.6.6 alignment
   target; selection shape is derived from that text, not from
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
    if path <> "/" && path <> "." && path <> "" && not (Sys.file_exists path)
    then begin
      go (Filename.dirname path);
      Unix.mkdir path 0o755
    end
  in
  go dir

let org_value =
  {|{"type":"key","key":"k-org","metadata":{"orgID":"wrk_778","server":"http://127.0.0.1:1"}}|}

let plain_value = {|{"type":"key","key":"k-plain"}|}
let external_value = {|{"type":"external","methodID":"m778"}|}

let () =
  let root = Filename.temp_file "par778" "" in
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
  Server_gap.default_state.Server_gap.project_id <- "proj_778";
  Server_gap.attach_db Server_gap.default_state db;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:root ~project_id:"proj_778"
      ~version:"2.6.6" store
  in
  let call () =
    let request =
      match
        Http_server.parse_request
          "GET /api/experimental/usage/limits HTTP/1.1\r\nhost: \
           localhost\r\ncontent-length: 0\r\n\r\n"
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_handlers.handler ctx) request
  in
  let exec sql =
    match Sqlite_store.exec db sql with
    | Ok _ -> ()
    | Error error -> failwith (Sqlite_store.error_to_string error)
  in
  let seed id integration active created value =
    let active_sql =
      match active with
      | None -> "NULL"
      | Some flag -> if flag then "1" else "0"
    in
    exec
      (Printf.sprintf
         "INSERT INTO credential (id, integration_id, label, value, \
          active, time_created, time_updated) VALUES ('%s', '%s', \
          '%s-label', '%s', %s, %d, %d);"
         id integration id value active_sql created created)
  in
  let reset () = exec "DELETE FROM credential;" in
  let expect_null name =
    let r = call () in
    check name
      (r.status = 200
      &&
      match Json.parse r.body with
      | Ok json -> Json.find "data" json = Some Json.Null
      | Error _ -> false)
  in
  let expect_unavailable name =
    let r = call () in
    check name
      (r.status = 503
      && contains r.body {|"_tag":"ServiceUnavailableError"|}
      && contains r.body {|"service":"opencode"|})
  in
  (* --- no credential: null --- *)
  reset ();
  expect_null "no credential answers null";
  (* --- legacy NULL-active pair: newest row is the selection --- *)
  reset ();
  seed "cred_l1" "opencode" None 1 plain_value;
  seed "cred_l2" "opencode" None 2 org_value;
  expect_unavailable "legacy pair selects newest (org) row";
  reset ();
  seed "cred_l1" "opencode" None 1 org_value;
  seed "cred_l2" "opencode" None 2 plain_value;
  expect_null "legacy pair selects newest (plain) row";
  (* --- multi-active pair: newest stored-active row wins --- *)
  reset ();
  seed "cred_m1" "opencode" (Some true) 1 plain_value;
  seed "cred_m2" "opencode" (Some true) 2 org_value;
  expect_unavailable "multi-active selects newest active (org) row";
  reset ();
  seed "cred_m1" "opencode" (Some true) 1 org_value;
  seed "cred_m2" "opencode" (Some true) 2 plain_value;
  expect_null "multi-active selects newest active (plain) row";
  (* --- ordinary single active --- *)
  reset ();
  seed "cred_o1" "opencode" (Some false) 1 org_value;
  seed "cred_o2" "opencode" (Some true) 2 plain_value;
  expect_null "single active plain row answers null";
  reset ();
  seed "cred_o1" "opencode" (Some false) 1 plain_value;
  seed "cred_o2" "opencode" (Some true) 2 org_value;
  expect_unavailable "single active org row is read";
  (* --- other integrations do not leak in --- *)
  reset ();
  seed "cred_x1" "other" (Some true) 1 org_value;
  seed "cred_x2" "opencode" (Some true) 2 plain_value;
  expect_null "other integration org row ignored";
  (* --- external selection answers null, older key not read --- *)
  reset ();
  seed "cred_e1" "opencode" None 1 org_value;
  seed "cred_e2" "opencode" None 2 external_value;
  expect_null "external newest selection answers null";
  (* --- no-db collection path --- *)
  Server_gap.default_state.Server_gap.db <- None;
  let entry id active value =
    Json.Object
      [
        ("id", Json.String id);
        ("integrationID", Json.String "opencode");
        ("label", Json.String (id ^ "-label"));
        ("active", Json.Bool active);
        ( "value",
          match Json.parse value with
          | Ok json -> json
          | Error error -> failwith (Json.error_to_string error) );
      ]
  in
  Server_gap.seed Server_gap.default_state "credential"
    [ entry "cred_g1" true org_value; entry "cred_g2" true plain_value ];
  expect_null "no-db multi-active selects last active row";
  Server_gap.seed Server_gap.default_state "credential"
    [ entry "cred_h1" false plain_value; entry "cred_h2" false org_value ];
  expect_unavailable "no-db legacy pair selects last row";
  if !failures <> [] then begin
    Printf.eprintf "test_par778: %d/%d failed\n" (List.length !failures) !total;
    List.iter (fun name -> Printf.eprintf "  FAIL %s\n" name) (List.rev !failures);
    exit 1
  end;
  Printf.printf "test_par778 ok (%d checks)\n" !total
