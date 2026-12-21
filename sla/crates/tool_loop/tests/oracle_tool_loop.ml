(* Oracle driver for the tool_loop differential: drives the real
   lib/tool_loop.ml (oracle_src copy) over canonical cases
   mirrored case-for-case by tool_loop_harness.sla. Scripted host
   faces (ask queue, handlers, formatter, redactor) log their
   observations into canonical lines. *)

let esc s =
  let buf = Buffer.create (String.length s + 2) in
  Buffer.add_char buf '"';
  String.iter
    (fun c ->
      let b = Char.code c in
      if c = '"' then Buffer.add_string buf "\\\""
      else if c = '\\' then Buffer.add_string buf "\\\\"
      else if c = '\n' then Buffer.add_string buf "\\n"
      else if c = '\r' then Buffer.add_string buf "\\r"
      else if c = '\t' then Buffer.add_string buf "\\t"
      else if b < 32 || b >= 127 then
        Buffer.add_string buf (Printf.sprintf "\\x%02x" b)
      else Buffer.add_char buf c)
    s;
  Buffer.add_char buf '"';
  Buffer.contents buf

let b2s b = if b then "1" else "0"
let opt = function None -> "-" | Some s -> esc s
let ob = function None -> "-" | Some b -> b2s b
let oi = function None -> "-" | Some n -> string_of_int n
let line s = print_endline s

let rec json_s = function
  | Message.Null -> "null"
  | Message.Bool b -> b2s b
  | Message.Int n -> string_of_int n
  | Message.Float f -> Printf.sprintf "f%016Lx" (Int64.bits_of_float f)
  | Message.String s -> esc s
  | Message.Array items -> "[" ^ String.concat ";" (List.map json_s items) ^ "]"
  | Message.Object fields ->
      "{"
      ^ String.concat ";"
          (List.map (fun (k, v) -> esc k ^ ":" ^ json_s v) fields)
      ^ "}"

let fields_s fields =
  "["
  ^ String.concat ";"
      (List.map (fun (k, v) -> esc k ^ ":" ^ json_s v) fields)
  ^ "]"

let ojson_s = function None -> "-" | Some j -> json_s j
let ofields_s = function None -> "-" | Some f -> fields_s f

let pairs_s pairs =
  "["
  ^ String.concat ";"
      (List.map (fun (k, v) -> esc k ^ ":" ^ esc v) pairs)
  ^ "]"

let strs_s strs = "[" ^ String.concat ";" (List.map esc strs) ^ "]"

let error_s (e : Message.error) =
  esc e.type_ ^ "|" ^ esc e.message ^ "|" ^ oi e.status ^ "|"
  ^ oi e.retryAfterMs

let content_s = function
  | Message.ToolText { text } -> "text:" ^ esc text
  | Message.ToolFile { uri; mime; name } ->
      "file:" ^ esc uri ^ "|" ^ esc mime ^ "|" ^ opt name

let contents_s cs = "[" ^ String.concat ";" (List.map content_s cs) ^ "]"

let outcome_s = function
  | Tool_loop.Completed { content; metadata; output } ->
      "completed:" ^ contents_s content ^ "|" ^ ofields_s metadata ^ "|"
      ^ ojson_s output
  | Tool_loop.Failed e -> "failed:" ^ error_s e
  | Tool_loop.Declined -> "declined"

let state_s = function
  | Message.Streaming { input } -> "streaming:" ^ esc input
  | Message.Running { input; metadata; data } ->
      "running:" ^ fields_s input ^ "|" ^ fields_s metadata ^ "|"
      ^ ojson_s data
  | Message.Completed { input; content; metadata } ->
      "completed:" ^ fields_s input ^ "|" ^ contents_s content ^ "|"
      ^ ofields_s metadata
  | Message.Error { input; error; content; metadata } ->
      "error:" ^ fields_s input ^ "|" ^ error_s error ^ "|"
      ^ (match content with None -> "-" | Some cs -> contents_s cs)
      ^ "|" ^ ofields_s metadata

let assistant_s = function
  | Message.Text { text; native } ->
      "text:" ^ esc text ^ "|" ^ ofields_s native
  | Message.Reasoning { text; native; time_created; time_completed } ->
      "reasoning:" ^ esc text ^ "|" ^ ofields_s native ^ "|"
      ^ (match time_created with None -> "-" | Some _ -> "T")
      ^ "|"
      ^ (match time_completed with None -> "-" | Some _ -> "T")
  | Message.Compaction_part { provider; id; encrypted; text } ->
      "compaction:" ^ esc provider ^ "|" ^ opt id ^ "|" ^ opt encrypted
      ^ "|" ^ opt text
  | Message.Tool t ->
      "tool:" ^ esc t.id ^ "|" ^ esc t.name ^ "|" ^ ob t.executed ^ "|"
      ^ ofields_s t.native ^ "|" ^ state_s t.state ^ "|"
      ^ (if t.time_created > 0L then "T" else "0")
      ^ "|"
      ^ (match t.time_ran with None -> "-" | Some _ -> "T")
      ^ "|"
      ^ (match t.time_completed with None -> "-" | Some _ -> "T")

let settled_s (s : Tool_loop.settled) =
  esc s.call.id ^ "|" ^ esc s.call.name ^ "|"
  ^ b2s s.call.provider_executed ^ "|" ^ outcome_s s.outcome ^ "|"
  ^ ofields_s s.error_metadata ^ "|" ^ assistant_s s.content

let settleds_s ss =
  "[" ^ String.concat ";" (List.map settled_s ss) ^ "]"

let step_s (r : Tool_loop.step_result) =
  settleds_s r.settled ^ "|" ^ b2s r.needs_continuation ^ "|"
  ^ b2s r.declined ^ "|" ^ b2s r.ends_turn

(* ---------- scripted host state ---------- *)

let ask_log : string list ref = ref []
let ask_queue : (Permission.reply * string option) list ref = ref []
let ask_count = ref 0
let save_log : string list ref = ref []
let progress_log : string list ref = ref []
let discover_log : string list ref = ref []
let handler_log : string list ref = ref []

let reset_logs () =
  ask_log := [];
  ask_count := 0;
  save_log := [];
  progress_log := [];
  discover_log := [];
  handler_log := []

let request_s (r : Permission.request) =
  esc r.action ^ "|" ^ strs_s r.resources ^ "|"
  ^ (match r.save with None -> "-" | Some ss -> strs_s ss)
  ^ "|" ^ pairs_s r.metadata ^ "|"
  ^ (match r.metadata_json with
     | None -> "-"
     | Some fields -> fields_s fields)
  ^ "|" ^ opt r.tool_name ^ "|" ^ ojson_s r.tool_input ^ "|"
  ^ opt r.scope ^ "|" ^ b2s r.required ^ "|"
  ^ (match r.source with
     | None -> "-"
     | Some s -> esc s.message_id ^ ":" ^ esc s.id)
  ^ "|" ^ ojson_s r.files

let scripted_ask (r : Permission.request) =
  incr ask_count;
  ask_log := !ask_log @ [ request_s r ];
  match !ask_queue with
  | reply :: rest ->
      ask_queue := rest;
      reply
  | [] -> (Permission.Reject, Some "script exhausted")

let reply_s = function
  | Permission.Once -> "once"
  | Permission.Always -> "always"
  | Permission.Reject -> "reject"

let dump_logs tag =
  line
    (tag ^ " asks=" ^ string_of_int !ask_count ^ " ["
    ^ String.concat ";" !ask_log ^ "] saves=["
    ^ String.concat ";" !save_log ^ "] progress=["
    ^ String.concat ";" !progress_log ^ "] discover=["
    ^ String.concat ";" !discover_log ^ "] handler=["
    ^ String.concat ";" !handler_log ^ "]")

let rule action resource effect_ =
  { Permission.action; resource; effect_ }

let allow_all =
  Permission.from_rules [ [ rule "*" "*" Permission.Allow ] ]

let policy_of rules = Permission.from_rules [ rules ]

let base_ctx () =
  Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
    ~message_id:"msg_test" ~policy:allow_all
    ~ask:scripted_ask
    ~on_save:(fun action resource ->
      save_log := !save_log @ [ esc action ^ ":" ^ esc resource ])
    ()

let obj fields = Message.Object fields
let str s = Message.String s
let int n = Message.Int n
let bool b = Message.Bool b
let arr xs = Message.Array xs

let run ctx id name input =
  Tool_loop.execute_call ctx (Tool_loop.call ~id ~name input)

let show tag settled = line (tag ^ " " ^ settled_s settled)

let show_result tag settled =
  line
    (tag ^ " " ^ settled_s settled ^ " result="
    ^ json_s (Tool_loop.tool_result_json settled))

let auth_signal ctx call ~action ~resources ~save =
  try
    let ok = Tool_loop.authorize ctx call ~action ~resources ~save in
    "ok:" ^ b2s ok
  with
  | Tool_loop.Blocked_call blocked ->
      "blocked:" ^ esc (Permission.blocked_message blocked) ^ "|"
      ^ esc blocked.permission ^ "|" ^ strs_s blocked.resources ^ "|"
      ^ opt blocked.reason
  | Tool_loop.Corrected_call feedback -> "corrected:" ^ esc feedback
  | Tool_loop.Declined_call -> "declined"
  | Tool_loop.Interrupted_call -> "interrupted"

let mkcall id name input = Tool_loop.call ~id ~name input

(* ---------- turns ---------- *)

let tokens0 : Message.tokens =
  { input = 0.; output = 0.; reasoning = 0.; cache_read = 0.; cache_write = 0. }

let mkturn ?(reason = Turn.Tool_calls) ?(invalid = []) content : Turn.result =
  {
    content;
    usage = None;
    tokens = tokens0;
    finish = { reason; detail = None; raw = None };
    invalid;
    time_first_token = None;
    time_streamed = None;
  }

let tool_part id name input executed state : Message.assistant_content =
  Message.Tool
    {
      id;
      name;
      executed;
      native = None;
      state;
      time_created = 1000L;
      time_ran = None;
      time_completed = None;
    }

let running_part id name input executed =
  tool_part id name input executed
    (Message.Running { input; metadata = []; data = None })

let streaming_part id name input executed =
  tool_part id name input executed (Message.Streaming { input })

let text_part text : Message.assistant_content =
  Message.Text { text; native = None }

