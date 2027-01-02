(* Differential scenario: debug_log (full module).
   Mirror of diff23/debug_log_rattle.inc, same labels in
   the same order. Assumes p/pi/pb helpers. Fixture
   /tmp/xhj_rattle23_fix reset by the run script before
   each side; real FS here, env pinned with Unix.putenv
   (unset cases first: putenv cannot unset). Timestamp,
   pid, clock, exe and osrelease are masked or bracket-
   checked; stderr is captured via dup2 so the merged
   output stays comparable. Entry: dl_probe. *)
let dl_fix = "/tmp/xhj_rattle23_fix"
let dl_mask_digits s =
  let b = Buffer.create (String.length s) in
  let in_digits = ref false in
  String.iter (fun c ->
    if c >= '0' && c <= '9' then begin
      if not !in_digits then Buffer.add_char b '#';
      in_digits := true
    end else begin
      Buffer.add_char b c; in_digits := false
    end) s;
  Buffer.contents b
let dl_find s needle =
  let n = String.length s and m = String.length needle in
  let rec go i =
    if i + m > n then None
    else if String.sub s i m = needle then Some i
    else go (i + 1) in
  go 0
let dl_norm_line s =
  let rest =
    if String.length s > 12 && s.[2] = ':' && s.[5] = ':'
       && s.[8] = '.' && s.[12] = ' '
    then String.sub s 13 (String.length s - 13) else s in
  if String.length rest >= 26
     && String.sub rest 0 26 = "debug log started version="
  then (match dl_find rest " exe=" with
        | Some i -> String.sub rest 0 i | None -> rest)
  else if String.length rest >= 8 && String.sub rest 0 8 = "os_type="
  then (match dl_find rest " wsl=" with
        | Some i -> "os" ^ String.sub rest i (String.length rest - i)
        | None -> rest)
  else rest
let dl_read_all path =
  let ic = open_in_bin path in
  let b = Buffer.create 256 in
  (try while true do Buffer.add_channel b ic 4096 done
   with End_of_file -> ());
  close_in ic; Buffer.contents b
let dl_lines content =
  match List.rev (String.split_on_char '\n' content) with
  | "" :: rest -> List.rev rest
  | ls -> ls
let dl_show_lines prefix content =
  List.iteri (fun i l ->
    p (Printf.sprintf "%s-line%d" prefix i) (dl_norm_line l))
    (dl_lines content)
let dl_show_last3 prefix content =
  let ls = dl_lines content in
  let n = List.length ls in
  List.iteri (fun i l ->
    p (Printf.sprintf "%s-last%d" prefix i) (dl_norm_line l))
    (List.filteri (fun i _ -> i >= n - 3) ls)
let dl_capture_stderr f =
  flush stderr;
  let saved = Unix.dup Unix.stderr in
  let cap = dl_fix ^ "/stderr.cap" in
  let fd = Unix.openfile cap [Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC] 0o600 in
  Unix.dup2 fd Unix.stderr; Unix.close fd;
  f ();
  flush stderr;
  Unix.dup2 saved Unix.stderr; Unix.close saved;
  dl_read_all cap
let dl_path () =
  match Debug_log.path () with Some p -> p | None -> "<none>"

