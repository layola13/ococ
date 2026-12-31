(* par746: serve session.create parentID + explicit location.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): payload location is Location.PublicRef
   annotated "Ignored when parentID is set"
   (protocol/src/groups/session.ts); the handler drops it when
   parentID is present (server/src/handlers/session.ts) and core
   create resolves location = parent.location, project from that
   directory, subpath relative to that project
   (core/src/session.ts). Payload decode still runs first, so a
   wrong-shaped location (non-object, missing or non-string
   directory) is a 400 Payload error even with parentID, while a
   relative/empty directory string passes the AbsolutePath brand
   (schema/src/schema.ts: brand only) and is then ignored with
   the rest of the location. Schema-derived, not a dual-serve
   capture. Failures are collected so the red count shows. *)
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

let squash body =
  String.concat "" (String.split_on_char ' ' body)
  |> String.split_on_char '\n' |> String.concat ""
  |> String.split_on_char '\t' |> String.concat ""

let () =
  let root = Filename.temp_file "par746" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  Unix.mkdir (Filename.concat root ".git") 0o755;
  let sub = Filename.concat root "sub" in
  Unix.mkdir sub 0o755;
  let deep = Filename.concat sub "deep" in
  Unix.mkdir deep 0o755;
  (* A different project the explicit location points at. *)
  let other = Filename.temp_file "par746other" "" in
  Sys.remove other;
  Unix.mkdir other 0o755;
  Unix.mkdir (Filename.concat other ".git") 0o755;
  let other_sub = Filename.concat other "elsewhere" in
  Unix.mkdir other_sub 0o755;
  Unix.putenv "HOME" root;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:root ~project_id:"proj_746"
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
  (* Parent at <root>/sub/deep: server project, subpath sub/deep. *)
  let parent = "ses_par746parent00000000001" in
  let r =
    call "POST" "/api/session"
      ~body:
        (Printf.sprintf {|{"id":%S,"location":{"directory":%S}}|} parent deep)
      ()
  in
  let parent_loc =
    Printf.sprintf "\"location\":{\"directory\":%S}" deep
  in
  check
    (Printf.sprintf "parent create sanity (%d %s)" r.status r.body)
    (r.status = 200 && contains (squash r.body) parent_loc
    && contains (squash r.body) "\"projectID\":\"proj_746\""
    && contains (squash r.body) "\"subpath\":\"sub/deep\"");
  (* A child response/row must carry the parent's location,
     project and subpath, whatever explicit location was sent. *)
  let child_ok id body =
    let r = call "POST" "/api/session" ~body () in
    let row_ok =
      match Session_store.get store id with
      | Some session ->
          session.Session.location.directory = deep
          && session.Session.location.workspaceID = None
          && session.Session.projectID = "proj_746"
          && session.Session.subpath = Some "sub/deep"
          && session.Session.parentID = Some parent
      | None -> false
    in
    (r, row_ok)
  in
  let child_shape r =
    r.Http_server.status = 200
    && contains (squash r.body) parent_loc
    && contains (squash r.body) "\"projectID\":\"proj_746\""
    && contains (squash r.body) "\"subpath\":\"sub/deep\""
    && contains (squash r.body) (Printf.sprintf "\"parentID\":%S" parent)
    && not (contains r.body "ws_par746")
  in
  let cases =
    [
      ( "explicit other-project directory",
        "ses_par746child000000000001",
        Printf.sprintf
          {|{"id":"ses_par746child000000000001","parentID":%S,"location":{"directory":%S}}|}
          parent other_sub );
      ( "explicit nonexistent directory",
        "ses_par746child000000000002",
        Printf.sprintf
          {|{"id":"ses_par746child000000000002","parentID":%S,"location":{"directory":"/nonexistent-par746/nope"}}|}
          parent );
      ( "explicit relative directory",
        "ses_par746child000000000003",
        Printf.sprintf
          {|{"id":"ses_par746child000000000003","parentID":%S,"location":{"directory":"relative/path"}}|}
          parent );
      ( "explicit empty directory",
        "ses_par746child000000000004",
        Printf.sprintf
          {|{"id":"ses_par746child000000000004","parentID":%S,"location":{"directory":""}}|}
          parent );
      ( "explicit workspaceID excess plus other directory",
        "ses_par746child000000000005",
        Printf.sprintf
          {|{"id":"ses_par746child000000000005","parentID":%S,"location":{"directory":%S,"workspaceID":"ws_par746","bogus":1}}|}
          parent other_sub );
      ( "explicit null location",
        "ses_par746child000000000006",
        Printf.sprintf
          {|{"id":"ses_par746child000000000006","parentID":%S,"location":null}|}
          parent );
      ( "no location",
        "ses_par746child000000000007",
        Printf.sprintf {|{"id":"ses_par746child000000000007","parentID":%S}|}
          parent );
    ]
  in
  List.iter
    (fun (name, id, body) ->
      let r, row_ok = child_ok id body in
      check
        (Printf.sprintf "child %s parent wins (%d %s)" name r.status r.body)
        (child_shape r && row_ok))
    cases;
  (* Get of the first child echoes the parent location too. *)
  let g = call "GET" "/api/session/ses_par746child000000000001" () in
  check
    (Printf.sprintf "child get parent location (%d %s)" g.status g.body)
    (child_shape g);
  (* Idempotent retry of a recorded child with a relative explicit
     location returns the recorded session (decode passes, the
     location is dropped before core create). *)
  let r =
    call "POST" "/api/session"
      ~body:
        (Printf.sprintf
           {|{"id":"ses_par746child000000000001","parentID":%S,"location":{"directory":"relative/retry"}}|}
           parent)
      ()
  in
  check
    (Printf.sprintf "child retry relative location ignored (%d %s)" r.status
       r.body)
    (child_shape r);
  (* Decode still runs first: wrong-shaped location is 400 even
     with parentID, and creates nothing. *)
  let bad_cases =
    [
      ("string location", {|"location":"elsewhere"|});
      ("missing directory", {|"location":{}|});
      ("non-string directory", {|"location":{"directory":42}|});
      ("array location", {|"location":[]|});
    ]
  in
  List.iteri
    (fun i (name, location) ->
      let id = Printf.sprintf "ses_par746bad%015d" (i + 1) in
      let r =
        call "POST" "/api/session"
          ~body:
            (Printf.sprintf {|{"id":%S,"parentID":%S,%s}|} id parent location)
          ()
      in
      let g = call "GET" ("/api/session/" ^ id) () in
      check
        (Printf.sprintf "child %s decode 400 (%d %s; get %d)" name r.status
           r.body g.status)
        (r.status = 400 && g.status = 404))
    bad_cases;
  (* An explicit location does not rescue a missing parent. *)
  let r =
    call "POST" "/api/session"
      ~body:
        (Printf.sprintf
           {|{"id":"ses_par746orphan00000000001","parentID":"ses_par746missing0000000001","location":{"directory":%S}}|}
           deep)
      ()
  in
  check
    (Printf.sprintf "missing parent explicit location 404 (%d %s)" r.status
       r.body)
    (r.status = 404 && contains r.body "SessionNotFoundError");
  (* Without parentID the relative-directory defect face is
     unchanged. *)
  let r =
    call "POST" "/api/session"
      ~body:
        {|{"id":"ses_par746rootrel0000000001","location":{"directory":"relative/path"}}|}
      ()
  in
  check
    (Printf.sprintf "root relative location still defect (%d %s)" r.status
       r.body)
    (r.status = 500);
  if !failures <> [] then (
    Printf.printf "test_par746: %d/%d failed: %s\n"
      (List.length !failures) !total
      (String.concat "; " (List.rev !failures));
    exit 1)
  else Printf.printf "test_par746 ok (%d checks)\n" !total
