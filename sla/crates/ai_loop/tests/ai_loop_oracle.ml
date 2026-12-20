(* Differential oracle for the ai_loop crate: drives the real
   lib/ai_loop.ml over real lib/json.ml + real
   lib/tool_updates.ml, with ai_http_runtime_stub.ml providing
   the verbatim is_tool_result_value/default_tool_result_value
   face. Deterministic; canonical dumps mirror
   ai_loop_harness.sla exactly. Closures (declarable/placeable/
   execute/to_model_output/output_valid/until/map f) are
   scripted here with the same modes the SLA host tags encode. *)

open Ai_loop

let esc s =
  let b = Buffer.create (String.length s + 8) in
  String.iter
    (fun c ->
      let n = Char.code c in
      if n >= 32 && n <= 126 && n <> 92 then Buffer.add_char b c
      else if n = 92 then Buffer.add_string b "\\\\"
      else Buffer.add_string b (Printf.sprintf "\\x%02x" n))
    s;
  Buffer.contents b

let q s = "\"" ^ esc s ^ "\""
let out label value = Printf.printf "%s=%s\n" label value
let bits f = Printf.sprintf "%Lu" (Int64.bits_of_float f)
let obits = function None -> "~" | Some f -> bits f
let ostr = function None -> "~" | Some s -> q s
let obool = function None -> "~" | Some b -> string_of_bool b

let rec jcanon = function
  | Json.Null -> "null"
  | Json.Bool b -> string_of_bool b
  | Json.Number n -> "num:" ^ n
  | Json.String s -> "str:" ^ q s
  | Json.Array items -> "[" ^ String.concat "," (List.map jcanon items) ^ "]"
  | Json.Object fields ->
      "{"
      ^ String.concat ","
          (List.map (fun (k, v) -> esc k ^ ":" ^ jcanon v) fields)
      ^ "}"

let ojson = function None -> "~" | Some j -> jcanon j

let rec entry_dump = function
  | Tool_updates.Definition d ->
      Printf.sprintf "def(%s,%s,%s,%s)" (q d.Tool_updates.name)
        (q d.Tool_updates.description)
        (jcanon d.Tool_updates.input_schema)
        (ojson d.Tool_updates.output_schema)
  | Tool_updates.Namespace { name; tools } ->
      Printf.sprintf "ns(%s,[%s])" (q name)
        (String.concat "," (List.map entry_dump tools))

let entries_dump es = "[" ^ String.concat "," (List.map entry_dump es) ^ "]"
let strs_dump ss = "[" ^ String.concat "," (List.map q ss) ^ "]"
let ostrs = function None -> "~" | Some ss -> strs_dump ss

let call_dump (c : tool_call) =
  Printf.sprintf "call(id=%s,name=%s,ns=%s,pe=%s,input=%s,native=%s)" (q c.id)
    (q c.name) (ostr c.namespace) (obool c.provider_executed)
    (jcanon c.input) (ojson c.native)

let part_dump = function
  | Text t -> "text(" ^ q t ^ ")"
  | Tool_call c -> call_dump c
  | Other j -> "other(" ^ jcanon j ^ ")"

let changes_dump (ch : tool_changes) =
  Printf.sprintf "changes(add=%s,remove=%s)" (entries_dump ch.add)
    (strs_dump ch.remove)

let ochanges = function None -> "~" | Some ch -> changes_dump ch

let msg_dump (m : message) =
  Printf.sprintf
    "msg(role=%s,content=[%s],tools=%s,tid=%s,tname=%s,tns=%s,tresult=%s,tnative=%s)"
    (q m.role)
    (String.concat "," (List.map part_dump m.content))
    (ochanges m.tools) (ostr m.tool_id) (ostr m.tool_name)
    (ostr m.tool_namespace) (ojson m.tool_result) (ojson m.tool_native)

let msgs_dump ms = "[" ^ String.concat "," (List.map msg_dump ms) ^ "]"

let choice_dump = function
  | None -> "~"
  | Some c ->
      Printf.sprintf "choice(%s,dp=%s)" (q c.kind) (obool c.disable_parallel)

let req_dump (r : request) =
  Printf.sprintf
    "req(model=%s,provider=%s,tools=%s,messages=%s,choice=%s,updates=%s,kinds=%s,decl=%b,place=%b)"
    (q r.model_id) (q r.provider) (entries_dump r.tools)
    (msgs_dump r.messages) (choice_dump r.tool_choice)
    (ostrs r.tool_updates) (ostrs r.encoding_kinds)
    (r.declarable <> None) (r.placeable <> None)

let meter_dump (m : meter) =
  "["
  ^ String.concat "," (List.map (fun (k, v) -> q k ^ "=" ^ obits v) m)
  ^ "]"

let ometer = function None -> "~" | Some m -> meter_dump m

let flow_dump (f : flow) =
  Printf.sprintf "flow(in=%s,out=%s)" (ometer f.input) (ometer f.output)

let oflow = function None -> "~" | Some f -> flow_dump f

