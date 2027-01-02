(* Probe: pin lib/debug_log.ml semantics against the frozen
   oracle copy in this directory. Fixture /tmp/xhj_rattle23_dbg
   is self-reset. Env starts clean (no OPENCODE/WSL/XDG vars);
   Unix.putenv cannot unset, so unset cases run first and later
   phases note the residue. *)
let fix = "/tmp/xhj_rattle23_dbg"
let pb l b = Printf.printf "%s %b\n%!" l b
let pi l i = Printf.printf "%s %d\n%!" l i
let ps l s = Printf.printf "%s %S\n%!" l s
let mask_digits s =
  String.map (fun c -> if c >= '0' && c <= '9' then '#' else c) s
let read_all path =
  let ic = open_in_bin path in
  let b = Buffer.create 256 in
  (try while true do Buffer.add_channel b ic 4096 done
   with End_of_file -> ());
  close_in ic; Buffer.contents b
let lines_of s = String.split_on_char '\n' s
let capture_stderr f =
  flush stderr;
  let saved = Unix.dup Unix.stderr in
  let cap = fix ^ "/stderr.cap" in
  let fd = Unix.openfile cap [Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC] 0o600 in
  Unix.dup2 fd Unix.stderr; Unix.close fd;
  f ();
  flush stderr;
  Unix.dup2 saved Unix.stderr; Unix.close saved;
  read_all cap
let list_dir d =
  Sys.readdir d |> Array.to_list |> List.sort String.compare
  |> String.concat ","

