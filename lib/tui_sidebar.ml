(* TUI sidebar, session tabs and composer mirroring opencode.
   Evidence (original source, read as plain text):
   - routes/session/sidebar.tsx: width SESSION_SIDEBAR_WIDTH (42,
     ui/layout.ts), background.raised.base, padding 1/1/2/2, bold
     session title, scrollable sidebar.content slot (gap 1), then
     sidebar.footer slot. Builtin slot order (plugin/builtins.ts):
     Context, Limit, MCP, Todo; footer is onboarding + directory.
   - feature-plugins/sidebar/context.tsx: "Context" bold, then
     "<tokens> tokens", "<percent>% used", "<cached>% cached"
     (2.6.4 cacheHitPercent; "cold start \u{00b7} 0% cached" on a
     cache-capable model with no cache read yet), "$<cost> spent"
     (family total) and "$<subagentCost> subagents" (family
     minus own, root only) muted;
     shown only with usage or cost > 0.
   - feature-plugins/sidebar/limit.tsx: "Limit" bold,
     "<formatDollars> remaining" muted, error color when
     out/reached (integer dollars drop ".00", sub-cent is
     "<$0.01").
   - feature-plugins/sidebar/mcp.tsx: "MCP" bold with ▼/▶ when more
     than 2 servers, collapsed " (N active[, M error[s]])", rows
     "• name  Connected|Connecting|Error|Disabled|Sign in".
   - feature-plugins/sidebar/todo.tsx + component/todo-item.tsx +
     util/todo.ts: "Todo" bold, ▼/▶ when more than 2, collapsed
     " (N remaining)", markers [✓]/[•]/[-]/[ ], in_progress warning,
     cancelled faint + strikethrough, others muted.
   - feature-plugins/sidebar/footer.tsx: Getting started card
     (height >= 22, no connected provider, not dismissed) and the
     directory[:branch] path, muted, max width 38.
   - component/session-tabs.tsx + context/session-tabs-model.ts:
     vertical tab rail, number prefix, title + project detail rows,
     compact rail under width 12 with ⌕ search control, unread
     markers, open/close/reopen/move/cycle/history semantics.
   - routes/session/composer/: tab order subagents/shell/scripts/
     terminals, labels Subagents/Shell/Scripts|Jobs/Terminals, header
     with esc, footer hints + "tabs ←/→", left/right switch,
     escape/ctrl+c close (composer mode keymap layer).
   - config/keybind.ts: session.sidebar.toggle <leader>b,
     session.tab.next ctrl+tab/alt+down, previous
     ctrl+shift+tab/alt+up, next_unread alt+shift+down,
     previous_unread alt+shift+up, close <leader>w,
     reopen ctrl+shift+t, select <leader>1..9,0 / ctrl+1..0,
     history.forward ctrl+i. Sidebar overlay closes on
     escape/ctrl+c when width - tabs <= 120 (routes/session).
   Rendering is pure; the caller owns data fetching and effects. *)

(* ui/layout.ts *)
let sidebar_width = 42
let tabs_compact_width = 5
let tabs_compact_breakpoint = 12
let sidebar_max_width = 72
let content_min_width = 44
let content_preferred_width = 64
let panel_split_min_width = content_preferred_width + content_min_width

let tabs_fit_vertically ?(width = sidebar_width) total =
  total >= width + content_preferred_width

(* frame/layout.rs clamp_tabs_width: the rail leaves the
   session its preferred 64, not its minimum 44 (the pane
   clamp below is the one that uses the minimum) *)
let clamp_tabs_width width total =
  max tabs_compact_width
    (min width (min sidebar_max_width (total - content_preferred_width)))

let clamp_pane_width width total =
  let half = max 1 (total / 2) in
  max (min 24 half) (min width (max half (total - content_min_width)))

(* cli-rs frame/layout.rs clamp_sidebar_width + sidebar.rs
   wide(): the docked sidebar's handle drags between 36 and 72,
   leaving the session its preferred 64 beside it when the room
   allows; it docks while the room beside it beats what the
   default 42 left at 120 columns (room - width > 78), else an
   explicitly opened sidebar overlays. A drag narrower than
   half the minimum (18) hides it, and one out from the hidden
   right edge shows it (frame/mod.rs sidebar_rules collapse). *)
let sidebar_min_width = 36
let sidebar_collapse_below = sidebar_min_width / 2

let clamp_sidebar_width width room =
  max sidebar_min_width
    (min width (min sidebar_max_width (room - content_preferred_width)))

let sidebar_wide ~room ~width = room - width > 120 - sidebar_width

(* --- text helpers (code-point width, as in tui.ml) --- *)

let text_width = Tui.text_width
let truncate = Tui.truncate
let pad = Tui.pad

