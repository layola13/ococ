(* par726: explicit --server health-response classification vs
   opencode v2.6.6 (source read as text only:
   cli/src/services/server-connection.ts resolve/connectError,
   client/src/promise/generated/client.ts request/responseError/
   json/isContentType, server.info successStatus 200 +
   declaredStatuses [400, 401]).

   Gap fixed: ococ accepted any 2xx with a JSON body carrying a
   string version and never warned on a version mismatch; a
   non-JSON content-type, an empty/unparseable body, and a
   declared 400 were misclassified (401 non-JSON bodies were
   UnsupportedContentType without the header detail). The
   original warns "Warning: Server at <url> has version <v>;
   this client is <OPENCODE_VERSION>. Continuing anyway." on
   stderr and continues, rejects non-JSON content-types as
   UnsupportedContentType: <detail>, empty/unparseable JSON as
   MalformedResponse, non-200/400/401 as UnexpectedStatus, and
   does not validate the health shape (a missing version warns
   as undefined). Local socket only; no external network. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par726: " ^ name)

let paths =
  {
    Platform.Paths.home = "/tmp/par726";
    data = "/tmp/par726/data";
    cache = "/tmp/par726/cache";
    config = "/tmp/par726/config";
    state = "/tmp/par726/state";
    tmp = "/tmp/par726/tmp";
    bin = "/tmp/par726/cache/bin";
    log = "/tmp/par726/data/log";
    repos = "/tmp/par726/data/repos";
    db = "/tmp/par726/data/opencode.db";
  }

(* Serve one canned response on 127.0.0.1, run [f url] with stderr
   captured, return (result, stderr). *)
let with_server ~status ~content_type ~body f =
  let listen_fd = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  Unix.setsockopt listen_fd Unix.SO_REUSEADDR true;
  Unix.bind listen_fd (Unix.ADDR_INET (Unix.inet_addr_loopback, 0));
  Unix.listen listen_fd 1;
  let port =
    match Unix.getsockname listen_fd with
    | Unix.ADDR_INET (_, port) -> port
    | _ -> failwith "par726: getsockname"
  in
  let url = Printf.sprintf "http://127.0.0.1:%d" port in
  match Unix.fork () with
  | 0 ->
      let devnull =
        Unix.openfile "/dev/null" [ Unix.O_WRONLY ] 0o600
      in
      Unix.dup2 devnull Unix.stdout;
      Unix.dup2 devnull Unix.stderr;
      let fd, _ = Unix.accept listen_fd in
      let chunk = Bytes.create 4096 in
      ignore (Unix.read fd chunk 0 (Bytes.length chunk));
      let response =
        Printf.sprintf
          "HTTP/1.1 %d X\r\n%scontent-length: %d\r\nconnection: close\r\n\r\n%s"
          status
          (match content_type with
          | Some value -> "content-type: " ^ value ^ "\r\n"
          | None -> "")
          (String.length body) body
      in
      Http_server.write_all fd response;
      Unix.close fd;
      Unix.close listen_fd;
      exit 0
  | pid ->
      Unix.close listen_fd;
      flush stderr;
      let saved = Unix.dup Unix.stderr in
      let read_fd, write_fd = Unix.pipe () in
      Unix.dup2 write_fd Unix.stderr;
      Unix.close write_fd;
      let result = f url in
      flush stderr;
      Unix.dup2 saved Unix.stderr;
      Unix.close saved;
      let buf = Buffer.create 256 in
      let chunk = Bytes.create 256 in
      let rec drain () =
        let n = Unix.read read_fd chunk 0 (Bytes.length chunk) in
        if n > 0 then begin
          Buffer.add_subbytes buf chunk 0 n;
          drain ()
        end
      in
      drain ();
      Unix.close read_fd;
      ignore (Unix.waitpid [] pid);
      (result, Buffer.contents buf)

let resolve ?(version = Some "2.6.6") url =
  Service.resolve_connection ~env:(fun _ -> None) ~server:url
    ~standalone:false ~autostart:false ~mismatch:`Ignore ?version paths ()

let headline url reason =
  Printf.sprintf
    "Server at %s did not provide a compatible V2 health response: %s" url
    reason

let expect_ok name ~status ~content_type ~body ?(version = Some "2.6.6")
    ~stderr_expected () =
  let result, stderr_text =
    with_server ~status ~content_type ~body (fun url ->
        (resolve ~version url, url))
  in
  let result, url = result in
  (match result with
  | Ok (Service.Explicit endpoint) ->
      check (name ^ " endpoint") (endpoint.Service.url = url)
  | Ok _ -> failwith ("par726: " ^ name ^ " expected explicit")
  | Error message -> failwith ("par726: " ^ name ^ " error: " ^ message));
  check (name ^ " stderr")
    (stderr_text = stderr_expected url)

let expect_error name ~status ~content_type ~body
    ?(version = Some "2.6.6") ~error_expected () =
  let result, stderr_text =
    with_server ~status ~content_type ~body (fun url ->
        (resolve ~version url, url))
  in
  let result, url = result in
  (match result with
  | Error message ->
      check (name ^ " error")
        (message = error_expected url)
  | Ok _ -> failwith ("par726: " ^ name ^ " expected error"));
  check (name ^ " stderr") (stderr_text = "")

let warning url server_version =
  Printf.sprintf
    "Warning: Server at %s has version %s; this client is 2.6.6. \
     Continuing anyway.\n"
    url server_version

let () =
  (* matching version: quiet success *)
  expect_ok "match" ~status:200 ~content_type:(Some "application/json")
    ~body:{|{"version":"2.6.6","pid":1}|}
    ~stderr_expected:(fun _ -> "")
    ();
  (* version mismatch: stderr warning, still connects *)
  expect_ok "mismatch" ~status:200
    ~content_type:(Some "application/json; charset=utf-8")
    ~body:{|{"version":"2.5.1","pid":1}|}
    ~stderr_expected:(fun url -> warning url "2.5.1")
    ();
  (* missing version: shape is not validated, warns undefined;
     no explicit client version falls back to the aligned one *)
  expect_ok "missing version" ~status:200
    ~content_type:(Some "application/json") ~body:{|{"pid":1}|}
    ~version:None
    ~stderr_expected:(fun url -> warning url "undefined")
    ();
  (* non-string version renders like JS interpolation *)
  expect_ok "numeric version" ~status:200
    ~content_type:(Some "application/json") ~body:{|{"version":123}|}
    ~stderr_expected:(fun url -> warning url "123")
    ();
  (* +json suffix and essence case are accepted *)
  expect_ok "plus json" ~status:200
    ~content_type:(Some "application/vnd.opencode+json")
    ~body:{|{"version":"2.6.6"}|}
    ~stderr_expected:(fun _ -> "")
    ();
  expect_ok "essence case" ~status:200
    ~content_type:(Some "Application/JSON") ~body:{|{"version":"2.6.6"}|}
    ~stderr_expected:(fun _ -> "")
    ();
  (* non-JSON content-type: UnsupportedContentType with detail,
     even when the body happens to be JSON *)
  expect_error "html body" ~status:200 ~content_type:(Some "text/html")
    ~body:{|{"version":"2.6.6"}|}
    ~error_expected:(fun url ->
      headline url "UnsupportedContentType: text/html"
      ^ "\x00ClientError: UnsupportedContentType: text/html")
    ();
  expect_error "no content-type" ~status:200 ~content_type:None
    ~body:{|{"version":"2.6.6"}|}
    ~error_expected:(fun url ->
      headline url "UnsupportedContentType"
      ^ "\x00ClientError: UnsupportedContentType")
    ();
  (* empty / unparseable JSON body: MalformedResponse *)
  expect_error "garbage body" ~status:200
    ~content_type:(Some "application/json") ~body:"not json"
    ~error_expected:(fun url ->
      headline url "MalformedResponse"
      ^ "\x00ClientError: MalformedResponse")
    ();
  expect_error "empty body" ~status:200
    ~content_type:(Some "application/json") ~body:""
    ~error_expected:(fun url ->
      headline url "MalformedResponse"
      ^ "\x00ClientError: MalformedResponse")
    ();
  (* only 200 is success *)
  expect_error "created" ~status:201
    ~content_type:(Some "application/json") ~body:{|{"version":"2.6.6"}|}
    ~error_expected:(fun url ->
      headline url "UnexpectedStatus: 201"
      ^ "\x00ClientError: UnexpectedStatus: 201\x01201")
    ();
  expect_error "server error" ~status:500
    ~content_type:(Some "application/json") ~body:{|{"version":"2.6.6"}|}
    ~error_expected:(fun url ->
      headline url "UnexpectedStatus: 500"
      ^ "\x00ClientError: UnexpectedStatus: 500\x01500")
    ();
  (* declared 401 still goes through json(): a non-JSON body is
     UnsupportedContentType, not the password message *)
  expect_error "401 html" ~status:401 ~content_type:(Some "text/html")
    ~body:{|{"_tag":"UnauthorizedError","message":"no"}|}
    ~error_expected:(fun url ->
      headline url "UnsupportedContentType: text/html"
      ^ "\x00ClientError: UnsupportedContentType: text/html")
    ();
  expect_error "401 unauthorized" ~status:401
    ~content_type:(Some "application/json")
    ~body:{|{"_tag":"UnauthorizedError","message":"Authentication required"}|}
    ~error_expected:(fun url ->
      Printf.sprintf "Server at %s requires a password; set OPENCODE_PASSWORD"
        url
      ^ "\x00UnauthorizedError: Authentication required")
    ();
  (* declared 400 surfaces its message *)
  expect_error "400 declared" ~status:400
    ~content_type:(Some "application/json")
    ~body:{|{"_tag":"BadRequestError","message":"nope"}|}
    ~error_expected:(fun url ->
      headline url "nope" ^ "\x00BadRequestError: nope")
    ();
  print_endline "par726 ok"