let () =
  ignore (Sys.command ("rm -rf " ^ fix ^ " && mkdir -p " ^ fix));
  (* ---- initial env ---- *)
  List.iter (fun n ->
    pb ("env-init-none." ^ n) (Sys.getenv_opt n = None))
    ["OPENCODE_DEBUG_LOG"; "WSL_DISTRO_NAME"; "WSL_INTEROP";
     "OPENCODE_TRANSPORT"; "OPENCODE_SQREQUEST"; "XDG_DATA_HOME"];
  ps "sys.os_type" Sys.os_type;
  ps "sys.executable_name" Sys.executable_name;
  pi "sys.pid" (Unix.getpid ());

  (* ---- env_enabled ---- *)
  pb "env.unset" (Debug_log.env_enabled ());
  List.iter (fun v ->
    Unix.putenv "OPENCODE_DEBUG_LOG" v;
    pb ("env." ^ (if v = "" then "empty" else v)) (Debug_log.env_enabled ()))
    ["1"; "true"; "TRUE"; "yes"; "True"; "YES"; "Yes"; "0"; "false";
     ""; " 1"; "1 "; "on"; "2"; "true\n"];
  Unix.putenv "OPENCODE_DEBUG_LOG" "0";

  (* ---- args_enabled ---- *)
  let args_cases = [
    ("empty", []);
    ("pair-debug", ["--log-level"; "debug"]);
    ("pair-all", ["--log-level"; "all"]);
    ("pair-trace", ["--log-level"; "trace"]);
    ("pair-DEBUG", ["--log-level"; "DEBUG"]);
    ("pair-Debug", ["--log-level"; "Debug"]);
    ("pair-info", ["--log-level"; "info"]);
    ("pair-warn", ["--log-level"; "warn"]);
    ("pair-error", ["--log-level"; "error"]);
    ("pair-off", ["--log-level"; "off"]);
    ("pair-empty", ["--log-level"; ""]);
    ("pair-space", ["--log-level"; " debug"]);
    ("pair-trail", ["--log-level"; "debug "]);
    ("pair-alone", ["--log-level"]);
    ("pair-later", ["serve"; "--port"; "1"; "--log-level"; "debug"]);
    ("first-wins-off", ["--log-level"; "info"; "--log-level"; "debug"]);
    ("first-wins-on", ["--log-level"; "debug"; "--log-level"; "info"]);
    ("eq-debug", ["--log-level=debug"]);
    ("eq-all", ["--log-level=all"]);
    ("eq-trace", ["--log-level=trace"]);
    ("eq-ALL", ["--log-level=ALL"]);
    ("eq-info", ["--log-level=info"]);
    ("eq-empty", ["--log-level="]);
    ("eq-empty-then-debug", ["--log-level="; "--log-level=debug"]);
    ("eq-double", ["--log-level==debug"]);
    ("eq-space", ["--log-level= debug"]);
    ("eq-trail", ["--log-level=debug "]);
    ("eq-first-wins-off", ["--log-level=info"; "--log-level=debug"]);
    ("eq-then-pair-off", ["--log-level=info"; "--log-level"; "debug"]);
    ("pair-then-eq-off", ["--log-level"; "info"; "--log-level=debug"]);
    ("upper-flag", ["--LOG-LEVEL=debug"]);
    ("upper-flag-pair", ["--LOG-LEVEL"; "debug"]);
    ("single-dash", ["-log-level=debug"]);
    ("bare-debug", ["debug"]);
    ("debug-flag", ["--debug"]);
    ("log-level-prefix", ["--log-levelx=debug"]);
    ("value-is-flag", ["--log-level"; "--log-level=debug"]);
    ("eq-in-value", ["--log-level=debug=1"]);
  ] in
  List.iter (fun (l, a) -> pb ("args." ^ l) (Debug_log.args_enabled a)) args_cases;

  (* ---- redact ---- *)
  let redact_cases = [
    ("plain", "hello world, nothing here");
    ("empty", "");
    ("bearer", "Authorization: Bearer abc123XYZ");
    ("bearer-lower", "bearer abc123");
    ("bearer-upper", "BEARER abc123");
    ("bearer-tab", "bearer\tabc123");
    ("bearer-nospace", "Bearerabc123");
    ("bearer-end", "bearer ");
    ("bearer-punct", "bearer !abc");
    ("bearer-two-spaces", "bearer  abc");
    ("sk", "key is sk-abc123DEF456 end");
    ("sk-upper", "SK-ABC123");
    ("sk-underscore", "sk_live_abc123");
    ("sk-empty", "sk- end");
    ("sk-at", "sk-abc@def.example");
    ("sk-tokenchars", "sk-a/b+c=d~e.f_g-h end");
    ("sk-colon", "sk-abc:def");
    ("sk-in-word", "ask-foo bar");
    ("ghp", "ghp_abc123");
    ("gho", "gho_abc123");
    ("github-pat", "github_pat_abc123");
    ("xoxb", "xoxb-123-abc");
    ("xoxp", "xoxp-123-abc");
    ("akia", "AKIAIOSFODNN7EXAMPLE");
    ("akia-lower", "akia1234");
    ("akia-in-word", "xakia1234");
    ("url-creds", "https://user:pass123@example.com/path?x=1");
    ("url-token-q", "https://example.com/?token=abc123&y=2");
    ("kv-token", "token=abc123");
    ("kv-token-space", "token = abc123 done");
    ("kv-token-colon", "token: abc123");
    ("kv-token-quoted", "\"token\": \"abc123\"");
    ("kv-token-squote", "token='abc123'");
    ("kv-TOKEN", "TOKEN=abc123");
    ("kv-api-key", "api_key=abc123");
    ("kv-api-dash", "api-key: abc123");
    ("kv-apikey", "apikey=abc123");
    ("kv-x-api-key", "x-api-key: abc123");
    ("kv-access", "access_token=abc123");
    ("kv-refresh", "refresh_token=abc123");
    ("kv-secret", "secret=abc123");
    ("kv-password", "password=hunter2");
    ("kv-authorization-raw", "authorization: abc123");
    ("kv-in-word", "mytoken=abc123");
    ("kv-tokenize", "tokenize=abc123");
    ("kv-tokenize-space", "tokenize abc");
    ("kv-no-value-end", "token:");
    ("kv-no-value-punct", "token: !abc");
    ("kv-seps-only", "token := \"' abc");
    ("kv-tab-sep", "token\t=\tabc");
    ("kv-value-tokenchars", "token=a/b+c=d~e.f_g-h rest");
    ("kv-value-at", "token=abc@def");
    ("kv-overlap", "token=secret=abc123");
    ("kv-two", "token=aaa secret=bbb");
    ("auth-basic", "authorization: Basic dXNlcjpwYXNz");
    ("auth-basic-lower", "authorization: basic abc123");
    ("auth-bearer-tab", "authorization: Bearer\tabc123");
    ("auth-bearer-multispace", "authorization: Bearer   abc123 x");
    ("auth-bearer-noval", "authorization: Bearer ");
    ("auth-bearer-punct", "authorization: Bearer !x");
    ("auth-bearer-attached", "authorization: Bearerabc123");
    ("auth-bearer-colon", "authorization: Bearer: abc123");
    ("auth-bearer-end", "authorization: Bearer");
    ("token-bearer", "token: Bearer abc123");
    ("password-basic", "password: basic abc123");
    ("auth-digest", "authorization: Digest username=\"u\", response=\"deadbeef\", uri=\"/x\"");
    ("auth-digest-nl", "authorization: Digest username=\"u\", response=\"deadbeef\"\nnext line token=zzz");
    ("auth-digest-noval", "authorization: Digest ");
    ("auth-digest-attached", "authorization: Digestabc");
    ("digest-bare", "Digest username=\"u\"");
    ("prefix-in-value", "token=sk-abc123");
    ("key-after-prefix-skip", "sk-abc token=zzz");
    ("newline-plain", "line1\nline2 token=abc\nline3");
    ("nul", "a\x00token=abc\x00b");
    ("utf8", "caf\xc3\xa9 token=abc \xe2\x82\xac");
    ("percent", "token=abc%20def");
    ("semicolon", "token=abc; other=1");
    ("comma", "token=abc,other");
    ("hash", "token=abc#frag");
    ("question", "token=abc?x");
    ("amp", "token=abc&x=1");
    ("bracket", "[token=abc]");
    ("secretary", "secretary=abc");
    ("passwords", "passwords=abc");
    ("authorizations", "authorizations: Bearer abc");
  ] in
  List.iter (fun (l, s) -> ps ("redact." ^ l) (Debug_log.redact s)) redact_cases;

  (* ---- truncate / contains_ci ---- *)
  ps "trunc.short" (Debug_log.truncate "abc");
  ps "trunc.exact500" (mask_digits (string_of_int (String.length (Debug_log.truncate (String.make 500 'a')))));
  pi "trunc.len500" (String.length (Debug_log.truncate (String.make 500 'a')));
  pi "trunc.len501" (String.length (Debug_log.truncate (String.make 501 'a')));
  ps "trunc.tail501" (String.sub (Debug_log.truncate (String.make 501 'a')) 495 19);
  ps "trunc.max0" (Debug_log.truncate ~max:0 "abc");
  ps "trunc.max0-empty" (Debug_log.truncate ~max:0 "");
  ps "trunc.max3" (Debug_log.truncate ~max:3 "abcdef");
  ps "trunc.max3-exact" (Debug_log.truncate ~max:3 "abc");
  (match Debug_log.truncate ~max:(-1) "abc" with
   | s -> ps "trunc.neg" s
   | exception Invalid_argument m -> ps "trunc.neg-invalid" m
   | exception e -> ps "trunc.neg-other" (Printexc.to_string e));
  (match Debug_log.truncate ~max:(-1) "" with
   | s -> ps "trunc.neg-empty" s
   | exception Invalid_argument m -> ps "trunc.neg-empty-invalid" m
   | exception e -> ps "trunc.neg-empty-other" (Printexc.to_string e));
  List.iter (fun (l, h, n) -> pb ("ci." ^ l) (Debug_log.contains_ci h n))
    [("hit", "Hello World", "world"); ("hit-upper-needle", "hello", "HELLO");
     ("miss", "hello", "z"); ("empty-needle", "hello", "");
     ("empty-both", "", ""); ("empty-hay", "", "x");
     ("longer", "ab", "abc"); ("exact", "AbC", "aBc");
     ("substr-end", "xxMicrosoft", "microsoft");
     ("wsl", "5.15.0-microsoft-standard-WSL2", "wsl");
     ("nonascii", "caf\xc3\x89", "\xc3\xa9")];

  (* ---- timestamp / clock shape + bracket ---- *)
  let fmt_ts t =
    Printf.sprintf "%04d%02d%02d-%02d%02d%02d" (t.Unix.tm_year + 1900)
      (t.Unix.tm_mon + 1) t.Unix.tm_mday t.Unix.tm_hour t.Unix.tm_min t.Unix.tm_sec in
  let t0 = Unix.gettimeofday () in
  let ts = Debug_log.timestamp () in
  let t1 = Unix.gettimeofday () in
  ps "ts.masked" (mask_digits ts);
  pi "ts.len" (String.length ts);
  pb "ts.bracket" (ts = fmt_ts (Unix.localtime t0) || ts = fmt_ts (Unix.localtime t1));
  let fmt_clock now =
    let t = Unix.localtime now in
    Printf.sprintf "%02d:%02d:%02d.%03d" t.Unix.tm_hour t.Unix.tm_min
      t.Unix.tm_sec (int_of_float ((now -. floor now) *. 1000.)) in
  let c0 = Unix.gettimeofday () in
  let ck = Debug_log.clock () in
  let c1 = Unix.gettimeofday () in
  ps "clock.masked" (mask_digits ck);
  pi "clock.len" (String.length ck);
  let rec candidates now acc =
    if now > c1 +. 0.001 then acc
    else candidates (now +. 0.001) (fmt_clock now :: acc) in
  pb "clock.bracket" (List.mem ck (candidates c0 []));

  (* ---- os_description env ladder (unset first) ---- *)
  ps "os.unset" (Debug_log.os_description ());
  Unix.putenv "WSL_INTEROP" "1";
  ps "os.interop" (Debug_log.os_description ());
  Unix.putenv "WSL_DISTRO_NAME" "Ubuntu";
  ps "os.distro" (Debug_log.os_description ());
  Unix.putenv "WSL_DISTRO_NAME" "";
  ps "os.distro-empty" (Debug_log.os_description ());
  (* residue: WSL_INTEROP=1, WSL_DISTRO_NAME="" from here on *)

  (* ---- state machine: off path ---- *)
  Unix.putenv "XDG_DATA_HOME" (fix ^ "/data1");
  Unix.putenv "OPENCODE_DEBUG_LOG" "0";
  Debug_log.reset_for_test ();
  pb "state.unset-enabled" (Debug_log.enabled ());
  pb "state.unset-path-none" (Debug_log.path () = None);
  Debug_log.log "before init off";
  let err = capture_stderr (fun () -> Debug_log.init ~args:[] ~version:"9.9" ()) in
  ps "state.off-stderr" err;
  pb "state.off-enabled" (Debug_log.enabled ());
  pb "state.off-path-none" (Debug_log.path () = None);
  Debug_log.log "after off";
  let err = capture_stderr (fun () ->
    Debug_log.init ~args:["--log-level"; "debug"] ()) in
  ps "state.off-idempotent-stderr" err;
  pb "state.off-idempotent-enabled" (Debug_log.enabled ());
  Debug_log.ensure ();
  pb "state.off-ensure-enabled" (Debug_log.enabled ());
  pb "state.off-no-dir" (not (Sys.file_exists (fix ^ "/data1")));

  (* ---- args-only on: no announce ---- *)
  Debug_log.reset_for_test ();
  let err = capture_stderr (fun () ->
    Debug_log.init ~args:["--log-level"; "debug"] ~version:"1.2.3" ()) in
  ps "args-on.stderr" err;
  pb "args-on.enabled" (Debug_log.enabled ());
  let path1 = match Debug_log.path () with Some p -> p | None -> "<none>" in
  ps "args-on.path-masked" (mask_digits path1);
  pb "args-on.path-dir" (Filename.dirname path1 = fix ^ "/data1/opencode/log");
  pb "args-on.path-pid" (Filename.check_suffix path1
    (Printf.sprintf "-%d.log" (Unix.getpid ())));
  pi "args-on.file-perm" ((Unix.stat path1).Unix.st_perm land 0o777);
  pi "args-on.dir-perm" ((Unix.stat (Filename.dirname path1)).Unix.st_perm land 0o777);
  ps "args-on.dir-list" (list_dir (Filename.dirname path1) |> mask_digits);
  List.iteri (fun i l -> ps (Printf.sprintf "args-on.header%d" i) (mask_digits l))
    (lines_of (read_all path1));
  (* env flip does not disable; re-init is a no-op *)
  Unix.putenv "OPENCODE_DEBUG_LOG" "0";
  pb "args-on.enabled-after-env0" (Debug_log.enabled ());
  let err = capture_stderr (fun () -> Debug_log.init ~args:[] ~version:"x" ()) in
  ps "args-on.reinit-stderr" err;
  pb "args-on.reinit-same-path" (Debug_log.path () = Some path1);
  Debug_log.ensure ();
  Debug_log.log "hello token=abc123 world";
  Debug_log.logf "fmt %s %d" "x" 42;
  Debug_log.log "multi\nline secret=zzz end";
  Debug_log.log "authorization: Digest username=\"u\", response=\"deadbeef\"\nafter digest";
  let content = read_all path1 in
  List.iteri (fun i l -> ps (Printf.sprintf "args-on.line%d" i) (mask_digits l))
    (lines_of content);
  pi "args-on.bytes" (String.length content);

  (* ---- env on: announce, default version, transport unset ---- *)
  Debug_log.reset_for_test ();
  Unix.putenv "OPENCODE_DEBUG_LOG" "1";
  pb "env-on.unset-enabled" (Debug_log.enabled ());
  pb "env-on.unset-path-none" (Debug_log.path () = None);
  let before = list_dir (Filename.dirname path1) in
  Debug_log.log "before init env on";
  pb "env-on.log-before-init-no-file" (list_dir (Filename.dirname path1) = before);
  let err = capture_stderr (fun () -> Debug_log.init ()) in
  ps "env-on.stderr-masked" (mask_digits err);
  let path2 = match Debug_log.path () with Some p -> p | None -> "<none>" in
  ps "env-on.path-masked" (mask_digits path2);
  pb "env-on.same-file-as-args" (path2 = path1);
  List.iteri (fun i l -> ps (Printf.sprintf "env-on.line%d" i) (mask_digits l))
    (lines_of (read_all path2));

  (* ---- ensure lazily inits from env only ---- *)
  Debug_log.reset_for_test ();
  Unix.putenv "XDG_DATA_HOME" (fix ^ "/deep/a/b");
  let err = capture_stderr (fun () -> Debug_log.ensure ()) in
  ps "ensure.stderr-masked" (mask_digits err);
  pb "ensure.enabled" (Debug_log.enabled ());
  (match Debug_log.path () with
   | Some p -> ps "ensure.path-masked" (mask_digits p)
   | None -> ps "ensure.path-masked" "<none>");
  pb "ensure.deep-dir" (Sys.file_exists (fix ^ "/deep/a/b/opencode/log"));
  Debug_log.reset_for_test ();
  Unix.putenv "OPENCODE_DEBUG_LOG" "0";
  let err = capture_stderr (fun () -> Debug_log.ensure ()) in
  ps "ensure-off.stderr" err;
  pb "ensure-off.enabled" (Debug_log.enabled ());

  (* ---- transport / sqrequest header variants ---- *)
  Unix.putenv "OPENCODE_TRANSPORT" "";
  Unix.putenv "OPENCODE_SQREQUEST" "/tmp/sq req";
  Debug_log.reset_for_test ();
  Unix.putenv "OPENCODE_DEBUG_LOG" "yes";
  ignore (capture_stderr (fun () -> Debug_log.init ~version:"v2" ()));
  (match Debug_log.path () with
   | Some p ->
       let ls = lines_of (read_all p) in
       ps "transport.empty-masked" (mask_digits (List.nth ls (List.length ls - 2)))
   | None -> ps "transport.empty-masked" "<none>");
  Unix.putenv "OPENCODE_TRANSPORT" "ws";
  Unix.putenv "OPENCODE_SQREQUEST" "";
  Debug_log.reset_for_test ();
  ignore (capture_stderr (fun () -> Debug_log.init ~version:"v3" ()));
  (match Debug_log.path () with
   | Some p ->
       let ls = lines_of (read_all p) in
       ps "transport.ws-masked" (mask_digits (List.nth ls (List.length ls - 2)))
   | None -> ps "transport.ws-masked" "<none>");

  (* ---- open failure: ancestor is a file ---- *)
  let oc = open_out (fix ^ "/blocker") in close_out oc;
  Unix.putenv "XDG_DATA_HOME" (fix ^ "/blocker");
  Debug_log.reset_for_test ();
  Unix.putenv "OPENCODE_DEBUG_LOG" "1";
  let err = capture_stderr (fun () -> Debug_log.init ~version:"v4" ()) in
  ps "fail-ancestor.stderr-masked" (mask_digits err);
  pb "fail-ancestor.enabled" (Debug_log.enabled ());
  pb "fail-ancestor.path-none" (Debug_log.path () = None);
  let err = capture_stderr (fun () -> Debug_log.init ()) in
  ps "fail-ancestor.reinit-stderr" err;
  Debug_log.ensure ();
  pb "fail-ancestor.ensure-enabled" (Debug_log.enabled ());
  Debug_log.log "after fail";

  (* ---- open failure: log dir itself is a file ---- *)
  ignore (Sys.command ("mkdir -p " ^ fix ^ "/data2/opencode"));
  let oc = open_out (fix ^ "/data2/opencode/log") in close_out oc;
  Unix.putenv "XDG_DATA_HOME" (fix ^ "/data2");
  Debug_log.reset_for_test ();
  let err = capture_stderr (fun () -> Debug_log.init ()) in
  ps "fail-logfile.stderr-masked" (mask_digits err);
  pb "fail-logfile.enabled" (Debug_log.enabled ());

  (* ---- append across reset (same pid, maybe same second) ---- *)
  Unix.putenv "XDG_DATA_HOME" (fix ^ "/data3");
  Debug_log.reset_for_test ();
  ignore (capture_stderr (fun () -> Debug_log.init ~version:"a" ()));
  let pa = match Debug_log.path () with Some p -> p | None -> "<none>" in
  Debug_log.log "first";
  Debug_log.reset_for_test ();
  ignore (capture_stderr (fun () -> Debug_log.init ~version:"b" ()));
  let pb_ = match Debug_log.path () with Some p -> p | None -> "<none>" in
  pb "append.same-path" (pa = pb_);
  ps "append.dir-masked" (mask_digits (list_dir (Filename.dirname pa)));
  List.iteri (fun i l -> ps (Printf.sprintf "append.line%d" i) (mask_digits l))
    (lines_of (read_all pb_));

  (* ---- reset idempotence ---- *)
  Debug_log.reset_for_test ();
  Debug_log.reset_for_test ();
  pb "reset.enabled-env1" (Debug_log.enabled ());
  pb "reset.path-none" (Debug_log.path () = None);
  Unix.putenv "OPENCODE_DEBUG_LOG" "0";
  pb "reset.enabled-env0" (Debug_log.enabled ());
  print_endline "PROBE_DONE"