let usage_dump (u : usage) =
  Printf.sprintf
    "usage(ctx=%s,in=%s,out=%s,noncached=%s,cacheread=%s,cachewrite=%s,reason=%s,total=%s,web=%s,image=%s,audio=%s,video=%s,exp=%s,cost=%s,native=%s)"
    (obits u.context_tokens) (obits u.input_tokens) (obits u.output_tokens)
    (obits u.non_cached_input_tokens) (obits u.cache_read_input_tokens)
    (obits u.cache_write_input_tokens) (obits u.reasoning_tokens)
    (obits u.total_tokens) (obits u.web_searches) (oflow u.image)
    (oflow u.audio) (oflow u.video) (ometer u.experimental)
    (match u.cost with
     | None -> "~"
     | Some (v, src) -> bits v ^ ":" ^ q src)
    (ojson u.native)

let ousage = function None -> "~" | Some u -> usage_dump u

let resp_dump (r : response) =
  Printf.sprintf "resp(msg=%s,finish=%s,usage=%s)" (msg_dump r.message)
    (q r.finish_reason) (ousage r.usage)

let pending_dump (p : pending_call) =
  Printf.sprintf "pending(call=%s,error=%s)" (call_dump p.call)
    (ostr p.error)

let pendings_dump ps =
  "[" ^ String.concat "," (List.map pending_dump ps) ^ "]"

let dispatch_dump (d : dispatch_result) =
  Printf.sprintf "dispatch(result=%s,events=[%s])" (jcanon d.result)
    (String.concat "," (List.map jcanon d.events))

let event_dump = function
  | Step_start -> "step_start"
  | Text_delta t -> "text_delta(" ^ q t ^ ")"
  | Tool_call_event c -> "tool_call_event(" ^ call_dump c ^ ")"
  | Tool_input_error_event e ->
      Printf.sprintf "tool_input_error(id=%s,name=%s,ns=%s,raw=%s)" (q e.id)
        (q e.name) (ostr e.namespace) (q e.raw)
  | Tool_result_event { id; name; namespace; result; native } ->
      Printf.sprintf "tool_result(id=%s,name=%s,ns=%s,result=%s,native=%s)"
        (q id) (q name) (ostr namespace) (jcanon result) (ojson native)
  | Step_finish { reason; usage } ->
      Printf.sprintf "step_finish(%s,%s)" (q reason) (ousage usage)
  | Finish { reason; usage } ->
      Printf.sprintf "finish(%s,%s)" (q reason) (ousage usage)
  | Other_event -> "other_event"

let events_dump es = "[" ^ String.concat "," (List.map event_dump es) ^ "]"

(* ---- shared builders ---- *)

let jobj fields = Json.Object fields
let jstr s = Json.String s
let jnum n = Json.Number n

let def name = Tool_updates.define name ("desc " ^ name) (jobj [ ("type", jstr "object") ])

let def_out name =
  Tool_updates.define ~output_schema:(jobj [ ("type", jstr "string") ]) name
    ("desc " ^ name) (jobj [ ("type", jstr "object") ])

let call ?namespace ?provider_executed ?native id name input =
  { id; name; namespace; input; provider_executed; native }

let usage1 =
  {
    empty_usage with
    context_tokens = Some 100.5;
    input_tokens = Some 10.0;
    output_tokens = Some 4.5;
    total_tokens = Some 14.5;
    cost = Some (0.25, "provider");
    native = Some (jobj [ ("raw", jstr "u1") ]);
  }

let usage2 =
  {
    empty_usage with
    input_tokens = Some 2.5;
    reasoning_tokens = Some 1.5;
    web_searches = Some 3.0;
    image =
      Some
        {
          input = Some [ ("count", Some 2.0); ("pixels", None) ];
          output = Some [ ("count", Some 1.0) ];
        };
    experimental = Some [ ("x", Some 1.0); ("y", None) ];
    cost = Some (0.5, "estimate");
  }

(* ---- sections ---- *)

