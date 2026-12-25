(* par608: transcript/message rendering rescan vs opencode
   v2.6.6 (source read as text only, never compiled or run:
   routes/session/index.tsx AssistantFooter +
   SessionSwitchMessageV2, util/model.ts switchLabel).

   Gap fixed: AssistantFooter resolves the model display name
   from the live catalog (ctx.models().find(providerID, id)?.name
   ?? "provider/id"), and the model-switched row's switchLabel
   does the same, so both relabel when the catalog loads or a
   name changes.  The replica's per-message render cache keyed
   its external inputs (find, subagent cost/model/running,
   permission-pending) into the chunk params but not the
   catalog name the footer / switch row itself reads: a history
   first rendered before the catalog arrived kept the
   "provider/id" footer (and switch row) forever, until some
   unrelated param changed.  The chunk params now carry the
   resolved catalog name for assistant and model-switched
   messages, so only those chunks re-render when it lands.
   The d03b01b5 params-digest cache key is untouched. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par608: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let model : Message.model_ref =
  { providerID = "prov608"; id = "mod608"; variant = None }

let assistant id =
  Message.assistant ~id ~agent:"build" ~model ~time_created:1000L
    ~time_completed:3000L ~finish:"stop"
    [ Message.Text { text = "done"; native = None } ]

let render ?(model_names = []) messages =
  Tui_message.render_messages ~color:false ~width:80 ~model_names messages
  |> String.concat "\n"

(* --- footer: catalog name landing after first render --- *)
let () =
  let messages =
    [
      Message.user ~id:"msg_user_par608a" ~time_created:0L "go";
      assistant "msg_step_par608a";
    ]
  in
  let before = render messages in
  check "footer falls back to provider/id" (contains before "prov608/mod608");
  let after =
    render ~model_names:[ ("prov608", "mod608", "Catalog Eight") ] messages
  in
  check "footer takes catalog name when it lands"
    (contains after "Catalog Eight");
  check "footer drops provider/id once named"
    (not (contains after "prov608/mod608"));
  (* a later rename relabels again *)
  let renamed =
    render ~model_names:[ ("prov608", "mod608", "Renamed Eight") ] messages
  in
  check "footer follows catalog rename" (contains renamed "Renamed Eight");
  (* catalog for other models does not touch this footer *)
  let other =
    render ~model_names:[ ("other", "mod608", "Wrong Eight") ] messages
  in
  check "footer ignores other provider's name"
    (contains other "prov608/mod608" && not (contains other "Wrong Eight"))

(* --- model-switched row: same catalog relabel --- *)
let () =
  let switched =
    Message.ModelSelected
      {
        base =
          {
            Message.id = "msg_switch_par608";
            metadata = None;
            time_created = 500L;
            extra = [];
          };
        model;
        previous = None;
      }
  in
  let before = render [ switched ] in
  check "switch row falls back to reference"
    (contains before "Switched model to prov608/mod608");
  let after =
    render ~model_names:[ ("prov608", "mod608", "Catalog Eight") ]
      [ switched ]
  in
  check "switch row takes catalog name when it lands"
    (contains after "Switched model to Catalog Eight")

(* --- pins: unchanged catalog keeps hitting the cache --- *)
let () =
  let messages =
    [
      Message.user ~id:"msg_user_par608b" ~time_created:0L "go";
      assistant "msg_step_par608b";
    ]
  in
  let names = [ ("prov608", "mod608", "Catalog Eight") ] in
  let first = render ~model_names:names messages in
  let miss_before = !Tui_message.dbg_miss in
  let second = render ~model_names:names messages in
  check "same catalog renders identically" (first = second);
  check "same catalog is a cache hit"
    (!Tui_message.dbg_miss = miss_before)
