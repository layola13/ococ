(* cxu freeze regressions: upstream that stalls mid-stream
   after headers must not hang the gateway/client forever
   (idle bound), the gateway must keep serving afterwards, a
   wedged store lock must error instead of blocking forever,
   and an oversized request head must be refused. Local
   127.0.0.1 mock only. Before the fix the stall request hangs
   until curl -m kills it and the lock CLI never returns. *)

let check name condition =
  if not condition then failwith ("check failed: " ^ name)

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let run_capture command =
  let channel = Unix.open_process_in command in
  let buffer = Buffer.create 4096 in
  (try
     while true do
       Buffer.add_channel buffer channel 4096
     done
   with End_of_file -> ());
  ignore (Unix.close_process_in channel);
  Buffer.contents buffer

let write_file path text =
  let oc = open_out_bin path in
  output_string oc text;
  close_out oc

let () =
  let repo =
    let rec go dir depth =
      if
        Sys.file_exists (Filename.concat dir "lib/plugin_sdk.ml")
        && Sys.file_exists (Filename.concat dir "dune-project")
      then dir
      else if depth <= 0 then failwith "repo root not found"
      else go (Filename.dirname dir) (depth - 1)
    in
    go (Sys.getcwd ()) 6
  in
  let plugin = Filename.concat repo "plugins/cxu" in
  ignore
    (run_capture
       ("cd " ^ Filename.quote plugin ^ " && ./build.sh"));
  let cxu = Filename.concat plugin "cxu" in
  check "cxu built" (Sys.file_exists cxu);
  let home = Filename.temp_file "cxu-freeze-home" "" in
  Sys.remove home;
  Unix.mkdir home 0o755;
  let config = Filename.concat home ".config/opencode" in
  ignore (run_capture ("mkdir -p " ^ Filename.quote config));
  let base_port = 20000 + (Unix.getpid () mod 20000) in
  let upstream_port = base_port in
  let gateway_port = base_port + 1 in
  let mock = Filename.concat home "mock.py" in
  write_file mock
    (Printf.sprintf
       {|import http.server,time
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self,*a): pass
    def do_POST(self):
        raw=self.rfile.read(int(self.headers.get('Content-Length') or 0))
        if self.path.startswith('/stall'):
            body=b'data: {"choices":[{"delta":{"content":"partial"}}]}\n\n'
            self.send_response(200)
            self.send_header('Content-Type','text/event-stream')
            self.send_header('Content-Length','9999')
            self.end_headers()
            self.wfile.write(body); self.wfile.flush()
            time.sleep(30)
        else:
            body=b'{"id":"x","choices":[],"usage":{"prompt_tokens":1,"completion_tokens":1}}'
            self.send_response(200)
            self.send_header('Content-Type','application/json')
            self.send_header('Content-Length',str(len(body)))
            self.end_headers()
            self.wfile.write(body)
http.server.ThreadingHTTPServer(('127.0.0.1',%d),H).serve_forever()
|}
       upstream_port);
  let group id base =
    Printf.sprintf
      {|{"id":"%s","name":"%s","kind":"text","status":"enabled","baseUrl":"http://127.0.0.1:%d%s","groupRatio":1,"quotaUsd":null,"usedQuotaUsd":0,"priority":0,"weight":1,"keyMode":"single","models":["m1"],"responseProtocol":"openai","authType":"bearer","credentialMode":"group","keys":["sk-test"]}|}
      id id upstream_port base
  in
  let store =
    Printf.sprintf
      {|{"providers":[{"id":"relay","name":"relay","baseUrl":"http://127.0.0.1:%d/good","apiKey":"sk-test","quotaUsd":null,"usedQuotaUsd":0,"groups":[%s,%s]}]}|}
      upstream_port (group "stall1" "/stall") (group "good" "/good")
  in
  let store_path = Filename.concat config "cxu.json" in
  write_file store_path store;
  let env =
    Printf.sprintf
      "HOME=%s XDG_CONFIG_HOME=%s CXU_STORE=%s CXU_GATEWAY_PORT=%d CXU_UPSTREAM_IDLE_TIMEOUT_SEC=1"
      (Filename.quote home)
      (Filename.quote (Filename.concat home ".config"))
      (Filename.quote store_path) gateway_port
  in
  let spawn command =
    Unix.create_process "/bin/sh"
      [| "sh"; "-c"; command |]
      Unix.stdin Unix.stdout Unix.stderr
  in
  let mock_pid = spawn ("exec python3 " ^ Filename.quote mock) in
  let gateway_pid =
    spawn
      ("exec env " ^ env ^ " " ^ Filename.quote cxu
     ^ " gateway-serve")
  in
  let cleanup () =
    (try Unix.kill mock_pid Sys.sigkill with _ -> ());
    try Unix.kill gateway_pid Sys.sigkill with _ -> ()
  in
  (try
     Unix.sleepf 1.0;
     let post group_name =
       run_capture
         (Printf.sprintf
            "curl -sS -m 10 -X POST -H 'Content-Type: application/json' --data-binary %s http://127.0.0.1:%d/cxu/relay/%s/v1/chat/completions; echo EXIT:$?"
            (Filename.quote {|{"model":"m1","messages":[]}|})
            gateway_port group_name)
     in
     (* stalled upstream: partial bytes arrive, then the
        gateway must abort within the idle bound instead of
        hanging until curl -m 10 *)
     let started = Unix.gettimeofday () in
     let reply = post "stall1" in
     let elapsed = Unix.gettimeofday () -. started in
     check "stall partial delivered" (contains reply "partial");
     check "stall aborted by idle bound, not curl timeout"
       (elapsed < 8.0);
     check "stall not fake success" (not (contains reply "EXIT:0"));
     (* gateway still serves after the stall *)
     let reply = post "good" in
     check "gateway alive after stall"
       (contains reply "\"prompt_tokens\":1");
     (* oversized request head refused promptly *)
     let started = Unix.gettimeofday () in
     let reply =
       run_capture
         (Printf.sprintf
            "python3 -c %s"
            (Filename.quote
               (Printf.sprintf
                  "import socket;s=socket.create_connection(('127.0.0.1',%d));s.sendall(b'GET /x HTTP/1.1\\r\\nX: '+b'a'*70000+b'\\r\\n\\r\\n');s.settimeout(5);print(s.recv(4096).decode('latin1'))"
                  gateway_port)))
     in
     check "oversized head refused fast"
       (Unix.gettimeofday () -. started < 5.0);
     check "oversized head explicit error"
       (contains reply "too large");
     (* wedged store lock: mutation errors within the bound *)
     let lock_holder =
       spawn
         (Printf.sprintf
            "exec python3 -c %s"
            (Filename.quote
               (Printf.sprintf
                  "import fcntl,time;f=open(%S,'w');fcntl.lockf(f,fcntl.LOCK_EX);time.sleep(30)"
                  (store_path ^ ".lock"))))
     in
     Unix.sleepf 0.5;
     let started = Unix.gettimeofday () in
     let reply =
       run_capture
         ("timeout 10 env " ^ env
        ^ " CXU_STORE_LOCK_TIMEOUT_SEC=1 "
        ^ Filename.quote cxu
        ^ " keys relay good rotate 2>&1; echo EXIT:$?")
     in
     let elapsed = Unix.gettimeofday () -. started in
     (try Unix.kill lock_holder Sys.sigkill with _ -> ());
     check "store lock bounded" (elapsed < 8.0);
     check "store lock explicit error"
       (contains reply "store lock");
     (* host restart: gateway dead, synced entries point at a
        stale port. Loading the server plugin must restart
        the gateway and re-sync baseURLs to the live port
        (before the fix cxu models spun on a dead port). *)
     (try Unix.kill gateway_pid Sys.sigkill with _ -> ());
     Unix.sleepf 0.5;
     write_file
       (Filename.concat config "cxu-gateway.json")
       {|{"pid":999999,"port":9,"startedAt":1}|};
     write_file
       (Filename.concat config "opencode.json")
       {|{"provider":{"cxu-stale":{"options":{"baseURL":"http://127.0.0.1:9/cxu/relay/good"}}}}|};
     let stdin_read, stdin_write = Unix.pipe () in
     let server_pid =
       Unix.create_process_env
         (Filename.concat plugin "server")
         [| Filename.concat plugin "server" |]
         (Array.of_list
            (("HOME=" ^ home)
             :: ("XDG_CONFIG_HOME="
                ^ Filename.concat home ".config")
             :: ("CXU_STORE=" ^ store_path)
             :: ("CXU_GATEWAY_PORT="
                ^ string_of_int gateway_port)
             :: Array.to_list (Unix.environment ())))
         stdin_read Unix.stdout Unix.stderr
     in
     Unix.close stdin_read;
     let read_file path =
       try
         let ic = open_in_bin path in
         let text =
           really_input_string ic (in_channel_length ic)
         in
         close_in ic;
         text
       with _ -> ""
     in
     let deadline = Unix.gettimeofday () +. 8.0 in
     let rec wait_sync () =
       let config_text =
         read_file (Filename.concat config "opencode.json")
       in
       if
         contains config_text "cxu-5-relay-good"
         && not (contains config_text "127.0.0.1:9/")
       then config_text
       else if Unix.gettimeofday () >= deadline then
         failwith
           "check failed: startup gateway re-sync (config: "
         ^ config_text ^ ")"
       else begin
         Unix.sleepf 0.25;
         wait_sync ()
       end
     in
     let config_text = wait_sync () in
     check "startup re-sync drops stale port"
       (not (contains config_text "127.0.0.1:9/"));
     let state_text =
       read_file (Filename.concat config "cxu-gateway.json")
     in
     check "startup gateway state rewritten"
       (not (contains state_text "\"port\":9")
       && not (contains state_text "\"port\": 9"));
     (try Unix.kill server_pid Sys.sigkill with _ -> ());
     Unix.close stdin_write;
     (* kill the restarted gateway by the pid in its state *)
     (try
        let marker = "\"pid\": " in
        let start =
          let rec find i =
            if
              i + String.length marker
              <= String.length state_text
              && String.sub state_text i
                   (String.length marker)
                 = marker
            then i + String.length marker
            else find (i + 1)
          in
          find 0
        in
        let stop = ref start in
        while
          !stop < String.length state_text
          && state_text.[!stop] >= '0'
          && state_text.[!stop] <= '9'
        do
          incr stop
        done;
        Unix.kill
          (int_of_string
             (String.sub state_text start (!stop - start)))
          Sys.sigkill
      with _ -> ());
     cleanup ();
     print_endline "test_cxufreeze ok"
   with error ->
     cleanup ();
     raise error)