let section_constructors () =
  out "ctor.user" (msg_dump (user "hello \\ world\n"));
  out "ctor.system" (msg_dump (system "sys"));
  out "ctor.assistant" (msg_dump (assistant [ Text "a"; Other (jnum "7") ]));
  out "ctor.tools_default" (msg_dump (tools_message ()));
  out "ctor.tools_full"
    (msg_dump (tools_message ~add:[ def "alpha"; def_out "beta" ] ~remove:[ "old" ] ()));
  out "ctor.tool_msg" (msg_dump (tool_message ~id:"t1" ~name:"alpha" (jstr "done")));
  out "ctor.tool_msg_ns"
    (msg_dump
       (tool_message ~id:"t2" ~name:"beta" ~namespace:"ns1"
          ~native:(jobj [ ("n", Json.Bool true) ]) Json.Null));
  out "ctor.message_full"
    (msg_dump
       (message ~tools:{ add = [ def "x" ]; remove = [] } ~tool_id:"id9"
          ~tool_name:"x" ~tool_namespace:"ns" ~tool_result:(jnum "1.5")
          ~tool_native:(jstr "nat") "tool" [ Text "body" ]));
  let mixed =
    assistant
      [
        Text "pre";
        Tool_call (call "c1" "alpha" (jobj [ ("a", jnum "1") ]));
        Other Json.Null;
        Tool_call
          (call ~namespace:"ns" ~provider_executed:true
             ~native:(jstr "nv") "c2" "beta" Json.Null);
      ]
  in
  out "ctor.tool_calls_of"
    ("[" ^ String.concat "," (List.map call_dump (tool_calls_of mixed)) ^ "]");
  out "ctor.tool_calls_none"
    ("["
    ^ String.concat "," (List.map call_dump (tool_calls_of (user "hi")))
    ^ "]");
  out "ctor.request_default"
    (req_dump (request ~model_id:"m1" ~provider:"p1" [ user "hi" ]));
  out "ctor.request_full"
    (req_dump
       (request ~tools:[ def "alpha" ]
          ~tool_choice:{ kind = "required"; disable_parallel = Some true }
          ~tool_updates:[ "add"; "remove" ] ~encoding_kinds:[ "add" ]
          ~declarable:(fun _ -> true) ~placeable:(fun _ _ -> true)
          ~model_id:"m2" ~provider:"p2" [ system "s"; user "u" ]));
  out "ctor.empty_usage" (usage_dump empty_usage);
  out "ctor.invalid_call"
    (call_dump
       (invalid_call
          { id = "bad1"; name = "alpha"; namespace = Some "ns"; raw = "{oops" }))

let section_pending () =
  let resp finish =
    {
      message =
        assistant
          [
            Text "thinking";
            Tool_call (call "c1" "alpha" (jobj []));
            Tool_call (call ~provider_executed:true "c2" "beta" (jobj []));
            Tool_call (call ~provider_executed:false "c3" "gamma" (jobj []));
          ];
      finish_reason = finish;
      usage = None;
    }
  in
  let invalid =
    [
      { id = "bad1"; name = "delta"; namespace = None; raw = "[1," };
      { id = "bad2"; name = "eps"; namespace = Some "ns"; raw = "" };
    ]
  in
  out "pending.stop" (pendings_dump (pending_calls (resp "stop") invalid));
  out "pending.tool_calls"
    (pendings_dump (pending_calls (resp "tool-calls") []));
  out "pending.length" (pendings_dump (pending_calls (resp "length") invalid));
  let calls = pending_calls (resp "stop") invalid in
  out "pending.with_invalid_empty"
    (msg_dump (with_invalid_calls (user "x") []));
  out "pending.with_invalid"
    (msg_dump
       (with_invalid_calls (assistant [ Text "a" ])
          [ call "z1" "zeta" (jobj []) ]));
  out "pending.step_assistant" (msg_dump (step_assistant (resp "stop") calls));
  let results =
    List.map
      (fun i ->
        { result = jobj [ ("r", jnum (string_of_int i)) ]; events = [ jstr "ev" ] })
      [ 0; 1; 2; 3 ]
  in
  out "pending.step_messages"
    (msgs_dump (step_messages (resp "stop") calls results));
  List.iter
    (fun (label, choice) ->
      let req =
        request ~tools:[ def "alpha" ] ?tool_choice:choice ~model_id:"m"
          ~provider:"p" [ user "hi" ]
      in
      out ("pending.next_" ^ label)
        (req_dump (next_request req (resp "stop") calls results)))
    [
      ("required", Some { kind = "required"; disable_parallel = Some true });
      ("tool", Some { kind = "tool"; disable_parallel = None });
      ("auto", Some { kind = "auto"; disable_parallel = Some false });
      ("none_kind", Some { kind = "none"; disable_parallel = None });
      ("absent", None);
    ]

