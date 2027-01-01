(* TUI shell mirroring opencode's TUI layout. See docs/TUI.md for the
   original-source evidence. Rendering is a pure function of state so it
   can be tested without a terminal; [run] is the raw-terminal loop. *)

type mode = Normal | Shell

type state = {
  session : Session.t;
  input : string;
  mode : mode;
  agent : string;
  model : string;
  provider : string;
  (* promptDisplay labels (component/prompt/index.tsx): catalog
     display names, empty falls back to the id *)
  model_label : string;
  provider_label : string;
  variant : string option;
  directory : string;
  placeholder_index : int;
  theme : Tui_theme.t;
  color_enabled : bool;
  (* config session.thinking: true = "show", default "hide" *)
  thinking_show : bool;
  (* config session.grouping: true = "auto", default auto *)
  session_grouping_auto : bool;
  (* config session.verbosity: low|medium|high, default low *)
  session_verbosity : string;
  (* config session.markdown: true = "source", default rendered *)
  session_markdown_source : bool;
  (* experimental.compaction_fold: finished compactions fold to
     one line (routes/session CompactionMessage) *)
  compaction_fold : bool;
  (* config session.tps: default true (AssistantFooter tok/s) *)
  tps_show : bool;
  (* config debug.turn_tokens: "off" (default) | "on" | "verbose"
     (routes/session TurnTokenUsage row) *)
  debug_turn_tokens : string;
  (* config animations: config.animations ?? true (spinner.tsx,
     prompt footer, session-tabs); the Settings row default is
     false upstream, but every consumer defaults true *)
  animations : bool;
  (* context/local.tsx agent color: config color override (hex)
     wins over categorical[400] by visible-agent index *)
  agent_color_override : string option;
  agent_index : int;
  (* visible agents (id, config color) in context/local.tsx
     visibleAgents order: transcript footer/border colors resolve
     per agent id against this list *)
  agent_colors : (string * string option) list;
  (* prompt metadata auto (permission mode autoaccept) *)
  auto : bool;
  (* model limit.context for footer context usage percent *)
  context_limit : int option;
  (* catalog projections keyed "provider/model": limit.context per
     model (contextUsage percent is vs the last assistant's model)
     and the cost-tier cache-support check *)
  context_limits : (string * int) list;
  cache_support_models : (string * bool) list;
  (* prompt metadata limitLabel (component/usage.tsx): what the
     workspace's limits leave for the selected model once it runs
     low, (text, danger); None while plenty or unlimited *)
  limit_label : (string * bool) option;
  (* config/index.tsx useNewDesigns: on unless turned off; the
     agent/shell highlight steps key off it *)
  new_designs : bool;
}

(* routes/home.tsx placeholders *)
(* a function, not a module-level list: the examples must
   re-translate on a live /cxu-lang switch (a frozen list kept
   the startup language's examples after switching back) *)
let normal_placeholders () =
  [ (I18n.tr "Fix a TODO in the codebase"); (I18n.tr "What is the tech stack of this project?"); (I18n.tr "Fix broken tests") ]

let shell_placeholders = [ "ls -la"; "git status"; "pwd" ]

(* component/prompt/index.tsx randomIndex: the placeholder is a
   fresh random pick at mount, on session change, and on entering
   shell mode -- never a deterministic +1 rotation, and a re-roll
   may land on the same example again *)
let random_placeholder_index () = Random.int 3

(* component/prompt/index.tsx placeholderText *)
let placeholder_text state =
  match state.mode with
  | Normal ->
      let examples = Array.of_list (normal_placeholders ()) in
      Printf.sprintf "%s… \"%s\"" (I18n.tr "Ask anything")
        examples.(state.placeholder_index mod Array.length examples)
  | Shell ->
      let examples = Array.of_list shell_placeholders in
      Printf.sprintf "%s… \"%s\"" (I18n.tr "Run a command")
        examples.(state.placeholder_index mod Array.length examples)

(* placeholderText truncation: width < 44 ? width - 5 :
   min(75, width - 4) - 5, Locale.takeWidth, trimEnd *)
let placeholder_visible ~terminal_width state =
  let width =
    if terminal_width < 44 then terminal_width - 5
    else min 75 (terminal_width - 4) - 5
  in
  let shown =
    Tui_util.take_width (placeholder_text state) (max 1 width)
  in
  (* .trimEnd() is JS whitespace, NBSP/U+3000/U+FEFF included *)
  Tui_input.trim_end_unicode shown

(* config/keybind.ts: leader ctrl+x, app.exit ctrl+c/ctrl+d/<leader>q,
   command.palette.show ctrl+p, agent.cycle shift+tab,
   input.submit return, input.newline shift+return/ctrl+j *)
let footer_hints () =
  "shift+tab " ^ I18n.tr "agents" ^ "  ctrl+p " ^ I18n.tr "commands"

let shell_footer_hints width =
  if width < 44 then "esc shell" else "esc " ^ I18n.tr "exit shell mode"

(* util/locale.ts titlecase: uppercase each word-boundary letter *)
let titlecase s =
  let buf = Buffer.create (String.length s) in
  let boundary = ref true in
  String.iter
    (fun c ->
      let word =
        (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
        || (c >= '0' && c <= '9') || c = '_'
      in
      Buffer.add_char buf
        (if !boundary && word then Char.uppercase_ascii c else c);
      boundary := not word)
    s;
  Buffer.contents buf

let agent_label state = titlecase state.agent

(* context/local.tsx agent color: agent.color override
   (RGBA.fromHex) wins; else the categorical colors at step 400
   (new designs) or 200, deduplicated by value, by visible-agent
   index (unknown agent -> colors()[0]). *)
let categorical_colors state =
  let step = if state.new_designs then 400 else 200 in
  List.fold_left
    (fun acc scale ->
      let color = Tui_theme.hue_get scale step in
      if List.mem color acc then acc else acc @ [ color ])
    [] state.theme.categorical

let agent_color state =
  let fallback () =
    match categorical_colors state with
    | [] -> state.theme.border_base
    | colors ->
        List.nth colors (state.agent_index mod List.length colors)
  in
  match state.agent_color_override with
  | Some hex -> (
      match Tui_theme.of_hex hex with
      | color -> color
      | exception Invalid_argument _ -> fallback ())
  | None -> fallback ()

(* component/prompt/index.tsx highlight, shell mode: the second
   categorical color at step 400 under new designs (the first
   when there is only one), else text.action.primary.selected *)
let shell_color state =
  if not state.new_designs then state.theme.text_action_primary.selected
  else
    match state.theme.categorical with
    | _ :: second :: _ -> Tui_theme.hue_get second 400
    | [ only ] -> Tui_theme.hue_get only 400
    | [] -> state.theme.text_action_primary.selected

let model_label state =
  if state.model_label <> "" then state.model_label else state.model

let provider_label state =
  if state.provider_label <> "" then state.provider_label
  else state.provider

(* component/prompt/metadata.tsx: agent · model provider · variant,
   labels are display names (Build · Big Pickle OpenCode).
   context/local.tsx parsed(): with no selection the model reads
   "No provider selected" and the provider "Connect a provider"
   (and variant.current() is undefined, so no variant segment);
   with no agent resolved the metadata row is blank. *)
let metadata_line state =
  match state.mode with
  | Shell -> "Shell"
  | Normal when state.agent = "" -> ""
  | Normal ->
      let agent =
        agent_label state ^ if state.auto then " auto" else ""
      in
      let base =
        if state.model = "" then
          Printf.sprintf "%s · No provider selected Connect a provider"
            agent
        else if state.provider = "" then
          Printf.sprintf "%s · %s" agent (model_label state)
        else
          Printf.sprintf "%s · %s %s" agent (model_label state)
            (provider_label state)
      in
      (* metadata.tsx: an empty variant is falsy -- a configured
         variant of "" (normalizeModelVariant keeps it) shows no
         separator, in the fit measure or the truncated suffix *)
      let base =
        match state.variant with
        | Some variant when state.model <> "" && variant <> "" ->
            base ^ " · " ^ variant
        | _ -> base
      in
      (* metadata.tsx: the limit sits after the variant with a
         gap plus marginLeft, two spaces in text form; it only
         renders inside the model box *)
      match state.limit_label with
      | Some (text, _) when state.model <> "" && text <> "" ->
          base ^ "  " ^ text
      | _ -> base

(* component/prompt/metadata.tsx promptMetadataLayout: under
   terminal width 44 the agent and provider drop; candidates
   shed auto first, then the provider; if none fits the row,
   the model truncates (min 9 cells, ellipsis) keeping agent,
   variant, then the usage-limit label (two spaces: row gap plus
   its marginLeft), kept in every candidate and in the truncated
   suffix. *)
type metadata_layout = {
  m_agent : string;
  m_auto : bool;
  m_model : string;
  m_provider : string;
  m_variant : string option;
  m_limit : (string * bool) option;
}

let metadata_layout_text layout =
  let parts =
    (if layout.m_agent <> "" then [ layout.m_agent ] else [])
    @ (if layout.m_auto then [ "auto" ] else [])
    @ (if layout.m_model <> "" then
         (if layout.m_agent <> "" then [ "\u{00b7}" ] else [])
         @ [ layout.m_model ]
       else [])
    @ (if layout.m_model <> "" && layout.m_provider <> "" then
         [ layout.m_provider ]
       else [])
    @ (match layout.m_variant with
       | Some variant when layout.m_model <> "" && variant <> "" ->
           [ "\u{00b7}"; variant ]
       | _ -> [])
    @ (match layout.m_limit with
       | Some (text, _) when layout.m_model <> "" && text <> "" ->
           [ " " ^ text ]
       | _ -> [])
  in
  String.concat " " parts

(* metadata.tsx text(): the fit measure counts provider/variant
   even with no model (the render gates them on the model box,
   the layout measure does not) *)
let metadata_measure_text layout =
  let parts =
    (if layout.m_agent <> "" then [ layout.m_agent ] else [])
    @ (if layout.m_auto then [ "auto" ] else [])
    @ (if layout.m_model <> "" then
         (if layout.m_agent <> "" then [ "\u{00b7}" ] else [])
         @ [ layout.m_model ]
       else [])
    @ (if layout.m_provider <> "" then [ layout.m_provider ] else [])
    @ (match layout.m_variant with
       | Some variant when variant <> "" -> [ "\u{00b7}"; variant ]
       | _ -> [])
    @ (match layout.m_limit with
       | Some (text, _) when text <> "" -> [ " " ^ text ]
       | _ -> [])
  in
  String.concat " " parts

let metadata_layout ~width ~terminal_width state =
  match state.mode with
  | Shell ->
      {
        m_agent = "Shell";
        m_auto = false;
        m_model = "";
        m_provider = "";
        m_variant = None;
        m_limit = None;
      }
  | Normal when state.agent = "" ->
      (* metadata.tsx Show gate: (shell || agent) && (agent ||
         model) -- with no agent resolved yet the whole row is
         blank (height 1), model/provider/variant included; a
         narrow terminal only drops the agent label, not the row *)
      {
        m_agent = "";
        m_auto = false;
        m_model = "";
        m_provider = "";
        m_variant = None;
        m_limit = None;
      }
  | Normal ->
      let agent = if terminal_width < 44 then "" else agent_label state in
      (* context/local.tsx parsed(): no selection reads
         "No provider selected" / "Connect a provider", with no
         variant (variant.current() is undefined) and no limit;
         under terminal width 44 the provider still drops *)
      let provider =
        if terminal_width < 44 then ""
        else if state.model = "" then "Connect a provider"
        else if state.provider = "" then ""
        else provider_label state
      in
      let model =
        if state.model = "" then "No provider selected"
        else model_label state
      in
      let base =
        {
          m_agent = agent;
          m_auto = state.auto;
          m_model = model;
          m_provider = provider;
          m_variant =
            (if state.model = "" || state.variant = Some "" then None
             else state.variant);
          m_limit =
            (match state.limit_label with
             | Some ("", _) -> None
             | limit -> if state.model = "" then None else limit);
        }
      in
      let candidates =
        [
          base;
          { base with m_auto = false };
          { base with m_auto = false; m_provider = "" };
        ]
      in
      match
        List.find_opt
          (fun layout ->
            Tui_util.string_width (metadata_measure_text layout) <= width)
          candidates
      with
      | Some layout -> layout
      | None ->
          let prefix = if agent <> "" then agent ^ " \u{00b7} " else "" in
          let suffix =
            (match base.m_variant with
             | Some variant -> " \u{00b7} " ^ variant
             | None -> "")
            ^
            match base.m_limit with
            | Some (text, _) -> "  " ^ text
            | None -> ""
          in
          let truncated =
            Tui_util.truncate_width model
              (max 9
                 (width - Tui_util.string_width prefix
                - Tui_util.string_width suffix))
          in
          (* .replace(/\s+\u2026$/, "\u2026"): \s is JS whitespace,
             NBSP/U+3000/U+FEFF included *)
          let truncated =
            let ellipsis = "\u{2026}" in
            if String.ends_with ~suffix:ellipsis truncated then
              let body =
                String.sub truncated 0
                  (String.length truncated - String.length ellipsis)
              in
              Tui_input.trim_end_unicode body ^ ellipsis
            else truncated
          in
          { base with m_auto = false; m_provider = ""; m_model = truncated }

let metadata_visible ~width ~terminal_width state =
  metadata_layout_text (metadata_layout ~width ~terminal_width state)

let create ?(agent = "build") ?(model = "") ?(provider = "")
    ?(model_label = "") ?(provider_label = "") ?variant
    ?(directory = "") ?(theme = Tui_theme.default) ?(color_enabled = true)
    ?(thinking_show = false) ?(session_grouping_auto = true)
    ?(session_verbosity = "low") ?(session_markdown_source = false)
    ?(compaction_fold = false)
    ?(tps_show = true) ?(debug_turn_tokens = "off") ?(animations = true) ?agent_color_override
    ?agent_index ?(agent_colors = [])
    ?(auto = false) ?context_limit ?(context_limits = [])
    ?(cache_support_models = []) ?limit_label ?(new_designs = true) session =
  {
    session;
    input = "";
    mode = Normal;
    agent;
    model;
    provider;
    model_label;
    provider_label;
    variant;
    directory;
    (* prompt/index.tsx: placeholder starts at a random index *)
    placeholder_index =
      (Random.self_init ();
       random_placeholder_index ());
    theme;
    color_enabled;
    thinking_show;
    session_grouping_auto;
    session_verbosity;
    session_markdown_source;
    compaction_fold;
    tps_show;
    debug_turn_tokens;
    animations;
    agent_color_override;
    agent_index =
      Option.value agent_index
        ~default:(match agent with "plan" -> 1 | _ -> 0);
    agent_colors;
    auto;
    context_limit;
    context_limits;
    cache_support_models;
    limit_label;
    new_designs;
  }

let styled ?color state = Tui_theme.style ~enabled:(Option.value color ~default:state.color_enabled)

(* --- pure rendering --- *)

(* Terminal cell width (util/string-width: Bun.stringWidth /
   string-width): wide and emoji-presentation graphemes count 2,
   combining and control count 0. *)
let text_width = Tui_util.string_width

let truncate width s =
  if text_width s <= width then s else Tui_util.take_width s width

let pad width s =
  let s = truncate width s in
  s ^ String.make (max 0 (width - text_width s)) ' '

let center width s =
  let left = max 0 ((width - text_width s) / 2) in
  pad width (String.make left ' ' ^ s)

(* logo.ts left/right, rendered as in component/logo.tsx: left half
   text.muted, right half text.base bold, shadow tint(background.base,
   fg, 0.25) for the _ ^ ~ glyphs. *)
let logo_left =
  [ "                   "; "█▀▀█ █▀▀█ █▀▀█ █▀▀▄"; "█__█ █__█ █^^^ █__█"; "▀▀▀▀ █▀▀▀ ▀▀▀▀ ▀~~▀" ]

let logo_right =
  [ "             ▄     "; "█▀▀▀ █▀▀█ █▀▀█ █▀▀█"; "█___ █__█ █__█ █^^^"; "▀▀▀▀ ▀▀▀▀ ▀▀▀▀ ▀▀▀▀" ]


(* openfast logo (user 2026-12-26, /cxu-logo on): home first
   screen wordmark OPEN+FAST in the same block style/geometry
   as OPEN+CODE (left half unchanged, right half FAST), red
   script badge at top-right, right-aligned with no stray
   lower-half dot (user screenshot 2026-12-26).
   Selection persists in cli.json "logo": "openfast" |
   "opencode" (written by the cxu plugin command); core reads
   it with an mtime+250ms cache so toggling repaints live and
   the first frame never waits on a plugin. OPENCODE_LOGO env
   overrides for tests. *)
let logo_right_fast =
  [ "                   ";
    "\u{2588}\u{2580}\u{2580}\u{2580} \u{2588}\u{2580}\u{2580}\u{2588} \u{2588}\u{2580}\u{2580}\u{2580} \u{2580}\u{2588}\u{2588}\u{2580}";
    "\u{2588}\u{2580}\u{2580}  \u{2588}\u{2580}\u{2580}\u{2588} \u{2580}\u{2580}\u{2580}\u{2588} \u{2588}\u{2588} ";
    "\u{2580}    \u{2580}  \u{2580} \u{2580}\u{2580}\u{2580}\u{2580} \u{2580}\u{2580} " ]

type logo_variant = Logo_opencode | Logo_openfast | Logo_custom of string

let logo_variant_override : logo_variant option ref = ref None
let set_logo_variant value =
  logo_variant_override :=
    Option.map (fun on -> if on then Logo_openfast else Logo_opencode) value

let set_logo_custom text =
  logo_variant_override := Option.map (fun t -> Logo_custom t) text

let logo_cache = ref (0.0, 0.0, Logo_opencode)

(* DIY logo text (user 2027-01-01): up to 12 glyphs A-Z 0-9
   _ . ! (uppercased); space, '-' and '|' separate words
   (separators do not count toward the 12). Multi-word logos
   render a one-glyph-wide gap between words and alternate
   text.muted / text.base bold per word, the original
   open/code two-tone logic per word; a single word keeps
   the old left-muted / right-bold halves. The small red
   script badge at top-right defaults to "fast" and is
   customizable via /cxu-logo badge TEXT (cli.json
   "logo_badge", up to 15 non-space chars, empty hides it).
   Rendered below in the original logo.ts geometry: 4-cell
   glyphs, 1-cell gap, 3 rows, _ ^ ~ shadow glyphs. *)
let logo_is_separator c = c = ' ' || c = '-' || c = '|'

let logo_words text =
  let words = ref [] and cur = Buffer.create 8 in
  let flush () =
    if Buffer.length cur > 0 then begin
      words := Buffer.contents cur :: !words;
      Buffer.clear cur
    end
  in
  String.iter
    (fun c -> if logo_is_separator c then flush () else Buffer.add_char cur c)
    text;
  flush ();
  List.rev !words

let logo_custom_valid text =
  let glyphs =
    String.fold_left
      (fun n c -> if logo_is_separator c then n else n + 1)
      0 text
  in
  glyphs >= 1 && glyphs <= 12 && String.length text <= 24
  && String.for_all
       (fun c ->
         (c >= 'A' && c <= 'Z')
         || (c >= '0' && c <= '9')
         || c = '_' || c = '.' || c = '!' || logo_is_separator c)
       text

let logo_badge_valid text =
  let letters =
    String.fold_left (fun n c -> if c = ' ' then n else n + 1) 0 text
  in
  letters <= 15 && String.length text <= 20
  && String.for_all
       (fun c ->
         (c >= 'A' && c <= 'Z')
         || (c >= 'a' && c <= 'z')
         || (c >= '0' && c <= '9')
         || c = ' ' || c = '-' || c = '_' || c = '.' || c = '!')
       text

let logo_badge_override : string option option ref = ref None
let set_logo_badge text = logo_badge_override := text
let logo_badge_cache = ref (0.0, 0.0, ("fast", "last"))
let logo_badge_pos_override : string option ref = ref None
let set_logo_badge_pos pos = logo_badge_pos_override := pos

let logo_badge_pos_valid = function
  | "last" | "middle" | "first" | "bottom" -> true
  | _ -> false

let logo_badge_cli_state () =
  let now = Unix.gettimeofday () in
  let checked, mtime, value = !logo_badge_cache in
  if now -. checked < 0.25 then value
  else
    let path =
      Filename.concat
        (Platform.Paths.current ()).Platform.Paths.config
        "cli.json"
    in
    let file_mtime =
      try (Unix.stat path).Unix.st_mtime
      with Unix.Unix_error _ -> 0.0
    in
    if file_mtime = mtime then begin
      logo_badge_cache := (now, mtime, value);
      value
    end
    else
      let value =
        try
          let ic = open_in_bin path in
          let text =
            Fun.protect
              ~finally:(fun () -> close_in_noerr ic)
              (fun () -> really_input_string ic (in_channel_length ic))
          in
          match Json.parse text with
          | Ok json ->
              let badge =
                match Json.find "logo_badge" json with
                | Some (Json.String t) when logo_badge_valid t -> t
                | _ -> "fast"
              in
              let pos =
                match Json.find "logo_badge_pos" json with
                | Some (Json.String pos) when logo_badge_pos_valid pos ->
                    pos
                | _ -> "last"
              in
              (badge, pos)
          | Error _ -> ("fast", "last")
        with _ -> ("fast", "last")
      in
      logo_badge_cache := (now, file_mtime, value);
      value

let logo_badge_state () =
  let cli_text, cli_pos = logo_badge_cli_state () in
  let text =
    match !logo_badge_override with
    | Some text -> Option.value text ~default:"fast"
    | None -> (
        match Sys.getenv_opt "OPENCODE_LOGO_BADGE" with
        | Some text -> if logo_badge_valid text then text else "fast"
        | None -> cli_text)
  in
  let pos =
    match !logo_badge_pos_override with
    | Some pos when logo_badge_pos_valid pos -> pos
    | _ -> (
        match Sys.getenv_opt "OPENCODE_LOGO_BADGE_POS" with
        | Some pos when logo_badge_pos_valid pos -> pos
        | _ -> cli_pos)
  in
  (text, pos)

let logo_badge_text () = fst (logo_badge_state ())
let logo_badge_pos () = snd (logo_badge_state ())

(* badge text in mathematical bold script (handwritten look),
   one cell per char; digits/punctuation stay plain *)
let logo_badge_script text =
  let buf = Buffer.create (String.length text * 4) in
  let add_cp cp =
    Buffer.add_char buf (Char.chr (0xF0 lor (cp lsr 18)));
    Buffer.add_char buf (Char.chr (0x80 lor ((cp lsr 12) land 0x3F)));
    Buffer.add_char buf (Char.chr (0x80 lor ((cp lsr 6) land 0x3F)));
    Buffer.add_char buf (Char.chr (0x80 lor (cp land 0x3F)))
  in
  String.iter
    (fun c ->
      if c >= 'A' && c <= 'Z' then add_cp (0x1D4D0 + Char.code c - 65)
      else if c >= 'a' && c <= 'z' then add_cp (0x1D4EA + Char.code c - 97)
      else Buffer.add_char buf c)
    text;
  Buffer.contents buf

let logo_badge_rendered () = logo_badge_script (logo_badge_text ())
let logo_badge_width () = String.length (logo_badge_text ())

let logo_variant () =
  match !logo_variant_override with
  | Some value -> value
  | None -> (
      match Sys.getenv_opt "OPENCODE_LOGO" with
      | Some "openfast" -> Logo_openfast
      | Some env
        when String.length env > 7
             && String.sub env 0 7 = "custom:" ->
          let text =
            String.uppercase_ascii
              (String.sub env 7 (String.length env - 7))
          in
          if logo_custom_valid text then Logo_custom text
          else Logo_opencode
      | Some _ -> Logo_opencode
      | None ->
          let now = Unix.gettimeofday () in
          let checked, mtime, value = !logo_cache in
          if now -. checked < 0.25 then value
          else
            let path =
              Filename.concat
                (Platform.Paths.current ()).Platform.Paths.config
                "cli.json"
            in
            let file_mtime =
              try (Unix.stat path).Unix.st_mtime
              with Unix.Unix_error _ -> 0.0
            in
            if file_mtime = mtime then begin
              logo_cache := (now, mtime, value);
              value
            end
            else
              let value =
                try
                  let ic = open_in_bin path in
                  let text =
                    Fun.protect
                      ~finally:(fun () -> close_in_noerr ic)
                      (fun () ->
                        really_input_string ic (in_channel_length ic))
                  in
                  match Json.parse text with
                  | Ok json -> (
                      match Json.find "logo" json with
                      | Some (Json.String "openfast") -> Logo_openfast
                      | Some (Json.String "custom") -> (
                          match Json.find "logo_text" json with
                          | Some (Json.String t) ->
                              let t = String.uppercase_ascii t in
                              if logo_custom_valid t then Logo_custom t
                              else Logo_opencode
                          | _ -> Logo_opencode)
                      | _ -> Logo_opencode)
                  | Error _ -> Logo_opencode
                with _ -> Logo_opencode
              in
              logo_cache := (now, file_mtime, value);
              value)

let logo_openfast () = logo_variant () = Logo_openfast

let logo_custom_text () =
  match logo_variant () with Logo_custom t -> Some t | _ -> None

let logo_right_current () =
  if logo_openfast () then logo_right_fast else logo_right

(* DIY glyphs in the original wordmark style (see logo_left /
   logo_right / logo_right_fast): 4 cells wide, 3 rows, hollow
   interiors as _, mid bars as ^^^, shadow feet as ~. *)
let logo_glyph = function
  | 'A' -> [ "█▀▀█"; "█▀▀█"; "▀  ▀" ]
  | 'B' -> [ "█▀▀▄"; "█▀▀▄"; "▀▀▀▀" ]
  | 'C' -> [ "█▀▀▀"; "█___"; "▀▀▀▀" ]
  | 'D' -> [ "█▀▀█"; "█__█"; "▀▀▀▀" ]
  | 'E' -> [ "█▀▀█"; "█^^^"; "▀▀▀▀" ]
  | 'F' -> [ "█▀▀▀"; "█▀▀ "; "▀   " ]
  | 'G' -> [ "█▀▀▀"; "█_▄█"; "▀▀▀▀" ]
  | 'H' -> [ "█__█"; "█▀▀█"; "▀  ▀" ]
  | 'I' -> [ "▀██▀"; " ██ "; "▀██▀" ]
  | 'J' -> [ "   █"; "   █"; "▀▀▀▀" ]
  | 'K' -> [ "█  █"; "█▀▄ "; "▀  ▀" ]
  | 'L' -> [ "█   "; "█   "; "▀▀▀▀" ]
  | 'M' -> [ "█▀▀█"; "█▄▄█"; "▀  ▀" ]
  | 'N' -> [ "█▀▀▄"; "█__█"; "▀~~▀" ]
  | 'O' -> [ "█▀▀█"; "█__█"; "▀▀▀▀" ]
  | 'P' -> [ "█▀▀█"; "█__█"; "█▀▀▀" ]
  | 'Q' -> [ "█▀▀█"; "█__█"; "▀▀▀▄" ]
  | 'R' -> [ "█▀▀█"; "█▀▀▄"; "▀  ▀" ]
  | 'S' -> [ "█▀▀▀"; "▀▀▀█"; "▀▀▀▀" ]
  | 'T' -> [ "▀██▀"; " ██ "; " ▀▀ " ]
  | 'U' -> [ "█__█"; "█__█"; "▀▀▀▀" ]
  | 'V' -> [ "█__█"; "█__█"; " ▀▀ " ]
  | 'W' -> [ "█__█"; "█▄▄█"; "▀▀▀▀" ]
  | 'X' -> [ "█__█"; " ▀▀ "; "▀  ▀" ]
  | 'Y' -> [ "█__█"; "▀██▀"; "  ▀ " ]
  | 'Z' -> [ "█▀▀█"; " ▄▀ "; "▀▀▀▀" ]
  | '0' -> [ "█▀▀█"; "█▄▄█"; "▀▀▀▀" ]
  | '1' -> [ " ▄█ "; "  █ "; " ▀▀▀" ]
  | '2' -> [ "█▀▀▄"; " ▄▀ "; "▀▀▀▀" ]
  | '3' -> [ "█▀▀▄"; "  ▄█"; "▀▀▀▀" ]
  | '4' -> [ "█__█"; "█▀▀█"; "   ▀" ]
  | '5' -> [ "█▀▀▀"; "▀▀▀█"; "▀▀▀▀" ]
  | '6' -> [ "█▀▀▀"; "█▀▀█"; "▀▀▀▀" ]
  | '7' -> [ "█▀▀█"; "   █"; "   ▀" ]
  | '8' -> [ "█▀▀█"; "█▀▀█"; "▀▀▀▀" ]
  | '9' -> [ "█▀▀█"; "█▀▀█"; "▀▀▀█" ]
  | '-' -> [ "    "; " ▀▀▀"; "    " ]
  | '_' -> [ "    "; "    "; "▀▀▀▀" ]
  | '.' -> [ "    "; "    "; " ▀  " ]
  | '!' -> [ " ██ "; " ██ "; " ▀  " ]
  | _ -> [ "    "; "    "; "    " ]

let logo_word_rows text =
  let glyphs =
    List.init (String.length text) (fun i -> logo_glyph text.[i])
  in
  List.init 3 (fun row ->
      String.concat " " (List.map (fun g -> List.nth g row) glyphs))

let logo_custom_halves text =
  let n = String.length text in
  let split = (n + 1) / 2 in
  (String.sub text 0 split, String.sub text split (n - split))

let logo_word_width text =
  if text = "" then 0 else String.length text * 5 - 1

(* multi-word: one glyph cell (4) of blank between words *)
let logo_custom_width text =
  match logo_words text with
  | [] -> 0
  | [ word ] -> logo_word_width word
  | words ->
      List.fold_left (fun n w -> n + logo_word_width w) 0 words
      + (4 * (List.length words - 1))

let logo_custom_stack_width text =
  match logo_words text with
  | [] -> 0
  | [ word ] ->
      let left, _ = logo_custom_halves word in
      logo_word_width left
  | words ->
      List.fold_left (fun n w -> max n (logo_word_width w)) 0 words

(* /cxu-tips (user 2026-12-26): cli.json "tips": true enables
   composer ghost-text prompt prediction. Same mtime cache as
   logo; OPENCODE_TIPS=1/0 overrides for tests. *)
let tips_cache = ref (0.0, 0.0, false)

let tips_enabled () =
  match Sys.getenv_opt "OPENCODE_TIPS" with
  | Some "1" -> true
  | Some _ -> false
  | None ->
      let now = Unix.gettimeofday () in
      let checked, mtime, value = !tips_cache in
      if now -. checked < 0.25 then value
      else
        let path =
          Filename.concat
            (Platform.Paths.current ()).Platform.Paths.config
            "cli.json"
        in
        let file_mtime =
          try (Unix.stat path).Unix.st_mtime
          with Unix.Unix_error _ -> 0.0
        in
        if file_mtime = mtime then begin
          tips_cache := (now, mtime, value);
          value
        end
        else
          let value =
            try
              let ic = open_in_bin path in
              let text =
                Fun.protect
                  ~finally:(fun () -> close_in_noerr ic)
                  (fun () ->
                    really_input_string ic (in_channel_length ic))
              in
              match Json.parse text with
              | Ok json -> Json.find "tips" json = Some (Json.Bool true)
              | Error _ -> false
            with _ -> false
          in
          tips_cache := (now, file_mtime, value);
          value

let logo_lines = List.map2 (fun l r -> l ^ " " ^ r) logo_left logo_right

(* opencode-fast badge (user 2026-12-25): small red script "fast"
   mark at the logo's top-right, Porsche-badge style. Mathematical
   bold script glyphs read as handwriting in terminal fonts and
   occupy one cell each; they replace the trailing blanks of the
   first logo row, so logo width/height and centering are
   unchanged at every terminal width. *)
let fast_badge = "𝓯𝓪𝓼𝓽"
let fast_badge_red = Tui_theme.rgb 225 6 0

(* badge right-aligned in the 19-cell right half, extending
   the row when a custom badge is wider; the original row
   (with its lower-half dot) is kept verbatim for "fast" *)
let logo_badge_pad width =
  let bw = logo_badge_width () in
  match logo_badge_pos () with
  | "first" -> 0
  | "middle" -> max 0 ((width - bw) / 2)
  | _ -> max 0 (width - bw)

let logo_badge_row_in width =
  let badge = logo_badge_rendered () in
  let bw = logo_badge_width () in
  if bw = 0 then String.make width ' '
  else
    let pad = logo_badge_pad width in
    String.make pad ' ' ^ badge
    ^ String.make (max 0 (width - pad - bw)) ' '


let logo_right_badge_row () =
  if logo_badge_text () = "fast" && logo_badge_pos () = "last"
  then "             ▄ " ^ fast_badge
  else logo_badge_row_in 19

let logo_right_fast_badge_row () = logo_badge_row_in 19

(* util/presentation.ts epilogue: printed to stdout after the TUI
   closes when a session route was active and/or a local update
   installed. Fixed ANSI palette (dim 90, shadows 235/238), not
   the theme. [session] is (title already truncated to 50,
   session id). *)
let epilogue_text ?session ?updated_version () =
  match (session, updated_version) with
  | None, None -> None
  | _ ->
      let reset = "\027[0m" and bold = "\027[1m" and dim = "\027[90m" in
      let draw line fg shadow bg =
        let buf = Buffer.create (String.length line * 4) in
        List.iter
          (fun (_, char) ->
            if char = "_" then
              Buffer.add_string buf (bg ^ " " ^ reset)
            else if char = "^" then
              Buffer.add_string buf (fg ^ bg ^ "\u{2580}" ^ reset)
            else if char = "~" then
              Buffer.add_string buf (shadow ^ "\u{2580}" ^ reset)
            else if char = " " then Buffer.add_char buf ' '
            else Buffer.add_string buf (fg ^ char ^ reset))
          (Tui_util.codepoints line);
        Buffer.contents buf
      in
      let wordmark =
        List.map2
          (fun left right ->
            "  "
            ^ draw left dim "\027[38;5;235m" "\027[48;5;235m"
            ^ " "
            ^ draw right reset "\027[38;5;238m" "\027[48;5;238m")
          logo_left logo_right
      in
      let row label value =
        "  " ^ dim
        ^ (label ^ String.make (max 0 (10 - String.length label)) ' ')
        ^ reset ^ bold ^ value ^ reset
      in
      let lines =
        wordmark @ [ "" ]
        @ (match updated_version with
           | Some version ->
               [
                 "  " ^ dim ^ "Run " ^ reset ^ bold ^ "opencode" ^ reset
                 ^ dim ^ " to use " ^ reset ^ bold ^ version ^ reset;
                 "";
               ]
           | None -> [])
        @
        match session with
        | Some (title, session_id) ->
            [
              row "Session" title;
              row "Continue" ("opencode -s " ^ session_id);
              "";
            ]
        | None -> []
      in
      Some (String.concat "\n" lines)

let logo_segment ?color state fg bold segment =
  let shadow = Tui_theme.tint state.theme.background_base fg 0.25 in
  let buf = Buffer.create (String.length segment * 2) in
  let rec go i =
    if i < String.length segment then begin
      let c = segment.[i] in
      if c = '_' then Buffer.add_string buf (styled ?color state ~fg ~bg:shadow ~bold " ")
      else if c = '^' then Buffer.add_string buf (styled ?color state ~fg ~bg:shadow ~bold "▀")
      else if c = '~' then Buffer.add_string buf (styled ?color state ~fg:shadow ~bold "▀")
      else if c = ',' then Buffer.add_string buf (styled ?color state ~fg:shadow ~bold "▄")
      else begin
        let step =
          let code = Char.code c in
          if code < 0x80 then 1 else if code < 0xE0 then 2 else if code < 0xF0 then 3 else 4
        in
        let glyph = String.sub segment i step in
        (* badge glyphs (mathematical bold script): red
           italic, not the logo fg *)
        if
          step = 4
          && (let cp =
                ((Char.code segment.[i] land 0x07) lsl 18)
                lor ((Char.code segment.[i + 1] land 0x3F) lsl 12)
                lor ((Char.code segment.[i + 2] land 0x3F) lsl 6)
                lor (Char.code segment.[i + 3] land 0x3F)
              in
              cp >= 0x1D4D0 && cp <= 0x1D503)
        then
          Buffer.add_string buf
            (styled ?color state ~fg:fast_badge_red ~bold:true
               ~italic:true glyph)
        else Buffer.add_string buf (styled ?color state ~fg ~bold glyph);
        go (i + step);
        raise Exit
      end;
      go (i + 1)
    end
  in
  (try go 0 with Exit -> ());
  Buffer.contents buf

(* badge position (user 2027-01-01): last = top-right over
   the last letter (default), first = top-left at the title
   start, middle = top center, bottom = own row under the
   logo at the end. First/middle/bottom replace the blank
   top row across the full logo width. *)
let logo_badge_line ?color ~width state visible =
  let visible = max visible (logo_badge_width ()) in
  let left_pad = max 0 ((width - visible + 1) / 2) in
  let pad = logo_badge_pad visible in
  String.make left_pad ' ' ^ String.make pad ' '
  ^ styled ?color state ~fg:fast_badge_red ~bold:true ~italic:true
      (logo_badge_rendered ())
  ^ String.make
      (max 0 (width - left_pad - pad - logo_badge_width ()))
      ' '

let logo_line ?color ~width state index =
  if index = 0 && logo_badge_pos () <> "last" then
    if logo_badge_pos () = "bottom" then
      (* plain top row; badge row appended by logo_block *)
      let visible = 39 in
      let left_pad = max 0 ((width - visible + 1) / 2) in
      String.make left_pad ' '
      ^ logo_segment ?color state state.theme.text_muted false
          (List.nth logo_left 0)
      ^ " "
      ^ logo_segment ?color state state.theme.text_base true
          (List.nth (logo_right_current ()) 0)
      ^ String.make (max 0 (width - left_pad - visible)) ' '
    else logo_badge_line ?color ~width state 39
  else
    let left = List.nth logo_left index in
    let right =
      if index = 0 then
        if logo_openfast () then logo_right_fast_badge_row ()
        else logo_right_badge_row ()
      else List.nth (logo_right_current ()) index
    in
    let visible = text_width left + 1 + text_width right in
    let left_pad = max 0 ((width - visible + 1) / 2) in
    let rendered =
      String.make left_pad ' '
      ^ logo_segment ?color state state.theme.text_muted false left
      ^ " "
      ^ logo_segment ?color state state.theme.text_base true right
    in
    rendered ^ String.make (max 0 (width - left_pad - visible)) ' '

(* component/logo.tsx responsive forms: height < 12 no logo;
   width < 22 only go.right (slice 1) in text.base bold;
   width < 44 logo.left (slice 1, muted) stacked over logo.right
   (base bold); otherwise side by side with gap 1. *)
let go_right = [ "    "; "█▀▀█"; "█__█"; "▀▀▀▀" ]

(* routes/home.tsx logoWidth: the rendered logo box width the
   update notification centers under (full 39, stacked 19,
   go 4, hidden under height 12). routes/home.rs paint_logo +
   component/logo.tsx read the terminal size (app.size /
   useTerminalDimensions), not the content column beside the
   tab rail, so [width]/[height] here are the terminal size;
   logo_block's [terminal_width]/[terminal_height] pick the
   form while its [width] only centers it. *)
let logo_width ~width ~height =
  if height < 12 then 0
  else
    match logo_custom_text () with
    | Some text ->
        let total = logo_custom_width text in
        let stack = logo_custom_stack_width text in
        if width >= total + 2 then max total (logo_badge_width ())
        else if width >= stack + 2 then max stack (logo_badge_width ())
        else 4
    | None ->
        if width < 22 then 4
        else if width < 44 then max 19 (logo_badge_width ())
        else max 39 (20 + max 19 (logo_badge_width ()))


(* DIY logo block: same forms as the original (side by side,
   stacked, single-glyph go form), red script badge on the
   top row right-aligned to the logo width. Multi-word
   (space/'-'/'|' separated): one glyph cell of blank
   between words, muted/bold alternating per word.
   Single word: old left-muted / right-bold halves. *)
let logo_custom_block ?color ~width ~term_w state text =
  let words = logo_words text in
  let total = logo_custom_width text in
  let stack = logo_custom_stack_width text in
  let center_line visible rendered =
    let left_pad = max 0 ((width - visible + 1) / 2) in
    String.make left_pad ' ' ^ rendered
    ^ String.make (max 0 (width - left_pad - visible)) ' '
  in
  let badge_line visible =
    let visible = max visible (logo_badge_width ()) in
    let pad = logo_badge_pad visible in
    center_line visible
      (String.make pad ' '
       ^ styled ?color state ~fg:fast_badge_red ~bold:true
           ~italic:true (logo_badge_rendered ())
       ^ String.make
           (max 0 (visible - pad - logo_badge_width ()))
           ' ')
  in
  let word_fg index =
    if index mod 2 = 0 then (state.theme.text_muted, false)
    else (state.theme.text_base, true)
  in
  match words with
  | [ word ] ->
      let left_text, right_text = logo_custom_halves word in
      let left_rows = logo_word_rows left_text in
      let right_rows =
        if right_text = "" then [ ""; ""; "" ]
        else logo_word_rows right_text
      in
      if term_w >= total + 2 then
        let rows =
          List.map2
            (fun l r ->
              center_line total
                (logo_segment ?color state state.theme.text_muted
                   false l
                 ^ " "
                 ^ logo_segment ?color state state.theme.text_base
                     true r))
            left_rows right_rows
        in
        if logo_badge_pos () = "bottom" then rows @ [ badge_line total ]
        else badge_line total :: rows
      else if term_w >= stack + 2 then
        List.map
          (fun segment ->
            center_line stack
              (logo_segment ?color state state.theme.text_muted
                 false segment))
          left_rows
        @ (if right_text = "" then []
           else
             let rows =
               List.map
                 (fun segment ->
                   center_line stack
                     (logo_segment ?color state state.theme.text_base
                        true segment))
                 right_rows
             in
             if logo_badge_pos () = "bottom" then
               rows @ [ badge_line stack ]
             else badge_line stack :: rows)
      else
        let glyph = logo_glyph word.[String.length word - 1] in
        List.map
          (fun segment ->
            center_line 4
              (logo_segment ?color state state.theme.text_base true
                 segment))
          glyph
  | _ ->
      if term_w >= total + 2 then
        let rows =
          List.init 3 (fun row ->
              center_line total
                (String.concat "    "
                   (List.mapi
                      (fun index word ->
                        let fg, bold = word_fg index in
                        logo_segment ?color state fg bold
                          (List.nth (logo_word_rows word) row))
                      words)))
        in
        if logo_badge_pos () = "bottom" then rows @ [ badge_line total ]
        else badge_line total :: rows
      else if term_w >= stack + 2 then
        let last = List.length words - 1 in
        List.concat
          (List.mapi
             (fun index word ->
               let fg, bold = word_fg index in
               (if index = last && logo_badge_pos () <> "bottom" then
                  [ badge_line stack ]
                else [])
               @ List.map
                   (fun segment ->
                     center_line stack
                       (logo_segment ?color state fg bold segment))
                   (logo_word_rows word))
             words)
        @ (if logo_badge_pos () = "bottom" then [ badge_line stack ]
           else [])
      else
        let word = List.nth words (List.length words - 1) in
        let glyph = logo_glyph word.[String.length word - 1] in
        List.map
          (fun segment ->
            center_line 4
              (logo_segment ?color state state.theme.text_base true
                 segment))
          glyph

let logo_block ?color ?terminal_width ?terminal_height ~width ~height state =
  let term_w = Option.value terminal_width ~default:width in
  let term_h = Option.value terminal_height ~default:height in
  if term_h < 12 then []
  else if logo_custom_text () <> None then
    logo_custom_block ?color ~width ~term_w state
      (Option.get (logo_custom_text ()))
  else if term_w < 22 then
    List.tl go_right
    |> List.map (fun segment ->
           let visible = text_width segment in
           let left_pad = max 0 ((width - visible + 1) / 2) in
           String.make left_pad ' '
           ^ logo_segment ?color state state.theme.text_base true segment
           ^ String.make (max 0 (width - left_pad - visible)) ' ')
  else if term_w < 44 then
    let stacked segment fg bold =
      let visible = text_width segment in
      let left_pad = max 0 ((width - visible + 1) / 2) in
      String.make left_pad ' '
      ^ logo_segment ?color state fg bold segment
      ^ String.make (max 0 (width - left_pad - visible)) ' '
    in
    List.map
      (fun segment -> stacked segment state.theme.text_muted false)
      (List.tl logo_left)
    @ List.mapi
        (fun index segment ->
          stacked
            (if index = 0 && logo_badge_pos () <> "bottom" then
               if logo_openfast () then logo_right_fast_badge_row ()
               else logo_right_badge_row ()
             else segment)
            state.theme.text_base true)
        (logo_right_current ())
    @ (if logo_badge_pos () = "bottom" then
         [ logo_badge_line ?color ~width state 19 ]
       else [])
  else
    List.mapi (fun index _ -> logo_line ?color ~width state index) logo_left
    @ (if logo_badge_pos () = "bottom" then
         [ logo_badge_line ?color ~width state 39 ]
       else [])

(* Prompt box: left border, padding 2 (1 under width 44), input line,
   metadata line, bottom-left ╹. See component/prompt/index.tsx. *)
let metadata_segments_layout ?color ?(muted = false) state layout =
  let theme = state.theme in
  match state.mode with
  | Shell ->
      styled ?color state
        ~fg:(if muted then theme.border_base else shell_color state)
        "Shell"
  | Normal ->
      let agent =
        (if layout.m_agent = "" then ""
         else
             styled ?color state
               ~fg:(if muted then theme.border_base else agent_color state)
               layout.m_agent)
        ^ (if layout.m_auto then
             (if layout.m_agent = "" then "" else " ")
             ^ styled ?color state ~fg:theme.text_muted "auto"
           else "")
      in
      let model_part =
        if layout.m_model = "" then ""
        else
          (if layout.m_agent = "" then
             if layout.m_auto then " " else ""
           else styled ?color state ~fg:theme.text_muted " \u{00b7} ")
          ^ styled ?color state
              ~fg:(if muted then theme.text_muted else theme.text_base)
              layout.m_model
          ^ (if layout.m_provider = "" then ""
             else
               " "
               ^ styled ?color state ~fg:theme.text_muted layout.m_provider)
      in
      let variant_part =
        match layout.m_variant with
        | None -> ""
        | Some _ when layout.m_model = "" -> ""
        | Some "" -> ""
        | Some variant ->
            styled ?color state ~fg:theme.text_muted " \u{00b7} "
            ^ styled ?color state ~fg:theme.text_feedback_warning.base
                ~bold:true variant
      in
      let limit_part =
        match layout.m_limit with
        | None -> ""
        | Some _ when layout.m_model = "" -> ""
        | Some ("", _) -> ""
        | Some (text, danger) ->
            "  "
            ^ styled ?color state
                ~fg:
                  (if danger then theme.text_feedback_error.base
                   else theme.text_muted)
                text
      in
      agent ^ model_part ^ variant_part ^ limit_part

let metadata_segments ?color state =
  metadata_segments_layout ?color state
    (metadata_layout ~width:max_int ~terminal_width:80 state)

let prompt_lines ?color ?terminal_width ?(muted = false) ~width state =
  let terminal_width = Option.value terminal_width ~default:width in
  let theme = state.theme in
  (* paddingLeft/paddingRight key off the terminal width *)
  let padding = if terminal_width < 44 then 1 else 2 in
  let inner = max 0 (width - 1 - (2 * padding)) in
  (* prompt/index.tsx: promptBg = decrease(background.raised.base);
     border highlight is the agent color, categorical purple in shell
     mode under new designs, else border.base. With no agent
     resolved yet promptDisplay().agentColor is undefined, so the
     highlight (and the border) stays border.base. *)
  let bg = Tui_theme.decrease theme theme.background_raised_base 1 in
  let border_color =
    if muted then theme.border_base
    else
      match state.mode with
      | Shell -> shell_color state
      | Normal when state.agent = "" -> theme.border_base
      | Normal -> agent_color state
  in
  let line visible rendered =
    styled ?color state ~fg:border_color ~bg "┃"
    ^ styled ?color state ~bg
        (String.make padding ' ' ^ rendered
         ^ String.make
             (max 0 (inner - text_width visible) + padding)
             ' ')
  in
  let text_lines =
    if state.input = "" then
      let shown_visible =
        truncate inner (placeholder_visible ~terminal_width state)
      in
      [
        line shown_visible
          (styled ?color state ~fg:theme.text_muted ~bg shown_visible);
      ]
    else
      (* textarea soft wrap: long input wraps, never truncates *)
      Tui_util.wrap_rows (max 1 inner) state.input
      |> List.map (fun (a, b) ->
             let visible = String.sub state.input a (b - a) in
             line visible
               (styled ?color state
                  ~fg:(if muted then theme.text_muted else theme.text_base)
                  ~bg visible))
  in
  let layout = metadata_layout ~width:inner ~terminal_width state in
  let metadata_visible = truncate inner (metadata_layout_text layout) in
  line "" "" :: text_lines
  @ [
      line "" "";
    line metadata_visible
      (if metadata_visible = metadata_layout_text layout then
         metadata_segments_layout ?color ~muted state layout
       else styled ?color state ~fg:theme.text_muted ~bg metadata_visible);
    styled ?color state ~fg:bg
      ("╹" ^ String.concat "" (List.init (max 0 (width - 1)) (fun _ -> "▀")));
  ]

(* component/prompt/index.tsx location label: directory[:branch],
   branch from vcs info; here read .git/HEAD upward from the
   directory (worktree .git file resolved via gitdir:). *)
let git_branch directory =
  let read_head gitdir =
    try
      let ic = open_in (Filename.concat gitdir "HEAD") in
      let line = input_line ic in
      close_in ic;
      let prefix = "ref: refs/heads/" in
      if
        String.length line > String.length prefix
        && String.sub line 0 (String.length prefix) = prefix
      then
        Some
          (String.sub line (String.length prefix)
             (String.length line - String.length prefix))
      else None
    with _ -> None
  in
  let rec up dir depth =
    if depth > 32 || dir = "" then None
    else
      let git = Filename.concat dir ".git" in
      if Sys.file_exists git then
        if Sys.is_directory git then read_head git
        else
          try
            let ic = open_in git in
            let line = input_line ic in
            close_in ic;
            let prefix = "gitdir: " in
            if
              String.length line > String.length prefix
              && String.sub line 0 (String.length prefix) = prefix
            then
              let target =
                String.sub line (String.length prefix)
                  (String.length line - String.length prefix)
              in
              let target =
                if Filename.is_relative target then
                  Filename.concat dir target
                else target
              in
              read_head target
            else None
          with _ -> None
      else
        let parent = Filename.dirname dir in
        if parent = dir then None else up parent (depth + 1)
  in
  up directory 0

(* [prefix] items are (visible, styled) footer-slot segments shown
   left of the usage in the right cluster: the live-work pill
   ("⠋ 3 working") and goal status (prompt_footer.rs order: pill,
   goal, context indicator, ctrl+p commands, two spaces apart);
   location stays left. *)
(* prompt_footer.rs hints = config.prompt.hints (default on): off
   hides the agents/commands shortcut hints, the pill and the
   indicator stay; a child session's strip keeps only its numbers,
   so its hints hide too. [show_cost] is session.footer_cost
   (default off); [sidebar_open] keeps only the indicator's ring
   while the sidebar shows the numbers. *)
(* [home]: the home prompt's hints show by terminal width alone
   (prompt_footer.rs shortcuts = hints && width >= 44); a session
   footer fits them against the room budget instead.
   [show_details] is footerInput.showDetails (interrupt armed on a
   narrow terminal hides the indicator and both hints; the pill
   and goal stay). [interactive] false (a side pane owns input)
   dims both hints to text.action.primary.disabled.
   [agents_key]/[commands_key] are the resolved keymap shortcuts
   (agent.cycle / command.palette.show); None is unbound, so the
   hint never shows. [left] replaces the location label (the
   running footer's spinner + interrupt status). *)
(* prompt/index.tsx locationLabel: home-abbreviated directory
   plus :branch when the directory is in a repo *)
let footer_location_label directory =
  if directory = "" then ""
  else
    let shown =
      (* prompt/index.tsx locationLabel abbreviates against
         paths.home (Global.Path.home), not $HOME alone *)
      Tui_util.abbreviate_home
        ~home:(Platform.Paths.current ()).Platform.Paths.home directory
    in
    match git_branch directory with
    | Some branch -> shown ^ ":" ^ branch
    | None -> shown

(* prompt_footer.rs indicator: the fitted usage text (visible,
   styled), or None in shell mode. Shared by footer_line and
   the indicator's click hit test, so both read one fitting. *)
let footer_usage ?color ?cost ?(show_cost = false)
    ?(sidebar_open = false) ~terminal_width ~usage_room state =
  let theme = state.theme in
  match state.mode with
  | Shell -> None
  | Normal ->
      let history = Session.history state.session in
      (* sidebar_context.rs usage(): last assistant with usage
         after the last completed compaction, before the revert
         boundary; percent vs that model's limit.context; the
         cache extra only with cache support, hidden on a cold
         start *)
      let usage =
        Context_usage.of_messages
          ?boundary:
            (Option.map
               (fun (revert : Session.revert) -> revert.messageID)
               state.session.revert)
          ~cache_support:state.cache_support_models history
      in
      let tokens, percent, cache_percent, cold_start =
        match usage with
        | None -> (None, None, None, false)
        | Some usage ->
            (* percent only vs the last assistant model's own
               limit.context; the selected model's limit is not
               a fallback *)
            let limit =
              List.assoc_opt
                (Context_usage.model_key usage.model)
                state.context_limits
            in
            let percent =
              match limit with
              | Some limit ->
                  Context_usage.percent_of ~raw_tokens:usage.raw_tokens
                    ~limit
              | None -> None
            in
            ( Some usage.tokens,
              percent,
              usage.cached_percent,
              usage.cold_start )
      in
      let total_cost, subagent_cost =
        match cost with
        | Some pair -> pair
        | None ->
            let own =
              List.fold_left
                (fun acc message ->
                  acc
                  +. (match message with
                      | Message.Assistant { cost; _ } ->
                          Option.value cost ~default:0.
                      | Message.Compaction
                          {
                            status =
                              Message.Compaction_completed { cost; _ }
                              | Message.Compaction_failed { cost; _ };
                            _;
                          } ->
                          Option.value cost ~default:0.
                      | _ -> 0.))
                0. history
            in
            (max state.session.cost own, 0.)
      in
      let segments =
        Tui_util.footer_indicator ?tokens ?percent ?cache_percent
          ~cold_start ~cost:total_cost ~subagent_cost ~show_cost
          ~sidebar_open ~width:terminal_width
          ~room:(max 0 usage_room) ()
      in
      let visible = String.concat "" (List.map fst segments) in
      let styled_segments =
        segments
        |> List.map (fun (text, role) ->
               let fg =
                 match role with
                 | Tui_util.Footer_muted -> theme.text_muted
                 | Tui_util.Footer_warning ->
                     theme.text_feedback_warning.base
                 | Tui_util.Footer_error ->
                     theme.text_feedback_error.base
               in
               styled ?color state ~fg text)
        |> String.concat ""
      in
      Some (visible, styled_segments)

(* The indicator text footer_line would fit with these inputs,
   for its click hit test (prompt_footer.rs Click float). *)
let footer_indicator_visible ?(hints = true) ?(live_width = 0) ?cost
    ?(show_cost = false) ?(sidebar_open = false) ?(home = false)
    ?(commands_key = Some "ctrl+p") ~terminal_width state =
  let hints = hints && (home || state.session.Session.parentID = None) in
  let hint_width =
    match commands_key with
    | Some key when hints ->
        text_width (key ^ " " ^ I18n.tr "commands")
    | _ -> 0
  in
  let budget =
    Tui_util.prompt_footer_room terminal_width
    - (if live_width > 0 then live_width + 2 else 0)
  in
  let hint_fits = hint_width > 0 && hint_width <= budget in
  let usage_room = if hint_fits then budget - hint_width - 2 else budget in
  match
    footer_usage ?cost ~show_cost ~sidebar_open ~terminal_width
      ~usage_room state
  with
  | Some (visible, _) -> visible
  | None -> ""

(* /memory indicator (user addition 2026-12-25): brain icon in
   the composer info bar while global memory is on, so the state
   is visible without /memory status. Off shows nothing (clear
   presence = on). Narrow terminals keep the icon only. *)
let memory_indicator_label ~terminal_width =
  (* label only on wide rows; at 80 columns the icon alone
     keeps the status group from crowding the main hints *)
  if terminal_width > 80 then "🧠 memory" else "🧠"

let footer_line ?color ?(prefix = []) ?(live_width = 0) ?cost ?(hints = true)
    ?(memory = false) ?(indicators = [])
    ?(show_cost = false) ?(sidebar_open = false) ?(home = false)
    ?(show_details = true) ?(interactive = true)
    ?(agents_key = Some "shift+tab") ?(commands_key = Some "ctrl+p")
    ?terminal_width ?left ?location_directory
    ?(location_hovered = false) ~width state =
  let theme = state.theme in
  (* prompt/footer.tsx + prompt_footer.rs read the terminal
     width for the room budget, the home/shell 44-column gates
     and the footer-cost 60-column gate; [width] is only the
     row the footer paints into (prompt/content column). The
     child-strip hint gate keys on a session id: the home
     prompt has none, so [home] never gates. *)
  let terminal_width = Option.value terminal_width ~default:width in
  let hints = hints && (home || state.session.Session.parentID = None) in
  let prefix_visible = String.concat "  " (List.map fst prefix) in
  (* prompt_footer.rs view(): the palette hint keeps its place
     before the indicator does; the pill keeps its own, and the
     hint goes only when it cannot fit beside it. The budget
     subtracts only the live pill ([live_width]: spinner cell,
     gap, label), never the goal status beside it. *)
  let commands =
    match commands_key with
    | Some key when hints -> Some (key, key ^ " " ^ I18n.tr "commands")
    | _ -> None
  in
  let hint_width =
    match commands with None -> 0 | Some (_, text) -> text_width text
  in
  let memory_visible =
    if memory then memory_indicator_label ~terminal_width else ""
  in
  let memory_width = text_width memory_visible in
  (* plugin indicator icons (prompt.footer.indicator slot,
     e.g. cxu-savmtool 🛠 while on): icon-only claims beside
     the memory indicator, budgeted like it so they never
     truncate the agents/commands hints *)
  let indicators =
    List.filter (fun text -> String.trim text <> "") indicators
  in
  (* Info-bar hierarchy (user 2026-12-28: the indicator row
     read as one flat, uneven strip): plugin claims form one
     secondary status group. Plain icon tokens are padded to
     a uniform two-cell grid (emoji are two cells, symbols
     like infinity/lightning/P one) and joined with a single
     space, so baselines and rhythm match; claims carrying
     their own ANSI (swarm spinner etc.) pass
     through untouched. The group is dimmed/muted when
     styled and separated from the main hints (usage/agents/
     commands) by a muted rule, keeping the main cluster
     the highest layer. *)
  let normalize_indicator text =
    if String.contains text '\027' then text
    else
      text |> String.split_on_char ' '
      |> List.filter (fun token -> token <> "")
      |> List.map (fun token ->
             let w = text_width token in
             if w = 1 then token ^ " " else token)
      |> String.concat " "
  in
  let indicators = List.map normalize_indicator indicators in
  (* All plugins on at once (access+relay icons, savmtool,
     savm-safe) plus memory can exceed a narrow row
     (splitview column, small terminal): shed indicators from
     the end, truncating one over-long claim, instead of the
     row truncating the whole right cluster (commands hint
     included). Room keeps memory, the commands hint and a
     minimal location label. *)
  let indicators =
    let room =
      max 0
        (width
        - (if memory_width > 0 then memory_width + 2 else 0)
        - (if hint_width > 0 then hint_width + 2 else 0)
        - 16)
    in
    let rec keep used = function
      | [] -> []
      | text :: rest ->
          let w = text_width text in
          if used + w <= room then text :: keep (used + w + 2) rest
          else if room - used >= 4 then [ truncate (room - used) text ]
          else []
    in
    keep 0 indicators
  in
  let indicators_width =
    match indicators with
    | [] -> 0
    | _ ->
        List.fold_left
          (fun acc text -> acc + text_width text + 1)
          0 indicators
        - 1
        + 3 (* muted separator before the main cluster *)
  in
  let budget =
    Tui_util.prompt_footer_room terminal_width
    - (if live_width > 0 then live_width + 2 else 0)
    - (if memory_width > 0 then memory_width + 2 else 0)
    - indicators_width
  in
  let hint_fits = commands <> None && hint_width <= budget in
  let usage_room = if hint_fits then budget - hint_width - 2 else budget in
  let shortcuts =
    if home then hints && terminal_width >= 44 else hint_fits
  in
  let agents_width =
    match agents_key with
    | None -> 0
    | Some key -> text_width (key ^ " " ^ I18n.tr "agents")
  in
  let agents_fit =
    hints
    && agents_width + (match commands with None -> 0 | Some _ -> hint_width + 2)
       <= budget
  in
  (* prompt_footer.rs: usage is the fitted indicator being
     non-empty; shed to nothing, the row is not busy and the
     agents hint may return. The indicator itself only
     renders with showDetails. *)
  let usage =
    footer_usage ?color ?cost ~show_cost ~sidebar_open ~terminal_width
      ~usage_room state
  in
  (* prompt_footer.rs view(): busy (pill, goal or a fitted
     indicator) shows the status cluster; otherwise the agents
     hint. The commands hint follows [shortcuts]. Both hints
     need showDetails. *)
  let usage_visible, usage_styled =
    match usage with
    | Some (visible, styled_segments) when show_details ->
        (visible, styled_segments)
    | _ -> ("", "")
  in
  let busy =
    prefix <> []
    || (match usage with Some (visible, _) -> visible <> "" | None -> false)
  in
  let hint_text key label = key ^ " " ^ I18n.tr label in
  let show_agents =
    (not busy) && show_details && agents_key <> None
    && if home then
         (* plugin indicators crowd the home row first: shed the
            agents hint before the icons/commands hint *)
         shortcuts && (indicators = [] || agents_fit)
       else agents_fit
  in
  let show_commands = show_details && shortcuts && commands <> None in
  let status_parts =
    (if memory_visible = "" then [] else [ memory_visible ]) @ indicators
  in
  let main_parts =
    (if busy then
       List.filter (fun text -> text <> "") [ prefix_visible; usage_visible ]
     else if show_agents then
       [ hint_text (Option.get agents_key) "agents" ]
     else [])
    @
    if show_commands then [ snd (Option.get commands) ] else []
  in
  let join_groups status main =
    match (status, main) with
    | "", _ -> main
    | _, "" -> status
    | _ -> status ^ " │ " ^ main
  in
  let hints_visible =
    match state.mode with
    | Shell -> shell_footer_hints terminal_width
    | Normal ->
        join_groups
          (String.concat " " status_parts)
          (String.concat "  " main_parts)
  in
  let prefix_styled = String.concat "  " (List.map snd prefix) in
  (* prompt_footer.rs hint(): shortcut key text.base, label
     text.muted; not interactive, the whole hint dims to
     text.action.primary.disabled *)
  let hint_styled key label =
    if interactive then
      styled ?color state ~fg:theme.text_base (key ^ " ")
      ^ styled ?color state ~fg:theme.text_muted (I18n.tr label)
    else
      styled ?color state ~dim:true
        ~fg:theme.text_action_primary.disabled (hint_text key label)
  in
  let hints =
    match state.mode with
    | Shell ->
        styled ?color state ~fg:theme.text_base "esc"
        ^ " "
        ^ styled ?color state ~fg:theme.text_muted
            (if terminal_width < 44 then "shell"
             else I18n.tr "exit shell mode")
    | Normal ->
        let memory_styled =
          if memory_visible = "" then []
          else if memory_visible = "🧠" then
            [
              styled ?color state
                ~fg:theme.text_feedback_success.base memory_visible;
            ]
          else
            [
              styled ?color state
                ~fg:theme.text_feedback_success.base "🧠"
              ^ styled ?color state ~fg:theme.text_muted " memory";
            ]
        in
        let indicator_styled text =
          if String.contains text '\027' then text
          else
            styled ?color state ~dim:true ~fg:theme.text_muted text
        in
        let status_styled =
          String.concat " "
            (memory_styled @ List.map indicator_styled indicators)
        in
        let main_styled =
          String.concat "  "
            ((if busy then
                List.filter
                  (fun text -> text <> "")
                  [
                    prefix_styled;
                    (if usage_visible = "" then "" else usage_styled);
                  ]
              else if show_agents then
                [ hint_styled (Option.get agents_key) "agents" ]
              else [])
            @
            if show_commands then
              [ hint_styled (fst (Option.get commands)) "commands" ]
            else [])
        in
        (match (status_styled, main_styled) with
        | "", _ -> main_styled
        | _, "" -> status_styled
        | _ ->
            status_styled ^ " "
            ^ styled ?color state ~fg:theme.text_muted "│"
            ^ " " ^ main_styled)
  in
  (* prompt footer: location left, hints right *)
  let location, location_styled =
    match left with
    | Some (visible, styled_left) -> (visible, styled_left)
    | None ->
        (* prompt/index.tsx locationLabel: a pending /cd
           directory shows in place of the current location
           until the change settles; hover lifts it to
           text.base (the label opens Working directory) *)
        let directory =
          Option.value location_directory ~default:state.directory
        in
        let location = footer_location_label directory in
        ( location,
          styled ?color state
            ~fg:(if location_hovered then theme.text_base else theme.text_muted)
            location )
  in
  if location = "" then
    String.make (max 0 (width - text_width hints_visible)) ' ' ^ hints
  else begin
    let gap = width - text_width hints_visible - text_width location in
    if gap < 2 then
      (* location flexShrinks; the right cluster (live counts,
         usage, cache, commands) is never dropped for it *)
      let room = max 0 (width - text_width hints_visible - 2) in
      if room = 0 then truncate width hints
      else if left <> None then
        truncate room location_styled ^ "  " ^ hints
      else
        (* prompt/index.tsx locationLabelDisplay:
           truncateFilePath(label, locationWidth) keeps the tail
           (directory[:branch]) instead of cutting the head *)
        styled ?color state
          ~fg:(if location_hovered then theme.text_base else theme.text_muted)
          (Tui_util.truncate_file_path location room)
        ^ "  " ^ hints
    else location_styled ^ String.make gap ' ' ^ hints
  end

let message_lines ?color ~width state =
  Session.history state.session
  |> List.concat_map (fun m ->
         let is_user = Message.type_name m = "user" in
         let prefix_visible = if is_user then "┃ " else "  " in
         let prefix =
           if is_user then
             styled ?color state ~fg:state.theme.border_base "┃" ^ " "
           else prefix_visible
         in
         String.split_on_char '\n' (Message.text_of m)
         |> List.map (fun line ->
                let visible = truncate (width - 2) line in
                prefix
                ^ styled ?color state ~fg:state.theme.text_base visible
                ^ String.make
                    (max 0 (width - 2 - text_width visible))
                    ' '))

let render_lines ?color ~width ~height state =
  let width, height = Tui_util.clamp_terminal_size width height in
  let prompt = prompt_lines ?color ~width state in
  let footer =
    footer_line ?color ~home:(Session.count state.session = 0) ~width state
  in
  let bottom = prompt @ [ footer ] in
  let body_height = max 0 (height - List.length bottom) in
  let body =
    if Session.count state.session = 0 then begin
      (* routes/home.tsx: logo centered, prompt max width 75 centered *)
      let logo = logo_block ?color ~width ~height state in
      let top = max 0 ((body_height - List.length logo) / 2) in
      List.init top (fun _ -> pad width "") @ logo
    end
    else message_lines ?color ~width state
  in
  let body =
    let len = List.length body in
    if len > body_height then
      List.filteri (fun i _ -> i >= len - body_height) body
    else body @ List.init (body_height - len) (fun _ -> pad width "")
  in
  body @ bottom

let render ?color ~width ~height state =
  String.concat "\r\n" (render_lines ?color ~width ~height state)

(* --- key handling (pure step) --- *)

type key =
  | Char of string
  | Enter
  | Backspace
  | Ctrl_c
  | Ctrl_d
  | Ctrl_l
  | Escape
  | Other

type action = Continue | Exit | Submit of string

let drop_last_char s =
  match List.rev (Tui_util.graphemes s) with
  | [] -> s
  | last :: _ -> String.sub s 0 (String.length s - String.length last)

let step state key =
  match key with
  | Ctrl_c | Ctrl_d -> (state, Exit)
  | Escape ->
      if state.mode = Shell then ({ state with mode = Normal; input = "" }, Continue)
      else (state, Continue)
  | Enter ->
      let text = String.trim state.input in
      if text = "" then (state, Continue)
      else begin
        Session.add_user state.session text;
        ( { state with input = ""; placeholder_index = random_placeholder_index () },
          Submit text )
      end
  | Backspace -> ({ state with input = drop_last_char state.input }, Continue)
  | Ctrl_l -> (state, Continue)
  | Char "!" when state.input = "" && state.mode = Normal ->
      (* only a ! typed into an empty prompt enters shell mode,
         re-rolling the shell placeholder *)
      ( { state with
          mode = Shell;
          placeholder_index = random_placeholder_index ()
        },
        Continue )
  | Char text -> ({ state with input = state.input ^ text }, Continue)
  | Other -> (state, Continue)

(* --- raw terminal loop --- *)

let terminal_size () =
  (* Live winsize first: COLUMNS/LINES are set once by the shell
     and never track a window resize, so mini painted at the
     startup width forever. Env stays as the non-tty fallback. *)
  match Notty_unix.winsize Unix.stdout with
  | Some (width, height) when width > 0 && height > 0 ->
      Tui_util.clamp_terminal_size width height
  | _ ->
      let env_int name fallback =
        match Sys.getenv_opt name with
        | Some value -> (try int_of_string value with _ -> fallback)
        | None -> fallback
      in
      Tui_util.clamp_terminal_size (env_int "COLUMNS" 80)
        (env_int "LINES" 24)

let read_key fd =
  (* Windows has no SIGWINCH: poll stdin readiness in slices
     and surface a timeout as Other so the loop repaints at the
     new console size.  POSIX keeps the single blocking read. *)
  let wait_readable () =
    if Platform.is_windows then
      match Platform.Process.select [ fd ] [] [] 0.25 with
      | [], _, _ -> `Timeout
      | _ -> `Ready
      | exception Unix.Unix_error _ -> `Ready
    else `Ready
  in
  match wait_readable () with
  | `Timeout -> Other
  | `Ready ->
  let buf = Bytes.create 1 in
  match Unix.read fd buf 0 1 with
  | 0 -> Ctrl_d
  | _ -> (
      match Bytes.get buf 0 with
      | '\003' -> Ctrl_c
      | '\004' -> Ctrl_d
      | '\012' -> Ctrl_l
      | '\r' | '\n' -> Enter
      | '\127' | '\008' -> Backspace
      | '\027' -> Escape
      | c when Char.code c < 0x80 -> Char (String.make 1 c)
      | c ->
          let need =
            if Char.code c < 0xE0 then 1 else if Char.code c < 0xF0 then 2 else 3
          in
          let rest = Bytes.create need in
          let got = Unix.read fd rest 0 need in
          Char (String.make 1 c ^ Bytes.sub_string rest 0 got))

let run ?agent ?model ?provider ?variant ?directory ?theme ?color_enabled session =
  let directory =
    match directory with Some d -> d | None -> Sys.getcwd ()
  in
  let state = ref (create ?agent ?model ?provider ?variant ~directory ?theme ?color_enabled session) in
  if not (Unix.isatty Unix.stdin) then begin
    (* Non-terminal stdin: accept lines as submissions, no screen control. *)
    let rec lines () =
      match input_line stdin with
      | exception End_of_file -> 0
      | line ->
          let text = String.trim line in
          if text <> "" then Session.add_user session text;
          lines ()
    in
    lines ()
  end
  else begin
    let term_mode =
      Platform.Terminal.create Unix.stdin ~windows:Platform.Terminal.Raw_no_isig
        (fun original ->
          {
            original with
            Unix.c_icanon = false;
            c_echo = false;
            c_isig = false;
            c_ixon = false;
            c_icrnl = false;
            c_opost = false;
            c_vmin = 1;
            c_vtime = 0;
          })
    in
    let restore () =
      Platform.Terminal.restore term_mode;
      print_string "\027[?1049l\027[?25h";
      flush stdout
    in
    Platform.Terminal.apply term_mode;
    print_string "\027[?1049h";
    let exit_code = ref 0 in
    (try
       let rec loop () =
         let width, height = terminal_size () in
         print_string "\027[H";
         print_string (render ~width ~height !state);
         (* cursor back into the prompt input line *)
         let prompt_row = height - 3 in
         let padding = if width < 44 then 1 else 2 in
         let col =
           1 + padding
           + (if !state.input = "" then 0 else text_width !state.input)
           + 1
         in
         Printf.printf "\027[%d;%dH" prompt_row col;
         flush stdout;
         let next, action = step !state (read_key Unix.stdin) in
         state := next;
         match action with Exit -> () | Continue | Submit _ -> loop ()
       in
       loop ()
     with e ->
       restore ();
       raise e);
    restore ();
    !exit_code
  end
