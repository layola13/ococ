(* priten-rule: pirten 100-call handoff plugin.
   Harness-compiles priten_common: config defaults (on,
   threshold 78), AGENTS create/append/dedupe with stub
   fetch + builtin fallback, skeleton HANDOFF, state
   counting. Then drives the built server over NDJSON as
   a mock host: step hooks inject the handoff instruction
   at the threshold, a HANDOFF.md tool write triggers
   reverse session.spawn + tui.session.select, hard cap
   spawns with a skeleton. *)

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

let read_file path =
  let ic = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in_noerr ic)
    (fun () ->
      let buf = Buffer.create 4096 in
      (try
         while true do
           Buffer.add_channel buf ic 4096
         done
       with End_of_file -> ());
      Buffer.contents buf)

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

let write_file path text =
  let oc = open_out_bin path in
  output_string oc text;
  close_out oc

let () =
  let d = Priten_common.default_config in
  check "default on" d.enabled;
  check "default threshold 78" (d.threshold = 78);
  check "hard cap 90" (Priten_common.hard_cap d = 90);
  check "clamp low" (Priten_common.clamp_threshold 1 = 10);
  check "clamp high" (Priten_common.clamp_threshold 200 = 95);
  let root = Sys.getenv "PRITEN_RULE_ROOT" in
  let agents = Filename.concat root "AGENTS.md" in
  (* create with stub fetch *)
  (match
     Priten_common.generate_agents
       ~fetch:(fun () ->
         Some "# Pirten stub rules\nwrite HANDOFF.md\n")
       ()
   with
   | Ok (_, source) ->
       check "agents created" (Sys.file_exists agents);
       check "agents source fetched" (contains source "fetched")
   | Error message -> failwith message);
  let first = Priten_common.read_file agents in
  (* dedupe: second run does not append again *)
  (match
     Priten_common.generate_agents
       ~fetch:(fun () -> Some "# other\nHANDOFF.md\n") ()
   with
   | Ok (_, source) -> check "agents dedupe" (source = "existing")
   | Error message -> failwith message);
  check "agents unchanged on dedupe"
    (Priten_common.read_file agents = first);
  (* append to an existing unrelated AGENTS.md *)
  write_file agents "# My project rules\n";
  (match
     Priten_common.generate_agents ~fetch:(fun () -> None) ()
   with
   | Ok (_, source) ->
       check "builtin fallback labelled"
         (contains source "builtin copy")
   | Error message -> failwith message);
  let appended =
    Option.value (Priten_common.read_file agents) ~default:""
  in
  check "append keeps original"
    (contains appended "# My project rules");
  check "append adds marker"
    (contains appended Priten_common.agents_marker);
  check "append adds official rules"
    (contains appended "78~80");
  (* state counting persists *)
  let s =
    Priten_common.update_session "ses_harness" (fun s ->
        { s with steps = s.steps + 3; tools = s.tools + 2 })
  in
  check "count steps" (s.steps = 3 && s.tools = 2);
  (match Priten_common.peek_session "ses_harness" with
   | Some s -> check "count persisted" (s.steps = 3)
   | None -> failwith "session state lost");
  (* skeleton handoff has five sections *)
  let skeleton = Priten_common.skeleton_handoff d s in
  List.iter
    (fun section ->
      check ("skeleton section " ^ section)
        (contains skeleton section))
    [ "当前总目标"; "已完成改动"; "已运行验证"; "未完成事项";
      "关键约束" ];
  print_endline "harness ok"
|}

