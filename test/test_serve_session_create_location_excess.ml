(* serve session.create location nested-struct excess.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): session.create payload location is
   Location.PublicRef (protocol/src/groups/session.ts,
   schema/src/location.ts: Ref { directory, workspaceID? } minus
   workspaceID, so { directory } only), and the success shape is
   PublicSessionInfo, whose location is PublicRef too. No
   onExcessProperty:"error" is configured for HttpApi payload
   decode, so Effect Schema strips excess keys inside the
   location Struct whatever their type: a client-sent
   workspaceID never reaches the session row and never echoes.
   metadata is a Record, so a workspaceID key inside metadata is
   legal and kept. The handler still picked location.workspaceID
   into the row (the q44/q45 adjacent residual), so it was stored
   and echoed by create/get/list/export. Failures are collected
   so the red-probe count shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i = i + n <= h && (String.sub haystack i n = needle || go (i + 1)) in
  n = 0 || go 0

(* Export is pretty-printed, serve responses compact; squash
   whitespace so substring checks cover both. *)
let squash body =
  String.concat "" (String.split_on_char ' ' body)
  |> String.split_on_char '\n' |> String.concat ""
  |> String.split_on_char '\t' |> String.concat ""

(* Excess markers must not echo. A workspaceID key inside the
   metadata Record is legal, so clean keys on the markers, not
   on the word workspaceID; the exact location shape is checked
   separately. *)
let clean body =
  let body = squash body in
  not (contains body "EXCESS") && not (contains body "bogus")
  && not (contains body "ws_q46")

