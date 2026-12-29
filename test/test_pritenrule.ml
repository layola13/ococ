(* priten-rule shell (user 2026-12-29): the old feature
   set is deleted whole -- no counting, no stopping, no
   HANDOFF.md, no AGENTS.md, no config/state files, no
   threshold/model/auto-spawn/agents subcommands, no
   default-on, no blue P indicator. This test proves the
   shell: harness text checks, server load declares zero
   hooks/tools and step/tool hook events pass through
   untouched with no spawn/injection, the tui panel and
   status show the no-function shell text, old subcommands
   error as deleted, and an isolated HOME + project dir
   file listing is byte-identical before/after (no
   AGENTS.md / HANDOFF.md / priten-rule*.json created). *)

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

(* Recursive relative file listing with sizes. *)
let snapshot root =
  let rec go prefix dir acc =
    let entries =
      try Sys.readdir dir |> Array.to_list |> List.sort compare
      with _ -> []
    in
    List.fold_left
      (fun acc name ->
        let path = Filename.concat dir name in
        let rel = if prefix = "" then name else prefix ^ "/" ^ name in
        if Sys.is_directory path then go rel path acc
        else
          (rel ^ " " ^ string_of_int (Unix.stat path).Unix.st_size)
          :: acc)
      acc entries
  in
  List.sort compare (go "" root [])

let harness_source =
  {|
let check name condition =
  if not condition then failwith ("harness check failed: " ^ name)
let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0
let () =
  let text = Priten_common.shell_text in
  check "shell says no function" (contains text "当前无功能");
  check "shell says no counting" (contains text "不计数");
  check "shell says no stopping" (contains text "不停止");
  check "shell says no handoff write"
    (contains text "不写 HANDOFF.md");
  check "shell says no agents write"
    (contains text "不生成 AGENTS.md");
  check "shell says follow-up coming"
    (contains text "自动追问");
  check "removed message" 
    (contains (Priten_common.removed_message "threshold") "已删除");
  print_endline "harness ok"
|}

(* NDJSON driver: answer dialog requests like the host
   (select -> index 0, anything else -> null), collect
   every line seen. *)
type driver = {
  ic : in_channel;
  oc : out_channel;
  ec : in_channel;
  seen : Buffer.t;
}

let start path env =
  let ic, oc, ec = Unix.open_process_args_full path [| path |] env in
  { ic; oc; ec; seen = Buffer.create 8192 }

let send d line =
  output_string d.oc (line ^ "\n");
  flush d.oc

let extract_int_after marker line =
  let rec find i =
    if
      i + String.length marker <= String.length line
      && String.sub line i (String.length marker) = marker
    then i + String.length marker
    else find (i + 1)
  in
  let start = find 0 in
  let stop = ref start in
  while
    !stop < String.length line
    && line.[!stop] >= '0' && line.[!stop] <= '9'
  do
    incr stop
  done;
  String.sub line start (!stop - start)

let read_until d needle =
  let rec go () =
    let ready, _, _ =
      Unix.select [ Unix.descr_of_in_channel d.ic ] [] [] 10.0
    in
    if ready = [] then
      failwith
        ("timeout waiting for " ^ needle ^ "; seen: "
        ^ Buffer.contents d.seen);
    let line = input_line d.ic in
    Buffer.add_string d.seen (line ^ "\n");
    if contains line "\"type\":\"dialog\"" then begin
      let seq = extract_int_after "\"seq\":" line in
      let value =
        if contains line "\"kind\":\"select\"" then "0" else "null"
      in
      send d
        (Printf.sprintf
           {|{"type":"dialog_result","seq":%s,"value":%s}|} seq
           value)
    end;
    if contains line needle then line else go ()
  in
  go ()

let stop d =
  close_out d.oc;
  ignore (Unix.close_process_full (d.ic, d.oc, d.ec))

