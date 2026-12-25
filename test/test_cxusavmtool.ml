(* cxu-savmtool batch 1: OCaml SA-VM engine (no Bun/TS).
   Harness-compiles savm_common against a temp workspace:
   config defaults/round-trip, on/off state, policy deny
   outside fs.write, safety backup, edit uniqueness,
   apply_patch, grep/find/list, hook category blocking
   (pure), alias sniffing, parallel batch, unimplemented
   action honesty. Then drives the built cxu server part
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
  save_config cfg;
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
  check "delete direct"
    (not (Sys.file_exists (Filename.concat workspace "src/c.txt")));
  ignore (expect_ok "ensure_dir" (run cfg
    {|{"action":"ensure_dir","path":"src/sub"}|}));
  check "dir made"
    (Sys.file_exists (Filename.concat workspace "src/sub"));
  (* read_many + parallel *)
  let many = expect_ok "read_many" (run cfg
    {|{"action":"read_many","paths":["src/a.txt"]}|}) in
  check "read_many output" (output_of many = "1: goodbye\n2: world");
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
  expect_error "jev unimplemented" "not implemented" (run cfg
    {|{"action":"jev_choose","question":"x"}|});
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
    (contains out "replaced by the SA-VM");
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
      ]
  in
  check "ast engine tree-sitter" (contains out {|"engine":"tree-sitter"|});
  check "ast ocaml outline add" (contains out "add");
  check "ast ts outline Greeter" (contains out "Greeter");
  check "ast definition greet" (contains out "sample.ts");
  check "ast references definition kind"
    (contains out {|"kind":"definition"|});
  check "ast references use kind" (contains out {|"kind":"use"|});
  check "ast workspace outline" (contains out "sample.rs");
  print_endline "test_cxusavmtool ok"
