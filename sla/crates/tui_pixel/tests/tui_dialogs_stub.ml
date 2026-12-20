(* Stub face: verbatim extractions from the real module
   (unported dependency; see sla/GAPS.md AD3-tui_pixel-2). *)

(* verbatim lib/tui_dialogs.ml 11-26 *)
type mcp_server = {
  name : string;
  status : string; (* connected|failed|disabled|needs_auth|pending *)
  error : string option;
  integration_id : string option;
}

(* --- DialogHelp --- *)

let help_title = "Help"
let help_close_label = "esc/enter"

let help_text palette_shortcut =
  "Press " ^ palette_shortcut
  ^ " to see all available actions and commands in any context."


(* verbatim lib/tui_dialogs.ml 34-34 *)
let status_title = "Status"

(* verbatim lib/tui_dialogs.ml 62-66 *)
let debug_title = "Debug"
let debug_description = "Share this when reporting an issue"
let debug_copied_toast = "Debug info copied to clipboard"

type debug_entry = { label : string; value : string }

(* verbatim lib/tui_dialogs.ml 656-760 *)
let usage_title = "Usage"
let usage_loading = "Loading…"

let usage_no_limits model_name = "No limits apply to " ^ model_name ^ "."


(* Structured DialogUsage rows (component/usage.tsx): Go windows
   first under "OpenCode Go" (description resets..., footer percent
   used, error-colored when limited), then model rows under
   "Console limits" when Go exists; a model row's "$X left" footer
   shows only while selected and is error-colored at out/reached.
   Selecting a model row opens DialogUsageModel. *)
type usage_row = {
  usage_value : string; (* go:<window> or provider/model *)
  usage_title : string;
  usage_category : string option;
  usage_description : string option;
  usage_footer : string option;
  usage_footer_danger : bool;
  usage_footer_selected_only : bool;
}

let usage_row ?category ?description ?footer ?(footer_danger = false)
    ?(footer_selected_only = false) ~value ~title () =
  {
    usage_value = value;
    usage_title = title;
    usage_category = category;
    usage_description = description;
    usage_footer = footer;
    usage_footer_danger = footer_danger;
    usage_footer_selected_only = footer_selected_only;
  }

type usage_view =
  | Usage_loading_view
  | Usage_signed_out_view
  | Usage_limits_view of { description : string; rows : usage_row list }
  | Usage_lines_view of string list

let usage_signed_out_text =
  "Sign in to OpenCode Console with /connect to see your workspace's \
   usage limits."

let usage_empty_text =
  "No limits apply to your models. Paid models stop only if the \
   workspace runs out of credits."

let usage_dialog ?theme ?color_enabled ~description rows =
  let options =
    rows
    |> List.map (fun row ->
           Tui_dialog.make_item ~value:row.usage_value
             ~title:row.usage_title ?category:row.usage_category
             ?description:row.usage_description ?footer:row.usage_footer
             ~footer_danger:row.usage_footer_danger
             ~footer_selected_only:row.usage_footer_selected_only ())
  in
  Tui_dialog.create ?theme ?color_enabled ~kind:Tui_dialog.Commands
    ~title:usage_title ~title_placeholder:"Search models"
    ?description:(if description = "" then None else Some description)
    ~empty_view:usage_empty_text options

(* DialogUsageModel: every limit on one model, the binding one
   marked. [limits] are (spent, budget, scope) preformatted. *)
type usage_model_detail = {
  model_name : string;
  left : string option; (* "$X" *)
  resets : string option;
  short : bool; (* out / reached: remaining in error color *)
  reached : bool;
  limits : (string * string * string) list;
}

(* --- info panel rendering (ui/dialog.tsx DialogLayout) --- *)

type panel = {
  title : string;
  close_label : string;
  lines : string list;
  muted_lines : int list; (* line indices in muted color *)
  footer_actions : (string * string) list;
  footer_secondary : int; (* leading actions on the left *)
  size : Tui_dialog.size;
  new_designs : bool;
  theme : Tui_theme.t;
  color_enabled : bool;
}

let make_panel ?(close_label = "esc") ?(footer_actions = [])
    ?(footer_secondary = 0) ?(muted_lines = [])
    ?(size = Tui_dialog.Medium) ?(new_designs = true)
    ?(theme = Tui_theme.default) ?(color_enabled = true) ~title lines =
  {
    title;
    close_label;
    lines;
    muted_lines;
    footer_actions;
    footer_secondary;
    size;
    new_designs;
    theme;
    color_enabled;
  }