let section_usage () =
  out "usage.add_count_nn" (obits (add_count None None));
  out "usage.add_count_sn" (obits (add_count (Some 1.5) None));
  out "usage.add_count_ns" (obits (add_count None (Some (-2.5))));
  out "usage.add_count_ss" (obits (add_count (Some 1.5) (Some 2.25)));
  out "usage.add_counts_nn" (ometer (add_counts None None));
  out "usage.add_counts_left_none"
    (ometer (add_counts None (Some [ ("a", Some 1.0) ])));
  out "usage.add_counts_right_none"
    (ometer (add_counts (Some [ ("a", None) ]) None));
  out "usage.add_counts_merge"
    (ometer
       (add_counts
          (Some [ ("a", Some 1.0); ("b", None); ("a", Some 99.0) ])
          (Some [ ("b", Some 2.0); ("c", None); ("a", None) ])));
  out "usage.add_flow_nn" (oflow (add_flow None None));
  out "usage.add_flow_left"
    (oflow (add_flow (Some { input = Some [ ("a", Some 1.0) ]; output = None }) None));
  out "usage.add_flow_merge"
    (oflow
       (add_flow
          (Some
             {
               input = Some [ ("a", Some 1.0) ];
               output = Some [ ("b", Some 2.0) ];
             })
          (Some
             {
               input = Some [ ("a", Some 0.5); ("c", None) ];
               output = None;
             })));
  let cost_dump = function
    | None -> "~"
    | Some (v, s) -> bits v ^ ":" ^ q s
  in
  out "usage.add_cost_nn" (cost_dump (add_cost None None));
  out "usage.add_cost_left" (cost_dump (add_cost (Some (1.0, "provider")) None));
  out "usage.add_cost_right" (cost_dump (add_cost None (Some (2.0, "estimate"))));
  out "usage.add_cost_pp"
    (cost_dump (add_cost (Some (1.0, "provider")) (Some (2.5, "provider"))));
  out "usage.add_cost_pe"
    (cost_dump (add_cost (Some (1.0, "provider")) (Some (2.5, "estimate"))));
  out "usage.add_cost_ee"
    (cost_dump (add_cost (Some (1.0, "estimate")) (Some (2.5, "other"))));
  out "usage.add_usage_nn" (ousage (add_usage None None));
  out "usage.add_usage_left_none" (ousage (add_usage None (Some usage1)));
  out "usage.add_usage_right_none" (ousage (add_usage (Some usage1) None));
  out "usage.add_usage_merge" (ousage (add_usage (Some usage1) (Some usage2)));
  out "usage.add_usage_ctx_latest"
    (ousage
       (add_usage (Some usage1)
          (Some { empty_usage with context_tokens = Some 55.0 })));
  out "usage.add_usage_full"
    (ousage
       (add_usage
          (Some
             {
               usage1 with
               audio = Some { input = Some [ ("s", Some 1.0) ]; output = None };
               video = Some { input = None; output = Some [ ("f", Some 24.0) ] };
               experimental = Some [ ("y", Some 3.0); ("z", Some 4.0) ];
             })
          (Some
             {
               usage2 with
               audio = Some { input = Some [ ("s", Some 2.0) ]; output = Some [ ("s", Some 1.0) ] };
               non_cached_input_tokens = Some 7.0;
               cache_read_input_tokens = Some 1.0;
               cache_write_input_tokens = Some 2.0;
             })))

let collect_dump = function
  | Error e -> "error(" ^ q e ^ ")"
  | Ok c ->
      Printf.sprintf "collected(msg=%s,steps=[%s],messages=%s,usage=%s,finish=%s)"
        (msg_dump c.message)
        (String.concat "," (List.map resp_dump c.steps))
        (msgs_dump c.messages) (ousage c.usage) (q c.finish_reason)

let section_collect () =
  out "collect.empty" (collect_dump (collect []));
  out "collect.finish_only"
    (collect_dump (collect [ Finish { reason = "stop"; usage = Some usage1 } ]));
  out "collect.text_finish"
    (collect_dump
       (collect
          [
            Step_start;
            Text_delta "hel";
            Text_delta "lo";
            Finish { reason = "stop"; usage = Some usage1 };
          ]));
  out "collect.two_steps"
    (collect_dump
       (collect
          [
            Step_start;
            Text_delta "first";
            Tool_call_event (call "c1" "alpha" (jobj [ ("x", jnum "1") ]));
            Step_finish { reason = "tool-calls"; usage = Some usage1 };
            Tool_result_event
              {
                id = "c1";
                name = "alpha";
                namespace = None;
                result = jobj [ ("type", jstr "json"); ("value", jnum "42") ];
                native = None;
              };
            Step_start;
            Text_delta "second";
            Step_finish { reason = "stop"; usage = Some usage2 };
            Finish { reason = "stop"; usage = Some usage2 };
          ]));
  out "collect.invalid_match"
    (collect_dump
       (collect
          [
            Step_start;
            Text_delta "try";
            Tool_input_error_event
              { id = "bad1"; name = "alpha"; namespace = None; raw = "{x" };
            Step_finish { reason = "tool-calls"; usage = None };
            Tool_result_event
              {
                id = "bad1";
                name = "alpha";
                namespace = None;
                result = jobj [ ("type", jstr "error"); ("value", jstr "bad") ];
                native = Some (jstr "nat");
              };
            Tool_result_event
              {
                id = "other";
                name = "beta";
                namespace = Some "ns";
                result = jstr "r";
                native = None;
              };
            Step_start;
            Text_delta "done";
            Finish { reason = "stop"; usage = None };
          ]));
  out "collect.result_not_between"
    (collect_dump
       (collect
          [
            Step_start;
            Tool_result_event
              {
                id = "c9";
                name = "alpha";
                namespace = None;
                result = jstr "ignored";
                native = None;
              };
            Other_event;
            Text_delta "kept";
            Finish { reason = "length"; usage = None };
          ]));
  out "collect.no_finish"
    (collect_dump
       (collect
          [
            Step_start;
            Text_delta "partial";
            Step_finish { reason = "tool-calls"; usage = Some usage1 };
          ]));
  out "collect.finish_between"
    (collect_dump
       (collect
          [
            Step_start;
            Text_delta "a";
            Step_finish { reason = "stop"; usage = Some usage1 };
            Finish { reason = "stop"; usage = Some usage2 };
          ]));
  out "collect.other_and_order"
    (collect_dump
       (collect
          [
            Other_event;
            Text_delta "1";
            Tool_call_event (call "c1" "alpha" Json.Null);
            Text_delta "2";
            Tool_input_error_event
              { id = "b"; name = "beta"; namespace = Some "ns"; raw = "?" };
            Finish { reason = "stop"; usage = None };
          ]))