let () =
  let repo = Sys.getcwd () in
  let plugin = Filename.concat repo "plugins/priten-rule" in
  let tmp = Filename.temp_file "priten-rule-test" "" in
  Sys.remove tmp;
  Unix.mkdir tmp 0o755;
  let home = Filename.concat tmp "home" in
  let project = Filename.concat tmp "project" in
  Unix.mkdir home 0o755;
  Unix.mkdir project 0o755;
  (* a pre-existing project file must survive untouched *)
  write_file (Filename.concat project "keep.txt") "keep\n";
  let env =
    Unix.environment ()
    |> Array.to_list
    |> List.filter (fun kv ->
           not
             (contains kv "HOME="
             && String.sub kv 0 5 = "HOME="))
    |> fun base ->
    Array.of_list (("HOME=" ^ home) :: base)
  in
  (* harness *)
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
      ( Filename.concat plugin "priten_common.ml",
        "priten_common.ml" );
    ];
  write_file (Filename.concat stage "harness.ml") harness_source;
  let out, status =
    run_capture
      (Printf.sprintf
         "cd %s && ocamlopt -thread -o harness unix.cmxa \
          threads.cmxa str.cmxa json.ml priten_common.ml \
          harness.ml 2>&1"
         (Filename.quote stage))
  in
  check ("harness builds: " ^ out) (status = Unix.WEXITED 0);
  let out, status =
    run_capture
      (Printf.sprintf "HOME=%s %s 2>&1" (Filename.quote home)
         (Filename.quote (Filename.concat stage "harness")))
  in
  check
    ("harness passes: " ^ out)
    (status = Unix.WEXITED 0 && contains out "harness ok");
  (* build the plugin shell *)
  let out, status =
    run_capture
      ("cd " ^ Filename.quote plugin ^ " && ./build.sh 2>&1")
  in
  check ("plugin builds: " ^ out) (status = Unix.WEXITED 0);
  let before_home = snapshot home in
  let before_project = snapshot project in
  Sys.chdir project;
  (* server: zero hooks/tools, events pass through, no
     counting/injection/spawn however many steps arrive *)
  let server = start (Filename.concat plugin "server") env in
  send server {|{"id":1,"method":"load","params":{}}|};
  let load = read_until server "\"id\":1" in
  check "server declares no hooks" (contains load "\"hooks\":[]");
  check "server declares no tools" (contains load "\"tools\":[]");
  for i = 1 to 30 do
    send server
      (Printf.sprintf
         {|{"id":%d,"method":"hook","params":{"domain":"session","name":"experimental.step","event":{"sessionID":"ses_x","first":false,"messages":[]}}}|}
         (10 + i));
    let line = read_until server (Printf.sprintf "\"id\":%d" (10 + i)) in
    check "step event untouched"
      (contains line "\"messages\":[]"
      && not (contains line "HANDOFF"))
  done;
  send server
    {|{"id":99,"method":"hook","params":{"domain":"tool","name":"execute.after","event":{"tool":"write","sessionID":"ses_x","status":"completed","input":{"filePath":"HANDOFF.md"}}}}|};
  ignore (read_until server "\"id\":99");
  let server_seen = Buffer.contents server.seen in
  check "no session spawn" (not (contains server_seen "session.spawn"));
  check "no reverse rpc" (not (contains server_seen "reverse_id"));
  stop server;
  (* tui: ready declares the slash, no slot texts (no
     blue P), panel + status show shell text, old
     subcommands error as deleted *)
  let tui = start (Filename.concat plugin "tui") env in
  let ready = read_until tui "\"type\":\"ready\"" in
  check "slash declared" (contains ready "priten-rule");
  check "no slot texts" (contains ready "\"slotTexts\":[]");
  check "no indicator slot"
    (not (contains ready "prompt.footer.indicator"));
  send tui {|{"type":"dispatch","id":"priten-rule"}|};
  ignore (read_until tui "\"type\":\"dispatch_result\"");
  let seen = Buffer.contents tui.seen in
  check "panel shows shell" (contains seen "当前无功能");
  check "panel shows follow-up coming" (contains seen "自动追问");
  check "panel has no threshold row"
    (not (contains seen "Threshold:"));
  check "panel has no agents row"
    (not (contains seen "Generate AGENTS.md"));
  send tui
    {|{"type":"dispatch","id":"priten-rule","input":"status"}|};
  ignore (read_until tui "\"type\":\"dispatch_result\"");
  List.iter
    (fun arg ->
      send tui
        (Printf.sprintf
           {|{"type":"dispatch","id":"priten-rule","input":%S}|} arg);
      let line = read_until tui "\"type\":\"dispatch_result\"" in
      check
        ("old subcommand deleted: " ^ arg)
        (contains line "已删除"))
    [
      "on"; "off"; "agents"; "threshold 5"; "model a/b";
      "auto-spawn on";
    ];
  stop tui;
  (* nothing was written anywhere *)
  check "home unchanged" (snapshot home = before_home);
  check "project unchanged" (snapshot project = before_project);
  check "no AGENTS.md"
    (not (Sys.file_exists (Filename.concat project "AGENTS.md")));
  check "no HANDOFF.md"
    (not (Sys.file_exists (Filename.concat project "HANDOFF.md")));
  Sys.chdir repo;
  print_endline "test_pritenrule ok"
