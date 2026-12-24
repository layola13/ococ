(* par448: transcript/markdown/tool rescan vs opencode v2.6.6
   (TS TUI routes/session/{index,message-parts,find}.tsx/ts,
   util/{tool-display,collapse-tool-output,locale,todo}.ts,
   util/execute-output.ts; original read as text only, never
   compiled or run).

   Authority note: par444 settled that where cli-rs differs
   from the TS TUI, TS is the shipped surface and wins
   (docs/UPSTREAM-2.6.4.md "align to TS").  Two cli-rs-based
   divergences from earlier lines remained in this area:

   - Find over a running compaction: find.ts findParts takes
     the summary for every status !== "failed", and
     CompactionMessage streams that partial summary on
     screen, so it is searchable.  par256 excluded it per
     cli-rs find.rs.  Restored: running summary (trimmed)
     is a find part and matches; a failed compaction still
     searches its error, an aborted one nothing.
   - Generic tool details output: TS GenericTool paints
     stripAnsi(output.trim()) and expandable reads the same
     value -- JS trim, so U+FEFF edges trim and U+0085
     edges stay.  par356/par360 Rust-trimmed per cli-rs
     generic.rs (the reverse on both).  Aligned to TS in
     both the details paint and the toggle span; the now
     unused Rust-trim helpers are gone.

   Rescanned without further provable gaps: shell/execute
   output trim+strip order, read range and glob/grep count
   truthiness, subagent model label, changeCounts,
   diagnostics parse, todo markers, collapse budgets,
   locale number/truncateMiddle, formatExecuteOutput. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par448: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let join = String.concat "\n"
let str k v = (k, Message.String v)
let nel = "\194\133" (* U+0085 *)
let bom = "\239\187\191" (* U+FEFF *)

(* --- find: running compaction summary is searchable --- *)

let compaction id status =
  Message.Compaction
    { base = Message.base ~id (); reason = "auto"; status }

let failed_compaction id type_ message =
  compaction id
    (Message.Compaction_failed
       {
         error =
           {
             Message.type_;
             message;
             status = None;
             retryAfterMs = None;
             response_body = None;
           };
         cost = None;
         tokens = None;
       })

let () =
  let messages =
    [
      compaction "c_run"
        (Message.Compaction_running { summary = "  needle partial  " });
      compaction "c_blank"
        (Message.Compaction_running { summary = "   " });
      failed_compaction "c_fail" "unknown" "needle broke";
      failed_compaction "c_abort" "aborted" "needle cancelled";
    ]
  in
  let parts = Tui_find.parts_of_messages messages in
  let part id =
    List.find_opt (fun (p : Tui_find.part) -> p.message_id = id) parts
  in
  check "running compaction is a find part"
    (match part "c_run" with
     | Some p -> p.part_id = "message" && p.text = "needle partial" && p.markdown
     | None -> false);
  check "blank running summary is no part" (part "c_blank" = None);
  check "failed compaction searches its error"
    (match part "c_fail" with
     | Some p -> p.text = "needle broke"
     | None -> false);
  check "aborted compaction searches nothing" (part "c_abort" = None);
  let matches = Tui_find.matches messages "needle" in
  (* Corrected by par700: findParts walks the rows, and
     rows.ts moves the pending running compaction after the
     settled failed one, so the failed match comes first. *)
  check "matches cover running + failed, not aborted"
    (List.map (fun (m : Tui_find.match_) -> m.message_id) matches
     = [ "c_fail"; "c_run" ])

(* --- generic details: JS trim in paint and toggle span --- *)

let tool name state =
  Message.Tool
    {
      id = "tool-1";
      name;
      executed = None;
      native = None;
      state;
      time_created = 0L;
      time_ran = None;
      time_completed = None;
    }

let generic ?(input = [ str "arg" "value" ]) output =
  tool "custom_tool"
    (Message.Completed
       {
         input;
         content = [ Message.ToolText { text = output } ];
         metadata = None;
       })

let details output =
  join
    (Tui_message.tool_part_lines ~color:false ~width:80
       ~expanded_keys:[ "details tool-1" ] (generic output))

let model : Message.model_ref =
  { providerID = "p"; id = "m"; variant = None }

let span_keys part =
  let message =
    Message.assistant ~agent:"build" ~model ~time_completed:1L [ part ]
  in
  Tui_message.group_summary_spans ~color:false
    ~verbosity:Tui_message.High ~width:80 [ message ]
  |> List.map (fun (span : Tui_message.summary_span) -> span.span_key)

let () =
  check "details BOM edges trim (JS)"
    (contains (details (bom ^ "hello" ^ bom)) "output: hello"
     && not (contains (details (bom ^ "hello" ^ bom)) bom));
  check "details NEL edges stay (JS)"
    (contains (details (nel ^ "hello" ^ nel))
       ("output: " ^ nel ^ "hello" ^ nel));
  check "details spaces trim, ansi stripped after trim"
    (contains (details "  \027[31mhello\027[0m  ") "output: hello");
  check "details ansi-wrapped spaces stay"
    (contains (details "\027[31m  hello  \027[0m") "output:   hello");
  check "bom-only output not clickable"
    (not
       (List.mem "details tool-1"
          (span_keys (generic ~input:[] bom))));
  check "nel-only output clickable"
    (List.mem "details tool-1" (span_keys (generic ~input:[] nel)));
  check "input alone still clickable"
    (List.mem "details tool-1" (span_keys (generic bom)))

let () = print_endline "test_par448 ok"