let section_plan () =
  let base messages =
    request ~tools:[ def "alpha"; def "beta" ] ~model_id:"m" ~provider:"p"
      messages
  in
  out "plan.tools_update_system"
    (ochanges (tools_update (tools_message ~add:[ def "x" ] ())));
  out "plan.tools_update_user"
    (ochanges
       (tools_update
          (message ~tools:{ add = [ def "x" ]; remove = [] } "user" [])));
  out "plan.tools_update_none" (ochanges (tools_update (system "s")));
  out "plan.adds_tools_true"
    (string_of_bool
       (adds_tools (base [ tools_message ~add:[ def "x" ] (); user "hi" ])));
  out "plan.adds_tools_remove_only"
    (string_of_bool
       (adds_tools (base [ tools_message ~remove:[ "alpha" ] (); user "hi" ])));
  out "plan.adds_tools_none"
    (string_of_bool (adds_tools (base [ system "s"; user "hi" ])));
  let kinds_req updates kinds =
    request ?tool_updates:updates ?encoding_kinds:kinds ~model_id:"m"
      ~provider:"p" []
  in
  out "plan.kinds_both"
    (strs_dump
       (tool_update_kinds
          (kinds_req (Some [ "add"; "remove"; "replace" ]) (Some [ "remove"; "add" ]))));
  out "plan.kinds_no_updates"
    (strs_dump (tool_update_kinds (kinds_req None (Some [ "add" ]))));
  out "plan.kinds_no_kinds"
    (strs_dump (tool_update_kinds (kinds_req (Some [ "add" ]) None)));
  out "plan.no_markers"
    (req_dump (plan (base [ system "s"; user "hi" ]) [ "add"; "remove"; "replace" ]));
  (* marker before first turn folds even when supported *)
  out "plan.before_first_turn"
    (req_dump
       (plan
          (base [ tools_message ~add:[ def "gamma" ] (); user "hi" ])
          [ "add"; "remove"; "replace" ]));
  (* native add after first turn *)
  out "plan.native_add"
    (req_dump
       (plan
          (base [ user "hi"; tools_message ~add:[ def "gamma" ] (); user "more" ])
          [ "add" ]));
  (* unsupported kind folds *)
  out "plan.unsupported_add"
    (req_dump
       (plan (base [ user "hi"; tools_message ~add:[ def "gamma" ] () ]) [ "remove" ]));
  (* replace of declared name *)
  out "plan.native_replace"
    (req_dump
       (plan
          (base [ user "hi"; tools_message ~add:[ def_out "alpha" ] () ])
          [ "replace" ]));
  out "plan.replace_as_add_unsupported"
    (req_dump
       (plan (base [ user "hi"; tools_message ~add:[ def_out "alpha" ] () ]) [ "add" ]));
  (* remove current / nonexistent *)
  out "plan.native_remove"
    (req_dump
       (plan (base [ user "hi"; tools_message ~remove:[ "alpha"; "ghost" ] () ]) [ "remove" ]));
  out "plan.remove_ghost_only"
    (req_dump
       (plan (base [ user "hi"; tools_message ~remove:[ "ghost" ] () ]) [ "remove" ]));
  (* remove then re-add same name in one marker: not a removal *)
  out "plan.remove_and_readd"
    (req_dump
       (plan
          (base
             [ user "hi"; tools_message ~add:[ def_out "alpha" ] ~remove:[ "alpha" ] () ])
          [ "replace" ]));
  (* cut: first marker unsupported folds, later supported stays *)
  out "plan.cut_middle"
    (req_dump
       (plan
          (base
             [
               user "hi";
               tools_message ~add:[ def "gamma" ] ();
               assistant [ Text "ok" ];
               tools_message ~remove:[ "beta" ] ();
               user "next";
             ])
          [ "remove" ]));
  (* all native *)
  out "plan.all_native"
    (req_dump
       (plan
          (base
             [
               user "hi";
               tools_message ~add:[ def "gamma" ] ();
               tools_message ~remove:[ "alpha" ] ();
             ])
          [ "add"; "remove" ]));
  (* declarable deny *)
  let decl_req =
    request ~tools:[ def "alpha" ]
      ~declarable:(fun e -> Tool_updates.entry_name e <> "gamma")
      ~model_id:"m" ~provider:"p"
      [ user "hi"; tools_message ~add:[ def "gamma" ] () ]
  in
  out "plan.declarable_deny" (req_dump (plan decl_req [ "add" ]));
  let decl_req2 =
    request ~tools:[ def "alpha"; def "beta" ]
      ~declarable:(fun e -> Tool_updates.entry_name e <> "beta")
      ~model_id:"m" ~provider:"p"
      [ user "hi"; tools_message ~remove:[ "beta" ] () ]
  in
  out "plan.declarable_deny_removed" (req_dump (plan decl_req2 [ "remove" ]));
  (* placeable deny by index *)
  let place_req =
    request ~tools:[ def "alpha" ] ~placeable:(fun _ i -> i <> 1)
      ~model_id:"m" ~provider:"p"
      [ user "hi"; tools_message ~add:[ def "gamma" ] () ]
  in
  out "plan.placeable_deny" (req_dump (plan place_req [ "add" ]));
  (* folded marker with content keeps message, clears tools/tool_id *)
  let content_marker =
    message ~tools:{ add = [ def "gamma" ]; remove = [] } ~tool_id:"tid1"
      "system" [ Text "note" ]
  in
  out "plan.folded_content_marker"
    (req_dump (plan (base [ user "hi"; content_marker ]) []));
  (* namespace withdrawn counts as remove *)
  let ns_req =
    request
      ~tools:[ Tool_updates.namespace "grp" [ def "one"; def "two" ] ]
      ~model_id:"m" ~provider:"p"
      [
        user "hi";
        tools_message
          ~add:[ Tool_updates.namespace "grp" [ def "one" ] ]
          ();
      ]
  in
  out "plan.ns_withdrawn_replace_only" (req_dump (plan ns_req [ "replace" ]));
  out "plan.ns_withdrawn_both" (req_dump (plan ns_req [ "replace"; "remove" ]));
  (* replace a name removed since: still replace *)
  out "plan.replace_after_remove"
    (req_dump
       (plan
          (base
             [
               user "hi";
               tools_message ~remove:[ "alpha" ] ();
               tools_message ~add:[ def_out "alpha" ] ();
             ])
          [ "remove"; "replace" ]));
  (* plan_tool_updates / fold_tool_updates *)
  let ptu =
    request ~tools:[ def "alpha" ] ~tool_updates:[ "add"; "remove" ]
      ~encoding_kinds:[ "add" ] ~model_id:"m" ~provider:"p"
      [ user "hi"; tools_message ~add:[ def "gamma" ] () ]
  in
  out "plan.plan_tool_updates" (req_dump (plan_tool_updates ptu));
  out "plan.fold_tool_updates" (req_dump (fold_tool_updates ptu));
  (* map_tool_updates *)
  out "plan.map_no_markers"
    (req_dump (map_tool_updates (base [ user "hi" ]) (fun _ -> [])));
  out "plan.map_clear"
    (req_dump
       (map_tool_updates
          (base [ user "hi"; tools_message ~add:[ def "gamma" ] ~remove:[ "alpha" ] () ])
          (fun _ -> [])));
  out "plan.map_reverse"
    (req_dump
       (map_tool_updates
          (base
             [ tools_message ~add:[ def "gamma"; def "delta" ] (); user "hi" ])
          List.rev));
  out "plan.map_append"
    (req_dump
       (map_tool_updates
          (base [ user "hi"; tools_message ~add:[ def "gamma" ] () ])
          (fun adds -> adds @ [ def "extra" ])))

