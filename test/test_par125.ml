(* par125: session message/part dual-serve vs original v2.5.1
   (fresh HOME, shell + synthetic messages): list shape, cursor
   walk, order/type filters, bad session/message ids, legacy
   paths (Web fallback) and non-GET methods mostly matched.
   Diffs fixed in session.messages query decoding:
   - limit<=0 wording is "greater than or equal to 1".
   - limit parses with JS Number semantics (" 2", "2.0", "0x10",
     "1e2" ok; "1.5"/"NaN"/"Infinity" integer error; "" is 0).
   - repeated limit/cursor/order/type keys fail scalar decode
     (Expected string / enum wording), not first-wins.
   - empty cursor counts as absent (also with order). *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("par125: " ^ name)

let contains haystack needle =
  let hl = String.length haystack and nl = String.length needle in
  let rec go i =
    i + nl <= hl && (String.sub haystack i nl = needle || go (i + 1))
  in
  nl = 0 || go 0

let request_of method_ path ?(body = "") () =
  match
    Http_server.parse_request
      (Printf.sprintf
         "%s %s HTTP/1.1\r\nhost: localhost\r\ncontent-length: %d\r\n\r\n%s"
         method_ path (String.length body) body)
  with
  | Ok request -> request
  | Error message -> failwith message

let () =
  let dir = Filename.temp_file "par125" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  let db =
    match Sqlite_store.open_store (Filename.concat dir "test.db") with
    | Ok db -> db
    | Error error -> failwith (Sqlite_store.error_to_string error)
  in
  ignore
    (Sqlite_store.exec db
       (Printf.sprintf
          "INSERT OR IGNORE INTO project (id, worktree, sandboxes, \
           time_created, time_updated) VALUES ('proj_1', %s, '[]', 1, 1);"
          (Sqlite_store.sql_text dir)));
  Server_gap.attach_db Server_gap.default_state db;
  Server_gap.default_state.Server_gap.project_id <- "proj_1";
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:dir ~project_id:"proj_1"
      ~version:"2.5.1" store
  in
  let bus = Server_sse.create_bus () in
  let producer = Server_events.of_context ctx bus in
  let call method_ path ?(body = "") () =
    Http_server.handle ~handler:(Server_events.handler ctx producer)
      (request_of method_ path ~body ())
  in
  let sid = "ses_par125" in
  let response =
    call "POST" "/api/session"
      ~body:(Printf.sprintf {|{"id":"%s"}|} sid) ()
  in
  check "create session" (response.status < 300);
  let get query = call "GET" ("/api/session/" ^ sid ^ "/message" ^ query) () in
  (* limit wording *)
  let response = get "?limit=0" in
  check "limit 0 status" (response.status = 400);
  check "limit 0 wording"
    (contains response.body "greater than or equal to 1");
  let response = get "?limit=" in
  check "limit empty wording"
    (contains response.body "greater than or equal to 1");
  (* JS Number parsing *)
  List.iter
    (fun query ->
      let response = get query in
      check ("limit parses " ^ query) (response.status = 200))
    [ "?limit=%202"; "?limit=2%20"; "?limit=2.0"; "?limit=0x10";
      "?limit=1e2"; "?limit=020" ];
  List.iter
    (fun query ->
      let response = get query in
      check ("limit integer " ^ query)
        (response.status = 400
        && contains response.body "Expected an integer"))
    [ "?limit=1.5"; "?limit=NaN"; "?limit=Infinity"; "?limit=.5";
      "?limit=abc" ];
  (* repeated keys *)
  let response = get "?limit=2&limit=3" in
  check "dup limit"
    (response.status = 400 && contains response.body "Expected string");
  let response = get "?cursor=a&cursor=b" in
  check "dup cursor"
    (response.status = 400 && contains response.body "Expected string");
  let response = get "?order=asc&order=desc" in
  check "dup order"
    (response.status = 400 && contains response.body {|\"asc\" | \"desc\"|});
  let response = get "?type=user&type=shell" in
  check "dup type"
    (response.status = 400 && contains response.body {|\"idle\"|});
  (* empty cursor is absent *)
  let response = get "?cursor=" in
  check "empty cursor" (response.status = 200);
  let response = get "?cursor=&order=asc" in
  check "empty cursor with order" (response.status = 200);
  (* bracket keys decode as array/object where a scalar is
     expected, in SessionMessagesQuery field order (limit, order,
     cursor, type); schema errors beat handler cursor errors *)
  let bad query field =
    let response = get query in
    check
      ("messages query " ^ query)
      (response.status = 400
      && contains response.body ("at [\\\"" ^ field ^ "\\\"]"))
  in
  bad "?limit[]=2" "limit";
  bad "?limit[0]=2" "limit";
  bad "?limit[foo]=2" "limit";
  bad "?limit%5B%5D=2" "limit";
  bad "?limit=2&limit[]=3" "limit";
  bad "?order[]=asc" "order";
  bad "?cursor[foo]=x" "cursor";
  bad "?type[]=user" "type";
  bad "?limit=abc&order=sideways" "limit";
  bad "?order=sideways&cursor=xyz" "order";
  bad "?type=nope&cursor=xyz" "type";
  bad "?cursor=a&cursor=b&order=sideways" "order";
  bad "?type[]=user&limit=abc" "limit";
  let response = get "?zzz=1&zzz[foo]=2" in
  check "unknown bracket ignored" (response.status = 200);
  (* session asset list query: schema order type (ArrayEnsure),
     order, counts, source, messageID, distinct, limit, cursor;
     scalar dup/bracket rejected, type repeat/bracket-array legal *)
  Server_gap.set_flags Server_gap.default_state
    (Json.Object [ ("session_asset", Json.Bool true) ]);
  let aget query =
    call "GET" ("/api/experimental/session/" ^ sid ^ "/asset" ^ query) ()
  in
  let abad query field =
    let response = aget query in
    check
      ("asset query " ^ query)
      (response.status = 400
      && contains response.body ("at [\\\"" ^ field ^ "\\\"]"))
  in
  List.iter
    (fun query ->
      let response = aget query in
      check ("asset legal " ^ query) (response.status = 200))
    [ ""; "?type=image&type=video"; "?type[]=image&type[1]=video";
      "?counts=true&distinct=false&order=desc&limit=5&source=user";
      "?messageID=msg_x&cursor=1.2" ];
  abad "?type[foo]=image" "type";
  abad "?type[]=nope" "type";
  abad "?type[0]=nope" "type";
  abad "?order=asc&order=desc" "order";
  abad "?order[]=asc" "order";
  abad "?counts=true&counts=false" "counts";
  abad "?counts[foo]=true" "counts";
  abad "?source=user&source=tool" "source";
  abad "?source[]=user" "source";
  abad "?messageID=msg_a&messageID=msg_b" "messageID";
  abad "?messageID[0]=msg_a" "messageID";
  abad "?messageID=xyz" "messageID";
  abad "?distinct=true&distinct=false" "distinct";
  abad "?distinct[]=true" "distinct";
  abad "?limit=2&limit=3" "limit";
  abad "?limit[]=2" "limit";
  abad "?limit=abc" "limit";
  abad "?limit=-1" "limit";
  abad "?cursor=1.2&cursor=3.4" "cursor";
  abad "?cursor[foo]=1.2" "cursor";
  abad "?distinct=yes&source=nope" "source";
  abad "?distinct=yes&messageID=xyz" "messageID";
  abad "?limit=abc&distinct=yes" "distinct";
  abad "?limit[]=2&order=sideways" "order";
  abad "?cursor=1.2&cursor=3.4&counts=yes" "counts";
  print_endline "par125 ok"
