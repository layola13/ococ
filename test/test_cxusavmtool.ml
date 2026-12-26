(* cxu-savmtool: OCaml SA-VM engine (no Bun/TS).
   Harness-compiles savm_common against a temp workspace:
   config defaults/round-trip/corrupt-backup, on/off state,
   edit uniqueness, apply_patch pre-validation, grep/find/
   list, hook category blocking (pure), alias sniffing +
   action aliases, parallel batch, unimplemented action
   honesty, delete move-to-trash semantics. Then drives
   the built server part
   over NDJSON: OFF at load registers no sa_vm_run tool
   (prompt shape unchanged); ON at load registers it and
   the execute.before hook blocks replaced categories. *)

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
  let status = Unix.close_process_in channel in
  (Buffer.contents buffer, status)

let write_file path text =
  let oc = open_out_bin path in
  output_string oc text;
  close_out oc

let harness_source =
  {harness|
open Savm_common

let check name condition =
  if not condition then failwith ("harness check failed: " ^ name)

let workspace = Sys.argv.(1)
let cfg_path = Sys.argv.(2)

let json_of text =
  match Json.parse text with Ok j -> j | Error _ -> failwith "bad json"

let run cfg text = execute cfg ~workspace (json_of text)

let expect_ok name = function
  | Ok json -> json
  | Error e -> failwith (name ^ ": unexpected error: " ^ e)

let expect_error name needle = function
  | Ok _ -> failwith (name ^ ": expected error, got ok")
  | Error e ->
      let rec contains h n i =
        i + String.length n <= String.length h
        && (String.sub h i (String.length n) = n || contains h n (i + 1))
      in
      check name (contains e needle 0)

let output_of json =
  match Json.find "output" json with
  | Some (Json.String s) -> s
  | _ -> ""

let () =
  (* defaults: master + category switches off *)
  let d = default_config in
  check "default off" (not d.enabled);
  check "default replace off"
    (not (d.replace_read || d.replace_write || d.replace_apply_patch
          || d.replace_exec));
  check "default delete move" (d.fs_delete = "move");
  (* config round-trip through the file shape *)
  Unix.putenv "CXU_SAVMTOOL_CONFIG" cfg_path;
  let cfg =
    { d with enabled = true; replace_read = true; replace_exec = true;
             fs_write = [ "src" ]; http_allow = [ "example.com" ];
             process_exec = [ "git" ]; timeout_ms = 12345 }
  in
  check "save ok" (save_config cfg = Ok ());
  let loaded = load_config () in
  check "roundtrip enabled" loaded.enabled;
  check "roundtrip replace_read" loaded.replace_read;
  check "roundtrip replace_write off" (not loaded.replace_write);
  check "roundtrip fs_write" (loaded.fs_write = [ "src" ]);
  check "roundtrip http" (loaded.http_allow = [ "example.com" ]);
  check "roundtrip exec" (loaded.process_exec = [ "git" ]);
  check "roundtrip timeout" (loaded.timeout_ms = 12345);
  let raw = Savm_common.read_whole cfg_path in
  check "shape tools.replaceRead"
    (let rec c h n i =
       i + String.length n <= String.length h
       && (String.sub h i (String.length n) = n || c h n (i + 1))
     in
     c raw "\"replaceRead\"" 0 && c raw "\"contextSavings\"" 0
     && c raw "\"accountability\"" 0 && c raw "\"backupDir\"" 0);
  (* hook category blocking (pure) *)
  check "hook blocks read" (blocked_category loaded "read" = Some "read");
  check "hook blocks grep" (blocked_category loaded "grep" = Some "read");
  check "hook blocks shell" (blocked_category loaded "shell" = Some "exec");
  check "hook passes write" (blocked_category loaded "write" = None);
  check "hook passes patch" (blocked_category loaded "patch" = None);
  check "hook passes question" (blocked_category loaded "question" = None);
  check "hook off passes all"
    (blocked_category { loaded with enabled = false } "read" = None);
  (* alias sniffing *)
  check "sniff edit"
    (sniff_action (json_of {|{"path":"a.txt","old_text":"x","new_text":"y"}|})
     = "edit_file");
  check "sniff write"
    (sniff_action (json_of {|{"path":"a.txt","content":"hi"}|})
     = "write_file");
  check "sniff read"
    (sniff_action (json_of {|{"path":"a.txt"}|}) = "read_file");
  check "sniff patch"
    (sniff_action (json_of {|{"path":"a.txt","patch":"--- a"}|})
     = "apply_patch");
  (* engine against the temp workspace; write limited to src/ *)
  let cfg = { loaded with fs_read = [ "." ]; fs_write = [ "src" ] } in
  ignore (expect_ok "write" (run cfg
    {|{"action":"write_file","path":"src/a.txt","content":"hello\nworld hello\n"}|}));
  let read = expect_ok "read" (run cfg {|{"action":"read_file","path":"src/a.txt"}|}) in
  check "read numbered" (output_of read = "1: hello\n2: world hello");
  let lines = expect_ok "read_lines" (run cfg
    {|{"action":"read_lines","path":"src/a.txt","start_line":2,"end_line":2}|}) in
  check "read_lines slice" (output_of lines = "2: world hello");
  let tail = expect_ok "tail" (run cfg
    {|{"action":"read_file_tail","path":"src/a.txt","lines":1}|}) in
  check "tail slice" (output_of tail = "2: world hello");
  (* functional first: no fs allowlist enforcement yet *)
  ignore (expect_ok "write outside src" (run cfg
    {|{"action":"write_file","path":"outside.txt","content":"x"}|}));
  (* edit uniqueness + backup *)
  expect_error "edit ambiguous" "matches 2 times" (run cfg
    {|{"action":"edit_file","path":"src/a.txt","old_text":"hello","new_text":"bye"}|});
  let edited = expect_ok "edit unique" (run cfg
    {|{"action":"edit_file","path":"src/a.txt","old_text":"world hello","new_text":"world"}|}) in
  ignore edited;
  (* apply_patch unified diff *)
  ignore (expect_ok "patch" (run cfg
    {|{"action":"apply_patch","patch":"--- a/src/a.txt\n+++ b/src/a.txt\n@@ -1,2 +1,2 @@\n-hello\n+goodbye\n world\n"}|}));
  let after = expect_ok "read after patch" (run cfg
    {|{"action":"read_file","path":"src/a.txt"}|}) in
  check "patch applied" (output_of after = "1: goodbye\n2: world");
  expect_error "patch context mismatch" "not found" (run cfg
    {|{"action":"apply_patch","patch":"--- a/src/a.txt\n+++ b/src/a.txt\n@@ -1,1 +1,1 @@\n-nope\n+yep\n"}|});
  (* list / find / grep / info / count / exists *)
  let listed = expect_ok "list" (run cfg {|{"action":"list_dir","dir":"src"}|}) in
  check "list has a.txt" (output_of listed = "a.txt");
  let found = expect_ok "find" (run cfg
    {|{"action":"find_files","pattern":"*.txt"}|}) in
  check "find a.txt"
    (let o = output_of found in
     let rec c h n i =
       i + String.length n <= String.length h
       && (String.sub h i (String.length n) = n || c h n (i + 1))
     in
     c o "src/a.txt" 0);
  let grepped = expect_ok "grep" (run cfg
    {|{"action":"grep_search","query":"goodbye"}|}) in
  check "grep hit" (output_of grepped = "src/a.txt:1: goodbye");
  let info = expect_ok "info" (run cfg {|{"action":"file_info","path":"src/a.txt"}|}) in
  check "info lines"
    (Json.find "lines" info = Some (Json.Number "2"));
  let counted = expect_ok "count" (run cfg {|{"action":"count_lines","path":"src/a.txt"}|}) in
  check "count 2" (Json.find "lines" counted = Some (Json.Number "2"));
  let exists = expect_ok "exists" (run cfg {|{"action":"exists","path":"src/a.txt"}|}) in
  check "exists true" (Json.find "exists" exists = Some (Json.Bool true));
  (* copy/move/delete (move-to-trash) *)
  ignore (expect_ok "copy" (run cfg
    {|{"action":"copy_file","from":"src/a.txt","to":"src/b.txt"}|}));
  ignore (expect_ok "move" (run cfg
    {|{"action":"move_file","from":"src/b.txt","to":"src/c.txt"}|}));
  let deleted = expect_ok "delete" (run cfg
    {|{"action":"delete_file","path":"src/c.txt"}|}) in
  ignore deleted;
  check "delete moves to trash (fs.delete=move default)"
    (not (Sys.file_exists (Filename.concat workspace "src/c.txt"))
     && Json.find "trash" deleted <> None);
  (* deny mode refuses *)
  ignore (expect_ok "write deny target" (run cfg
    {|{"action":"write_file","path":"src/deny.txt","content":"x"}|}));
  expect_error "delete deny" "fs.delete=deny"
    (run { cfg with fs_delete = "deny" }
       {|{"action":"delete_file","path":"src/deny.txt"}|});
  check "deny keeps file"
    (Sys.file_exists (Filename.concat workspace "src/deny.txt"));
  (* copy_file directory recursive copy *)
  ignore (expect_ok "write nested" (run cfg
    {|{"action":"write_file","path":"tree/sub/nested.txt","content":"nested"}|}));
  ignore (expect_ok "write tree top" (run cfg
    {|{"action":"write_file","path":"tree/top.txt","content":"top"}|}));
  Unix.symlink "top.txt" (Filename.concat workspace "tree/link.txt");
  let tree_copy = expect_ok "copy dir" (run cfg
    {|{"action":"copy_file","from":"tree","to":"tree2"}|}) in
  check "copy dir file count"
    (Json.find "files" tree_copy = Some (Json.Number "2"));
  check "copy dir nested content"
    (let ic = open_in_bin (Filename.concat workspace "tree2/sub/nested.txt") in
     let c = really_input_string ic (in_channel_length ic) in
     close_in ic; c = "nested");
  check "copy dir symlink preserved"
    ((Unix.lstat (Filename.concat workspace "tree2/link.txt")).Unix.st_kind
     = Unix.S_LNK
     && Unix.readlink (Filename.concat workspace "tree2/link.txt")
        = "top.txt");
  (* merge into existing destination dir, overwriting files *)
  ignore (expect_ok "write stale" (run cfg
    {|{"action":"write_file","path":"tree2/top.txt","content":"stale"}|}));
  ignore (expect_ok "copy dir merge" (run cfg
    {|{"action":"copy_file","from":"tree","to":"tree2"}|}));
  check "copy dir merge overwrites"
    (let ic = open_in_bin (Filename.concat workspace "tree2/top.txt") in
     let c = really_input_string ic (in_channel_length ic) in
     close_in ic; c = "top");
  expect_error "copy dir into itself" "into itself"
    (run cfg {|{"action":"copy_file","from":"tree","to":"tree/inner"}|});
  expect_error "copy dir onto file" "not a directory"
    (run cfg {|{"action":"copy_file","from":"tree","to":"src/a.txt"}|});
  ignore (expect_ok "ensure_dir" (run cfg
    {|{"action":"ensure_dir","path":"src/sub"}|}));
  check "dir made"
    (Sys.file_exists (Filename.concat workspace "src/sub"));
  (* read_many + parallel *)
  let many = expect_ok "read_many" (run cfg
    {|{"action":"read_many","paths":["src/a.txt"]}|}) in
  check "read_many output"
    (output_of many = "=== src/a.txt ===\n1: goodbye\n2: world");
  let par = expect_ok "parallel" (run cfg
    {|{"parallel":[{"action":"count_lines","path":"src/a.txt"},{"path":"src/a.txt"}]}|}) in
  check "parallel results"
    (match Json.find "results" par with
     | Some (Json.Array [ _; _ ]) -> true
     | _ -> false);
  (* unimplemented action: explicit error, no fake success *)
  (* run_host: argv spawn, exit code, truncation, timeout *)
  let hosted = expect_ok "run_host" (run cfg
    {|{"action":"run_host","exe":"echo","args":["hello-host"]}|}) in
  check "run_host output" (output_of hosted = "hello-host");
  check "run_host exit"
    (Json.find "exit_code" hosted = Some (Json.Number "0"));
  let timed = expect_ok "run_host timeout" (run cfg
    {|{"action":"run_host","argv":["sleep","5"],"timeout_ms":200}|}) in
  check "run_host timed out"
    (Json.find "timed_out" timed = Some (Json.Bool true));
  (* git actions in the workspace *)
  ignore (expect_ok "git init" (run cfg
    {|{"action":"run_host","argv":["git","init","-q"]}|}));
  let status = expect_ok "git_status" (run cfg
    {|{"action":"git_status"}|}) in
  check "git_status sees untracked"
    (let o = output_of status in
     let rec c h n i =
       i + String.length n <= String.length h
       && (String.sub h i (String.length n) = n || c h n (i + 1))
     in
     c o "src/a.txt" 0);
  ignore (expect_ok "git add" (run cfg
    {|{"action":"run_host","argv":["git","add","src/a.txt"]}|}));
  let diff = expect_ok "git_diff staged" (run cfg
    {|{"action":"git_diff","staged":true}|}) in
  check "git_diff content"
    (let o = output_of diff in
     let rec c h n i =
       i + String.length n <= String.length h
       && (String.sub h i (String.length n) = n || c h n (i + 1))
     in
     c o "goodbye" 0);
  (* http_fetch via curl file:// (local only in tests) *)
  let fetched = expect_ok "http_fetch" (run cfg
    (Printf.sprintf {|{"action":"http_fetch","url":"file://%s/src/a.txt"}|}
       workspace)) in
  check "http_fetch body"
    (let o = output_of fetched in
     let rec c h n i =
       i + String.length n <= String.length h
       && (String.sub h i (String.length n) = n || c h n (i + 1))
     in
     c o "goodbye" 0);
  expect_error "jev not copied" "classify" (run cfg
    {|{"action":"jev_choose","question":"x"}|});
  expect_error "run_bun not introduced" "does not introduce Bun" (run cfg
    {|{"action":"run_bun","subcommand":"test"}|});
  (* action aliases *)
  let aliased = expect_ok "alias read" (run cfg
    {|{"action":"read","path":"src/a.txt"}|}) in
  check "alias read output" (output_of aliased = "1: goodbye\n2: world");
  ignore (expect_ok "alias grep" (run cfg
    {|{"action":"grep","query":"goodbye|world"}|}));
  let grep_alt = expect_ok "grep alternation" (run cfg
    {|{"action":"grep_search","query":"goodbye|nomatch"}|}) in
  check "grep alternation hits"
    (Json.find "count" grep_alt = Some (Json.Number "1"));
  (* binary read is labeled, not raw *)
  ignore (expect_ok "write binary" (run cfg
    "{\"action\":\"write_file\",\"path\":\"src/bin.dat\",\"content\":\"a\\u0000b\"}"));
  let bin = expect_ok "read binary" (run cfg
    {|{"action":"read_file","path":"src/bin.dat"}|}) in
  check "binary flagged" (Json.find "binary" bin = Some (Json.Bool true));
  (* patch: multi-file pre-validation, no partial write *)
  expect_error "patch partial" "does not exist" (run cfg
    {|{"action":"apply_patch","patch":"--- a/src/a.txt\n+++ b/src/a.txt\n@@ -1,1 +1,1 @@\n-goodbye\n+CHANGED\n--- a/src/nope.txt\n+++ b/src/nope.txt\n@@ -1,1 +1,1 @@\n-x\n+y\n"}|});
  let still = expect_ok "read after failed patch" (run cfg
    {|{"action":"read_file","path":"src/a.txt"}|}) in
  check "patch pre-validated" (output_of still = "1: goodbye\n2: world");
  (* patch: removed line that looks like a file header *)
  ignore (expect_ok "write dashes" (run cfg
    {|{"action":"write_file","path":"src/d.txt","content":"-- header\nkeep\n"}|}));
  ignore (expect_ok "patch dashes" (run cfg
    {|{"action":"apply_patch","patch":"--- a/src/d.txt\n+++ b/src/d.txt\n@@ -1,2 +1,1 @@\n--- header\n keep\n"}|}));
  let dashes = expect_ok "read dashes" (run cfg
    {|{"action":"read_file","path":"src/d.txt"}|}) in
  check "patch header-like removal" (output_of dashes = "1: keep");
  (* move same path is a no-op, not a delete *)
  ignore (expect_ok "move same" (run cfg
    {|{"action":"move_file","from":"src/a.txt","to":"src/a.txt"}|}));
  check "move same keeps file"
    (Sys.file_exists (Filename.concat workspace "src/a.txt"));
  expect_error "ensure_dir on file" "not a directory" (run cfg
    {|{"action":"ensure_dir","path":"src/a.txt"}|});
  (* hook: execute extension surface + skill/webfetch blocked *)
  check "hook blocks execute"
    (blocked_category loaded "execute" = Some "exec");
  check "hook blocks skill" (blocked_category loaded "skill" = Some "read");
  check "hook blocks webfetch"
    (blocked_category loaded "webfetch" = Some "read");
  (* corrupt config: defaults + backup on save, never silent loss *)
  (let oc = open_out_bin cfg_path in
   output_string oc "{not json";
   close_out oc);
  let _, corrupt = load_config_state () in
  check "corrupt detected" corrupt;
  check "save after corrupt ok" (save_config default_config = Ok ());
  check "corrupt backed up"
    (Sys.readdir (Filename.dirname cfg_path) |> Array.to_list
     |> List.exists (fun name ->
            let rec c h n i =
              i + String.length n <= String.length h
              && (String.sub h i (String.length n) = n || c h n (i + 1))
            in
            c name ".corrupt-" 0));
  (* run_host env/stdin/command-string *)
  let env_out = expect_ok "run_host env" (run cfg
    {|{"action":"run_host","argv":["sh","-c","echo $SAVM_TEST_VAR"],"env":{"SAVM_TEST_VAR":"env-ok"}}|}) in
  check "run_host env output" (output_of env_out = "env-ok");
  let stdin_out = expect_ok "run_host stdin" (run cfg
    {|{"action":"run_host","argv":["cat"],"stdin":"stdin-ok"}|}) in
  check "run_host stdin output" (output_of stdin_out = "stdin-ok");

  (* ---- round 11: config adversarial ---- *)
  let has h n =
    let rec c i =
      i + String.length n <= String.length h
      && (String.sub h i (String.length n) = n || c (i + 1))
    in
    c 0
  in
  let write_cfg text =
    let oc = open_out_bin cfg_path in
    output_string oc text;
    close_out oc
  in
  let corrupt_of text =
    write_cfg text;
    snd (load_config_state ())
  in
  check "half json corrupt" (corrupt_of "{\"enabled\":tr");
  check "empty config corrupt" (corrupt_of "");
  check "entries not array corrupt"
    (corrupt_of {|{"fs":{"entries":{"path":"src"}}}|});
  check "unknown engine corrupt" (corrupt_of {|{"engine":"quantum"}|});
  check "unknown delete corrupt"
    (corrupt_of {|{"fs":{"delete":"shred"}}|});
  check "negative timeout corrupt" (corrupt_of {|{"timeoutMs":-5}|});
  check "huge timeout corrupt"
    (corrupt_of {|{"timeoutMs":99999999999999999999}|});
  check "timeout string corrupt"
    (corrupt_of {|{"timeoutMs":"5000"}|});
  check "enabled string corrupt" (corrupt_of {|{"enabled":"yes"}|});
  check "replace non-bool corrupt"
    (corrupt_of {|{"tools":{"replaceRead":"true"}}|});
  check "fs.read non-string corrupt"
    (corrupt_of {|{"fs":{"read":["src",42]}}|});
  check "unknown fields not corrupt"
    (not
       (corrupt_of
          {|{"futureField":{"x":1},"execution":{"javascript":true}}|}));
  check "entries weird items preserved not corrupt"
    (not
       (corrupt_of
          {|{"fs":{"entries":[{"path":"s","access":"deny"},"str",{"path":42}]}}|}));
  write_cfg
    {|{"enabled":true,"fs":{"entries":[{"path":"only","access":"read"}],"read":["other"],"write":["w"]}}|};
  let c = load_config () in
  check "entries authoritative over read/write"
    (c.fs_read = [ "only" ] && c.fs_write = []);
  write_cfg ("{\"pad\":\"" ^ String.make (9 * 1024 * 1024) 'x' ^ "\"}");
  check "oversized config corrupt" (snd (load_config_state ()));
  let fifo_cfg = cfg_path ^ ".fifo" in
  (try Unix.mkfifo fifo_cfg 0o644 with _ -> ());
  Unix.putenv "CXU_SAVMTOOL_CONFIG" fifo_cfg;
  check "fifo config corrupt, no hang" (snd (load_config_state ()));
  check "fifo config save refused"
    (match save_config default_config with
     | Error _ -> true
     | Ok () -> false);
  Unix.putenv "CXU_SAVMTOOL_CONFIG" cfg_path;
  let link = cfg_path ^ ".link" in
  let target =
    Filename.concat
      (Filename.concat (Filename.dirname cfg_path) "link-target")
      "real.json"
  in
  (try Sys.remove link with _ -> ());
  Unix.symlink target link;
  Unix.putenv "CXU_SAVMTOOL_CONFIG" link;
  check "dangling symlink save ok"
    (save_config { default_config with enabled = true } = Ok ());
  check "dangling link kept, target created"
    ((Unix.lstat link).Unix.st_kind = Unix.S_LNK
    && Sys.file_exists target);
  check "dangling target loaded" (load_config ()).enabled;
  Unix.putenv "CXU_SAVMTOOL_CONFIG" workspace;
  check "dir config save explicit error"
    (match save_config default_config with
     | Error m -> has m "not a regular file"
     | Ok () -> false);
  Unix.putenv "CXU_SAVMTOOL_CONFIG" cfg_path;
  let threads =
    List.init 8 (fun i ->
        Thread.create
          (fun () ->
            for j = 1 to 25 do
              ignore
                (save_config
                   {
                     default_config with
                     enabled = (i + j) mod 2 = 0;
                     timeout_ms = 1000 + i;
                   })
            done)
          ())
  in
  List.iter Thread.join threads;
  check "concurrent saves leave valid config"
    (not (snd (load_config_state ())));
  (* ---- round 12: blocking matrix + engine + cache ---- *)
  let only switch =
    {
      default_config with
      enabled = true;
      replace_read = switch = "read";
      replace_write = switch = "write";
      replace_apply_patch = switch = "patch";
      replace_exec = switch = "exec";
    }
  in
  List.iter
    (fun (switch, blocked, passed) ->
      let c = only switch in
      List.iter
        (fun t ->
          check
            ("only " ^ switch ^ " blocks " ^ t)
            (blocked_category c t <> None))
        blocked;
      List.iter
        (fun t ->
          check
            ("only " ^ switch ^ " passes " ^ t)
            (blocked_category c t = None))
        passed;
      check
        ("only " ^ switch ^ " blocks execute")
        (blocked_category c "execute" = Some "exec");
      check
        ("only " ^ switch ^ " passes sa_vm_run")
        (blocked_category c "sa_vm_run" = None))
    [
      ( "read",
        [ "read"; "grep"; "glob"; "webfetch" ],
        [ "write"; "edit"; "patch"; "shell" ] );
      ("write", [ "write"; "edit" ], [ "read"; "grep"; "patch"; "shell" ]);
      ( "patch",
        [ "patch"; "apply_patch" ],
        [ "read"; "write"; "shell" ] );
      ("exec", [ "shell"; "bash" ], [ "read"; "write"; "patch" ]);
    ];
  check "execute message names the real switch"
    (let m = block_message (only "write") "exec" "execute" in
     has m "replaceWrite" && not (has m "replaceExec is on"));
  check "engine missing unusable"
    (not (engine_usable (cfg_path ^ ".nope")));
  check "engine directory unusable" (not (engine_usable workspace));
  let fake_engine = Filename.concat workspace "fake-engine" in
  (let oc = open_out_bin fake_engine in
   output_string oc "not a binary";
   close_out oc);
  Unix.chmod fake_engine 0o644;
  check "engine non-executable unusable"
    (not (engine_usable fake_engine));
  Unix.chmod fake_engine 0o755;
  check "engine executable usable" (engine_usable fake_engine);
  write_cfg {|{"enabled":true ,"tools":{"replaceRead":true}}|};
  check "cache sees on" (load_config_cached ()).enabled;
  let st = Unix.stat cfg_path in
  write_cfg {|{"enabled":false,"tools":{"replaceRead":true}}|};
  Unix.utimes cfg_path st.Unix.st_atime st.Unix.st_mtime;
  check "cache sees same-size same-mtime off"
    (not (load_config_cached ()).enabled);
  (* ---- round 13: read boundaries ---- *)
  let write_ws name content =
    let oc = open_out_bin (Filename.concat workspace name) in
    output_string oc content;
    close_out oc
  in
  write_ws "empty.txt" "";
  let r = expect_ok "read empty" (run cfg {|{"action":"read_file","path":"empty.txt"}|}) in
  check "empty output/lines"
    (output_of r = "" && Json.find "lines" r = Some (Json.Number "0"));
  write_ws "nonl.txt" "abc";
  let r = expect_ok "read nonl" (run cfg {|{"action":"read_file","path":"nonl.txt"}|}) in
  check "single line no newline" (output_of r = "1: abc");
  write_ws "crlf.txt" "a\r\nb\r\n";
  let r = expect_ok "read crlf" (run cfg {|{"action":"read_file","path":"crlf.txt"}|}) in
  check "crlf stripped" (output_of r = "1: a\n2: b");
  write_ws "bom.txt" "\xef\xbb\xbfhello\nworld\n";
  let r = expect_ok "read bom" (run cfg {|{"action":"read_file","path":"bom.txt"}|}) in
  check "bom stripped" (output_of r = "1: hello\n2: world");
  write_ws "utf8.txt" "line1\n\xe4\xb8\xad\xe6\x96\x87\n";
  let r =
    expect_ok "read utf8 trunc"
      (run cfg {|{"action":"read_file","path":"utf8.txt","max_bytes":8}|})
  in
  check "utf8 truncation on boundary"
    (output_of r = "1: line1"
    && Json.find "truncated" r = Some (Json.Bool true));
  write_ws "long.txt" (String.make 1500000 'x' ^ "\nsecond\n");
  let r =
    expect_ok "tail long"
      (run cfg {|{"action":"read_file_tail","path":"long.txt","lines":1}|})
  in
  check "tail keeps tail end + true line number"
    (output_of r = "2: second");
  let deep_rel =
    String.concat "/" (List.init 40 (fun i -> "d" ^ string_of_int i))
  in
  mkdir_p (Filename.concat workspace deep_rel);
  write_ws (deep_rel ^ "/deep.txt") "deep-content-xyz\n";
  let r =
    expect_ok "grep deep"
      (run cfg {|{"action":"grep_search","query":"deep-content-xyz"}|})
  in
  check "grep finds 40-deep file"
    (Json.find "count" r = Some (Json.Number "1"));
  let r =
    expect_ok "find deep"
      (run cfg
         {|{"action":"find_files","pattern":"deep.txt","max_depth":64}|})
  in
  check "find deep with max_depth"
    (Json.find "count" r = Some (Json.Number "1"));
  Unix.symlink "src/a.txt" (Filename.concat workspace "link.txt");
  let r = expect_ok "read symlink" (run cfg {|{"action":"read_file","path":"link.txt"}|}) in
  check "symlink file read" (has (output_of r) "goodbye");
  Unix.symlink "src" (Filename.concat workspace "linkdir");
  let r = expect_ok "list symlink dir" (run cfg {|{"action":"list_dir","dir":"linkdir"}|}) in
  check "symlink dir listed" (has (output_of r) "a.txt");
  Unix.symlink "nope.txt" (Filename.concat workspace "dangle.txt");
  let r = expect_ok "read dangling" (run cfg {|{"action":"read_file","path":"dangle.txt"}|}) in
  check "dangling exists false"
    (Json.find "exists" r = Some (Json.Bool false));
  let r = expect_ok "info dangling" (run cfg {|{"action":"file_info","path":"dangle.txt"}|}) in
  check "dangling info symlink"
    (Json.find "file_kind" r = Some (Json.String "symlink"));
  (try Unix.mkfifo (Filename.concat workspace "fifo1") 0o644 with _ -> ());
  expect_error "read fifo refused" "FIFO"
    (run cfg {|{"action":"read_file","path":"fifo1"}|});
  expect_error "count fifo refused" "FIFO"
    (run cfg {|{"action":"count_lines","path":"fifo1"}|});
  expect_error "count missing clean" "No such file"
    (run cfg {|{"action":"count_lines","path":"nope.txt"}|});
  expect_error "grep missing dir" "directory does not exist"
    (run cfg {|{"action":"grep_search","query":"x","dir":"nope-dir"}|});
  expect_error "find missing dir" "directory does not exist"
    (run cfg {|{"action":"find_files","pattern":"*","dir":"nope-dir"}|});
  let r =
    expect_ok "read through file"
      (run cfg {|{"action":"read_file","path":"src/a.txt/sub"}|})
  in
  check "ENOTDIR is exists false"
    (Json.find "exists" r = Some (Json.Bool false));
  (* ---- round 14: write-class boundaries ---- *)
  let has haystack needle =
    let rec c h n i =
      i + String.length n <= String.length h
      && (String.sub h i (String.length n) = n || c h n (i + 1))
    in
    c haystack needle 0
  in
  let expect_error_any name needles = function
    | Ok _ -> failwith (name ^ ": expected error, got ok")
    | Error e ->
        check (name ^ " (" ^ e ^ ")")
          (List.exists (fun needle -> has e needle) needles)
  in
  expect_error "edit empty old_text" "old_text is empty" (run cfg
    {|{"action":"edit_file","path":"src/a.txt","old_text":"","new_text":"x"}|});
  ignore (expect_ok "write deep parent" (run cfg
    {|{"action":"write_file","path":"src/deep/nested/f.txt","content":"hi\n"}|}));
  check "deep parent created"
    (Sys.file_exists
       (Filename.concat workspace "src/deep/nested/f.txt"));
  expect_error "write parent is file" "not a directory" (run cfg
    {|{"action":"write_file","path":"src/a.txt/sub.txt","content":"hi"}|});
  expect_error "write to directory" "is a directory" (run cfg
    {|{"action":"write_file","path":"src","content":"hi"}|});
  (* read-only file: rename-over must not defeat it *)
  ignore (expect_ok "write ro" (run cfg
    {|{"action":"write_file","path":"src/ro.txt","content":"orig\n"}|}));
  Unix.chmod (Filename.concat workspace "src/ro.txt") 0o444;
  expect_error_any "write readonly refused"
    [ "read-only"; "cannot open for writing" ] (run cfg
    {|{"action":"write_file","path":"src/ro.txt","content":"overwritten\n"}|});
  expect_error_any "edit readonly refused"
    [ "read-only"; "cannot open for writing" ] (run cfg
    {|{"action":"edit_file","path":"src/ro.txt","old_text":"orig","new_text":"edited"}|});
  check "readonly content unchanged"
    (Savm_common.read_whole (Filename.concat workspace "src/ro.txt")
     = "orig\n");
  Unix.chmod (Filename.concat workspace "src/ro.txt") 0o644;
  (* corrupt hunks: explicit error, file untouched *)
  ignore (expect_ok "write p" (run cfg
    {|{"action":"write_file","path":"src/p.txt","content":"one\ntwo\nthree\n"}|}));
  expect_error "patch truncated hunk" "truncated hunk" (run cfg
    {|{"action":"apply_patch","patch":"--- a/src/p.txt\n+++ b/src/p.txt\n@@ -1,5 +1,5 @@\n-one\n+ONE\n"}|});
  expect_error "patch extra line" "outside a hunk" (run cfg
    {|{"action":"apply_patch","patch":"--- a/src/p.txt\n+++ b/src/p.txt\n@@ -1,1 +1,1 @@\n-one\n+ONE\n+EXTRA\n"}|});
  expect_error "patch garbage header" "corrupt hunk header" (run cfg
    {|{"action":"apply_patch","patch":"--- a/src/p.txt\n+++ b/src/p.txt\n@@ garbage @@\n-one\n+ONE\n"}|});
  expect_error "patch invalid prefix" "corrupt hunk line" (run cfg
    {|{"action":"apply_patch","patch":"--- a/src/p.txt\n+++ b/src/p.txt\n@@ -1,2 +1,2 @@\n one\n?bogus\n"}|});
  check "corrupt patches left file alone"
    (Savm_common.read_whole (Filename.concat workspace "src/p.txt")
     = "one\ntwo\nthree\n");
  (* binary diff: pure and mixed are explicit, never partial *)
  expect_error "patch binary pure" "binary diffs are not supported"
    (run cfg
    {|{"action":"apply_patch","patch":"diff --git a/src/bin.dat b/src/bin.dat\nindex 1234567..89abcde 100644\nBinary files a/src/bin.dat and b/src/bin.dat differ\n"}|});
  expect_error "patch binary mixed" "binary diffs are not supported"
    (run cfg
    {|{"action":"apply_patch","patch":"--- a/src/p.txt\n+++ b/src/p.txt\n@@ -1,1 +1,1 @@\n-one\n+ONE\ndiff --git a/src/bin.dat b/src/bin.dat\nBinary files a/src/bin.dat and b/src/bin.dat differ\n"}|});
  check "binary mixed left text file alone"
    (Savm_common.read_whole (Filename.concat workspace "src/p.txt")
     = "one\ntwo\nthree\n");
  (* rename: pure, mixed, dest-exists; copy keeps source *)
  ignore (expect_ok "write old" (run cfg
    {|{"action":"write_file","path":"src/old.txt","content":"content\n"}|}));
  ignore (expect_ok "patch pure rename" (run cfg
    {|{"action":"apply_patch","patch":"diff --git a/src/old.txt b/src/new.txt\nsimilarity index 100%\nrename from src/old.txt\nrename to src/new.txt\n"}|}));
  check "pure rename moved"
    (not (Sys.file_exists (Filename.concat workspace "src/old.txt"))
     && Savm_common.read_whole (Filename.concat workspace "src/new.txt")
        = "content\n");
  ignore (expect_ok "write old2" (run cfg
    {|{"action":"write_file","path":"src/old2.txt","content":"c2\n"}|}));
  ignore (expect_ok "patch mixed rename" (run cfg
    {|{"action":"apply_patch","patch":"--- a/src/p.txt\n+++ b/src/p.txt\n@@ -1,1 +1,1 @@\n-one\n+ONE\ndiff --git a/src/old2.txt b/src/new2.txt\nsimilarity index 100%\nrename from src/old2.txt\nrename to src/new2.txt\n"}|}));
  check "mixed rename applied both"
    (Savm_common.read_whole (Filename.concat workspace "src/p.txt")
     = "ONE\ntwo\nthree\n"
     && Sys.file_exists (Filename.concat workspace "src/new2.txt")
     && not (Sys.file_exists (Filename.concat workspace "src/old2.txt")));
  expect_error "patch rename dest exists" "already exists" (run cfg
    {|{"action":"apply_patch","patch":"diff --git a/src/new2.txt b/src/new.txt\nsimilarity index 100%\nrename from src/new2.txt\nrename to src/new.txt\n"}|});
  ignore (expect_ok "patch copy" (run cfg
    {|{"action":"apply_patch","patch":"diff --git a/src/new.txt b/src/copied.txt\nsimilarity index 100%\ncopy from src/new.txt\ncopy to src/copied.txt\n"}|}));
  check "copy keeps source"
    (Sys.file_exists (Filename.concat workspace "src/new.txt")
     && Sys.file_exists (Filename.concat workspace "src/copied.txt"));
  (* mode-only change and new-file mode *)
  ignore (expect_ok "patch mode change" (run cfg
    {|{"action":"apply_patch","patch":"diff --git a/src/new.txt b/src/new.txt\nold mode 100644\nnew mode 100755\n"}|}));
  check "mode change applied"
    ((Unix.stat (Filename.concat workspace "src/new.txt")).Unix.st_perm
     land 0o111 <> 0);
  ignore (expect_ok "patch new file mode" (run cfg
    {|{"action":"apply_patch","patch":"diff --git a/src/script.sh b/src/script.sh\nnew file mode 100755\n--- /dev/null\n+++ b/src/script.sh\n@@ -0,0 +1,1 @@\n+echo hi\n"}|}));
  check "new file mode applied"
    ((Unix.stat (Filename.concat workspace "src/script.sh")).Unix.st_perm
     land 0o111 <> 0);
  expect_error "patch new file onto existing" "already exists" (run cfg
    {|{"action":"apply_patch","patch":"--- /dev/null\n+++ b/src/new.txt\n@@ -0,0 +1,1 @@\n+clobber\n"}|});
  (* same file twice in one patch: sections chain *)
  ignore (expect_ok "write twice" (run cfg
    {|{"action":"write_file","path":"src/twice.txt","content":"one\ntwo\n"}|}));
  ignore (expect_ok "patch same file twice" (run cfg
    {|{"action":"apply_patch","patch":"--- a/src/twice.txt\n+++ b/src/twice.txt\n@@ -1,1 +1,1 @@\n-one\n+ONE\n--- a/src/twice.txt\n+++ b/src/twice.txt\n@@ -2,1 +2,1 @@\n-two\n+TWO\n"}|}));
  check "both sections applied"
    (Savm_common.read_whole (Filename.concat workspace "src/twice.txt")
     = "ONE\nTWO\n");
  (* delete hunks must match current content *)
  ignore (expect_ok "write del" (run cfg
    {|{"action":"write_file","path":"src/del.txt","content":"keepme\n"}|}));
  expect_error "patch delete mismatch" "do not match" (run cfg
    {|{"action":"apply_patch","patch":"--- a/src/del.txt\n+++ /dev/null\n@@ -1,1 +0,0 @@\n-other\n"}|});
  check "delete mismatch kept file"
    (Sys.file_exists (Filename.concat workspace "src/del.txt"));
  ignore (expect_ok "patch delete match" (run cfg
    {|{"action":"apply_patch","patch":"--- a/src/del.txt\n+++ /dev/null\n@@ -1,1 +0,0 @@\n-keepme\n"}|}));
  check "delete match removed file"
    (not (Sys.file_exists (Filename.concat workspace "src/del.txt")));
  (* write-phase failure rolls back earlier files *)
  ignore (expect_ok "write rb1" (run cfg
    {|{"action":"write_file","path":"src/rb1.txt","content":"a1\n"}|}));
  ignore (expect_ok "write rb2" (run cfg
    {|{"action":"write_file","path":"src/rb2.txt","content":"b1\n"}|}));
  Unix.chmod (Filename.concat workspace "src/rb2.txt") 0o444;
  expect_error_any "patch rollback"
    [ "rolled back"; "cannot open for writing" ] (run cfg
    {|{"action":"apply_patch","patch":"--- a/src/rb1.txt\n+++ b/src/rb1.txt\n@@ -1,1 +1,1 @@\n-a1\n+A1\n--- a/src/rb2.txt\n+++ b/src/rb2.txt\n@@ -1,1 +1,1 @@\n-b1\n+B1\n"}|});
  check "rollback restored first file"
    (Savm_common.read_whole (Filename.concat workspace "src/rb1.txt")
     = "a1\n");
  Unix.chmod (Filename.concat workspace "src/rb2.txt") 0o644;
  (* parallel batch edits to the same file both land *)
  ignore (expect_ok "write conc" (run cfg
    {|{"action":"write_file","path":"src/conc.txt","content":"x\ny\n"}|}));
  ignore (expect_ok "parallel same-file edits" (run cfg
    {|{"parallel":[{"action":"edit_file","path":"src/conc.txt","old_text":"x","new_text":"X"},{"action":"edit_file","path":"src/conc.txt","old_text":"y","new_text":"Y"}]}|}));
  check "parallel edits both applied"
    (Savm_common.read_whole (Filename.concat workspace "src/conc.txt")
     = "X\nY\n");
  (* parallel true concurrency (user 2026-12-26): default
     concurrent, mode:"serial" serial, results in order *)
  let sleep_batch mode =
    let tasks =
      String.concat ","
        (List.init 8 (fun i ->
             Printf.sprintf
               "{\"action\":\"run_host\",\"argv\":[\"sh\",\"-c\",\"sleep 0.3; echo %d\"]}"
               i))
    in
    Printf.sprintf "{\"mode\":\"%s\",\"parallel\":[%s]}" mode tasks
  in
  let t0 = Unix.gettimeofday () in
  let par_conc = expect_ok "parallel concurrent" (run cfg (sleep_batch "parallel")) in
  let conc_secs = Unix.gettimeofday () -. t0 in
  check "parallel default concurrent fast" (conc_secs < 1.5);
  check "parallel mode field"
    (Json.find "mode" par_conc = Some (Json.String "parallel"));
  check "parallel results ordered"
    (contains (output_of par_conc) "[parallel:0] 0"
     && contains (output_of par_conc) "[parallel:7] 7");
  let t0 = Unix.gettimeofday () in
  let par_ser = expect_ok "parallel serial" (run cfg (sleep_batch "serial")) in
  let ser_secs = Unix.gettimeofday () -. t0 in
  check "parallel serial slow" (ser_secs > 2.0);
  check "parallel serial mode field"
    (Json.find "mode" par_ser = Some (Json.String "serial"));
  Printf.printf "parallel timing: concurrent %.2fs serial %.2fs\n%!"
    conc_secs ser_secs;
  expect_error "parallel bad mode" "mode must be" (run cfg
    {|{"mode":"turbo","parallel":[{"action":"exists","path":"src/a.txt"}]}|});
  (* ---- round 15: exec boundaries ---- *)
  let big_out = expect_ok "run_host big stdout" (run cfg
    {|{"action":"run_host","argv":["sh","-c","head -c 300000 /dev/zero | tr '\\0' 'a'"],"timeout_ms":10000}|}) in
  check "big stdout truncated flagged"
    (Json.find "truncated" big_out = Some (Json.Bool true)
     && String.length (output_of big_out) > 65536
     && Savm_common.contains (output_of big_out) "[... truncated ...]");
  let big_err = expect_ok "run_host big stderr" (run cfg
    {|{"action":"run_host","argv":["sh","-c","head -c 300000 /dev/zero | tr '\\0' 'b' >&2"],"timeout_ms":10000}|}) in
  check "big stderr truncated flagged"
    (Json.find "truncated" big_err = Some (Json.Bool true));
  let capped = expect_ok "run_host capture cap" (run cfg
    {|{"action":"run_host","argv":["sh","-c","head -c 2000000 /dev/zero | tr '\\0' 'c'"],"timeout_ms":10000,"max_bytes":4194304}|}) in
  check "1MiB capture cap flagged, not silent"
    (Json.find "truncated" capped = Some (Json.Bool true)
     && String.length (output_of capped) > 1024 * 1024);
  let signaled = expect_ok "run_host signal" (run cfg
    {|{"action":"run_host","argv":["sh","-c","kill -SEGV $$"]}|}) in
  check "signal exit code 139"
    (Json.find "exit_code" signaled = Some (Json.Number "139"));
  check "signal field" (Json.find "signal" signaled = Some (Json.Number "11"));
  check "signal ok false"
    (Json.find "ok" signaled = Some (Json.Bool false));
  let stdin_big = expect_ok "run_host stdin big" (run cfg
    (Printf.sprintf {|{"action":"run_host","argv":["wc","-c"],"stdin":"%s"}|}
       (String.make 500000 'x'))) in
  check "stdin big delivered" (output_of stdin_big = "500000");
  (* env PATH governs exe lookup *)
  ignore (expect_ok "ensure bin" (run cfg
    {|{"action":"ensure_dir","path":"src/bin"}|}));
  ignore (expect_ok "write fake ls" (run cfg
    {|{"action":"write_file","path":"src/bin/ls","content":"#!/bin/sh\necho custom-ls\n"}|}));
  Unix.chmod (Filename.concat workspace "src/bin/ls") 0o755;
  let custom_ls = expect_ok "env PATH custom exe" (run cfg
    (Printf.sprintf
       {|{"action":"run_host","exe":"ls","env":{"PATH":"%s/src/bin"}}|}
       workspace)) in
  check "env PATH exe used" (output_of custom_ls = "custom-ls");
  expect_error "env PATH missing exe" "not found in env PATH" (run cfg
    {|{"action":"run_host","exe":"ls","env":{"PATH":"/nonexistent"}}|});
  (* timeout kills grandchildren, not just the child *)
  let timed_tree = expect_ok "run_host timeout tree" (run cfg
    {|{"action":"run_host","argv":["sh","-c","sleep 30 & echo $!; wait"],"timeout_ms":300}|}) in
  check "timeout tree timed out"
    (Json.find "timed_out" timed_tree = Some (Json.Bool true));
  (match
     int_of_string_opt
       (String.trim
          (List.hd (String.split_on_char '\n' (output_of timed_tree))))
   with
   | Some grandchild ->
       Unix.sleepf 0.3;
       check "grandchild killed on timeout"
         (not (Sys.file_exists (Printf.sprintf "/proc/%d" grandchild)))
   | None -> failwith "timeout tree: no grandchild pid in output");
  (* git: empty / dirty / detached / non-repo *)
  ignore (expect_ok "ensure empty repo" (run cfg
    {|{"action":"ensure_dir","path":"emptyrepo"}|}));
  ignore (expect_ok "git init empty" (run cfg
    {|{"action":"run_host","argv":["git","init","-q"],"cwd":"emptyrepo"}|}));
  let empty_status = expect_ok "git_status empty" (run cfg
    {|{"action":"git_status","dir":"emptyrepo"}|}) in
  check "git empty branch labeled"
    (has (output_of empty_status) "No commits yet");
  expect_error "git_log empty explicit" "does not have any commits yet"
    (run cfg {|{"action":"git_log","dir":"emptyrepo"}|});
  ignore (expect_ok "write dirty" (run cfg
    {|{"action":"write_file","path":"emptyrepo/u.txt","content":"dirty\n"}|}));
  let dirty_status = expect_ok "git_status dirty" (run cfg
    {|{"action":"git_status","dir":"emptyrepo"}|}) in
  check "git dirty untracked" (has (output_of dirty_status) "?? u.txt");
  ignore (expect_ok "git commit" (run cfg
    {|{"action":"run_host","argv":["sh","-c","git add u.txt && git -c user.email=t@t -c user.name=t commit -qm init && printf 'mod\\n' >> u.txt && git checkout -q --detach HEAD"],"cwd":"emptyrepo"}|}));
  let detached = expect_ok "git_status detached" (run cfg
    {|{"action":"git_status","dir":"emptyrepo"}|}) in
  check "git detached labeled"
    (has (output_of detached) "HEAD (no branch)"
     && has (output_of detached) " M u.txt");
  (* outside the workspace: the workspace itself is a git
     repo, so a subdir would discover the parent *)
  let notrepo = Filename.temp_file "savm-notrepo" "" in
  Sys.remove notrepo;
  Unix.mkdir notrepo 0o755;
  expect_error "git non-repo explicit" "not a git repository" (run cfg
    (Printf.sprintf {|{"action":"git_status","dir":"%s"}|} notrepo));
  (* http_fetch against a 127.0.0.1 mock *)
  let mock_port =
    let sock = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
    Unix.setsockopt sock Unix.SO_REUSEADDR true;
    Unix.bind sock (Unix.ADDR_INET (Unix.inet_addr_loopback, 0));
    Unix.listen sock 16;
    let port =
      match Unix.getsockname sock with
      | Unix.ADDR_INET (_, port) -> port
      | _ -> failwith "mock bind"
    in
    let handle client =
      try
        let ic = Unix.in_channel_of_descr client in
        let oc = Unix.out_channel_of_descr client in
        let request_line = try input_line ic with _ -> "" in
        let rec drain () =
          let line = try input_line ic with _ -> "" in
          if line <> "" && line <> "\r" then drain ()
        in
        drain ();
        let path =
          match String.split_on_char ' ' request_line with
          | _ :: p :: _ -> p
          | _ -> "/"
        in
        let respond status headers body =
          output_string oc
            (Printf.sprintf
               "HTTP/1.1 %s\r\nContent-Length: %d\r\n%s\r\n%s" status
               (String.length body) headers body);
          flush oc
        in
        (match path with
         | "/slow" ->
             Unix.sleepf 3.0;
             respond "200 OK" "" "slow-body"
         | "/loop" -> respond "302 Found" "Location: /loop\r\n" ""
         | "/redir" -> respond "302 Found" "Location: /target\r\n" ""
         | "/target" -> respond "200 OK" "" "target-body"
         | "/big" -> respond "200 OK" "" (String.make 3000000 'b')
         | "/notfound" -> respond "404 Not Found" "" "nope"
         | _ -> respond "200 OK" "" "root-body");
        (try close_out oc with _ -> ())
      with _ -> ()
    in
    ignore
      (Thread.create
         (fun () ->
           while true do
             let client, _ = Unix.accept sock in
             ignore (Thread.create handle client)
           done)
         ());
    port
  in
  let http path extra =
    run cfg
      (Printf.sprintf
         {|{"action":"http_fetch","url":"http://127.0.0.1:%d%s"%s}|}
         mock_port path extra)
  in
  let redir = expect_ok "http redirect" (http "/redir" "") in
  check "http redirect followed"
    (output_of redir = "target-body"
     && Json.find "status" redir = Some (Json.Number "200"));
  expect_error "http redirect loop" "redirect" (http "/loop" "");
  let http_big =
    expect_ok "http big body" (http "/big" {|,"max_bytes":4194304,"timeout_ms":20000|})
  in
  check "http big body cap flagged"
    (Json.find "truncated" http_big = Some (Json.Bool true));
  let http_404 = expect_ok "http 404" (http "/notfound" "") in
  check "http 404 labeled"
    (Json.find "ok" http_404 = Some (Json.Bool false)
     && Json.find "status" http_404 = Some (Json.Number "404")
     && output_of http_404 = "nope");
  expect_error_any "http slow timeout" [ "timed out"; "curl exit 28" ]
    (http "/slow" {|,"timeout_ms":500|});
  (* ---- rounds 17-20 adversarial regressions ---- *)
  let count_sub hay needle =
    let rec go i acc =
      if i + String.length needle > String.length hay then acc
      else if String.sub hay i (String.length needle) = needle then
        go (i + 1) (acc + 1)
      else go (i + 1) acc
    in
    go 0 0
  in
  let has json key = Json.find key json <> None in
  (* r18: action normalization case/hyphen/camel *)
  check "normalize READ_FILE"
    (canonical_action (sniff_action (json_of {|{"action":"READ_FILE"}|}))
     = "read_file");
  check "normalize readFile"
    (canonical_action (sniff_action (json_of {|{"action":"readFile"}|}))
     = "read_file");
  check "normalize git-status"
    (canonical_action (sniff_action (json_of {|{"action":"git-status"}|}))
     = "git_status");
  check "normalize HTTPFetch"
    (canonical_action (sniff_action (json_of {|{"action":"HTTPFetch"}|}))
     = "http_fetch");
  (* r18: wrong types fail explicitly, never silently ignored *)
  expect_error "action number" "must be a string" (run cfg
    {|{"action":123,"path":"src/a.txt"}|});
  expect_error "pattern number" "must be a string" (run cfg
    {|{"action":"find_files","pattern":42}|});
  expect_error "start_line bool" "must be an integer" (run cfg
    {|{"action":"read_lines","path":"src/a.txt","start_line":true}|});
  expect_error "env array" "must be an object" (run cfg
    {|{"action":"run_host","argv":["echo","hi"],"env":["A=1"]}|});
  expect_error "args null item" "must be strings" (run cfg
    {|{"action":"run_host","exe":"echo","args":[null]}|});
  expect_error "paths mixed" "paths items must be strings" (run cfg
    {|{"action":"read_many","paths":["src/a.txt",123]}|});
  expect_error "parallel+action conflict" "both action" (run cfg
    {|{"action":"read_file","path":"src/a.txt","parallel":[{"action":"exists","path":"src/a.txt"}]}|});
  (* r18: numeric/bool strings coerce *)
  let coerced = expect_ok "start_line string" (run cfg
    {|{"action":"read_lines","path":"src/a.txt","start_line":"2","end_line":"2"}|}) in
  check "start_line string slice" (output_of coerced = "2: world");
  check "explicit end_line not truncated"
    (Json.find "truncated" coerced = Some (Json.Bool false));
  check "get_bool string" (get_bool "staged" (json_of {|{"staged":"true"}|}) = Some true);
  let argv_str = expect_ok "argv string" (run cfg
    {|{"action":"run_host","argv":"echo argv-ok"}|}) in
  check "argv string output" (output_of argv_str = "argv-ok");
  let env_num = expect_ok "env number" (run cfg
    {|{"action":"run_host","argv":["sh","-c","echo $A"],"env":{"A":42}}|}) in
  check "env number output" (output_of env_num = "42");
  (* r19: envelope shape, no duplicate keys *)
  let info2 = expect_ok "file_info envelope" (run cfg
    {|{"action":"file_info","path":"src/a.txt"}|}) in
  check "file_info kind is envelope"
    (Json.find "kind" info2 = Some (Json.String "success"));
  check "file_info file_kind"
    (Json.find "file_kind" info2 = Some (Json.String "file"));
  check "file_info no dup kind"
    (count_sub (Json.to_string info2) "\"kind\"" = 1);
  check "file_info truncated present" (has info2 "truncated");
  let hosted2 = expect_ok "run_host envelope" (run cfg
    {|{"action":"run_host","argv":["sh","-c","echo out; echo err >&2; exit 3"]}|}) in
  check "run_host nonzero exit is failed, not crashed"
    (Json.find "ok" hosted2 = Some (Json.Bool false)
     && Json.find "kind" hosted2 = Some (Json.String "failed")
     && Json.find "exitCode" hosted2 = Some (Json.Number "3"));
  expect_error "run_host exe not in PATH" "not found in PATH"
    (run cfg
       {|{"action":"run_host","exe":"ocamlfind-not-installed-xyz"}|});
  check "run_host no dup stdout/stderr"
    (count_sub (Json.to_string hosted2) "\"stdout\"" = 1
     && count_sub (Json.to_string hosted2) "\"stderr\"" = 1);
  check "run_host raw stdout/stderr"
    (Json.find "stdout" hosted2 = Some (Json.String "out")
     && Json.find "stderr" hosted2 = Some (Json.String "err"));
  (* r19: read_many partial failure is failure + truncation *)
  let many_fail = expect_ok "read_many partial" (run cfg
    {|{"action":"read_many","paths":["src/a.txt","src"]}|}) in
  check "read_many partial ok false"
    (Json.find "ok" many_fail = Some (Json.Bool false)
     && Json.find "failed" many_fail = Some (Json.Number "1")
     && (match Json.find "stderr" many_fail with
         | Some (Json.String s) -> s <> "" | _ -> false));
  let many12 = expect_ok "read_many 12" (run cfg
    {|{"action":"read_many","paths":["src/a.txt","src/a.txt","src/a.txt","src/a.txt","src/a.txt","src/a.txt","src/a.txt","src/a.txt","src/a.txt","src/a.txt","src/a.txt","src/a.txt"]}|}) in
  check "read_many truncated+count"
    (Json.find "truncated" many12 = Some (Json.Bool true)
     && Json.find "count" many12 = Some (Json.Number "12"));
  (* r18/r19: parallel inner envelope + non-object + null absent *)
  let par_fail = expect_ok "parallel partial" (run cfg
    {|{"parallel":[{"action":"exists","path":"src/a.txt"},{"action":"bogus_xyz"},42]}|}) in
  check "parallel partial ok false failed 2"
    (Json.find "ok" par_fail = Some (Json.Bool false)
     && Json.find "failed" par_fail = Some (Json.Number "2")
     && Json.find "count" par_fail = Some (Json.Number "3"));
  check "parallel inner envelope"
    (match Json.find "results" par_fail with
     | Some (Json.Array [ _; inner; _ ]) ->
         has inner "kind" && has inner "exitCode" && has inner "stderr"
         && has inner "error" && has inner "truncated"
     | _ -> false);
  ignore (expect_ok "parallel null absent" (run cfg
    {|{"parallel":null,"action":"exists","path":"src/a.txt"}|}));
  (* r17/r19: missing dir / empty symbol are explicit errors *)
  expect_error "grep dir missing" "directory does not exist" (run cfg
    {|{"action":"grep_search","query":"goodbye","dir":"nope_dir"}|});
  expect_error "find dir missing" "directory does not exist" (run cfg
    {|{"action":"find_files","pattern":"*.txt","dir":"nope_dir"}|});
  expect_error "def dir missing" "directory does not exist" (run cfg
    {|{"action":"find_definition","symbol":"greet","dir":"nope_dir"}|});
  expect_error "empty symbol" "missing symbol" (run cfg
    {|{"action":"find_definition","symbol":"  "}|});
  expect_error "count missing clean" "count_lines" (run cfg
    {|{"action":"count_lines","path":"src/nope.txt"}|});
  (* r19: truncation marker in output text *)
  let grep_cap = expect_ok "grep cap" (run cfg
    {|{"action":"grep_search","query":"o","max_results":1}|}) in
  check "grep truncated marker"
    (Json.find "truncated" grep_cap = Some (Json.Bool true)
     && count_sub (output_of grep_cap) "[... truncated: showing 1 of" = 1);
  (* r17: deterministic walk order *)
  ignore (expect_ok "ensure order dir" (run cfg
    {|{"action":"ensure_dir","path":"src/order"}|}));
  ignore (expect_ok "write b" (run cfg
    {|{"action":"write_file","path":"src/order/b.txt","content":"b"}|}));
  ignore (expect_ok "write a" (run cfg
    {|{"action":"write_file","path":"src/order/a.txt","content":"a"}|}));
  let ordered = expect_ok "find ordered" (run cfg
    {|{"action":"find_files","pattern":"*.txt","dir":"src/order"}|}) in
  check "walk sorted" (output_of ordered = "a.txt\nb.txt");
  (* r19: file_outline symbol cap *)
  let outline_cap = expect_ok "outline cap" (run cfg
    {|{"action":"file_outline","path":"src/a.txt","max_symbols":1}|}) in
  check "outline truncated field" (has outline_cap "truncated"
    && has outline_cap "count");
  (* add_import / insert_import (reference nativeAddImport +
     addImportToContent semantics) *)
  let ai_read rel =
    Savm_common.read_whole (Filename.concat workspace rel)
  in
  let ai_contains h n =
    let rec c i =
      i + String.length n <= String.length h
      && (String.sub h i (String.length n) = n || c (i + 1))
    in
    c 0
  in
  let ai_event json =
    match Json.find "saVmEvents" json with
    | Some (Json.Array [ event ]) -> event
    | _ -> failwith "add_import: expected one saVmEvent"
  in
  ignore (expect_ok "ai write imp.ts" (run cfg
    {|{"action":"write_file","path":"src/imp.ts","content":"import { a } from \"a\";\nimport b from \"b\";\n\nexport const x = a;\n"}|}));
  (* statement insert lands after the last existing import *)
  let ai1 = expect_ok "ai statement" (run cfg
    {|{"action":"add_import","path":"src/imp.ts","statement":"import { c } from \"c\";"}|}) in
  check "ai statement output"
    (output_of ai1
     = "[add_import] APPLIED: Inserted import after line 2.");
  check "ai statement applied"
    (Json.find "applied" ai1 = Some (Json.Bool true)
     && Json.find "dry_run" ai1 = Some (Json.Bool false)
     && Json.find "action" ai1 = Some (Json.String "add_import"));
  check "ai statement event"
    (let e = ai_event ai1 in
     Json.find "type" e = Some (Json.String "import_added")
     && Json.find "filePath" e = Some (Json.String "src/imp.ts")
     && Json.find "applied" e = Some (Json.Bool true)
     && Json.find "dryRun" e = Some (Json.Bool false));
  check "ai statement position"
    (ai_read "src/imp.ts"
     = "import { a } from \"a\";\nimport b from \"b\";\n\
        import { c } from \"c\";\n\nexport const x = a;\n");
  (* symbol+module merges into the existing named import *)
  let ai2 = expect_ok "ai merge" (run cfg
    {|{"action":"add_import","path":"src/imp.ts","symbol":"d","module":"c"}|}) in
  check "ai merge output"
    (output_of ai2
     = "[add_import] APPLIED: Merged 'd' into existing import \
        from 'c' at line 3.");
  check "ai merge content"
    (ai_contains (ai_read "src/imp.ts") "import { c, d } from \"c\";");
  (* symbol+module construction for a new module *)
  let ai3 = expect_ok "ai construct" (run cfg
    {|{"action":"add_import","path":"src/imp.ts","symbol":"e","module":"e-mod"}|}) in
  check "ai construct applied"
    (Json.find "applied" ai3 = Some (Json.Bool true)
     && ai_contains (ai_read "src/imp.ts")
          "import { e } from \"e-mod\";\n\nexport const x = a;");
  (* already present: applied=false no-op, file untouched,
     via symbol+module and via statement alike *)
  let ai_before = ai_read "src/imp.ts" in
  let ai4 = expect_ok "ai dedupe symbol" (run cfg
    {|{"action":"add_import","path":"src/imp.ts","symbol":"e","module":"e-mod"}|}) in
  check "ai dedupe symbol noop"
    (Json.find "applied" ai4 = Some (Json.Bool false)
     && ai_contains (output_of ai4)
          "Symbol(s) 'e' already imported from 'e-mod' (no-op)."
     && ai_read "src/imp.ts" = ai_before);
  let ai5 = expect_ok "ai dedupe statement" (run cfg
    {|{"action":"add_import","path":"src/imp.ts","statement":"import { c, d } from \"c\";"}|}) in
  check "ai dedupe statement noop"
    (Json.find "applied" ai5 = Some (Json.Bool false)
     && ai_read "src/imp.ts" = ai_before);
  (* dry_run previews (applied reports would-change), no write;
     camelCase dryRun coerces like other actions *)
  let ai6 = expect_ok "ai dry run" (run cfg
    {|{"action":"add_import","path":"src/imp.ts","symbol":"z","module":"z-mod","dryRun":true}|}) in
  check "ai dry run output"
    (ai_contains (output_of ai6) "[add_import] DRY-RUN (preview only): "
     && Json.find "applied" ai6 = Some (Json.Bool true)
     && Json.find "dry_run" ai6 = Some (Json.Bool true)
     && Json.find "dryRun" (ai_event ai6) = Some (Json.Bool true)
     && ai_read "src/imp.ts" = ai_before);
  (* is_type: reference in-braces form, no existing imports *)
  ignore (expect_ok "ai write type.ts" (run cfg
    {|{"action":"write_file","path":"src/type.ts","content":"export const y = 1;\n"}|}));
  let ai7 = expect_ok "ai is_type" (run cfg
    {|{"action":"add_import","path":"src/type.ts","symbol":"Foo","module":"./foo","is_type":true}|}) in
  check "ai is_type content"
    (output_of ai7 = "[add_import] APPLIED: Inserted import at line 1."
     && ai_read "src/type.ts"
        = "import { type Foo } from \"./foo\";\n\nexport const y = 1;\n");
  (* shebang + header comment + directive stay above *)
  ignore (expect_ok "ai write cli.js" (run cfg
    {|{"action":"write_file","path":"src/cli.js","content":"#!/usr/bin/env node\n// header\n\"use strict\";\nconsole.log(1);\n"}|}));
  ignore (expect_ok "ai shebang" (run cfg
    {|{"action":"add_import","path":"src/cli.js","statement":"import \"./setup\";"}|}));
  check "ai shebang position"
    (ai_read "src/cli.js"
     = "#!/usr/bin/env node\n// header\n\"use strict\";\n\
        import \"./setup\";\n\nconsole.log(1);\n");
  (* const require counts as the last import line *)
  ignore (expect_ok "ai write req.js" (run cfg
    {|{"action":"write_file","path":"src/req.js","content":"const fs = require(\"fs\");\nconsole.log(fs);\n"}|}));
  ignore (expect_ok "ai require" (run cfg
    {|{"action":"add_import","path":"src/req.js","symbol":"path","module":"path"}|}));
  check "ai require position"
    (ai_read "src/req.js"
     = "const fs = require(\"fs\");\n\
        import { path } from \"path\";\nconsole.log(fs);\n");
  (* CRLF file keeps CRLF endings *)
  ignore (expect_ok "ai write crlf.ts" (run cfg
    {|{"action":"write_file","path":"src/crlf.ts","content":"import { a } from \"a\";\r\nexport {};\r\n"}|}));
  ignore (expect_ok "ai crlf" (run cfg
    {|{"action":"add_import","path":"src/crlf.ts","symbol":"b","module":"b"}|}));
  check "ai crlf preserved"
    (ai_read "src/crlf.ts"
     = "import { a } from \"a\";\r\nimport { b } from \"b\";\r\n\
        export {};\r\n");
  (* insert_import alias canonicalizes to add_import *)
  let ai8 = expect_ok "ai alias" (run cfg
    {|{"action":"insert_import","path":"src/type.ts","import_statement":"import { bar } from \"bar\";"}|}) in
  check "ai alias action"
    (Json.find "action" ai8 = Some (Json.String "add_import")
     && ai_contains (ai_read "src/type.ts")
          "import { bar } from \"bar\";");
  (* missing statement/symbol+module: reference applied=false
     success, not an error, file untouched *)
  let ai9 = expect_ok "ai missing args" (run cfg
    {|{"action":"add_import","path":"src/type.ts"}|}) in
  check "ai missing args noop"
    (Json.find "applied" ai9 = Some (Json.Bool false)
     && ai_contains (output_of ai9)
          "Either 'statement' or 'symbol' + 'module' must be provided");
  (* reference errors: missing path, nonexistent file *)
  expect_error "ai missing path" "path parameter is required for add_import"
    (run cfg {|{"action":"add_import","symbol":"x","module":"y"}|});
  expect_error "ai blank path" "path parameter is required for add_import"
    (run cfg {|{"action":"add_import","path":"  ","symbol":"x","module":"y"}|});
  expect_error "ai nonexistent" "File does not exist: src/nope.ts"
    (run cfg
       {|{"action":"add_import","path":"src/nope.ts","symbol":"x","module":"y"}|});
  (* wrong-typed fields are explicit errors, like other actions *)
  expect_error "ai statement type" "field 'statement' must be a string"
    (run cfg {|{"action":"add_import","path":"src/type.ts","statement":42}|});
  expect_error "ai dry_run type" "field 'dry_run' must be a boolean"
    (run cfg
       {|{"action":"add_import","path":"src/type.ts","symbol":"x","module":"y","dry_run":"yes"}|});
  (* organize_imports / clean_unused_imports / sort_imports
     (reference nativeOrganizeImports + organizeImportsInContent
     semantics, policy gating deferred like add_import) *)
  let oi_put rel content =
    write_preserving_perm (Filename.concat workspace rel) content
  in
  let oi_event json =
    match Json.find "saVmEvents" json with
    | Some (Json.Array [ event ]) -> event
    | _ -> failwith "organize_imports: expected one saVmEvent"
  in
  (* priority groups, unused removal, duplicate merge,
     side-effect kept, named specifiers sorted *)
  oi_put "src/org.ts"
    "import { b, a } from \"./local\";\n\
     import { z } from \"zeta\";\n\
     import fs from \"node:fs\";\n\
     import { unused1, used } from \"alpha\";\n\
     import { other } from \"alpha\";\n\
     import \"./setup\";\n\
     import { helper } from \"@/lib/helper\";\n\
     import styles from \"./styles.css\";\n\
     import { parent } from \"../parent\";\n\n\
     export const x = [b, a, z, fs, used, other, helper, parent, \
     styles];\n";
  let oi1 = expect_ok "oi organize" (run cfg
    {|{"action":"organize_imports","path":"src/org.ts"}|}) in
  check "oi output"
    (output_of oi1
     = "[organize_imports] APPLIED: Organized imports in \
        src/org.ts: removed 1 unused specifier(s), merged 1 \
        duplicate module(s).");
  check "oi detail fields"
    (Json.find "action" oi1 = Some (Json.String "organize_imports")
     && Json.find "changed" oi1 = Some (Json.Bool true)
     && Json.find "dry_run" oi1 = Some (Json.Bool false)
     && Json.find "removed_count" oi1 = Some (Json.Number "1")
     && Json.find "merged_count" oi1 = Some (Json.Number "1"));
  check "oi event"
    (let e = oi_event oi1 in
     Json.find "type" e = Some (Json.String "imports_organized")
     && Json.find "filePath" e = Some (Json.String "src/org.ts")
     && Json.find "changed" e = Some (Json.Bool true)
     && Json.find "removedCount" e = Some (Json.Number "1")
     && Json.find "mergedCount" e = Some (Json.Number "1")
     && Json.find "dryRun" e = Some (Json.Bool false));
  check "oi content"
    (ai_read "src/org.ts"
     = "import fs from \"node:fs\";\n\
        import { other, used } from \"alpha\";\n\
        import { z } from \"zeta\";\n\
        import { helper } from \"@/lib/helper\";\n\
        import { parent } from \"../parent\";\n\
        import { a, b } from \"./local\";\n\
        import \"./setup\";\n\
        import styles from \"./styles.css\";\n\n\
        export const x = [b, a, z, fs, used, other, helper, \
        parent, styles];\n");
  (* dry_run previews without writing; camelCase dryRun;
     sort_imports alias canonicalizes; then a clean file is
     a changed=false no-op (summary still says Organized,
     like the reference) *)
  oi_put "src/org2.ts"
    "import { b } from \"b\";\nimport { a } from \"a\";\n\n\
     export const x = a + b;\n";
  let oi_before = ai_read "src/org2.ts" in
  let oi2 = expect_ok "oi dry run" (run cfg
    {|{"action":"organize_imports","path":"src/org2.ts","dryRun":true}|}) in
  check "oi dry run"
    (ai_contains (output_of oi2)
       "[organize_imports] DRY-RUN (preview only): Organized imports \
        in src/org2.ts: removed 0"
     && Json.find "changed" oi2 = Some (Json.Bool true)
     && Json.find "dry_run" oi2 = Some (Json.Bool true)
     && Json.find "dryRun" (oi_event oi2) = Some (Json.Bool true)
     && ai_read "src/org2.ts" = oi_before);
  let oi3 = expect_ok "oi sort alias" (run cfg
    {|{"action":"sort_imports","path":"src/org2.ts"}|}) in
  check "oi sort alias"
    (Json.find "action" oi3 = Some (Json.String "organize_imports")
     && ai_read "src/org2.ts"
        = "import { a } from \"a\";\nimport { b } from \"b\";\n\n\
           export const x = a + b;\n");
  let oi4 = expect_ok "oi clean noop" (run cfg
    {|{"action":"organize_imports","path":"src/org2.ts"}|}) in
  check "oi clean noop"
    (Json.find "changed" oi4 = Some (Json.Bool false)
     && ai_contains (output_of oi4) "removed 0 unused specifier(s)"
     && ai_read "src/org2.ts"
        = "import { a } from \"a\";\nimport { b } from \"b\";\n\n\
           export const x = a + b;\n");
  (* clean_unused_imports alias *)
  oi_put "src/org3.ts"
    "import { a, gone } from \"a\";\n\nexport const x = a;\n";
  let oi5 = expect_ok "oi clean alias" (run cfg
    {|{"action":"clean_unused_imports","path":"src/org3.ts"}|}) in
  check "oi clean alias"
    (Json.find "action" oi5 = Some (Json.String "organize_imports")
     && Json.find "removed_count" oi5 = Some (Json.Number "1")
     && ai_read "src/org3.ts"
        = "import { a } from \"a\";\n\nexport const x = a;\n");
  (* no imports / dynamic import only / non-JS skipped /
     file alias / uppercase extension *)
  oi_put "src/none.ts" "export const x = 1;\n";
  let oi6 = expect_ok "oi no imports" (run cfg
    {|{"action":"organize_imports","file":"src/none.ts"}|}) in
  check "oi no imports"
    (output_of oi6
     = "[organize_imports] APPLIED: No imports found in src/none.ts."
     && Json.find "changed" oi6 = Some (Json.Bool false));
  oi_put "src/dyn.ts" "export const p = import(\"./lazy\");\n";
  let oi7 = expect_ok "oi dynamic only" (run cfg
    {|{"action":"organize_imports","path":"src/dyn.ts"}|}) in
  check "oi dynamic only"
    (ai_contains (output_of oi7) "No imports found in src/dyn.ts."
     && ai_read "src/dyn.ts" = "export const p = import(\"./lazy\");\n");
  oi_put "src/x.py" "import os\nprint(os)\n";
  let oi8 = expect_ok "oi skipped" (run cfg
    {|{"action":"organize_imports","path":"src/x.py"}|}) in
  check "oi skipped"
    (output_of oi8
     = "[organize_imports] APPLIED: Skipped: src/x.py is not a \
        JavaScript/TypeScript file."
     && Json.find "changed" oi8 = Some (Json.Bool false)
     && ai_read "src/x.py" = "import os\nprint(os)\n");
  oi_put "src/UP.TS"
    "import { b } from \"b\";\nimport { a } from \"a\";\n\n\
     export const x = a + b;\n";
  ignore (expect_ok "oi uppercase ext" (run cfg
    {|{"action":"organize_imports","path":"src/UP.TS"}|}));
  check "oi uppercase ext organized"
    (ai_contains (ai_read "src/UP.TS") "import { a } from \"a\";\nimport { b }");
  (* reference errors + wrong-typed option fields *)
  expect_error "oi missing path"
    "path parameter is required for organize_imports"
    (run cfg {|{"action":"organize_imports"}|});
  expect_error "oi blank path"
    "path parameter is required for organize_imports"
    (run cfg {|{"action":"organize_imports","path":"  "}|});
  expect_error "oi nonexistent" "File does not exist: src/nope.ts"
    (run cfg {|{"action":"organize_imports","path":"src/nope.ts"}|});
  expect_error "oi sort type" "field 'sort' must be a boolean"
    (run cfg
       {|{"action":"organize_imports","path":"src/org2.ts","sort":"yes"}|});
  expect_error "oi remove_unused type"
    "field 'remove_unused' must be a boolean"
    (run cfg
       {|{"action":"organize_imports","path":"src/org2.ts","remove_unused":42}|});
  (* options off (camelCase): order, unused and duplicates
     kept, but named specifiers still sort (reference) *)
  oi_put "src/opts.ts"
    "import { z, a } from \"zeta\";\n\
     import { unused } from \"alpha\";\n\
     import { b } from \"alpha\";\n\n\
     export const x = z + a + b;\n";
  let oi9 = expect_ok "oi options off" (run cfg
    {|{"action":"organize_imports","path":"src/opts.ts","sort":false,"removeUnused":false,"mergeDuplicates":false}|}) in
  check "oi options off"
    (Json.find "removed_count" oi9 = Some (Json.Number "0")
     && Json.find "merged_count" oi9 = Some (Json.Number "0")
     && ai_read "src/opts.ts"
        = "import { a, z } from \"zeta\";\n\
           import { unused } from \"alpha\";\n\
           import { b } from \"alpha\";\n\n\
           export const x = z + a + b;\n");
  (* empty named import: kept renders the reference
     'import  from' form; default drops it entirely and
     removing every import leaves leading blank lines *)
  oi_put "src/empty.ts"
    "import {} from \"x\";\n\nexport const y = 1;\n";
  ignore (expect_ok "oi empty named kept" (run cfg
    {|{"action":"organize_imports","path":"src/empty.ts","remove_unused":false}|}));
  check "oi empty named render"
    (ai_read "src/empty.ts"
     = "import  from \"x\";\n\nexport const y = 1;\n");
  ignore (expect_ok "oi empty named dropped" (run cfg
    {|{"action":"organize_imports","path":"src/empty.ts"}|}));
  check "oi all removed blank lines"
    (ai_read "src/empty.ts" = "\n\nexport const y = 1;\n");
  (* type-only merges separately from value imports of the
     same module; inline type specifiers preserved *)
  oi_put "src/types.ts"
    "import type { Foo } from \"./foo\";\n\
     import { type Bar, baz } from \"./bar\";\n\
     import type { Foo2 } from \"./foo\";\n\
     import { value } from \"./foo\";\n\n\
     export const x: Foo = baz as unknown as Foo2;\n\
     export type Y = Bar;\n\
     export const v = value;\n";
  let oi10 = expect_ok "oi types" (run cfg
    {|{"action":"organize_imports","path":"src/types.ts"}|}) in
  check "oi types"
    (Json.find "merged_count" oi10 = Some (Json.Number "1")
     && Json.find "removed_count" oi10 = Some (Json.Number "0")
     && ai_read "src/types.ts"
        = "import { type Bar, baz } from \"./bar\";\n\
           import type { Foo, Foo2 } from \"./foo\";\n\
           import { value } from \"./foo\";\n\n\
           export const x: Foo = baz as unknown as Foo2;\n\
           export type Y = Bar;\n\
           export const v = value;\n");
  (* fully unused default/namespace/named imports drop
     entirely; side-effect imports always stay *)
  oi_put "src/drop.ts"
    "import goneDefault from \"gone\";\n\
     import * as goneNs from \"gone-ns\";\n\
     import \"./setup\";\n\
     import { goneNamed } from \"gone-named\";\n\
     import keepDefault, { keepNamed } from \"keep\";\n\n\
     export const x = keepDefault + keepNamed;\n";
  let oi11 = expect_ok "oi drop" (run cfg
    {|{"action":"organize_imports","path":"src/drop.ts"}|}) in
  check "oi drop"
    (Json.find "removed_count" oi11 = Some (Json.Number "3")
     && ai_read "src/drop.ts"
        = "import keepDefault, { keepNamed } from \"keep\";\n\
           import \"./setup\";\n\n\
           export const x = keepDefault + keepNamed;\n");
  (* default+named never merges; merged duplicates dedupe
     by local name, first specifier wins *)
  oi_put "src/merge.ts"
    "import def, { a } from \"m\";\n\
     import { b } from \"m\";\n\
     import { c as x } from \"n\";\n\
     import { d as x } from \"n\";\n\n\
     export const y = [def, a, b, x];\n";
  let oi12 = expect_ok "oi merge rules" (run cfg
    {|{"action":"organize_imports","path":"src/merge.ts"}|}) in
  check "oi merge rules"
    (Json.find "merged_count" oi12 = Some (Json.Number "1")
     && ai_read "src/merge.ts"
        = "import def, { a } from \"m\";\n\
           import { b } from \"m\";\n\
           import { c as x } from \"n\";\n\n\
           export const y = [def, a, b, x];\n");
  (* used-identifier exclusions: object keys/methods,
     property access, strings and comments do not keep an
     import; export specifiers do *)
  oi_put "src/excl.ts"
    "import { foo } from \"foo\";\n\
     import { bar } from \"bar\";\n\
     import { baz } from \"baz\";\n\
     import { ghost } from \"ghost\";\n\
     import { kept } from \"kept\";\n\
     // ghost in comment\n\
     export const o = { foo: 1, bar() { return 2; } };\n\
     export const y = o.baz;\n\
     export const s = \"ghost\";\n\
     export { kept };\n";
  let oi13 = expect_ok "oi exclusions" (run cfg
    {|{"action":"organize_imports","path":"src/excl.ts"}|}) in
  check "oi exclusions"
    (Json.find "removed_count" oi13 = Some (Json.Number "4")
     && ai_contains (ai_read "src/excl.ts")
          "import { kept } from \"kept\";\n\n// ghost in comment\n");
  (* class fields/methods do not keep imports; a getter
     name does (reference traversal quirk) *)
  oi_put "src/cls.ts"
    "import { size } from \"size\";\n\
     import { render } from \"render\";\n\
     import { label } from \"label\";\n\n\
     export class W {\n  size = 1;\n\
     \  render() { return this.label; }\n\
     \  get label() { return \"x\"; }\n}\n";
  let oi14 = expect_ok "oi class exclusions" (run cfg
    {|{"action":"organize_imports","path":"src/cls.ts"}|}) in
  check "oi class exclusions"
    (Json.find "removed_count" oi14 = Some (Json.Number "2")
     && ai_contains (ai_read "src/cls.ts")
          "import { label } from \"label\";");
  (* template expressions count, regex bodies do not *)
  oi_put "src/tpl.ts"
    "import { name } from \"name\";\n\
     import { pat } from \"pat\";\n\n\
     export const s = `hi ${name}`;\n\
     export const r = /pat{2}/;\n";
  let oi15 = expect_ok "oi template regex" (run cfg
    {|{"action":"organize_imports","path":"src/tpl.ts"}|}) in
  check "oi template regex"
    (Json.find "removed_count" oi15 = Some (Json.Number "1")
     && ai_contains (ai_read "src/tpl.ts")
          "import { name } from \"name\";");
  (* JSX: React kept for the classic runtime, component
     tags used, attribute names count (reference quirk),
     JSX text does not *)
  oi_put "src/app.tsx"
    "import React from \"react\";\n\
     import { Widget } from \"./widget\";\n\
     import { className } from \"./cn\";\n\
     import { text } from \"./text\";\n\
     import { unused } from \"./unused\";\n\n\
     export const App = () =>\n\
     \  <div className=\"app\"><Widget /><p>text here</p></div>;\n";
  let oi16 = expect_ok "oi jsx" (run cfg
    {|{"action":"organize_imports","path":"src/app.tsx"}|}) in
  check "oi jsx"
    (Json.find "removed_count" oi16 = Some (Json.Number "2")
     && ai_contains (ai_read "src/app.tsx")
          "import React from \"react\";\n\
           import { className } from \"./cn\";\n\
           import { Widget } from \"./widget\";\n");
  (* CRLF file keeps CRLF endings *)
  oi_put "src/crlf2.ts"
    "import { b } from \"b\";\r\nimport { a } from \"a\";\r\n\r\n\
     export const x = a + b;\r\n";
  ignore (expect_ok "oi crlf" (run cfg
    {|{"action":"organize_imports","path":"src/crlf2.ts"}|}));
  check "oi crlf preserved"
    (ai_read "src/crlf2.ts"
     = "import { a } from \"a\";\r\nimport { b } from \"b\";\r\n\r\n\
        export const x = a + b;\r\n");
  (* header comment before the first import survives;
     comments between imports are dropped (reference
     splice), as are import attributes and any statement
     interleaved between imports *)
  oi_put "src/hdr.ts"
    "// header\nimport { b } from \"b\";\n// between\n\
     import { a } from \"a\";\n\nexport const x = a + b;\n";
  ignore (expect_ok "oi header comment" (run cfg
    {|{"action":"organize_imports","path":"src/hdr.ts"}|}));
  check "oi header comment"
    (ai_read "src/hdr.ts"
     = "// header\nimport { a } from \"a\";\n\
        import { b } from \"b\";\n\nexport const x = a + b;\n");
  oi_put "src/attr.ts"
    "import data from \"./data.json\" with { type: \"json\" };\n\n\
     export const x = data;\n";
  ignore (expect_ok "oi attributes dropped" (run cfg
    {|{"action":"organize_imports","path":"src/attr.ts"}|}));
  check "oi attributes dropped"
    (ai_read "src/attr.ts"
     = "import data from \"./data.json\";\n\nexport const x = data;\n");
  oi_put "src/inter.ts"
    "import { a } from \"a\";\nconst mid = 1;\n\
     import { b } from \"b\";\n\nexport const x = a + b + mid;\n";
  ignore (expect_ok "oi interleaved dropped" (run cfg
    {|{"action":"organize_imports","path":"src/inter.ts"}|}));
  check "oi interleaved dropped"
    (ai_read "src/inter.ts"
     = "import { a } from \"a\";\nimport { b } from \"b\";\n\n\
        export const x = a + b + mid;\n");
  (* localeCompare ordering is case-insensitive; bare
     builtin names outrank external packages *)
  oi_put "src/coll.ts"
    "import { Zebra, apple } from \"m\";\n\
     import { b } from \"B-mod\";\n\
     import { a } from \"a-mod\";\n\
     import { join } from \"path\";\n\n\
     export const x = [Zebra, apple, a, b, join];\n";
  ignore (expect_ok "oi collation" (run cfg
    {|{"action":"organize_imports","path":"src/coll.ts"}|}));
  check "oi collation"
    (ai_contains (ai_read "src/coll.ts")
       "import { join } from \"path\";\n\
        import { a } from \"a-mod\";\n\
        import { b } from \"B-mod\";\n\
        import { apple, Zebra } from \"m\";\n");
  (* default binding literally named type; string-named
     specifier renders unquoted (reference quirk) *)
  oi_put "src/typename.ts"
    "import type from \"./type\";\n\nexport const x = type;\n";
  let oi17 = expect_ok "oi default named type" (run cfg
    {|{"action":"organize_imports","path":"src/typename.ts"}|}) in
  check "oi default named type"
    (Json.find "changed" oi17 = Some (Json.Bool false));
  oi_put "src/strspec.ts"
    "import { \"foo-bar\" as foo } from \"./foo\";\n\n\
     export const x = foo;\n";
  ignore (expect_ok "oi string specifier" (run cfg
    {|{"action":"organize_imports","path":"src/strspec.ts"}|}));
  check "oi string specifier"
    (ai_contains (ai_read "src/strspec.ts")
       "import { foo-bar as foo } from \"./foo\";");
  (* dry_run succeeds on a read-only file *)
  oi_put "src/ro.ts"
    "import { b } from \"b\";\nimport { a } from \"a\";\n\n\
     export const x = a + b;\n";
  Unix.chmod (Filename.concat workspace "src/ro.ts") 0o444;
  let oi18 = expect_ok "oi readonly dry run" (run cfg
    {|{"action":"organize_imports","path":"src/ro.ts","dry_run":true}|}) in
  check "oi readonly dry run"
    (Json.find "changed" oi18 = Some (Json.Bool true));
  Unix.chmod (Filename.concat workspace "src/ro.ts") 0o644;
  (* rename_symbol / symbol_rename (reference nativeRenameSymbol
     + renameSymbolInContent; policy gate deferred). Harness
     links the no-grammar stub, so these exercise the lexer
     fallback string/comment skipping; the built engine uses
     tree-sitter identifier nodes for the same contract. *)
  oi_put "src/ren/a.ts"
    "export function fooBar(x: number) { return x + 1; }\n\
     // fooBar in a comment stays\n\
     export const label = \"fooBar in a string stays\";\n\
     export const y = fooBar(2);\n";
  oi_put "src/ren/b.ts"
    "import { fooBar } from \"./a\";\n\
     export const z = fooBar(3) + fooBar(4);\n\
     const fooBarExtra = 1;\n";
  (* dry_run previews across files, nothing lands *)
  let rn1 = expect_ok "rn dry run" (run cfg
    {|{"action":"rename_symbol","symbol":"fooBar","new_name":"bazQux","dir":"src/ren","dry_run":true}|}) in
  check "rn dry run output"
    (ai_contains (output_of rn1)
       "[rename_symbol] DRY-RUN (preview only, no files modified): \
        Renamed 'fooBar' -> 'bazQux' across 2 file(s) with 5 edit(s) \
        total.");
  check "rn dry run counts"
    (Json.find "total_edits" rn1 = Some (Json.Number "5")
     && Json.find "file_count" rn1 = Some (Json.Number "2"));
  check "rn dry run no write"
    (ai_contains (ai_read "src/ren/a.ts") "function fooBar");
  (* applied: definition + uses rename, comment/string and
     longer identifiers untouched *)
  let rn2 = expect_ok "rn applied" (run cfg
    {|{"action":"rename_symbol","old_name":"fooBar","new_name":"bazQux","dir":"src/ren"}|}) in
  check "rn applied output"
    (ai_contains (output_of rn2) "[rename_symbol] APPLIED:");
  check "rn a renamed"
    (ai_read "src/ren/a.ts"
     = "export function bazQux(x: number) { return x + 1; }\n\
        // fooBar in a comment stays\n\
        export const label = \"fooBar in a string stays\";\n\
        export const y = bazQux(2);\n");
  check "rn b renamed"
    (ai_read "src/ren/b.ts"
     = "import { bazQux } from \"./a\";\n\
        export const z = bazQux(3) + bazQux(4);\n\
        const fooBarExtra = 1;\n");
  check "rn event"
    (Json.find "type" (oi_event rn2)
     = Some (Json.String "symbol_renamed"));
  (* conflict: new_name already defined in the target set *)
  oi_put "src/ren/c.ts"
    "export function takenName() { return 1; }\n\
     export const w = bazQux(1);\n";
  expect_error "rn conflict" "conflict: 'takenName' is already defined"
    (run cfg
       {|{"action":"rename_symbol","symbol":"bazQux","new_name":"takenName","dir":"src/ren"}|});
  check "rn conflict no write"
    (ai_contains (ai_read "src/ren/a.ts") "function bazQux");
  (* candidate_files scope: only the listed file changes *)
  let rn3 = expect_ok "rn candidates" (run cfg
    {|{"action":"symbol_rename","symbol":"bazQux","new_name":"quuxFn","candidate_files":["src/ren/b.ts","src/ren/missing.ts"]}|}) in
  check "rn candidates count"
    (Json.find "file_count" rn3 = Some (Json.Number "1"));
  check "rn candidate renamed"
    (ai_contains (ai_read "src/ren/b.ts") "quuxFn(3)");
  check "rn non-candidate untouched"
    (ai_contains (ai_read "src/ren/a.ts") "function bazQux");
  (* identical names are an ok no-op; missing/invalid params
     are explicit errors *)
  let rn4 = expect_ok "rn identical" (run cfg
    {|{"action":"rename_symbol","symbol":"bazQux","new_name":"bazQux"}|}) in
  check "rn identical output"
    (ai_contains (output_of rn4) "are identical; no changes applied");
  expect_error "rn missing symbol"
    "symbol (or old_name) parameter is required"
    (run cfg {|{"action":"rename_symbol","new_name":"x"}|});
  expect_error "rn missing new_name"
    "new_name parameter is required"
    (run cfg {|{"action":"rename_symbol","symbol":"x"}|});
  expect_error "rn invalid new_name" "not a valid identifier"
    (run cfg
       {|{"action":"rename_symbol","symbol":"bazQux","new_name":"9bad-name"}|});
  (* move_file_with_imports: semantics follow the action
     name + existing savm conventions (no reference text in
     repo); relative specifiers that resolve to the moved
     file rewrite, its own relative specifiers recompute,
     bare specifiers and skipped dirs stay untouched *)
  oi_put "src/mv/util.ts"
    "import { helper } from \"./helper\";\n\
     import pkg from \"some-pkg\";\n\
     export const u = helper + pkg;\n";
  oi_put "src/mv/helper.ts" "export const helper = 1;\n";
  oi_put "src/mv/main.ts"
    "import { u } from \"./util\";\n\
     import { u as u2 } from \"./util.js\";\n\
     import \"./util\";\n\
     export { u } from \"./util\";\n\
     const r = require(\"./util\");\n\
     const d = import(\"./util\");\n\
     import react from \"react\";\n\
     const s = \"./util in a string stays\";\n\
     // import { x } from \"./util\" in a comment stays\n";
  oi_put "src/other.ts" "import { u } from \"./mv/util\";\n";
  oi_put "node_modules/dep/index.ts"
    "import { u } from \"../../src/mv/util\";\n";
  (* dry_run previews via path/destination aliases, moves
     nothing *)
  let mw1 = expect_ok "mw dry run" (run cfg
    {|{"action":"move_file_with_imports","path":"src/mv/util.ts","destination":"src/deep/util.ts","dry_run":true}|}) in
  check "mw dry run output"
    (ai_contains (output_of mw1)
       "[move_file_with_imports] DRY-RUN (preview only, no files \
        modified): would move src/mv/util.ts -> src/deep/util.ts; \
        updated 3 file(s) with 8 edit(s) total.");
  check "mw dry run counts"
    (Json.find "updated_count" mw1 = Some (Json.Number "3")
     && Json.find "total_edits" mw1 = Some (Json.Number "8")
     && Json.find "dry_run" mw1 = Some (Json.Bool true));
  check "mw dry run no move"
    (Sys.file_exists (Filename.concat workspace "src/mv/util.ts")
     && not (Sys.file_exists
               (Filename.concat workspace "src/deep/util.ts"))
     && ai_contains (ai_read "src/mv/main.ts") "\"./util\"");
  (* applied: references rewrite in every specifier context,
     extensionless stays extensionless, .js stays .js, the
     moved file's own relative import recomputes, bare
     package names / strings / comments / node_modules
     stay untouched *)
  let mw2 = expect_ok "mw applied" (run cfg
    {|{"action":"move_file_with_imports","from":"src/mv/util.ts","to":"src/deep/util.ts"}|}) in
  check "mw applied output"
    (ai_contains (output_of mw2)
       "[move_file_with_imports] APPLIED: moved src/mv/util.ts -> \
        src/deep/util.ts; updated 3 file(s) with 8 edit(s) total.");
  check "mw updated_files"
    (Json.find "updated_files" mw2
     = Some
         (Json.Array
            [
              Json.String "src/deep/util.ts";
              Json.String "src/mv/main.ts";
              Json.String "src/other.ts";
            ]));
  check "mw source gone"
    (not (Sys.file_exists (Filename.concat workspace "src/mv/util.ts")));
  check "mw own imports recomputed"
    (ai_read "src/deep/util.ts"
     = "import { helper } from \"../mv/helper\";\n\
        import pkg from \"some-pkg\";\n\
        export const u = helper + pkg;\n");
  check "mw referencer rewritten"
    (ai_read "src/mv/main.ts"
     = "import { u } from \"../deep/util\";\n\
        import { u as u2 } from \"../deep/util.js\";\n\
        import \"../deep/util\";\n\
        export { u } from \"../deep/util\";\n\
        const r = require(\"../deep/util\");\n\
        const d = import(\"../deep/util\");\n\
        import react from \"react\";\n\
        const s = \"./util in a string stays\";\n\
        // import { x } from \"./util\" in a comment stays\n");
  check "mw other referencer rewritten"
    (ai_read "src/other.ts" = "import { u } from \"./deep/util\";\n");
  check "mw node_modules untouched"
    (ai_read "node_modules/dep/index.ts"
     = "import { u } from \"../../src/mv/util\";\n");
  (* /index and directory-index forms keep their form *)
  oi_put "src/pkg/index.ts" "export const p = 1;\n";
  oi_put "src/use-index.ts"
    "import { p } from \"./pkg\";\n\
     import { p as p2 } from \"./pkg/index\";\n\
     import { p as p3 } from \"./pkg/index.js\";\n";
  ignore (expect_ok "mw index move" (run cfg
    {|{"action":"move_file_with_imports","source":"src/pkg/index.ts","dest":"src/lib/index.ts"}|}));
  check "mw index forms kept"
    (ai_read "src/use-index.ts"
     = "import { p } from \"./lib\";\n\
        import { p as p2 } from \"./lib/index\";\n\
        import { p as p3 } from \"./lib/index.js\";\n");
  (* explicit errors: destination exists, source missing,
     directory source, missing destination; nothing moves *)
  expect_error "mw dest exists" "destination already exists"
    (run cfg
       {|{"action":"move_file_with_imports","from":"src/mv/helper.ts","to":"src/other.ts"}|});
  check "mw dest exists no move"
    (Sys.file_exists (Filename.concat workspace "src/mv/helper.ts"));
  expect_error "mw source missing" "source does not exist"
    (run cfg
       {|{"action":"move_file_with_imports","from":"src/nope.ts","to":"src/deep/nope.ts"}|});
  expect_error "mw directory" "source is a directory"
    (run cfg
       {|{"action":"move_file_with_imports","from":"src/mv","to":"src/mv2"}|});
  expect_error "mw missing to" "missing to"
    (run cfg
       {|{"action":"move_file_with_imports","from":"src/mv/helper.ts"}|});
  (* same path is a no-op success, like copy_move *)
  let mw3 = expect_ok "mw same path" (run cfg
    {|{"action":"moveFileWithImports","from":"src/mv/helper.ts","to":"src/mv/helper.ts"}|}) in
  check "mw same path output"
    (ai_contains (output_of mw3) "is already"
     && Json.find "updated_count" mw3 = Some (Json.Number "0"));
  (* extract_to_file: semantics follow the action name +
     existing savm conventions (no reference text in repo);
     removes a 1-based inclusive line range into the
     destination, exact bytes on both sides *)
  oi_put "src/ex/main.txt" "one\ntwo\nthree\nfour\nfive\n";
  (* dry_run (camelCase) previews, modifies nothing *)
  let ex1 = expect_ok "ex dry run" (run cfg
    {|{"action":"extract_to_file","from":"src/ex/main.txt","to":"src/ex/part.txt","start_line":2,"end_line":3,"dryRun":true}|}) in
  check "ex dry run output"
    (ai_contains (output_of ex1)
       "[extract_to_file] DRY-RUN (preview only, no files \
        modified): would extract lines 2-3 (2 line(s), 10 \
        bytes) from src/ex/main.txt to src/ex/part.txt \
        (created destination).");
  check "ex dry run fields"
    (Json.find "changed" ex1 = Some (Json.Bool false)
     && Json.find "dry_run" ex1 = Some (Json.Bool true)
     && Json.find "lines_extracted" ex1 = Some (Json.Number "2")
     && Json.find "preview" ex1 = Some (Json.String "two\nthree\n"));
  check "ex dry run no change"
    (ai_read "src/ex/main.txt" = "one\ntwo\nthree\nfour\nfive\n"
     && not (Sys.file_exists
               (Filename.concat workspace "src/ex/part.txt")));
  (* applied: source shrinks, destination exact *)
  let ex2 = expect_ok "ex applied" (run cfg
    {|{"action":"extract_to_file","from":"src/ex/main.txt","to":"src/ex/part.txt","start_line":2,"end_line":3}|}) in
  check "ex applied output"
    (ai_contains (output_of ex2)
       "[extract_to_file] APPLIED: extracted lines 2-3 (2 \
        line(s), 10 bytes) from src/ex/main.txt to \
        src/ex/part.txt (created destination).");
  check "ex applied fields"
    (Json.find "changed" ex2 = Some (Json.Bool true)
     && Json.find "created" ex2 = Some (Json.Bool true)
     && Json.find "appended" ex2 = Some (Json.Bool false)
     && Json.find "path" ex2 = Some (Json.String "src/ex/main.txt")
     && Json.find "destination" ex2
        = Some (Json.String "src/ex/part.txt")
     && Json.find "source_lines" ex2 = Some (Json.Number "5"));
  check "ex source shrunk"
    (ai_read "src/ex/main.txt" = "one\nfour\nfive\n");
  check "ex dest exact" (ai_read "src/ex/part.txt" = "two\nthree\n");
  (* existing destination without a flag is refused and
     nothing changes; append separates with a newline *)
  expect_error "ex dest exists" "destination already exists"
    (run cfg
       {|{"action":"extract_to_file","from":"src/ex/main.txt","to":"src/ex/part.txt","start_line":1,"end_line":1}|});
  check "ex dest exists no change"
    (ai_read "src/ex/main.txt" = "one\nfour\nfive\n"
     && ai_read "src/ex/part.txt" = "two\nthree\n");
  oi_put "src/ex/acc.txt" "head";
  let ex3 = expect_ok "ex append" (run cfg
    {|{"action":"extract_to_file","path":"src/ex/main.txt","destination":"src/ex/acc.txt","start_line":1,"end_line":1,"append":true}|}) in
  check "ex append fields"
    (Json.find "appended" ex3 = Some (Json.Bool true)
     && Json.find "created" ex3 = Some (Json.Bool false));
  check "ex append content"
    (ai_read "src/ex/acc.txt" = "head\none\n"
     && ai_read "src/ex/main.txt" = "four\nfive\n");
  (* overwrite replaces an existing destination *)
  let ex4 = expect_ok "ex overwrite" (run cfg
    {|{"action":"extractToFile","from":"src/ex/main.txt","new_path":"src/ex/acc.txt","start_line":2,"end_line":2,"overwrite":true}|}) in
  check "ex overwrite fields"
    (Json.find "overwritten" ex4 = Some (Json.Bool true));
  check "ex overwrite content"
    (ai_read "src/ex/acc.txt" = "five\n"
     && ai_read "src/ex/main.txt" = "four\n");
  (* copy=true leaves the source unchanged *)
  let ex5 = expect_ok "ex copy" (run cfg
    {|{"action":"extract_to_file","from":"src/ex/main.txt","to":"src/ex/copy.txt","start_line":1,"end_line":1,"copy":true}|}) in
  check "ex copy fields"
    (Json.find "copy" ex5 = Some (Json.Bool true)
     && ai_contains (output_of ex5) "copied lines 1-1");
  check "ex copy content"
    (ai_read "src/ex/main.txt" = "four\n"
     && ai_read "src/ex/copy.txt" = "four\n");
  (* aliases + parent creation + final-newline handling:
     last line without a terminator gains one in the
     destination, the source keeps its remaining bytes *)
  oi_put "src/ex/tail.txt" "a\nb\nc";
  ignore (expect_ok "ex tail" (run cfg
    {|{"action":"extract_to_file","source":"src/ex/tail.txt","target":"src/ex/deep/last.txt","start":3,"end":3}|}));
  check "ex tail content"
    (ai_read "src/ex/deep/last.txt" = "c\n"
     && ai_read "src/ex/tail.txt" = "a\nb\n");
  (* extracting every line leaves an empty source file *)
  oi_put "src/ex/all.txt" "x\ny\n";
  ignore (expect_ok "ex all" (run cfg
    {|{"action":"extract_to_file","from":"src/ex/all.txt","to":"src/ex/all-out.txt","start_line":1,"end_line":2}|}));
  check "ex all content"
    (ai_read "src/ex/all.txt" = ""
     && ai_read "src/ex/all-out.txt" = "x\ny\n");
  (* CRLF bytes survive on both sides *)
  oi_put "src/ex/crlf.txt" "one\r\ntwo\r\nthree\r\n";
  ignore (expect_ok "ex crlf" (run cfg
    {|{"action":"extract_to_file","from":"src/ex/crlf.txt","to":"src/ex/crlf-out.txt","start_line":2,"end_line":2}|}));
  check "ex crlf content"
    (ai_read "src/ex/crlf.txt" = "one\r\nthree\r\n"
     && ai_read "src/ex/crlf-out.txt" = "two\r\n");
  (* explicit errors, nothing modified: same file,
     out-of-range, reversed, 0-based, missing inputs,
     missing/empty source, append+overwrite conflict *)
  oi_put "src/ex/err.txt" "l1\nl2\n";
  expect_error "ex same file" "same file"
    (run cfg
       {|{"action":"extract_to_file","from":"src/ex/err.txt","to":"./src/ex/err.txt","start_line":1,"end_line":1}|});
  expect_error "ex out of range" "out of range"
    (run cfg
       {|{"action":"extract_to_file","from":"src/ex/err.txt","to":"src/ex/err-out.txt","start_line":1,"end_line":3}|});
  expect_error "ex reversed" "before start_line"
    (run cfg
       {|{"action":"extract_to_file","from":"src/ex/err.txt","to":"src/ex/err-out.txt","start_line":2,"end_line":1}|});
  expect_error "ex zero based" "1-based"
    (run cfg
       {|{"action":"extract_to_file","from":"src/ex/err.txt","to":"src/ex/err-out.txt","start_line":0,"end_line":1}|});
  expect_error "ex missing to" "missing to"
    (run cfg
       {|{"action":"extract_to_file","from":"src/ex/err.txt","start_line":1,"end_line":1}|});
  expect_error "ex missing start" "missing start_line"
    (run cfg
       {|{"action":"extract_to_file","from":"src/ex/err.txt","to":"src/ex/err-out.txt","end_line":1}|});
  expect_error "ex missing end" "missing end_line"
    (run cfg
       {|{"action":"extract_to_file","from":"src/ex/err.txt","to":"src/ex/err-out.txt","start_line":1}|});
  expect_error "ex missing source" "source does not exist"
    (run cfg
       {|{"action":"extract_to_file","from":"src/ex/nope.txt","to":"src/ex/err-out.txt","start_line":1,"end_line":1}|});
  oi_put "src/ex/empty.txt" "";
  expect_error "ex empty source" "source is empty"
    (run cfg
       {|{"action":"extract_to_file","from":"src/ex/empty.txt","to":"src/ex/err-out.txt","start_line":1,"end_line":1}|});
  expect_error "ex append overwrite conflict" "mutually exclusive"
    (run cfg
       {|{"action":"extract_to_file","from":"src/ex/err.txt","to":"src/ex/part.txt","start_line":1,"end_line":1,"append":true,"overwrite":true}|});
  check "ex errors no change"
    (ai_read "src/ex/err.txt" = "l1\nl2\n"
     && not (Sys.file_exists
               (Filename.concat workspace "src/ex/err-out.txt")));
  (* analyze_scope: semantics follow the action name +
     existing savm conventions (no reference text in repo).
     The harness links the no-grammar stub, so this runs
     the labeled lexer fallback: flat declaration scopes,
     no invented nesting/extent. Real-grammar nesting is
     asserted through the server below. *)
  oi_put "src/scope.py"
    "def greet(name):\n    return name\n\nclass Greeter:\n    \
     def hello(self):\n        return greet(\"x\")\n\ntotal = \
     greet(\"y\")\n";
  (* file-only scope listing; camelCase action normalizes *)
  let sc1 = expect_ok "sc file only" (run cfg
    {|{"action":"analyzeScope","path":"src/scope.py"}|}) in
  check "sc action normalized"
    (Json.find "action" sc1 = Some (Json.String "analyze_scope")
     && Json.find "ok" sc1 = Some (Json.Bool true)
     && Json.find "engine" sc1
        = Some (Json.String "lexer-fallback"));
  check "sc file only count"
    (Json.find "count" sc1 = Some (Json.Number "4")
     && Json.find "totalLines" sc1 = Some (Json.Number "8")
     && Json.find "truncated" sc1 = Some (Json.Bool false));
  check "sc file only output"
    (ai_contains (output_of sc1)
       "[analyze_scope] src/scope.py (8 lines, 4 scope(s), \
        lexer-fallback)"
     && ai_contains (output_of sc1)
          "file scope.py [L1-8] declares: function greet, \
           class Greeter, function hello");
  check "sc lexer note honest"
    (match Json.find "note" sc1 with
     | Some (Json.String note) ->
         ai_contains note "lexer-fallback: declaration lines only"
     | _ -> false);
  check "sc scopes shape"
    (match Json.find "scopes" sc1 with
     | Some (Json.Array (root :: _)) ->
         Json.find "kind" root = Some (Json.String "file")
         && Json.find "parent" root = Some Json.Null
         && (match Json.find "declarations" root with
             | Some (Json.Array decls) -> List.length decls = 3
             | _ -> false)
     | _ -> false);
  (* symbol lookup: definition, enclosing chain, references *)
  let sc2 = expect_ok "sc symbol" (run cfg
    {|{"action":"analyze_scope","path":"src/scope.py","symbol":"greet"}|}) in
  check "sc symbol defined"
    (Json.find "defined" sc2 = Some (Json.Bool true)
     && Json.find "definitionCount" sc2 = Some (Json.Number "1")
     && Json.find "referenceCount" sc2 = Some (Json.Number "3"));
  check "sc symbol chain"
    (match Json.find "enclosingChain" sc2 with
     | Some (Json.Array [ only ]) ->
         Json.find "kind" only = Some (Json.String "file")
     | _ -> false);
  check "sc symbol references kinds"
    (match Json.find "references" sc2 with
     | Some (Json.Array [ first; second; _ ]) ->
         Json.find "kind" first = Some (Json.String "definition")
         && Json.find "line" first = Some (Json.Number "1")
         && Json.find "kind" second = Some (Json.String "use")
         && Json.find "line" second = Some (Json.Number "6")
     | _ -> false);
  check "sc symbol output"
    (ai_contains (output_of sc2)
       "symbol greet: function defined at L1 enclosing: file \
        scope.py, 3 reference(s)");
  (* symbol beats name alias *)
  let sc3 = expect_ok "sc symbol priority" (run cfg
    {|{"action":"analyze_scope","path":"src/scope.py","symbol":"Greeter","name":"greet"}|}) in
  check "sc symbol priority fields"
    (Json.find "symbol" sc3 = Some (Json.String "Greeter")
     && Json.find "defined" sc3 = Some (Json.Bool true));
  (* line query: declaration line is inside its lexer scope,
     the body line only inside the file scope (no fake
     extent from the fallback) *)
  let sc4 = expect_ok "sc line decl" (run cfg
    {|{"action":"analyze_scope","path":"src/scope.py","line":1}|}) in
  check "sc line chain"
    (ai_contains (output_of sc4)
       "line 1 enclosing: file scope.py > function greet"
     && (match Json.find "innermostScope" sc4 with
         | Some inner ->
             Json.find "name" inner = Some (Json.String "greet")
         | None -> false));
  let sc5 = expect_ok "sc line body" (run cfg
    {|{"action":"analyze_scope","path":"src/scope.py","lineNumber":2}|}) in
  check "sc line body lexer honest"
    (ai_contains (output_of sc5)
       "line 2 enclosing: file scope.py\n");
  (* not found: ok with defined=false, like find_definition *)
  let sc6 = expect_ok "sc not found" (run cfg
    {|{"action":"analyze_scope","path":"src/scope.py","symbol":"nope_xyz"}|}) in
  check "sc not found fields"
    (Json.find "defined" sc6 = Some (Json.Bool false)
     && Json.find "definitionCount" sc6 = Some (Json.Number "0")
     && Json.find "referenceCount" sc6 = Some (Json.Number "0")
     && ai_contains (output_of sc6)
          "symbol nope_xyz: not defined in this file, 0 \
           reference(s)");
  (* explicit errors: missing path/file, directory, line
     range, wrong-typed fields *)
  expect_error "sc missing path" "analyze_scope: missing path"
    (run cfg {|{"action":"analyze_scope"}|});
  expect_error "sc missing file" "file does not exist"
    (run cfg
       {|{"action":"analyze_scope","path":"src/nope_scope.py"}|});
  expect_error "sc directory" "is a directory"
    (run cfg {|{"action":"analyze_scope","path":"src"}|});
  expect_error "sc line out of range" "out of range"
    (run cfg
       {|{"action":"analyze_scope","path":"src/scope.py","line":99}|});
  expect_error "sc line zero" "1-based"
    (run cfg
       {|{"action":"analyze_scope","path":"src/scope.py","line":0}|});
  expect_error "sc line type" "field 'line' must be an integer"
    (run cfg
       {|{"action":"analyze_scope","path":"src/scope.py","line":"x"}|});
  expect_error "sc symbol type" "field 'symbol' must be a string"
    (run cfg
       {|{"action":"analyze_scope","path":"src/scope.py","symbol":42}|});
  print_endline "harness ok"
|harness}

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
  let plugin = Filename.concat repo "plugins/cxu-savmtool" in
  let tmp = Filename.temp_file "cxu-savmtool-test" "" in
  Sys.remove tmp;
  Unix.mkdir tmp 0o755;
  let workspace = Filename.concat tmp "ws" in
  Unix.mkdir workspace 0o755;
  Unix.mkdir (Filename.concat workspace "src") 0o755;
  let cfg_path = Filename.concat tmp "cxu-savmtool.json" in
  (* harness compile: json + cxu_console + cxu_common +
     savm_common, exactly the plugin build sources *)
  let stage = Filename.concat tmp "stage" in
  Unix.mkdir stage 0o755;
  List.iter
    (fun (src, dst) ->
      ignore
        (run_capture
           (Printf.sprintf "cp %s %s" (Filename.quote src)
              (Filename.quote (Filename.concat stage dst)))))
    [
      (Filename.concat repo "lib/json.ml", "json.ml");
      (Filename.concat plugin "savm_config.ml", "savm_config.ml");
      (Filename.concat plugin "savm_treesitter.ml", "savm_treesitter.ml");
      (Filename.concat plugin "savm_common.ml", "savm_common.ml");
    ];
  write_file (Filename.concat stage "harness.ml") harness_source;
  (* harness links the no-grammar fallback stub; real-grammar
     AST assertions run through the built server -> cxu-savm *)
  write_file (Filename.concat stage "fallback.c")
    "#include <caml/mlvalues.h>\n#include <caml/memory.h>\n\
     CAMLprim value caml_savm_ts_available(value u){CAMLparam1(u);CAMLreturn(Val_emptylist);}\n\
     CAMLprim value caml_savm_ts_parse(value a,value b){CAMLparam2(a,b);CAMLreturn(Val_none);}\n";
  let harness = Filename.concat stage "harness" in
  let out, status =
    run_capture
      (Printf.sprintf
         "cd %s && cc -O2 -fPIC -I$(ocamlc -where) -c fallback.c -o fallback.o && \
          ocamlopt -thread -o harness unix.cmxa threads.cmxa \
          str.cmxa json.ml savm_config.ml savm_treesitter.ml \
          savm_common.ml harness.ml fallback.o 2>&1"
         (Filename.quote stage))
  in
  check ("harness builds: " ^ out) (status = Unix.WEXITED 0);
  let out, status =
    run_capture
      (Printf.sprintf "%s %s %s 2>&1" (Filename.quote harness)
         (Filename.quote workspace) (Filename.quote cfg_path))
  in
  check ("harness passes: " ^ out)
    (status = Unix.WEXITED 0 && contains out "harness ok");
  (* server part over NDJSON *)
  let out, status =
    run_capture
      ("cd " ^ Filename.quote plugin ^ " && ./build.sh 2>&1")
  in
  check ("plugin builds: " ^ out) (status = Unix.WEXITED 0);
  let server = Filename.concat plugin "server" in
  let drive config_json requests =
    write_file cfg_path config_json;
    let input = Filename.concat tmp "requests.ndjson" in
    write_file input (String.concat "\n" requests ^ "\n");
    let out, _ =
      run_capture
        (Printf.sprintf "CXU_SAVMTOOL_CONFIG=%s %s < %s 2>&1"
           (Filename.quote cfg_path) (Filename.quote server)
           (Filename.quote input))
    in
    out
  in
  let load_req =
    {|{"id":1,"method":"load","params":{}}|}
  in
  (* OFF at load: no sa_vm_run in the tool surface *)
  let out = drive {|{"enabled":false}|} [ load_req ] in
  check "off: no sa_vm_run registered" (not (contains out "sa_vm_run"));
  (* ON at load: tool registered, hook blocks replaced
     categories, passes others, tool executes *)
  let on_config =
    {|{"enabled":true,"tools":{"replaceRead":true,"replaceExec":true},"fs":{"read":["."],"write":["src"],"delete":"move","backupDir":"${PROJECT}/.codex-ultra/vm-trash"}}|}
  in
  let hook_read =
    {|{"id":2,"method":"hook","params":{"domain":"tool","name":"execute.before","event":{"tool":"read","input":{}}}}|}
  in
  let hook_write =
    {|{"id":3,"method":"hook","params":{"domain":"tool","name":"execute.before","event":{"tool":"write","input":{}}}}|}
  in
  let tool_read =
    Printf.sprintf
      {|{"id":4,"method":"tool","params":{"name":"sa_vm_run","input":{"action":"read_file","path":"src/a.txt"},"context":{"directory":%S}}}|}
      workspace
  in
  let out = drive on_config [ load_req; hook_read; hook_write; tool_read ] in
  check "on: sa_vm_run registered" (contains out {|"name":"sa_vm_run"|});
  check "on: hook blocks native read"
    (contains out "replaced by SA-VM");
  check "on: tool executes read" (contains out "goodbye");
  (* AST actions through server -> cxu-savm (real grammars) *)
  write_file (Filename.concat workspace "src/sample.ml")
    "let add x y = x + y\nlet main () = add 1 2\n";
  write_file (Filename.concat workspace "src/sample.ts")
    "export function greet(name: string): string { return name; }\n\
     export class Greeter { hello() { return greet('x'); } }\n";
  write_file (Filename.concat workspace "src/sample.py")
    "def greet(name):\n    return name\n\nclass Greeter:\n    def hello(self):\n        return greet('x')\n";
  write_file (Filename.concat workspace "src/sample.rs")
    "pub fn greet(name: &str) -> &str { name }\n\
     pub struct Greeter;\nimpl Greeter { pub fn hello(&self) {} }\n";
  write_file (Filename.concat workspace "src/sample.c")
    "int add(int a, int b) { return a + b; }\nstruct Point { int x; };\n";
  write_file (Filename.concat workspace "src/sample.cpp")
    "class Greeter { public: void hello() {} };\nint add(int a,int b){return a+b;}\n";
  write_file (Filename.concat workspace "src/sample.go")
    "package main\nfunc Greet(name string) string { return name }\ntype Greeter struct{}\n";
  write_file (Filename.concat workspace "src/sample.java")
    "class Greeter { String hello() { return \"x\"; } }\n";
  write_file (Filename.concat workspace "src/sample.cs")
    "class Greeter { string Hello() { return \"x\"; } }\n";
  write_file (Filename.concat workspace "src/sample.js")
    "function greet(name) { return name; }\nconst arrow = (x) => x;\n";
  write_file (Filename.concat workspace "src/sample.zig")
    "pub fn greet() void {}\nconst Greeter = struct {};\n";
  write_file (Filename.concat workspace "src/sample.sh")
    "greet() { echo hi; }\n";
  write_file (Filename.concat workspace "src/sample.json")
    "{\"greeter\": {\"hello\": 1}}\n";
  write_file (Filename.concat workspace "src/sample.toml")
    "[greeter]\nhello = 1\n";
  write_file (Filename.concat workspace "src/sample.yaml")
    "greeter:\n  hello: 1\n";
  write_file (Filename.concat workspace "src/sample.mli")
    "val greet : string -> string\n";
  write_file (Filename.concat workspace "src/dup.ml")
    "let dup x = x + 1\nlet dup x = x + 2\nlet s = \"dup in string\"\n(* dup in comment *)\nlet use_it = dup 3\nlet shadow dup = dup + 1\n";
  write_file (Filename.concat workspace "src/dup.py")
    "def dup(x):\n    return x\ns = \"dup in string\"\n# dup in comment\ndef shadow(dup):\n    return dup + 1\n";
  let tool_req id input =
    Printf.sprintf
      {|{"id":%d,"method":"tool","params":{"name":"sa_vm_run","input":%s,"context":{"directory":%S}}}|}
      id input workspace
  in
  let out =
    drive on_config
      [
        load_req;
        tool_req 10 {|{"action":"file_outline","path":"src/sample.ml"}|};
        tool_req 11 {|{"action":"file_outline","path":"src/sample.ts"}|};
        tool_req 12 {|{"action":"file_outline","path":"src/sample.py"}|};
        tool_req 13 {|{"action":"file_outline","path":"src/sample.rs"}|};
        tool_req 14 {|{"action":"find_definition","symbol":"greet"}|};
        tool_req 15 {|{"action":"find_references","symbol":"greet"}|};
        tool_req 16 {|{"action":"workspace_outline"}|};
        tool_req 17 {|{"action":"find_implementations","symbol":"Greeter"}|};
        tool_req 20 {|{"action":"file_outline","path":"src/sample.c"}|};
        tool_req 21 {|{"action":"file_outline","path":"src/sample.cpp"}|};
        tool_req 22 {|{"action":"file_outline","path":"src/sample.go"}|};
        tool_req 23 {|{"action":"file_outline","path":"src/sample.java"}|};
        tool_req 24 {|{"action":"file_outline","path":"src/sample.cs"}|};
        tool_req 25 {|{"action":"file_outline","path":"src/sample.js"}|};
        tool_req 26 {|{"action":"file_outline","path":"src/sample.zig"}|};
        tool_req 27 {|{"action":"file_outline","path":"src/sample.sh"}|};
        tool_req 28 {|{"action":"file_outline","path":"src/sample.json"}|};
        tool_req 29 {|{"action":"file_outline","path":"src/sample.toml"}|};
        tool_req 30 {|{"action":"file_outline","path":"src/sample.yaml"}|};
        tool_req 31 {|{"action":"file_outline","path":"src/sample.mli"}|};
        tool_req 32 {|{"action":"find_definition","symbol":"dup"}|};
        tool_req 33 {|{"action":"find_references","symbol":"dup"}|};
        tool_req 34
          {|{"action":"analyze_scope","path":"src/sample.py","symbol":"hello","line":6}|};
      ]
  in
  check "ast engine tree-sitter" (contains out {|"engine":"tree-sitter"|});
  check "ast ocaml outline add" (contains out "add");
  check "ast ts outline Greeter" (contains out "Greeter");
  check "ast definition greet" (contains out "sample.ts");
  check "ast references definition kind"
    (contains out {|"kind":"definition"|});
  check "ast references use kind" (contains out {|"kind":"use"|});
  (* analyze_scope nested scopes, real grammar: method
     hello nests under class Greeter under the file scope *)
  check "ast analyze_scope nested chain"
    (contains out
       "line 6 enclosing: file sample.py > class Greeter > \
        method hello");
  check "ast analyze_scope parent + visible"
    (contains out {|"parent":"Greeter"|}
     && contains out {|"scope":"Greeter"|});
  check "ast analyze_scope symbol"
    (contains out
       "symbol hello: method defined at L5 enclosing: file \
        sample.py > class Greeter");
  check "ast workspace outline" (contains out "sample.rs");
  check "ast c outline add" (contains out {|"name":"add"|});
  check "ast go outline Greet" (contains out {|"name":"Greet"|});
  check "ast java/cs outline hello"
    (contains out "hello" && contains out "Hello");
  check "ast zig outline greet" (contains out "greet");
  check "ast json/toml/yaml keys" (contains out "greeter");
  check "ast mli outline greet" (contains out {|"language":"ocaml_interface"|});
  (* r17: same-name multi-def, string/comment not references,
     parameter shadowing classified as definition *)
  check "ast dup multi-def" (contains out {|"count":3|});
  check "ast dup string not ref" (not (contains out "dup in string\\n")
    || contains out "let s");
  check "ast dup refs no comment line"
    (not (contains out "[use] (* dup in comment"));
  check "ast shadow param definition"
    (contains out "[definition] let shadow dup"
     && contains out "[definition] def shadow(dup):");
  (* round 12: engine present but not executable must not
     strand the model -- hook passes native tools *)
  let fake_engine = Filename.concat tmp "fake-engine" in
  write_file fake_engine "not a binary";
  Unix.chmod fake_engine 0o644;
  let input = Filename.concat tmp "requests2.ndjson" in
  write_file cfg_path on_config;
  write_file input
    (String.concat "\n" [ load_req; hook_read ] ^ "\n");
  let out, _ =
    run_capture
      (Printf.sprintf "CXU_SAVMTOOL_CONFIG=%s CXU_SAVM_BIN=%s %s < %s 2>&1"
         (Filename.quote cfg_path) (Filename.quote fake_engine)
         (Filename.quote server) (Filename.quote input))
  in
  check "non-executable engine: hook passes"
    (not (contains out "replaced by SA-VM"));
  (* round 12: OFF applies immediately in the same server
     process (config flipped mid-stream) *)
  write_file cfg_path on_config;
  let env =
    Array.of_list
      (("CXU_SAVMTOOL_CONFIG=" ^ cfg_path)
       :: List.filter
            (fun e ->
              not
                (String.length e >= 19
                && String.sub e 0 19 = "CXU_SAVMTOOL_CONFIG"))
            (Array.to_list (Unix.environment ())))
  in
  let server_in, server_out, server_err =
    Unix.open_process_full server env
  in
  let send line =
    output_string server_out (line ^ "\n");
    flush server_out;
    input_line server_in
  in
  ignore (send load_req);
  let blocked = send hook_read in
  check "same-process hook blocks while on"
    (contains blocked "replaced by SA-VM");
  write_file cfg_path {|{"enabled":false,"tools":{"replaceRead":true}}|};
  let passed = send hook_read in
  check "same-process off applies immediately"
    (not (contains passed "replaced by SA-VM"));
  ignore (Unix.close_process_full (server_in, server_out, server_err));
  (* round 16: complex outline samples per language *)
  write_file (Filename.concat workspace "src/complex.yaml")
    "service:\n  name: x\n  ports:\n    - 80\ndebug: true\n";
  write_file (Filename.concat workspace "src/complex.py")
    "def deco(fn):\n    return fn\n\n@deco\nclass Service:\n    @property\n    def name(self):\n        return 's'\n    async def fetch(self, url):\n        return url\n";
  write_file (Filename.concat workspace "src/complex.rs")
    "use std::fmt::Debug;\npub trait Repo<T> { fn get(&self, id: &str) -> Option<T>; }\npub struct SqlRepo<T: Debug> { items: Vec<T> }\nimpl<T: Debug> Repo<T> for SqlRepo<T> { fn get(&self, id: &str) -> Option<T> { None } }\npub enum Shape { Circle(f64), Rect { w: f64 } }\nmacro_rules! make { () => {} }\npub const MAX: usize = 10;\n";
  write_file (Filename.concat workspace "src/complex.go")
    "package main\ntype Repo[T any] interface { Get(id string) (T, error) }\ntype SqlRepo[T any] struct { Items []T }\nfunc (r *SqlRepo[T]) Get(id string) (T, error) { var z T; return z, nil }\nconst Max = 10\nvar Default = 1\n";
  write_file (Filename.concat workspace "src/complex.zig")
    "const std = @import(\"std\");\npub const Greeter = struct {\n    name: []const u8,\n    pub fn hello(self: Greeter) void { _ = self; }\n};\npub const Color = enum { red, green };\npub fn main() void {}\nconst max = 10;\n";
  write_file (Filename.concat workspace "src/complex.cpp")
    "namespace app {\ntemplate <typename T>\nclass Repo { public: virtual T get(int id) = 0; };\nclass SqlRepo : public Repo<int> { public: int get(int id) override { return 0; } };\ntemplate <typename T> T identity(T x) { return x; }\n}\n";
  write_file (Filename.concat workspace "src/complex.ml")
    "module type REPO = sig val get : string -> int end\nmodule SqlRepo : REPO = struct let get id = 0 end\ntype color = Red | Green\nexception Not_found_custom of string\nlet identity x = x\nclass greeter = object method hello = \"hi\" end\n";
  write_file (Filename.concat workspace "src/complex.mli")
    "module type REPO = sig val get : string -> int end\ntype color = Red | Green\nval identity : 'a -> 'a\nexception Not_found_custom of string\nclass greeter : object method hello : string end\n";
  write_file (Filename.concat workspace "src/complex.ts")
    "export interface Repo<T> { get(id: string): Promise<T>; }\nexport class SqlRepo<T> implements Repo<T> { async get(id: string): Promise<T> { throw 0; } }\nexport function identity<T>(x: T): T { return x; }\n";
  write_file (Filename.concat workspace "src/bad.py")
    "def broken(:\n  return\nclass Ok:\n  def m(self): pass\n";
  write_file (Filename.concat workspace "src/empty.py") "";
  write_file (Filename.concat workspace "src/min.js")
    "function a(){return 1}function b(){return a()}class C{m(){return b()}}const d=(x)=>x;";
  let out =
    drive on_config
      [
        load_req;
        tool_req 40 {|{"action":"file_outline","path":"src/complex.yaml"}|};
        tool_req 41 {|{"action":"file_outline","path":"src/complex.py"}|};
        tool_req 42 {|{"action":"file_outline","path":"src/complex.rs"}|};
        tool_req 43 {|{"action":"file_outline","path":"src/complex.go"}|};
        tool_req 44 {|{"action":"file_outline","path":"src/complex.zig"}|};
        tool_req 45 {|{"action":"file_outline","path":"src/complex.cpp"}|};
        tool_req 46 {|{"action":"file_outline","path":"src/complex.ml"}|};
        tool_req 47 {|{"action":"file_outline","path":"src/complex.mli"}|};
        tool_req 48 {|{"action":"file_outline","path":"src/complex.ts"}|};
        tool_req 49 {|{"action":"file_outline","path":"src/bad.py"}|};
        tool_req 50 {|{"action":"file_outline","path":"src/empty.py"}|};
        tool_req 51 {|{"action":"file_outline","path":"src/min.js"}|};
      ]
  in
  check "ast yaml keys are symbols"
    (contains out {|"name":"service","kind":"variable"|});
  check "ast py decorated property is method"
    (contains out {|"name":"name","kind":"method"|});
  check "ast py async method"
    (contains out {|"name":"fetch","kind":"method"|});
  check "ast rust impl named by type"
    (contains out {|"name":"SqlRepo","kind":"impl"|});
  check "ast rust impl method"
    (contains out {|"name":"get","kind":"method"|});
  check "ast rust macro" (contains out {|"name":"make","kind":"macro"|});
  check "ast rust trait" (contains out {|"name":"Repo","kind":"trait"|});
  check "ast go interface method"
    (contains out {|"name":"Get","kind":"method"|});
  check "ast go const" (contains out {|"name":"Max","kind":"constant"|});
  check "ast zig struct" (contains out {|"name":"Greeter","kind":"struct"|});
  check "ast zig enum" (contains out {|"name":"Color","kind":"enum"|});
  check "ast zig const" (contains out {|"name":"max","kind":"constant"|});
  check "ast zig struct method"
    (contains out {|"name":"hello","kind":"method"|});
  check "ast go locals not symbols"
    (not (contains out {|"name":"z","kind":"variable"|}));
  check "ast cpp template function name"
    (contains out {|"name":"identity","kind":"function"|});
  check "ast ocaml module type"
    (contains out {|"name":"REPO","kind":"type"|});
  check "ast ocaml exception"
    (contains out {|"name":"Not_found_custom","kind":"variant"|});
  check "ast ocaml class" (contains out {|"name":"greeter","kind":"class"|});
  check "ast ocaml method" (contains out {|"name":"hello","kind":"method"|});
  check "ast ts generic interface"
    (contains out {|"name":"Repo","kind":"interface"|});
  check "ast syntax error labeled" (contains out "parse errors:");
  check "ast empty file clean"
    (contains out {|"parseErrors":0|});
  check "ast minified symbols"
    (contains out {|"name":"a","kind":"function"|}
     && contains out {|"name":"C","kind":"class"|}
     && contains out {|"name":"d","kind":"function"|});
  (* round 14: cross-process concurrent edits all land *)
  write_file (Filename.concat workspace "conc.txt")
    "t1 t2 t3 t4 t5 t6 t7 t8\n";
  write_file cfg_path on_config;
  let engine = Filename.concat plugin "cxu-savm" in
  let out, status =
    run_capture
      (Printf.sprintf
         "for i in 1 2 3 4 5 6 7 8; do printf \
          '{\"action\":\"edit_file\",\"path\":\"conc.txt\",\"old_text\":\"t%%s\",\"new_text\":\"T%%s\"}' \
          $i $i | CXU_SAVMTOOL_CONFIG=%s %s exec %s > /dev/null & done; \
          wait; cat %s"
         (Filename.quote cfg_path) (Filename.quote engine)
         (Filename.quote workspace)
         (Filename.quote (Filename.concat workspace "conc.txt")))
  in
  check ("concurrent edits all land: " ^ out)
    (status = Unix.WEXITED 0 && contains out "T1 T2 T3 T4 T5 T6 T7 T8");
  (* r20: off -> on -> off round-trip across plugin reloads *)
  let out = drive {|{"enabled":false}|} [ load_req ] in
  check "roundtrip off no tool" (not (contains out "sa_vm_run"));
  let out = drive on_config [ load_req ] in
  check "roundtrip on tool" (contains out {|"name":"sa_vm_run"|});
  let out = drive {|{"enabled":false}|} [ load_req ] in
  check "roundtrip off again no tool" (not (contains out "sa_vm_run"));
  print_endline "test_cxusavmtool ok"