let section_validate () =
  let v label tools =
    out label
      (match validate_tools tools with
       | Ok () -> "ok"
       | Error e -> "error(" ^ q e ^ ")")
  in
  v "validate.ok" [ def "alpha"; def "beta" ];
  v "validate.dup_top" [ def "alpha"; def "alpha" ];
  v "validate.top_and_ns_same"
    [ def "grp"; Tool_updates.namespace "grp" [ def "one" ] ];
  v "validate.dup_in_ns"
    [ Tool_updates.namespace "grp" [ def "one"; def "one" ] ];
  v "validate.dup_nested"
    [
      Tool_updates.namespace "outer"
        [ Tool_updates.namespace "inner" [ def "x"; def "x" ] ];
    ];
  v "validate.ns_names_reused_across"
    [
      Tool_updates.namespace "a" [ def "one" ];
      Tool_updates.namespace "b" [ def "one" ];
    ];
  let vp label prompt messages =
    out label
      (match validate_prompt_messages ~prompt ~messages with
       | Ok () -> "ok"
       | Error e -> "error(" ^ q e ^ ")")
  in
  vp "validate.prompt_only" (Some "hi") None;
  vp "validate.messages_only" None (Some [ user "hi" ]);
  vp "validate.both" (Some "hi") (Some []);
  vp "validate.neither" None None

let outcome_dump = function
  | Error e -> "error(" ^ q e ^ ")"
  | Ok o ->
      Printf.sprintf
        "outcome(events=%s,requests=[%s],finish=%s,usage=%s,steps=[%s])"
        (events_dump o.events_out)
        (String.concat "," (List.map req_dump o.requests))
        (q o.finish_reason) (ousage o.total_usage)
        (String.concat "," (List.map resp_dump o.steps_done))

let step ?(usage = None) ?(invalid = []) ?stream_error finish events =
  { events; finish_reason = finish; usage; invalid; stream_error }

