(* par800: machine file read download/serveFile headers.
   Original basis (read-only text): handlers/machine.ts fileRead
   returns serveFile(request, {mime: FSUtil.mimeType(name), size,
   mtime, stream}, ContentHeaders.download({path: name, mime}))
   -- the same serveFile as handlers/fs.ts. So a machine file read
   carries the full download header set (content-type from the
   extension mime, RFC6266 disposition, CSP sandbox,
   referrer-policy, nosniff) plus serveFile validators
   (cache-control private/no-cache, etag, last-modified),
   accept-ranges, single-range 206 and if-none-match 304.
   The replica sent only content-type application/octet-stream
   and a crude attachment; filename="..." with no other headers,
   no range, no validators. Failures collected for red count. *)

open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let carrier_pair () =
  let queues = [| Queue.create (); Queue.create () |] in
  let mutex = Mutex.create () in
  let condition = Condition.create () in
  let make mine theirs =
    {
      Machine_link.send =
        (fun message ->
          Mutex.lock mutex;
          Queue.add message queues.(theirs);
          Condition.broadcast condition;
          Mutex.unlock mutex);
      receive =
        (fun () ->
          Mutex.lock mutex;
          while Queue.is_empty queues.(mine) do
            Condition.wait condition mutex
          done;
          let message = Queue.take queues.(mine) in
          Mutex.unlock mutex;
          Some message);
      describe = None;
    }
  in
  (make 0 1, make 1 0)

let write_file path body =
  let oc = open_out_bin path in
  output_string oc body;
  close_out oc

let () =
  let dir = Filename.temp_file "par800-" "" in
  Unix.unlink dir;
  Unix.mkdir dir 0o755;
  let png = Filename.concat dir "pic.png" in
  write_file png "0123456789";
  let odd = Filename.concat dir "a$b&c.txt" in
  write_file odd "hello";
  let home = Option.get (Machine_link.identity_generate ()) in
  let registry = Machine_link.make_registry home in
  let reach =
    [
      Json.Object
        [
          ("type", Json.String "url");
          ( "url",
            Json.String "ws://127.0.0.1:4096/api/experimental/machine/link" );
        ];
    ]
  in
  let join, _ =
    match Machine_link.invite registry ~name:"gpu" ~reach ~replace:false with
    | Ok value -> value
    | Error _ -> failwith "invite"
  in
  let decoded = Option.get (Machine_link.Join.decode join) in
  let home_carrier, worker_carrier = carrier_pair () in
  let worker_identity = Option.get (Machine_link.identity_generate ()) in
  let hello =
    Machine_link.hello_json ~protocol:3 ~os:"linux" ~arch:"x64" ~home:dir
      ~instance:"inst-1" ~version:"0.2.0" ()
  in
  let _worker_thread =
    Thread.create
      (fun () ->
        let worker =
          Machine_link.worker_connect worker_carrier ~home:decoded.home
            ~identity:worker_identity ~secret:decoded.secret ~hello ()
        in
        Machine_link.worker_serve_fs worker ~on_message:(fun _ -> ()))
      ()
  in
  let _connection = Machine_link.serve registry home_carrier in
  let state =
    Server_gap.make_state ~machines_enabled:true ~directory:dir ()
  in
  Server_gap.set_registry state registry;
  let route =
    match
      Protocol.match_route ~method_:"GET"
        ~path:"/api/experimental/machine/file/read"
    with
    | Some (route, _) -> route
    | None -> failwith "route"
  in
  let read ?(headers = []) path =
    let request =
      {
        Http_server.method_ = "GET";
        path = "/api/experimental/machine/file/read";
        query = [ ("path", "gpu:" ^ path) ];
        headers;
        body = "";
      }
    in
    match Server_gap.handler state request route [] with
    | Some response -> response
    | None -> failwith "handler none"
  in
  let header response name = List.assoc_opt name response.Http_server.headers in
  let response = read png in
  check "status 200" (response.status = 200);
  check "body" (response.body = "0123456789");
  check "content-type from extension"
    (header response "content-type" = Some "image/png");
  check "disposition rfc6266"
    (header response "content-disposition"
    = Some "attachment; filename=\"pic.png\"; filename*=UTF-8''pic.png");
  check "csp sandbox"
    (header response "content-security-policy"
    = Some "default-src 'none'; img-src 'self'; media-src 'self'; sandbox");
  check "referrer-policy" (header response "referrer-policy" = Some "no-referrer");
  check "nosniff" (header response "x-content-type-options" = Some "nosniff");
  check "cache-control"
    (header response "cache-control"
    = Some "private, no-cache, no-transform");
  check "etag present" (header response "etag" <> None);
  check "last-modified present" (header response "last-modified" <> None);
  check "accept-ranges" (header response "accept-ranges" = Some "bytes");
  (* filename* percent-encoding rides along *)
  let odd_response = read odd in
  check "odd disposition"
    (header odd_response "content-disposition"
    = Some
        "attachment; filename=\"a$b&c.txt\"; \
         filename*=UTF-8''a%24b%26c.txt");
  check "odd content-type" (header odd_response "content-type" = Some "text/plain");
  (* single range *)
  let ranged = read ~headers:[ ("range", "bytes=2-5") ] png in
  check "range 206" (ranged.status = 206);
  check "range body" (ranged.body = "2345");
  check "content-range" (header ranged "content-range" = Some "bytes 2-5/10");
  check "range keeps csp" (header ranged "content-security-policy" <> None);
  (* unsatisfiable *)
  let unsat = read ~headers:[ ("range", "bytes=99-100") ] png in
  check "range 416" (unsat.status = 416);
  check "416 content-range"
    (header unsat "content-range" = Some "bytes */10");
  (* if-none-match *)
  let etag = Option.value (header response "etag") ~default:"\"none\"" in
  let cached = read ~headers:[ ("if-none-match", etag) ] png in
  check "if-none-match 304" (cached.status = 304);
  check "304 empty body" (cached.body = "");
  if !failures = [] then
    Printf.printf "test_par800 ok (%d checks)\n" !total
  else begin
    Printf.printf "test_par800 FAIL %d/%d: %s\n" (List.length !failures)
      !total
      (String.concat ", " (List.rev !failures));
    exit 1
  end
