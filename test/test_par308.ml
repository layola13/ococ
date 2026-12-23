(* par308: transcript/markdown/tool-display/subagent/todo/reasoning/
   compaction rescan vs opencode v2.6.6 TS TUI (packages/tui/src/
   routes/session/{index,message-parts,group-view,rows,activity-
   summary}.tsx, grouping/session.ts, util/{locale,todo,tool-display,
   collapse-tool-output,path-format}.ts, packages/util/src/
   {session-turn,duration,session-title-fallback}.ts; read as text
   only). *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par308: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i = i + n <= h && (String.sub haystack i n = needle || go (i + 1)) in
  n = 0 || go 0

let index_of haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    if i + n > h then -1
    else if String.sub haystack i n = needle then i
    else go (i + 1)
  in
  go 0

let join = String.concat "\n"
let str k v = (k, Message.String v)

let tool ?(id = "tool-1") name state =
  Message.Tool
    {
      id;
      name;
      executed = None;
      native = None;
      state;
      time_created = 0L;
      time_ran = None;
      time_completed = None;
    }

let completed ?metadata ?(content = []) input =
  Message.Completed { input; content; metadata }

(* --- packages/util/src/session-turn.ts cacheHitPercent: between
   99 and 100 the floored tenth is a JS number, so 99.04 renders
   "99%", not "99.0%"; a real tenth keeps its decimal. --- *)
let () =
  check "cache hit 99.04 floors to 99"
    (Tui_util.cache_hit_percent ~input:96. ~cache_read:9904.
       ~cache_write:0.
     = Some "99");
  check "cache hit 99.95 floors to 99.9"
    (Tui_util.cache_hit_percent ~input:5. ~cache_read:9995.
       ~cache_write:0.
     = Some "99.9");
  check "cache hit 99.99 floors to 99.9"
    (Tui_util.cache_hit_percent ~input:1. ~cache_read:9999.
       ~cache_write:0.
     = Some "99.9")

(* --- util/locale.ts number: below 1000 the value is
   num.toString() verbatim; the K/M branches are toFixed(1),
   whose NaN/Infinity/>=1e21 forms are the JS names/exponential.
   Compaction usage (index.tsx CompactionMessage) prints through
   this, so a fractional or overflowing token sum must not come
   out as an OCaml int/float rendering. --- *)
let () =
  check "locale number fraction" (Tui_util.locale_number 999.95 = "999.95");
  check "locale number small exponential"
    (Tui_util.locale_number 0.0000001 = "1e-7");
  check "locale number negative magnitude"
    (Tui_util.locale_number (-1e12) = "-1000000000000");
  check "locale number nan" (Tui_util.locale_number Float.nan = "NaN");
  check "locale number infinity"
    (Tui_util.locale_number Float.infinity = "InfinityM");
  check "locale number huge exponential"
    (Tui_util.locale_number 1e27 = "1e+21M");
  check "locale number negative zero" (Tui_util.locale_number (-0.) = "0");
  check "toFixed infinity" (Tui_util.js_to_fixed_1 Float.infinity = "Infinity");
  check "toFixed nan" (Tui_util.js_to_fixed_1 Float.nan = "NaN");
  check "toFixed 1e21 exponential"
    (Tui_util.js_to_fixed_1 1e21 = "1e+21")

(* --- JS own-property order: Object.entries and JSON.stringify
   list canonical array-index keys first, ascending, then string
   keys in insertion order. GenericTool/execute summaries and
   detail rows (index.tsx, util/tool-display.ts primitiveEntries)
   and the transcript export's JSON.stringify(input) all read
   through it. --- *)
let () =
  let keys fields = List.map fst (Json.js_entries fields) in
  check "js entries index order"
    (keys
       [
         ("b", 1); ("2", 2); ("10", 3); ("1", 4); ("a", 5);
         ("01", 6); ("4294967295", 7); ("4294967294", 8); ("0", 9);
       ]
     = [ "0"; "1"; "2"; "10"; "4294967294"; "b"; "a"; "01"; "4294967295" ]);
  check "js entries duplicate keeps first slot, last value"
    (Json.js_entries [ ("a", 1); ("b", 2); ("a", 3) ]
     = [ ("a", 3); ("b", 2) ]);
  let generic =
    Tui_message.tool_part_lines ~color:false ~width:60
      (tool "custom"
         (completed [ str "2" "b"; str "1" "a"; str "x" "y" ]))
    |> join
  in
  check "generic summary entries order"
    (contains generic "[1=a, 2=b, x=y]");
  let execute =
    Tui_message.tool_part_lines ~color:false ~width:60
      (tool "execute"
         (completed ~metadata:
            [
              ( "toolCalls",
                Message.Array
                  [
                    Message.Object
                      [
                        str "tool" "read";
                        str "status" "completed";
                        ( "input",
                          Message.Object [ str "2" "b"; str "1" "a" ] );
                      ];
                  ] );
            ]
            []))
    |> join
  in
  check "execute call summary entries order"
    (contains execute "[1=a, 2=b]");
  let details =
    Tui_message.tool_part_lines ~color:false ~width:60
      ~expanded_keys:[ "details tool-1" ]
      (tool "custom"
         (completed
            [
              ( "z",
                Message.Object
                  [ ("2", Message.Int 2); ("1", Message.Int 1) ] );
              ("w", Message.Float Float.infinity);
            ]))
    |> join
  in
  check "detail nested json entries order"
    (index_of details "\"1\": 1" >= 0
     && index_of details "\"1\": 1" < index_of details "\"2\": 2");
  check "detail non-finite json null" (contains details "w: null")

(* --- index.tsx TurnTokenUsage: counts print through
   Number.toLocaleString() -- grouped, up to 3 fraction digits --
   not rounded to integers. --- *)
let () =
  let model : Message.model_ref =
    { providerID = "p"; id = "m"; variant = None }
  in
  let step =
    Message.assistant ~agent:"build" ~model
      ~tokens:
        {
          Message.input = 1000.0004;
          output = 234.5674;
          reasoning = 0.;
          cache_read = 0.;
          cache_write = 0.;
        }
      []
  in
  let header =
    Tui_message.turn_usage_lines ~color:false ~width:100 ~steps:[ step ]
      ~previous_cache:None ()
    |> join
  in
  check "turn usage fractional grouped"
    (contains header "1,234.568 new");
  check "turn usage fractional total"
    (contains header "1,234.568 total")

(* --- index.tsx formatSessionTranscript: the tool input is
   JSON.stringify(input, null, 2), so integer keys reorder and
   floats take JS number text (0.00001, not 1e-05). --- *)
let () =
  let model : Message.model_ref =
    { providerID = "p"; id = "m"; variant = None }
  in
  let session = Session.create_new () in
  let message =
    Message.assistant ~agent:"build" ~model ~time_completed:1700000000000L
      [
        tool "custom"
          (completed
             [ ("2", Message.Float 0.00001); str "1" "a" ]);
      ]
  in
  let text =
    Session_cmd.format_session_transcript session [ message ]
  in
  check "transcript input entries order"
    (index_of text "\"1\": \"a\"" >= 0
     && index_of text "\"1\": \"a\"" < index_of text "\"2\": 0.00001")
