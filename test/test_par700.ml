(* par700: transcript running-compaction row order vs
   opencode v2.6.6 (source read as text only via git show
   v2.6.6:<path>, never compiled or run:
   packages/tui/src/routes/session/{rows,find}.ts).

   Gap fixed: rows.ts reduceSessionRows treats a running
   compaction as pending -- entries are
   [...nonPending, ...pendingCompactions, ...inputs] -- so
   its divider renders after every non-pending message,
   however early it was admitted, and grouping, shownError,
   turn flushing and findParts (which walks the rows) all see
   that order.  ococ rendered it in history position: a steer,
   shell or notice landing while compaction ran appeared
   below the divider, tools either side of it formed two
   activity groups instead of one, and find counted its
   summary in admission order.  Completed/failed compactions
   are not pending and keep their place. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par700: " ^ name)

let index_of haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    if i + n > h then -1
    else if String.sub haystack i n = needle then i
    else go (i + 1)
  in
  go 0

let contains haystack needle = index_of haystack needle >= 0

let model : Message.model_ref =
  { providerID = "prov700"; id = "mod700"; variant = None }

let assistant id content =
  Message.assistant ~id ~agent:"build" ~model ~finish:"stop"
    ~time_created:1_000L ~time_completed:2_000L content

let text_part text = Message.Text { text; native = None }

let compaction id status =
  Message.Compaction
    {
      base = { Message.id = id; metadata = None; time_created = 0L; extra = [] };
      reason = "auto";
      status;
    }

let running id summary =
  compaction id (Message.Compaction_running { summary })

let render ?verbosity messages =
  Tui_message.render_messages ~color:false ?verbosity ~width:80 messages
  |> String.concat "\n"

(* --- a message admitted after a running compaction renders
   above its divider --- *)
let () =
  let messages =
    [
      running "c700a" "partial700";
      assistant "a700a" [ text_part "answer700" ];
      Message.user ~id:"u700a" "steer700";
    ]
  in
  let out = render messages in
  check "running compaction divider present" (contains out "Compaction");
  check "later assistant above running compaction"
    (index_of out "answer700" < index_of out "Compaction");
  check "later user above running compaction"
    (index_of out "steer700" < index_of out "Compaction");
  check "partial summary still streams below divider"
    (index_of out "Compaction" < index_of out "partial700")

(* --- several running compactions keep their relative order,
   after all non-pending messages --- *)
let () =
  let messages =
    [
      running "c700b" "first700";
      Message.user ~id:"u700b" "prompt700";
      running "c700c" "second700";
      assistant "a700b" [ text_part "reply700" ];
    ]
  in
  let out = render messages in
  check "non-pending order kept"
    (index_of out "prompt700" < index_of out "reply700");
  check "pending compactions after non-pending"
    (index_of out "reply700" < index_of out "first700");
  check "pending compactions keep relative order"
    (index_of out "first700" < index_of out "second700")

(* --- pin: a running compaction already last, and settled
   compactions anywhere, do not move --- *)
let () =
  let tail =
    render
      [
        assistant "a700c" [ text_part "before700" ];
        running "c700d" "tail700";
      ]
  in
  check "running compaction at tail stays"
    (index_of tail "before700" < index_of tail "tail700");
  let settled =
    render
      [
        compaction "c700e"
          (Message.Compaction_completed
             {
               model = None;
               credentialID = None;
               native_messages = None;
               native_extra = [];
               summary = "done700";
               cost = None;
               tokens = None;
             });
        assistant "a700d" [ text_part "after700" ];
      ]
  in
  check "completed compaction keeps its place"
    (index_of settled "done700" < index_of settled "after700")

(* --- tools either side of a running compaction form one
   activity group (the reordered entries are adjacent) --- *)
let () =
  let tool id name =
    Message.Tool
      {
        id;
        name;
        executed = None;
        native = None;
        state =
          Message.Completed { input = []; content = []; metadata = None };
        time_created = 0L;
        time_ran = None;
        time_completed = Some 1L;
      }
  in
  (* non-terminal steps: a footer row between the tools would
     break the activity group in the original too *)
  let step id content =
    Message.assistant ~id ~agent:"build" ~model ~time_created:1_000L content
  in
  let messages =
    [
      step "a700e" [ tool "t700a" "read" ];
      running "c700f" "wip700";
      step "a700f" [ tool "t700b" "grep" ];
    ]
  in
  let out = render ~verbosity:Tui_message.Low messages in
  check "one activity group across running compaction"
    (contains out "1 read, 1 tool");
  check "activity group above running compaction"
    (index_of out "1 read, 1 tool" < index_of out "Compaction")

(* --- findParts walks the rows: the running summary is
   searched after later non-pending text --- *)
let () =
  let messages =
    [
      running "c700g" "needle700 partial";
      assistant "a700g" [ text_part "needle700 answer" ];
      Message.user ~id:"u700g" "needle700 prompt";
    ]
  in
  let ids =
    Tui_find.parts_of_messages messages
    |> List.map (fun (p : Tui_find.part) -> p.message_id ^ ":" ^ p.part_id)
  in
  check "find parts in row order"
    (ids = [ "a700g:text:0"; "u700g:message"; "c700g:message" ]);
  let matches = Tui_find.matches messages "needle700" in
  check "find matches in row order"
    (List.map (fun (m : Tui_find.match_) -> m.message_id) matches
    = [ "a700g"; "u700g"; "c700g" ])

(* --- anchors and the windowed body agree with the display
   order, not admission order --- *)
let () =
  let messages =
    [
      running "c700h" "summary700";
      assistant "a700h" [ text_part "anchored700" ];
    ]
  in
  let anchors =
    Tui_message.timeline_anchors ~color:false ~width:80 messages
  in
  let row_of id =
    List.find_opt
      (fun (a : Tui_message.timeline_anchor) -> a.anchor_message_id = id)
      anchors
    |> Option.map (fun (a : Tui_message.timeline_anchor) -> a.anchor_row)
  in
  (match (row_of "a700h", row_of "c700h") with
   | Some assistant_row, Some compaction_row ->
       check "assistant anchor above compaction anchor"
         (assistant_row < compaction_row)
   | Some assistant_row, None ->
       check "assistant anchor at top" (assistant_row <= 1)
   | _ -> check "assistant anchor present" false);
  let total, _offset, window =
    Tui_message.render_messages_window ~color:false ~width:80 ~height:100
      ~offset:(Some 0) messages
  in
  let window = String.concat "\n" window in
  check "window total covers both chunks" (total > 2);
  check "window order matches display order"
    (index_of window "anchored700" < index_of window "Compaction")
