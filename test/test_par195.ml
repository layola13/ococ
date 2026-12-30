(* par195: auth/integration endpoints dual-serve vs original
   v2.5.1 (fresh HOME, Basic auth, probes only 127.0.0.1;
   171-case matrix: integration get/routing/methods, connect
   key/external/oauth/command decode + key lifecycle, attempt
   status/complete/cancel, credential item/activate/delete
   lifecycle, wellknown, /auth/connect variants, location
   query forms, content-type/BOM/dup-key).
   Already matched: all of the above except the diffs below
   (catalog snapshot count 340 vs 339, err refs, and the cold
   location-activation empty-list timing aside).
   Diffs fixed:
   - A bare scalar location query (location=/tmp, location,
     location={...}) on any integration operation (list/get/
     connect/attempt/wellknown) was ignored; the original
     query schema has location as an object and rejects it
     400 InvalidRequestError kind Query before payload decode.
     Credential operations have no location query and ignore
     it, as before.
   - The gap pv_validate duplicate of that branch only knew
     the bare scalar; the bracket forms the generic location
     layer rejects (location[], location[directory][]) still
     passed on integration operations through this entry.
     Synced to the same LocationQuery shapes/wording.
   - /auth/connect/<code>/ (trailing slashes) answered bare
     404 when authorized; the original router still matches
     server.connect and redeems the code, while the pairing
     auth exemption stays exact (unauthenticated trailing
     slash is Authentication required, code not consumed). *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("par195: " ^ name)

let contains haystack needle =
  let hl = String.length haystack and nl = String.length needle in
  let rec go i =
    i + nl <= hl && (String.sub haystack i nl = needle || go (i + 1))
  in
  nl = 0 || go 0

let () =
  let dir = Filename.temp_file "par195" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  let state = Server_gap.make_state ~directory:dir () in
  state.Server_gap.auth <-
    { Server_auth.password = Some "par195pw"; username = "opencode" };
  Server_gap.seed state "integration"
    [
      Json.Object
        [
          ("id", Json.String "anthropic");
          ("name", Json.String "Anthropic");
          ( "methods",
            Json.Array
              [ Json.Object [ ("type", Json.String "key") ] ] );
          ("connections", Json.Array []);
        ];
    ];
  let auth = "authorization: Basic b3BlbmNvZGU6cGFyMTk1cHc=\r\n" in
  let call ?(auth_header = true) ?(body = "") method_ path =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "%s %s HTTP/1.1\r\nhost: localhost\r\n%s\
              content-type: application/json\r\n\
              content-length: %d\r\n\r\n%s"
             method_ path
             (if auth_header then auth else "")
             (String.length body) body)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~password:"par195pw"
      ~handler:(Server_gap.handler state) request
  in
  (* scalar location query: 400 Query on integration ops *)
  List.iter
    (fun (method_, path, body) ->
      let resp = call ~body method_ path in
      check
        ("scalar location 400 " ^ path)
        (resp.status = 400
        && contains resp.body "Expected object"
        && contains resp.body "\"kind\":\"Query\""))
    [
      ("GET", "/api/integration?location=/tmp", "");
      ("GET", "/api/integration/anthropic?location", "");
      ("GET", "/api/integration/anthropic?location=%7B%7D", "");
      ( "POST",
        "/api/integration/anthropic/connect/key?location=/tmp",
        "{\"key\":\"sk-a\"}" );
      ("POST", "/api/integration/anthropic/connect/oauth?location=/tmp", "{}");
      ( "GET",
        "/api/integration/anthropic/connect/oauth/att-x?location=/tmp",
        "" );
      ( "DELETE",
        "/api/integration/anthropic/connect/command/att-x?location=/tmp",
        "" );
      ( "POST",
        "/api/experimental/integration/wellknown?location=/tmp",
        "{\"url\":\"http://127.0.0.1:9/x\"}" );
    ];
  (* object location and credential scalar location still pass *)
  let ok = call "GET" "/api/integration/anthropic?location[directory]=" in
  check "object location ok" (ok.status = 200);
  let cred = call "GET" "/api/credential?location=/tmp" in
  check "credential scalar location ignored" (cred.status = 200);
  (* bracket location forms on the gap pv_validate duplicate
     branch, synced with the generic location layer (par196):
     location[]/location[0] fail Expected object at
     ["location"]; location[directory][]/[x] and plain+bracket
     mixes fail Expected string at ["location"]["directory"],
     before payload decode; repeated plain, unknown subkeys
     and credential bracket forms still pass. *)
  let obj_w = "Expected object\\n  at [\\\"location\\\"]" in
  let dir_w = "Expected string\\n  at [\\\"location\\\"][\\\"directory\\\"]" in
  let rejected wording (method_, path, body) =
    let resp = call ~body method_ path in
    check ("bracket location 400 " ^ path)
      (resp.status = 400 && contains resp.body wording
      && contains resp.body "\"kind\":\"Query\"")
  in
  List.iter (rejected obj_w)
    [ ("GET", "/api/integration?location[]=/tmp", "");
      ("GET", "/api/integration/anthropic?location[0]=/tmp", "");
      ("POST", "/api/integration/anthropic/connect/key?location[1]=/tmp",
       "{\"key\":\"sk-a\"}");
      ("GET", "/api/integration/anthropic/connect/oauth/att-x?location[]=/tmp", "");
      ("POST", "/api/experimental/integration/wellknown?location[]=/tmp",
       "{\"url\":\"http://127.0.0.1:9/x\"}");
      (* outer array beats nested directory *)
      ("GET", "/api/integration?location[]=/tmp&location[directory][]=/tmp", "");
      (* encoded brackets *)
      ("GET", "/api/integration/anthropic?location%5B%5D=/tmp", "");
      (* query beats payload decode *)
      ("POST", "/api/integration/anthropic/connect/key?location[]=/tmp", "{}") ];
  List.iter (rejected dir_w)
    [ ("GET", "/api/integration?location[directory][]=/tmp", "");
      ("GET", "/api/integration/anthropic?location[directory][x]=/tmp", "");
      ("POST",
       "/api/integration/anthropic/connect/key?location[directory]=/tmp&location[directory][]=/etc",
       "{\"key\":\"sk-a\"}");
      ("DELETE",
       "/api/integration/anthropic/connect/command/att-x?location[directory][0]=/tmp",
       "");
      ("POST", "/api/experimental/integration/wellknown?location[directory][]=/tmp",
       "{\"url\":\"http://127.0.0.1:9/x\"}");
      ("GET", "/api/integration?location%5Bdirectory%5D%5B%5D=/tmp", "") ];
  List.iter
    (fun (method_, path, body) ->
      let resp = call ~body method_ path in
      check ("bracket location ok " ^ path) (resp.status = 200))
    [ ("GET", "/api/integration/anthropic?location[directory]=", "");
      ("GET",
       "/api/integration/anthropic?location[directory]=&location[directory]=/etc",
       "");
      ("GET", "/api/integration/anthropic?location[workspaceID]=ws1", "");
      ("GET", "/api/integration/anthropic?location[workspaceID][]=ws1", "");
      ("GET", "/api/integration/anthropic?location[unknown][x]=1", "");
      ("GET", "/api/credential?location[]=/tmp", "");
      ("GET", "/api/credential?location[directory][]=/tmp", "") ];
  (* pairing connect trailing slash *)
  let pair = call ~body:"{}" "POST" "/api/pair" in
  check "pair issued" (pair.status = 200);
  let code =
    match Json.parse_strict pair.body with
    | Ok json -> (
        match Json.find "code" json with
        | Some (Json.String code) -> code
        | _ -> failwith "par195: pair code")
    | Error _ -> failwith "par195: pair body"
  in
  let trailing_noauth =
    call ~auth_header:false "GET" ("/auth/connect/" ^ code ^ "/")
  in
  check "trailing slash not exempt"
    (trailing_noauth.status = 401
    && contains trailing_noauth.body "Authentication required");
  let trailing = call "GET" ("/auth/connect/" ^ code ^ "/") in
  check "trailing slash redeems when authorized"
    (trailing.status = 200 && contains trailing.body "\"token\"");
  let after = call ~auth_header:false "GET" ("/auth/connect/" ^ code) in
  check "code consumed by trailing redemption"
    (after.status = 401
    && contains after.body "Pairing link expired or already used");
  let head = call "HEAD" "/auth/connect/xyz/" in
  check "head trailing 401" (head.status = 401);
  let post = call ~body:"{}" "POST" "/auth/connect/xyz/" in
  check "post trailing 404" (post.status = 404);
  let extra = call "GET" "/auth/connect/xyz/extra" in
  check "extra segment 404" (extra.status = 404);
  print_endline "test_par195 ok"