let section_loop () =
  let initial =
    request ~tools:[ def "alpha" ] ~model_id:"m" ~provider:"p" [ user "hi" ]
  in
  let echo_tool =
    loop_tool "alpha" (fun input -> Ok (jobj [ ("echo", input) ]))
  in
  out "loop.single_stop"
    (outcome_dump
       (run_loop ~initial ~tools:[]
          ~steps:[ step ~usage:(Some usage1) "stop" [ Text_delta "hello" ] ]
          ()));
  out "loop.tool_roundtrip"
    (outcome_dump
       (run_loop ~initial ~tools:[ echo_tool ]
          ~steps:
            [
              step ~usage:(Some usage1) "tool-calls"
                [
                  Text_delta "calling";
                  Tool_call_event
                    (call "c1" "alpha" (jobj [ ("x", jnum "1") ]));
                ];
              step ~usage:(Some usage2) "stop" [ Text_delta "done" ];
            ]
          ()));
  out "loop.invalid_call"
    (outcome_dump
       (run_loop ~initial ~tools:[ echo_tool ]
          ~steps:
            [
              step ~invalid:[ { id = "bad1"; name = "alpha"; namespace = None; raw = "{x" } ]
                "tool-calls" [ Text_delta "try" ];
              step "stop" [ Text_delta "recovered" ];
            ]
          ()));
  out "loop.unknown_tool"
    (outcome_dump
       (run_loop ~initial ~tools:[ echo_tool ]
          ~steps:
            [
              step "tool-calls"
                [ Tool_call_event (call ~namespace:"ns" "c1" "ghost" Json.Null) ];
              step "stop" [ Text_delta "ok" ];
            ]
          ()));
  out "loop.tool_error"
    (outcome_dump
       (run_loop ~initial
          ~tools:[ loop_tool "alpha" (fun _ -> Error "boom") ]
          ~steps:
            [
              step "tool-calls"
                [ Tool_call_event (call "c1" "alpha" Json.Null) ];
              step "stop" [];
            ]
          ()));
  out "loop.output_invalid"
    (outcome_dump
       (run_loop ~initial
          ~tools:
            [
              loop_tool ~output_valid:(fun _ -> false) "alpha"
                (fun _ -> Ok (jnum "1"));
            ]
          ~steps:
            [
              step "tool-calls"
                [ Tool_call_event (call "c1" "alpha" Json.Null) ];
              step "stop" [];
            ]
          ()));
  out "loop.proj_fixed_string"
    (outcome_dump
       (run_loop ~initial
          ~tools:
            [
              loop_tool ~to_model_output:(fun _ -> jstr "projected") "alpha"
                (fun _ -> Ok (jobj [ ("secret", jnum "1") ]));
            ]
          ~steps:
            [
              step "tool-calls"
                [ Tool_call_event (call "c1" "alpha" Json.Null) ];
              step "stop" [];
            ]
          ()));
  out "loop.proj_tool_result_value"
    (outcome_dump
       (run_loop ~initial
          ~tools:
            [
              loop_tool
                ~to_model_output:(fun _ ->
                  jobj [ ("type", jstr "error"); ("value", jstr "e1") ])
                "alpha" (fun _ -> Ok Json.Null);
            ]
          ~steps:
            [
              step "tool-calls"
                [ Tool_call_event (call "c1" "alpha" Json.Null) ];
              step "stop" [];
            ]
          ()));
  out "loop.proj_content"
    (outcome_dump
       (run_loop ~initial
          ~tools:
            [
              loop_tool
                ~to_model_output:(fun _ ->
                  jobj
                    [
                      ("type", jstr "content");
                      ( "value",
                        Json.Array
                          [
                            jobj [ ("type", jstr "text"); ("text", jstr "hi") ];
                            jobj
                              [
                                ("type", jstr "file");
                                ("uri", jstr "file:///x");
                                ("mime", jstr "text/plain");
                              ];
                          ] );
                    ])
                "alpha" (fun _ -> Ok Json.Null);
            ]
          ~steps:
            [
              step "tool-calls"
                [ Tool_call_event (call "c1" "alpha" Json.Null) ];
              step "stop" [];
            ]
          ()));
  out "loop.proj_content_invalid"
    (outcome_dump
       (run_loop ~initial
          ~tools:
            [
              loop_tool
                ~to_model_output:(fun _ ->
                  jobj
                    [
                      ("type", jstr "content");
                      ("value", Json.Array [ jobj [ ("type", jstr "text") ] ]);
                    ])
                "alpha" (fun _ -> Ok Json.Null);
            ]
          ~steps:
            [
              step "tool-calls"
                [ Tool_call_event (call "c1" "alpha" Json.Null) ];
              step "stop" [];
            ]
          ()));
  out "loop.string_result"
    (outcome_dump
       (run_loop ~initial
          ~tools:[ loop_tool "alpha" (fun _ -> Ok (jstr "plain")) ]
          ~steps:
            [
              step "tool-calls"
                [ Tool_call_event (call "c1" "alpha" Json.Null) ];
              step "stop" [];
            ]
          ()));
  out "loop.ns_tool_qualified"
    (outcome_dump
       (run_loop ~initial
          ~tools:
            [ loop_tool ~namespace:"grp" "alpha" (fun _ -> Ok (jnum "5")) ]
          ~steps:
            [
              step "tool-calls"
                [
                  Tool_call_event
                    (call ~namespace:"grp" "c1" "alpha" Json.Null);
                ];
              step "stop" [];
            ]
          ()));
  out "loop.ns_tool_bare_name"
    (outcome_dump
       (run_loop ~initial
          ~tools:
            [ loop_tool ~namespace:"grp" "alpha" (fun _ -> Ok (jnum "6")) ]
          ~steps:
            [
              step "tool-calls"
                [ Tool_call_event (call "c1" "grp.alpha" Json.Null) ];
              step "stop" [];
            ]
          ()));
  out "loop.length_stops"
    (outcome_dump
       (run_loop ~initial ~tools:[ echo_tool ]
          ~steps:
            [
              step "length"
                [ Tool_call_event (call "c1" "alpha" Json.Null) ];
              step "stop" [ Text_delta "never" ];
            ]
          ()));
  out "loop.until_steps"
    (outcome_dump
       (run_loop ~initial ~tools:[ echo_tool ]
          ~steps:
            [
              step "tool-calls"
                [ Tool_call_event (call "c1" "alpha" Json.Null) ];
              step "stop" [ Text_delta "never" ];
            ]
          ~until:(fun steps -> List.length steps >= 1) ()));
  out "loop.stream_error"
    (outcome_dump
       (run_loop ~initial ~tools:[]
          ~steps:[ step ~stream_error:"conn reset" "stop" [] ] ()));
  out "loop.exhausted"
    (outcome_dump
       (run_loop ~initial ~tools:[ echo_tool ]
          ~steps:
            [
              step "tool-calls"
                [ Tool_call_event (call "c1" "alpha" Json.Null) ];
            ]
          ()));
  out "loop.provider_executed_only"
    (outcome_dump
       (run_loop ~initial ~tools:[ echo_tool ]
          ~steps:
            [
              step "tool-calls"
                [
                  Tool_call_event
                    (call ~provider_executed:true "c1" "alpha" Json.Null);
                ];
            ]
          ()));
  out "loop.multi_call_mixed"
    (outcome_dump
       (run_loop ~initial
          ~tools:
            [
              echo_tool;
              loop_tool "beta" (fun _ -> Error "beta failed");
            ]
          ~steps:
            [
              step ~invalid:[ { id = "bad1"; name = "alpha"; namespace = None; raw = "?" } ]
                "tool-calls"
                [
                  Tool_call_event (call "c1" "alpha" (jnum "1"));
                  Tool_call_event (call "c2" "beta" Json.Null);
                  Tool_call_event (call "c3" "ghost" Json.Null);
                ];
              step "stop" [ Text_delta "end" ];
            ]
          ()));
  (* direct stub-face checks (local helpers in SLA) *)
  let trv label v =
    out label
      (string_of_bool (Ai_http_runtime.is_tool_result_value v)
      ^ " "
      ^ jcanon (Ai_http_runtime.default_tool_result_value v))
  in
  trv "trv.json" (jobj [ ("type", jstr "json"); ("value", jnum "1") ]);
  trv "trv.text_no_value" (jobj [ ("type", jstr "text") ]);
  trv "trv.content_ok"
    (jobj
       [
         ("type", jstr "content");
         ("value", Json.Array [ jobj [ ("type", jstr "text"); ("text", jstr "x") ] ]);
       ]);
  trv "trv.content_bad"
    (jobj [ ("type", jstr "content"); ("value", Json.Array [ jstr "x" ]) ]);
  trv "trv.string" (jstr "hello");
  trv "trv.number" (jnum "3");
  trv "trv.extra_fields"
    (jobj [ ("type", jstr "json"); ("value", Json.Null); ("extra", jnum "1") ])

