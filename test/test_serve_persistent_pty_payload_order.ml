(* serve experimental.persistentPty.update/create payload
   field-order parity.
   Original (read-only text, ~/workspace/opencode, clone
   2.5.1): schema/src/persistent-pty.ts UpdateInput is
   { attachmentID?: string, size?: { cols, rows },
     title?: string | null }
   and CreateInput ends with size { cols, rows } -- cols
   before rows. schema/src/pty.ts UpdateInput is the odd one
   out: { title?, size?: { rows, cols } }, rows before cols.
   Payload decode runs in schema field order before the
   handler, so a bad attachmentID must beat a bad size, a bad
   size must beat a bad title, and inside a persistent size a
   bad/missing cols must beat rows, while pty.update keeps
   title-then-size and rows-then-cols. Params decode (ptyID
   prefix) still beats payload decode, and a legal payload
   with a fake ptyID still reaches the handler's 404.
   Failures are collected so the red-probe count is visible. *)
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

let () =
  let dir = Filename.temp_file "serveq29" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:dir ~project_id:"proj_1"
      ~version:"2.5.1" store
  in
  let call ?password method_ path ?(body = "") () =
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
    Http_server.handle ?password ~handler:(Server_handlers.handler ctx)
      request
  in
  let update = "/api/experimental/persistent-pty/pty_fake" in
  let create = "/api/experimental/session/ses_fake/terminal" in
  let payload_error at =
    [ {|"kind":"Payload"|}; Printf.sprintf {|at [%s]|} at ]
  in
  let expect name method_ path ?body status needles =
    let r = call method_ path ?body () in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status r.body)
      (r.status = status && List.for_all (contains r.body) needles)
  in
  (* Legal payloads reach the handler: fake ptyID is a 404. *)
  expect "update legal empty" "PUT" update ~body:"{}" 404
    [ "PtyNotFoundError" ];
  expect "update legal full" "PUT" update
    ~body:
      {|{"attachmentID":"att_1","size":{"cols":80,"rows":24},"title":null}|}
    404 [ "PtyNotFoundError" ];
  (* Field order: attachmentID before size before title. *)
  expect "update attachment+size bad" "PUT" update
    ~body:{|{"attachmentID":1,"size":{"cols":0,"rows":0}}|} 400
    (payload_error {|\"attachmentID\"|});
  expect "update attachment+title bad" "PUT" update
    ~body:{|{"attachmentID":1,"title":1}|} 400
    (payload_error {|\"attachmentID\"|});
  expect "update size+title bad" "PUT" update
    ~body:{|{"size":{"cols":0,"rows":0},"title":1}|} 400
    (payload_error {|\"size\"][\"cols\"|});
  expect "update title bad alone" "PUT" update ~body:{|{"title":1}|} 400
    (payload_error {|\"title\"|});
  (* Size subfield order: cols before rows (persistent). *)
  expect "update size both zero" "PUT" update
    ~body:{|{"size":{"cols":0,"rows":0}}|} 400
    (payload_error {|\"size\"][\"cols\"|});
  expect "update size both strings" "PUT" update
    ~body:{|{"size":{"cols":"80","rows":"24"}}|} 400
    (payload_error {|\"size\"][\"cols\"|});
  expect "update size empty" "PUT" update ~body:{|{"size":{}}|} 400
    (payload_error {|\"size\"][\"cols\"|});
  expect "update size cols only bad rows" "PUT" update
    ~body:{|{"size":{"cols":80,"rows":0}}|} 400
    (payload_error {|\"size\"][\"rows\"|});
  expect "update size rows only" "PUT" update
    ~body:{|{"size":{"rows":24}}|} 400 (payload_error {|\"size\"][\"cols\"|});
  expect "update size not object + title bad" "PUT" update
    ~body:{|{"size":1,"title":1}|} 400 (payload_error {|\"size\"|});
  (* Create: same cols-before-rows size, after env. *)
  expect "create size both zero" "POST" create
    ~body:
      {|{"args":[],"title":"t","env":{},"size":{"cols":0,"rows":0}}|}
    400 (payload_error {|\"size\"][\"cols\"|});
  expect "create size empty" "POST" create
    ~body:{|{"args":[],"title":"t","env":{},"size":{}}|} 400
    (payload_error {|\"size\"][\"cols\"|});
  expect "create args bad beats size" "POST" create
    ~body:
      {|{"args":[1],"title":"t","env":{},"size":{"cols":0,"rows":0}}|}
    400 (payload_error {|\"args\"|});
  (* Neighbour pty.update keeps title first, rows before cols. *)
  expect "pty update title+size bad" "PUT" "/api/pty/pty_fake"
    ~body:{|{"title":1,"size":{"rows":0,"cols":0}}|} 400
    (payload_error {|\"title\"|});
  expect "pty update size both zero" "PUT" "/api/pty/pty_fake"
    ~body:{|{"size":{"rows":0,"cols":0}}|} 400
    (payload_error {|\"size\"][\"rows\"|});
  expect "pty update size empty" "PUT" "/api/pty/pty_fake"
    ~body:{|{"size":{}}|} 400 (payload_error {|\"size\"][\"rows\"|});
  (* Params decode beats payload decode. *)
  expect "update bad ptyID bad payload" "PUT"
    "/api/experimental/persistent-pty/nope"
    ~body:{|{"attachmentID":1,"size":{"cols":0,"rows":0}}|} 400
    [ {|"kind":"Params"|}; {|at [\"ptyID\"]|} ];
  (* Auth still runs first. *)
  let r =
    call ~password:"fake-password" "PUT" update
      ~body:{|{"attachmentID":1}|} ()
  in
  check
    (Printf.sprintf "auth first bad payload (got %d)" r.status)
    (r.status = 401);
  if !failures = [] then
    Printf.printf "test_serve_persistent_pty_payload_order ok (%d checks)\n"
      !total
  else begin
    Printf.printf "test_serve_persistent_pty_payload_order FAIL %d/%d\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