let () =
  let repo = Sys.getcwd () in
  let plugin = Filename.concat repo "plugins/priten-rule" in
  let tmp = Filename.temp_file "priten-rule-test" "" in
  Sys.remove tmp;
  Unix.mkdir tmp 0o755;
  let root = Filename.concat tmp "project" in
  Unix.mkdir root 0o755;
  let cfg_path = Filename.concat tmp "priten-rule.json" in
  let state_path = Filename.concat tmp "state.json" in
  Unix.putenv "PRITEN_RULE_ROOT" root;
  Unix.putenv "PRITEN_RULE_CONFIG" cfg_path;
  Unix.putenv "PRITEN_RULE_STATE" state_path;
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
      (Printf.sprintf "%s 2>&1"
         (Filename.quote (Filename.concat stage "harness")))
  in
  check ("harness passes: " ^ out)
    (status = Unix.WEXITED 0 && contains out "harness ok");
  (* server over NDJSON as mock host *)
  let out, status =
    run_capture
      ("cd " ^ Filename.quote plugin ^ " && ./build.sh 2>&1")
  in
  check ("plugin builds: " ^ out) (status = Unix.WEXITED 0);
  write_file cfg_path {|{"enabled":true,"threshold":10}|};
  let server = Filename.concat plugin "server" in
  let ic, oc, _ec =
    Unix.open_process_args_full server [| server |] (Unix.environment ())
  in
  let seen = Buffer.create 8192 in
  let send line =
    output_string oc (line ^ "\n");
    flush oc
  in
  (* Read until a line containing [needle]; answer reverse
     RPCs along the way like the real host. *)
  let read_until needle =
    let rec go () =
      let ready, _, _ = Unix.select [ Unix.descr_of_in_channel ic ] [] [] 10.0 in
      if ready = [] then
        failwith ("timeout waiting for " ^ needle ^ "; seen: "
                  ^ Buffer.contents seen);
      let line = input_line ic in
      Buffer.add_string seen (line ^ "\n");
      if contains line "\"reverse_id\"" then begin
        let id =
          (* extract reverse_id number *)
          let marker = "\"reverse_id\":" in
          let start =
            let rec find i =
              if
                i + String.length marker <= String.length line
                && String.sub line i (String.length marker)
                   = marker
              then i + String.length marker
              else find (i + 1)
            in
            find 0
          in
          let stop = ref start in
          while
            !stop < String.length line
            && line.[!stop] >= '0' && line.[!stop] <= '9'
          do
            incr stop
          done;
          String.sub line start (!stop - start)
        in
        let result =
          if contains line "session.spawn" then
            {|{"sessionID":"ses_new_handoff"}|}
          else "null"
        in
        send
          (Printf.sprintf {|{"reverse_id":%s,"result":%s}|} id
             result)
      end;
      if contains line needle then line else go ()
    in
    go ()
  in
  send {|{"id":1,"method":"load","params":{}}|};
  ignore (read_until "\"id\":1");
  let step id session =
    send
      (Printf.sprintf
         {|{"id":%d,"method":"hook","params":{"domain":"session","name":"experimental.step","event":{"sessionID":%S,"first":false,"messages":[]}}}|}
         id session);
    read_until (Printf.sprintf "\"id\":%d" id)
  in
  (* 9 steps: no injection yet *)
  for i = 1 to 9 do
    let line = step (10 + i) "ses_old" in
    check "no injection before threshold"
      (not (contains line "priten-rule]"))
  done;
  (* 10th step injects the handoff instruction *)
  let line = step 20 "ses_old" in
  check "injection at threshold" (contains line "HANDOFF.md");
  check "injection five sections" (contains line "五节");
  (* model writes HANDOFF.md -> spawn + select *)
  write_file (Filename.concat root "HANDOFF.md")
    "# HANDOFF\n## 1. 目标\nx\n## 2. 已完成\ny\n";
  send
    {|{"id":30,"method":"hook","params":{"domain":"tool","name":"execute.after","event":{"tool":"write","sessionID":"ses_old","status":"completed","input":{"filePath":"HANDOFF.md"}}}}|};
  ignore (read_until "\"id\":30");
  let all = Buffer.contents seen in
  check "spawn requested" (contains all "session.spawn");
  check "spawn prompt" (contains all "阅读 HANDOFF.md 继续执行");
  check "tui select" (contains all "tui.session.select");
  check "select new session" (contains all "ses_new_handoff");
  (* hard cap: another session, model never writes;
     threshold 10 -> hard cap 22, skeleton + spawn *)
  Sys.remove (Filename.concat root "HANDOFF.md");
  for i = 1 to 22 do
    ignore (step (100 + i) "ses_hard")
  done;
  check "skeleton written at hard cap"
    (Sys.file_exists (Filename.concat root "HANDOFF.md"));
  let skeleton = read_file (Filename.concat root "HANDOFF.md") in
  check "skeleton five sections" (contains skeleton "关键约束");
  check "hard cap spawned"
    (contains (Buffer.contents seen) "ses_new_handoff");
  (* child sessions (swarm workers/subagents) never count:
     past the hard cap they still get no injection or spawn *)
  for i = 1 to 25 do
    send
      (Printf.sprintf
         {|{"id":%d,"method":"hook","params":{"domain":"session","name":"experimental.step","event":{"sessionID":"ses_worker","parentID":"ses_old","first":false,"messages":[]}}}|}
         (200 + i));
    let line = read_until (Printf.sprintf "\"id\":%d" (200 + i)) in
    check "child step no injection"
      (not (contains line "HANDOFF.md"))
  done;
  close_out oc;
  ignore (Unix.close_process_full (ic, oc, _ec));
  print_endline "test_pritenrule ok"