let () =
  (* ===== A registry ===== *)
  line ("A1 names=" ^ strs_s Tool_loop.names);
  List.iteri
    (fun i (d : Tool_loop.definition) ->
      line
        ("A2." ^ string_of_int i ^ " " ^ esc d.name ^ "|" ^ esc d.id ^ "|"
        ^ esc d.description ^ "|" ^ opt d.codemode_description ^ "|"
        ^ esc d.permission_action ^ "|"
        ^ (match d.codemode with
           | Tool_loop.Direct -> "direct"
           | Tool_loop.Codemode -> "codemode"
           | Tool_loop.Full_codemode -> "full")
        ^ "|" ^ opt d.namespace ^ "|" ^ esc d.leaf_name ^ "|"
        ^ b2s d.idempotent ^ "|" ^ b2s d.pinned ^ "|" ^ ob d.async_ ^ "|"
        ^ ojson_s d.native ^ "|"
        ^ (match d.freeform with
           | None -> "-"
           | Some (Ai_freeform.Text f) -> "text:" ^ opt f
           | Some (Ai_freeform.Lark { grammar; field }) ->
               "lark:" ^ esc grammar ^ "|" ^ opt field
           | Some (Ai_freeform.Regex { pattern; field }) ->
               "regex:" ^ esc pattern ^ "|" ^ opt field)
        ^ "|" ^ esc (Tool_loop.qualified_path d)))
    Tool_loop.registry;
  List.iter
    (fun name ->
      line
        ("A3 find " ^ esc name ^ "="
        ^ (match Tool_loop.find name with
           | None -> "-"
           | Some d -> esc d.id ^ "|" ^ esc d.permission_action)))
    [ "bash"; "read"; "opencode_session_rename"; ""; "READ"; "shell" ];
  line ("A4 max_steps=" ^ esc Tool_loop.max_steps_prompt);
  line ("A5 interrupted=" ^ error_s Tool_loop.tools_interrupted);
  line ("A6 missing=" ^ error_s Tool_loop.result_missing);
  line ("A7 declined=" ^ error_s Tool_loop.declined_error);
  line ("A8 dismissed=" ^ error_s Tool_loop.dismissed_error);
  let hf = Tool_loop.host_failure "boom" in
  line
    ("A9 hf=" ^ esc hf.message ^ "|" ^ esc hf.type_ ^ "|"
    ^ ofields_s hf.metadata);
  let hf2 =
    Tool_loop.host_failure ~type_:"custom.x"
      ~metadata:[ ("k", int 3) ] "bang"
  in
  line
    ("A10 hf2=" ^ esc hf2.message ^ "|" ^ esc hf2.type_ ^ "|"
    ^ ofields_s hf2.metadata);
  let def =
    Tool_loop.definition ~name:"x" ~id:"i" ~description:"d"
      ~permission_action:"a" ~codemode:Tool_loop.Codemode ~pinned:true ()
  in
  line
    ("A11 def=" ^ esc def.name ^ "|" ^ opt def.namespace ^ "|"
    ^ esc def.leaf_name ^ "|" ^ b2s def.idempotent ^ "|" ^ b2s def.pinned
    ^ "|" ^ esc (Tool_loop.qualified_path def));

  (* ===== B json_to_string ===== *)
  let js tag j =
    line ("B " ^ tag ^ "=" ^ esc (Tool_loop.json_to_string j));
    line
      ("B " ^ tag ^ "i="
      ^ esc (Tool_loop.json_to_string ~indent:(Some 2) j))
  in
  js "null" Message.Null;
  js "true" (bool true);
  js "false" (bool false);
  js "int" (int (-42));
  js "f15" (Message.Float 1.5);
  js "fint" (Message.Float 2.0);
  js "fneg0" (Message.Float (-0.0));
  js "fbig" (Message.Float 1e15);
  js "fsmall" (Message.Float 0.00001);
  js "fprec" (Message.Float 123456789.25);
  js "finf" (Message.Float Float.infinity);
  js "fnan" (Message.Float Float.nan);
  js "str" (str "a\"b\\c\nd\re\tf\x01g\x1fh\xc3\xa9");
  js "emptyarr" (arr []);
  js "emptyobj" (obj []);
  js "nested"
    (obj
       [
         ("a", arr [ int 1; str "x"; obj [ ("b", bool true) ] ]);
         ("c", Message.Null);
       ]);
  js "arrnest" (arr [ arr [ int 1 ]; arr [] ]);

  (* ===== C invalid_arguments ===== *)
  let ia tag ?signature issues input =
    line
      ("C " ^ tag ^ "="
      ^ esc (Tool_loop.invalid_arguments ?signature "toolx" issues input))
  in
  ia "zero" [] (obj []);
  ia "one" [ ("path", "Missing key") ] (obj [ ("x", int 1) ]);
  ia "five"
    [
      ("a", "m1"); ("b", "m2"); ("c", "m3"); ("d", "m4"); ("e", "m5");
    ]
    (str "raw");
  ia "six"
    [
      ("a", "m1"); ("b", "m2"); ("c", "m3"); ("d", "m4"); ("e", "m5");
      ("f", "m6");
    ]
    (arr []);
  ia "seven"
    [
      ("a", "m1"); ("b", "m2"); ("c", "m3"); ("d", "m4"); ("e", "m5");
      ("f", "m6"); ("g", "m7");
    ]
    Message.Null;
  ia "sig" ~signature:"{ x: string }" [ ("x", "Missing key") ] (obj []);

  (* ===== D signatures + decoder ===== *)
  let sig_ctx codemode timeout join =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test" ~codemode
      ~codemode_shell_timeout:timeout ~subagent_join:join ()
  in
  List.iter
    (fun (tag, ctx) ->
      List.iter
        (fun name ->
          line
            ("D " ^ tag ^ " " ^ name ^ "="
            ^ esc (Tool_loop.expected_input_signature ctx name)))
        [ "shell"; "glob"; "grep"; "cd"; "read"; "" ])
    [
      ("plain", sig_ctx false false false);
      ("cm", sig_ctx true false false);
      ("cmt", sig_ctx true true false);
      ("cmj", sig_ctx true true true);
      ("join", sig_ctx false false true);
    ];
  (match Tool_loop.decoder_of "read" (arr []) with
   | Ok _ -> line "D dec-arr=ok"
   | Error m -> line ("D dec-arr=" ^ esc m));
  (match Tool_loop.decoder_of ~signature:"{ p: string }" "glob" (int 3) with
   | Ok _ -> line "D dec-int=ok"
   | Error m -> line ("D dec-int=" ^ esc m));

  (* ===== E settle basics ===== *)
  let c1 = mkcall "c1" "read" (obj [ ("path", str "a.txt") ]) in
  show "E1" (Tool_loop.settle c1 (Tool_loop.Completed { content = [ Message.ToolText { text = "hi" } ]; metadata = Some [ ("m", int 1) ]; output = Some (str "o") }));
  show "E2" (Tool_loop.failed c1 "tool.execution" "bad things");
  show "E3" (Tool_loop.settle c1 Tool_loop.Declined);
  show "E4" (Tool_loop.settle (mkcall "c2" "question" (obj [])) Tool_loop.Declined);
  let failed_meta =
    Tool_loop.failed_with_metadata c1 "tool.execution" "meta fail"
      (Some [ ("k", str "v") ])
  in
  show "E5" failed_meta;
  line ("E6 em=" ^ ofields_s (Tool_loop.error_metadata failed_meta));
  show "E7"
    (Tool_loop.with_error_metadata
       (Tool_loop.settle c1
          (Tool_loop.Completed
             { content = []; metadata = None; output = None }))
       (Some [ ("x", int 1) ]));
  show "E8"
    (Tool_loop.with_error_metadata (Tool_loop.failed c1 "t" "m") None);
  show "E9"
    (Tool_loop.settle
       (Tool_loop.call ~provider_executed:true ~id:"h1" ~name:"read"
          (arr [ int 1 ]))
       (Tool_loop.Failed Tool_loop.result_missing));
  show "E10"
    (Tool_loop.settle (mkcall "c3" "read" (str "raw"))
       (Tool_loop.Completed
          {
            content =
              [
                Message.ToolFile
                  { uri = "data:x"; mime = "image/png"; name = None };
              ];
            metadata = None;
            output = None;
          }));

  (* ===== F authorize / allows ===== *)
  reset_logs ();
  let ctx = base_ctx () in
  line ("F1 " ^ auth_signal ctx c1 ~action:"read" ~resources:[ "a.txt" ] ~save:(Some [ "a.txt" ]));
  dump_logs "F1";
  reset_logs ();
  let deny_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:(policy_of [ rule "read" "*" Permission.Deny ])
      ~ask:scripted_ask ()
  in
  line ("F2 " ^ auth_signal deny_ctx c1 ~action:"read" ~resources:[ "a.txt" ] ~save:(Some [ "a.txt" ]));
  line ("F3 allows=" ^ b2s (Tool_loop.allows deny_ctx ~action:"read" ~resources:[ "a.txt" ]));
  line ("F4 allows=" ^ b2s (Tool_loop.allows ctx ~action:"read" ~resources:[ "a.txt" ]));
  reset_logs ();
  ask_queue := [ (Permission.Once, None) ];
  let ask_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~ask:scripted_ask
      ~on_save:(fun a r -> save_log := !save_log @ [ esc a ^ ":" ^ esc r ])
      ()
  in
  line ("F5 " ^ auth_signal ask_ctx c1 ~action:"read" ~resources:[ "a.txt" ] ~save:(Some [ "a.txt" ]));
  dump_logs "F5";
  reset_logs ();
  ask_queue := [ (Permission.Always, None) ];
  line ("F6 " ^ auth_signal ask_ctx c1 ~action:"read" ~resources:[ "a.txt" ] ~save:(Some [ "a.txt"; "b.txt" ]));
  line ("F7 " ^ auth_signal ask_ctx c1 ~action:"read" ~resources:[ "b.txt" ] ~save:(Some [ "b.txt" ]));
  line ("F8 allows=" ^ b2s (Tool_loop.allows ask_ctx ~action:"read" ~resources:[ "a.txt" ]));
  dump_logs "F8";
  reset_logs ();
  ask_queue := [ (Permission.Always, None) ];
  line ("F9 " ^ auth_signal ask_ctx c1 ~action:"read" ~resources:[ "a.txt" ] ~save:None);
  dump_logs "F9";
  reset_logs ();
  ask_queue := [ (Permission.Reject, Some "use grep instead") ];
  line ("F10 " ^ auth_signal ask_ctx c1 ~action:"read" ~resources:[ "a.txt" ] ~save:(Some [ "a.txt" ]));
  line ("F11 declined=" ^ b2s !(ask_ctx.declined));
  reset_logs ();
  ask_queue := [ (Permission.Reject, None) ];
  line ("F12 " ^ auth_signal ask_ctx c1 ~action:"read" ~resources:[ "a.txt" ] ~save:(Some [ "a.txt" ]));
  line ("F13 declined=" ^ b2s !(ask_ctx.declined));
  line ("F14 " ^ auth_signal ask_ctx c1 ~action:"read" ~resources:[ "a.txt" ] ~save:(Some [ "a.txt" ]));
  Tool_loop.reset_declined ask_ctx;
  line ("F15 declined=" ^ b2s !(ask_ctx.declined));
  reset_logs ();
  let managed_deny =
    [
      {
        Permission.m_action = "tool.use";
        m_resource = "read:*";
        m_effect = "deny";
        m_message = "org says no";
      };
    ]
  in
  let mgmt_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~managed:managed_deny ~ask:scripted_ask ()
  in
  line ("F16 " ^ auth_signal mgmt_ctx c1 ~action:"read" ~resources:[ "a.txt" ] ~save:(Some [ "a.txt" ]));
  reset_logs ();
  let managed_ask =
    [
      {
        Permission.m_action = "experimental.tool.auto";
        m_resource = "read:*";
        m_effect = "deny";
        m_message = "";
      };
    ]
  in
  let mgmt_ask_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~managed:managed_ask ~ask:scripted_ask ()
  in
  ask_queue := [ (Permission.Once, None) ];
  line ("F17 " ^ auth_signal mgmt_ask_ctx c1 ~action:"read" ~resources:[ "a.txt" ] ~save:(Some [ "a.txt" ]));
  dump_logs "F17";
  reset_logs ();
  let mgmt_unattended =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~managed:managed_ask
      ~unattended:[ rule "*" "*" Permission.Allow ] ~ask:scripted_ask ()
  in
  line ("F18 " ^ auth_signal mgmt_unattended c1 ~action:"read" ~resources:[ "a.txt" ] ~save:(Some [ "a.txt" ]));
  reset_logs ();
  let managed_save_deny =
    [
      {
        Permission.m_action = "experimental.permission.save";
        m_resource = "read:*";
        m_effect = "deny";
        m_message = "";
      };
    ]
  in
  let save_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~managed:managed_save_deny ~ask:scripted_ask
      ~on_save:(fun a r -> save_log := !save_log @ [ esc a ^ ":" ^ esc r ])
      ()
  in
  ask_queue := [ (Permission.Always, None) ];
  line ("F19 " ^ auth_signal save_ctx c1 ~action:"read" ~resources:[ "a.txt" ] ~save:(Some [ "a.txt" ]));
  dump_logs "F19";
  reset_logs ();
  let unattended_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~unattended:[ rule "read" "a.txt" Permission.Allow ]
      ~ask:scripted_ask ()
  in
  line ("F20 " ^ auth_signal unattended_ctx c1 ~action:"read" ~resources:[ "a.txt" ] ~save:(Some [ "a.txt" ]));
  line ("F21 " ^ auth_signal unattended_ctx c1 ~action:"read" ~resources:[ "b.txt" ] ~save:(Some [ "b.txt" ]));
  reset_logs ();
  let wild_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:
        (policy_of
           [
             rule "read" "*.env" Permission.Ask;
             rule "read" "*" Permission.Allow;
             rule "shell" "printf *" Permission.Allow;
             rule "shell" "*" Permission.Deny;
           ])
      ~ask:scripted_ask ()
  in
  line ("F22 " ^ auth_signal wild_ctx c1 ~action:"read" ~resources:[ "x.env" ] ~save:(Some [ "x.env" ]));
  line ("F23 " ^ auth_signal wild_ctx c1 ~action:"shell" ~resources:[ "printf hi" ] ~save:(Some [ "*" ]));
  line ("F24 " ^ auth_signal wild_ctx c1 ~action:"shell" ~resources:[ "rm -rf /" ] ~save:(Some [ "*" ]));
  line ("F25 " ^ auth_signal wild_ctx c1 ~action:"artifact_publish" ~resources:[ "dest:public" ] ~save:(Some [ "dest:public" ]));
  ask_queue := [ (Permission.Once, None) ];
  line ("F26 " ^ auth_signal wild_ctx c1 ~action:"artifact_publish" ~resources:[ "dest:public" ] ~save:(Some [ "dest:public" ]));
  dump_logs "F26";
  reset_logs ();
  let win_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:(policy_of [ rule "read" "c:/x.txt" Permission.Allow ])
      ~ask:scripted_ask ()
  in
  line ("F27 " ^ auth_signal win_ctx c1 ~action:"read" ~resources:[ "C:/X.TXT" ] ~save:(Some [ "C:/X.TXT" ]));
  line ("F28 " ^ auth_signal win_ctx c1 ~action:"read" ~resources:[ "c:\\x.txt" ] ~save:(Some [ "c:\\x.txt" ]));
  reset_logs ();
  let scoped_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~permission_scope:"proj1" ~ask:scripted_ask ()
  in
  ask_queue := [ (Permission.Once, None) ];
  line ("F29 " ^ auth_signal scoped_ctx c1 ~action:"read" ~resources:[ "a.txt" ] ~save:(Some [ "a.txt" ]));
  dump_logs "F29";
  reset_logs ();
  let saved_ref = ref [ ("read", "a.txt") ] in
  let saved_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~saved:saved_ref ~ask:scripted_ask ()
  in
  line ("F30 " ^ auth_signal saved_ctx c1 ~action:"read" ~resources:[ "a.txt" ] ~save:(Some [ "a.txt" ]));
  line ("F31 allows=" ^ b2s (Tool_loop.allows saved_ctx ~action:"read" ~resources:[ "a.txt" ]));
  line ("F32 allows=" ^ b2s (Tool_loop.allows saved_ctx ~action:"read" ~resources:[ "b.txt" ]));
  (* default ask rejects with feedback *)
  reset_logs ();
  let default_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test" ()
  in
  show "F33" (run default_ctx "c1" "read" (obj [ ("path", str "a.txt") ]));
  (* managed_fn dynamic *)
  reset_logs ();
  let mgmt_flag = ref false in
  let dyn_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all
      ~managed_fn:(fun () -> if !mgmt_flag then managed_deny else [])
      ~ask:scripted_ask ()
  in
  line ("F34 " ^ auth_signal dyn_ctx c1 ~action:"read" ~resources:[ "a.txt" ] ~save:(Some [ "a.txt" ]));
  mgmt_flag := true;
  line ("F35 " ^ auth_signal dyn_ctx c1 ~action:"read" ~resources:[ "a.txt" ] ~save:(Some [ "a.txt" ]));
  (* deny with message reason via policy request message: deny_ctx blocked reason None *)
  line ("F36 has_deny=" ^ b2s (Permission.has_deny (policy_of [ rule "shell" "*" Permission.Deny ]) "shell"));
  line ("F37 has_deny=" ^ b2s (Permission.has_deny allow_all "shell"));

  (* ===== G read ===== *)
  reset_logs ();
  let ctx = base_ctx () in
  show_result "G1" (run ctx "c1" "read" (obj [ ("path", str "a.txt") ]));
  show "G2" (run ctx "c1" "read" (obj [ ("path", str "a.txt"); ("offset", int 2) ]));
  show "G3" (run ctx "c1" "read" (obj [ ("path", str "a.txt"); ("offset", int 5) ]));
  show "G4" (run ctx "c1" "read" (obj [ ("path", str "a.txt"); ("offset", int (-3)) ]));
  show "G5" (run ctx "c1" "read" (obj [ ("path", str "a.txt"); ("offset", Message.Float 2.0) ]));
  show "G6" (run ctx "c1" "read" (obj [ ("path", str "a.txt"); ("offset", Message.Float 2.5) ]));
  show "G7" (run ctx "c1" "read" (obj [ ("offset", str "x") ]));
  show "G8" (run ctx "c1" "read" (obj [ ("path", int 7) ]));
  show "G9" (run ctx "c1" "read" (obj [ ("path", str "a.txt"); ("limit", int 0) ]));
  show "G10" (run ctx "c1" "read" (obj [ ("path", str "a.txt"); ("limit", int (-1)) ]));
  show "G11" (run ctx "c1" "read" (arr []));
  show "G12" (run ctx "c1" "read" (obj [ ("path", str "nope.txt") ]));
  show "G13" (run ctx "c1" "read" (obj [ ("path", str "big.txt") ]));
  show "G14" (run ctx "c1" "read" (obj [ ("path", str "empty.txt") ]));
  show "G15" (run ctx "c1" "read" (obj [ ("path", str "over.txt") ]));
  let cm_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~codemode:true ~ask:scripted_ask ()
  in
  show "G16" (run cm_ctx "c1" "read" (obj [ ("path", str "over.txt") ]));
  show "G17" (run ctx "c1" "read" (obj [ ("path", str "dir") ]));
  show "G18" (run ctx "c1" "read" (obj [ ("path", str "emptydir") ]));
  show "G19" (run ctx "c1" "read" (obj [ ("path", str "dirnext"); ("offset", int 1) ]));
  show "G20" (run ctx "c1" "read" (obj [ ("path", str "img.png") ]));
  show "G21" (run ctx "c1" "read" (obj [ ("path", str "imgbad.png") ]));
  show "G22" (run ctx "c1" "read" (obj [ ("path", str "imgunavail.png") ]));
  show "G23" (run ctx "c1" "read" (obj [ ("path", str "imgbig.png") ]));
  show "G24" (run ctx "c1" "read" (obj [ ("path", str "doc.pdf") ]));
  show "G25" (run ctx "c1" "read" (obj [ ("path", str "audio.mp3") ]));
  show "G26" (run ctx "c1" "read" (obj [ ("path", str "hint.txt") ]));
  let hint_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~ask:scripted_ask ()
  in
  ask_queue := [ (Permission.Once, None); (Permission.Once, None) ];
  show "G27" (run hint_ctx "c1" "read" (obj [ ("path", str "hint.txt") ]));
  dump_logs "G27";
  reset_logs ();
  show "G28" (run ctx "c1" "read" (obj [ ("path", str "/ext/a.txt") ]));
  let ext_deny_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:(policy_of [ rule "external_directory" "*" Permission.Deny; rule "*" "*" Permission.Allow ])
      ~ask:scripted_ask ()
  in
  show "G29" (run ext_deny_ctx "c1" "read" (obj [ ("path", str "/ext/a.txt") ]));
  reset_logs ();
  let discover_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~instruction_discover:(fun (info : Tool_read.discover_info) ->
        discover_log :=
          !discover_log
          @ [
              esc info.absolute ^ "|" ^ b2s info.is_directory ^ "|"
              ^ b2s info.external_;
            ])
      ()
  in
  show "G30" (run discover_ctx "c1" "read" (obj [ ("path", str "dir") ]));
  show "G31" (run discover_ctx "c1" "read" (obj [ ("path", str "/ext/a.txt") ]));
  show "G32" (run discover_ctx "c1" "read" (obj [ ("path", str "nope.txt") ]));
  dump_logs "G32";
  reset_logs ();
  let skill1 : Instructions.skill =
    {
      id = "s1";
      name = "Skill One";
      description = None;
      autoinvoke = None;
      path = "skill://s1";
      content = "# Skill\nbody text";
      files = [ ("SKILL.md", "# Skill\nbody text"); ("notes.md", "note body") ];
      origin_server = None;
    }
  in
  let skill_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~skill_resolve:(fun id ->
        if id = "s1" then Ok (Some skill1) else Ok None)
      ()
  in
  show "G33" (run skill_ctx "c1" "read" (obj [ ("path", str "skill://s1/SKILL.md") ]));
  show "G34" (run skill_ctx "c1" "read" (obj [ ("path", str "skill://s1/notes.md") ]));
  show "G35" (run skill_ctx "c1" "read" (obj [ ("path", str "skill://s1/missing.md") ]));
  show "G36" (run skill_ctx "c1" "read" (obj [ ("path", str "skill://nope/SKILL.md") ]));
  show "G37" (run ctx "c1" "read" (obj [ ("path", str "skill://s1/SKILL.md") ]));
  let disk_skill_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~skill_resolve:(fun _ ->
        Ok (Some { skill1 with path = "/skills/s1/SKILL.md" }))
      ()
  in
  show "G38" (run disk_skill_ctx "c1" "read" (obj [ ("path", str "skill://s1/SKILL.md") ]));

  (* ===== H glob ===== *)
  reset_logs ();
  show_result "H1" (run ctx "c1" "glob" (obj [ ("pattern", str "*.txt") ]));
  show "H2" (run ctx "c1" "glob" (obj [ ("pattern", str "*.none") ]));
  show "H3" (run ctx "c1" "glob" (obj [ ("pattern", str "many"); ("limit", int 2) ]));
  show "H4" (run ctx "c1" "glob" (obj [ ("pattern", str "many"); ("limit", int 10) ]));
  show "H5" (run ctx "c1" "glob" (obj [ ("pattern", str "hidden"); ("hidden", bool true) ]));
  show "H6" (run ctx "c1" "glob" (obj [ ("pattern", str "hidden") ]));
  show "H7" (run ctx "c1" "glob" (obj []));
  show "H8" (run ctx "c1" "glob" (obj [ ("pattern", int 3) ]));
  show "H9" (run ctx "c1" "glob" (obj [ ("pattern", str "*.txt"); ("limit", int 0) ]));
  show "H10" (run ctx "c1" "glob" (obj [ ("pattern", str "*.txt"); ("limit", Message.Float 2.0) ]));
  show "H11" (run ctx "c1" "glob" (obj [ ("pattern", str "*.txt"); ("path", str "missingdir") ]));
  show "H12" (run ctx "c1" "glob" (str "x"));
  show "H13" (run ctx "c1" "glob" (obj [ ("pattern", str "*.txt"); ("hidden", str "yes") ]));
  reset_logs ();
  let glob_ask_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~ask:scripted_ask ()
  in
  ask_queue := [ (Permission.Once, None) ];
  show "H14" (run glob_ask_ctx "c1" "glob" (obj [ ("pattern", str "*.txt"); ("path", str "src"); ("limit", int 5) ]));
  dump_logs "H14";
  reset_logs ();
  show "H15" (run ctx "c1" "glob" (obj [ ("pattern", str "*.txt"); ("path", str "/ext") ]));

  (* ===== I grep ===== *)
  reset_logs ();
  show_result "I1" (run ctx "c1" "grep" (obj [ ("pattern", str "needle") ]));
  show "I2" (run ctx "c1" "grep" (obj [ ("pattern", str "nomatch") ]));
  show "I3" (run ctx "c1" "grep" (obj [ ("pattern", str "Case") ]));
  show "I4" (run ctx "c1" "grep" (obj [ ("pattern", str "Case"); ("caseSensitive", bool true) ]));
  show "I5" (run ctx "c1" "grep" (obj [ ("pattern", str "needle"); ("limit", int 1) ]));
  show "I6" (run ctx "c1" "grep" (obj [ ("pattern", str "") ]));
  show "I7" (run ctx "c1" "grep" (obj [ ("pattern", str "[bad") ]));
  show "I8" (run ctx "c1" "grep" (obj [ ("pattern", str "needle"); ("path", str "missingdir") ]));
  show "I9" (run ctx "c1" "grep" (obj [ ("pattern", str "needle"); ("limit", int 0) ]));
  show "I10" (run ctx "c1" "grep" (obj [ ("pattern", str "needle"); ("literal", int 1) ]));
  reset_logs ();
  ask_queue := [ (Permission.Once, None) ];
  show "I11" (run glob_ask_ctx "c1" "grep" (obj [ ("pattern", str "needle"); ("include", str "*.txt"); ("literal", bool true) ]));
  dump_logs "I11";

  (* ===== J edit/write ===== *)
  reset_logs ();
  let fmt = Formatter.create () in
  let fmt_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~formatter:fmt ~ask:scripted_ask ()
  in
  show_result "J1" (run ctx "c1" "edit" (obj [ ("path", str "a.txt"); ("oldString", str "hello"); ("newString", str "goodbye") ]));
  show "J2" (run ctx "c1" "edit" (obj [ ("path", str "b.txt"); ("oldString", str "one"); ("newString", str "two") ]));
  show "J3" (run ctx "c1" "edit" (obj [ ("path", str "b.txt"); ("oldString", str "one"); ("newString", str "two"); ("replaceAll", bool true) ]));
  show "J4" (run ctx "c1" "edit" (obj [ ("path", str "a.txt"); ("oldString", str "zzz"); ("newString", str "yyy") ]));
  show "J5" (run ctx "c1" "edit" (obj [ ("path", str "a.txt"); ("oldString", str "missing old"); ("newString", str "hello needle\nsecond") ]));
  let noallow_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:(policy_of [ rule "edit" "*" Permission.Allow; rule "read" "*" Permission.Deny ])
      ~ask:scripted_ask ()
  in
  show "J6" (run noallow_ctx "c1" "edit" (obj [ ("path", str "a.txt"); ("oldString", str "missing old"); ("newString", str "hello needle\nsecond") ]));
  show "J7" (run ctx "c1" "edit" (obj [ ("path", str "a.txt"); ("oldString", str "hello"); ("newString", str "hello") ]));
  show "J8" (run ctx "c1" "edit" (obj [ ("path", str "a.txt"); ("oldString", str ""); ("newString", str "x") ]));
  show "J9" (run ctx "c1" "edit" (obj [ ("path", str "nope.txt"); ("oldString", str "a"); ("newString", str "b") ]));
  show "J10" (run ctx "c1" "edit" (obj [ ("path", str "dir"); ("oldString", str "a"); ("newString", str "b") ]));
  show "J11" (run ctx "c1" "edit" (obj [ ("path", str "a.txt"); ("oldString", str "hello") ]));
  show "J12" (run ctx "c1" "edit" (obj [ ("path", str "a.txt"); ("oldString", str "hello"); ("newString", str "hi"); ("replaceAll", str "yes") ]));
  show "J13" (run fmt_ctx "c1" "edit" (obj [ ("path", str "a.txt"); ("oldString", str "second"); ("newString", str "third") ]));
  line ("J13 fmt=" ^ strs_s fmt.calls);
  show "J14" (run ctx "c1" "edit" (obj [ ("path", str "/ext/a.txt"); ("oldString", str "hello"); ("newString", str "hi") ]));
  reset_logs ();
  ask_queue := [ (Permission.Once, None); (Permission.Once, None) ];
  show "J15" (run glob_ask_ctx "c1" "edit" (obj [ ("path", str "/ext/a.txt"); ("oldString", str "hello"); ("newString", str "hi") ]));
  dump_logs "J15";
  show_result "J16" (run ctx "c1" "write" (obj [ ("path", str "new.txt"); ("content", str "fresh\n") ]));
  show "J17" (run ctx "c1" "write" (obj [ ("path", str "a.txt"); ("content", str "overwritten\n") ]));
  show "J18" (run ctx "c1" "write" (obj [ ("path", str "dir"); ("content", str "x") ]));
  show "J19" (run ctx "c1" "write" (obj [ ("path", str "new.txt") ]));
  show "J20" (run ctx "c1" "write" (obj [ ("path", str "/ext/new.txt"); ("content", str "x") ]));
  reset_logs ();
  ask_queue := [ (Permission.Once, None) ];
  show "J21" (run glob_ask_ctx "c1" "write" (obj [ ("path", str "new.txt"); ("content", str "fresh\n") ]));
  dump_logs "J21";

  (* ===== K patch ===== *)
  reset_logs ();
  show_result "K1" (run ctx "c1" "patch" (obj [ ("patchText", str "*** Begin Patch\n*** Add File: hello.txt\n+Hello world\n*** End Patch") ]));
  show "K2" (run ctx "c1" "patch" (obj [ ("patchText", str "*** Begin Patch\n*** Update File: a.txt\n@@\n hello needle\n-second\n+third\n*** End Patch") ]));
  show "K3" (run ctx "c1" "patch" (obj [ ("patchText", str "*** Begin Patch\n*** Update File: a.txt\n*** Move to: moved.txt\n@@\n-second\n+third\n*** End Patch") ]));
  show "K4" (run ctx "c1" "patch" (obj [ ("patchText", str "*** Begin Patch\n*** Delete File: b.txt\n*** End Patch") ]));
  show "K5" (run ctx "c1" "patch" (obj [ ("patchText", str "*** Begin Patch\n*** Delete File: nope.txt\n*** End Patch") ]));
  show "K6" (run ctx "c1" "patch" (obj [ ("patchText", str "*** Begin Patch\n*** Update File: a.txt\n@@\n-missing line\n+new\n*** End Patch") ]));
  show "K7" (run ctx "c1" "patch" (obj [ ("patchText", str "") ]));
  show "K8" (run ctx "c1" "patch" (obj [ ("patchText", str "*** Begin Patch\n*** End Patch") ]));
  show "K9" (run ctx "c1" "patch" (obj [ ("patchText", str "*** Add File: x\n+y\n*** End Patch") ]));
  show "K10" (run ctx "c1" "patch" (obj [ ("patchText", str "*** Begin Patch\n*** Add File: x\n+y") ]));
  show "K11" (run ctx "c1" "patch" (obj [ ("patchText", str "*** Begin Patch\n*** Bogus File: x\n*** End Patch") ]));
  show "K12" (run ctx "c1" "patch" (obj [ ("patchText", str "*** Begin Patch\n*** Update File: a.txt\n*** End Patch") ]));
  show "K13" (run ctx "c1" "patch" (obj [ ("patchText", str "*** Begin Patch\n*** Add File: n1.txt\n+one\n*** Update File: b.txt\n@@\n-one\n+uno\n*** Delete File: a.txt\n*** End Patch") ]));
  show "K14" (run ctx "c1" "patch" (obj [ ("patchText", str "*** Begin Patch\n*** Update File: nope.txt\n@@\n-a\n+b\n*** End Patch") ]));
  show "K15" (run ctx "c1" "patch" (obj []));
  reset_logs ();
  ask_queue := [ (Permission.Once, None) ];
  show "K16" (run glob_ask_ctx "c1" "patch" (obj [ ("patchText", str "*** Begin Patch\n*** Update File: a.txt\n@@\n-second\n+third\n*** End Patch") ]));
  dump_logs "K16";
  reset_logs ();
  ask_queue := [ (Permission.Once, None); (Permission.Once, None) ];
  show "K17" (run glob_ask_ctx "c1" "patch" (obj [ ("patchText", str "*** Begin Patch\n*** Add File: /ext/new.txt\n+x\n*** End Patch") ]));
  dump_logs "K17";
  show "K18" (run fmt_ctx "c1" "patch" (obj [ ("patchText", str "*** Begin Patch\n*** Add File: f.txt\n+x\n*** End Patch") ]));
  line ("K18 fmt=" ^ strs_s fmt.calls);

  (* ===== L shell ===== *)
  reset_logs ();
  show_result "L1" (run ctx "c1" "shell" (obj [ ("command", str "printf hi") ]));
  show "L2" (run ctx "c1" "shell" (obj [ ("command", str "printf out; exit 3") ]));
  show "L3" (run ctx "c1" "shell" (obj [ ("command", str "true") ]));
  show "L4" (run ctx "c1" "shell" (obj [ ("command", str "false") ]));
  show "L5" (run ctx "c1" "shell" (obj [ ("command", str "sigterm") ]));
  show "L6" (run ctx "c1" "shell" (obj [ ("command", str "sigunknown") ]));
  show "L7" (run ctx "c1" "shell" (obj [ ("command", str "timeoutcmd"); ("timeout", int 5000) ]));
  show "L8" (run ctx "c1" "shell" (obj [ ("command", str "timeoutcmd"); ("timeout", int 999999999) ]));
  show "L9" (run ctx "c1" "shell" (obj [ ("command", str "timeoutcmd") ]));
  show "L10" (run ctx "c1" "shell" (obj [ ("command", str "timeoutcmd"); ("timeout", int 0) ]));
  show "L11" (run ctx "c1" "shell" (obj [ ("command", str "timeoutcmd"); ("timeout", int 1500) ]));
  let cm_timeout_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~codemode:true ~codemode_shell_timeout:true
      ~ask:scripted_ask ()
  in
  show "L12" (run cm_timeout_ctx "c1" "shell" (obj [ ("command", str "timeoutcmd"); ("timeout", int 999999999) ]));
  show "L13" (run cm_timeout_ctx "c1" "shell" (obj [ ("command", str "timeoutcmd") ]));
  let cm_ctx2 =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~codemode:true ~ask:scripted_ask ()
  in
  show "L14" (run cm_ctx2 "c1" "shell" (obj [ ("command", str "timeoutcmd"); ("timeout", int 999999999) ]));
  show "L15" (run ctx "c1" "shell" (obj [ ("command", str "timeoutcmd"); ("timeout", int 7000); ("background", bool true) ]));
  let join_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~subagent_join:true ~ask:scripted_ask ()
  in
  show "L16" (run join_ctx "c1" "shell" (obj [ ("command", str "timeoutcmd"); ("persistent", bool true) ]));
  show "L17" (run join_ctx "c1" "shell" (obj [ ("command", str "persistcmd"); ("persistent", bool true) ]));
  let auto_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~subagent_join:true ~automation:true
      ~ask:scripted_ask ()
  in
  show "L18" (run auto_ctx "c1" "shell" (obj [ ("command", str "persistcmd"); ("persistent", bool true) ]));
  show "L19" (run ctx "c1" "shell" (obj [ ("command", str "sleepbg"); ("background", bool true) ]));
  let wait_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~wait_offered:true ~ask:scripted_ask ()
  in
  show "L20" (run wait_ctx "c1" "shell" (obj [ ("command", str "sleepbg"); ("background", bool true) ]));
  show "L21" (run ctx "c1" "shell" (obj [ ("command", str "interruptme") ]));
  show "L22" (run ctx "c1" "shell" (obj [ ("command", str "sysraise") ]));
  show "L23" (run ctx "c1" "shell" (obj [ ("command", str "unixraise") ]));
  show "L24" (run ctx "c1" "shell" (obj [ ("command", str "bigout") ]));
  let out_ctx =
    let output =
      Tool_output.with_limits ~max_lines:3 ~max_bytes:100000
        (Tool_output.create ~data:"/data" ())
    in
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~tool_output:output ~ask:scripted_ask ()
  in
  show "L25" (run out_ctx "c1" "shell" (obj [ ("command", str "bigout") ]));
  let env_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~shell_env:(fun () -> [ ("FOO", "bar"); ("BAZ", "qux") ])
      ()
  in
  show "L26" (run env_ctx "c1" "shell" (obj [ ("command", str "envcmd") ]));
  show "L27" (run ctx "c1" "shell" (obj [ ("command", str "envcmd") ]));
  let fish_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~shell_select:(Shell_select.create "fish")
      ~ask:scripted_ask ()
  in
  show "L28" (run fish_ctx "c1" "shell" (obj [ ("command", str "shellcmd") ]));
  show "L29" (run ctx "c1" "shell" (obj [ ("command", str "shellcmd") ]));
  show "L30" (run ctx "c1" "shell" (obj [ ("command", str "printf hi"); ("workdir", str "missingdir") ]));
  show "L31" (run ctx "c1" "shell" (obj [ ("command", str "printf hi"); ("workdir", str "a.txt") ]));
  show "L32" (run ctx "c1" "shell" (obj [ ("command", str "printf hi"); ("workdir", str "/ext") ]));
  show "L33" (run ctx "c1" "shell" (obj []));
  show "L34" (run ctx "c1" "shell" (obj [ ("command", str "printf hi"); ("timeout", int (-5)) ]));
  show "L35" (run ctx "c1" "shell" (obj [ ("command", str "printf hi"); ("background", str "yes") ]));
  show "L36" (run ctx "c1" "shell" (arr []));
  reset_logs ();
  ask_queue := [ (Permission.Once, None) ];
  show "L37" (run glob_ask_ctx "c1" "shell" (obj [ ("command", str "opaque cmd") ]));
  dump_logs "L37";
  reset_logs ();
  let shell_deny_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:(policy_of [ rule "shell" "rm *" Permission.Deny; rule "*" "*" Permission.Allow ])
      ~ask:scripted_ask ()
  in
  show "L38" (run shell_deny_ctx "c1" "shell" (obj [ ("command", str "opaque cmd") ]));
  show "L39" (run shell_deny_ctx "c1" "shell" (obj [ ("command", str "printf hi") ]));
  Session_execution.mark_interrupted "ses_test";
  show "L40" (run ctx "c1" "shell" (obj [ ("command", str "printf hi") ]));
  let fresh_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_other"
      ~policy:allow_all ~ask:scripted_ask ()
  in
  show "L41" (run fresh_ctx "c1" "shell" (obj [ ("command", str "printf hi") ]));
  Provider_transport.interrupted_flag := true;
  show "L42" (run fresh_ctx "c1" "shell" (obj [ ("command", str "printf hi") ]));
  Provider_transport.interrupted_flag := false;
  Session_execution.clear_interrupted ();

  (* ===== M question ===== *)
  reset_logs ();
  let q_input =
    obj
      [
        ( "questions",
          arr
            [
              obj
                [
                  ("question", str "Pick one?");
                  ("header", str "Pick");
                  ( "options",
                    arr
                      [
                        obj [ ("label", str "A"); ("description", str "first") ];
                        obj [ ("label", str "B"); ("description", str "second") ];
                      ] );
                ];
              obj
                [
                  ("question", str "Pick many?");
                  ("header", str "Many");
                  ("options", arr [ obj [ ("label", str "X"); ("description", str "x") ] ]);
                  ("multiple", bool true);
                ];
            ] );
      ]
  in
  let form_s (r : Tool_task.Question.form_request) =
    esc r.session_id ^ "|" ^ esc r.title ^ "|"
    ^ json_s (Tool_loop.message_of_json r.metadata) ^ "|"
    ^ "["
    ^ String.concat ";"
        (List.map
           (fun (f : Tool_task.Question.field) ->
             esc f.key ^ "|" ^ esc f.title ^ "|" ^ esc f.description ^ "|"
             ^ esc f.type_ ^ "|"
             ^ "["
             ^ String.concat ";"
                 (List.map
                    (fun (v, l, d) -> esc v ^ ":" ^ esc l ^ ":" ^ esc d)
                    f.options)
             ^ "]|" ^ b2s f.custom)
           r.fields)
    ^ "]"
  in
  let question_ctx answer =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~message_id:"msg_test" ~policy:allow_all ~ask:scripted_ask
      ~question_ask:(fun req ->
        handler_log := !handler_log @ [ form_s req ];
        answer)
      ()
  in
  let qctx =
    question_ctx
      (Tool_task.Question.Answered
         [
           ("q0", Tool_task.Question.Single "A");
           ("q1", Tool_task.Question.Multiple [ "X"; "Y" ]);
         ])
  in
  show_result "M1" (run qctx "c1" "question" q_input);
  dump_logs "M1";
  reset_logs ();
  let qctx2 = question_ctx (Tool_task.Question.Answered []) in
  show "M2" (run qctx2 "c1" "question" q_input);
  let qctx3 =
    question_ctx (Tool_task.Question.Cancelled (Some "not now"))
  in
  show "M3" (run qctx3 "c1" "question" q_input);
  line ("M3 declined=" ^ b2s !(qctx3.declined));
  let qctx4 = question_ctx (Tool_task.Question.Cancelled None) in
  show "M4" (run qctx4 "c1" "question" q_input);
  line ("M4 declined=" ^ b2s !(qctx4.declined));
  show "M5" (run ctx "c1" "question" q_input);
  line ("M5 declined=" ^ b2s !(ctx.declined));
  Tool_loop.reset_declined ctx;
  show "M6" (run qctx "c1" "question" (obj []));
  show "M7" (run qctx "c1" "question" (obj [ ("questions", arr []) ]));
  show "M8" (run qctx "c1" "question" (obj [ ("questions", arr [ obj [ ("question", str "Q?") ] ]) ]));
  show "M9" (run qctx "c1" "question" (obj [ ("questions", arr [ obj [ ("question", str "Q?"); ("header", str "H"); ("options", arr [ obj [ ("description", str "d") ] ]); ("multiple", str "yes") ] ]) ]));
  show "M10" (run qctx "c1" "question" (arr []));
  let qdeny_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:(policy_of [ rule "question" "*" Permission.Deny ])
      ~ask:scripted_ask
      ~question_ask:(fun _ -> Tool_task.Question.Answered [])
      ()
  in
  show "M11" (run qdeny_ctx "c1" "question" q_input);
  reset_logs ();
  let qcm_ctx =
    let c =
      Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
        ~message_id:"msg_test" ~policy:allow_all ~codemode:true
        ~ask:scripted_ask
        ~question_ask:(fun req ->
          handler_log := !handler_log @ [ form_s req ];
          Tool_task.Question.Answered [])
        ()
    in
    c.parent_call_id := Some "parent1";
    c
  in
  show "M12" (run qcm_ctx "c1" "question" q_input);
  dump_logs "M12";
  reset_logs ();
  let qcm_ctx2 =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~codemode:true ~ask:scripted_ask
      ~question_ask:(fun req ->
        handler_log := !handler_log @ [ form_s req ];
        Tool_task.Question.Answered [])
      ()
  in
  show "M13" (run qcm_ctx2 "c1" "question" q_input);
  dump_logs "M13";

  (* ===== N todowrite ===== *)
  reset_logs ();
  let todo_input =
    obj
      [
        ( "todos",
          arr
            [
              obj [ ("content", str "first task"); ("status", str "completed") ];
              obj [ ("content", str "second \"quoted\""); ("status", str "in_progress") ];
              obj [ ("content", str "third"); ("status", str "pending") ];
              obj [ ("content", str "fourth"); ("status", str "cancelled") ];
            ] );
      ]
  in
  show_result "N1" (run ctx "c1" "todowrite" todo_input);
  show "N2" (run ctx "c1" "todowrite" (obj [ ("todos", arr []) ]));
  show "N3" (run ctx "c1" "todowrite" (obj [ ("todos", arr [ obj [ ("content", str "x"); ("status", str "bogus") ] ]) ]));
  show "N4" (run ctx "c1" "todowrite" (obj [ ("todos", arr [ obj [ ("status", str "pending") ] ]) ]));
  show "N5" (run ctx "c1" "todowrite" (obj [ ("todos", str "x") ]));
  show "N6" (run ctx "c1" "todowrite" (obj []));
  show "N7" (run ctx "c1" "todowrite" (int 5));
  let todo_off_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~todo_enabled:false ~ask:scripted_ask ()
  in
  show "N8" (run todo_off_ctx "c1" "todowrite" todo_input);
  let todo_on_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~todo_enabled:true ~ask:scripted_ask ()
  in
  show "N9" (run todo_on_ctx "c1" "todowrite" todo_input);
  let todo_deny_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:(policy_of [ rule "todowrite" "*" Permission.Deny ])
      ~ask:scripted_ask ()
  in
  show "N10" (run todo_deny_ctx "c1" "todowrite" todo_input);
  let todo_state_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask ()
  in
  show "N11" (run todo_state_ctx "c1" "todowrite" todo_input);
  show "N12" (run todo_state_ctx "c1" "todowrite" (obj [ ("todos", arr [ obj [ ("content", str "only"); ("status", str "pending") ] ]) ]));
  line
    ("N12 state="
    ^ json_s
        (Tool_loop.message_of_json
           (Tool_task.Todo.todos_to_json todo_state_ctx.todo_state.current)));

  (* ===== O subagent ===== *)
  reset_logs ();
  let sub_input =
    obj
      [
        ("agent", str "general");
        ("description", str "do thing");
        ("prompt", str "please do it");
      ]
  in
  let sub_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~progress:(fun ~id metadata ->
        progress_log := !progress_log @ [ esc id ^ ":" ^ fields_s metadata ])
      ~subagent_handler:(fun (input, progress) ->
        handler_log := !handler_log @ [ "sub:" ^ json_s input ];
        progress [ ("status", str "running") ];
        Ok ("child done", Some (obj [ ("sessionID", str "ses_child") ]), Some [ ("k", int 1) ]))
      ()
  in
  show_result "O1" (run sub_ctx "c1" "subagent" sub_input);
  dump_logs "O1";
  reset_logs ();
  show "O2" (run ctx "c1" "subagent" sub_input);
  let sub_err_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~subagent_handler:(fun _ ->
        Error
          (Tool_loop.host_failure ~type_:"provider.auth"
             ~metadata:[ ("code", int 401) ] "auth failed"))
      ()
  in
  show "O3" (run sub_err_ctx "c1" "subagent" sub_input);
  show "O4" (run sub_ctx "c1" "subagent" (obj [ ("description", str "d") ]));
  show "O5" (run sub_ctx "c1" "subagent" (obj [ ("agent", str "g"); ("description", str "d"); ("prompt", str "p"); ("sessionID", str "xyz") ]));
  show "O6" (run sub_ctx "c1" "subagent" (obj [ ("agent", str "g"); ("description", str "d"); ("prompt", str "p"); ("model", str ""); ("sessionID", str "") ]));
  show "O7" (run sub_ctx "c1" "subagent" (obj [ ("agent", str "g"); ("description", str "d"); ("prompt", str "p"); ("model", int 3) ]));
  show "O8" (run sub_ctx "c1" "subagent" (arr []));

  (* ===== P webfetch ===== *)
  reset_logs ();
  show_result "P1" (run ctx "c1" "webfetch" (obj [ ("url", str "https://example.com/page") ]));
  show "P2" (run ctx "c1" "webfetch" (obj [ ("url", str "https://example.com/page"); ("format", str "text") ]));
  show "P3" (run ctx "c1" "webfetch" (obj [ ("url", str "https://example.com/page"); ("format", str "html") ]));
  show "P4" (run ctx "c1" "webfetch" (obj [ ("url", str "https://example.com/page"); ("format", str "xml") ]));
  show "P5" (run ctx "c1" "webfetch" (obj [ ("url", str "https://example.com/page"); ("timeout", int 0) ]));
  show "P6" (run ctx "c1" "webfetch" (obj [ ("url", str "https://example.com/page"); ("timeout", int 121) ]));
  show "P7" (run ctx "c1" "webfetch" (obj [ ("url", str "https://example.com/page"); ("timeout", str "x") ]));
  show "P8" (run ctx "c1" "webfetch" (obj [ ("url", str "https://example.com/page"); ("timeout", Message.Float 1.5) ]));
  show "P9" (run ctx "c1" "webfetch" (obj [ ("url", str "https://example.com/page"); ("timeout", Message.Float Float.infinity) ]));
  show "P10" (run ctx "c1" "webfetch" (obj [ ("url", str "example.com/page") ]));
  show "P11" (run ctx "c1" "webfetch" (obj [ ("url", str "ftp://example.com/x") ]));
  show "P12" (run ctx "c1" "webfetch" (obj [ ("url", str "https://user:pass@example.com/") ]));
  show "P13" (run ctx "c1" "webfetch" (obj [ ("url", str "https://example.com:99999/") ]));
  show "P14" (run ctx "c1" "webfetch" (obj [ ("url", str "https://example.com/img") ]));
  show "P15" (run ctx "c1" "webfetch" (obj [ ("url", str "https://example.com/bin") ]));
  show "P16" (run ctx "c1" "webfetch" (obj [ ("url", str "https://example.com/big") ]));
  show "P17" (run ctx "c1" "webfetch" (obj [ ("url", str "https://example.com/slow") ]));
  show "P18" (run ctx "c1" "webfetch" (obj [ ("url", str "https://example.com/forbidden") ]));
  show "P19" (run ctx "c1" "webfetch" (obj [ ("url", str "https://other.example/x") ]));
  show "P20" (run ctx "c1" "webfetch" (obj [ ("url", str "https://example.com/redirect") ]));
  let fetch_deny_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:
        (policy_of
           [
             rule "webfetch" "*" Permission.Allow;
             rule "webfetch" "https://denied.example/*" Permission.Deny;
           ])
      ~ask:scripted_ask ()
  in
  show "P21" (run fetch_deny_ctx "c1" "webfetch" (obj [ ("url", str "https://example.com/redirect") ]));
  let fetch_deny_all =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:(policy_of [ rule "webfetch" "*" Permission.Deny ])
      ~ask:scripted_ask ()
  in
  show "P22" (run fetch_deny_all "c1" "webfetch" (obj [ ("url", str "https://example.com/page") ]));
  reset_logs ();
  ask_queue := [ (Permission.Reject, Some "no fetching") ];
  show "P23" (run glob_ask_ctx "c1" "webfetch" (obj [ ("url", str "https://example.com/page#frag"); ("timeout", int 30) ]));
  dump_logs "P23";
  reset_logs ();
  ask_queue := [ (Permission.Always, None) ];
  show "P24" (run glob_ask_ctx "c1" "webfetch" (obj [ ("url", str "https://example.com/page") ]));
  show "P25" (run glob_ask_ctx "c1" "webfetch" (obj [ ("url", str "https://example.com/other") ]));
  dump_logs "P25";
  let full_cm_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~full_codemode:true ~ask:scripted_ask ()
  in
  show "P26" (run full_cm_ctx "c1" "webfetch" (obj [ ("url", str "https://example.com/page") ]));
  show "P27" (run ctx "c1" "webfetch" (obj []));

  (* ===== Q websearch ===== *)
  reset_logs ();
  let search_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~websearch_handler:(fun (input, progress) ->
        handler_log := !handler_log @ [ "search:" ^ json_s input ];
        progress [ ("provider", str "exa") ];
        Ok ("results here", Some (arr [ str "r1" ]), Some [ ("provider", str "exa") ]))
      ()
  in
  show_result "Q1" (run search_ctx "c1" "websearch" (obj [ ("query", str "ocaml news") ]));
  dump_logs "Q1";
  reset_logs ();
  show "Q2" (run ctx "c1" "websearch" (obj [ ("query", str "ocaml news") ]));
  let search_err_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~websearch_handler:(fun _ -> Error (Tool_loop.host_failure "search exploded"))
      ()
  in
  show "Q3" (run search_err_ctx "c1" "websearch" (obj [ ("query", str "q") ]));
  show "Q4" (run search_ctx "c1" "websearch" (obj []));
  show "Q5" (run search_ctx "c1" "websearch" (obj [ ("query", int 3) ]));
  show "Q6" (run search_ctx "c1" "websearch" (str "q"));
  let search_deny_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:(policy_of [ rule "websearch" "*" Permission.Deny ])
      ~ask:scripted_ask
      ~websearch_handler:(fun _ -> Ok ("x", None, None))
      ()
  in
  show "Q7" (run search_deny_ctx "c1" "websearch" (obj [ ("query", str "q") ]));
  reset_logs ();
  let search_ask_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~ask:scripted_ask
      ~on_save:(fun a r -> save_log := !save_log @ [ esc a ^ ":" ^ esc r ])
      ~websearch_handler:(fun _ -> Ok ("x", None, None))
      ()
  in
  ask_queue := [ (Permission.Always, None) ];
  show "Q8" (run search_ask_ctx "c1" "websearch" (obj [ ("query", str "q1") ]));
  show "Q9" (run search_ask_ctx "c1" "websearch" (obj [ ("query", str "q2") ]));
  dump_logs "Q9";

  (* ===== R skill ===== *)
  reset_logs ();
  show_result "R1" (run skill_ctx "c1" "skill" (obj [ ("id", str "s1") ]));
  let disk_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~skill_resolve:(fun _ ->
        Ok
          (Some
             {
               skill1 with
               path = "/skills/s1/SKILL.md";
               content = "disk body";
             }))
      ()
  in
  show "R2" (run disk_ctx "c1" "skill" (obj [ ("id", str "s1") ]));
  Instructions.register_origin_version "s2" "v3";
  let origin_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~ask:scripted_ask
      ~skill_resolve:(fun _ ->
        Ok
          (Some
             {
               skill1 with
               id = "s2";
               origin_server = Some "mcp-server";
             }))
      ()
  in
  ask_queue := [ (Permission.Once, None) ];
  show "R3" (run origin_ctx "c1" "skill" (obj [ ("id", str "s2") ]));
  dump_logs "R3";
  reset_logs ();
  let skill_err_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~skill_resolve:(fun _ -> Error "load exploded")
      ()
  in
  show "R4" (run skill_err_ctx "c1" "skill" (obj [ ("id", str "s9") ]));
  show "R5" (run skill_ctx "c1" "skill" (obj [ ("id", str "nope") ]));
  show "R6" (run ctx "c1" "skill" (obj [ ("id", str "s1") ]));
  show "R7" (run skill_ctx "c1" "skill" (obj []));
  show "R8" (run skill_ctx "c1" "skill" (obj [ ("id", int 1) ]));
  let skill_deny_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:(policy_of [ rule "skill" "*" Permission.Deny ])
      ~ask:scripted_ask
      ~skill_resolve:(fun _ -> Ok (Some skill1))
      ()
  in
  show "R9" (run skill_deny_ctx "c1" "skill" (obj [ ("id", str "s1") ]));

  (* ===== S wait ===== *)
  reset_logs ();
  show "S1" (run ctx "c1" "wait" (obj []));
  let wait_ok_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~wait_handler:(fun () -> Ok "job finished: ok")
      ()
  in
  show_result "S2" (run wait_ok_ctx "c1" "wait" (obj [ ("x", int 1) ]));
  let wait_err_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~wait_handler:(fun () -> Error "wait exploded")
      ()
  in
  show "S3" (run wait_err_ctx "c1" "wait" (obj []));
  show "S4" (run wait_ok_ctx "c1" "wait" (arr []));
  show "S5" (run wait_ok_ctx "c1" "wait" (str "x"));

  (* ===== T cancel ===== *)
  reset_logs ();
  show_result "T1" (run ctx "c1" "cancel" (obj [ ("ids", arr [ str "job1"; str "job2" ]) ]));
  let cancel_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~cancel_handler:(fun ids ->
        handler_log := !handler_log @ [ "cancel:" ^ strs_s ids ];
        Ok ("cancelled " ^ String.concat "," ids))
      ()
  in
  show "T2" (run cancel_ctx "c1" "cancel" (obj [ ("ids", arr [ str "a"; str "b"; str "a" ]) ]));
  dump_logs "T2";
  reset_logs ();
  let cancel_err_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~cancel_handler:(fun _ -> Error "cancel exploded")
      ()
  in
  show "T3" (run cancel_err_ctx "c1" "cancel" (obj [ ("ids", arr [ str "a" ]) ]));
  show "T4" (run ctx "c1" "cancel" (obj [ ("ids", arr []) ]));
  show "T5" (run ctx "c1" "cancel" (obj [ ("ids", arr [ str "a"; int 2 ]) ]));
  show "T6" (run ctx "c1" "cancel" (obj []));
  show "T7" (run ctx "c1" "cancel" (obj [ ("ids", str "a") ]));
  show "T8" (run ctx "c1" "cancel" (obj [ ("ids", arr [ int 1; bool true ]) ]));

  (* ===== U env_secret ===== *)
  reset_logs ();
  let secret_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~message_id:"msg_test" ~policy:allow_all ~ask:scripted_ask
      ~env_secret_handler:(fun (input : Tool_hooks.Env_secret.input) ->
        handler_log :=
          !handler_log
          @ [
              "secret:" ^ esc input.name ^ "|" ^ opt input.reason ^ "|"
              ^ (match input.scope with
                 | None -> "-"
                 | Some s -> Tool_hooks.Env_secret.scope_to_string s)
              ^ "|form="
              ^ (match !Tool_hooks.Env_secret.form_tool with
                 | None -> "-"
                 | Some (m, c) -> esc m ^ ":" ^ esc c);
            ];
        Ok
          {
            Tool_hooks.Env_secret.output =
              {
                name = input.name;
                status = "set";
                scope = Option.value input.scope ~default:Tool_hooks.Env_secret.Project;
              };
            content = input.name ^ " is set.";
            metadata = Json.Object [ ("name", Json.String input.name) ];
          })
      ()
  in
  show_result "U1" (run secret_ctx "c1" "request_secret" (obj [ ("name", str "MY_KEY") ]));
  dump_logs "U1";
  line
    ("U1 form_after="
    ^ (match !Tool_hooks.Env_secret.form_tool with
       | None -> "-"
       | Some (m, c) -> esc m ^ ":" ^ esc c));
  reset_logs ();
  show "U2" (run secret_ctx "c1" "request_secret" (obj [ ("name", str "API_KEY"); ("reason", str "needed"); ("scope", str "global") ]));
  dump_logs "U2";
  show "U3" (run ctx "c1" "request_secret" (obj [ ("name", str "MY_KEY") ]));
  let secret_err_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~env_secret_handler:(fun _ ->
        Tool_hooks.Env_secret.last_error_metadata :=
          Some (Json.Object [ ("cancelled", Json.Bool true) ]);
        Error "user cancelled")
      ()
  in
  show "U4" (run secret_err_ctx "c1" "request_secret" (obj [ ("name", str "MY_KEY") ]));
  let secret_err2_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~env_secret_handler:(fun _ ->
        Tool_hooks.Env_secret.last_error_metadata := Some (Json.String "x");
        Error "plain failure")
      ()
  in
  show "U5" (run secret_err2_ctx "c1" "request_secret" (obj [ ("name", str "MY_KEY") ]));
  show "U6" (run secret_ctx "c1" "request_secret" (obj [ ("name", str "") ]));
  show "U7" (run secret_ctx "c1" "request_secret" (obj [ ("name", str (String.make 129 'A')) ]));
  show "U8" (run secret_ctx "c1" "request_secret" (obj [ ("name", str "lower") ]));
  show "U9" (run secret_ctx "c1" "request_secret" (obj [ ("name", str "1ABC") ]));
  show "U10" (run secret_ctx "c1" "request_secret" (obj [ ("name", str "_OK1") ]));
  show "U11" (run secret_ctx "c1" "request_secret" (obj [ ("name", str "MY_KEY"); ("scope", str "team") ]));
  show "U12" (run secret_ctx "c1" "request_secret" (obj [ ("name", str "MY_KEY"); ("reason", int 3) ]));
  show "U13" (run secret_ctx "c1" "request_secret" (obj []));
  let secret_deny_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:(policy_of [ rule "request_secret" "*" Permission.Deny ])
      ~ask:scripted_ask
      ~env_secret_handler:(fun _ -> Error "unreachable")
      ()
  in
  show "U14" (run secret_deny_ctx "c1" "request_secret" (obj [ ("name", str "MY_KEY") ]));

  (* ===== V media ===== *)
  reset_logs ();
  let media_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~media_handler:(fun name input ->
        handler_log := !handler_log @ [ "media:" ^ esc name ^ ":" ^ json_s input ];
        (match
           Permission.assert_leaf
             {
               Permission.action = "generate_image";
               resources = [ "*" ];
               save = Some [ "*" ];
               metadata = [ ("prompt", str "x") ];
             }
         with
         | Ok () -> ()
         | Error m -> handler_log := !handler_log @ [ "leaf-err:" ^ esc m ]);
        Ok ("image job started", Some (obj [ ("job", str "j1") ]), Some [ ("model", str "m1") ]))
      ()
  in
  show_result "V1" (run media_ctx "c1" "generate_image" (obj [ ("prompt", str "a cat") ]));
  dump_logs "V1";
  reset_logs ();
  show "V2" (run ctx "c1" "generate_image" (obj [ ("prompt", str "a cat") ]));
  show "V3" (run ctx "c1" "generate_video" (obj [ ("prompt", str "a cat") ]));
  let media_err_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~media_handler:(fun _ _ -> Error "media exploded")
      ()
  in
  show "V4" (run media_err_ctx "c1" "generate_video" (obj [ ("prompt", str "waves") ]));
  show "V5" (run media_ctx "c1" "generate_image" (obj []));
  show "V6" (run media_ctx "c1" "generate_image" (obj [ ("prompt", str "") ]));
  show "V7" (run media_ctx "c1" "generate_image" (obj [ ("prompt", int 1) ]));
  show "V8" (run media_ctx "c1" "generate_image" (obj [ ("prompt", str "x"); ("images", arr []) ]));
  show "V9" (run media_ctx "c1" "generate_image" (obj [ ("prompt", str "x"); ("images", arr (List.init 17 (fun _ -> str "i.png"))) ]));
  show "V10" (run media_ctx "c1" "generate_image" (obj [ ("prompt", str "x"); ("images", arr [ str ""; int 2 ]) ]));
  show "V11" (run media_ctx "c1" "generate_image" (obj [ ("prompt", str "x"); ("aspect", int 3); ("model", bool true) ]));
  show "V12" (run media_ctx "c1" "generate_video" (obj [ ("prompt", str "x"); ("duration", int 0) ]));
  show "V13" (run media_ctx "c1" "generate_video" (obj [ ("prompt", str "x"); ("duration", Message.Float 2.5) ]));
  show "V14" (run media_ctx "c1" "generate_video" (obj [ ("prompt", str "x"); ("duration", Message.Float 3.0); ("sound", str "yes") ]));
  show "V15" (run media_ctx "c1" "generate_video" (obj [ ("prompt", str "x"); ("start", str ""); ("references", arr [ int 1 ]) ]));
  show "V16" (run media_ctx "c1" "generate_video" (arr []));
  show "V17" (run media_ctx "c1" "generate_video" (obj [ ("prompt", str "x"); ("references", str "no") ]));
  let media_deny_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:(policy_of [ rule "generate_image" "*" Permission.Deny ])
      ~ask:scripted_ask
      ~media_handler:(fun _ _ ->
        match
          Permission.assert_leaf
            {
              Permission.action = "generate_image";
              resources = [ "*" ];
              save = Some [ "*" ];
              metadata = [];
            }
        with
        | Ok () -> Ok ("started", None, None)
        | Error m -> Error m)
      ()
  in
  show "V18" (run media_deny_ctx "c1" "generate_image" (obj [ ("prompt", str "x") ]));

  (* ===== W cd ===== *)
  reset_logs ();
  let cd_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~cd_handler:(fun authorize path ->
        handler_log :=
          !handler_log @ [ "cd:" ^ opt path ];
        (match
           authorize ~action:"external_directory" ~resources:[ "/ext" ]
             ~save:(Some [ "/ext" ])
             ~metadata:[ ("cd", bool true) ]
         with
         | Ok () -> ()
         | Error m -> handler_log := !handler_log @ [ "cd-auth-err:" ^ esc m ]);
        Ok ("cwd changed", Some (obj [ ("path", match path with None -> Message.Null | Some p -> str p) ]), None))
      ()
  in
  show_result "W1" (run cd_ctx "c1" "cd" (obj [ ("path", str "/ext/work") ]));
  dump_logs "W1";
  reset_logs ();
  show "W2" (run cd_ctx "c1" "cd" (obj [ ("path", Message.Null) ]));
  show "W3" (run cd_ctx "c1" "cd" (obj [ ("path", str "  sub/dir  ") ]));
  show "W4" (run cd_ctx "c1" "cd" (obj [ ("path", str "   ") ]));
  show "W5" (run cd_ctx "c1" "cd" (obj [ ("path", str "") ]));
  show "W6" (run cd_ctx "c1" "cd" (obj []));
  show "W7" (run cd_ctx "c1" "cd" (obj [ ("path", int 3) ]));
  show "W8" (run cd_ctx "c1" "cd" (arr []));
  show "W9" (run ctx "c1" "cd" (obj [ ("path", str "sub") ]));
  show "W10" (run ctx "c1" "cd" (obj [ ("path", Message.Null) ]));
  let cd_err_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~cd_handler:(fun _ _ -> Error "cd exploded")
      ()
  in
  show "W11" (run cd_err_ctx "c1" "cd" (obj [ ("path", str "sub") ]));
  reset_logs ();
  let cd_ask_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~ask:scripted_ask
      ~cd_handler:(fun authorize _ ->
        authorize ~action:"external_directory" ~resources:[ "/ext" ]
          ~save:(Some [ "/ext" ]) ~metadata:[ ("cd", bool true) ]
        |> Result.map (fun () -> ("ok", None, None)))
      ()
  in
  ask_queue := [ (Permission.Once, None) ];
  show "W12" (run cd_ask_ctx "c1" "cd" (obj [ ("path", str "/ext") ]));
  dump_logs "W12";

  (* ===== X classify ===== *)
  reset_logs ();
  let classify_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~classify_handler:(fun payload ->
        handler_log := !handler_log @ [ "classify:" ^ json_s payload ];
        Ok ("bug: 0.9", Some (obj [ ("bug", Message.Float 0.9) ]), None))
      ()
  in
  let pred_q =
    obj
      [
        ("type", str "predicate");
        ("name", str "bug");
        ("instructions", str "The text is a bug report.");
        ("extra", str "drop me");
      ]
  in
  show_result "X1" (run classify_ctx "c1" "classify" (obj [ ("input", str "it crashes"); ("questions", arr [ pred_q ]) ]));
  dump_logs "X1";
  reset_logs ();
  let choice_q =
    obj
      [
        ("type", str "choice");
        ("name", str "sev");
        ("instructions", str "severity");
        ( "choices",
          arr
            [
              obj [ ("value", int 1); ("description", str "low"); ("junk", int 9) ];
              obj [ ("value", Message.Float 2.5) ];
              obj [ ("value", bool true) ];
            ] );
      ]
  in
  show "X2" (run classify_ctx "c1" "classify" (obj [ ("input", arr [ obj [ ("type", str "text"); ("text", str "hi"); ("junk", int 1) ]; obj [ ("type", str "json"); ("value", int 5) ] ]); ("questions", arr [ choice_q ]); ("model", str "prov/model") ]));
  dump_logs "X2";
  reset_logs ();
  let score_q =
    obj
      [
        ("type", str "score");
        ("name", str "q");
        ("instructions", str "rate");
        ( "levels",
          arr
            [
              obj [ ("label", str "bad"); ("description", str "b") ];
              obj [ ("label", str "good") ];
            ] );
      ]
  in
  show "X3" (run classify_ctx "c1" "classify" (obj [ ("input", obj [ ("type", str "text"); ("text", str "solo") ]); ("questions", arr [ score_q ]) ]));
  dump_logs "X3";
  reset_logs ();
  show "X4" (run classify_ctx "c1" "classify" (obj [ ("input", obj [ ("raw", int 1) ]); ("questions", arr [ pred_q ]) ]));
  dump_logs "X4";
  show "X5" (run ctx "c1" "classify" (obj [ ("input", str "x"); ("questions", arr [ pred_q ]) ]));
  let classify_err_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~classify_handler:(fun _ -> Error "classify exploded")
      ()
  in
  show "X6" (run classify_err_ctx "c1" "classify" (obj [ ("input", str "x"); ("questions", arr [ pred_q ]) ]));
  show "X7" (run classify_ctx "c1" "classify" (obj [ ("questions", arr [ pred_q ]) ]));
  show "X8" (run classify_ctx "c1" "classify" (obj [ ("input", arr []); ("questions", arr [ pred_q ]) ]));
  show "X9" (run classify_ctx "c1" "classify" (obj [ ("input", int 3); ("questions", arr [ pred_q ]) ]));
  show "X10" (run classify_ctx "c1" "classify" (obj [ ("input", arr [ obj [ ("type", str "text") ] ]); ("questions", arr [ pred_q ]) ]));
  show "X11" (run classify_ctx "c1" "classify" (obj [ ("input", str "x") ]));
  show "X12" (run classify_ctx "c1" "classify" (obj [ ("input", str "x"); ("questions", arr []) ]));
  show "X13" (run classify_ctx "c1" "classify" (obj [ ("input", str "x"); ("questions", arr [ obj [ ("type", str "predicate") ] ]) ]));
  show "X14" (run classify_ctx "c1" "classify" (obj [ ("input", str "x"); ("questions", arr [ pred_q ]); ("model", int 2) ]));
  show "X15" (run classify_ctx "c1" "classify" (str "x"));
  show "X16" (run classify_ctx "c1" "classify" (obj [ ("input", str "x"); ("questions", arr [ obj [ ("type", str "choice"); ("name", str "c"); ("instructions", str "i"); ("choices", arr [ obj [ ("value", Message.Float Float.infinity) ] ]) ] ]) ]));

  (* ===== Y structured_output ===== *)
  reset_logs ();
  show "Y1" (run cm_ctx "c1" "structured_output" (obj [ ("a", int 1) ]));
  show "Y2" (run ctx "c1" "structured_output" (obj [ ("a", int 1) ]));
  let so_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~structured_output:(fun input ->
        handler_log := !handler_log @ [ "so:" ^ json_s input ];
        Ok "structured done")
      ()
  in
  show_result "Y3" (run so_ctx "c1" "structured_output" (obj [ ("a", int 1) ]));
  dump_logs "Y3";
  let so_err_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~structured_output:(fun _ -> Error "schema mismatch")
      ()
  in
  show "Y4" (run so_err_ctx "c1" "structured_output" (obj []));

  (* ===== Z execute hook ===== *)
  reset_logs ();
  show "Z1" (run ctx "c1" "execute" (obj [ ("code", str "1+1") ]));
  Tool_loop.execute_hook :=
    Some
      (fun _context call ->
        handler_log := !handler_log @ [ "hook:" ^ esc call.name ];
        Tool_loop.settle call
          (Tool_loop.Completed
             {
               content = [ Message.ToolText { text = "hook ran" } ];
               metadata = None;
               output = Some (int 2);
             }));
  show "Z2" (run ctx "c1" "execute" (obj [ ("code", str "1+1") ]));
  dump_logs "Z2";
  Tool_loop.execute_hook := None;

  (* ===== AA simulated ===== *)
  reset_logs ();
  let sim_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~simulated_tools:[ ("simtool", "simaction") ]
      ~simulated_handler:(fun name input ->
        handler_log := !handler_log @ [ "sim:" ^ esc name ^ ":" ^ json_s input ];
        Ok
          ( [
              Message.ToolText { text = "sim text" };
              Message.ToolFile
                { uri = "data:x"; mime = "text/plain"; name = Some "f.txt" };
            ],
            Some (str "sim out"),
            Some [ ("sim", bool true) ] ))
      ()
  in
  show_result "AA1" (run sim_ctx "c1" "simtool" (obj [ ("x", int 1) ]));
  dump_logs "AA1";
  reset_logs ();
  let sim_nohandler_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~simulated_tools:[ ("simtool", "simaction") ]
      ()
  in
  show "AA2" (run sim_nohandler_ctx "c1" "simtool" (obj []));
  let sim_err_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~simulated_tools:[ ("simtool", "simaction") ]
      ~simulated_handler:(fun _ _ -> Error "sim exploded")
      ()
  in
  show "AA3" (run sim_err_ctx "c1" "simtool" (obj []));
  let sim_deny_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:(policy_of [ rule "simaction" "*" Permission.Deny ])
      ~ask:scripted_ask
      ~simulated_tools:[ ("simtool", "simaction") ]
      ~simulated_handler:(fun _ _ -> Ok ([], None, None))
      ()
  in
  show "AA4" (run sim_deny_ctx "c1" "simtool" (obj []));

  (* ===== AB namespace ===== *)
  reset_logs ();
  let ns_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~namespace_handler:(fun path input ->
        handler_log := !handler_log @ [ "ns:" ^ esc path ^ ":" ^ json_s input ];
        if path = "opencode.artifact_create" then
          (match !Permission.publish_authorizer with
           | Some authorize ->
               (match
                  authorize
                    {
                      Permission.provider = "prov";
                      destination = "dest";
                      visibility = "public";
                      title = "My Art";
                    }
                with
                | Ok () -> ()
                | Error m ->
                    handler_log := !handler_log @ [ "pub-err:" ^ esc m ])
           | None -> handler_log := !handler_log @ [ "pub-none" ]);
        if path = "opencode.read_mcp_resource" then
          Permission.pending_tool_content :=
            Some
              [
                Message.ToolText { text = "resource text" };
                Message.ToolFile
                  { uri = "data:img"; mime = "image/png"; name = None };
              ];
        Ok ("ns done: " ^ path, Some (obj [ ("ok", bool true) ]), Some [ ("path", str path) ]))
      ()
  in
  show_result "AB1" (run ns_ctx "c1" "opencode_session_rename" (obj [ ("title", str "New Title") ]));
  dump_logs "AB1";
  reset_logs ();
  show "AB2" (run ns_ctx "c1" "opencode_session_rename" (obj [ ("title", str "  ") ]));
  show "AB3" (run ns_ctx "c1" "opencode_session_rename" (obj []));
  show "AB4" (run ns_ctx "c1" "opencode_session_rename" (obj [ ("title", str "T"); ("sessionID", str "xyz") ]));
  show "AB5" (run ns_ctx "c1" "opencode_session_rename" (obj [ ("title", str "T"); ("sessionID", str "ses_abc") ]));
  show "AB6" (run ns_ctx "c1" "opencode_session_move" (obj [ ("directory", str "/ext/proj") ]));
  show "AB7" (run ns_ctx "c1" "opencode_worktree_create" (obj [ ("name", str "  ") ]));
  show "AB8" (run ns_ctx "c1" "opencode_worktree_list" (obj []));
  show "AB9" (run ns_ctx "c1" "opencode_worktree_remove" (obj [ ("directory", str "wt1"); ("force", bool true) ]));
  show "AB10" (run ns_ctx "c1" "opencode_models" (obj [ ("query", str "gpt"); ("type", str "chat"); ("limit", int 5) ]));
  show "AB11" (run ns_ctx "c1" "opencode_models" (obj [ ("type", str "bogus") ]));
  show "AB12" (run ns_ctx "c1" "opencode_models" (obj [ ("limit", int 0) ]));
  show "AB13" (run ns_ctx "c1" "opencode_models" (obj [ ("limit", int 101); ("offset", int (-1)) ]));
  show "AB14" (run ns_ctx "c1" "opencode_session_interrupt" (obj [ ("sessionID", str "ses_test") ]));
  show "AB15" (run ns_ctx "c1" "opencode_session_interrupt" (obj [ ("sessionID", str "ses_other") ]));
  show "AB16" (run ns_ctx "c1" "opencode_artifact_create" (obj [ ("title", str "My Art"); ("files", obj [ ("index.html", str "<p>hi</p>") ]); ("visibility", str "public") ]));
  dump_logs "AB16";
  reset_logs ();
  show "AB17" (run ns_ctx "c1" "opencode_artifact_create" (obj [ ("title", str "My Art"); ("files", obj [ ("a", str "x") ]); ("directory", str "site") ]));
  show "AB18" (run ns_ctx "c1" "opencode_artifact_create" (obj [ ("title", str "My Art") ]));
  show "AB19" (run ns_ctx "c1" "opencode_artifact_create" (obj [ ("title", str "My Art"); ("directory", str "/ext/site") ]));
  show "AB20" (run ns_ctx "c1" "opencode_artifact_create" (obj [ ("title", str "My Art"); ("files", obj [ ("a", int 1) ]) ]));
  show "AB21" (run ns_ctx "c1" "opencode_read_mcp_resource" (obj [ ("server", str "srv"); ("uri", str "res://x") ]));
  show "AB22" (run ns_ctx "c1" "machine_copy" (obj [ ("from", str "gpu:~/a.bin"); ("to", str "/tmp/b.bin") ]));
  show "AB23" (run ns_ctx "c1" "machine_copy" (obj [ ("from", str "/tmp/a"); ("to", str "/tmp/b") ]));
  show "AB24" (run ns_ctx "c1" "machine_copy" (obj [ ("from", str "gpu:~/a"); ("to", str "gpu:~/b") ]));
  show "AB25" (run ctx "c1" "opencode_session_rename" (obj [ ("title", str "T") ]));
  let ns_err_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~namespace_handler:(fun _ _ -> Error "ns exploded")
      ()
  in
  show "AB26" (run ns_err_ctx "c1" "opencode_worktree_list" (obj []));
  show "AB27" (run ns_ctx "c1" "opencode_session_nope" (obj []));
  show "AB28" (run ns_ctx "c1" "opencode_session_rename" (arr []));
  reset_logs ();
  let ns_ask_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~ask:scripted_ask
      ~namespace_handler:(fun path _ -> Ok ("done " ^ path, None, None))
      ()
  in
  ask_queue :=
    [ (Permission.Once, None); (Permission.Once, None); (Permission.Once, None) ];
  show "AB29" (run ns_ask_ctx "c1" "machine_copy" (obj [ ("from", str "gpu:~/a.bin"); ("to", str "b.bin") ]));
  dump_logs "AB29";
  reset_logs ();
  let pub_deny_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:(policy_of [ rule "artifact_publish" "*" Permission.Deny ])
      ~ask:scripted_ask
      ~namespace_handler:(fun _ _ ->
        match !Permission.publish_authorizer with
        | Some authorize ->
            authorize
              {
                Permission.provider = "prov";
                destination = "dest";
                visibility = "private";
                title = "T";
              }
            |> Result.map (fun () -> ("published", None, None))
        | None -> Error "no authorizer")
      ()
  in
  show "AB30" (run pub_deny_ctx "c1" "opencode_artifact_create" (obj [ ("title", str "T"); ("files", obj [ ("a", str "x") ]) ]));

  (* ===== AC unknown / AD provider / AE last step ===== *)
  reset_logs ();
  show_result "AC1" (run ctx "c1" "bash" (obj [ ("command", str "ls") ]));
  show "AC2" (run ctx "c1" "" (obj []));
  show "AC3" (run ctx "c1" "READ" (obj []));
  show "AD1"
    (Tool_loop.execute_call ctx
       (Tool_loop.call ~provider_executed:true ~id:"h1" ~name:"read"
          (obj [ ("path", str "a.txt") ])));
  show "AD2"
    (Tool_loop.execute_call ctx
       (Tool_loop.call ~provider_executed:true ~id:"h2" ~name:"nosuch"
          (obj [])));
  let last_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~last_step:true ~ask:scripted_ask ()
  in
  show "AE1" (run last_ctx "c1" "read" (obj [ ("path", str "a.txt") ]));
  show "AD3"
    (Tool_loop.execute_call last_ctx
       (Tool_loop.call ~provider_executed:true ~id:"h3" ~name:"read"
          (obj [ ("path", str "a.txt") ])));
  let ends_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~last_step:true ~ends_turn_tool:"read"
      ~ask:scripted_ask ()
  in
  show "AE2" (run ends_ctx "c1" "read" (obj [ ("path", str "a.txt") ]));
  show "AE3" (run ends_ctx "c1" "glob" (obj [ ("pattern", str "*.txt") ]));
  show "AE4" (run ends_ctx "c1" "nosuch" (obj []));

  (* ===== AF scrub ===== *)
  reset_logs ();
  let scrub_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~redactor:(fun () ->
        Tool_hooks.Env_secret.create_redactor
          [ ("MY_KEY", "hunter2secret") ] [])
      ~subagent_handler:(fun _ ->
        Ok
          ( "the key is hunter2secret ok",
            Some (obj [ ("v", str "hunter2secret") ]),
            Some [ ("hunter2secret", str "hunter2secret") ] ))
      ~websearch_handler:(fun _ ->
        Error (Tool_loop.host_failure "leak hunter2secret here"))
      ()
  in
  show "AF1" (run scrub_ctx "c1" "subagent" sub_input);
  show "AF2" (run scrub_ctx "c1" "websearch" (obj [ ("query", str "q") ]));
  let scrub_file_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~redactor:(fun () ->
        Tool_hooks.Env_secret.create_redactor
          [ ("MY_KEY", "hunter2secret") ] [])
      ~simulated_tools:[ ("simtool", "simaction") ]
      ~simulated_handler:(fun _ _ ->
        Ok
          ( [
              Message.ToolFile
                {
                  uri = "data:hunter2secret";
                  mime = "text/plain";
                  name = Some "hunter2secret.txt";
                };
            ],
            None,
            None ))
      ()
  in
  show "AF3" (run scrub_file_ctx "c1" "simtool" (obj []));
  let scrub_off_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~redactor:(fun () -> Tool_hooks.Env_secret.create_redactor [] [])
      ~subagent_handler:(fun _ -> Ok ("hunter2secret", None, None))
      ()
  in
  show "AF4" (run scrub_off_ctx "c1" "subagent" sub_input);
  let scrub_declined_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ask:scripted_ask
      ~redactor:(fun () ->
        Tool_hooks.Env_secret.create_redactor
          [ ("MY_KEY", "hunter2secret") ] [])
      ()
  in
  show "AF5" (run scrub_declined_ctx "c1" "question" q_input);
  Tool_loop.reset_declined scrub_declined_ctx;

  (* ===== AG execute_calls ===== *)
  reset_logs ();
  line ("AG1 " ^ settleds_s (Tool_loop.execute_calls ctx []));
  line
    ("AG2 "
    ^ settleds_s
        (Tool_loop.execute_calls ctx
           [ mkcall "c1" "read" (obj [ ("path", str "a.txt") ]) ]));
  line
    ("AG3 "
    ^ settleds_s
        (Tool_loop.execute_calls ctx
           [
             mkcall "c1" "read" (obj [ ("path", str "a.txt") ]);
             mkcall "c2" "glob" (obj [ ("pattern", str "*.txt") ]);
           ]));
  reset_logs ();
  line
    ("AG4 "
    ^ settleds_s
        (Tool_loop.execute_calls ctx
           [
             mkcall "c1" "question" q_input;
             mkcall "c2" "question" q_input;
           ]));
  Tool_loop.reset_declined ctx;
  reset_logs ();
  let flag_first = ref false in
  let flag_declined = ref false in
  let wait_flag flag =
    while not !flag do
      Thread.delay 0.001
    done
  in
  let completed_text_settle call text =
    Tool_loop.settle call
      (Tool_loop.Completed
         {
           content = [ Message.ToolText { text } ];
           metadata = None;
           output = None;
         })
  in
  line
    ("AG5 "
    ^ settleds_s
        (Tool_loop.execute_calls_with
           (fun call ->
             match call.name with
             | "first" ->
                 flag_first := true;
                 completed_text_settle call "first done"
             | "decliner" ->
                 wait_flag flag_first;
                 Thread.delay 0.05;
                 flag_declined := true;
                 Tool_loop.settle call Tool_loop.Declined
             | _ ->
                 wait_flag flag_declined;
                 Thread.delay 0.05;
                 completed_text_settle call "third done")
           [
             mkcall "c1" "first" (obj []);
             mkcall "c2" "decliner" (obj []);
             mkcall "c3" "third" (obj []);
           ]));
  line
    ("AG6 "
    ^ settleds_s
        (Tool_loop.execute_calls ctx
           [
             mkcall "c1" "nosuch" (obj []);
             mkcall "c2" "read" (obj [ ("path", str "a.txt") ]);
           ]));
  line
    ("AG7 "
    ^ settleds_s
        (Tool_loop.execute_calls ctx
           [
             Tool_loop.call ~provider_executed:true ~id:"h1" ~name:"read"
               (obj [ ("path", str "a.txt") ]);
             mkcall "c2" "read" (obj [ ("path", str "a.txt") ]);
           ]));
  line
    ("AG8 "
    ^ settleds_s
        (Tool_loop.execute_calls_with
           (fun call ->
             if call.name = "boom" then failwith "executor exploded"
             else Tool_loop.execute_call ctx call)
           [
             mkcall "c1" "boom" (obj []);
             mkcall "c2" "read" (obj [ ("path", str "a.txt") ]);
           ]));
  let flag_declined2 = ref false in
  line
    ("AG9 "
    ^ settleds_s
        (Tool_loop.execute_calls_with
           (fun call ->
             match call.name with
             | "decliner" ->
                 flag_declined2 := true;
                 Tool_loop.settle call Tool_loop.Declined
             | _ ->
                 wait_flag flag_declined2;
                 Thread.delay 0.05;
                 completed_text_settle call "sibling done")
           [
             mkcall "c1" "decliner" (obj []);
             mkcall "c2" "sibling" (obj []);
           ]));
  let flag_d1 = ref false in
  line
    ("AG10 "
    ^ settleds_s
        (Tool_loop.execute_calls_with
           (fun call ->
             match call.name with
             | "decliner" ->
                 flag_d1 := true;
                 Tool_loop.settle call Tool_loop.Declined
             | "sibling" ->
                 wait_flag flag_d1;
                 Thread.delay 0.05;
                 completed_text_settle call "sibling done"
             | _ -> Tool_loop.settle call Tool_loop.Declined)
           [
             mkcall "c1" "decliner" (obj []);
             mkcall "c2" "sibling" (obj []);
             mkcall "c3" "decliner2" (obj []);
           ]));
  line
    ("AG11 "
    ^ settleds_s
        (Tool_loop.execute_calls_with
           (fun call ->
             if call.name = "decliner" then
               Tool_loop.settle call Tool_loop.Declined
             else Tool_loop.failed call "x.y" "sibling failed")
           [ mkcall "c1" "decliner" (obj []) ]));

  (* ===== AH settle_turn ===== *)
  reset_logs ();
  let turn1 =
    mkturn
      ~invalid:[ ("call2", "grep", "{bad") ]
      [
        running_part "call1" "read"
          [ ("path", str "a.txt") ] None;
        text_part "thinking";
      ]
  in
  line ("AH1 " ^ step_s (Tool_loop.settle_turn ctx turn1));
  let turn2 =
    mkturn
      [
        running_part "h1" "read" [ ("path", str "a.txt") ] (Some true);
        running_part "c1" "glob" [ ("pattern", str "*.txt") ] None;
      ]
  in
  line ("AH2 " ^ step_s (Tool_loop.settle_turn ctx turn2));
  let turn3 =
    mkturn ~reason:Turn.Length
      [ streaming_part "s1" "shell" "{\"command\":\"ls" None ]
  in
  line ("AH3 " ^ step_s (Tool_loop.settle_turn ctx turn3));
  let turn4 =
    mkturn ~reason:Turn.Stop
      [ streaming_part "s1" "shell" "" (Some true) ]
  in
  line ("AH4 " ^ step_s (Tool_loop.settle_turn ctx turn4));
  let turn5 = mkturn ~reason:Turn.Stop [ text_part "done" ] in
  line ("AH5 " ^ step_s (Tool_loop.settle_turn ctx turn5));
  let turn6 =
    mkturn [ running_part "h1" "read" [ ("path", str "a.txt") ] (Some true) ]
  in
  line ("AH6 " ^ step_s (Tool_loop.settle_turn ctx turn6));
  let turn7 =
    mkturn ~invalid:[ ("x1", "read", "") ] [ text_part "hi" ]
  in
  line ("AH7 " ^ step_s (Tool_loop.settle_turn ctx turn7));
  let ends_turn_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~ends_turn_tool:"read" ~ask:scripted_ask ()
  in
  line ("AH8 " ^ step_s (Tool_loop.settle_turn ends_turn_ctx turn1));
  line ("AH9 " ^ step_s (Tool_loop.settle_turn last_ctx turn1));
  let turn10 =
    mkturn
      [
        tool_part "c9" "read" [] None
          (Message.Completed
             { input = []; content = []; metadata = None });
        tool_part "c10" "read" [] None
          (Message.Error
             {
               input = [];
               error = Tool_loop.tools_interrupted;
               content = None;
               metadata = None;
             });
        Message.Reasoning
          { text = "r"; native = None; time_created = None; time_completed = None };
        Message.Compaction_part
          { provider = "p"; id = None; encrypted = None; text = Some "s" };
      ]
  in
  line ("AH10 " ^ step_s (Tool_loop.settle_turn ctx turn10));
  line
    ("AH11 calls="
    ^ "["
    ^ String.concat ";"
        (List.map
           (fun (c : Tool_loop.call) ->
             esc c.id ^ "|" ^ esc c.name ^ "|" ^ json_s c.input ^ "|"
             ^ b2s c.provider_executed)
           (Tool_loop.calls_of_turn turn2))
    ^ "]");
  let turn12 =
    mkturn
      [
        running_part "c1" "question" [] None;
      ]
  in
  let turn12 =
    {
      turn12 with
      content =
        [
          running_part "c1" "question"
            [
              ( "questions",
                arr
                  [
                    obj
                      [
                        ("question", str "Q?");
                        ("header", str "H");
                        ("options", arr [ obj [ ("label", str "A"); ("description", str "a") ] ]);
                      ];
                  ] );
            ]
            None;
        ];
    }
  in
  line ("AH12 " ^ step_s (Tool_loop.settle_turn ctx turn12));
  Tool_loop.reset_declined ctx;

  (* ===== AI run_loop ===== *)
  reset_logs ();
  let loop_s (r : Tool_loop.loop_result) =
    "["
    ^ String.concat ";" (List.map step_s r.steps)
    ^ "]|"
    ^ (match r.loop_outcome with
       | Tool_loop.Done -> "done"
       | Tool_loop.Declined_stop -> "declined"
       | Tool_loop.Errored m -> "errored:" ^ esc m)
  in
  let tool_turn =
    mkturn [ running_part "call1" "read" [ ("path", str "a.txt") ] None ]
  in
  let text_turn = mkturn ~reason:Turn.Stop [ text_part "done" ] in
  let seen = ref [] in
  let loop1 =
    Tool_loop.run_loop ctx
      ~next:(fun ~step ~last_step history ->
        seen :=
          !seen
          @ [
              string_of_int step ^ ":" ^ b2s last_step ^ ":"
              ^ string_of_int (List.length history);
            ];
        if step = 1 then Ok tool_turn else Ok text_turn)
      ()
  in
  line ("AI1 " ^ loop_s loop1 ^ " seen=[" ^ String.concat ";" !seen ^ "]");
  seen := [];
  let loop2 =
    Tool_loop.run_loop ctx ~max_steps:2
      ~next:(fun ~step ~last_step history ->
        seen :=
          !seen
          @ [
              string_of_int step ^ ":" ^ b2s last_step ^ ":"
              ^ string_of_int (List.length history);
            ];
        Ok tool_turn)
      ()
  in
  line ("AI2 " ^ loop_s loop2 ^ " seen=[" ^ String.concat ";" !seen ^ "]");
  let loop3 =
    Tool_loop.run_loop ctx ~max_steps:1
      ~next:(fun ~step:_ ~last_step:_ _ -> Ok tool_turn)
      ()
  in
  line ("AI3 " ^ loop_s loop3);
  let loop4 =
    Tool_loop.run_loop ctx
      ~next:(fun ~step ~last_step:_ _ ->
        if step = 1 then Ok tool_turn else Error "provider exploded")
      ()
  in
  line ("AI4 " ^ loop_s loop4);
  let loop5 =
    Tool_loop.run_loop ctx
      ~next:(fun ~step:_ ~last_step:_ _ -> Error "immediate failure")
      ()
  in
  line ("AI5 " ^ loop_s loop5);
  let loop6 =
    Tool_loop.run_loop ctx
      ~next:(fun ~step:_ ~last_step:_ _ -> Ok turn12)
      ()
  in
  line ("AI6 " ^ loop_s loop6);
  Tool_loop.reset_declined ctx;
  let loop7 =
    Tool_loop.run_loop last_ctx
      ~next:(fun ~step:_ ~last_step:_ _ -> Ok tool_turn)
      ()
  in
  line ("AI7 " ^ loop_s loop7);
  let loop8 =
    Tool_loop.run_loop ends_turn_ctx
      ~next:(fun ~step:_ ~last_step:_ _ -> Ok tool_turn)
      ()
  in
  line ("AI8 " ^ loop_s loop8);
  let loop9 =
    Tool_loop.run_loop ctx ~max_steps:3
      ~next:(fun ~step ~last_step:_ _ ->
        if step < 3 then Ok tool_turn else Ok text_turn)
      ()
  in
  line ("AI9 " ^ loop_s loop9);
  let hist_seen = ref "" in
  let loop10 =
    Tool_loop.run_loop ctx
      ~next:(fun ~step ~last_step:_ history ->
        if step = 2 then
          hist_seen :=
            (match history with
             | [ entry ] ->
                 string_of_int entry.step ^ ":"
                 ^ json_s
                     (Tool_loop.tool_result_json
                        (List.hd entry.result.settled))
             | _ -> "bad-history");
        if step = 1 then Ok tool_turn else Ok text_turn)
      ()
  in
  line ("AI10 " ^ loop_s loop10 ^ " hist=" ^ !hist_seen);

  (* ===== AJ bound_outcome ===== *)
  reset_logs ();
  let bound_ctx max_lines max_bytes data =
    let output =
      Tool_output.with_limits ~max_lines ~max_bytes
        (Tool_output.create ~data ())
    in
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:allow_all ~tool_output:output ~ask:scripted_ask ()
  in
  let long_settled =
    Tool_loop.settle c1
      (Tool_loop.Completed
         {
           content =
             [
               Message.ToolText { text = "l1\nl2\nl3\nl4\nl5" };
               Message.ToolFile
                 { uri = "data:x"; mime = "text/plain"; name = Some "f" };
             ];
           metadata = Some [ ("k", str "v") ];
           output = Some (str "structured");
         })
  in
  line ("AJ1 " ^ settled_s (Tool_loop.bound_outcome ctx long_settled));
  line
    ("AJ2 "
    ^ settled_s (Tool_loop.bound_outcome (bound_ctx 2 100000 "/data") long_settled));
  line
    ("AJ3 "
    ^ settled_s (Tool_loop.bound_outcome (bound_ctx 100 5 "/data") long_settled));
  line
    ("AJ4 "
    ^ settled_s
        (Tool_loop.bound_outcome (bound_ctx 2 100000 "/fail/data") long_settled));
  let trunc_meta_settled =
    Tool_loop.settle c1
      (Tool_loop.Completed
         {
           content = [ Message.ToolText { text = "l1\nl2\nl3\nl4\nl5" } ];
           metadata = Some [ ("truncated", bool false) ];
           output = None;
         })
  in
  line
    ("AJ5 "
    ^ settled_s (Tool_loop.bound_outcome (bound_ctx 1 100000 "/data") trunc_meta_settled));
  let failed_long =
    Tool_loop.failed_with_metadata c1 "tool.execution" "e1\ne2\ne3\ne4"
      (Some [ ("m", int 7) ])
  in
  line
    ("AJ6 "
    ^ settled_s (Tool_loop.bound_outcome (bound_ctx 2 100000 "/data") failed_long));
  line
    ("AJ7 "
    ^ settled_s
        (Tool_loop.bound_outcome (bound_ctx 1 100000 "/data")
           (Tool_loop.settle c1 Tool_loop.Declined)));
  let utf8_settled =
    Tool_loop.settle c1
      (Tool_loop.Completed
         {
           content = [ Message.ToolText { text = "caf\xc3\xa9x\xc3\xa9y" } ];
           metadata = None;
           output = None;
         })
  in
  line
    ("AJ8 "
    ^ settled_s (Tool_loop.bound_outcome (bound_ctx 100 5 "/data") utf8_settled));
  let crlf_settled =
    Tool_loop.settle c1
      (Tool_loop.Completed
         {
           content = [ Message.ToolText { text = "ab\r\ncd\r\nef" } ];
           metadata = None;
           output = None;
         })
  in
  line
    ("AJ9 "
    ^ settled_s (Tool_loop.bound_outcome (bound_ctx 100 3 "/data") crlf_settled));
  let multi_settled =
    Tool_loop.settle c1
      (Tool_loop.Completed
         {
           content =
             [
               Message.ToolText { text = "one" };
               Message.ToolText { text = "two\n" };
               Message.ToolText { text = "three" };
             ];
           metadata = None;
           output = None;
         })
  in
  line
    ("AJ10 "
    ^ settled_s (Tool_loop.bound_outcome (bound_ctx 2 100000 "/data") multi_settled));
  line
    ("AJ11 "
    ^ settled_s (Tool_loop.bound_outcome (bound_ctx 100 100000 "/data") multi_settled));
  let settle_bound_turn =
    mkturn [ running_part "c1" "shell" [ ("command", str "bigout") ] None ]
  in
  line
    ("AJ12 "
    ^ step_s (Tool_loop.settle_turn (bound_ctx 3 100000 "/data") settle_bound_turn));

  (* ===== AK tool_result_json ===== *)
  reset_logs ();
  let tr tag settled =
    line ("AK " ^ tag ^ "=" ^ json_s (Tool_loop.tool_result_json settled))
  in
  tr "single"
    (Tool_loop.settle c1
       (Tool_loop.Completed
          {
            content = [ Message.ToolText { text = "one" } ];
            metadata = None;
            output = None;
          }));
  tr "multi"
    (Tool_loop.settle c1
       (Tool_loop.Completed
          {
            content =
              [
                Message.ToolText { text = "one" };
                Message.ToolFile { uri = "u"; mime = "m"; name = None };
              ];
            metadata = None;
            output = None;
          }));
  tr "empty"
    (Tool_loop.settle c1
       (Tool_loop.Completed { content = []; metadata = None; output = None }));
  tr "failed" (Tool_loop.failed c1 "tool.execution" "bad");
  tr "declined-q"
    (Tool_loop.settle (mkcall "c2" "question" (obj [])) Tool_loop.Declined);
  tr "declined-r" (Tool_loop.settle c1 Tool_loop.Declined);
  tr "hosted"
    (Tool_loop.settle
       (Tool_loop.call ~provider_executed:true ~id:"h1" ~name:"read" (obj []))
       (Tool_loop.Completed
          {
            content = [ Message.ToolText { text = "x" } ];
            metadata = None;
            output = None;
          }));
  line
    ("AK tcj="
    ^ json_s (Tool_loop.tool_content_json (Message.ToolText { text = "t" }))
    ^ "|"
    ^ json_s
        (Tool_loop.tool_content_json
           (Message.ToolFile { uri = "u"; mime = "m"; name = Some "n" }))
    ^ "|"
    ^ json_s
        (Tool_loop.tool_content_json
           (Message.ToolFile { uri = "u"; mime = "m"; name = None })));

  (* ===== AL malformed / incomplete ===== *)
  reset_logs ();
  show "AL1" (Tool_loop.malformed_settled ("x1", "grep", ""));
  show "AL2" (Tool_loop.malformed_settled ("x2", "grep", "{bad"));
  show "AL3" (Tool_loop.malformed_settled ("x3", "grep", String.make 3000 'a'));
  show "AL4" (Tool_loop.malformed_settled ("x4", "grep", String.make 2048 'b'));
  let inc tag turn =
    line
      ("AL " ^ tag ^ "="
      ^ settleds_s (Tool_loop.incomplete_settled turn))
  in
  inc "len" (mkturn ~reason:Turn.Length [ streaming_part "s1" "shell" "abc" None ]);
  inc "stop" (mkturn ~reason:Turn.Stop [ streaming_part "s1" "shell" "abc" None ]);
  inc "empty" (mkturn ~reason:Turn.Stop [ streaming_part "s1" "shell" "" None ]);
  inc "long" (mkturn ~reason:Turn.Length [ streaming_part "s1" "shell" (String.make 2050 'c') (Some true) ]);
  inc "none" (mkturn ~reason:Turn.Stop [ text_part "x" ]);

  (* ===== AM json conversions ===== *)
  reset_logs ();
  let conv tag j =
    line
      ("AM " ^ tag ^ "=" ^ json_s (Tool_loop.message_of_json j) ^ "|"
      ^ (try json_s (Tool_loop.message_json_of_json j)
         with exn -> "exn:" ^ esc (Printexc.to_string exn)))
  in
  conv "n1" (Json.Number "42");
  conv "n2" (Json.Number "1e3");
  conv "n3" (Json.Number "abc");
  conv "n4" (Json.Number "-0");
  conv "n5" (Json.Number "007");
  conv "n6" (Json.Number "2.5");
  conv "obj"
    (Json.Object [ ("a", Json.Array [ Json.Number "1"; Json.String "s" ]) ]);
  line
    ("AM meta-obj="
    ^ ofields_s (Tool_loop.metadata_of_json (Json.Object [ ("k", Json.Number "3") ])));
  line ("AM meta-arr=" ^ ofields_s (Tool_loop.metadata_of_json (Json.Array [])));
  line
    ("AM jom="
    ^ json_s
        (Tool_loop.message_of_json
           (Tool_loop.json_of_message
              (obj [ ("f", Message.Float 1.5); ("i", int 3) ]))));
  line
    ("AM jomj="
    ^ esc
        (Json.to_string
           (Tool_loop.json_of_message_json (Message.Float 0.00001))));

  (* ===== AN misc ===== *)
  reset_logs ();
  line ("AN1 base64=" ^ esc (Tool_loop.base64_encode ""));
  line ("AN2 base64=" ^ esc (Tool_loop.base64_encode "f"));
  line ("AN3 base64=" ^ esc (Tool_loop.base64_encode "fo"));
  line ("AN4 base64=" ^ esc (Tool_loop.base64_encode "foo"));
  line ("AN5 base64=" ^ esc (Tool_loop.base64_encode "foob"));
  line ("AN6 base64=" ^ esc (Tool_loop.base64_encode "\x00\xff\xfe"));
  line
    ("AN7 diff="
    ^ json_s
        (Tool_loop.diff_json
           {
             Tool_edit.file = "f.txt";
             patch = "p";
             additions = 2;
             deletions = 1;
             status = Tool_edit.Added;
           }));
  line
    ("AN8 optf="
    ^ fields_s (Tool_loop.opt_field "x" (Some (int 1)))
    ^ "|"
    ^ fields_s (Tool_loop.opt_field "x" None));
  line
    ("AN9 textc="
    ^ contents_s (Tool_loop.text_content "hello"));
  line
    ("AN10 inputrec="
    ^ fields_s (Tool_loop.input_record (obj [ ("a", int 1) ]))
    ^ "|"
    ^ fields_s (Tool_loop.input_record (arr [])));
  line
    ("AN11 decerr="
    ^ error_s (Tool_loop.declined_error_for (mkcall "c" "question" (obj [])))
    ^ "|"
    ^ error_s (Tool_loop.declined_error_for c1));
  line ("AN12 fmt-none=" ^ b2s (Tool_loop.format_file ctx "x.fmt"));
  line ("AN13 fmt-some=" ^ b2s (Tool_loop.format_file fmt_ctx "x.fmt"));
  line ("AN14 fmt-txt=" ^ b2s (Tool_loop.format_file fmt_ctx "x.txt"));
  let loc_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~location:"/loc"
      ~project_directory:"/proj" ~session_id:"ses_test" ~policy:allow_all
      ~ask:scripted_ask ()
  in
  show "AN15" (run loc_ctx "c1" "glob" (obj [ ("pattern", str "*.txt") ]));
  line ("AN16 loc=" ^ esc loc_ctx.location ^ "|" ^ esc loc_ctx.project_directory);
  let default_loc_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test" ()
  in
  line
    ("AN17 loc=" ^ esc default_loc_ctx.location ^ "|"
    ^ esc default_loc_ctx.project_directory ^ "|"
    ^ ob default_loc_ctx.todo_enabled ^ "|" ^ b2s default_loc_ctx.codemode
    ^ "|" ^ b2s default_loc_ctx.full_codemode ^ "|"
    ^ b2s default_loc_ctx.last_step);
  (* plan agent blocked rewrite *)
  reset_logs ();
  let plan_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:(policy_of [ rule "edit" "*" Permission.Deny ])
      ~agent_id:"plan" ~home:"/home/u" ~ask:scripted_ask ()
  in
  show "AN18" (run plan_ctx "c1" "edit" (obj [ ("path", str "a.txt"); ("oldString", str "hello"); ("newString", str "hi") ]));
  show "AN19" (run plan_ctx "c1" "write" (obj [ ("path", str "a.txt"); ("content", str "x") ]));
  show "AN20" (run plan_ctx "c1" "read" (obj [ ("path", str "a.txt") ]));
  let plan_nohome_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:(policy_of [ rule "edit" "*" Permission.Deny ])
      ~agent_id:"plan" ~ask:scripted_ask ()
  in
  show "AN21" (run plan_nohome_ctx "c1" "edit" (obj [ ("path", str "a.txt"); ("oldString", str "hello"); ("newString", str "hi") ]));
  let other_agent_ctx =
    Tool_loop.make_context ~cwd:"/cwd" ~session_id:"ses_test"
      ~policy:(policy_of [ rule "edit" "*" Permission.Deny ])
      ~agent_id:"build" ~home:"/home/u" ~ask:scripted_ask ()
  in
  show "AN22" (run other_agent_ctx "c1" "edit" (obj [ ("path", str "a.txt"); ("oldString", str "hello"); ("newString", str "hi") ]));
  (* media decode direct *)
  line
    ("AN23 media-issues="
    ^ "["
    ^ String.concat ";"
        (List.map
           (fun (p, m) -> esc p ^ ":" ^ esc m)
           (Tool_loop.media_decode_issues "generate_image" (obj [ ("images", arr [ str "a"; str "" ]) ])))
    ^ "]");
  line
    ("AN24 media-issues="
    ^ "["
    ^ String.concat ";"
        (List.map
           (fun (p, m) -> esc p ^ ":" ^ esc m)
           (Tool_loop.media_decode_issues "generate_video" (obj [ ("prompt", str "x"); ("duration", Message.Float (-1.0)) ])))
    ^ "]");
  print_endline "oracle done"