let section_text () =
  let t label r =
    out label
      (match r with
       | Ok s -> "ok(" ^ q s ^ ")"
       | Error (kind, msg) -> "error(" ^ q kind ^ "," ^ q msg ^ ")")
  in
  t "text.stop" (text_answer ~finish_reason:"stop" ~partial:"answer" ());
  t "text.stop_empty" (text_answer ~finish_reason:"stop" ~partial:"" ());
  t "text.length" (text_answer ~finish_reason:"length" ~partial:"part" ());
  t "text.refusal"
    (text_answer ~finish_reason:"content-filter" ~raw:"refusal" ~partial:"" ());
  t "text.other_raw"
    (text_answer ~finish_reason:"error" ~raw:"something" ~partial:"p" ());
  t "text.built"
    (text_answer ~built:true ~finish_reason:"stop" ~partial:"a" ());
  t "text.has_tools"
    (text_answer ~has_tools:true ~finish_reason:"stop" ~partial:"a" ());
  t "text.has_choice"
    (text_answer ~has_tool_choice:true ~finish_reason:"stop" ~partial:"a" ());
  t "text.has_tool_messages"
    (text_answer ~has_tool_messages:true ~finish_reason:"stop" ~partial:"a" ())

let () =
  section_constructors ();
  section_pending ();
  section_usage ();
  section_collect ();
  section_plan ();
  section_validate ();
  section_loop ();
  section_text ()