(* A grapheme wider than the row (a CJK char in the 1-cell inner
   width of a narrow overlay sidebar) truncates to "", which
   would hard-split forever without consuming input; the wide
   grapheme takes its own row instead (clipped at paint), as
   opentui's char wrap advances past it. *)
let take_head width s =
  match truncate width s with
  | "" -> (
      match Tui_util.graphemes s with
      | grapheme :: _ -> grapheme
      | [] -> s)
  | head -> head

let wrap width s =
  if width <= 0 then []
  else
    String.split_on_char '\n' s
    |> List.concat_map (fun line ->
           (* an all-space line is still a row: parseTodos keeps
              a space-only content, and TodoItem's marker row
              stands beside it (the word loop below would drop
              every empty word and return no row at all) *)
           if line = "" || String.for_all (fun c -> c = ' ') line then [ "" ]
           else
             let words = String.split_on_char ' ' line in
             let rec go acc cur = function
               | [] -> List.rev (if cur = "" then acc else cur :: acc)
               | word :: rest ->
                   let candidate =
                     if cur = "" then word else cur ^ " " ^ word
                   in
                   if text_width candidate <= width then go acc candidate rest
                   else if text_width word > width then
                     (* hard-split an overlong word *)
                     let head = take_head width word in
                     let tail =
                       String.sub word (String.length head)
                         (String.length word - String.length head)
                     in
                     go (head :: (if cur = "" then acc else cur :: acc)) ""
                       (tail :: rest)
                   else go (cur :: acc) word rest
             in
             go [] "" words)

(* title_shimmer wraps by character (capture: timestamp title
   fills the 35-cell row then breaks mid-word) *)
let wrap_chars width s =
  if width <= 0 then []
  else
    let rec go acc rest =
      if rest = "" then List.rev acc
      else if text_width rest <= width then List.rev (rest :: acc)
      else
        let head = take_head width rest in
        let tail =
          String.sub rest (String.length head)
            (String.length rest - String.length head)
        in
        go (head :: acc) tail
    in
    match go [] s with [] -> [ "" ] | lines -> lines

let find_index predicate list =
  let rec go index = function
    | [] -> None
    | item :: rest -> if predicate item then Some index else go (index + 1) rest
  in
  go 0 list

let group_thousands n =
  let s = string_of_int (abs n) in
  let len = String.length s in
  let buf = Buffer.create (len + len / 3) in
  if n < 0 then Buffer.add_char buf '-';
  String.iteri
    (fun i c ->
      if i > 0 && (len - i) mod 3 = 0 then Buffer.add_char buf ',';
      Buffer.add_char buf c)
    s;
  Buffer.contents buf

let money = Tui_util.money

(* --- sidebar --- *)

type todo_status = Pending | In_progress | Completed | Cancelled

type todo = { content : string; status : todo_status }

let todo_marker = function
  | Completed -> "[✓]"
  | In_progress -> "[•]"
  | Cancelled -> "[-]"
  | Pending -> "[ ]"

type mcp_status =
  | Connected
  | Pending_mcp
  | Failed
  | Disabled
  | Needs_auth
  | Other_mcp of string (* sidebar/mcp.tsx Switch fallback: raw status *)

type mcp_server = { name : string; status : mcp_status }

(* Token usage detail (user 2026-12-30, Kilo sidebar Token
   Usage detail): session totals plus per-model breakdown,
   aggregated by the caller from assistant message usage.
   Floats mirror Message.tokens. *)
type usage_model = {
  model_name : string;
  steps : int;
  model_cost : float;
  (* currency [model_cost] is denominated in: USD for the
     catalog cost, the hand-set price's currency when the
     user priced this model (user 2026-12-31) *)
  model_currency : Token_price.currency;
  model_priced : bool; (* a hand-set price overrides catalog *)
  m_input : float;
  m_output : float;
  m_reasoning : float;
  m_cache_read : float;
  m_cache_write : float;
}

(* Compaction history entry (user 2026-12-31): one completed
   compaction from the persisted session history, newest
   first in [u_compactions] (last 3). The summary rides along
   so the sidebar copy click needs no second history scan. *)
type compaction_entry = {
  comp_id : string;
  comp_time_ms : int64;
  comp_input : float; (* input + cache read + cache write *)
  comp_output : float; (* output + reasoning *)
  comp_summary : string;
}

(* Per-subagent usage (user 2027-01-01): one descendant
   session's own totals, aggregated by the caller from that
   child session's persisted history with the same price
   book as [usage_model]. The section total plus this
   session's own Cost is the family cost; nested
   descendants are their own rows, never double-counted
   into their parent agent. *)
type usage_agent = {
  agent_id : string; (* child session id, click target *)
  agent_label : string; (* "Agent: title", depth indented *)
  agent_steps : int;
  agent_costs : (Token_price.currency * float) list;
  a_input : float;
  a_output : float;
  a_reasoning : float;
  a_cache_read : float;
  a_cache_write : float;
}

type usage_detail = {
  (* activity counts over the same session history, aggregated
     in the same pass as the token totals (user 2026-12-31):
     reasoning parts, tool parts, edit-class tool parts
     (edit/write/patch/apply_patch), user messages *)
  u_thoughts : int;
  u_tools : int;
  u_edits : int;
  u_turns : int;
  u_input : float;
  u_output : float;
  u_reasoning : float;
  u_cache_read : float;
  u_cache_write : float;
  u_cost : float; (* USD-denominated part of [u_costs] *)
  (* totals by currency: hand-set ¥ prices and catalog $
     costs are never added together (user 2026-12-31) *)
  u_costs : (Token_price.currency * float) list;
  u_models : usage_model list;
  u_subagents : usage_agent list;
  u_compactions : compaction_entry list;
}

let mcp_status_label = function
  | Connected -> (I18n.tr "Connected")
  | Pending_mcp -> (I18n.tr "Connecting")
  | Failed -> (I18n.tr "Error")
  | Disabled -> (I18n.tr "Disabled")
  | Needs_auth -> (I18n.tr "Sign in")
  | Other_mcp status -> status

(* Host metric severity, cxu getProgressColor thresholds
   (user 2026-12-30): <65 ok/green, 65-84 warn/yellow,
   >=85 bad/red; unavailable stays muted. *)
type host_level = Host_ok | Host_warn | Host_bad | Host_muted | Host_base

(* Subagents activity (user 2027-01-01): live child-session
   work in the sidebar, shown only while activity > 0 (a
   just-finished row lingers briefly with a check, then the
   whole section hides, same caliber as the swarm preview).
   The caller (tui_app tick) owns the live registry read;
   rendering stays pure. *)
type subagent_status = Sub_running | Sub_done

type subagent_activity = {
  sub_id : string;
  sub_label : string; (* "Agent: title", tree prefix included *)
  sub_status : subagent_status;
  sub_elapsed : string; (* preformatted, e.g. "1m 2s" *)
  sub_tool : string option; (* current tool name, when known *)
  sub_done_until : float; (* wall clock; done rows drop after *)
}

type sidebar = {
  visible : bool;
  (* component/session-frame.tsx sidebarOpen: set only by an
     explicit toggle-on. Auto visibility (config session.sidebar
     = "auto", the default) shows the docked sidebar only when
     wide; an explicit open also shows it narrow, as an overlay.
     [visible] mirrors the last toggle for legacy callers. *)
  open_ : bool;
  (* user lock (2026-12-30): locked sidebar ignores auto-hide
     (width threshold, scrim/esc/handle/footer misclicks) *)
  locked : bool;
  (* config.animations ?? true (sidebar.tsx title_shimmer) *)
  animations : bool;
  title : string;
  title_pending : bool;
  tokens : int option;
  (* sidebar_context.rs Usage.tokens, the raw total grouped()
     rounds for the "N tokens" row: past the OCaml int range
     the i64 cast saturates wider than [tokens] can hold *)
  raw_tokens : float option;
  percent : int option;
  cached_percent : string option;
  cold_start : bool;
  cost : float; (* family total (data.session.cost) *)
  usage_detail : usage_detail option;
  (* current session id, shown in full under the Context
     activity counts (user 2026-12-31) *)
  session_id : string option;
  (* accordion fold, default open, persisted like mcp/todo *)
  usage_open : bool;
  (* Per-model folds inside Token usage Models (user
     2027-01-02): explicit click overrides, session-local
     only (not persisted); a model with no override is open
     only when it is [current_model] *)
  usage_model_open : (string * bool) list;
  (* selected model (provider/id), else most recently used;
     its Models row defaults expanded, the rest folded *)
  current_model : string option;
  (* Subagents detail fold inside Token usage, persisted *)
  usage_subagents_open : bool;
  (* Compaction history section fold, persisted like usage *)
  compaction_open : bool;
  (* entry id whose copy glyph shows the check, cleared by
     the app tick with the answer copy icon *)
  compaction_copied : string option;
  subagent_cost : float; (* family minus own, root only *)
  limit_left : float option;
  limit_danger : bool;
  mcp : mcp_server list;
  mcp_open : bool;
  (* host performance rows (user 2026-12-29), preformatted by
     the caller from Host_metrics at 1Hz; empty hides the
     section, unavailable readings arrive as em dashes *)
  host_rows : (string * host_level) list list;
  host_open : bool;
  subagents : subagent_activity list;
  subagents_open : bool;
  (* spinner frame counter, advanced by the app tick from the
     wall clock (80ms steps); render ping-pongs it (YOYO) *)
  subagent_frame : int;
  todos : todo list;
  todo_open : bool;
  onboarding : bool;
  scroll : int; (* sidebar scrollbox offset into content rows *)
  directory : string option; (* already formatted, may carry :branch *)
  directory_hovered : bool;
      (* sidebar footer location hover: text.base, click opens
         Working directory (feature-plugins/sidebar/footer.tsx) *)
  (* deactivated built-in sidebar plugin ids: the
     section/footer surface is not mounted *)
  disabled_sections : string list;
  theme : Tui_theme.t;
  color_enabled : bool;
}

let create_sidebar ?(visible = true) ?(open_ = false) ?(locked = false) ?(animations = true)
    ?(title = "Untitled session")
    ?(title_pending = false) ?tokens ?raw_tokens ?percent ?cached_percent
    ?(cold_start = false) ?(cost = 0.) ?usage_detail ?session_id
    ?(usage_open = true) ?(usage_model_open = []) ?current_model
    ?(usage_subagents_open = true)
    ?(compaction_open = true)
    ?compaction_copied ?(subagent_cost = 0.)
    ?limit_left
    ?(limit_danger = false) ?(mcp = []) ?(mcp_open = true)
    ?(host_rows = []) ?(host_open = true) ?(subagents = [])
    ?(subagents_open = true) ?(subagent_frame = 0) ?(todos = [])
    ?(todo_open = true) ?(onboarding = false) ?(scroll = 0) ?directory
    ?(directory_hovered = false) ?(disabled_sections = [])
    ?(theme = Tui_theme.default) ?(color_enabled = true) () =
  {
    visible;
    open_;
    locked;
    animations;
    title;
    title_pending;
    tokens;
    raw_tokens;
    percent;
    cached_percent;
    cold_start;
    cost;
    usage_detail;
    session_id;
    usage_open;
    usage_model_open;
    current_model;
    usage_subagents_open;
    compaction_open;
    compaction_copied;
    subagent_cost;
    limit_left;
    limit_danger;
    mcp;
    mcp_open;
    host_rows;
    host_open;
    subagents;
    subagents_open;
    subagent_frame;
    todos;
    todo_open;
    onboarding;
    scroll;
    directory;
    directory_hovered;
    disabled_sections;
    theme;
    color_enabled;
  }

(* routes/session/sidebar.rs wanted(): a child view keeps the
   sidebar where the root would show it, with its own numbers
   (frame/mod.rs sidebar_state: "a subagent's too, which shows
   its own sidebar"), so [is_child] does not gate visibility;
   an explicit open always shows it (the narrow overlay form),
   and the auto setting shows it only when wide. *)
let sidebar_shown ~is_child:_ ~config_hide ~wide s =
  s.locked || s.open_ || ((not config_hide) && wide)

(* util/connected-provider.ts hasConnectedProvider (sidebar
   footer onboarding gate): any integration connection, or a
   non-deprecated model from a listed provider beyond the
   keyless opencode catalog. [models] is (provider_id,
   deprecated); the caller's catalog is already restricted to
   listed providers, so provider membership is given. A
   deprecated favorite/recent row alone does not count. *)
let has_connected_provider ~connections models =
  List.exists (fun count -> count > 0) connections
  || List.exists
       (fun (provider_id, deprecated) ->
         provider_id <> "opencode" && not deprecated)
       models

let styled ?color (s : sidebar) =
  Tui_theme.style
    ~enabled:(Option.value color ~default:s.color_enabled)

(* One sidebar line: paddingLeft 2, content, right padding to width,
   all on background.raised.base. [visible] is the plain text. *)
let sidebar_line ?color ?(dim = false) ?(strike_from = -1) ?inner ~width s fg
    bold visible =
  let bg = s.theme.background_raised_base in
  let inner = max 0 (Option.value inner ~default:(width - 4)) in
  let visible = truncate inner visible in
  (* todo-item.tsx: STRIKETHROUGH covers the content only, not the
     marker; [strike_from] is its column offset in [visible] *)
  let head, tail =
    if strike_from <= 0 then ("", visible)
    else
      let head = truncate strike_from visible in
      ( head,
        String.sub visible (String.length head)
          (String.length visible - String.length head) )
  in
  styled ?color s ~bg (String.make (min 2 width) ' ')
  ^ styled ?color s ~fg ~bg ~bold ~dim head
  ^ styled ?color s ~fg ~bg ~bold ~dim ~strike:(strike_from >= 0) tail
  ^ styled ?color s ~bg
      (String.make (max 0 (width - 2 - text_width visible)) ' ')

let sidebar_blank ?color ~width s =
  sidebar_line ?color ~width s s.theme.text_base false ""

(* A section header of mixed spans (sidebar_mcp.rs section():
   the fold arrow in text.base, the title bold, a collapsed
   suffix in text.muted), on the raised background *)
let sidebar_header ?color ?inner ~width s segments =
  let bg = s.theme.background_raised_base in
  let inner = max 0 (Option.value inner ~default:(width - 4)) in
  let visible =
    truncate inner (String.concat "" (List.map (fun (text, _, _) -> text) segments))
  in
  let rec paint room = function
    | [] -> ""
    | (text, fg, bold) :: rest ->
        let text = truncate room text in
        styled ?color s ~fg ~bg ~bold text
        ^ paint (max 0 (room - text_width text)) rest
  in
  styled ?color s ~bg (String.make (min 2 width) ' ')
  ^ paint inner segments
  ^ styled ?color s ~bg
      (String.make (max 0 (width - 2 - text_width visible)) ' ')

(* Cache-percent color bands (user 2026-12-31), shared by the
   Context cached row and the Token usage Cache rate rows
   (total and per-model): >=90 green,
   80-89 yellow, 70-79 orange, 60-69 red, 50-59 purple,
   below 50 the existing muted grey (user correction: not
   black). Green/yellow/red are the theme feedback semantics
   (same mapping as the Host panel levels); orange/purple
   have no feedback semantic, so they take the theme hue
   scales' 400 step, which is mode-aware like the rest. *)
let cache_percent_color s percent =
  if percent >= 90. then s.theme.text_feedback_success.base
  else if percent >= 80. then s.theme.text_feedback_warning.base
  else if percent >= 70. then Tui_theme.hue_get s.theme.hue.orange 400
  else if percent >= 60. then s.theme.text_feedback_error.base
  else if percent >= 50. then Tui_theme.hue_get s.theme.hue.purple 400
  else s.theme.text_muted

(* routes/session/sidebar.tsx: the scrollbox content box carries
   paddingRight 1 inside the sidebar padding 2/2, so builtin
   section rows paint in width-5, not the footer's width-4. *)
let context_section ?color ~width s =
  (* sidebar_context.rs view/update: the snapshot exists only
     with usage or a finite positive cost (a non-finite family
     cost sanitizes to 0), and the spent/subagents rows each
     need a finite positive amount -- an infinite cost shows
     no spent row and alone hides the section *)
  let spent = Float.is_finite s.cost && s.cost > 0. in
  if s.tokens = None && not spent then []
  else
    let muted = s.theme.text_muted in
    [
      sidebar_line ?color ~inner:(width - 5) ~width s s.theme.text_base
        true "Context";
    ]
    @ (match s.tokens with
       | None -> []
       | Some tokens ->
           [ sidebar_line ?color ~inner:(width - 5) ~width s muted false
               ((match s.raw_tokens with
                 | Some raw -> Tui_util.grouped_float raw
                 | None -> group_thousands tokens)
                ^ " tokens") ]
           @ (match s.percent with
              | None -> []
              | Some percent ->
                  [ sidebar_line ?color ~inner:(width - 5) ~width s muted false
                      (string_of_int percent ^ "% used") ])
           @ (match s.cached_percent with
              | None -> []
              | Some cached ->
                  let percent =
                    if s.cold_start then 0.
                    else
                      Option.value (float_of_string_opt cached)
                        ~default:0.
                  in
                  [ sidebar_line ?color ~inner:(width - 5) ~width s
                      (cache_percent_color s percent) false
                      (if s.cold_start then "cold start \u{00b7} 0% cached"
                       else cached ^ "% cached") ]))
    @ (match s.usage_detail with
       | None -> []
       | Some d ->
           (* activity counts (user 2026-12-31), Kilo layout:
              one muted row under cached, wrapping at the
              painted inner width on a narrow sidebar *)
           let line =
             Printf.sprintf "%s %s \u{00b7} %s %s \u{00b7} %s %s \u{00b7} %s %s"
               (group_thousands d.u_thoughts) (I18n.tr "thoughts")
               (group_thousands d.u_tools) (I18n.tr "tools")
               (group_thousands d.u_edits) (I18n.tr "edits")
               (group_thousands d.u_turns) (I18n.tr "turns")
           in
           List.map
             (fun row ->
               sidebar_line ?color ~inner:(width - 5) ~width s muted
                 false row)
             (wrap (max 1 (width - 5)) line))
    @ (match s.session_id with
       | None | Some "" -> []
       | Some session_id ->
           (* full session id, never truncated away: wraps
              (hard-splits) at the inner width when narrow *)
           List.map
             (fun row ->
               sidebar_line ?color ~inner:(width - 5) ~width s muted
                 false row)
             (wrap (max 1 (width - 5)) session_id))
    @ (if spent then
         [
           sidebar_line ?color ~inner:(width - 5) ~width s muted false
             (money s.cost ^ " spent");
         ]
         @ (if Float.is_finite s.subagent_cost && s.subagent_cost > 0. then
              [
                sidebar_line ?color ~inner:(width - 5) ~width s muted false
                  (money s.subagent_cost ^ " subagents");
              ]
            else [])
       else [])

let subagent_spinner_frames =
  [ "\u{280b}"; "\u{2819}"; "\u{2839}"; "\u{2838}"; "\u{283c}";
    "\u{2834}"; "\u{2826}"; "\u{2827}"; "\u{2807}"; "\u{280f}" ]

(* YOYO: ping-pong through the frames instead of wrapping, so
   the marker visibly reverses (user animation caliber) *)
let subagent_spinner_glyph frame =
  let n = List.length subagent_spinner_frames in
  let period = (2 * n) - 2 in
  let step = ((frame mod period) + period) mod period in
  let index = if step < n then step else period - step in
  List.nth subagent_spinner_frames index

let subagents_section ?color ~width s =
  if s.subagents = [] then []
  else
    let running =
      List.length
        (List.filter (fun a -> a.sub_status = Sub_running) s.subagents)
    in
    let header =
      sidebar_header ?color ~inner:(width - 5) ~width s
        ([
           ((if s.subagents_open then "\u{25bc}" else "\u{25b6}")
            ^ " ", s.theme.text_base, false);
           (I18n.tr "Subagents", s.theme.text_base, true);
         ]
         @ (if running > 0 then
              [
                ( " " ^ subagent_spinner_glyph s.subagent_frame,
                  s.theme.text_feedback_warning.base, false );
              ]
            else [])
         @ [
             ( Printf.sprintf " (%d %s)" running (I18n.tr "active"),
               s.theme.text_muted, false );
           ])
    in
    if not s.subagents_open then [ header ]
    else
      header
      :: List.map
           (fun a ->
             let marker, fg =
               match a.sub_status with
               | Sub_running ->
                   ( subagent_spinner_glyph s.subagent_frame,
                     s.theme.text_feedback_warning.base )
               | Sub_done ->
                   ("\u{2713}", s.theme.text_feedback_success.base)
             in
             let detail =
               a.sub_elapsed
               ^
               match a.sub_tool with
               | Some tool when tool <> "" && a.sub_status = Sub_running ->
                   " \u{00b7} " ^ tool
               | _ -> ""
             in
             sidebar_header ?color ~inner:(width - 5) ~width s
               [
                 (marker ^ " ", fg, false);
                 (a.sub_label ^ " \u{00b7} ", s.theme.text_base, false);
                 (detail, s.theme.text_muted, false);
               ])
           s.subagents

let usage_num value = Tui_util.grouped_float value

let cache_rate_percent ~input ~cache_read ~cache_write =
  let denom = input +. cache_read +. cache_write in
  if denom <= 0. || not (Float.is_finite denom) then None
  else Some (cache_read /. denom *. 100.)

(* Models row fold (user 2027-01-02): click override wins;
   otherwise only the current model is expanded (the first
   row when no current model is known, so the section never
   renders all-folded with no anchor) *)
let usage_model_is_open s ~first (m : usage_model) =
  match List.assoc_opt m.model_name s.usage_model_open with
  | Some open_ -> open_
  | None -> (
      match s.current_model with
      | Some current -> current = m.model_name
      | None -> first)

let usage_model_rows s (m : usage_model) =
  let first =
    match s.usage_detail with
    | Some { u_models = first :: _; _ } ->
        first.model_name = m.model_name
    | _ -> false
  in
  if not (usage_model_is_open s ~first m) then 1
  else
    4
    +
    if
      cache_rate_percent ~input:m.m_input
        ~cache_read:m.m_cache_read ~cache_write:m.m_cache_write
      = None
    then 0
    else 1

let usage_section ?color ~width s =
  match s.usage_detail with
  | None -> []
  | Some d ->
      let muted = s.theme.text_muted in
      let inner = width - 5 in
      let row text =
        sidebar_line ?color ~inner ~width s muted false text
      in
      (* Cache rate rows share the Context cached band colors
         (user 2026-12-31) *)
      let cache_rate_row prefix ~input ~cache_read ~cache_write =
        match cache_rate_percent ~input ~cache_read ~cache_write with
        | None -> []
        | Some percent ->
            [
              sidebar_line ?color ~inner ~width s
                (cache_percent_color s percent) false
                (prefix ^ Printf.sprintf "%.1f%%" percent);
            ]
      in
      let header =
        sidebar_header ?color ~inner ~width s
          ([
             ((if s.usage_open then "\u{25bc}" else "\u{25b6}") ^ " ",
              s.theme.text_base, false);
             (I18n.tr "Token usage", s.theme.text_base, true);
           ]
           @ (if s.usage_open then []
             else
               [
                 ( Printf.sprintf " (%s \u{00b7} %s)"
                     (usage_num
                        (d.u_input +. d.u_output +. d.u_reasoning
                       +. d.u_cache_read +. d.u_cache_write))
                     (Token_price.format_totals d.u_costs),
                   muted, false );
               ]))
      in
      if not s.usage_open then [ header ]
      else
        [ header;
          row ("Input " ^ usage_num d.u_input);
          row ("Output " ^ usage_num d.u_output);
          row ("Reasoning " ^ usage_num d.u_reasoning);
          row ("Cache read " ^ usage_num d.u_cache_read);
          row ("Cache write " ^ usage_num d.u_cache_write) ]
        @ cache_rate_row "Cache rate " ~input:d.u_input
            ~cache_read:d.u_cache_read
            ~cache_write:d.u_cache_write
        @ [ row ("Cost " ^ Token_price.format_totals d.u_costs) ]
        @ (if d.u_subagents = [] then []
           else
             (* own Cost + every subagent row = Family cost,
                currencies never mixed (user 2027-01-01) *)
             let add totals (currency, amount) =
               let prev =
                 Option.value (List.assoc_opt currency totals)
                   ~default:0.
               in
               (currency, prev +. amount)
               :: List.remove_assoc currency totals
             in
             let family =
               List.fold_left
                 (fun totals (a : usage_agent) ->
                   List.fold_left add totals a.agent_costs)
                 d.u_costs d.u_subagents
             in
             [ row ("Family cost " ^ Token_price.format_totals family) ])
        @ (if d.u_models = [] then []
           else
             sidebar_line ?color ~inner ~width s s.theme.text_base
               true "Models"
             :: List.concat
                  (List.mapi
                     (fun index (m : usage_model) ->
                       let open_ =
                         usage_model_is_open s ~first:(index = 0) m
                       in
                       let header =
                         sidebar_header ?color ~inner ~width s
                           ([
                              ( (if open_ then "\u{25bc}"
                                 else "\u{25b6}")
                                ^ " ",
                                s.theme.text_base, false );
                              (m.model_name, s.theme.text_base, false);
                            ]
                           @
                           if open_ then []
                           else
                             [
                               ( Printf.sprintf
                                   " (%d \u{00b7} %s)" m.steps
                                   (Token_price.format_money
                                      m.model_currency m.model_cost),
                                 muted, false );
                             ])
                       in
                       if not open_ then [ header ]
                       else
                         [
                           header;
                           row
                             (Printf.sprintf
                                "  Steps %d \u{00b7} Cost %s" m.steps
                                (Token_price.format_money
                                   m.model_currency m.model_cost));
                           row
                             (Printf.sprintf "  In %s \u{00b7} Out %s"
                                (usage_num m.m_input)
                                (usage_num m.m_output));
                           row
                             (Printf.sprintf
                                "  Reason %s \u{00b7} Cache %s"
                                (usage_num m.m_reasoning)
                                (usage_num
                                   (m.m_cache_read
                                  +. m.m_cache_write)));
                         ]
                         @ cache_rate_row "  Cache rate "
                             ~input:m.m_input
                             ~cache_read:m.m_cache_read
                             ~cache_write:m.m_cache_write)
                     d.u_models))
        @ (if d.u_subagents = [] then []
           else
             let add totals (currency, amount) =
               let prev =
                 Option.value (List.assoc_opt currency totals)
                   ~default:0.
               in
               (currency, prev +. amount)
               :: List.remove_assoc currency totals
             in
             let sub_total =
               List.fold_left
                 (fun totals (a : usage_agent) ->
                   List.fold_left add totals a.agent_costs)
                 [] d.u_subagents
             in
             let sub_header =
               sidebar_header ?color ~inner ~width s
                 [
                   ( (if s.usage_subagents_open then "\u{25bc}"
                      else "\u{25b6}")
                     ^ " ",
                     s.theme.text_base, false );
                   (I18n.tr "Subagents", s.theme.text_base, true);
                   ( Printf.sprintf " (%d \u{00b7} %s)"
                       (List.length d.u_subagents)
                       (Token_price.format_totals sub_total),
                     muted, false );
                 ]
             in
             if not s.usage_subagents_open then [ sub_header ]
             else
               sub_header
               :: List.concat_map
                    (fun (a : usage_agent) ->
                      [
                        sidebar_line ?color ~inner ~width s
                          s.theme.text_base false a.agent_label;
                        row
                          (Printf.sprintf "  Steps %d \u{00b7} Cost %s"
                             a.agent_steps
                             (Token_price.format_totals
                                a.agent_costs));
                        row
                          (Printf.sprintf "  In %s \u{00b7} Out %s"
                             (usage_num a.a_input)
                             (usage_num a.a_output));
                        row
                          (Printf.sprintf
                             "  Reason %s \u{00b7} Cache %s"
                             (usage_num a.a_reasoning)
                             (usage_num
                                (a.a_cache_read +. a.a_cache_write)));
                      ]
                      @ cache_rate_row "  Cache rate "
                          ~input:a.a_input
                          ~cache_read:a.a_cache_read
                          ~cache_write:a.a_cache_write)
                    d.u_subagents)

(* Local wall-clock label for a compaction entry; the copy
   text carries the full date so a pasted summary stays
   identifiable outside the session. *)
let compaction_time_label ms =
  let tm = Unix.localtime (Int64.to_float ms /. 1000.) in
  Printf.sprintf "%04d-%02d-%02d %02d:%02d" (tm.Unix.tm_year + 1900)
    (tm.Unix.tm_mon + 1) tm.Unix.tm_mday tm.Unix.tm_hour tm.Unix.tm_min

let compaction_copy_text ~title (entry : compaction_entry) =
  title ^ " \u{00b7} " ^ compaction_time_label entry.comp_time_ms
  ^ "\n\n" ^ entry.comp_summary

(* Compaction history (user 2026-12-31): last 3 completed
   compactions, newest first, each titled with the current
   conversation title + compaction time and its in/out
   tokens; the copy glyph copies title + time + summary.
   Hidden entirely when the session never compacted. *)
let compaction_section ?color ~width s =
  match s.usage_detail with
  | Some { u_compactions = (_ :: _ as entries); _ } ->
      let muted = s.theme.text_muted in
      let inner = width - 5 in
      let header =
        sidebar_header ?color ~inner ~width s
          ([
             ((if s.compaction_open then "\u{25bc}" else "\u{25b6}")
              ^ " ", s.theme.text_base, false);
             (I18n.tr "Compaction", s.theme.text_base, true);
           ]
           @ (if s.compaction_open then []
              else
                [
                  ( Printf.sprintf " (%d)" (List.length entries),
                    muted, false );
                ]))
      in
      if not s.compaction_open then [ header ]
      else
        header
        :: List.concat_map
             (fun (entry : compaction_entry) ->
               let glyph =
                 if s.compaction_copied = Some entry.comp_id then
                   "\u{2713}"
                 else "\u{29c9}"
               in
               [
                 sidebar_line ?color ~inner ~width s
                   s.theme.text_base false
                   (glyph ^ " " ^ s.title ^ " \u{00b7} "
                   ^ compaction_time_label entry.comp_time_ms);
                 sidebar_line ?color ~inner ~width s muted false
                   (Printf.sprintf "  %s in \u{00b7} %s out"
                      (Tui_util.locale_number entry.comp_input)
                      (Tui_util.locale_number entry.comp_output));
               ])
             entries
  | _ -> []

let limit_section ?color ~width s =
  (* sidebar/limit.tsx: the row shows whenever a limit applies;
     formatDollars renders NaN/infinity as $NaN/$∞ *)
  match s.limit_left with
  | Some left ->
      let fg =
        if s.limit_danger then s.theme.text_feedback_error.base
        else s.theme.text_muted
      in
      [
        sidebar_line ?color ~inner:(width - 5) ~width s
          s.theme.text_base true "Limit";
        sidebar_line ?color ~inner:(width - 5) ~width s fg false
          (Tui_util.format_dollars left ^ " remaining");
      ]
  | _ -> []

let mcp_section ?color ~width s =
  let list = s.mcp in
  if list = [] then []
  else
    let many = List.length list > 2 in
    let on =
      List.length (List.filter (fun m -> m.status = Connected) list)
    in
    let bad =
      List.length
        (List.filter
           (fun m -> m.status = Failed || m.status = Needs_auth)
           list)
    in
    let header =
      (if many then
         [ ((if s.mcp_open then "▼" else "▶") ^ " ", s.theme.text_base, false) ]
       else [])
      @ [ ("MCP", s.theme.text_base, true) ]
      @ (if not s.mcp_open then
           [
             ( Printf.sprintf " (%d active%s)" on
                 (if bad > 0 then
                    Printf.sprintf ", %d error%s" bad
                      (if bad > 1 then "s" else "")
                  else ""),
               s.theme.text_muted,
               false );
           ]
         else [])
    in
    let rows =
      if many && not s.mcp_open then []
      else
        List.map
          (fun m ->
            let dot =
              match m.status with
              | Connected -> s.theme.text_feedback_success.base
              | Failed -> s.theme.text_feedback_error.base
              | Needs_auth -> s.theme.text_feedback_warning.base
              | Disabled | Pending_mcp | Other_mcp _ -> s.theme.text_muted
            in
            let label = mcp_status_label m.status in
            let inner = max 0 (width - 5) in
            let name_width = max 0 (inner - 2 - 1 - text_width label) in
            let name = truncate name_width m.name in
            let gap = max 1 (inner - 2 - text_width name - text_width label) in
            let bg = s.theme.background_raised_base in
            styled ?color s ~bg "  "
            ^ styled ?color s ~fg:dot ~bg "•"
            ^ styled ?color s ~bg " "
            ^ styled ?color s ~fg:s.theme.text_base ~bg ~bold:true name
            ^ styled ?color s ~bg (String.make gap ' ')
            ^ styled ?color s
                ~fg:
                  (if m.status = Failed then
                     s.theme.text_feedback_error.base
                   else s.theme.text_muted)
                ~bg label
            ^ styled ?color s ~bg
                (String.make
                   (max 0
                      (width - 4 - text_width name - gap
                     - text_width label))
                   ' '))
          list
    in
    sidebar_header ?color ~inner:(width - 5) ~width s header :: rows

let todo_section ?color ~width s =
  let list = s.todos in
  if list = [] then []
  else
    let many = List.length list > 2 in
    let remaining =
      List.length
        (List.filter
           (fun (t : todo) -> t.status = Pending || t.status = In_progress)
           list)
    in
    let header =
      (if many then
         [ ((if s.todo_open then "▼" else "▶") ^ " ", s.theme.text_base, false) ]
       else [])
      @ [ ("Todo", s.theme.text_base, true) ]
      @ (if many && not s.todo_open then
           [
             ( Printf.sprintf " (%d remaining)" remaining,
               s.theme.text_muted,
               false );
           ]
         else [])
    in
    let rows =
      if many && not s.todo_open then []
      else
        List.concat_map
          (fun (t : todo) ->
            let fg =
              match t.status with
              | In_progress -> s.theme.text_feedback_warning.base
              | Cancelled -> s.theme.text_faint
              | Pending | Completed -> s.theme.text_muted
            in
            (* marker + space take 4 of the width-5 inner row;
               wrapping wider would truncate content away *)
            let inner = max 0 (width - 5 - 4) in
            wrap inner t.content
            |> List.mapi (fun i line ->
                   sidebar_line ?color ~inner:(width - 5) ~width s fg false
                     ~strike_from:
                       (if t.status = Cancelled then 4 else -1)
                     ((if i = 0 then todo_marker t.status ^ " "
                       else "    ")
                      ^ line)))
          list
    in
    sidebar_header ?color ~inner:(width - 5) ~width s header :: rows

let host_level_color s = function
  | Host_ok -> s.theme.text_feedback_success.base
  | Host_warn -> s.theme.text_feedback_warning.base
  | Host_bad -> s.theme.text_feedback_error.base
  | Host_muted -> s.theme.text_muted
  | Host_base -> s.theme.text_base

let host_section ?color ~width s =
  if s.host_rows = [] then []
  else
    let segments row =
      List.map
        (fun (text, level) -> (text, host_level_color s level, false))
        row
    in
    let header =
      [ ((if s.host_open then "\u{25bc}" else "\u{25b6}") ^ " ",
         s.theme.text_base, false);
        (I18n.tr "Host", s.theme.text_base, true) ]
      @ (if not s.host_open then
           (" (", s.theme.text_muted, false)
           :: segments (List.hd s.host_rows)
           @ [ (")", s.theme.text_muted, false) ]
         else [])
    in
    let rows =
      if not s.host_open then []
      else
        List.map
          (fun row ->
            sidebar_header ?color ~inner:(width - 5) ~width s
              (segments row))
          s.host_rows
    in
    sidebar_header ?color ~inner:(width - 5) ~width s header :: rows

(* sidebar_footer.rs card gate reads the terminal height
   (info.size.1 >= 22), not the body rows under the tab strip *)
let onboarding_lines ?color ?terminal_height ~width ~height s =
  let terminal_height = Option.value terminal_height ~default:height in
  if (not s.onboarding) || terminal_height < 22 then []
  else
    (* footer.tsx: card padding 1/1/2/2, icon column + gap 1,
       inner box gap 1 between title/body/body/connect *)
    let inner = max 0 (width - 10) in
    let bg = s.theme.background_raised_high in
    let base_bg = s.theme.background_raised_base in
    let blank =
      styled ?color s ~bg:base_bg "  "
      ^ styled ?color s ~bg (String.make (max 0 (width - 4)) ' ')
      ^ styled ?color s ~bg:base_bg "  "
    in
    let body_line fg bold visible =
      let visible = truncate inner visible in
      styled ?color s ~bg:base_bg "  "
      ^ styled ?color s ~bg "    "
      ^ styled ?color s ~fg ~bg ~bold visible
      ^ styled ?color s ~bg
          (String.make (max 0 (inner - text_width visible)) ' ')
      ^ styled ?color s ~bg "  "
      ^ styled ?color s ~bg:base_bg "  "
    in
    let title_line =
      let title = "Getting started" in
      let gap = max 0 (inner - text_width title - 1) in
      styled ?color s ~bg:base_bg "  "
      ^ styled ?color s ~bg "  "
      ^ styled ?color s ~fg:s.theme.text_base ~bg "\u{2b16} "
      ^ styled ?color s ~fg:s.theme.text_base ~bg ~bold:true title
      ^ styled ?color s ~bg (String.make gap ' ')
      ^ styled ?color s ~fg:s.theme.text_muted ~bg "\u{2715}"
      ^ styled ?color s ~bg "  "
      ^ styled ?color s ~bg:base_bg "  "
    in
    let muted = s.theme.text_muted in
    [ blank; title_line; blank ]
    @ List.map (body_line muted false)
        (wrap inner "OpenCode includes free models so you can start immediately.")
    @ [ blank ]
    @ List.map (body_line muted false)
        (wrap inner
           "Connect from 75+ providers to use other models, including Claude, GPT, Gemini etc")
    @ [
        blank;
        (* sidebar_footer.rs card(): "Connect provider" in
           text.base, "/connect" in text.muted, space between *)
        (let label = truncate (max 0 (inner - 8)) (I18n.tr "Connect provider") in
         styled ?color s ~bg:base_bg "  "
         ^ styled ?color s ~bg "    "
         ^ styled ?color s ~fg:s.theme.text_base ~bg
             (pad (max 0 (inner - 8)) label)
         ^ styled ?color s ~fg:s.theme.text_muted ~bg "/connect"
         ^ styled ?color s ~bg "  "
         ^ styled ?color s ~bg:base_bg "  ");
        blank;
      ]

let section_enabled s id = not (List.mem id s.disabled_sections)

(* The builtin sections in registration order, each present
   only while its sidebar plugin is active. Host sits right
   under Context, above Token usage (user 2026-12-31);
   plugin sidebar.content claims still compose around the
   whole builtin block and sidebar.footer claims (Relay
   etc.) stay pinned below it, so their relative order is
   unchanged. *)
let builtin_sections ?color ~width s =
  List.filter (fun section -> section <> [])
    [
      (if section_enabled s "opencode.sidebar.context" then
         context_section ?color ~width s
       else []);
      subagents_section ?color ~width s;
      host_section ?color ~width s;
      usage_section ?color ~width s;
      compaction_section ?color ~width s;
      (if section_enabled s "opencode.sidebar.limit" then
         limit_section ?color ~width s
       else []);
      (if section_enabled s "opencode.sidebar.mcp" then
         mcp_section ?color ~width s
       else []);
      (if section_enabled s "opencode.sidebar.todo" then
         todo_section ?color ~width s
       else []);
    ]

(* Content rows of the builtin sections (sidebar.content host
   children), gap 1 between sections. *)
let content_rows ?color ~width s =
  let sections = builtin_sections ?color ~width s in
  List.concat
    (List.mapi
       (fun i section ->
         if i = 0 then section
         else sidebar_blank ?color ~width s :: section)
       sections)

(* The content rows wrap at the painted width: a narrow
   overlay (terminal under the 42 docked width) wraps todo
   rows taller, so the scroll clamp must count rows at that
   width, not always at sidebar_width. *)
let clamp_sidebar_scroll ?(width = sidebar_width) ~body_height s =
  let total = List.length (content_rows ~width s) in
  max 0 (min s.scroll (max 0 (total - max 0 body_height)))

let scroll_sidebar ?width ~body_height ~delta s =
  {
    s with
    scroll =
      clamp_sidebar_scroll ?width ~body_height
        { s with scroll = s.scroll + delta };
  }

(* sidebar.tsx panel geometry: paddingTop 1, the wrapped title,
   the lock row (user 2026-12-30), paddingBottom 1, then the
   scrollbox, then the footer pinned with paddingTop 1 /
   paddingBottom 1 (one blank row when the footer plugin is
   disabled or empty). Returns (head rows, scrollbox body
   rows) for a panel [height] tall, mirroring render_sidebar;
   the wheel and hit tests read the same rows the paint uses,
   so a wrapped title or the onboarding card shrinks the
   scrollbox instead of a fixed allowance. The head must count
   the lock row: leaving it out shifted every hit/wheel/
   scrollbar row one down from the paint, so clicking a
   section header (▼ included) landed on the row below it and
   never folded (user 2026-12-31). *)
let sidebar_scroll_area ?terminal_height ~width ~height s =
  let onboarding =
    if section_enabled s "opencode.sidebar.footer" then
      onboarding_lines ?terminal_height ~width ~height s
    else []
  in
  let footer_rows =
    if not (section_enabled s "opencode.sidebar.footer") then 0
    else
      List.length onboarding
      + (match s.directory with
         | None -> 0
         | Some _ -> if onboarding = [] then 1 else 2)
  in
  let tail = if footer_rows = 0 then 1 else footer_rows + 2 in
  let head = 3 + List.length (wrap_chars (max 1 (width - 7)) s.title) in
  (head, max 0 (height - head - tail))

(* sidebar.tsx scrollbox scrollbar geometry for thumb drag /
   track press (opentui ScrollBar), mirroring render_sidebar:
   (body_top, body_height, total, offset, thumb_y, thumb_h),
   present only while the content overflows *)
let scrollbar_geometry ?terminal_height ~width ~height s =
  if not s.visible then None
  else
    let head, body_height =
      sidebar_scroll_area ?terminal_height ~width ~height s
    in
    let total = List.length (content_rows ~width s) in
    if total <= body_height || body_height <= 0 then None
    else
      let offset = max 0 (min s.scroll (total - body_height)) in
      let thumb_h = max 1 (body_height * body_height / total) in
      let thumb_y =
        offset * (body_height - thumb_h) / (total - body_height)
      in
      Some (head, body_height, total, offset, thumb_y, thumb_h)

let scroll_sidebar_to ~total ~body_height ~offset s =
  { s with scroll = max 0 (min offset (max 0 (total - body_height))) }

(* sidebar/mcp.tsx + todo.tsx header onMouseDown: only when more
   than 2 rows; the fold persists through storage.store("view"). *)
let toggle_mcp s =
  if List.length s.mcp <= 2 then s else { s with mcp_open = not s.mcp_open }

let toggle_todo s =
  if List.length s.todos <= 2 then s
  else { s with todo_open = not s.todo_open }

let toggle_usage s =
  if s.usage_detail = None then s
  else { s with usage_open = not s.usage_open }

let toggle_usage_model s name =
  match s.usage_detail with
  | Some { u_models; _ } -> (
      match
        List.find_opt (fun (m : usage_model) -> m.model_name = name)
          u_models
      with
      | None -> s
      | Some m ->
          let first =
            match u_models with
            | first :: _ -> first.model_name = name
            | [] -> false
          in
          let open_ = usage_model_is_open s ~first m in
          {
            s with
            usage_model_open =
              (name, not open_)
              :: List.remove_assoc name s.usage_model_open;
          })
  | None -> s

let toggle_usage_subagents s =
  match s.usage_detail with
  | Some { u_subagents = _ :: _; _ } ->
      { s with usage_subagents_open = not s.usage_subagents_open }
  | _ -> s

let toggle_compaction s =
  match s.usage_detail with
  | Some { u_compactions = _ :: _; _ } ->
      { s with compaction_open = not s.compaction_open }
  | _ -> s

let toggle_subagents s =
  if s.subagents = [] then s
  else { s with subagents_open = not s.subagents_open }

let toggle_host s =
  if s.host_rows = [] then s else { s with host_open = not s.host_open }

type sidebar_hit =
  | Hit_location
  | Hit_mcp_header
  | Hit_todo_header
  | Hit_host_header
  (* Token usage header: the ▼/▶ glyph folds (243), the
     title text opens the token price settings panel, and a
     model name row opens that model's prices (user
     2026-12-31) *)
  | Hit_usage_fold
  | Hit_usage_title
  | Hit_usage_model of string
  | Hit_usage_subagents_fold
  (* Compaction history: header folds, the copy glyph (x<4)
     copies title+time+summary, the rest of an entry jumps
     to its divider in the transcript *)
  | Hit_compaction_fold
  | Hit_compaction_copy of compaction_entry
  | Hit_compaction_jump of string
  | Hit_mcp_row of string
  | Hit_subagents_header
  | Hit_subagent_row of string (* child session id *)
  | Hit_none

(* Row hit-testing against the rendered sidebar (head 3 rows,
   content windowed by scroll, footer pinned). [x]/[y] are
   sidebar-local cells. *)
let sidebar_hit ?terminal_height ~width ~height s ~x ~y =
  if (not s.visible) || x < 0 || x >= width || y < 0 || y >= height then
    Hit_none
  else
    let head, body_height =
      sidebar_scroll_area ?terminal_height ~width ~height s
    in
    let row = y - head in
    (* footer location row: pinned above the bottom padding;
       render_sidebar mounts it only while the sidebar.footer
       plugin is enabled, so a disabled footer hits nothing *)
    if
      section_enabled s "opencode.sidebar.footer"
      && s.directory <> None && y = height - 2
    then Hit_location
    else if row < 0 || row >= body_height then Hit_none
    else
      let offset = clamp_sidebar_scroll ~width ~body_height s in
      let target = offset + row in
      (* walk sections in render order with their row spans:
         context, host, usage, limit, mcp, todo *)
      let spans =
        let cursor = ref 0 in
        let add name rows =
          if rows = 0 then []
          else begin
            let start = !cursor in
            cursor := !cursor + rows + 1;
            [ (name, start, rows) ]
          end
        in
        let rows id section =
          if section_enabled s id then
            List.length (section ?color:None ~width s)
          else 0
        in
        (* sequential lets, not an @ chain: argument evaluation
           order is unspecified and the compiler ran the adds
           right-to-left, assigning span starts in reverse
           section order -- another reason header clicks never
           landed on their header (user 2026-12-31) *)
        let context =
          add "context" (rows "opencode.sidebar.context" context_section)
        in
        let subagents =
          add "subagents" (List.length (subagents_section ~width s))
        in
        let host = add "host" (List.length (host_section ~width s)) in
        let usage = add "usage" (List.length (usage_section ~width s)) in
        let compaction =
          add "compaction" (List.length (compaction_section ~width s))
        in
        let limit =
          add "limit" (rows "opencode.sidebar.limit" limit_section)
        in
        let mcp = add "mcp" (rows "opencode.sidebar.mcp" mcp_section) in
        let todo = add "todo" (rows "opencode.sidebar.todo" todo_section) in
        context @ subagents @ host @ usage @ compaction @ limit @ mcp
        @ todo
      in
      match
        List.find_opt
          (fun (_, start, rows) -> target >= start && target < start + rows)
          spans
      with
      | Some ("compaction", start, _) ->
          if target = start then Hit_compaction_fold
          else if not s.compaction_open then Hit_none
          else
            (match s.usage_detail with
             | Some { u_compactions = entries; _ } ->
                 let index = (target - start - 1) / 2 in
                 (match List.nth_opt entries index with
                  | Some entry ->
                      if x < 4 then Hit_compaction_copy entry
                      else Hit_compaction_jump entry.comp_id
                  | None -> Hit_none)
             | None -> Hit_none)
      | Some ("subagents", start, _) ->
          if target = start then Hit_subagents_header
          else if not s.subagents_open then Hit_none
          else
            let index = target - start - 1 in
            (match List.nth_opt s.subagents index with
             | Some activity -> Hit_subagent_row activity.sub_id
             | None -> Hit_none)
      | Some ("mcp", start, _) ->
          if target = start then Hit_mcp_header
          else
            let index = target - start - 1 in
            (match List.nth_opt s.mcp index with
             | Some server -> Hit_mcp_row server.name
             | None -> Hit_none)
      | Some ("todo", start, _) ->
          if target = start then Hit_todo_header else Hit_none
      | Some ("host", start, _) ->
          if target = start then Hit_host_header else Hit_none
      | Some ("usage", start, _) ->
          if target = start then
            (* painted header: 2-cell padding, ▼, space, then
               the title from x=4 *)
            if x < 4 then Hit_usage_fold else Hit_usage_title
          else if not s.usage_open then Hit_none
          else
            (* model name rows inside the open section: header,
               Input/Output/Reasoning/Cache read/Cache write,
               optional Cache rate, Cost, Models, then each
               model block (name, Steps, In/Out, Reason/Cache,
               optional Cache rate) -- mirrors usage_section *)
            (match s.usage_detail with
             | None -> Hit_none
             | Some d ->
                 let rate_rows input cache_read cache_write =
                   if
                     cache_rate_percent ~input ~cache_read
                       ~cache_write
                     = None
                   then 0
                   else 1
                 in
                 let first_model =
                   start + 6
                   + rate_rows d.u_input d.u_cache_read d.u_cache_write
                   + 2
                   + (if d.u_subagents = [] then 0 else 1)
                 in
                 let rec find row = function
                   | [] -> Hit_none
                   | (m : usage_model) :: rest ->
                       if target = row then Hit_usage_model m.model_name
                       else find (row + usage_model_rows s m) rest
                 in
                 let model_hit =
                   if d.u_models = [] then Hit_none
                   else find first_model d.u_models
                 in
                 if model_hit <> Hit_none then model_hit
                 else if d.u_subagents = [] then Hit_none
                 else
                   (* Subagents header sits after the model
                      blocks (or after Cost/Family when no
                      models); each agent block is label,
                      Steps, In/Out, Reason/Cache, optional
                      Cache rate -- mirrors usage_section *)
                   let models_rows =
                     if d.u_models = [] then 0
                     else
                       1
                       + List.fold_left
                           (fun acc (m : usage_model) ->
                             acc + usage_model_rows s m)
                           0 d.u_models
                   in
                   let sub_header_row =
                     start + 6
                     + rate_rows d.u_input d.u_cache_read
                         d.u_cache_write
                     + 1 (* Cost *) + 1 (* Family cost *)
                     + models_rows
                   in
                   if target = sub_header_row then
                     Hit_usage_subagents_fold
                   else if not s.usage_subagents_open then Hit_none
                   else
                     let rec find_agent row = function
                       | [] -> Hit_none
                       | (a : usage_agent) :: rest ->
                           if target = row then
                             Hit_subagent_row a.agent_id
                           else
                             find_agent
                               (row + 4
                               + rate_rows a.a_input a.a_cache_read
                                   a.a_cache_write)
                               rest
                     in
                     find_agent (sub_header_row + 1) d.u_subagents)
      | _ -> Hit_none


(* Drop the last visible cell of a painted line, so the
   scrollbar thumb replaces it instead of widening the row:
   ANSI escapes are zero-width and stay, the final grapheme
   codepoint goes. The old scan mistook the '[' of a CSI for
   its final byte, counted the SGR parameters as visible and
   dropped only the closing 'm', leaving a colored thumb row
   one cell wider than the sidebar. *)
let drop_last_cell line =
  let n = String.length line in
  let rec scan i last =
    if i >= n then last
    else
      match Tui_util.ansi_escape_end line i with
      | Some after -> scan after last
      | None ->
          let _, step = Tui_util.decode line i in
          scan (i + step) (Some i)
  in
  match scan 0 None with
  | None -> line
  | Some at -> String.sub line 0 at

let lock_label s =
  if s.locked then "\u{1f512} Sidebar locked \u{00b7} click to unlock"
  else "\u{1f513} Lock sidebar"

(* row index of the lock line inside render_sidebar output:
   blank, title rows, lock row *)
let lock_row ~width s =
  1 + List.length (wrap_chars (max 1 (width - 7)) s.title)

let render_sidebar ?color ?terminal_height ?(width = sidebar_width) ~height s =
  let width = max 1 width and height = max 1 height in
  if not s.visible then List.init height (fun _ -> pad width "")
  else
    let sections = builtin_sections ?color ~width s in
    let content =
      List.concat
        (List.mapi
           (fun i section ->
             if i = 0 then section
             else sidebar_blank ?color ~width s :: section)
           sections)
    in
    let footer =
      if not (section_enabled s "opencode.sidebar.footer") then []
      else
        onboarding_lines ?color ?terminal_height ~width ~height s
      @ (match s.directory with
         | None -> []
         | Some directory ->
             (if onboarding_lines ?color ?terminal_height ~width ~height s
                 = []
              then []
              else [ sidebar_blank ?color ~width s ])
             @ [
                 sidebar_line ?color ~width s
                   (if s.directory_hovered then s.theme.text_base
                    else s.theme.text_muted)
                   false
                   (Tui_util.truncate_file_path directory 38);
               ])
    in
    (* sidebar.tsx title box paddingRight 2 inside padding 2/2,
       scrollbox reserves a cell: wrap at width - 7 *)
    (* sidebar.tsx: bold title; while the title is pending and
       animations are off it is DIM instead (with animations on
       the shimmer keeps the bold base) *)
    let title_dim = s.title_pending && not s.animations in
    let title =
      wrap_chars (max 1 (width - 7)) s.title
      |> List.map
           (sidebar_line ?color ~dim:title_dim ~width s s.theme.text_base
              (not title_dim))
    in
    (* paddingTop 1, title, paddingBottom 1, content, footer pinned
       to the bottom with paddingTop 1 and paddingBottom 1 *)
    let lock_line =
      sidebar_line ?color ~width s
        (if s.locked then s.theme.text_feedback_success.base
         else s.theme.text_muted)
        s.locked (lock_label s)
    in
    let head =
      sidebar_blank ?color ~width s :: title @ [ lock_line ]
      @ [ sidebar_blank ?color ~width s ]
    in
    let tail =
      if footer = [] then [ sidebar_blank ?color ~width s ]
      else
        sidebar_blank ?color ~width s :: footer
        @ [ sidebar_blank ?color ~width s ]
    in
    let body_height = max 0 (height - List.length head - List.length tail) in
    let total = List.length content in
    let offset = clamp_sidebar_scroll ~width ~body_height s in
    let window =
      content
      |> List.filteri (fun i _ -> i >= offset && i < offset + body_height)
    in
    let body =
      window
      @ List.init (max 0 (body_height - List.length window)) (fun _ ->
            sidebar_blank ?color ~width s)
    in
    (* sidebar.tsx scrollbox: vertical bar absolute right 0 over
       the content's reserved right padding; only while content
       overflows. The track is a thin muted line down the whole
       body with the thumb over it (user 2026-12-31: with more
       content below, a visible scrollbar must show; the old
       thumb-only bar in scrollbar.base read as no bar at all
       on the dark raised background). Thumb is the right half
       block, not the full block, and both colors are the theme
       scrollbar token tinted toward the sidebar background
       (user 2027-01-02: the full-width bright thumb was ugly;
       legacy themes map scrollbar to a saturated borderActive,
       so the raw token must not paint at full strength).
       Thumb position and length reflect the visible fraction,
       matching scrollbar_geometry for drag/track press. *)
    let body =
      if total <= body_height || body_height <= 0 || width < 2 then body
      else
        let thumb_h =
          max 1 (body_height * body_height / max 1 total)
        in
        let thumb_y =
          if total - body_height <= 0 then 0
          else
            offset * (body_height - thumb_h) / (total - body_height)
        in
        let thumb_fg =
          Tui_theme.tint s.theme.background_raised_base
            s.theme.scrollbar_base 0.58
        in
        let track_fg =
          Tui_theme.tint s.theme.background_raised_base
            s.theme.scrollbar_base 0.25
        in
        List.mapi
          (fun i line ->
            (* replace the last cell with track or thumb *)
            drop_last_cell line
            ^ styled ?color s
                ~fg:
                  (if i >= thumb_y && i < thumb_y + thumb_h then
                     thumb_fg
                   else track_fg)
                ~bg:s.theme.background_raised_base
                (if i >= thumb_y && i < thumb_y + thumb_h then
                   "\u{2590}"
                 else "│"))
          body
    in
    head @ body @ tail

(* --- session tabs (context/session-tabs-model.ts) --- *)

type unread = Activity | Error_unread

(* context/session-tabs.tsx status.attention: a pending
   permission ("!") outranks a pending question/form ("?"),
   both outrank the busy spinner (component/session-tabs.tsx
   TabStatusIcon). *)
type attention = Attention_permission | Attention_question

type tab = {
  session_id : string;
  title : string option;
  detail : string; (* project [⎇ branch], sessionTabDetail *)
  unread : unread option;
  busy : bool;
  attention : attention option;
  draft : bool; (* home new-session tab, label "+" *)
}

(* component/session-tabs.tsx TAB_SPINNERS: dots is
   spinner-frames.ts SPINNER_FRAMES at 80ms, the rest 120ms. *)
let tab_spinner_frames =
  [ "⠋"; "⠙"; "⠹"; "⠸"; "⠼"; "⠴"; "⠦"; "⠧"; "⠇"; "⠏" ]

let tab_spinners =
  [
    ("dots", tab_spinner_frames, 80);
    ("arcs", [ "◜"; "◝"; "◞"; "◟" ], 120);
    ("quadrants", [ "◴"; "◷"; "◶"; "◵" ], 120);
    ("line", [ "|"; "/"; "-"; "\\" ], 120);
  ]

(* component/session-tabs.tsx TAB_UNREAD_MARKERS; the component
   default is "small-dot" for both unread kinds (error differs
   by color, not glyph). *)
let tab_unread_markers =
  [
    ("small-dot", "•");
    ("dot", "●");
    ("square", "▪");
    ("large-square", "■");
  ]

(* session-tabs-model.ts sessionTabComplete *)
let tab_complete tab = tab.unread = Some Activity && not tab.busy

(* session-tabs.tsx TabIndicator label(): attention first, then
   the running spinner (busy without attention; animations off
   holds the first frame), then the new-session "+", then the
   unread marker, else blank. Numbers mode replaces the whole
   label with the ordinal (renderers handle it). *)
let tab_marker ?(frame = 0) ?(animations = true) ?(spinner = "dots")
    ?(unread_marker = "small-dot") tab =
  match tab.attention with
  | Some Attention_permission -> "!"
  | Some Attention_question -> "?"
  | None ->
      if tab.busy then
        let frames =
          match
            List.find_opt (fun (name, _, _) -> name = spinner) tab_spinners
          with
          | Some (_, frames, _) -> frames
          | None -> tab_spinner_frames
        in
        if animations then
          List.nth frames
            (((frame mod List.length frames) + List.length frames)
             mod List.length frames)
        else List.hd frames
      else if tab.draft then "+"
      else
        match tab.unread with
        | Some _ ->
            Option.value
              (List.assoc_opt unread_marker tab_unread_markers)
              ~default:"•"
        | None -> ""

let new_session_tab_title = "New session"

let make_tab ?title ?(detail = "") ?unread ?(busy = false) ?attention
    ?(draft = false) session_id =
  { session_id; title; detail; unread; busy; attention; draft }

let tab_title tab = Option.value tab.title ~default:(I18n.tr "Untitled session")

(* context/session-tabs.tsx storage: state/<channel>/tui/tabs.json
   {global:{tabs,unread}, cwd:{<directory>:{tabs,unread}}}; tabs
   scope defaults to cwd. Draft tabs are never stored. Per-server
   stores (2.6.6 storage.tsx perServer, tabs + terminals) suffix
   the file with the explicit --server storage key, so server-owned
   session IDs never mix across endpoints; the registered service
   keeps the unsuffixed file. *)
let server_storage_key : string option ref = ref None

let set_server_storage_key key = server_storage_key := key

let tabs_file_path () =
  let state = (Platform.Paths.of_env Sys.getenv_opt).Platform.Paths.state in
  let name =
    match !server_storage_key with
    | Some key -> "tabs-" ^ key ^ ".json"
    | None -> "tabs.json"
  in
  Filename.concat state ("latest/tui/" ^ name)

let read_tabs_file path =
  try
    let channel = open_in_bin path in
    let text = really_input_string channel (in_channel_length channel) in
    close_in channel;
    (match Json.parse text with Ok json -> Some json | Error _ -> None)
  with _ -> None

(* One tab per session, first occurrence wins. Stored files
   written by older builds can carry duplicates; pinning the
   active tab then surfaced the same tab twice at the front. *)
let dedupe_tabs tabs =
  let seen = Hashtbl.create 16 in
  let has_dup =
    List.exists
      (fun tab ->
        if Hashtbl.mem seen tab.session_id then true
        else begin
          Hashtbl.add seen tab.session_id ();
          false
        end)
      tabs
  in
  if not has_dup then tabs
  else
    let seen = Hashtbl.create 16 in
    List.filter
    (fun tab ->
      if Hashtbl.mem seen tab.session_id then false
      else begin
        Hashtbl.add seen tab.session_id ();
        true
      end)
    tabs

let tabs_of_json json =
  match json with
  | Some (Json.Array items) ->
      List.filter_map
        (fun item ->
          match Option.bind (Json.find "sessionID" item) Json.as_string with
          | Some session_id when session_id <> "" ->
              Some
                (make_tab
                   ?title:
                     (Option.bind (Json.find "title" item) Json.as_string)
                   session_id)
          | _ -> None)
        items
      |> dedupe_tabs
  | _ -> []

(* Tabs this process last loaded/saved per file+scope+directory:
   save merges against the on-disk draft (original storage
   mutations apply under a file lock), so a second terminal's
   tabs are not erased by this terminal's save, while tabs this
   process closed stay closed. *)
let tabs_last_known : (string, string list) Hashtbl.t = Hashtbl.create 8

let tabs_known_key path scope directory =
  path ^ "\x00" ^ scope ^ "\x00" ^ directory

let load_stored_tabs_raw ?path ?(scope = "cwd") ~directory () =
  let path = Option.value path ~default:(tabs_file_path ()) in
  match read_tabs_file path with
  | None -> []
  | Some json -> (
      (* Legacy shapes from older builds (flat array, {tabs:[...]},
         {global:[...]}): migrate on load instead of landing on an
         empty tab list after upgrade (2.6.1 #72087 class). *)
      let legacy =
        match json with
        | Json.Array _ -> tabs_of_json (Some json)
        | _ -> (
            match Json.find "tabs" json with
            | Some (Json.Array _ as tabs) -> tabs_of_json (Some tabs)
            | _ -> [])
      in
      if legacy <> [] then legacy
      else if scope = "global" then
        match Json.find "global" json with
        | Some (Json.Array _ as tabs) -> tabs_of_json (Some tabs)
        | Some entry -> tabs_of_json (Json.find "tabs" entry)
        | None -> []
      else
        match Json.find "cwd" json with
        | Some cwd -> (
            match Json.find directory cwd with
            | Some entry -> tabs_of_json (Json.find "tabs" entry)
            | None -> [])
        | None -> [])

let load_stored_tabs ?path ?(scope = "cwd") ~directory () =
  let tabs = load_stored_tabs_raw ?path ~scope ~directory () in
  let path = Option.value path ~default:(tabs_file_path ()) in
  Hashtbl.replace tabs_last_known
    (tabs_known_key path scope directory)
    (List.map (fun tab -> tab.session_id) tabs);
  tabs

let save_stored_tabs ?path ?(scope = "cwd") ~directory tabs =
  let path = Option.value path ~default:(tabs_file_path ()) in
  let stored = dedupe_tabs (List.filter (fun tab -> not tab.draft) tabs) in
  let encode_tabs tabs =
    Json.Array
      (List.map
         (fun tab ->
           Json.Object
             (("sessionID", Json.String tab.session_id)
              ::
              (match tab.title with
               | Some title -> [ ("title", Json.String title) ]
               | None -> [])))
         tabs)
  in
  let existing =
    match read_tabs_file path with
    | Some (Json.Object fields) -> fields
    | _ -> []
  in
  (* Merge against the on-disk draft: tabs another terminal
     added since our last load/save survive; tabs we knew and
     dropped (closed here) stay dropped. *)
  let stored =
    let key = tabs_known_key path scope directory in
    let known = Hashtbl.find_opt tabs_last_known key in
    let on_disk = load_stored_tabs_raw ~path ~scope ~directory () in
    let ours = List.map (fun tab -> tab.session_id) stored in
    let foreign =
      List.filter
        (fun tab ->
          (not (List.mem tab.session_id ours))
          &&
          match known with
          | Some known -> not (List.mem tab.session_id known)
          | None -> true)
        on_disk
    in
    let merged = dedupe_tabs (stored @ foreign) in
    Hashtbl.replace tabs_last_known key
      (List.map (fun tab -> tab.session_id) merged);
    merged
  in
  let entry =
    Json.Object
      [ ("tabs", encode_tabs stored); ("unread", Json.Object []) ]
  in
  let global =
    if scope = "global" then entry
    else
      Option.value (List.assoc_opt "global" existing)
        ~default:
          (Json.Object [ ("tabs", Json.Array []); ("unread", Json.Object []) ])
  in
  let cwd_fields =
    match List.assoc_opt "cwd" existing with
    | Some (Json.Object fields) -> fields
    | _ -> []
  in
  let cwd_fields =
    if scope = "global" then cwd_fields
    else
      (directory, entry)
      :: List.filter (fun (name, _) -> name <> directory) cwd_fields
  in
  let json =
    Json.Object
      [ ("global", global); ("cwd", Json.Object cwd_fields) ]
  in
  try
    let dir = Filename.dirname path in
    let rec mkdir_p dir =
      if dir <> "" && dir <> "." && not (Sys.file_exists dir) then begin
        mkdir_p (Filename.dirname dir);
        try Unix.mkdir dir 0o755 with Unix.Unix_error _ -> ()
      end
    in
    mkdir_p dir;
    (* Atomic replace: a crash mid-write must not corrupt the
       stored tabs into an empty landing on next start. *)
    let tmp = path ^ ".tmp." ^ string_of_int (Unix.getpid ()) in
    let channel = open_out_bin tmp in
    output_string channel (Json.to_string json);
    close_out channel;
    Unix.rename tmp path
  with _ -> ()

(* plugins/host.rs storage_merge: the fold/dismiss commands merge
   their one field into the stored object, so other keys already
   in the file survive; a non-object stored value is replaced. *)
let merge_stored_field path key value =
  let fields =
    match read_tabs_file path with
    | Some (Json.Object fields) ->
        List.filter (fun (name, _) -> name <> key) fields
    | _ -> []
  in
  Json.Object (fields @ [ (key, value) ])

let write_stored_json path json =
  try
    let dir = Filename.dirname path in
    let rec mkdir_p dir =
      if dir <> "" && dir <> "." && not (Sys.file_exists dir) then begin
        mkdir_p (Filename.dirname dir);
        try Unix.mkdir dir 0o755 with Unix.Unix_error _ -> ()
      end
    in
    mkdir_p dir;
    let channel = open_out_bin path in
    output_string channel (Json.to_string json);
    close_out channel
  with _ -> ()

(* frame/mod.rs layout storage: state/<channel>/tui/layout.json
   holds the pane widths a drag committed (verticalTabsWidth,
   sidebarWidth, paneWidth with the older terminalWidth read as
   its fallback), tabsHidden/tabsHiddenHinted for the vertical
   rail, and "sidebar" -- the session.sidebar value the toggle
   last set, which overrides the config until the config itself
   changes (follow_sidebar_setting clears it to null). Widths
   read as serde as_u64 cast to u16: a float, a negative or a
   non-number is no stored width, and an oversized integer
   wraps. A stored array is an object to storage.rs read(), so
   an update inserts nothing and writes it back unchanged. *)
type stored_layout = {
  vertical_tabs_width : int option;
  sidebar_stored_width : int option;
  pane_stored_width : int option;
  tabs_hidden : bool;
  tabs_hidden_hinted : bool;
  sidebar_layout : string option;
  sidebar_locked : bool;
}

let empty_layout =
  {
    vertical_tabs_width = None;
    sidebar_stored_width = None;
    pane_stored_width = None;
    tabs_hidden = false;
    tabs_hidden_hinted = false;
    sidebar_layout = None;
    sidebar_locked = false;
  }

let layout_file_path () =
  let state = (Platform.Paths.of_env Sys.getenv_opt).Platform.Paths.state in
  Filename.concat state "latest/tui/layout.json"

let layout_width_of_json = function
  | Some (Json.Number raw) -> (
      (* as_u64: integer syntax only, no sign, fits u64 *)
      let digits =
        String.length raw > 0
        && String.for_all (fun c -> c >= '0' && c <= '9') raw
      in
      if not digits then None
      else
        match Int64.of_string_opt raw with
        | Some value when value >= 0L ->
            Some (Int64.to_int (Int64.rem value 65536L))
        | _ -> (
            (* past i64 but inside u64: reduce the digits *)
            let rec reduce acc i =
              if i = String.length raw then acc
              else
                reduce
                  ((acc * 10 + (Char.code raw.[i] - Char.code '0'))
                   mod 65536)
                  (i + 1)
            in
            (* serde_json reads an integer past u64::MAX as f64,
               so as_u64 is None there, not a wrapped width *)
            if
              String.length raw > 20
              || (String.length raw = 20
                 && raw > "18446744073709551615")
            then None
            else Some (reduce 0 0)))
  | _ -> None

let layout_of_json = function
  | Some (Json.Object _ as json) ->
      let width key = layout_width_of_json (Json.find key json) in
      {
        vertical_tabs_width = width "verticalTabsWidth";
        sidebar_stored_width = width "sidebarWidth";
        pane_stored_width =
          (match width "paneWidth" with
           | Some _ as stored -> stored
           | None -> width "terminalWidth");
        tabs_hidden = Json.find "tabsHidden" json = Some (Json.Bool true);
        tabs_hidden_hinted =
          Json.find "tabsHiddenHinted" json = Some (Json.Bool true);
        sidebar_layout =
          Option.bind (Json.find "sidebar" json) Json.as_string;
        sidebar_locked =
          Json.find "sidebarLocked" json = Some (Json.Bool true);
      }
  | _ -> empty_layout

let load_layout ?path () =
  let path = Option.value path ~default:(layout_file_path ()) in
  layout_of_json (read_tabs_file path)

(* save_layout: one key merged into the stored object under the
   storage lock, other keys surviving; a missing/broken file
   starts from {}, a stored array takes no insert. *)
let save_layout_value ?path key value =
  let path = Option.value path ~default:(layout_file_path ()) in
  match read_tabs_file path with
  | Some (Json.Array _ as stored) -> write_stored_json path stored
  | _ -> write_stored_json path (merge_stored_field path key value)

(* sidebar/footer.tsx storage.store("getting-started",
   {initial:{dismissed:false}}): state/<channel>/tui/
   getting-started.json (context/storage.tsx). *)
let onboarding_file_path () =
  let state = (Platform.Paths.of_env Sys.getenv_opt).Platform.Paths.state in
  Filename.concat state "latest/tui/getting-started.json"

let onboarding_dismissed ?path () =
  let path = Option.value path ~default:(onboarding_file_path ()) in
  match read_tabs_file path with
  | Some json -> Json.find "dismissed" json = Some (Json.Bool true)
  | None -> false

let dismiss_onboarding ?path () =
  let path = Option.value path ~default:(onboarding_file_path ()) in
  write_stored_json path (merge_stored_field path "dismissed" (Json.Bool true))


(* feature-plugins/sidebar/{mcp,todo}.tsx storage.store("view",
   {initial:{open:true}}) under plugin ids opencode.sidebar.mcp /
   opencode.sidebar.todo: state/<channel>/tui/
   plugin.<id>.view.json {"open":bool} (plugin/api.tsx storage
   prefix, context/storage.tsx file layout). *)
let sidebar_view_path plugin =
  let state = (Platform.Paths.of_env Sys.getenv_opt).Platform.Paths.state in
  Filename.concat state ("latest/tui/plugin." ^ plugin ^ ".view.json")

let load_sidebar_open ?path plugin =
  let path = Option.value path ~default:(sidebar_view_path plugin) in
  match read_tabs_file path with
  | Some json -> Json.find "open" json <> Some (Json.Bool false)
  | None -> true

let save_sidebar_open ?path plugin open_ =
  let path = Option.value path ~default:(sidebar_view_path plugin) in
  write_stored_json path (merge_stored_field path "open" (Json.Bool open_))

let load_mcp_open ?path () = load_sidebar_open ?path "opencode.sidebar.mcp"
let load_todo_open ?path () = load_sidebar_open ?path "opencode.sidebar.todo"
let save_mcp_open ?path open_ =
  save_sidebar_open ?path "opencode.sidebar.mcp" open_
let save_todo_open ?path open_ =
  save_sidebar_open ?path "opencode.sidebar.todo" open_
let load_usage_open ?path () =
  load_sidebar_open ?path "opencode.sidebar.usage"
let save_usage_open ?path open_ =
  save_sidebar_open ?path "opencode.sidebar.usage" open_
let load_usage_subagents_open ?path () =
  load_sidebar_open ?path "opencode.sidebar.usage-subagents"
let save_usage_subagents_open ?path open_ =
  save_sidebar_open ?path "opencode.sidebar.usage-subagents" open_
let load_compaction_open ?path () =
  load_sidebar_open ?path "opencode.sidebar.compaction"
let save_compaction_open ?path open_ =
  save_sidebar_open ?path "opencode.sidebar.compaction" open_
let load_subagents_open ?path () =
  load_sidebar_open ?path "opencode.sidebar.subagents"
let save_subagents_open ?path open_ =
  save_sidebar_open ?path "opencode.sidebar.subagents" open_

(* session-tabs-model.ts sessionTabDetail: an empty branch is
   falsy, so it falls through to [branch ?? project] = "". *)
let tab_detail ~project ~current ~default_branch ~worktree =
  let branch =
    if worktree && current <> default_branch then current else None
  in
  match (branch, project) with
  | Some branch, project when branch <> "" && project <> "" ->
      project ^ " ⎇ " ^ branch
  | Some branch, _ -> branch
  | None, project -> project

(* session-tabs-model.ts openSessionTab: an existing tab only
   refreshes a truthy, changed title, and only the first tab
   with that id (map over position === index). *)
let open_tab tabs tab =
  match find_index (fun t -> t.session_id = tab.session_id) tabs with
  | Some index -> (
      match tab.title with
      | Some title when title <> "" ->
          List.mapi
            (fun i t ->
              if i = index && t.title <> Some title then
                { t with title = Some title }
              else t)
            tabs
      | _ -> tabs)
  | None -> tabs @ [ tab ]

(* session-tabs-model.ts closeSessionTab: neighbour right then
   left; an already-removed tab (another TUI closed it) still
   picks the neighbour at its last known index. *)
let close_tab ?last_index tabs session_id =
  let rec go index = function
    | [] ->
        ( tabs,
          match last_index with
          | None -> None
          | Some last when last < 0 || tabs = [] -> None
          | Some last -> (
              (* closeSessionTab: tabs[min(last, length - 1)] is
                 undefined for a negative index or an empty list *)
              match
                List.nth_opt tabs (min last (List.length tabs - 1))
              with
              | Some tab -> Some tab.session_id
              | None -> None) )
    | t :: rest ->
        if t.session_id = session_id then
          let next =
            match rest with
            | next :: _ -> Some next.session_id
            | [] ->
                if index = 0 then None
                else Some (List.nth tabs (index - 1)).session_id
          in
          (* closeSessionTab filters every tab with the id, not
             just the first match *)
          (List.filter (fun t -> t.session_id <> session_id) tabs, next)
        else go (index + 1) rest
  in
  go 0 tabs

type closed_tab = { tab : tab; index : int }

let closed_tab_limit = 25

let record_closed stack tab index =
  let kept =
    List.filter (fun entry -> entry.tab.session_id <> tab.session_id) stack
    @ [ { tab; index } ]
  in
  let excess = List.length kept - closed_tab_limit in
  if excess <= 0 then kept
  else List.filteri (fun i _ -> i >= excess) kept

let reopen_tab stack tabs =
  let rec go = function
    | [] -> ([], None, None)
    | entry :: rest ->
        if List.exists (fun t -> t.session_id = entry.tab.session_id) tabs
        then go rest
        else
          (* reopenSessionTab splice(min(index, length)): a negative
             index counts back from the end *)
          let at =
            if entry.index < 0 then
              max 0 (List.length tabs + entry.index)
            else min entry.index (List.length tabs)
          in
          let next =
            List.filteri (fun i _ -> i < at) tabs
            @ [ entry.tab ]
            @ List.filteri (fun i _ -> i >= at) tabs
          in
          (List.rev rest, Some next, Some entry.tab.session_id)
  in
  go (List.rev stack)

(* context/session-tabs.tsx reopen(sessionID): specific entry,
   consumed from the stack, inserted at its old index *)
let reopen_tab_by_id stack tabs session_id =
  (* reopenSessionTab(stack, tabs, sessionID): splice out the
     first matching entry only; while the session is already
     open each duplicate entry is consumed in turn, otherwise
     the first entry is restored and duplicates stay stacked *)
  let rec go stack =
    match
      find_index (fun entry -> entry.tab.session_id = session_id) stack
    with
    | None -> (stack, None, None)
    | Some index ->
        let entry = List.nth stack index in
        let stack = List.filteri (fun i _ -> i <> index) stack in
        if List.exists (fun t -> t.session_id = session_id) tabs then
          go stack
        else
          let at =
            if entry.index < 0 then max 0 (List.length tabs + entry.index)
            else min entry.index (List.length tabs)
          in
          let next =
            List.filteri (fun i _ -> i < at) tabs
            @ [ entry.tab ]
            @ List.filteri (fun i _ -> i >= at) tabs
          in
          (stack, Some next, Some session_id)
  in
  go stack

let move_tab tabs session_id index =
  let from =
    find_index (fun t -> t.session_id = session_id) tabs
  in
  match from with
  | None -> tabs
  | Some from ->
      let to_ = max 0 (min (List.length tabs - 1) index) in
      if from = to_ then tabs
      else
        let tab = List.nth tabs from in
        (* moveSessionTab filters every tab with the id before
           splicing the first match back in *)
        let rest =
          List.filter (fun t -> t.session_id <> session_id) tabs
        in
        List.filteri (fun i _ -> i < to_) rest
        @ [ tab ]
        @ List.filteri (fun i _ -> i >= to_) rest

let cycle_tab ?(matches = fun _ -> true) tabs active direction =
  let len = List.length tabs in
  if len = 0 then None
  else
    let index =
      find_index (fun t -> t.session_id = active) tabs
    in
    let start =
      match index with
      | Some i -> i
      | None -> if direction > 0 then -1 else 0
    in
    let rec go offset =
      if offset > len then None
      else
        let tab =
          List.nth tabs (((start + (direction * offset)) mod len + len) mod len)
        in
        if matches tab then Some tab else go (offset + 1)
    in
    go 1

type tab_history = { entries : string list; index : int }

let empty_history = { entries = []; index = -1 }

let record_history history session_id =
  if
    history.index >= 0
    && List.nth_opt history.entries history.index = Some session_id
  then history
  else
    (* entries.slice(0, index + 1): a negative index counts back
       from the end, so -1 keeps nothing and -2 drops the last *)
    let keep =
      let len = List.length history.entries in
      let stop = history.index + 1 in
      if stop >= 0 then min len stop else max 0 (len + stop)
    in
    let entries =
      List.filteri (fun i _ -> i < keep) history.entries @ [ session_id ]
    in
    let excess = List.length entries - 100 in
    let entries =
      if excess <= 0 then entries
      else List.filteri (fun i _ -> i >= excess) entries
    in
    { entries; index = List.length entries - 1 }

(* session-tabs-model.ts moveSessionTabHistory: with no active
   tab, the entry at the history index itself is the target
   (close() on the home page); otherwise skip closed tabs and
   duplicate entries for the active tab. *)
let move_history ?active history tabs direction =
  match active with
  | None | Some "" ->
      let session_id =
        if history.index < 0 then None
        else List.nth_opt history.entries history.index
      in
      ( history,
        match session_id with
        | Some id
          when List.exists (fun t -> t.session_id = id) tabs ->
            Some id
        | _ -> None )
  | Some active ->
      let candidates =
        history.entries
        |> List.mapi (fun index session_id -> (index, session_id))
        |> List.filter (fun (index, _) ->
               if direction < 0 then index < history.index
               else index > history.index)
      in
      let candidates =
        if direction < 0 then List.rev candidates else candidates
      in
      match
        List.find_opt
          (fun (_, session_id) ->
            session_id <> active
            && List.exists (fun t -> t.session_id = session_id) tabs)
          candidates
      with
      | None -> (history, None)
      | Some (index, session_id) ->
          ({ history with index }, Some session_id)

type tabs_state = {
  tabs : tab list;
  active : string;
  closed : closed_tab list;
  history : tab_history;
  theme : Tui_theme.t;
  color_enabled : bool;
}

let create_tabs ?(theme = Tui_theme.default) ?(color_enabled = true) tabs
    active =
  {
    tabs = dedupe_tabs tabs;
    active;
    closed = [];
    history = empty_history;
    theme;
    color_enabled;
  }

type tab_action =
  | Activate of string
  | Closed of string
  | Reopened of string
  | No_tab_action

(* context/session-tabs.tsx close()/remove(): closing the
   viewed tab navigates to the previously selected open tab
   (history back from the closed tab), else the neighbour
   closeSessionTab picks, else home. Closing the promoted
   new-session slot is close() with no current tab: it is not
   recorded as closed and returns to the latest history entry,
   else the last tab. Other tabs keep the current selection. *)
let close_tab_by_id state session_id =
  match find_index (fun t -> t.session_id = session_id) state.tabs with
  | None -> (state, No_tab_action)
  | Some index ->
      let tab = List.nth state.tabs index in
      let tabs, neighbour = close_tab state.tabs session_id in
      if tab.draft then
        let history, previous =
          move_history state.history tabs (-1)
        in
        let next =
          match previous with
          | Some _ as previous -> previous
          | None ->
              Option.map
                (fun (t : tab) -> t.session_id)
                (List.nth_opt (List.rev tabs) 0)
        in
        ( {
            state with
            tabs;
            history;
            active = Option.value next ~default:"";
          },
          Closed session_id )
      else
        let selected = state.active = session_id in
        let history, previous =
          if selected then
            move_history ~active:session_id
              (record_history state.history session_id)
              tabs (-1)
          else (state.history, None)
        in
        let active =
          if selected then
            Option.value
              (match previous with
               | Some _ as previous -> previous
               | None -> neighbour)
              ~default:""
          else state.active
        in
        ( {
            state with
            tabs;
            history;
            closed = record_closed state.closed tab index;
            active;
          },
          Closed session_id )

(* context/session-tabs.tsx session.deleted: the tab leaves the
   strip and the closed stack (recently-closed must not offer a
   deleted session), without recording a reopen entry. The
   caller owns navigation (app.tsx goes home for the viewed
   session); a removed active tab simply clears. *)
let remove_tab state session_id =
  {
    state with
    tabs =
      List.filter (fun tab -> tab.session_id <> session_id) state.tabs;
    closed =
      List.filter
        (fun entry -> entry.tab.session_id <> session_id)
        state.closed;
    active =
      (if state.active = session_id then "" else state.active);
  }

(* context/session-tabs.tsx select/cycle/selectIndex navigate
   only: the stored tab order never changes on selection
   (component/session-tabs.tsx ordered() is the stored order,
   drag preview aside). *)
let activate state session_id =
  match List.find_opt (fun t -> t.session_id = session_id) state.tabs with
  | Some tab ->
      ( {
          state with
          active = session_id;
          (* the promoted new-session slot is not a stored tab:
             navigating home records no tab history
             (context/session-tabs.tsx route effect) *)
          history =
            (if tab.draft then state.history
             else record_history state.history session_id);
        },
        Activate session_id )
  | None -> (state, No_tab_action)

let activate_cyclic = activate

type key =
  | Leader_b
  | Leader_w
  | Leader_digit of int (* 1..10, leader 0 selects tab 10 *)
  | Ctrl_tab
  | Ctrl_shift_tab
  | Alt_down
  | Alt_up
  | Alt_shift_down
  | Alt_shift_up
  | Ctrl_shift_t
  | Ctrl_i
  | History_back
  | Escape
  | Ctrl_c
  | Other_key

(* context/session-tabs.tsx cycle/cycleUnread/selectIndex run
   over the stored tabs only: the promoted new-session (draft)
   slot is not in that list, so cycling from the last tab wraps
   to the first instead of landing home, cycling from home
   (current undefined) enters at the first/last tab, and
   selectIndex counts real tabs only. *)
let real_tabs state = List.filter (fun tab -> not tab.draft) state.tabs

let step_tabs state = function
  | Ctrl_tab | Alt_down -> (
      match cycle_tab (real_tabs state) state.active 1 with
      | Some tab -> activate state tab.session_id
      | None -> (state, No_tab_action))
  | Ctrl_shift_tab | Alt_up -> (
      match cycle_tab (real_tabs state) state.active (-1) with
      | Some tab -> activate state tab.session_id
      | None -> (state, No_tab_action))
  | Alt_shift_down -> (
      match
        cycle_tab
          ~matches:(fun t -> t.unread <> None || t.attention <> None)
          (real_tabs state) state.active 1
      with
      | Some tab -> activate state tab.session_id
      | None -> (state, No_tab_action))
  | Alt_shift_up -> (
      match
        cycle_tab
          ~matches:(fun t -> t.unread <> None || t.attention <> None)
          (real_tabs state) state.active (-1)
      with
      | Some tab -> activate state tab.session_id
      | None -> (state, No_tab_action))
  | Leader_digit n -> (
      match
        (if n < 1 then None else List.nth_opt (real_tabs state) (n - 1))
      with
      | Some tab -> activate state tab.session_id
      | None -> (state, No_tab_action))
  | Leader_w ->
      if List.exists (fun t -> t.session_id = state.active) state.tabs
      then close_tab_by_id state state.active
      else
        (* context/session-tabs.tsx close() with no current tab
           (home without the promoted slot): return to the
           latest history entry still open, else the last tab *)
        let history, previous =
          move_history state.history (real_tabs state) (-1)
        in
        let next =
          match previous with
          | Some _ as previous -> previous
          | None ->
              Option.map
                (fun (t : tab) -> t.session_id)
                (List.nth_opt (List.rev (real_tabs state)) 0)
        in
        (match next with
         | Some session_id ->
             ( { state with history; active = session_id },
               Activate session_id )
         | None -> ({ state with history }, No_tab_action))
  | Ctrl_shift_t -> (
      match reopen_tab state.closed state.tabs with
      | closed, Some tabs, Some session_id ->
          let state, _ = activate { state with tabs; closed } session_id in
          (state, Reopened session_id)
      | closed, _, _ -> ({ state with closed }, No_tab_action))
  | Ctrl_i -> (
      match
        move_history ~active:state.active state.history (real_tabs state) 1
      with
      | history, Some session_id ->
          ({ state with history; active = session_id }, Activate session_id)
      | history, None -> ({ state with history }, No_tab_action))
  | History_back -> (
      match
        if
          List.exists
            (fun t -> t.session_id = state.active)
            (real_tabs state)
        then
          move_history ~active:state.active state.history (real_tabs state)
            (-1)
        else move_history state.history (real_tabs state) (-1)
      with
      | history, Some session_id ->
          ({ state with history; active = session_id }, Activate session_id)
      | history, None -> ({ state with history }, No_tab_action))
  | Leader_b | Escape | Ctrl_c | Other_key -> (state, No_tab_action)

(* util/marquee.ts: GAP " \u{00b7} ", cycle = title+gap, offset
   scrolls the loop; offset<=0 or fitting title truncates. *)
let marquee_gap = " \u{00b7} "
let marquee_overflows title width = text_width title > width
let marquee_cycle_width title = text_width (title ^ marquee_gap)
(* util/marquee.ts marqueeTextParts: the cursor lands between
   graphemes -- a wide grapheme the offset falls inside is
   skipped whole, never split into bytes (Tui_util carries the
   verbatim port; this duplicate dropped columns byte-wise). *)
let marquee_text title width offset =
  Tui_util.marquee_text title width offset

(* component/session-tabs.tsx fadeTitleColor (FADE_WIDTH 4): a
   long title/detail fades out over its last cells instead of
   cutting hard, and the leading cells fade in while the hover
   marquee scrolls ([leading] is the marquee leading opacity).
   Narrow titles shorten both fades so they never overlap and
   the middle cell stays fully opaque. *)
let tab_fade_width = 4

let fade_title_color color background index length leading =
  let fade position =
    if position <= 0 then 0.
    else
      0.2
      +. (0.72
          *. (float_of_int (position - 1)
              /. float_of_int (max 1 (tab_fade_width - 1))))
  in
  (* Math.floor((length - 1) / 2): a zero length floors to -1 *)
  let width =
    min tab_fade_width
      (if length <= 0 then -1 else (length - 1) / 2)
  in
  let start = if index < width then tab_fade_width - index else 0 in
  let end_ =
    if index >= length - width then index - (length - tab_fade_width) + 1
    else 0
  in
  let opacity = max (fade start *. leading) (fade end_) in
  if opacity = 0. then color
  else Tui_theme.tint color background opacity

(* Per-grapheme tab title/detail segments: titleColor /
   detailTextColor fade toward the tab background when the text
   overflows its width (titleFades/detailFades, width > 4), and
   a marquee separator grapheme tints toward the background
   whenever it scrolls past, faded or not. Runs of one color
   coalesce so a fitting title stays a single segment. *)
let faded_tab_segments ~fg ~background ~bold ~fades ~leading parts =
  let length = List.length parts in
  let colored =
    List.mapi
      (fun index (part : Tui_util.marquee_part) ->
        let faded =
          if fades then fade_title_color fg background index length leading
          else fg
        in
        let color =
          if part.separator then Tui_theme.tint faded background 0.55
          else faded
        in
        (part.value, color, bold))
      parts
  in
  match colored with
  | [] -> [ ("", fg, bold) ]
  | first :: rest ->
      let rec go acc (text, color, bold) = function
        | [] -> List.rev ((text, color, bold) :: acc)
        | (next, next_color, _) :: rest ->
            if next_color = color then
              go acc (text ^ next, color, bold) rest
            else go ((text, color, bold) :: acc) (next, next_color, bold) rest
      in
      go [] first rest

let tab_title_parts ~scrolling ~offset title title_width =
  if scrolling then Tui_util.marquee_text_parts title title_width offset
  else
    List.map
      (fun value -> { Tui_util.value; separator = false })
      (Tui_util.graphemes (truncate title_width title))

(* component/session-tabs.tsx VerticalSessionTabs +
   session-tabs-rail.tsx: paddingTop 1; compact (< 12) shows the
   \u{2315} search control and one centered indicator row per tab
   (status glyph, ordinal in numbers mode, else the title's
   first grapheme), highlighted tabs bracketed by half rows;
   wide shows indicator + title and a detail row, gap 1 between
   tabs, then the add slot ("+ New session", promoted in place
   while the home draft tab is active). The indicator column is
   numberWidth (min 2, digits of the tab count) right-aligned
   plus one space, so titles never move when status changes. *)
let vertical_head_rows width =
  if width < tabs_compact_breakpoint then 3 else 1

let vertical_item_rows width tab =
  if width < tabs_compact_breakpoint then 1
  else if tab.draft then 1
  else 2

(* Rows the item list occupies below the head, add slot included. *)
let vertical_content_rows width state =
  let items =
    List.map (vertical_item_rows width) state.tabs
    @ (if List.exists (fun tab -> tab.draft) state.tabs then []
       else [ 1 ])
  in
  match items with
  | [] -> 0
  | _ ->
      List.fold_left ( + ) 0 items + List.length items - 1

(* Scroll offset revealing the active tab (the original
   scrollbox reveal effect), shared by render and hit-testing. *)
let vertical_scroll_top ~width ~height state =
  let view = max 1 (height - vertical_head_rows width) in
  let total = vertical_content_rows width state in
  if total <= view then 0
  else
    let rec find row = function
      | [] -> None
      | tab :: rest ->
          let rows = vertical_item_rows width tab in
          if tab.session_id = state.active then Some (row, rows)
          else find (row + rows + 1) rest
    in
    match find 0 state.tabs with
    | None -> 0
    | Some (row, rows) ->
        let scroll = max 0 (row + rows - view) in
        min scroll (total - view)

(* component/session-tabs.tsx compact tooltip geometry: shown
   right of the rail while a compact tab is hovered (not while
   dragging or with the context menu open), width
   min(54, terminal - rail), 4 rows (half row, title, detail,
   half row), top clamped to hoverY - 1 within the frame.
   Title Locale.truncateWidth, detail Locale.takeWidth, both
   at tooltipWidth - 2 (paddingX 1). *)
let compact_tab_tooltip ~terminal_width ~terminal_height ~rail_width
    ~hover_y tab =
  let tooltip_width = min 54 (terminal_width - rail_width) in
  if tooltip_width <= 2 || terminal_height < 4 then None
  else
    let top = max 0 (min (hover_y - 1) (terminal_height - 4)) in
    Some
      ( rail_width,
        top,
        tooltip_width,
        Tui_util.truncate_width (tab_title tab) (tooltip_width - 2),
        Tui_util.take_width tab.detail (tooltip_width - 2) )

let render_tabs ?color ?hovered ?dragging ?(frame = 0)
    ?(animations = true) ?(numbers = false) ?(marquee_offset = 0)
    ?marquee_leading ?(add_hovered = false) ?(search_hovered = false)
    ?(width = sidebar_width) ~height state =
  let width = max 1 width and height = max 1 height in
  let theme = state.theme in
  let bg = theme.background_raised_base in
  let enabled = Option.value color ~default:state.color_enabled in
  let compact = width < tabs_compact_breakpoint in
  (* VerticalSessionTabs numberWidth counts the stored tabs
     only; the promoted new-session slot is not an item *)
  let number_width =
    max 2
      (String.length
         (string_of_int
            (List.length (List.filter (fun tab -> not tab.draft) state.tabs))))
  in
  let highlighted tab =
    tab.session_id = state.active
    || hovered = Some tab.session_id
    || dragging = Some tab.session_id
  in
  let indicator_color tab selected =
    if tab.attention <> None then
      Tui_theme.hue_get theme.hue.accent 200
    else if tab.busy then Tui_theme.hue_get theme.hue.interactive 200
    else
      match tab.unread with
      | Some Error_unread -> theme.text_feedback_error.base
      | Some Activity -> Tui_theme.hue_get theme.hue.accent 200
      | None -> if selected then theme.text_base else theme.text_muted
  in
  let line row_bg segments =
    let visible =
      List.fold_left (fun acc (text, _, _) -> acc + text_width text) 0
        segments
    in
    String.concat ""
      (List.map
         (fun (text, fg, bold) ->
           Tui_theme.style ~enabled ~fg ~bg:row_bg ~bold text)
         segments)
    ^ Tui_theme.style ~enabled ~bg:row_bg
        (String.make (max 0 (width - visible)) ' ')
  in
  let blank = line bg [ ("", theme.text_base, false) ] in
  (* session-tabs.tsx highlightColor / rail.rs highlight: the
     raised.high hover fill blended over the rail background by
     its own alpha; the compact half rows paint in it, not in
     the raw raised.high (whose alpha the SGR style drops) *)
  let highlight =
    Tui_theme.tint bg theme.background_raised_high
      (float_of_int theme.background_raised_high.a /. 255.)
  in
  let half_row ?(row_bg = bg) glyph =
    line row_bg
      [
        ( String.concat "" (List.init width (fun _ -> glyph)),
          highlight,
          false );
      ]
  in
  let item_lines index tab =
    let selected = tab.session_id = state.active in
    let is_hovered = hovered = Some tab.session_id in
    let tab_bg =
      if compact then
        if highlighted tab then theme.background_raised_high else bg
      else if selected then theme.background_action_primary.selected
      else if is_hovered || dragging = Some tab.session_id then
        theme.background_raised_high
      else bg
    in
    let fg =
      if selected || is_hovered then theme.text_base else theme.text_muted
    in
    if compact then
      let label =
        if numbers && not tab.draft then string_of_int (index + 1)
        else
          match tab_marker ~frame ~animations tab with
          | "" ->
              (* idleLabel: first grapheme of title.trimStart(),
                 "U" when nothing remains; a wide grapheme keeps
                 its full glyph (truncate 1 would drop it) *)
              (* title().trimStart() is JS whitespace (NBSP, U+3000,
                 U+FEFF, ...), not just ASCII blanks *)
              let title = Tui_util.trim_js (tab_title tab) in
              if title = "" then "U"
              else
                (match Tui_util.graphemes title with
                 | first :: _ -> first
                 | [] -> "U")
          | marker -> marker
      in
      let left = max 0 ((width - text_width label) / 2) in
      (* TabIndicator color: the selected compact tab reads
         text.base even while busy/unread *)
      let label_fg =
        if selected then theme.text_base
        else indicator_color tab selected
      in
      [
        line tab_bg
          [
            (String.make left ' ', fg, selected);
            (label, label_fg, selected);
          ];
      ]
    else
      let label =
        if numbers && not tab.draft then string_of_int (index + 1)
        else tab_marker ~frame ~animations tab
      in
      (* the promoted new-session slot is paddingLeft 1 + a
         width-2 "+", never the number column, however many
         tabs widen that column *)
      let prefix, prefix_width =
        if tab.draft then (" + ", 3)
        else
          ( String.make (max 0 (number_width - text_width label)) ' '
            ^ label ^ " ",
            number_width + 1 )
      in
      let resting_title_width = max 1 (width - prefix_width - 1) in
      let title_width =
        if is_hovered then max 1 (resting_title_width - 1)
        else resting_title_width
      in
      let title = tab_title tab in
      (* createMarquee: the scroll itself is not gated by
         config.animations -- only the leading fade's tween is
         (enabled: animations on the animatable). *)
      let scrolling = is_hovered in
      let leading =
        if is_hovered then
          Option.value marquee_leading
            ~default:(if marquee_offset > 0 then 1. else 0.)
        else 0.
      in
      let title_parts =
        tab_title_parts ~scrolling ~offset:marquee_offset title title_width
      in
      let visible_title =
        String.concat ""
          (List.map (fun (part : Tui_util.marquee_part) -> part.value)
             title_parts)
      in
      (* pulseBackground: the tab background over the rail
         background; title/detail fade toward it, and the detail
         base is text.muted tinted 0.35 toward it
         (detailColor), not plain muted *)
      let pulse_background =
        Tui_theme.tint bg tab_bg (float_of_int tab_bg.a /. 255.)
      in
      let title_segments =
        if tab.draft then [ (visible_title, fg, selected) ]
        else
          faded_tab_segments ~fg ~background:pulse_background
            ~bold:selected
            ~fades:
              (marquee_overflows title title_width
              && title_width > tab_fade_width)
            ~leading title_parts
      in
      let close_glyph = if tab.draft then "\u{00d7}" else "\u{2715}" in
      let title_row =
        let segments =
          (prefix, indicator_color tab selected, selected)
          :: title_segments
        in
        if is_hovered && width >= 4 then
          let used = prefix_width + text_width visible_title in
          line tab_bg
            (segments
            @ [
                ( String.make (max 0 (width - 2 - used)) ' ',
                  fg,
                  selected );
                (close_glyph, theme.text_muted, false);
              ])
        else line tab_bg segments
      in
      if tab.draft then [ title_row ]
      else
        let detail_color =
          Tui_theme.tint theme.text_muted pulse_background 0.35
        in
        let detail_parts =
          List.map
            (fun value -> { Tui_util.value; separator = false })
            (Tui_util.graphemes (truncate title_width tab.detail))
        in
        [
          title_row;
          line tab_bg
            ((String.make prefix_width ' ', detail_color, false)
             :: faded_tab_segments ~fg:detail_color
                  ~background:pulse_background ~bold:false
                  ~fades:
                    (marquee_overflows tab.detail title_width
                    && title_width > tab_fade_width)
                  ~leading:0. detail_parts);
        ]
  in
  let add_lines =
    (* add slot hover: raised.high background, text.base glyph
       and title (session-tabs.tsx addHovered) *)
    let add_bg = if add_hovered then theme.background_raised_high else bg in
    let add_fg = if add_hovered then theme.text_base else theme.text_muted in
    if List.exists (fun tab -> tab.draft) state.tabs then []
    else if compact then
      [
        line add_bg
          [
            (String.make (max 0 ((width - 1) / 2)) ' ', add_fg, false);
            ("+", add_fg, false);
          ];
      ]
    else
      [
        line add_bg
          [
            (" + ", add_fg, false);
            (new_session_tab_title, add_fg, false);
          ];
      ]
  in
  let groups =
    List.mapi item_lines state.tabs
    @ (if add_lines = [] then [] else [ add_lines ])
  in
  let content =
    List.concat
      (List.mapi
         (fun i group ->
           if i = 0 then group
           else
             let separator =
               if compact then
                 let below =
                   match List.nth_opt state.tabs i with
                   | Some tab -> highlighted tab
                   | None -> add_hovered
                 in
                 let above =
                   match List.nth_opt state.tabs (i - 1) with
                   | Some tab -> highlighted tab
                   | None -> false
                 in
                 (* rail.rs compact paint: a highlighted item
                    paints ▄ above and ▀ below itself, each
                    over a highlight background when the
                    neighbour on that side is highlighted too,
                    so the separator between two highlighted
                    neighbours is solid highlight (the lower
                    item's ▄, painted last), not a half row *)
                 if below && above then
                   half_row ~row_bg:highlight "\u{2584}"
                 else if below then half_row "\u{2584}"
                 else if above then half_row "\u{2580}"
                 else blank
               else blank
             in
             separator :: group)
         groups)
  in
  let scroll = vertical_scroll_top ~width ~height state in
  let head =
    if compact then
      (* session-tabs.tsx belowHighlighted: the tab at
         floor(scrollTop / stride), or the add slot past the
         last tab; the compact stride is 2 content rows *)
      let below_highlighted =
        match List.nth_opt state.tabs (scroll / 2) with
        | Some tab -> highlighted tab
        | None -> add_hovered
      in
      (* session-tabs-rail.tsx SessionTabsRailControls: the
         half row above the search control paints in the
         hover tint only while hovered (raised.base on
         raised.base, invisible, otherwise); the row below
         is ▀ while hovered, ▄ over a highlighted tab below,
         solid highlight when both hold *)
      let search_bg =
        if search_hovered then theme.background_raised_high else bg
      in
      [
        (if search_hovered then half_row "\u{2584}" else blank);
        line search_bg
          [
            ( String.make (max 0 ((width - 1) / 2)) ' ',
              theme.text_action_secondary.base,
              false );
            ("\u{2315}", theme.text_action_secondary.base, false);
          ];
        (if search_hovered && below_highlighted then
           half_row ~row_bg:highlight "\u{2580}"
         else if search_hovered then half_row "\u{2580}"
         else if below_highlighted then half_row "\u{2584}"
         else blank);
      ]
    else [ blank ]
  in
  let view = max 1 (height - List.length head) in
  let content =
    content
    |> List.filteri (fun i _ -> i >= scroll && i < scroll + view)
  in
  let all = head @ content in
  if List.length all > height then
    List.filteri (fun i _ -> i < height) all
  else
    all
    @ List.init (height - List.length all) (fun _ -> blank)

(* session-tabs-model.ts adaptiveSessionTabLayout, verbatim:
   min width 8, active 22, max 32; overflow markers
   "\u{2039}N " / " N\u{203a}" reserve digits+2; the visible
   window is sticky (previousStart) and only moves when the
   active tab crosses its edge; roomy widths share equally
   (remainder to the first tabs, capped at 32 each), under
   pressure only the active tab expands. The strip leaves room
   for the " + " add button unless the promoted new-session
   (draft) tab is present (component/session-tabs.tsx
   showPlus). One geometry for rendering and mouse hit-testing. *)
type horizontal_layout = {
  hl_start : int; (* first visible tab index *)
  hl_count : int; (* visible tab count *)
  hl_widths : int list; (* per visible tab *)
  hl_total : int; (* sum of hl_widths *)
  hl_before_width : int; (* left overflow marker columns *)
  hl_after : int; (* tabs hidden right *)
  hl_markers : int; (* both markers' columns *)
}

let session_tab_width = 22
let session_tab_max_width = 32
let session_tab_min_width = 8
let session_tab_overflow_width count =
  String.length (string_of_int count) + 2

let horizontal_layout ?(previous_start = 0) ~width state =
  let tabs = state.tabs in
  let total_tabs = List.length tabs in
  let has_draft = List.exists (fun tab -> tab.draft) tabs in
  let available = width - if has_draft then 0 else 3 in
  if total_tabs = 0 then
    {
      hl_start = 0;
      hl_count = 0;
      hl_widths = [];
      hl_total = 0;
      hl_before_width = 0;
      hl_after = 0;
      hl_markers = 0;
    }
  else
    let active_index =
      find_index (fun t -> t.session_id = state.active) tabs
    in
    let fit avail =
      min total_tabs
        (max 1
           (match active_index with
            | None -> max 0 avail / session_tab_min_width
            | Some _ ->
                1
                + int_of_float
                    (floor
                       (float_of_int (max 0 avail - session_tab_width)
                        /. float_of_int session_tab_min_width))))
    in
    let rec solve count start attempts =
      let bounded_start =
        min (max 0 start) (total_tabs - count)
      in
      let next_start =
        min
          (max 0
             (match active_index with
              | None -> bounded_start
              | Some active ->
                  if active < bounded_start then active
                  else if active >= bounded_start + count then
                    active - count + 1
                  else bounded_start))
          (total_tabs - count)
      in
      let markers =
        (if next_start > 0 then
           session_tab_overflow_width next_start
         else 0)
        + if next_start + count < total_tabs then
            session_tab_overflow_width
              (total_tabs - next_start - count)
          else 0
      in
      let next_count = fit (available - markers) in
      if next_count = count || attempts = 0 then (count, next_start)
      else solve next_count next_start (attempts - 1)
    in
    let count, start = solve (fit available) previous_start 3 in
    let visible =
      List.filteri (fun i _ -> i >= start && i < start + count) tabs
    in
    let before = start in
    let after = total_tabs - start - count in
    let before_width =
      if before > 0 then session_tab_overflow_width before else 0
    in
    let markers =
      before_width
      + if after > 0 then session_tab_overflow_width after else 0
    in
    let content_width = max 1 (available - markers) in
    let roomy = content_width >= session_tab_width * count in
    let total =
      if roomy then
        min content_width (session_tab_max_width * count)
      else content_width
    in
    let widths =
      if roomy || active_index = None then
        let cell = total / count in
        let remainder = total - (cell * count) in
        List.mapi
          (fun index _ -> cell + if index < remainder then 1 else 0)
          visible
      else
        let inactive_width =
          if count = 1 then 0
          else
            min session_tab_width
              (max session_tab_min_width
                 ((total - min session_tab_width total) / (count - 1)))
        in
        let active_width =
          if count = 1 then total
          else total - (inactive_width * (count - 1))
        in
        List.map
          (fun tab ->
            if tab.session_id = state.active then active_width
            else inactive_width)
          visible
    in
    {
      hl_start = start;
      hl_count = count;
      hl_widths = widths;
      hl_total = total;
      hl_before_width = before_width;
      hl_after = after;
      hl_markers = markers;
    }

(* component/session-tabs.tsx MouseCloseHold / holdCloseCell /
   heldSessionTabLayout: closing a horizontal tab from its close
   glyph holds the strip layout for MOUSE_CLOSE_HOLD_MS (5s, the
   caller's timer) so the neighbour that slides under the pointer
   keeps its close glyph at the same column and repeated clicks
   close successive tabs without chasing the strip. The held
   layout only survives while the item list is unchanged or is
   exactly the held list minus the closed tab; the target (next
   tab, else previous) joins the visible window when it was
   hidden, widened/narrowed so its close glyph lands on the
   clicked column. Any other membership change, a press on a
   tab/add slot, leaving the strip, a terminal resize or the
   timer releases it (the caller owns those). *)
type mouse_close_hold = {
  hold_items : string list; (* every tab id at close time *)
  hold_ids : string list; (* visible tab ids at close time *)
  hold_widths : int list; (* their cell widths, parallel *)
  hold_closed : string;
  hold_target : string;
  hold_x : int; (* clicked column, strip-relative *)
}

let held_tab_layout hold tabs =
  let ids = List.map (fun tab -> tab.session_id) tabs in
  let expected =
    List.filter (fun id -> id <> hold.hold_closed) hold.hold_items
  in
  let unchanged = ids = hold.hold_items in
  let removed = ids = expected in
  if not (unchanged || removed) then None
  else
    let visible_ids =
      List.filter (fun id -> List.mem id ids) hold.hold_ids
    in
    let visible_ids =
      if removed && not (List.mem hold.hold_target visible_ids) then
        List.sort
          (fun a b ->
            compare
              (Option.value (find_index (fun id -> id = a) ids)
                 ~default:max_int)
              (Option.value (find_index (fun id -> id = b) ids)
                 ~default:max_int))
          (hold.hold_target :: visible_ids)
      else visible_ids
    in
    let positions =
      List.map (fun id -> find_index (fun other -> other = id) ids)
        visible_ids
    in
    match positions with
    | [] -> None
    | Some start :: _ ->
        if
          List.exists
            (fun (index, position) -> position <> Some (start + index))
            (List.mapi (fun index position -> (index, position)) positions)
        then None
        else
          let widths =
            List.map
              (fun id ->
                match find_index (fun other -> other = id) hold.hold_ids with
                | Some index ->
                    Option.value (List.nth_opt hold.hold_widths index)
                      ~default:1
                | None -> 1)
              visible_ids
          in
          let widths =
            if not removed then Some widths
            else
              match
                find_index (fun id -> id = hold.hold_target) visible_ids
              with
              | None -> None
              | Some index ->
                  let leading =
                    if start > 0 then session_tab_overflow_width start
                    else 0
                  in
                  let preceding =
                    List.fold_left ( + ) 0
                      (List.filteri (fun i _ -> i < index) widths)
                  in
                  (* the close glyph sits one cell in from the
                     right edge: x = tab start + width - 2 *)
                  let width = hold.hold_x - leading - preceding + 2 in
                  if width < 1 then None
                  else
                    Some
                      (List.mapi
                         (fun i old -> if i = index then width else old)
                         widths)
          in
          (match widths with
           | None -> None
           | Some widths ->
               let count = List.length visible_ids in
               let after = List.length tabs - start - count in
               let before_width =
                 if start > 0 then session_tab_overflow_width start else 0
               in
               Some
                 {
                   hl_start = start;
                   hl_count = count;
                   hl_widths = widths;
                   hl_total = List.fold_left ( + ) 0 widths;
                   hl_before_width = before_width;
                   hl_after = after;
                   hl_markers =
                     before_width
                     + if after > 0 then session_tab_overflow_width after
                       else 0;
                 })
    | None :: _ -> None

(* The layout the strip paints and hit-tests against: the held
   layout while it still describes the tabs, else adaptive. *)
let horizontal_layout_held ?hold ?previous_start ~width state =
  match hold with
  | Some hold -> (
      match held_tab_layout hold state.tabs with
      | Some layout -> layout
      | None -> horizontal_layout ?previous_start ~width state)
  | None -> horizontal_layout ?previous_start ~width state

(* holdCloseCell: snapshot the visible window before [session_id]
   closes; no neighbour (a lone tab) or a tab outside the visible
   window holds nothing. A second close snapshots the held layout
   it is closing from, so the hold chains. *)
let make_mouse_close_hold ?hold ?previous_start ~width state session_id x =
  let layout = horizontal_layout_held ?hold ?previous_start ~width state in
  let visible =
    List.filteri
      (fun i _ -> i >= layout.hl_start && i < layout.hl_start + layout.hl_count)
      state.tabs
  in
  match
    ( find_index (fun tab -> tab.session_id = session_id) visible,
      find_index (fun tab -> tab.session_id = session_id) state.tabs )
  with
  | Some _, Some item_index -> (
      let target =
        match List.nth_opt state.tabs (item_index + 1) with
        | Some _ as next -> next
        | None ->
            if item_index = 0 then None
            else List.nth_opt state.tabs (item_index - 1)
      in
      match target with
      | None -> None
      | Some target ->
          Some
            {
              hold_items =
                List.map (fun tab -> tab.session_id) state.tabs;
              hold_ids = List.map (fun tab -> tab.session_id) visible;
              hold_widths = layout.hl_widths;
              hold_closed = session_id;
              hold_target = target.session_id;
              hold_x = x;
            })
  | _ -> None

(* Tab under strip column [x]: (absolute index, tab, close-x
   column). The close glyph renders at cell end - 2 on hover. *)
let tab_at_horizontal ?hold ?previous_start ~width state x =
  let layout = horizontal_layout_held ?hold ?previous_start ~width state in
  let rec go slot edge = function
    | [] -> None
    | cell_width :: rest ->
        if x < edge + cell_width then
          let index = layout.hl_start + slot in
          match List.nth_opt state.tabs index with
          | None -> None
          | Some tab -> Some (index, tab, edge + cell_width - 2)
        else go (slot + 1) (edge + cell_width) rest
  in
  if x < layout.hl_before_width then None
  else go 0 layout.hl_before_width layout.hl_widths

(* component/session-tabs.tsx slotAt: drag target index for a
   pointer column; columns past the last visible cell (overflow
   marker, add button) still target the last visible slot. *)
let drag_target_horizontal ?hold ?previous_start ~width state x =
  let layout = horizontal_layout_held ?hold ?previous_start ~width state in
  (* session-tabs.tsx drag(): the target clamps to the last
     stored tab, never the promoted new-session slot *)
  let last_real =
    let rec go index = function
      | [] -> None
      | tab :: rest ->
          if tab.draft then go (index + 1) rest
          else
            (match go (index + 1) rest with
             | Some _ as later -> later
             | None -> Some index)
    in
    go 0 state.tabs
  in
  match last_real with
  | None -> None
  | Some last_real ->
      if layout.hl_count = 0 then None
      else
        let rec go slot edge = function
          | [] -> layout.hl_start + layout.hl_count - 1
          | cell_width :: rest ->
              if x < edge + cell_width then layout.hl_start + slot
              else go (slot + 1) (edge + cell_width) rest
        in
        Some (min last_real (go 0 layout.hl_before_width layout.hl_widths))

(* Tab under vertical-rail row [y], sharing render_tabs
   geometry: head rows (compact 3, else 1), then per tab
   1 compact/draft / 2 rows with a blank separator between
   items, scrolled to reveal the active tab. The add slot row
   and separators hit nothing. *)
let tab_at_vertical ?(height = max_int) ~width state y =
  let head = vertical_head_rows width in
  let scroll =
    if height = max_int then 0
    else vertical_scroll_top ~width ~height state
  in
  let rel = y - head + scroll in
  if y < head || rel < 0 then None
  else
    let rec go index row = function
      | [] -> None
      | tab :: rest ->
          let rows = vertical_item_rows width tab in
          if rel >= row && rel < row + rows then Some (index, tab)
          else go (index + 1) (row + rows + 1) rest
    in
    go 0 0 state.tabs

(* Vertical drag target: floor((y - head + scroll) / stride)
   clamped to the tab range (component/session-tabs.tsx drag),
   so separator rows target their own tab group instead of
   jumping to the last tab. *)
let drag_target_vertical ?(height = max_int) ~width state y =
  (* session-tabs.tsx drag(): clamped to the last stored tab;
     the promoted new-session slot below them is not a target *)
  let last_real =
    List.fold_left
      (fun acc (index, tab) -> if tab.draft then acc else Some index)
      None
      (List.mapi (fun index tab -> (index, tab)) state.tabs)
  in
  match last_real with
  | None -> None
  | Some last_real ->
      let head = vertical_head_rows width in
      let scroll =
        if height = max_int then 0
        else vertical_scroll_top ~width ~height state
      in
      let stride = if width < tabs_compact_breakpoint then 2 else 3 in
      let target = (y - head + scroll) / stride in
      Some (max 0 (min last_real target))

(* The add slot row in the vertical rail, if any: row index of
   "+ New session" (compact: centered "+"). *)
let add_at_vertical ?(height = max_int) ~width state y =
  if List.exists (fun tab -> tab.draft) state.tabs then false
  else
    let head = vertical_head_rows width in
    let scroll =
      if height = max_int then 0
      else vertical_scroll_top ~width ~height state
    in
    let content = vertical_content_rows width state in
    y - head + scroll = content - 1 && y >= head

(* The compact rail search control row (session-tabs-rail.tsx
   \u{2315}: session.list). *)
let search_at_vertical ~width y =
  width < tabs_compact_breakpoint && y = 1

(* The " + " add button after the last visible cell (and after
   the right overflow marker): session-tabs.tsx showPlus renders
   it only when no promoted new-session (draft) tab is present,
   onMouseUp calls tabs.add (navigate home / new session). *)
let add_at_horizontal ?hold ?previous_start ~width state x =
  let layout = horizontal_layout_held ?hold ?previous_start ~width state in
  let has_draft = List.exists (fun tab -> tab.draft) state.tabs in
  if has_draft then false
  else
    let start = layout.hl_markers + layout.hl_total in
    x >= start && x < start + 3

let render_tabs_horizontal ?color ?hovered ?dragging ?hold ?previous_start
    ?(frame = 0) ?(animations = true) ?(numbers = false)
    ?(marquee_offset = 0) ?marquee_leading ?(add_hovered = false)
    ~width state =
  let width = max 1 width in
  let theme = state.theme in
  let enabled = Option.value color ~default:state.color_enabled in
  let tabs = state.tabs in
  let layout = horizontal_layout_held ?hold ?previous_start ~width state in
  let start = layout.hl_start in
  let visible =
    tabs
    |> List.filteri (fun i _ -> i >= start && i < start + layout.hl_count)
  in
  let before = start in
  let after = layout.hl_after in
  let number_width =
    max 2 (String.length (string_of_int (List.length tabs)))
  in
  let cell index tab cell_width =
    let selected = tab.session_id = state.active in
    let is_hovered = hovered = Some tab.session_id in
    let is_dragged = dragging = Some tab.session_id in
    (* session-tabs.tsx background: selected raised, hovered or
       dragging action hovered, else base *)
    let bg =
      if selected || is_dragged then theme.background_raised_base
      else if is_hovered then theme.background_action_primary.hovered
      else theme.background_base
    in
    let fg =
      if selected || is_hovered then theme.text_base else theme.text_muted
    in
    let label =
      if numbers && not tab.draft then
        string_of_int (start + index + 1)
      else
        let marker = tab_marker ~frame ~animations tab in
        if marker = "" && not tab.draft then "" else marker
    in
    let prefix =
      String.make (max 0 (number_width - text_width label)) ' '
      ^ label ^ " "
    in
    let resting_title_width =
      max 1 (cell_width - 1 - number_width)
    in
    let title_width =
      if is_hovered then max 1 (resting_title_width - 2)
      else resting_title_width
    in
    let title = tab_title tab in
    (* createMarquee: animations gates only the leading tween *)
    let scrolling = is_hovered in
    let leading =
      if is_hovered then
        Option.value marquee_leading
          ~default:(if marquee_offset > 0 then 1. else 0.)
      else 0.
    in
    let title_parts =
      tab_title_parts ~scrolling ~offset:marquee_offset title title_width
    in
    let visible_title =
      String.concat ""
        (List.map (fun (part : Tui_util.marquee_part) -> part.value)
           title_parts)
    in
    let indicator_fg =
      if tab.attention <> None then
        Tui_theme.hue_get theme.hue.accent 200
      else if tab.busy then Tui_theme.hue_get theme.hue.interactive 200
      else
        match tab.unread with
        | Some Error_unread -> theme.text_feedback_error.base
        | Some Activity -> Tui_theme.hue_get theme.hue.accent 200
        | None -> fg
    in
    let bold = selected || is_dragged in
    (* characterColor: an overflowing title fades toward the
       cell background over its last cells (fadeTitleColor) *)
    let segments =
      (prefix, indicator_fg, bold)
      :: faded_tab_segments ~fg ~background:bg ~bold
           ~fades:
             (marquee_overflows title title_width
             && title_width > tab_fade_width)
           ~leading title_parts
    in
    let used = number_width + 1 + text_width visible_title in
    let segments =
      if is_hovered && cell_width >= 4 then
        segments
        @ [
            (String.make (max 0 (cell_width - 2 - used)) ' ', fg, bold);
            ("\u{2715}", theme.text_muted, false);
            (" ", fg, bold);
          ]
      else
        segments
        @ [ (String.make (max 0 (cell_width - used)) ' ', fg, bold) ]
    in
    String.concat ""
      (List.map
         (fun (text, seg_fg, seg_bold) ->
           Tui_theme.style ~enabled ~fg:seg_fg ~bg ~bold:seg_bold text)
         segments)
  in
  let marker_text text =
    Tui_theme.style ~enabled ~fg:theme.text_muted
      ~bg:theme.background_base text
  in
  let before_text =
    if before > 0 then
      marker_text ("\u{2039}" ^ string_of_int before ^ " ")
    else ""
  in
  let after_text =
    if after > 0 then
      marker_text (" " ^ string_of_int after ^ "\u{203a}")
    else ""
  in
  let cells =
    List.mapi
      (fun index tab ->
        cell index tab
          (Option.value (List.nth_opt layout.hl_widths index)
             ~default:session_tab_min_width))
      visible
  in
  (* the home draft tab is the add affordance; no extra + button *)
  let has_draft = List.exists (fun tab -> tab.draft) tabs in
  let add =
    if has_draft then ""
    else if add_hovered then
      (* session-tabs.tsx plus hover: text.base on
         background.action.primary.hovered *)
      Tui_theme.style ~enabled ~fg:theme.text_base
        ~bg:theme.background_action_primary.hovered " + "
    else
      Tui_theme.style ~enabled ~fg:theme.text_muted
        ~bg:theme.background_base " + "
  in
  let line = before_text ^ String.concat "" cells ^ after_text ^ add in
  let used =
    layout.hl_markers + layout.hl_total + if has_draft then 0 else 3
  in
  let pad = max 0 (width - used) in
  truncate width
    (line
    ^ Tui_theme.style ~enabled ~bg:theme.background_base
        (String.make pad ' '))

(* The hover marquee only moves when the hovered title actually
   overflows its cell (render_tabs_horizontal: indicator column
   numberWidth+1, hover close glyph 2; vertical rail: title
   width resting-1). A fitting title is static: treating every
   hover as animation kept the wiring loop force-drawing the
   full frame every 80ms for as long as the pointer rested on
   the strip. *)
let hover_marquee_active ?hold ?previous_start ~width state hovered =
  match hovered with
  | None -> false
  | Some session_id -> (
      match
        List.find_opt (fun tab -> tab.session_id = session_id) state.tabs
      with
      | None -> false
      | Some tab ->
          let layout =
            horizontal_layout_held ?hold ?previous_start ~width state
          in
          let index =
            find_index (fun t -> t.session_id = session_id) state.tabs
          in
          let cell_width =
            match index with
            | Some index
              when index >= layout.hl_start
                   && index < layout.hl_start + layout.hl_count ->
                Option.value
                  (List.nth_opt layout.hl_widths
                     (index - layout.hl_start))
                  ~default:session_tab_min_width
            | _ -> session_tab_min_width
          in
          let number_width =
            max 2
              (String.length
                 (string_of_int (List.length state.tabs)))
          in
          let title_width =
            max 1 (cell_width - 1 - number_width - 2)
          in
          marquee_overflows (tab_title tab) title_width)

let hover_marquee_active_vertical ~width state hovered =
  if width < tabs_compact_breakpoint then false
  else
    match hovered with
    | None -> false
    | Some session_id -> (
        match
          List.find_opt
            (fun tab -> tab.session_id = session_id)
            state.tabs
        with
        | None -> false
        | Some tab ->
            let number_width =
              max 2
                (String.length
                   (string_of_int
                      (List.length
                         (List.filter (fun tab -> not tab.draft) state.tabs))))
            in
            let title_width =
              max 1 (width - (number_width + 1) - 1 - 1)
            in
            marquee_overflows (tab_title tab) title_width)

(* Sidebar visibility: <leader>b toggles; escape/ctrl+c close the
   overlay form when the content column is at most 120 wide. *)
let step_sidebar ~total_width ~tabs_width sidebar = function
  | Leader_b ->
      let visible = not sidebar.visible in
      { sidebar with visible; open_ = visible }
  | Escape | Ctrl_c ->
      if sidebar.open_ && total_width - tabs_width <= 120 then
        { sidebar with visible = false; open_ = false }
      else sidebar
  | _ -> sidebar

(* --- composer (routes/session/composer) --- *)

type composer_tab_id = Subagents | Shell | Jobs | Terminals

(* jobs-tab.tsx: a list of scripts alone keeps the Scripts name;
   one with an image or a video is Jobs (mixed set by the app). *)
let composer_tab_label ?(mixed = false) = function
  | Subagents -> (I18n.tr "Subagents")
  | Shell -> (I18n.tr "Shell")
  | Jobs -> if mixed then (I18n.tr "Jobs") else (I18n.tr "Scripts")
  | Terminals -> (I18n.tr "Terminals")

let composer_tab_order = [ Subagents; Shell; Jobs; Terminals ]

(* tabs.ts busyTab (2.6.6): subagents, then scripts/media jobs,
   then shell, else subagents *)
let busy_tab ~scripts ~images ~videos ~subagents ~shells =
  if subagents > 0 then Subagents
  else if scripts > 0 || images > 0 || videos > 0 then Jobs
  else if shells > 0 then Shell
  else Subagents

type composer = {
  open_ : bool;
  registered : composer_tab_id list;
  active_tab : composer_tab_id;
  (* tabs.ts defaultTab: the tab requested when the picker
     opened (openingTab / the footer pill's tab / a child's
     "subagents"). pick() falls back to it -- not always to the
     first tab -- when the active tab unregisters (the jobs tab
     leaving as its last job ends) or when it registers late
     and the user has not chosen a tab yet. *)
  default_tab : composer_tab_id option;
  chosen : bool;
  entries : (composer_tab_id * string list) list;
  entry_ids : (composer_tab_id * string list) list;
  (* right-edge row suffixes by tab, parallel to [entries]: the
     subagents status (cost / Running) and the jobs progress +
     elapsed sit at the row's right edge in the tab components
     (flexGrow title box, then the status text), they are not
     appended after the title *)
  entry_suffixes : (composer_tab_id * string list) list;
  selected : int;
  (* each tab component owns its selection/scroll store, kept
     while switching tabs inside one composer opening *)
  saved_selected : (composer_tab_id * (int * int)) list;
  (* scrollbox maxHeight 5 in every tab component: first visible
     entry index *)
  scroll : int;
  jobs_mixed : bool;
  (* subagents-tab.tsx: the active/inactive filter lives in TUI
     memory (initial active), only ctrl+a changes it, and it
     survives the session route remounting on navigation.
     [subagent_all] is the unfiltered family
     (id, label, status suffix, active);
     the Subagents entries/entry_ids are its filtered view. *)
  subagents_active : bool;
  subagent_all : (string * string * string * bool) list;
  (* entry id of the current session, painted with the selected
     (not focused) background in subagents/terminals tabs *)
  current_entry_id : string option;
  (* visible terminal id, painted with the selected background
     in the terminals tab (terminals-tab.tsx current) *)
  current_terminal_id : string option;
  (* resolved keybind shortcuts for the footer hints, by command
     id; missing ids fall back to the keybind.ts defaults *)
  hint_shortcuts : (string * string) list;
  theme : Tui_theme.t;
  color_enabled : bool;
}

(* Rebuild the Subagents entries/entry_ids from [subagent_all]
   under the current filter (subagents-tab.tsx entries memo:
   filter.active === (status running || owned jobs)). *)
let apply_subagent_filter composer =
  let visible =
    List.filter
      (fun (_, _, _, active) -> composer.subagents_active = active)
      composer.subagent_all
  in
  let replace tab values assoc =
    (tab, values) :: List.filter (fun (t, _) -> t <> tab) assoc
  in
  {
    composer with
    entries =
      replace Subagents
        (List.map (fun (_, label, _, _) -> label) visible)
        composer.entries;
    entry_ids =
      replace Subagents
        (List.map (fun (id, _, _, _) -> id) visible)
        composer.entry_ids;
    entry_suffixes =
      replace Subagents
        (List.map (fun (_, _, suffix, _) -> suffix) visible)
        composer.entry_suffixes;
  }

let create_composer ?(open_ = false) ?(registered = [ Subagents; Shell ])
    ?default_tab ?(entries = []) ?(entry_ids = [])
    ?(entry_suffixes = []) ?(subagents_active = true)
    ?(subagent_all = []) ?current_entry_id ?current_terminal_id
    ?(hint_shortcuts = [])
    ?(theme = Tui_theme.default) ?(color_enabled = true) () =
  let registered =
    List.filter (fun id -> List.mem id registered) composer_tab_order
  in
  let active_tab =
    match default_tab with
    | Some id when List.mem id registered -> id
    | _ -> (
        match registered with [] -> Subagents | first :: _ -> first)
  in
  let composer =
    {
      open_;
      registered;
      active_tab;
      default_tab;
      chosen = false;
      jobs_mixed = false;
      entries;
      entry_ids;
      entry_suffixes;
      selected = 0;
      saved_selected = [];
      scroll = 0;
      subagents_active;
      subagent_all;
      current_entry_id;
      current_terminal_id;
      hint_shortcuts;
      theme;
      color_enabled;
    }
  in
  if subagent_all = [] then composer else apply_subagent_filter composer

let composer_entries composer =
  Option.value (List.assoc_opt composer.active_tab composer.entries)
    ~default:[]

(* subagents-tab/shell-tab carry an empty fallback row;
   jobs-tab's scrollbox has none (the tab unregisters with
   the last job) and terminals-tab always ends in the
   + New terminal row, so neither invents an empty label *)
let composer_empty_text composer =
  match composer.active_tab with
  | Subagents ->
      if composer.subagents_active then " No active subagents"
      else " No inactive subagents"
  | Shell -> " No shell commands"
  | Jobs -> ""
  | Terminals -> ""

(* Per-tab footer hints (label, shortcut) from the tab components:
   subagents-tab hints (interrupt only while the selected entry
   runs or owns jobs -- under the active filter every entry does,
   under inactive none does; show inactive/active on ctrl+a),
   shell-tab output/kill, jobs-tab cancel. Shortcuts resolve
   through the keybinds, "" when unbound. *)
let composer_hints composer =
  let shortcut id default =
    Option.value (List.assoc_opt id composer.hint_shortcuts) ~default
  in
  let has_entries = composer_entries composer <> [] in
  match composer.active_tab with
  | Subagents ->
      (if has_entries && composer.subagents_active then
         [ ("interrupt", shortcut "composer.subagent.interrupt" "ctrl+d") ]
       else [])
      @ [
          ( (if composer.subagents_active then "show inactive"
             else "show active"),
            "ctrl+a" );
        ]
  | Shell ->
      if has_entries then
        [
          ("output", shortcut "composer.shell.select" "return");
          ("kill", shortcut "composer.shell.kill" "ctrl+d");
        ]
      else []
  | Jobs ->
      if has_entries then
        [ ("cancel", shortcut "composer.script.cancel" "ctrl+d") ]
      else []
  | Terminals -> []

type composer_key =
  | Left
  | Right
  | Up
  | Down
  | Return
  | Ctrl_d
  | Ctrl_a
  | Composer_escape
  | Composer_ctrl_c
  | Other_composer_key

type composer_action =
  | Composer_continue
  | Close_composer
  | Select_entry of composer_tab_id * int
  | Interrupt_entry of composer_tab_id * int

(* The tab components clamp the selection when their list shrinks
   (createEffect selected >= length). The scrollbox offset is
   independent state: clamping only bounds it to the list, it
   never drags the window back to the selection (a wheel scroll
   away from the selected row stays, dialog-select style). *)
let composer_clamp composer =
  let count = List.length (composer_entries composer) in
  (* terminals-tab.tsx selection may be undefined (-1): no row is
     preselected when no terminal is visible *)
  let selected =
    if composer.selected < 0 then -1
    else min composer.selected (max 0 (count - 1))
  in
  let scroll = min (max 0 composer.scroll) (max 0 (count - 5)) in
  { composer with selected; scroll }

(* Keyboard movement scrolls per tab component: subagents
   moveTo centers, shell/jobs center only when the selection
   leaves the viewport, terminals has no scroll effect at all
   (its selection can walk off the 5-row window). *)
let composer_move composer selected =
  let count = List.length (composer_entries composer) in
  let scroll =
    if composer.active_tab = Terminals then
      min (max 0 composer.scroll) (max 0 (count - 5))
    else if composer.active_tab = Subagents then
      min (max 0 (count - 5)) (max 0 (selected - 2))
    else if selected < composer.scroll || selected >= composer.scroll + 5
    then min (max 0 (count - 5)) (max 0 (selected - 2))
    else composer.scroll
  in
  { composer with selected; scroll }

let step_composer composer key =
  if not composer.open_ then (composer, Composer_continue)
  else
    let composer = composer_clamp composer in
    let switch direction =
      let list = composer.registered in
      if List.length list <= 1 then composer
      else
        (* composer/index.tsx switchTab: findIndex of a stale
           active tab (unregistered, pick not yet run) is -1, so
           left lands on the second-to-last tab and right on the
           first -- not a step from index 0 *)
        let index =
          Option.value
            (find_index (fun id -> id = composer.active_tab) list)
            ~default:(-1)
        in
        let next =
          List.nth list
            (((index + direction) mod List.length list
              + List.length list)
             mod List.length list)
        in
        let saved_selected =
          (composer.active_tab, (composer.selected, composer.scroll))
          :: List.filter
               (fun (tab, _) -> tab <> composer.active_tab)
               composer.saved_selected
        in
        let selected, scroll =
          Option.value (List.assoc_opt next saved_selected) ~default:(0, 0)
        in
        {
          composer with
          active_tab = next;
          chosen = true;
          selected;
          scroll;
          saved_selected;
        }
    in
    match key with
    | Left -> (switch (-1), Composer_continue)
    | Right -> (switch 1, Composer_continue)
    | Composer_escape | Composer_ctrl_c ->
        ({ composer with open_ = false }, Close_composer)
    | Ctrl_a ->
        (* subagents-tab.tsx composer.subagent.toggle-activity
           (bind ctrl+a): flip the filter, selection and scroll
           back to the top *)
        if composer.active_tab <> Subagents then
          (composer, Composer_continue)
        else
          ( apply_subagent_filter
              {
                composer with
                subagents_active = not composer.subagents_active;
                selected = 0;
                scroll = 0;
              },
            Composer_continue )
    | Up ->
        (* subagent/shell/script up at the top closes the composer;
           terminals up wraps through the "+ New terminal" row *)
        if composer.active_tab = Terminals then
          let count = List.length (composer_entries composer) in
          if count = 0 then (composer, Composer_continue)
          else
            (* up from no selection lands on "+ New terminal" *)
            ( composer_move composer
                (if composer.selected < 0 then count - 1
                 else (composer.selected + count - 1) mod count),
              Composer_continue )
        else if composer.selected = 0 then
          ({ composer with open_ = false }, Close_composer)
        else
          (composer_move composer (composer.selected - 1), Composer_continue)
    | Down ->
        (* down wraps modulo the list length; empty is a no-op *)
        let count = List.length (composer_entries composer) in
        if count = 0 then (composer, Composer_continue)
        else
          ( composer_move composer
              (if composer.selected < 0 then 0
               else (composer.selected + 1) mod count),
            Composer_continue )
    | Return ->
        if composer_entries composer = [] || composer.selected < 0 then
          (composer, Composer_continue)
        else
          (composer, Select_entry (composer.active_tab, composer.selected))
    | Ctrl_d ->
        if composer_entries composer = [] then (composer, Composer_continue)
        else
          ( composer,
            Interrupt_entry (composer.active_tab, composer.selected) )
    | Other_composer_key -> (composer, Composer_continue)

(* Composer box: SplitBorder left ┃, raised background, padding
   1/1/1/2; header labels gap 2 with esc right; entries; footer
   hints gap 2 plus "tabs ←/→" when more than one tab. *)
let render_composer ?color ~width composer =
  if not composer.open_ then []
  else
    let width = max 1 width in
    let theme = composer.theme in
    let bg = theme.background_raised_base in
    let enabled = Option.value color ~default:composer.color_enabled in
    let inner = max 0 (width - 1 - 1 - 2) in
    let line segments visible =
      Tui_theme.style ~enabled ~fg:theme.border_base ~bg "┃"
      ^ Tui_theme.style ~enabled ~bg " "
      ^ segments
      ^ Tui_theme.style ~enabled ~bg
          (String.make (max 0 (inner - text_width visible)) ' ')
      ^ Tui_theme.style ~enabled ~bg "  "
    in
    let plain fg bold visible =
      line
        (Tui_theme.style ~enabled ~fg ~bg ~bold
           (truncate inner visible))
        (truncate inner visible)
    in
    (* Header/footer pieces clipped to the inner width: the
       header row is space-between (labels left, esc right), so
       a narrow box clips the labels before the esc, and the
       footer hints hard-clip at the right edge; neither row
       may paint past the box width. *)
    let clip_pieces pieces =
      let rec go room = function
        | [] -> ("", "")
        | (text, fg, bold) :: rest ->
            if room <= 0 then ("", "")
            else
              let shown = truncate room text in
              let styled_rest, visible_rest =
                go (room - text_width shown) rest
              in
              ( Tui_theme.style ~enabled ~fg ~bg ~bold shown
                ^ styled_rest,
                shown ^ visible_rest )
      in
      go inner pieces
    in
    let header =
      let label_pieces =
        composer.registered
        |> List.mapi (fun i id ->
               let active = id = composer.active_tab in
               (if i = 0 then []
                else [ ("  ", theme.text_base, false) ])
               @ [
                   ( composer_tab_label ~mixed:composer.jobs_mixed id,
                     (if active then theme.text_base
                      else theme.text_muted),
                     active );
                 ])
        |> List.concat
      in
      let labels_width =
        List.fold_left
          (fun acc (text, _, _) -> acc + text_width text)
          0 label_pieces
      in
      (* esc keeps its right-edge cell: labels get what is left
         after the leading space, a one-cell gap and esc *)
      let labels_room = max 0 (inner - 1 - 1 - 3) in
      let gap =
        max 1 (inner - 1 - min labels_width labels_room - 3)
      in
      let rec clip_labels room = function
        | [] -> []
        | ((text, fg, bold) as piece) :: rest ->
            if room <= 0 then []
            else if text_width text <= room then
              piece :: clip_labels (room - text_width text) rest
            else [ (truncate room text, fg, bold) ]
      in
      let pieces =
        (" ", theme.text_base, false)
        :: clip_labels labels_room label_pieces
        @ [
            (String.make gap ' ', theme.text_base, false);
            ("esc", theme.text_muted, false);
          ]
      in
      let styled, visible = clip_pieces pieces in
      line styled visible
    in
    let composer = composer_clamp composer in
    let entries = composer_entries composer in
    let entry_ids =
      Option.value
        (List.assoc_opt composer.active_tab composer.entry_ids)
        ~default:[]
    in
    let entry_suffixes =
      Option.value
        (List.assoc_opt composer.active_tab composer.entry_suffixes)
        ~default:[]
    in
    let entry_lines =
      if entries = [] then
        let empty = composer_empty_text composer in
        if empty = "" then [] else [ plain theme.text_muted false empty ]
      else
        (* scrollbox maxHeight 5, scrollbar hidden; rows pad 1/1,
           so row text ends one cell before the row's right edge,
           the selected row takes the focused action colors and
           bold title, the current session's row the selected
           colors. The status/elapsed suffix sits at the right
           edge (subagents-tab status text after the flexGrow
           title box, no gap; jobs-tab progress/elapsed after a
           gap-1, secondary color, never bold) and the title
           gives way to it: jobs/terminals rows truncate with an
           ellipsis, subagents/shell rows hard-clip. A mixed jobs
           row's kind column is secondary too. *)
        let text_area = max 0 (inner - 2) in
        entries
        |> List.mapi (fun i entry -> (i, entry))
        |> List.filter (fun (i, _) ->
               i >= composer.scroll && i < composer.scroll + 5)
        |> List.map (fun (i, entry) ->
               let selected = i = composer.selected in
               let current_id =
                 if composer.active_tab = Terminals then
                   composer.current_terminal_id
                 else composer.current_entry_id
               in
               let current =
                 (not selected) && current_id <> None
                 && List.nth_opt entry_ids i = current_id
               in
               let row_bg =
                 if selected then theme.background_action_primary.focused
                 else if current then
                   (* subagents/terminals-tab.tsx: the current
                      row's selected background composites over
                      the composer box's raised background; the
                      builtin themes' selected is transparent, so
                      the raised band shows through (a bare
                      transparent segment would reset to the
                      terminal default instead) *)
                   let selected_bg =
                     theme.background_action_primary.selected
                   in
                   if Tui_theme.is_transparent selected_bg then bg
                   else selected_bg
                 else bg
               in
               let row_fg =
                 if selected then theme.text_action_primary.focused
                 else if current then theme.text_action_primary.selected
                 else theme.text_action_primary.base
               in
               let suffix =
                 Option.value (List.nth_opt entry_suffixes i) ~default:""
               in
               let suffix =
                 if text_width suffix > text_area then
                   truncate text_area suffix
                 else suffix
               in
               let gap =
                 if suffix = "" then 0
                 else if composer.active_tab = Jobs then 1
                 else 0
               in
               let room =
                 max 0 (text_area - text_width suffix - gap)
               in
               let title =
                 match composer.active_tab with
                 | Jobs | Terminals ->
                     Tui_util.truncate_width entry room
                 | Subagents | Shell -> truncate room entry
               in
               let fill =
                 max 0
                   (text_area - text_width title - text_width suffix)
               in
               let secondary_fg =
                 if selected then theme.text_action_primary.focused
                 else theme.text_muted
               in
               let title_styled =
                 if
                   composer.active_tab = Jobs && composer.jobs_mixed
                   && String.length title > 7
                 then
                   (* kind column: padEnd(6) plus the row gap *)
                   Tui_theme.style ~enabled ~fg:secondary_fg ~bg:row_bg
                     (String.sub title 0 6)
                   ^ Tui_theme.style ~enabled ~fg:row_fg ~bg:row_bg
                       ~bold:selected
                       (String.sub title 6 (String.length title - 6))
                 else
                   Tui_theme.style ~enabled ~fg:row_fg ~bg:row_bg
                     ~bold:selected title
               in
               line
                 (Tui_theme.style ~enabled ~bg:row_bg " "
                  ^ title_styled
                  ^ Tui_theme.style ~enabled ~bg:row_bg
                      (String.make fill ' ')
                  ^ Tui_theme.style ~enabled ~fg:secondary_fg
                      ~bg:row_bg suffix
                  ^ Tui_theme.style ~enabled ~bg:row_bg " ")
                 (String.make inner ' '))
    in
    let hints =
      composer_hints composer
      @ (if List.length composer.registered > 1 then
           [ ("tabs", "←/→") ]
         else [])
    in
    let footer =
      let pieces =
        (" ", theme.text_base, false)
        :: (hints
           |> List.mapi (fun i (label, shortcut) ->
                  (if i = 0 then []
                   else [ ("  ", theme.text_base, false) ])
                  @ [
                      (label, theme.text_base, true);
                      (" ", theme.text_base, false);
                      (shortcut, theme.text_muted, false);
                    ])
           |> List.concat)
      in
      let styled, visible = clip_pieces pieces in
      line styled visible
    in
    [ plain theme.text_base false ""; header; plain theme.text_base false "" ]
    @ entry_lines
    @ [ plain theme.text_base false ""; footer; plain theme.text_base false "" ]
