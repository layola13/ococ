(* serve experimental.artifacts.create/update payload decode
   parity.
   Original (read-only text, ~/workspace/opencode, clone
   2.5.1): schema/src/artifact.ts CreateInput is
   { title: String, files: Record<String, String>,
     entry?: String, provider?: ProviderID (Trim + isNonEmpty),
     visibility?: "local" | "private" | "public",
     sessionID?: SessionID (starts with "ses") }
   and UpdateInput is
   { title?: String, files: Record<String, String>,
     entry?: String, sessionID?: SessionID }.
   The optional() helper fields reject null. Payload decode
   runs in schema field order before the handler, so every
   field above must be type-checked, files values must be
   strings, and an earlier bad field beats a later one.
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
  let dir = Filename.temp_file "serveq30" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  Unix.putenv "HOME" dir;
  let state = Server_gap.make_state ~directory:dir () in
  Server_gap.set_flags state
    (Json.Object [ ("artifacts", Json.Bool true) ]);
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
    Http_server.handle ?password ~handler:(Server_gap.handler state)
      request
  in
  let create = "/api/experimental/artifacts" in
  let update = "/api/experimental/artifacts/art_fake" in
  let files = {|"files":{"index.html":"<h1>hi</h1>"}|} in
  let payload_error at =
    [ {|"kind":"Payload"|}; Printf.sprintf {|at [%s]|} at ]
  in
  let expect name method_ path ?body status needles =
    let r = call method_ path ?body () in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status r.body)
      (r.status = status && List.for_all (contains r.body) needles)
  in
  (* Legal payloads reach the handler. *)
  expect "create legal minimal" "POST" create
    ~body:({|{"title":"Demo",|} ^ files ^ "}") 200 [ {|"title":"Demo"|} ];
  expect "create legal full" "POST" create
    ~body:
      ({|{"title":"Demo2",|} ^ files
     ^ {|,"entry":"index.html","provider":"local","visibility":"local","sessionID":"ses_fake"}|})
    200 [ {|"title":"Demo2"|} ];
  expect "update legal fake id" "PATCH" update
    ~body:("{" ^ files ^ "}") 404 [ "ArtifactNotFoundError" ];
  (* files is Record<String, String>: values must be strings. *)
  expect "create files value number" "POST" create
    ~body:{|{"title":"Demo","files":{"index.html":1}}|} 400
    (payload_error {|\"files\"][\"index.html\"|});
  expect "create files value null" "POST" create
    ~body:{|{"title":"Demo","files":{"index.html":null}}|} 400
    (payload_error {|\"files\"][\"index.html\"|});
  expect "update files value object" "PATCH" update
    ~body:{|{"files":{"index.html":{}}}|} 400
    (payload_error {|\"files\"][\"index.html\"|});
  (* entry: optional String, null rejected. *)
  expect "create entry number" "POST" create
    ~body:({|{"title":"Demo",|} ^ files ^ {|,"entry":1}|}) 400
    (payload_error {|\"entry\"|});
  expect "create entry null" "POST" create
    ~body:({|{"title":"Demo",|} ^ files ^ {|,"entry":null}|}) 400
    (payload_error {|\"entry\"|});
  expect "update entry number" "PATCH" update
    ~body:("{" ^ files ^ {|,"entry":1}|}) 400
    (payload_error {|\"entry\"|});
  (* provider: ProviderID is Trim + isNonEmpty. *)
  expect "create provider number" "POST" create
    ~body:({|{"title":"Demo",|} ^ files ^ {|,"provider":1}|}) 400
    ("Artifact.ProviderID" :: payload_error {|\"provider\"|});
  expect "create provider empty" "POST" create
    ~body:({|{"title":"Demo",|} ^ files ^ {|,"provider":""}|}) 400
    ("a value with a length of at least 1"
     :: payload_error {|\"provider\"|});
  expect "create provider blank" "POST" create
    ~body:({|{"title":"Demo",|} ^ files ^ {|,"provider":"  "}|}) 400
    ("a value with a length of at least 1"
     :: payload_error {|\"provider\"|});
  expect "create provider null" "POST" create
    ~body:({|{"title":"Demo",|} ^ files ^ {|,"provider":null}|}) 400
    (payload_error {|\"provider\"|});
  (* visibility: local | private | public literals. *)
  expect "create visibility unknown" "POST" create
    ~body:({|{"title":"Demo",|} ^ files ^ {|,"visibility":"everyone"}|})
    400
    ("Artifact.Visibility" :: payload_error {|\"visibility\"|});
  expect "create visibility number" "POST" create
    ~body:({|{"title":"Demo",|} ^ files ^ {|,"visibility":1}|}) 400
    (payload_error {|\"visibility\"|});
  expect "create visibility null" "POST" create
    ~body:({|{"title":"Demo",|} ^ files ^ {|,"visibility":null}|}) 400
    (payload_error {|\"visibility\"|});
  (* sessionID: SessionID starts with "ses". *)
  expect "create sessionID bad prefix" "POST" create
    ~body:({|{"title":"Demo",|} ^ files ^ {|,"sessionID":"bad"}|}) 400
    ({|starting with \"ses\"|} :: payload_error {|\"sessionID\"|});
  expect "create sessionID number" "POST" create
    ~body:({|{"title":"Demo",|} ^ files ^ {|,"sessionID":1}|}) 400
    ("Session.ID" :: payload_error {|\"sessionID\"|});
  expect "create sessionID null" "POST" create
    ~body:({|{"title":"Demo",|} ^ files ^ {|,"sessionID":null}|}) 400
    (payload_error {|\"sessionID\"|});
  expect "update sessionID bad prefix" "PATCH" update
    ~body:("{" ^ files ^ {|,"sessionID":"bad"}|}) 400
    (payload_error {|\"sessionID\"|});
  (* Schema field order: earlier bad field wins. *)
  expect "create title before files" "POST" create
    ~body:{|{"title":1,"files":{"index.html":1}}|} 400
    (payload_error {|\"title\"|});
  expect "create files before entry" "POST" create
    ~body:{|{"title":"Demo","files":{"index.html":1},"entry":1}|} 400
    (payload_error {|\"files\"][\"index.html\"|});
  expect "create entry before provider" "POST" create
    ~body:({|{"title":"Demo",|} ^ files ^ {|,"entry":1,"provider":1}|})
    400 (payload_error {|\"entry\"|});
  expect "create provider before visibility" "POST" create
    ~body:
      ({|{"title":"Demo",|} ^ files
     ^ {|,"provider":1,"visibility":"everyone"}|})
    400 (payload_error {|\"provider\"|});
  expect "create visibility before sessionID" "POST" create
    ~body:
      ({|{"title":"Demo",|} ^ files
     ^ {|,"visibility":"everyone","sessionID":"bad"}|})
    400 (payload_error {|\"visibility\"|});
  expect "update entry before sessionID" "PATCH" update
    ~body:("{" ^ files ^ {|,"entry":1,"sessionID":"bad"}|}) 400
    (payload_error {|\"entry\"|});
  (* Auth still runs first. *)
  let r =
    call ~password:"fake-password" "POST" create
      ~body:({|{"title":"Demo",|} ^ files ^ {|,"entry":1}|}) ()
  in
  check
    (Printf.sprintf "auth first bad payload (got %d)" r.status)
    (r.status = 401);
  if !failures = [] then
    Printf.printf "test_serve_artifacts_payload ok (%d checks)\n" !total
  else begin
    Printf.printf "test_serve_artifacts_payload FAIL %d/%d\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