let dl_probe () =
  ignore (Sys.command ("mkdir -p " ^ dl_fix));
  pb "dl.env-unset" (Debug_log.env_enabled ());
  Unix.putenv "OPENCODE_DEBUG_LOG" "1"; pb "dl.env-1" (Debug_log.env_enabled ());
  Unix.putenv "OPENCODE_DEBUG_LOG" "true"; pb "dl.env-true" (Debug_log.env_enabled ());
  Unix.putenv "OPENCODE_DEBUG_LOG" "TRUE"; pb "dl.env-TRUE" (Debug_log.env_enabled ());
  Unix.putenv "OPENCODE_DEBUG_LOG" "yes"; pb "dl.env-yes" (Debug_log.env_enabled ());
  Unix.putenv "OPENCODE_DEBUG_LOG" "True"; pb "dl.env-True" (Debug_log.env_enabled ());
  Unix.putenv "OPENCODE_DEBUG_LOG" "YES"; pb "dl.env-YES" (Debug_log.env_enabled ());
  Unix.putenv "OPENCODE_DEBUG_LOG" "0"; pb "dl.env-0" (Debug_log.env_enabled ());
  Unix.putenv "OPENCODE_DEBUG_LOG" ""; pb "dl.env-empty" (Debug_log.env_enabled ());
  Unix.putenv "OPENCODE_DEBUG_LOG" " 1"; pb "dl.env-space1" (Debug_log.env_enabled ());
  Unix.putenv "OPENCODE_DEBUG_LOG" "1 "; pb "dl.env-trail1" (Debug_log.env_enabled ());
  Unix.putenv "OPENCODE_DEBUG_LOG" "on"; pb "dl.env-on" (Debug_log.env_enabled ());
  Unix.putenv "OPENCODE_DEBUG_LOG" "0";
  List.iter (fun (l, a) -> pb ("dl.args-" ^ l) (Debug_log.args_enabled a)) [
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
  ];
  List.iter (fun (l, s) -> p ("dl.redact-" ^ l) (Debug_log.redact s)) [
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
  ];
  p "dl.trunc-short" (Debug_log.truncate "abc");
  pi "dl.trunc-len500" (String.length (Debug_log.truncate (String.make 500 'a')));
  pi "dl.trunc-len501" (String.length (Debug_log.truncate (String.make 501 'a')));
  p "dl.trunc-tail501" (String.sub (Debug_log.truncate (String.make 501 'a')) 495 19);
  p "dl.trunc-max0" (Debug_log.truncate ~max:0 "abc");
  p "dl.trunc-max0-empty" (Debug_log.truncate ~max:0 "");
  p "dl.trunc-max3" (Debug_log.truncate ~max:3 "abcdef");
  (match Debug_log.truncate ~max:(-1) "abc" with
   | s -> p "dl.trunc-neg" s
   | exception Invalid_argument m -> p "dl.trunc-neg" m);
  (match Debug_log.truncate ~max:(-1) "" with
   | s -> p "dl.trunc-neg-empty" s
   | exception Invalid_argument m -> p "dl.trunc-neg-empty" m);
  List.iter (fun (l, h, n) -> pb ("dl.ci-" ^ l) (Debug_log.contains_ci h n)) [
    ("hit", "Hello World", "world");
    ("hit-upper-needle", "hello", "HELLO");
    ("miss", "hello", "z");
    ("empty-needle", "hello", "");
    ("empty-both", "", "");
    ("empty-hay", "", "x");
    ("longer", "ab", "abc");
    ("exact", "AbC", "aBc");
    ("substr-end", "xxMicrosoft", "microsoft");
    ("wsl", "5.15.0-microsoft-standard-WSL2", "wsl");
    ("nonascii", "caf\xc3\x89", "\xc3\xa9");
  ];
  let dl_fmt_ts t =
    Printf.sprintf "%04d%02d%02d-%02d%02d%02d" (t.Unix.tm_year + 1900)
      (t.Unix.tm_mon + 1) t.Unix.tm_mday t.Unix.tm_hour t.Unix.tm_min
      t.Unix.tm_sec in
  let dl_t0 = Unix.gettimeofday () in
  let dl_ts = Debug_log.timestamp () in
  let dl_t1 = Unix.gettimeofday () in
  p "dl.ts-masked" (dl_mask_digits dl_ts);
  pi "dl.ts-len" (String.length dl_ts);
  pb "dl.ts-exact" (dl_ts = dl_fmt_ts (Unix.localtime dl_t0)
                    || dl_ts = dl_fmt_ts (Unix.localtime dl_t1));
  let dl_fmt_clock now =
    let t = Unix.localtime now in
    Printf.sprintf "%02d:%02d:%02d.%03d" t.Unix.tm_hour t.Unix.tm_min
      t.Unix.tm_sec (int_of_float ((now -. floor now) *. 1000.)) in
  let dl_c0 = Unix.gettimeofday () in
  let dl_ck = Debug_log.clock () in
  let dl_c1 = Unix.gettimeofday () in
  p "dl.clock-masked" (dl_mask_digits dl_ck);
  pi "dl.clock-len" (String.length dl_ck);
  let rec dl_candidates now acc =
    if now > dl_c1 +. 0.001 then acc
    else dl_candidates (now +. 0.001) (dl_fmt_clock now :: acc) in
  pb "dl.clock-exact" (List.mem dl_ck (dl_candidates dl_c0 []));
  (* state machine: off *)
  Unix.putenv "XDG_DATA_HOME" (dl_fix ^ "/data1");
  Debug_log.reset_for_test ();
  pb "dl.off-unset-enabled" (Debug_log.enabled ());
  pb "dl.off-unset-path-none" (Debug_log.path () = None);
  Debug_log.log "before init off";
  let dl_err = dl_capture_stderr (fun () ->
    Debug_log.init ~args:[] ~version:"9.9" ()) in
  p "dl.off-stderr" (dl_mask_digits dl_err);
  pb "dl.off-enabled" (Debug_log.enabled ());
  pb "dl.off-path-none" (Debug_log.path () = None);
  Debug_log.log "after off";
  let dl_err = dl_capture_stderr (fun () ->
    Debug_log.init ~args:["--log-level"; "debug"] ()) in
  p "dl.off-idempotent-stderr" (dl_mask_digits dl_err);
  pb "dl.off-idempotent-enabled" (Debug_log.enabled ());
  Debug_log.ensure ();
  pb "dl.off-ensure-enabled" (Debug_log.enabled ());
  pb "dl.off-no-dir" (not (Sys.file_exists (dl_fix ^ "/data1")));
  (* args-only on: no announce *)
  Debug_log.reset_for_test ();
  let dl_err = dl_capture_stderr (fun () ->
    Debug_log.init ~args:["--log-level"; "debug"] ~version:"1.2.3" ()) in
  p "dl.args-on-stderr" (dl_mask_digits dl_err);
  pb "dl.args-on-enabled" (Debug_log.enabled ());
  let dl_path1 = dl_path () in
  p "dl.args-on-path" (dl_mask_digits dl_path1);
  pb "dl.args-on-path-dir"
    (Filename.dirname dl_path1 = dl_fix ^ "/data1/opencode/log");
  pb "dl.args-on-path-pid" (Filename.check_suffix dl_path1
    (Printf.sprintf "-%d.log" (Unix.getpid ())));
  pb "dl.args-on-file-mode"
    ((Unix.stat dl_path1).Unix.st_perm land 0o777 = 0o600);
  pb "dl.args-on-dir-mode"
    (let m = (Unix.stat (Filename.dirname dl_path1)).Unix.st_perm land 0o777 in
     m = 0o755 || m = 0o750);
  dl_show_lines "dl.args-on" (dl_read_all dl_path1);
  pi "dl.args-on-lines" (List.length (dl_lines (dl_read_all dl_path1)));
  Debug_log.log "hello token=abc123 world";
  Debug_log.logf "fmt %s %d" "x" 42;
  Debug_log.log "multi\nline secret=zzz end";
  Debug_log.log "authorization: Digest username=\"u\", response=\"deadbeef\"\nafter digest";
  dl_show_lines "dl.args-on-all" (dl_read_all dl_path1);
  pi "dl.args-on-all-lines" (List.length (dl_lines (dl_read_all dl_path1)));
  pb "dl.args-on-exe-present"
    (Debug_log.contains_ci (dl_read_all dl_path1) Sys.executable_name);
  let dl_err = dl_capture_stderr (fun () ->
    Debug_log.init ~args:[] ~version:"x" ()) in
  p "dl.args-on-reinit-stderr" (dl_mask_digits dl_err);
  pb "dl.args-on-reinit-same-path" (Debug_log.path () = Some dl_path1);
  pb "dl.args-on-enabled-env0" (Debug_log.enabled ());
  (* env on: announce, default version *)
  Debug_log.reset_for_test ();
  Unix.putenv "OPENCODE_DEBUG_LOG" "1";
  pb "dl.env-on-unset-enabled" (Debug_log.enabled ());
  pb "dl.env-on-unset-path-none" (Debug_log.path () = None);
  let dl_before = Sys.readdir (Filename.dirname dl_path1) in
  Debug_log.log "before init env on";
  pb "dl.env-on-log-before-noop"
    (Sys.readdir (Filename.dirname dl_path1) = dl_before);
  let dl_err = dl_capture_stderr (fun () -> Debug_log.init ()) in
  p "dl.env-on-stderr" (dl_mask_digits dl_err);
  pb "dl.env-on-enabled" (Debug_log.enabled ());
  dl_show_last3 "dl.env-on" (dl_read_all (dl_path ()));
  (* ensure from env only, deep dir *)
  Debug_log.reset_for_test ();
  Unix.putenv "XDG_DATA_HOME" (dl_fix ^ "/deep/a/b");
  let dl_err = dl_capture_stderr (fun () -> Debug_log.ensure ()) in
  p "dl.ensure-stderr" (dl_mask_digits dl_err);
  pb "dl.ensure-enabled" (Debug_log.enabled ());
  p "dl.ensure-path" (dl_mask_digits (dl_path ()));
  pb "dl.ensure-deep-dir"
    (Sys.file_exists (dl_fix ^ "/deep/a/b/opencode/log"));
  Debug_log.reset_for_test ();
  Unix.putenv "OPENCODE_DEBUG_LOG" "0";
  let dl_err = dl_capture_stderr (fun () -> Debug_log.ensure ()) in
  p "dl.ensure-off-stderr" (dl_mask_digits dl_err);
  pb "dl.ensure-off-enabled" (Debug_log.enabled ());
  (* transport header variants *)
  Unix.putenv "OPENCODE_TRANSPORT" "";
  Unix.putenv "OPENCODE_SQREQUEST" "/tmp/sq req";
  Debug_log.reset_for_test ();
  Unix.putenv "OPENCODE_DEBUG_LOG" "yes";
  let dl_err = dl_capture_stderr (fun () ->
    Debug_log.init ~version:"v2" ()) in
  p "dl.transport-stderr" (dl_mask_digits dl_err);
  dl_show_last3 "dl.transport-empty" (dl_read_all (dl_path ()));
  Unix.putenv "OPENCODE_TRANSPORT" "ws";
  Unix.putenv "OPENCODE_SQREQUEST" "";
  Debug_log.reset_for_test ();
  let dl_err = dl_capture_stderr (fun () ->
    Debug_log.init ~version:"v3" ()) in
  p "dl.transport2-stderr" (dl_mask_digits dl_err);
  dl_show_last3 "dl.transport-ws" (dl_read_all (dl_path ()));
  (* open failure: ancestor is a file *)
  let dl_oc = open_out (dl_fix ^ "/blocker") in close_out dl_oc;
  Unix.putenv "XDG_DATA_HOME" (dl_fix ^ "/blocker");
  Debug_log.reset_for_test ();
  Unix.putenv "OPENCODE_DEBUG_LOG" "1";
  let dl_err = dl_capture_stderr (fun () ->
    Debug_log.init ~version:"v4" ()) in
  p "dl.fail-ancestor-stderr" (dl_mask_digits dl_err);
  pb "dl.fail-ancestor-enabled" (Debug_log.enabled ());
  pb "dl.fail-ancestor-path-none" (Debug_log.path () = None);
  let dl_err = dl_capture_stderr (fun () -> Debug_log.init ()) in
  p "dl.fail-ancestor-reinit-stderr" (dl_mask_digits dl_err);
  Debug_log.ensure ();
  pb "dl.fail-ancestor-ensure-enabled" (Debug_log.enabled ());
  Debug_log.log "after fail";
  (* open failure: log dir itself is a file *)
  ignore (Sys.command ("mkdir -p " ^ dl_fix ^ "/data2/opencode"));
  let dl_oc = open_out (dl_fix ^ "/data2/opencode/log") in close_out dl_oc;
  Unix.putenv "XDG_DATA_HOME" (dl_fix ^ "/data2");
  Debug_log.reset_for_test ();
  let dl_err = dl_capture_stderr (fun () -> Debug_log.init ()) in
  p "dl.fail-logfile-stderr" (dl_mask_digits dl_err);
  pb "dl.fail-logfile-enabled" (Debug_log.enabled ());
  (* append across reset *)
  Unix.putenv "XDG_DATA_HOME" (dl_fix ^ "/data3");
  Debug_log.reset_for_test ();
  let dl_err = dl_capture_stderr (fun () ->
    Debug_log.init ~version:"a" ()) in
  p "dl.append-stderr" (dl_mask_digits dl_err);
  let dl_pa = dl_path () in
  Debug_log.log "first";
  Debug_log.reset_for_test ();
  let dl_err = dl_capture_stderr (fun () ->
    Debug_log.init ~version:"b" ()) in
  p "dl.append2-stderr" (dl_mask_digits dl_err);
  pb "dl.append-first-present"
    (Debug_log.contains_ci (dl_read_all dl_pa) " first\n");
  dl_show_last3 "dl.append" (dl_read_all (dl_path ()));
  pb "dl.append-enabled" (Debug_log.enabled ());
  (* os_description env ladder (WSL unset until here) *)
  p "dl.os-unset" (dl_norm_line (Debug_log.os_description ()));
  let dl_read1 path =
    try let ic = open_in path in
        let l = try input_line ic with End_of_file -> "" in
        close_in ic; String.trim l
    with Sys_error _ -> "" in
  pb "dl.os-exact" (Debug_log.os_description () =
    Printf.sprintf "os_type=%s ostype=%s osrelease=%s wsl=false"
      Sys.os_type (dl_read1 "/proc/sys/kernel/ostype")
      (dl_read1 "/proc/sys/kernel/osrelease"));
  Unix.putenv "WSL_INTEROP" "1";
  p "dl.os-interop" (dl_norm_line (Debug_log.os_description ()));
  Unix.putenv "WSL_DISTRO_NAME" "Ubuntu";
  p "dl.os-distro" (dl_norm_line (Debug_log.os_description ()));
  Unix.putenv "WSL_DISTRO_NAME" "";
  p "dl.os-distro-empty" (dl_norm_line (Debug_log.os_description ()));
  (* final init with distro set: header os line *)
  Unix.putenv "WSL_DISTRO_NAME" "Ubuntu";
  Unix.putenv "XDG_DATA_HOME" (dl_fix ^ "/data4");
  Debug_log.reset_for_test ();
  let dl_err = dl_capture_stderr (fun () ->
    Debug_log.init ~version:"v5" ()) in
  p "dl.final-stderr" (dl_mask_digits dl_err);
  dl_show_last3 "dl.final" (dl_read_all (dl_path ()));
  (* reset idempotence *)
  Debug_log.reset_for_test ();
  Debug_log.reset_for_test ();
  pb "dl.reset-enabled-env1" (Debug_log.enabled ());
  pb "dl.reset-path-none" (Debug_log.path () = None);
  Unix.putenv "OPENCODE_DEBUG_LOG" "0";
  pb "dl.reset-enabled-env0" (Debug_log.enabled ())