let () =
  let dir = Filename.temp_file "serveq46" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  Unix.putenv "HOME" dir;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:dir ~project_id:"proj_1"
      ~version:"2.6.6" store
  in
  let call method_ path ?(body = "") () =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "%s %s HTTP/1.1\r\nhost: localhost\r\n\
              content-type: application/json\r\ncontent-length: %d\r\n\r\n%s"
             method_ path (String.length body) body)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_handlers.handler ctx) request
  in
  let location_exact body =
    contains (squash body)
      (Printf.sprintf "\"location\":{\"directory\":%S}" dir)
  in
  let sid = "ses_q46create00000000000001" in
  (* workspaceID plus excess of every JSON type and sibling-shape
     fields (projectID/subpath/variant) inside location, top-level
     excess; legal title and metadata Record keys (incl. a
     workspaceID key inside metadata) kept. *)
  let r =
    call "POST" "/api/session"
      ~body:
        (Printf.sprintf
           {|{"id":%S,"title":"q46 title","bogus":"TOPEXCESS","metadata":{"keep":1,"workspaceID":"keep-meta","any":{"nested":[1,2]}},"location":{"directory":%S,"workspaceID":"ws_q46main","bogus":"LOCEXCESS","num":42,"flag":true,"nil":null,"nested":{"a":1},"arr":[1],"projectID":"EXCESSPROJ","subpath":"EXCESSSUB","variant":"EXCESSVAR"}}|}
           sid dir)
      ()
  in
  check
    (Printf.sprintf "create location excess accepted (got %d %s)" r.status
       r.body)
    (r.status = 200);
  check
    (Printf.sprintf "create response location excess stripped (%s)" r.body)
    (clean r.body && location_exact r.body
    && contains (squash r.body) "q46title"
    && contains (squash r.body) "\"workspaceID\":\"keep-meta\""
    && contains (squash r.body) "\"any\":{\"nested\":[1,2]}");
  let g = call "GET" ("/api/session/" ^ sid) () in
  check
    (Printf.sprintf "get location excess stripped (%d %s)" g.status g.body)
    (g.status = 200 && clean g.body && location_exact g.body);
  let l = call "GET" "/api/session" () in
  check
    (Printf.sprintf "list location excess stripped (%d %s)" l.status l.body)
    (l.status = 200 && clean l.body && contains l.body sid);
  let e =
    call "GET" ("/api/experimental/session/" ^ sid ^ "/export") ()
  in
  check
    (Printf.sprintf "export location excess stripped (%d %s)" e.status e.body)
    (e.status = 200 && clean e.body && location_exact e.body);
  (* Stored row: the excess never reached it. *)
  (match Session_store.get store sid with
  | Some session ->
      check
        (Printf.sprintf
           "stored row workspaceID not picked (directory %s workspaceID %s)"
           session.Session.location.directory
           (Option.value session.Session.location.workspaceID
              ~default:"<none>"))
        (session.Session.location.directory = dir
        && session.Session.location.workspaceID = None)
  | None -> check "stored row exists" false);
  (* Excess workspaceID of non-string types strips the same way:
     the key is not in the Struct, so its value is never decoded. *)
  let typed_ok =
    List.for_all
      (fun (suffix, value) ->
        let id = "ses_q46typed" ^ suffix in
        let r =
          call "POST" "/api/session"
            ~body:
              (Printf.sprintf
                 {|{"id":%S,"location":{"directory":%S,"workspaceID":%s,"bogus":"LOCEXCESS"}}|}
                 id dir value)
            ()
        in
        r.status = 200 && clean r.body && location_exact r.body)
      [
        ("0000000000001", "42");
        ("0000000000002", "true");
        ("0000000000003", {|{"bogus":"LOCEXCESS"}|});
        ("0000000000004", "[1,2]");
        ("0000000000005", "null");
      ]
  in
  check "create wrong-typed workspaceID excess stripped" typed_ok;
  (* Child create: parentID plus a location carrying workspaceID
     excess (same directory as the parent, so the parent-location
     face is not entangled). *)
  let child = "ses_q46child000000000000001" in
  let r =
    call "POST" "/api/session"
      ~body:
        (Printf.sprintf
           {|{"id":%S,"parentID":%S,"location":{"directory":%S,"workspaceID":"ws_q46child","bogus":"LOCEXCESS"}}|}
           child sid dir)
      ()
  in
  check
    (Printf.sprintf "child create location excess stripped (%d %s)" r.status
       r.body)
    (r.status = 200 && clean r.body && location_exact r.body
    && contains (squash r.body)
         (Printf.sprintf "\"parentID\":%S" sid));
  (* Idempotent retry with the same id returns the recorded
     session unchanged, excess and all stripped. *)
  let r =
    call "POST" "/api/session"
      ~body:
        (Printf.sprintf
           {|{"id":%S,"location":{"directory":%S,"workspaceID":"ws_q46retry","bogus":"LOCEXCESS"}}|}
           sid dir)
      ()
  in
  check
    (Printf.sprintf "create retry location excess stripped (%d %s)" r.status
       r.body)
    (r.status = 200 && clean r.body && location_exact r.body);
  (* Legal-only and absent location pins: no regression. *)
  let r =
    call "POST" "/api/session"
      ~body:
        (Printf.sprintf
           {|{"id":"ses_q46legal00000000000001","location":{"directory":%S}}|}
           dir)
      ()
  in
  check
    (Printf.sprintf "create legal location kept (%d %s)" r.status r.body)
    (r.status = 200 && clean r.body && location_exact r.body);
  let r =
    call "POST" "/api/session"
      ~body:{|{"id":"ses_q46noloc00000000000001"}|} ()
  in
  check
    (Printf.sprintf "create without location defaults (%d %s)" r.status
       r.body)
    (r.status = 200 && clean r.body && location_exact r.body);
  (* Wrong-shaped location still rejects as a Payload error and
     creates nothing. *)
  let r =
    call "POST" "/api/session"
      ~body:
        {|{"id":"ses_q46badloc0000000000001","location":"LOCEXCESS"}|} ()
  in
  check
    (Printf.sprintf "create string location rejected (%d %s)" r.status r.body)
    (r.status = 400 && contains r.body "Location.PublicRef");
  let g = call "GET" "/api/session/ses_q46badloc0000000000001" () in
  check
    (Printf.sprintf "get after reject is 404 (%d %s)" g.status g.body)
    (g.status = 404);
  if !failures <> [] then (
    Printf.printf
      "test_serve_session_create_location_excess: %d/%d failed: %s\n"
      (List.length !failures) !total
      (String.concat "; " (List.rev !failures));
    exit 1)
  else
    Printf.printf "test_serve_session_create_location_excess ok (%d checks)\n"
      !total
