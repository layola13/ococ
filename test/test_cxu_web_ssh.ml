(* cxu-web SSH workspace (section 8): directory/file/git/
   terminal over the copied front-end SSH contracts.
   A mock ssh (records argv, executes the remote script
   locally against a temp "remote" tree) stands in for
   the transport; a real ssh client negative case runs
   when /usr/bin/ssh exists. No network, no Chromium. *)
open Ocaml_opencode_lib

let assert_true name cond =
  if not cond then failwith ("assert failed: " ^ name)

let contains haystack needle =
  let lh = String.length haystack and ln = String.length needle in
  let rec go i =
    i + ln <= lh && (String.sub haystack i ln = needle || go (i + 1))
  in
  ln = 0 || go 0

let write_file path content =
  let oc = open_out_bin path in
  output_string oc content;
  close_out oc

let read_file path =
  let ic = open_in_bin path in
  let len = in_channel_length ic in
  let buf = Bytes.create len in
  really_input ic buf 0 len;
  close_in ic;
  Bytes.to_string buf

let () =
  let root =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "cxu-ssh-test-%d" (Unix.getpid ()))
  in
  let remote = Filename.concat root "remote" in
  let bin_dir = Filename.concat root "bin" in
  let home = Filename.concat root "home" in
  List.iter
    (fun dir ->
      ignore (Sys.command ("mkdir -p " ^ Filename.quote dir)))
    [ remote; bin_dir; home; Filename.concat remote "sub" ];
  write_file (Filename.concat remote "a.txt") "hello remote\n";
  write_file (Filename.concat remote "sp ace.txt") "x";
  (* mock ssh: log argv, intercept the codex install
     script (plant a fake codex), otherwise exec the last
     argument as the remote script *)
  let argv_log = Filename.concat root "argv.log" in
  let mock_ssh = Filename.concat root "mock-ssh" in
  write_file mock_ssh
    ("#!/bin/sh\n"
    ^ "printf '%s\\n' \"$@\" >> " ^ Filename.quote argv_log ^ "\n"
    ^ "printf -- '---\\n' >> " ^ Filename.quote argv_log ^ "\n"
    ^ "for last; do :; done\n"
    ^ "case \"$last\" in\n"
    ^ "  *install.sh*)\n"
    ^ "    printf '#!/bin/sh\\nif [ \"$1\" = \"--version\" ]; then echo codex-cli 9.9.9; else echo \"usage: codex app-server\"; fi\\n' > "
    ^ Filename.quote (Filename.concat bin_dir "codex") ^ "\n"
    ^ "    chmod +x "
    ^ Filename.quote (Filename.concat bin_dir "codex") ^ "\n"
    ^ "    exit 0 ;;\n"
    ^ "  *'@'*|mockhost) exec sh -l ;;\n"
    ^ "  *) exec sh -c \"$last\" ;;\n"
    ^ "esac\n");
  Unix.chmod mock_ssh 0o755;
  let ssh_config = Filename.concat root "ssh_config" in
  write_file ssh_config
    "Host mockhost\n\
    \  HostName 192.0.2.10\n\
    \  User alice\n\
    \  Port 2222\n\
    \  IdentityFile ~/.ssh/id_secret_test\n\
     Host *.internal\n\
    \  User bob\n\
     Host web1.internal\n\
    \  HostName 192.0.2.11\n\
     Host *\n\
    \  User defaultuser\n\
    \  Port 2200\n";
  Unix.putenv "CXU_WEB_SSH_BIN" mock_ssh;
  Unix.putenv "CXU_WEB_SSH_CONFIG" ssh_config;
  Unix.putenv "HOME" home;
  (* narrow PATH: a real codex on the developer machine
     must not leak into the preflight/install assertions *)
  Unix.putenv "PATH" (bin_dir ^ ":/usr/bin:/bin");
  let command = "ssh alice@mockhost" in

  (* --- command parsing / validation --- *)
  let parse_ok text =
    match Web_ssh.parse_command text with
    | Ok _ -> true
    | Error _ -> false
  in
  let parse_err text =
    match Web_ssh.parse_command text with
    | Ok _ -> false
    | Error _ -> true
  in
  assert_true "parse plain" (parse_ok "ssh alice@mockhost");
  assert_true "parse options"
    (parse_ok
       "ssh -p 2222 -i ~/.ssh/id -J jump@bastion \
        -oStrictHostKeyChecking=yes alice@mockhost");
  assert_true "parse quoted identity"
    (parse_ok "ssh -i '/tmp/my key.pem' alice@mockhost");
  assert_true "parse uri"
    (parse_ok "ssh ssh://alice@mockhost:2222");
  assert_true "parse bundled flags" (parse_ok "ssh -vC alice@mockhost");
  assert_true "reject proxycommand attached"
    (parse_err "ssh -oProxyCommand=touch${IFS}/tmp/pwn alice@mockhost");
  assert_true "reject proxycommand spaced case"
    (parse_err "ssh -o proxycommand=id alice@mockhost");
  assert_true "reject localcommand"
    (parse_err "ssh -oLocalCommand=id alice@mockhost");
  assert_true "reject forward" (parse_err "ssh -L 8080:localhost:80 alice@mockhost");
  assert_true "reject agent" (parse_err "ssh -A alice@mockhost");
  assert_true "reject remote command"
    (parse_err "ssh alice@mockhost rm -rf /");
  assert_true "reject non-ssh" (parse_err "telnet mockhost");
  assert_true "reject missing host" (parse_err "ssh -p 22");
  assert_true "reject bad port" (parse_err "ssh -p 99999 alice@mockhost");
  assert_true "reject unterminated quote"
    (parse_err "ssh -i '/tmp/key alice@mockhost");
  assert_true "reject shell metachars in destination"
    (parse_err "ssh alice@mockhost;id");
  (match Web_ssh.parse_command
           "ssh -oStrictHostKeyChecking=yes alice@mockhost" with
   | Ok target ->
       let argv = Web_ssh.argv_of target ~tty:false "true" in
       assert_true "argv batchmode forced"
         (List.mem "BatchMode=yes" argv);
       assert_true "argv no tty" (List.mem "-T" argv);
       assert_true "argv user hostkey not overridden"
         (not (List.mem "StrictHostKeyChecking=accept-new" argv));
       assert_true "argv destination before script"
         (List.nth argv (List.length argv - 2) = "alice@mockhost")
   | Error message -> failwith message);
  assert_true "ssh path registered"
    (Web_api.is_cxu_http_path ~method_:"POST"
       ~path:"/api/ssh/list-directory"
    && Web_api.is_cxu_http_path ~method_:"GET"
         ~path:"/api/ssh/config-hosts"
    && not
         (Web_api.is_cxu_http_path ~method_:"POST"
            ~path:"/api/ssh/remote-thread/start"));

  (* --- HTTP file routes --- *)
  let http method_ path body =
    match Web_ssh.handle_http ~method_ ~path ~body with
    | Some (status, json) -> (status, Json.to_string json)
    | None -> failwith ("no ssh handler " ^ path)
  in
  let body fields = Json.to_string (Json.Object fields) in
  let s value = Json.String value in
  let status, text =
    http "POST" "/api/ssh/list-directory"
      (body [ ("command", s command); ("path", s remote) ])
  in
  assert_true "list 200 entries shape"
    (status = 200 && contains text {|"fileName":"a.txt"|}
    && contains text {|"fileName":"sub"|}
    && contains text {|"isDirectory":true|});
  let status, text =
    http "POST" "/api/ssh/read-file"
      (body
         [ ("command", s command);
           ("path", s (Filename.concat remote "a.txt")) ])
  in
  assert_true "read base64"
    (status = 200
    && contains text
         (Web_ssh.base64_encode "hello remote\n"));
  let status, _ =
    http "POST" "/api/ssh/write-file"
      (body
         [ ("command", s command);
           ("path", s (Filename.concat remote "b.txt"));
           ( "dataBase64",
             s (Web_ssh.base64_encode "written remotely\n") ) ])
  in
  assert_true "write 200" (status = 200);
  assert_true "write landed"
    (read_file (Filename.concat remote "b.txt")
    = "written remotely\n");
  let status, _ =
    http "POST" "/api/ssh/create-file"
      (body
         [ ("command", s command);
           ("path", s (Filename.concat remote "c.txt")) ])
  in
  assert_true "create-file 200" (status = 200);
  let status, text =
    http "POST" "/api/ssh/create-file"
      (body
         [ ("command", s command);
           ("path", s (Filename.concat remote "c.txt")) ])
  in
  assert_true "create-file dup 400"
    (status = 400 && contains text "already exists");
  let status, _ =
    http "POST" "/api/ssh/create-directory"
      (body
         [ ("command", s command);
           ("path", s (Filename.concat remote "newdir/inner")) ])
  in
  assert_true "mkdir -p 200" (status = 200);
  let status, _ =
    http "POST" "/api/ssh/rename-path"
      (body
         [ ("command", s command);
           ("source", s (Filename.concat remote "c.txt"));
           ("destination", s (Filename.concat remote "c2.txt")) ])
  in
  assert_true "rename 200" (status = 200);
  let status, _ =
    http "POST" "/api/ssh/copy-path"
      (body
         [ ("command", s command);
           ("source", s (Filename.concat remote "c2.txt"));
           ("destination", s (Filename.concat remote "c3.txt")) ])
  in
  assert_true "copy 200" (status = 200);
  let status, _ =
    http "POST" "/api/ssh/delete-path"
      (body
         [ ("command", s command);
           ("path", s (Filename.concat remote "c3.txt")) ])
  in
  assert_true "delete 200" (status = 200);
  let status, text =
    http "POST" "/api/ssh/delete-path"
      (body [ ("command", s command); ("path", s "/") ])
  in
  assert_true "delete root refused"
    (status = 400 && contains text "refusing");
  (* path injection stays a literal filename *)
  let status, _ =
    http "POST" "/api/ssh/read-file"
      (body
         [ ("command", s command);
           ( "path",
             s
               (remote
               ^ "/a.txt'; touch "
               ^ Filename.concat root "pwned"
               ^ "; echo '") ) ])
  in
  assert_true "injection path 400 no exec"
    (status = 400
    && not (Sys.file_exists (Filename.concat root "pwned")));

  (* --- preflight / ensure-agents / install --- *)
  let status, text =
    http "POST" "/api/ssh/preflight"
      (body [ ("command", s command); ("path", s remote) ])
  in
  assert_true "preflight ready without remote codex"
    (status = 200 && contains text {|"ready":true|}
    && contains text {|"connected":true|}
    && contains text {|"codexPath":""|});
  let status, text =
    http "POST" "/api/ssh/preflight"
      (body
         [ ("command", s command);
           ("path", s (Filename.concat remote "nope")) ])
  in
  assert_true "preflight missing cwd not ready with reason"
    (status = 200 && contains text {|"ready":false|}
    && contains text "does not exist");
  let status, text =
    http "POST" "/api/ssh/ensure-agents"
      (body [ ("command", s command); ("path", s remote) ])
  in
  assert_true "ensure-agents created"
    (status = 200 && contains text {|"created":true|});
  let status, text =
    http "POST" "/api/ssh/ensure-agents"
      (body [ ("command", s command); ("path", s remote) ])
  in
  assert_true "ensure-agents idempotent"
    (status = 200 && contains text {|"created":false|}
    && contains text {|"updated":false|});
  let status, text =
    http "POST" "/api/ssh/install-codex"
      (body [ ("command", s command); ("path", s remote) ])
  in
  assert_true "install-codex via mock installer"
    (status = 200 && contains text "codex"
    && contains text "9.9.9");
  let status, text =
    http "POST" "/api/ssh/preflight"
      (body [ ("command", s command); ("path", s remote) ])
  in
  assert_true "preflight sees installed codex"
    (status = 200 && contains text "9.9.9"
    && contains text {|"appServerAvailable":true|});

  (* --- config hosts / probe / metrics --- *)
  let status, text = http "GET" "/api/ssh/config-hosts" "" in
  assert_true "config-hosts parsed, identity never exposed"
    (status = 200 && contains text {|"alias":"mockhost"|}
    && contains text {|"hostname":"192.0.2.10"|}
    && contains text {|"port":2222|}
    && contains text {|"alias":"web1.internal"|}
    && contains text {|"user":"bob"|}
    && not (contains text "id_secret_test")
    && not (contains text "IdentityFile"));
  let status, text =
    http "POST" "/api/ssh/config-hosts/probe"
      (body [ ("alias", s "mockhost") ])
  in
  assert_true "probe returns command+home"
    (status = 200 && contains text {|"command":"ssh mockhost"|}
    && contains text home);
  let status, _ =
    http "POST" "/api/ssh/config-hosts/probe"
      (body [ ("alias", s "evil;rm") ])
  in
  assert_true "probe unknown alias 400" (status = 400);
  let status, text =
    http "POST" "/api/ssh/system-metrics"
      (body [ ("command", s command); ("cwd", s remote) ])
  in
  assert_true "metrics badge shape"
    (status = 200 && contains text {|"usagePercent"|}
    && contains text {|"mountPoint"|}
    && contains text {|"hostname"|});

  (* --- git over ssh (same logic, remote transport) --- *)
  let git_init =
    Sys.command
      (Printf.sprintf
         "cd %s && git init -q . && git config user.email t@t \
          && git config user.name t && git add a.txt \
          && git commit -qm init && echo change >> a.txt \
          && echo new > untracked.txt"
         (Filename.quote remote))
  in
  assert_true "git fixture" (git_init = 0);
  let ssh_params extra =
    Json.Object
      (extra
      @ [ ("cwd", s remote);
          ( "workspace",
            Json.Object
              [ ("type", s "ssh"); ("command", s command);
                ("cwd", s remote) ] ) ])
  in
  (match
     Web_panel.git_rpc ~method_:"ui/git/status"
       ~params:(ssh_params [])
   with
   | Ok json ->
       let text = Json.to_string json in
       assert_true "ssh git status"
         (contains text {|"isRepository":true|}
         && contains text "untracked.txt")
   | Error message -> failwith ("ssh git status: " ^ message));
  (match
     Web_panel.git_rpc ~method_:"ui/git/stage"
       ~params:
         (ssh_params
            [ ("paths", Json.Array [ s "untracked.txt" ]) ])
   with
   | Ok json ->
       assert_true "ssh git stage"
         (contains (Json.to_string json) {|"staged":true|})
   | Error message -> failwith ("ssh git stage: " ^ message));
  (match
     Web_panel.git_rpc ~method_:"ui/git/commit"
       ~params:(ssh_params [ ("message", s "remote commit") ])
   with
   | Ok _ -> ()
   | Error message -> failwith ("ssh git commit: " ^ message));
  (match
     Web_panel.git_rpc ~method_:"ui/git/history"
       ~params:(ssh_params [])
   with
   | Ok json ->
       assert_true "ssh git history"
         (contains (Json.to_string json) "remote commit")
   | Error message -> failwith ("ssh git history: " ^ message));
  (* local git path unchanged *)
  (match
     Web_panel.git_rpc ~method_:"ui/git/status"
       ~params:(Json.Object [ ("cwd", s remote) ])
   with
   | Ok json ->
       assert_true "local git status still works"
         (contains (Json.to_string json) {|"isRepository":true|})
   | Error message -> failwith ("local git status: " ^ message));

  (* --- command/exec transcript over ssh --- *)
  let exec_params process_id argv =
    ssh_params
      [ ("processId", s process_id);
        ("command", Json.Array (List.map s argv)) ]
  in
  (match
     Web_panel.command_exec
       ~params:
         (exec_params "ssh-exec-1"
            [ "/bin/bash"; "-lc"; "pwd; echo remote-exec" ])
       ~notify:(fun _ _ -> ())
   with
   | Ok json ->
       let text = Json.to_string json in
       assert_true "ssh command/exec cwd+output"
         (contains text "remote-exec" && contains text remote
         && contains text {|"exitCode":0|})
   | Error message -> failwith ("ssh command/exec: " ^ message));
  (* stdin write reaches the remote process *)
  let write_result = ref None in
  let writer =
    Thread.create
      (fun () ->
        write_result :=
          Some
            (Web_panel.command_exec
               ~params:
                 (exec_params "ssh-exec-2"
                    [ "/bin/bash"; "-lc";
                      "read x; echo got:$x" ])
               ~notify:(fun _ _ -> ())))
      ()
  in
  Thread.delay 0.5;
  (match
     Web_panel.command_exec_write
       ~params:
         (Json.Object
            [ ("processId", s "ssh-exec-2");
              ( "deltaBase64",
                s (Web_ssh.base64_encode "ping\n") ) ])
   with
   | Ok _ -> ()
   | Error message -> failwith ("ssh exec write: " ^ message));
  Thread.join writer;
  (match !write_result with
   | Some (Ok json) ->
       assert_true "ssh exec stdin round-trip"
         (contains (Json.to_string json) "got:ping")
   | _ -> failwith "ssh exec write result missing");
  (* terminate drops the ssh connection promptly *)
  let term_result = ref None in
  let started = Unix.gettimeofday () in
  let sleeper =
    Thread.create
      (fun () ->
        term_result :=
          Some
            (Web_panel.command_exec
               ~params:
                 (exec_params "ssh-exec-3"
                    [ "/bin/bash"; "-lc"; "sleep 30" ])
               ~notify:(fun _ _ -> ())))
      ()
  in
  Thread.delay 0.5;
  ignore
    (Web_panel.command_exec_terminate
       ~params:
         (Json.Object [ ("processId", s "ssh-exec-3") ]));
  Thread.join sleeper;
  assert_true "ssh exec terminate prompt"
    (Unix.gettimeofday () -. started < 10.);

  (* --- fs RPC fallback over ssh --- *)
  (match
     Web_panel.fs_rpc ~method_:"fs/readFile"
       ~params:
         (ssh_params
            [ ("path", s (Filename.concat remote "b.txt")) ])
   with
   | Some (Ok json) ->
       assert_true "ssh fs/readFile"
         (contains (Json.to_string json)
            (Web_ssh.base64_encode "written remotely\n"))
   | _ -> failwith "ssh fs/readFile failed");

  (* --- terminal/create PTY over ssh --- *)
  let dispatch ~method_:_ ~path:_ ~query:_ ~body:_ = None in
  let state = Web_api.make_conn_state () in
  let term_id =
    match
      Web_api.rpc dispatch state ~method_:"terminal/create"
        ~params:
          (ssh_params
             [ ("cols", Json.Number "100");
               ("rows", Json.Number "30");
               ( "command",
                 Json.Array
                   [ s "/bin/sh"; s "-c";
                     s "echo pty-remote; sleep 0.3" ] ) ])
    with
    | Ok json -> (
        match Json.find "id" json with
        | Some (Json.String id) -> id
        | _ -> failwith "terminal/create id missing")
    | Error message -> failwith ("terminal/create ssh: " ^ message)
  in
  let rec poll_tail attempts =
    Web_api.poll_terminals ();
    match
      Web_api.rpc dispatch state ~method_:"terminal/read"
        ~params:
          (Json.Object
             [ ("terminalId", s term_id);
               ("limitBytes", Json.Number "65536") ])
    with
    | Ok json ->
        let text = Json.to_string json in
        if contains text "pty-remote" then true
        else if attempts <= 0 then false
        else begin
          Thread.delay 0.1;
          poll_tail (attempts - 1)
        end
    | Error _ -> false
  in
  assert_true "ssh PTY output" (poll_tail 50);
  ignore
    (Web_api.rpc dispatch state ~method_:"terminal/kill"
       ~params:(Json.Object [ ("terminalId", s term_id) ]));

  (* argv log: forced BatchMode + -T on every connection,
     and the identity path never appears (config-hosts
     discovery does not dial, probe uses the alias) *)
  let log = read_file argv_log in
  assert_true "argv log batchmode" (contains log "BatchMode=yes");
  assert_true "argv log no identity file"
    (not (contains log "id_secret_test"));

  (* real ssh client, unreachable port: honest
     connected=false, no hang, no fake ready *)
  if Sys.file_exists "/usr/bin/ssh" then begin
    Unix.putenv "CXU_WEB_SSH_BIN" "/usr/bin/ssh";
    let result =
      Web_ssh.preflight ~command:"ssh -p 1 127.0.0.1" ~path:"/tmp"
    in
    assert_true "real ssh refused is not ready"
      (not result.Web_ssh.ready
      && not result.Web_ssh.connected
      && result.Web_ssh.reasons <> []);
    Unix.putenv "CXU_WEB_SSH_BIN" mock_ssh
  end;
  ignore (Sys.command ("rm -rf " ^ Filename.quote root));
  print_endline "test_cxu_web_ssh ok"
