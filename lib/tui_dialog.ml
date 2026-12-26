(* TUI command palette and select dialogs mirroring opencode.
   Evidence: packages/tui/src/component/command-palette.tsx,
   component/dialog-{model,agent,session-list}.tsx,
   ui/dialog.tsx (inset 3, list inset 4, widths 60/88/116,
   top gap height/4, header esc), ui/dialog-select.tsx
   (fuzzysort keys title/category/searchText, title weight 2,
   category headers, current marker, selected bar, wrap movement,
   page +-10, No results found / No items available),
   config/keybind.ts (leader ctrl+x, command.palette.show ctrl+p,
   dialog.select.prev up/ctrl+p, next down/ctrl+n, pageup/pagedown,
   home/end, submit return), config/index.tsx (new-designs on
   unless turned off, so search-in-title is the default look). *)

type kind = Commands | Model | Agent | Sessions

type item = {
  value : string;
  title : string;
  description : string option;
  description_spans : (string * Tui_theme.color option) list option;
      (* ui/select.rs description spans with per-span colors
         (automations columns); None = plain description *)
  no_truncate : bool;
      (* ui/select.rs option.truncate = None: title not cut to 61 *)
  search_description : string option;
  footer : string option;
  search_footer : string option;
  category : string option;
  search_text : string;
  current : bool;
  disabled : bool;
  suggested : bool;
  footer_fg : Tui_theme.color option;
      (* ui/select.rs footer_fg: the footer's own color, kept on
         the highlighted row too (favorite marker, automation
         tone); footer_color below drops on the active row *)
  footer_danger : bool; (* footerColor = feedback error (usage limits) *)
  footer_selected_only : bool; (* usage model rows: footer on selected only *)
  details : string list; (* muted lines under the row *)
  detail : string option; (* reserved detail area below the list *)
  gutter : string option; (* marker cell glyph (connect check) *)
  footer_warning : bool; (* footerColor = feedback warning *)
  footer_success : bool; (* footerColor = feedback success (mcp connected) *)
  footer_info : bool; (* footerColor = feedback info (plugins update available) *)
  footer_bold : bool; (* footer span TextAttributes.BOLD (mcp connected) *)
  footer_overhang : int; (* footerOverhang: cells into right padding *)
  row_bg : Tui_theme.color option; (* activeBackground override *)
  row_fg : Tui_theme.color option; (* activeColor override *)
  search_category : string option; (* dialog-model search key: provider/Free *)
  free : bool; (* model-options isFreeModel, search re-sort *)
  favorite_priority : bool;
      (* dialog-model favoritesAtOpen snapshot: search priority
         does not change when ctrl+f toggles a favorite in place *)
  recent_rank : int option;
      (* dialogs/model.rs Row.recent: search tier tie-break *)
  order_rank : int option;
      (* dialogs/model.rs catalog position: final search tie-break *)
  model_variants : string list;
      (* dialogs/model.rs Row.variants: variant ids a search word
         can name (`astra high`) *)
  picked_variant : string option;
      (* dialogs/model.rs Catalog.picked: the variant this search
         result's Enter sets with the model *)
  model_hidden : string option;
      (* dialogs/model.rs collapsed: an older version hidden under
         its group's `+N more` row until the group expands;
         the value is the group category *)
  model_more : string option;
      (* dialogs/model.rs collapsed: the muted `+N more` row of
         this group category; Enter expands the group *)
  model_pinned : bool;
      (* dialogs/model.rs section(): a Favorites/Recent copy, as
         opposed to the catalog row -- a provider literally named
         "Favorites" or "Recent" still searches *)
  model_identity : (string * string) option;
      (* dialogs/model.rs Row.value is a Model struct: the search
         keys and tier read provider_id/model_id as fields, so a
         provider id holding "/" does not split into the model id
         the way the joined row value would *)
  title_muted : bool;
      (* ui/select.rs title spans in text.muted (the `+N more` row) *)
  title_width : int option;
      (* ui/select.rs SelectOption.title_width: shown_title cut *)
  truncate_left : bool;
      (* ui/select.rs Truncate::Left (worktree paths keep the tail) *)
  title_spans : (string * Tui_theme.color option) list option;
      (* ui/select.rs SelectOption.title_spans: when present they
         replace the shown title wholesale -- no title_width cut
         (the row clips overflow instead), their own breaks count
         for the row height, and a span's own color stays on the
         highlighted row (worktrees deleting/removing rows and the
         muted subdirectory suffix) *)
  choice_footer : bool;
      (* ui/select.rs SelectOption.choice: the footer is a choice
         value, whose line breaks never count for the row height
         (settings/export rows) *)
}

let make_item ?description ?description_spans ?(no_truncate = false)
    ?search_description ?footer ?search_footer ?category
    ?(search_text = "") ?(current = false) ?(disabled = false)
    ?(suggested = false) ?footer_fg ?(footer_danger = false)
    ?(footer_selected_only = false) ?(details = []) ?detail ?gutter
    ?(footer_warning = false) ?(footer_success = false)
    ?(footer_bold = false) ?(footer_info = false) ?(footer_overhang = 0) ?row_bg ?row_fg
    ?search_category
    ?(free = false) ?(favorite_priority = false) ?recent_rank ?order_rank
    ?(model_variants = []) ?picked_variant ?model_hidden ?model_more
    ?(model_pinned = false) ?model_identity
    ?(title_muted = false) ?title_width ?(truncate_left = false)
    ?title_spans ?(choice_footer = false)
    ~value ~title () =
  {
    value;
    title;
    description;
    description_spans;
    no_truncate;
    search_description;
    footer;
    search_footer;
    category;
    search_text;
    current;
    disabled;
    suggested;
    footer_fg;
    footer_danger;
    footer_selected_only;
    details;
    detail;
    gutter;
    footer_warning;
    footer_success;
    footer_info;
    footer_bold;
    footer_overhang;
    row_bg;
    row_fg;
    search_category;
    free;
    favorite_priority;
    recent_rank;
    order_rank;
    model_variants;
    picked_variant;
    model_hidden;
    model_more;
    model_pinned;
    model_identity;
    title_muted;
    title_width;
    truncate_left;
    title_spans;
    choice_footer;
  }

type size = Medium | Large | Xlarge

(* ui/dialog.tsx dialogWidth *)
let dialog_width = function Medium -> 60 | Large -> 88 | Xlarge -> 116

let dialog_inset = 3
let dialog_list_inset = dialog_inset + 1

type state = {
  kind : kind;
  title : string;
  title_placeholder : string;
  options : item list;
  filter : string;
  selected : int;
  current : string option;
  current_identity : (string * string) option;
      (* dialogs/model.rs Row.value is a Model struct, not the
         joined "provider/model" string: when the current model
         is known as a pair, focus, the current marker and the
         filter-clear reselection compare the pair, so "a/b"+"c"
         and "a"+"b/c" (one joined value) stay distinct rows.
         [current] still carries the joined spelling for the
         generic string paths *)
  flat : bool;
  filter_threshold : float;
  size : size;
  footer_actions : (string * string) list; (* title, key label *)
  footer_secondary : int; (* leading actions on the left (selection none) *)
  navigated : bool; (* false until move/filter: initial current centered *)
  move_fired : bool; (* ui/select.rs move_index ran on the last step:
                        on_move fires even when the row does not change
                        (single-row wrap, home at the top, filter to
                        the same first row), so delete confirms disarm *)
  scroll_offset : int; (* scrollbox view offset, in entry rows *)
  scroll_reveal : bool; (* home/end and options refreshes reveal the
                           selection minimally; wheel/hover scroll
                           the view alone *)
  scroll_center : bool; (* dialog-select.tsx move/moveSection and the
                           filter effect scrollToSelection(center=true):
                           the selected row stays mid-list (clamped);
                           sync_scroll consumes it into scroll_offset *)
  selection_memory :
    (string * string option * (string * string) option) option;
      (* ui/select.rs State.selection: the last row move_index
         landed on, by value and category (and, for model rows,
         by the provider/model pair, since the joined value can
         name two models). A filter with no match
         leaves it standing (the selected index stands too), so
         clearing the filter keeps that row by value under
         preserveSelection / a focus target instead of clamping
         the index of a list that showed nothing *)
  description : string option; (* muted line under the title *)
  search_in_title : bool;
  render_filter : bool;
  mask_filter : bool; (* secret prompt: fixed-length stars *)
  multiline_filter : bool; (* prompt textbox: one entry per line *)
  filter_cursor : int; (* prompt edit cursor, byte offset *)
  body_scroll : int; (* alert/confirm body scroll, lines *)
  locked : bool; (* ui/select.rs locked: no move/submit/filter/action *)
  empty_view : string option; (* replaces "No items available" *)
  no_match_view : string option; (* replaces "No results found" *)
  empty_error : bool; (* empty view in feedback-error color *)
  skip_filter : bool; (* DialogSelect skipFilter: caller searches *)
  focus_current : bool; (* DialogSelect focusCurrent (default true):
                           clearing the filter reselects current *)
  focus_target : string option; (* ui/select.rs focusTarget:
                           selected on open and when the filter
                           clears, without the current marker *)
  preserve_selection : bool; (* ui/select.rs preserveSelection:
                           an options refresh / filter clear keeps
                           the selected row by value *)
  section_navigation : bool; (* DialogSelect sectionNavigation:
                                alt+up/down jump between categories *)
  buttons : string list; (* DialogButtons row, active = selected *)
  footer_text : string option; (* muted footer line *)
  hide_list : bool; (* alert/confirm/prompt body, no select list *)
  centered : bool; (* ui/dialog.tsx centered: justifyContent center *)
  clipped_description_detail : bool; (* DialogSelect
    clippedDescriptionDetail: a selected row whose description
    clips on the row shows it in the detail area *)
  fit : bool; (* ui/dialog.tsx fit: raise top gap, then tight *)
  new_designs : bool; (* config useNewDesigns: on unless turned off *)
  model_expanded : string list;
      (* dialogs/model.rs Catalog.expanded: model groups whose
         older versions show; kept while the dialog is open *)
  free_models : bool;
      (* dialogs/free_models.rs: the no-connection picker, whose
         search reads titles only; not the title text, which the
         i18n catalog translates *)
  model_favorites_at_open : (string * string) list option;
      (* dialogs/model.rs favorites_at_open (cx.keep) and
         dialogs/free_models.rs favorites: favoriting does not
         reorder the list until the dialog is reopened, so a
         refresh rebuild keeps the Favorites section, the Recent
         exclusion, the search priority and the free-model order
         of the open-time snapshot; the marker and footer title
         still read the current favorites. None on non-model
         dialogs; Some [] is a real empty snapshot *)
  model_recent_at_open : (string * string) list option;
      (* dialogs/free_models.rs recent: the free picker's recent
         order is also captured at open (the connected catalog
         re-reads recents on every rebuild) *)
  empty_spinner : bool;
      (* dialogs/model.rs empty view while discovering: a spinner
         glyph and gap before the empty text (motion/spinner.rs),
         never on the no-match text *)
  connect_active_accounts : string list;
      (* dialogs/integration build_manage built.1: the
         active_accounts list (first credential id per member,
         duplicates kept) as it stood when the manage-accounts
         dialog was built. A catalog change refreshes in place
         while it stands and reopens when it changes; the rows'
         current markers cannot stand in for it, since a
         duplicate row carrying an active id is marked too.
         Empty on other dialogs. *)
  theme : Tui_theme.t;
  color_enabled : bool;
}

(* dialog-select.tsx: flat is the grouped order (categories in
   first-seen order, items keep order within a category); the
   selected index addresses that order, and disabled options are
   already removed. *)
let group_order items =
  let order = ref [] in
  let table : (string, item list ref) Hashtbl.t = Hashtbl.create 64 in
  List.iter
    (fun (item : item) ->
      let category = Option.value item.category ~default:"" in
      match Hashtbl.find_opt table category with
      | Some items -> items := item :: !items
      | None ->
          order := category :: !order;
          Hashtbl.add table category (ref [ item ]))
    items;
  List.rev !order
  |> List.concat_map (fun category ->
         List.rev !(Hashtbl.find table category))

(* dialogs/model.rs collapsed: without a search, a group's older
   versions hide under its `+N more` row until the group expands;
   expanding drops the `+N more` row and lists them in place. *)
let model_collapsed_visible expanded items =
  List.filter
    (fun (item : item) ->
      match item.model_hidden with
      | Some category -> List.mem category expanded
      | None -> (
          match item.model_more with
          | Some category -> not (List.mem category expanded)
          | None -> true))
    items

let create ?(flat = false) ?(filter_threshold = 0.0) ?current
    ?current_identity ?(size = Medium)
    ?(footer_actions = []) ?(footer_secondary = 0) ?description ?(search_in_title = false) ?(render_filter = true)
    ?empty_view ?no_match_view ?(empty_error = false) ?(skip_filter = false)
    ?(focus_current = true) ?focus_target ?(preserve_selection = false)
    ?(section_navigation = false) ?(locked = false)
    ?(mask_filter = false) ?(multiline_filter = false)
    ?(buttons = []) ?footer_text ?(hide_list = false) ?(centered = false)
    ?(fit = false) ?(clipped_description_detail = false)
    ?(new_designs = true) ?(model_expanded = []) ?(free_models = false)
    ?model_favorites_at_open ?model_recent_at_open
    ?(empty_spinner = false) ?(connect_active_accounts = [])
    ?(theme = Tui_theme.default)
    ?(color_enabled = true) ~kind ~title ~title_placeholder options =
  let selected =
    if not focus_current then 0
    else
      let visible =
        group_order
          (model_collapsed_visible model_expanded
             (List.filter (fun item -> not item.disabled) options))
      in
      let rec find matches index = function
        | [] -> 0
        | item :: rest ->
            if matches item then index else find matches (index + 1) rest
      in
      match focus_target with
      | Some value -> find (fun item -> item.value = value) 0 visible
      | None -> (
          match current_identity with
          | Some identity ->
              find (fun item -> item.model_identity = Some identity) 0
                visible
          | None -> (
              match current with
              | None -> 0
              | Some value ->
                  find (fun item -> item.value = value) 0 visible))
  in
  {
    kind;
    title;
    title_placeholder;
    options;
    filter = "";
    selected;
    current;
    current_identity;
    flat;
    filter_threshold;
    size;
    footer_actions;
    footer_secondary;
    navigated = false;
    move_fired = false;
    scroll_offset = 0;
    scroll_reveal = true;
    scroll_center = false;
    selection_memory = None;
    description;
    search_in_title;
    render_filter;
    mask_filter;
    multiline_filter;
    filter_cursor = 0;
    body_scroll = 0;
    locked;
    empty_view;
    no_match_view;
    empty_error;
    skip_filter;
    focus_current;
    focus_target;
    preserve_selection;
    section_navigation;
    buttons;
    footer_text;
    hide_list;
    centered;
    fit;
    clipped_description_detail;
    new_designs;
    model_expanded;
    free_models;
    model_favorites_at_open;
    model_recent_at_open;
    empty_spinner;
    connect_active_accounts;
    theme;
    color_enabled;
  }

(* --- fuzzy filtering (dialog-select.tsx: fuzzysort.go over
   title/category/searchText, scoreFn title*2 + category +
   searchText, threshold filterThreshold; needle lowercased). --- *)

let fuzzy_score needle haystack = Fuzzy.single_score needle haystack

let visible_scored needle threshold items =
  let arr = Array.of_list items in
  Fuzzy.go ~threshold
    ~keys:(fun (item : item) ->
      [ Some item.title; item.category; Some item.search_text ])
    ~score_fn:(fun scores _combined _index ->
      match scores with
      | [ title; category; search ] -> (title *. 2.0) +. category +. search
      | _ -> 0.0)
    (String.lowercase_ascii needle) items
  |> List.map (fun i -> arr.(i))

(* command-palette.tsx: no filter shows Suggested first (duplicated),
   then all commands grouped; filtering flattens. *)
let is_setting_option item =
  String.length item.value > 8 && String.sub item.value 0 8 = "setting:"

(* dialogs/model.rs tier/unversioned read Rust
   char::is_alphanumeric: Unicode letters and numbers, so a
   multibyte punctuation mark (an em dash, a middle dot) is a
   separator, not a word character. The ranges below cover the
   punctuation/symbol blocks; letters and digits outside them
   (CJK, accented Latin, other scripts) stay alphanumeric.
   Inside those blocks the number forms still count (the
   superscripts and fractions, roman and circled numerals),
   and the format/space characters outside them do not (a
   no-break space, a byte-order mark, variation selectors).
   The letter/number ranges inside the excluded blocks count
   too: letterlike symbols (double-struck and script letters,
   alef, information source), negative circled and dingbat
   numbers, the vertical tilde, iteration and Hangzhou marks
   in the CJK symbols block, and the digit-full-stop forms;
   the vertical presentation forms are punctuation and do
   not. *)
let is_unicode_alphanumeric cp =
  (cp >= 0x30 && cp <= 0x39)
  || (cp >= 0x41 && cp <= 0x5A)
  || (cp >= 0x61 && cp <= 0x7A)
  || List.mem cp
       [ 0xB2; 0xB3; 0xB9; 0xBC; 0xBD; 0xBE; 0x2070; 0x2071; 0x207F; 0x24EA;
         0x2102; 0x2107; 0x2115; 0x2124; 0x2126; 0x2128; 0x214E; 0x2E2F ]
  || (cp >= 0x2074 && cp <= 0x2079)
  || (cp >= 0x2080 && cp <= 0x2089)
  || (cp >= 0x2090 && cp <= 0x209C)
  || (cp >= 0x210A && cp <= 0x2113)
  || (cp >= 0x2119 && cp <= 0x211D)
  || (cp >= 0x212A && cp <= 0x212D)
  || (cp >= 0x212F && cp <= 0x2139)
  || (cp >= 0x213C && cp <= 0x213F)
  || (cp >= 0x2145 && cp <= 0x2149)
  || (cp >= 0x2150 && cp <= 0x215F)
  || (cp >= 0x2160 && cp <= 0x2189)
  || (cp >= 0x2460 && cp <= 0x249B)
  || (cp >= 0x24EB && cp <= 0x24FF)
  || (cp >= 0x2776 && cp <= 0x2793)
  || (cp >= 0x3005 && cp <= 0x3007)
  || (cp >= 0x3021 && cp <= 0x3029)
  || (cp >= 0x3031 && cp <= 0x3035)
  || (cp >= 0x3038 && cp <= 0x303C)
  || (cp >= 0x1F100 && cp <= 0x1F10C)
  || (cp >= 0x80
      && not
           (cp = 0xA0
            || (cp >= 0xA1 && cp <= 0xBF && cp <> 0xAA && cp <> 0xB5
                && cp <> 0xBA)
            || cp = 0xD7 || cp = 0xF7 || cp = 0x61C || cp = 0x6DD
            || cp = 0x70F || cp = 0x890 || cp = 0x891 || cp = 0x8E2
            || cp = 0x1680 || cp = 0x180E
            || (cp >= 0x2000 && cp <= 0x2BFF)
            || (cp >= 0x2E00 && cp <= 0x2E7F)
            || (cp >= 0x3000 && cp <= 0x303F)
            || (cp >= 0xFE00 && cp <= 0xFE0F)
            || (cp >= 0xFE10 && cp <= 0xFE1F)
            || (cp >= 0xFE30 && cp <= 0xFE6F)
            || cp = 0xFEFF
            || (cp >= 0xFF01 && cp <= 0xFF0F)
            || (cp >= 0xFF1A && cp <= 0xFF20)
            || (cp >= 0xFF3B && cp <= 0xFF40)
            || (cp >= 0xFF5B && cp <= 0xFF65)
            || (cp >= 0xFFF0 && cp <= 0xFFFF)
            || (cp >= 0x1F000 && cp <= 0x1FAFF)))

(* util/path.rs Flavor::basename (Node path.basename): trailing
   separators drop and the last segment stands; the Windows
   flavour also splits on backslashes and drops a drive prefix,
   so "C:\\work\\app\\" reads "app" and "C:" reads "". The
   palette session label and the open/session screens read
   directory basenames through it, so a Windows directory does
   not label its row with the whole path. *)
let basename_of_path ~windows path =
  let is_sep c = c = '/' || (windows && c = '\\') in
  let path =
    if
      windows && String.length path >= 2
      && ((path.[0] >= 'a' && path.[0] <= 'z')
         || (path.[0] >= 'A' && path.[0] <= 'Z'))
      && path.[1] = ':'
    then String.sub path 2 (String.length path - 2)
    else path
  in
  let stop = ref (String.length path) in
  while !stop > 0 && is_sep path.[!stop - 1] do
    decr stop
  done;
  if !stop = 0 then ""
  else
    let rec rindex index =
      if index < 0 then None
      else if is_sep path.[index] then Some index
      else rindex (index - 1)
    in
    match rindex (!stop - 1) with
    | Some index -> String.sub path (index + 1) (!stop - index - 1)
    | None -> String.sub path 0 !stop

(* Rust str::eq_ignore_ascii_case: ASCII letters fold, every
   other byte must match exactly (UTF-8 continuation bytes are
   never ASCII, so bytewise is charwise) *)
let eq_ignore_ascii_case a b =
  String.length a = String.length b
  &&
  let rec go i =
    i >= String.length a
    || (Char.lowercase_ascii a.[i] = Char.lowercase_ascii b.[i]
       && go (i + 1))
  in
  go 0

let visible_options_uncached (state : state) =
  let enabled = List.filter (fun item -> not item.disabled) state.options in
  let ordered items =
    if state.flat && state.filter <> "" then items else group_order items
  in
  if state.skip_filter || not state.render_filter then ordered enabled
  else if state.filter = "" then
    ordered
      (
    match state.kind with
    | Commands ->
        let rank item =
          match item.value with
          | "session.list" -> 0
          | "session.new" -> 1
          | "model.list" -> 2
          | "provider.connect" -> 3
          | "opencode.settings" -> 4
          | _ -> 5
        in
        let suggested =
          enabled
          |> List.filter (fun item -> item.suggested)
          |> List.stable_sort (fun a b -> compare (rank a) (rank b))
          |> List.map (fun item ->
                 {
                   item with
                   value = "suggested:" ^ item.value;
                   category = Some "Suggested";
                 })
        in
        suggested
        @ List.filter
            (fun item ->
              (not (is_setting_option item))
              && not
                   (item.category = Some (I18n.tr "Session")
                   && String.length item.value > 8
                   && String.sub item.value 0 8 = "session:"))
            enabled
    | Model -> model_collapsed_visible state.model_expanded enabled
    | Agent | Sessions -> enabled)
  else if state.kind = Model then
    (* dialogs/model.rs Catalog::search/options: needle trimmed;
       empty needle is the unfiltered sections. Search runs over
       the provider rows once (Favorites/Recent copies do not
       repeat), keys title/category/model id/provider id; a
       query with "/" also matches provider before the first
       slash against title/model id after it (empty side matches
       every row). Results rank by tier (provider named, title
       word starts, squashed title contains, other), then
       favorites at open, recent position, list order.
       dialogs/free_models.rs: title only, favorites first over
       fuzzy order. *)
    (* dialogs/model.rs options: query.trim() is Rust whitespace;
       a whitespace-only query lists the sections collapsed, with
       the provider inline (search description/footer) *)
    let needle = Fuzzy.trim_rust state.filter in
    if needle = "" then
      ordered (model_collapsed_visible state.model_expanded enabled)
    else
      let free_dialog = state.free_models in
      let rows =
        if free_dialog then enabled
        else
          (* dialogs/model.rs Catalog::search runs over the catalog
             rows only: Favorites/Recent copies never repeat (a
             deprecated favorite has no catalog row and does not
             search), the `+N more` rows are not models, and a
             search lists every version, collapsed or not *)
          List.filter
            (fun item -> item.model_more = None && not item.model_pinned)
            enabled
      in
      let arr = Array.of_list rows in
      let split_value (item : item) =
        match item.model_identity with
        | Some identity -> identity
        | None -> (
            match String.index_opt item.value '/' with
            | Some i ->
                ( String.sub item.value 0 i,
                  String.sub item.value (i + 1)
                    (String.length item.value - i - 1) )
            | None -> ("", item.value))
      in
      let provider_name item =
        Option.value item.search_description ~default:""
      in
      let keys item =
        let provider_id, model_id = split_value item in
        [
          Some item.title;
          (match item.search_category with
           | Some _ as category -> category
           | None -> item.search_description);
          Some model_id;
          Some provider_id;
        ]
      in
      let go search score_fn =
        Fuzzy.go ~threshold:0.0 ~keys ~score_fn
          (String.lowercase_ascii search) rows
      in
      let matches, picked =
        if free_dialog then
          (* dialogs/free_models.rs options: fuzzysort returns
             equal scores in heap order, so matches re-sort by
             score, then server order (order_rank), and only then
             favorites-at-open first (stable). Recent order does
             not rank a search. *)
          let scores = Array.make (List.length rows) 0.0 in
          ( Fuzzy.go ~threshold:0.0
              ~keys:(fun (item : item) -> [ Some item.title ])
              ~score_fn:(fun key_scores _combined index ->
                match key_scores with
                | [ score ] ->
                    scores.(index) <- score;
                    score
                | _ -> 0.0)
              (String.lowercase_ascii needle) rows
            |> List.sort (fun a b ->
                   match
                     compare
                       (not arr.(a).favorite_priority)
                       (not arr.(b).favorite_priority)
                   with
                   | 0 -> (
                       match compare scores.(b) scores.(a) with
                       | 0 ->
                           compare
                             (Option.value arr.(a).order_rank ~default:a)
                             (Option.value arr.(b).order_rank ~default:b)
                       | other -> other)
                   | other -> other),
            None )
        else
          let search_found needle =
            match String.index_opt needle '/' with
            | None ->
                go needle (fun _scores combined _index -> combined)
            | Some slash ->
                let provider =
                  Fuzzy.trim_rust (String.sub needle 0 slash)
                in
                let model =
                  Fuzzy.trim_rust
                    (String.sub needle (slash + 1)
                       (String.length needle - slash - 1))
                in
                let whole =
                  go needle (fun scores _combined _index ->
                      match scores with
                      | [ _; _; model_id; _ ] -> model_id
                      | _ -> 0.0)
                in
                let of_provider =
                  if provider = "" then
                    List.mapi (fun index _ -> index) rows
                  else
                    Fuzzy.go ~threshold:0.0
                      ~keys:(fun (item : item) ->
                        [
                          Some (provider_name item);
                          Some (fst (split_value item));
                        ])
                      ~score_fn:(fun _scores combined _index -> combined)
                      (String.lowercase_ascii provider) rows
                in
                let by_parts =
                  if model = "" then of_provider
                  else
                    let of_provider_set =
                      Array.make (List.length rows) false
                    in
                    List.iter
                      (fun index -> of_provider_set.(index) <- true)
                      of_provider;
                    go model (fun scores _combined index ->
                        if of_provider_set.(index) then
                          match scores with
                          | [ title; _; model_id; _ ] ->
                              max title model_id
                          | _ -> 0.0
                        else 0.0)
                in
                List.sort_uniq compare (whole @ by_parts)
          in
          (* dialogs/model.rs variant_search: in a search of several
             words, the first word that equals a variant id (case
             aside) of the models the other words find names that
             variant; Enter sets it with the model. The tier ranking
             then runs on the remaining words. *)
          let found, picked, needle =
            let words = Fuzzy.split_rust_whitespace needle in
            let variant_search =
              if List.length words < 2 then None
              else
                let rec try_word at = function
                  | [] -> None
                  | word :: rest_words ->
                      let rest =
                        words
                        |> List.filteri (fun i _ -> i <> at)
                        |> String.concat " "
                      in
                      (* dialogs/model.rs variant_search: the word
                         matches a variant id eq_ignore_ascii_case
                         -- ASCII folds, every other character
                         must match exactly -- and the picked name
                         is word.to_lowercase() in full Unicode,
                         so a word like "hİgh" finds the variant
                         "HİGH" for the list but then names no
                         variant on Enter, its lowercase having
                         expanded İ past the id *)
                      let found =
                        search_found rest
                        |> List.filter (fun index ->
                               List.exists
                                 (fun variant ->
                                   eq_ignore_ascii_case variant word)
                                 arr.(index).model_variants)
                      in
                      if found <> [] then
                        Some (found, Fuzzy.lowercase_string word, rest)
                      else try_word (at + 1) rest_words
                in
                try_word 0 words
            in
            match variant_search with
            | Some (found, variant, rest) -> (found, Some variant, rest)
            | None -> (search_found needle, None, needle)
          in
          let search =
            (match String.index_opt needle '/' with
             | Some slash ->
                 Fuzzy.trim_rust
                   (String.sub needle (slash + 1)
                      (String.length needle - slash - 1))
             | None -> needle)
            |> Fuzzy.lowercase_string
          in
          let tier (item : item) =
            let provider_id, _ = split_value item in
            let starts text =
              let text = Fuzzy.lowercase_string text in
              String.length text >= String.length search
              && String.sub text 0 (String.length search) = search
            in
            if starts (provider_name item) || starts provider_id then 0
            else
              let title = Fuzzy.lowercase_string item.title in
              let words =
                (* dialogs/model.rs tier: title words split on
                   chars that are neither alphanumeric nor '.' *)
                let cps = Fuzzy.codepoints title in
                let word_of cps =
                  let buf = Buffer.create 16 in
                  List.iter (Fuzzy.encode_cp buf) cps;
                  Buffer.contents buf
                in
                let rec split acc word = function
                  | [] ->
                      List.rev
                        (if word = [] then acc
                         else word_of (List.rev word) :: acc)
                  | cp :: rest ->
                      if is_unicode_alphanumeric cp || cp = 0x2E then
                        split acc (cp :: word) rest
                      else if word = [] then split acc [] rest
                      else
                        split (word_of (List.rev word) :: acc) [] rest
                in
                split [] [] cps
              in
              let parts = Fuzzy.split_rust_whitespace search in
              if
                starts item.title
                || (parts <> []
                    && List.for_all
                         (fun part ->
                           List.exists
                             (fun word ->
                               String.length word >= String.length part
                               && String.sub word 0 (String.length part)
                                  = part)
                             words)
                         parts)
              then 1
              else
                let squash text =
                  let buffer = Buffer.create (String.length text) in
                  Fuzzy.lowercase_string text |> Fuzzy.codepoints
                  |> List.iter (fun cp ->
                         if is_unicode_alphanumeric cp then
                           Fuzzy.encode_cp buffer cp);
                  Buffer.contents buffer
                in
                let haystack = squash item.title in
                let needle_squashed = squash search in
                let rec contains index =
                  index + String.length needle_squashed
                    <= String.length haystack
                  && (String.sub haystack index
                        (String.length needle_squashed)
                      = needle_squashed
                      || contains (index + 1))
                in
                (* dialogs/model.rs tier: squash(title).contains(
                   squash(search)) -- a punctuation-only search
                   squashes to "", which every title contains *)
                if contains 0 then 2 else 3
          in
          ( found
            |> List.map (fun index ->
                   let item = arr.(index) in
                   ( tier item,
                     not item.favorite_priority,
                     Option.value item.recent_rank ~default:max_int,
                     Option.value item.order_rank ~default:index,
                     index ))
            |> List.sort compare
            |> List.map (fun (_, _, _, _, index) -> index),
            picked )
      in
      List.map
        (fun i ->
          let item = arr.(i) in
          match picked with
          | None -> item
          | Some variant ->
              (* the variant id as the model spells it, found
                 eq_ignore_ascii_case against the lowercased word *)
              let named =
                List.find_opt
                  (fun id -> eq_ignore_ascii_case id variant)
                  item.model_variants
              in
              { item with picked_variant = named })
        matches
  else
    (* dialog-select.tsx flat() is the grouped flatten of the
       fuzzy results: a non-flat list regroups the scored rows by
       category (first-seen in score order), so the selected
       index, the rendered rows and section jumps all address
       that order, not the raw score order. Only a flattened
       list (flat && filtering) keeps score order. *)
    ordered (visible_scored state.filter state.filter_threshold enabled)

(* One-slot memo for large option lists: a frame asks for
   visible_options many times (layout, entries, detail,
   first-current, step), and with a filter each ask fuzzy-
   scored every option again -- seconds per keystroke on a
   13.5k-entry git panel. The key is the physical options
   list (shared across state copies as selection/filter
   change) plus every field the computation reads. Only
   large lists cache, so small dialogs retain nothing. *)
let visible_options_cache :
    (item list * string * bool * kind * bool * bool * float
     * string list * bool * string * item list)
    option
    ref =
  ref None

let visible_options (state : state) =
  if List.length state.options <= 500 then
    visible_options_uncached state
  else
    match !visible_options_cache with
    | Some
        ( options,
          filter,
          flat,
          kind,
          skip_filter,
          render_filter,
          threshold,
          model_expanded,
          free_models,
          session_label,
          result )
      when options == state.options && filter = state.filter
           && flat = state.flat && kind = state.kind
           && skip_filter = state.skip_filter
           && render_filter = state.render_filter
           && threshold = state.filter_threshold
           && model_expanded == state.model_expanded
           && free_models = state.free_models
           && session_label = I18n.tr "Session" ->
        result
    | _ ->
        let result = visible_options_uncached state in
        visible_options_cache :=
          Some
            ( state.options,
              state.filter,
              state.flat,
              state.kind,
              state.skip_filter,
              state.render_filter,
              state.filter_threshold,
              state.model_expanded,
              state.free_models,
              I18n.tr "Session",
              result );
        result

let selected_option (state : state) =
  let options = visible_options state in
  if options = [] then None
  else
    Some
      (List.nth options
         (max 0 (min state.selected (List.length options - 1))))

(* dialog-select.tsx empty/noMatch views: a filter with no hits
   shows the no-match view even when an empty view is set. *)
let empty_message (state : state) =
  if state.render_filter && state.filter <> "" then
    Option.value state.no_match_view ~default:"No results found"
  else Option.value state.empty_view ~default:"No items available"

(* --- constructors mirroring each dialog --- *)

type command = {
  id : string;
  title : string;
  group : string;
  description : string option;
  shortcut : string;
  suggested : bool;
  palette : bool;
  (* plugin keymap layer fields; builtins are base/priority 0 *)
  enabled : bool;
  bind_disabled : bool;
  layer_mode : string;
  layer_priority : int;
  layer_enabled : bool;
  layer_target_active : bool;
  key_only : bool; (* layer bindings entry: keys, no palette row *)
}

let make_command ?description ?(shortcut = "") ?(suggested = false)
    ?(palette = true) ?(enabled = true) ?(bind_disabled = false)
    ?(layer_mode = "base") ?(layer_priority = 0) ?(layer_enabled = true)
    ?(layer_target_active = true) ?(key_only = false) ~id ~title ~group () =
  {
    id;
    title;
    group;
    description;
    shortcut;
    suggested;
    palette;
    enabled;
    bind_disabled;
    layer_mode;
    layer_priority;
    layer_enabled;
    layer_target_active;
    key_only;
  }

(* app.tsx appCommands palette-visible entries and keybind.ts shortcuts.
   command.palette.show itself is excluded from the palette. *)
let default_commands =
  let cmd ?description ?(shortcut = "") ?(suggested = false)
      ?(palette = true) id title group =
    make_command ?description ~shortcut ~suggested ~palette ~id ~title
      ~group ()
  in
  [
    (* order observed in the original palette (home): category
       first-seen order VCS, System, Help, Session, Prompt, Agent,
       Integration; Suggested duplicates model/connect/settings *)
    cmd "diff.open" (I18n.tr "Open diff viewer") "VCS";
    cmd "stats.open" (I18n.tr "Usage statistics") (I18n.tr "System");
    cmd "plugins.list" (I18n.tr "Plugins") (I18n.tr "System");
    cmd "opencode.highlights" "Show release highlights" (I18n.tr "System");
    cmd ~suggested:true "opencode.settings" (I18n.tr "Open settings") (I18n.tr "System");
    cmd ~shortcut:"ctrl+x s" "opencode.status" (I18n.tr "View status") (I18n.tr "System");
    cmd "opencode.update" (I18n.tr "Update OpenCode") (I18n.tr "System");
    cmd "server.pair" "Pair device" (I18n.tr "System");
    cmd "service.restart" (I18n.tr "Restart service") (I18n.tr "System");
    cmd "location.reload" (I18n.tr "Reload configuration") (I18n.tr "System");
    cmd "opencode.debug" (I18n.tr "View debug info") (I18n.tr "System");
    (* cli-rs app.rs: automations.list, palette + /automations *)
    cmd "automations.list" (I18n.tr "Automations") (I18n.tr "System");
    cmd "theme.switch" (I18n.tr "Switch theme") (I18n.tr "System");
    cmd "docs.open" (I18n.tr "Open docs") (I18n.tr "System");
    cmd ~shortcut:"ctrl+c,ctrl+d,ctrl+x q" "app.exit" (I18n.tr "Exit the app")
      (I18n.tr "System");
    cmd "app.console" (I18n.tr "Toggle console") (I18n.tr "System");
    cmd
      ~description:
        "One-shot answer from the session's context without adding to \
         the conversation"
      "session.aside" (I18n.tr "Ask a side question") (I18n.tr "Session");
    cmd ~shortcut:"ctrl+x e" "prompt.editor" "Open editor" (I18n.tr "Session");
    (* cli-rs dialogs/working_directory.rs: palette-only, opens
       the working-directory path menu *)
    cmd "workspace.directory" "Working directory" (I18n.tr "Session");
    cmd "session.move" (I18n.tr "Manage workspaces") (I18n.tr "Session");
    cmd ~shortcut:"ctrl+x l" "session.list" "Switch session" (I18n.tr "Session");
    cmd ~shortcut:"ctrl+x n" "session.new" (I18n.tr "New session") (I18n.tr "Session");
    cmd "session.clear" (I18n.tr "Clear session") (I18n.tr "Session");
    cmd ~shortcut:"ctrl+o" "open.menu" "Open session or project" (I18n.tr "Session");
    cmd ~shortcut:"ctrl+x w" "session.tab.close" (I18n.tr "Close tab") (I18n.tr "Session");
    cmd ~shortcut:"ctrl+shift+t" "session.tab.reopen" "Reopen closed tab"
      (I18n.tr "Session");
    cmd ~shortcut:"ctrl+x enter" "prompt.queue" "Queue prompt" "Prompt";
    (* prompt/index.tsx: enabled only while editor context is
       attached (gated in command_palette) *)
    cmd "prompt.editor_context.clear" "Remove editor context" "Prompt";
    (* prompt/index.tsx: enabled only with image/media attachments;
       title follows the rich-media experiment *)
    cmd ~shortcut:"ctrl+x i" "prompt.images.view" "View image attachments"
      "Prompt";
    cmd "prompt.skills" (I18n.tr "Skills") "Prompt";
    cmd "prompt.stash" "Stash prompt" "Prompt";
    cmd "prompt.stash.pop" "Stash pop" "Prompt";
    cmd "prompt.stash.list" "Stash list" "Prompt";
    cmd ~shortcut:"ctrl+x m" ~suggested:true "model.list" (I18n.tr "Switch model")
      "Agent";
    cmd ~shortcut:"ctrl+x a" "agent.list" (I18n.tr "Switch agent") "Agent";
    cmd "usage.show" (I18n.tr "View usage") "Agent";
    cmd "mcp.list" (I18n.tr "MCP servers") "Agent";
    cmd ~shortcut:"ctrl+t" "variant.cycle" "Variant cycle" "Agent";
    cmd ~suggested:true "provider.connect" (I18n.tr "Connect an integration")
      "Integration";
    cmd "help.show" (I18n.tr "Help") (I18n.tr "System");
    cmd "variant.list" "Switch model variant" "Agent";
    (* routes/session palette commands (session route only,
       filtered out of the home palette) *)
    cmd "session.rename" (I18n.tr "Rename session") (I18n.tr "Session");
    cmd ~shortcut:"ctrl+x g" "session.timeline" (I18n.tr "Jump to message")
      (I18n.tr "Session");
    cmd "session.fork" (I18n.tr "Fork session") (I18n.tr "Session");
    cmd "session.compact" (I18n.tr "Compact session") (I18n.tr "Session");
    cmd "session.undo" (I18n.tr "Undo previous message") (I18n.tr "Session");
    cmd "session.redo" (I18n.tr "Redo") (I18n.tr "Session");
    cmd ~shortcut:"ctrl+x y" "messages.copy"
      (I18n.tr "Copy last assistant message") (I18n.tr "Session");
    cmd "session.copy.id" (I18n.tr "Copy session ID") (I18n.tr "Session");
    cmd "session.copy" "Copy session transcript" (I18n.tr "Session");
    cmd "session.export" (I18n.tr "Export session transcript") (I18n.tr "Session");
    cmd "session.child.first" "Toggle subagent picker" (I18n.tr "Session");
    (* routes/session baseCommands palette: undefined *)
    cmd ~palette:false "session.background" "Background blocking tools"
      (I18n.tr "Session");
    cmd ~palette:false "session.parent" "Go to parent session"
      (I18n.tr "Session");
    cmd "session.media.view" "View media" (I18n.tr "Session");
    cmd "session.queued_prompts" "View queued prompts" "Prompt";
    cmd "session.find" (I18n.tr "Find in session") (I18n.tr "Session");
    (* component/session-frame.tsx palette commands; sidebar and
       terminal titles follow the open pane, terminal rows only
       register while session terminals are available, and
       terminal.close only while the terminal pane is open *)
    cmd ~shortcut:"ctrl+x b" "session.sidebar.toggle" "Show sidebar"
      (I18n.tr "Session");
    (* frame/mod.rs install_rail_command: titled for where the
       rail is, listed only while it can toggle *)
    cmd ~shortcut:"ctrl+x v" "session.tabs.toggle" "Hide tabs"
      (I18n.tr "Session");
    cmd ~shortcut:"ctrl+x t" "terminal.toggle" "Show terminal pane"
      (I18n.tr "Session");
    cmd ~shortcut:"ctrl+x down" "terminal.select" "Select terminal"
      (I18n.tr "Session");
    cmd ~shortcut:"ctrl+x up" "terminal.close" "Close terminal pane"
      (I18n.tr "Session");
    cmd "session.terminal" "New terminal" (I18n.tr "Session");
    (* routes/session globalCommands: session route only, filtered
       out of the home palette by command_palette ~home *)
    cmd ~palette:false ~shortcut:"pageup" "session.page.up" (I18n.tr "Page up") (I18n.tr "Session");
    cmd ~palette:false ~shortcut:"pagedown" "session.page.down" (I18n.tr "Page down") (I18n.tr "Session");
    cmd ~palette:false ~shortcut:"ctrl+alt+y" "session.line.up" "Line up" (I18n.tr "Session");
    cmd ~palette:false ~shortcut:"ctrl+alt+e" "session.line.down" "Line down" (I18n.tr "Session");
    cmd ~palette:false ~shortcut:"ctrl+alt+u" "session.half.page.up" "Half page up"
      (I18n.tr "Session");
    cmd ~palette:false ~shortcut:"ctrl+alt+d" "session.half.page.down" "Half page down"
      (I18n.tr "Session");
    cmd ~palette:false ~shortcut:"ctrl+g" "session.first" "First message" (I18n.tr "Session");
    cmd ~palette:false ~shortcut:"ctrl+alt+g" "session.last" "Last message" (I18n.tr "Session");
    cmd ~palette:false "session.toggle.scrollbar" "Toggle session scrollbar" (I18n.tr "Session");
    cmd ~palette:false "session.toggle.thinking" "Toggle thinking" (I18n.tr "Session");
    (* palette: undefined in the original: keybind-only *)
    cmd ~palette:false "session.toggle.exploration_grouping"
      "Show tool calls individually" (I18n.tr "Session");
    cmd "session.verbosity.cycle" "Verbosity: Low" (I18n.tr "Session");
    cmd "session.compaction.toggle" "Toggle compaction summary" (I18n.tr "Session");
    (* scroll.rs session.group.collapse (sticky group header):
       palette only, listed while the first line shows an open
       group's header *)
    cmd "session.group.collapse" "Collapse group" (I18n.tr "Session");
    (* media/pip.rs commands(): registered only while the
       picture-in-picture is open, gated in command_palette
       by ~has_pip *)
    cmd "media.pip.toggle" "Picture-in-picture: play or pause" "Media";
    cmd "media.pip.expand" "Picture-in-picture: open in viewer" "Media";
    cmd "media.pip.close" "Picture-in-picture: close" "Media";
  ]

let session_only_commands =
  [
    "session.rename"; "session.timeline"; "session.fork";
    "session.compact"; "session.undo"; "session.redo";
    "messages.copy"; "session.copy"; "session.copy.id";
    "session.export"; "session.child.first"; "session.background";
    "session.parent"; "session.media.view";
    "session.queued_prompts"; "session.find";
    "session.sidebar.toggle"; "terminal.toggle"; "terminal.select";
    "terminal.close"; "session.terminal";
    "session.page.up"; "session.page.down"; "session.line.up";
    "session.line.down"; "session.half.page.up"; "session.half.page.down";
    "session.first"; "session.last"; "session.toggle.scrollbar";
    "session.toggle.thinking";
    "session.toggle.exploration_grouping"; "session.verbosity.cycle";
    "session.compaction.toggle"; "session.group.collapse";
  ]

(* command-palette.tsx settingOptions: every DialogConfig setting
   joins the palette search (value setting:<path>), shown only
   while filtering; selecting opens DialogConfig at that setting. *)
type palette_setting = {
  setting_id : string;
  setting_title : string;
  setting_category : string;
  setting_keywords : string list;
}

type session_entry = {
  id : string;
  title : string;
  directory : string;
  project_id : string;
  subpath : string option;
  parent_id : string option;
  archived : bool;
  created_ms : int64;
  updated_ms : int64;
  footer : string option;
  gutter : string option;
  cost : float; (* session info cost (family-cost data layer) *)
  (* session-tabs.tsx status.unread inputs (time.idle/viewed +
     outcome): the tab badge reads the root session only *)
  idle_ms : int64 option;
  viewed_ms : int64 option;
  outcome : string option;
  (* SessionInfo.agent: subagents-tab row label *)
  agent : string option;
}

let make_session_entry ?(directory = "") ?(project_id = "") ?subpath
    ?parent_id ?(archived = false) ?(created_ms = 0L) ?(updated_ms = 0L)
    ?footer ?gutter ?(cost = 0.) ?idle_ms ?viewed_ms ?outcome ?agent ~id
    ~title () =
  {
    id;
    title;
    directory;
    project_id;
    subpath;
    parent_id;
    archived;
    created_ms;
    updated_ms;
    footer;
    gutter;
    cost;
    idle_ms;
    viewed_ms;
    outcome;
    agent;
  }

(* features/session_links.rs parse_id: a complete
   @session:ses_<26 alnum> mention, or a raw ses_ id longer
   than 20 chars without whitespace. *)
let parse_session_id text =
  (* text.trim() / char::is_whitespace are Rust whitespace
     (U+0085 yes, U+FEFF no), and the length counts UTF-16
     units, not bytes *)
  let trimmed = Fuzzy.trim_rust text in
  let utf16_length =
    List.fold_left
      (fun acc cp -> acc + if cp >= 0x10000 then 2 else 1)
      0 (Fuzzy.codepoints trimmed)
  in
  let mention_prefix = "@session:" in
  let is_alnum c =
    (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
    || (c >= '0' && c <= '9')
  in
  if
    String.length trimmed = String.length mention_prefix + 30
    && String.sub trimmed 0 (String.length mention_prefix) = mention_prefix
    && String.sub trimmed (String.length mention_prefix) 4 = "ses_"
    && String.for_all is_alnum
         (String.sub trimmed (String.length mention_prefix + 4) 26)
  then
    Some
      (String.sub trimmed (String.length mention_prefix)
         (String.length trimmed - String.length mention_prefix))
  else if
    utf16_length > 20
    && String.length trimmed >= 4
    && String.sub trimmed 0 4 = "ses_"
    && not
         (List.exists Fuzzy.is_rust_whitespace (Fuzzy.codepoints trimmed))
  then Some trimmed
  else None

(* dialogs/palette.rs session_id, for the caller's remote
   lookup decision: parse_id, else an exact local id. *)
let palette_session_id ~sessions filter =
  match parse_session_id filter with
  | Some _ as id -> id
  | None ->
      let trimmed = Fuzzy.trim_rust filter in
      if
        trimmed <> ""
        && List.exists
             (fun (session : session_entry) -> session.id = trimmed)
             sessions
      then Some trimmed
      else None

(* ui/select.rs truncate: character (code point) count, not
   display width -- a 20-char CJK label fits the palette's 30
   limit untruncated, and an astral character counts once. *)
let truncate_chars limit text =
  (* scan only limit+1 code points: shown_title runs over every
     row of a several-thousand-option list *)
  let rec go index count cut =
    if count > limit then Some cut
    else if index >= String.length text then None
    else
      let decode = String.get_utf_8_uchar text index in
      let step = max 1 (Uchar.utf_decode_length decode) in
      go (index + step) (count + 1)
        (if count = limit - 2 then index + step else cut)
  in
  match go 0 0 0 with
  | None -> text
  | Some cut -> String.sub text 0 cut ^ "\u{2026}"

(* ui/select.rs truncate_left, counting characters: the tail
   stays, an ellipsis marks the cut head. *)
let truncate_left_chars limit text =
  let cps = Array.of_list (Fuzzy.codepoints text) in
  let count = Array.length cps in
  if count <= limit then text
  else
    let keep = max 0 (limit - 1) in
    let buf = Buffer.create (String.length text) in
    Buffer.add_string buf "\u{2026}";
    for i = count - keep to count - 1 do
      Fuzzy.encode_cp buf cps.(i)
    done;
    Buffer.contents buf

(* ui/select.rs truncate_middle, counting characters: details
   under a row are cut in the middle to the content width. *)
let truncate_middle_chars max text =
  if max <= 0 then ""
  else
    let cps = Array.of_list (Fuzzy.codepoints text) in
    let count = Array.length cps in
    if count <= max then text
    else
      let keep_start = (max - 1 + 1) / 2 in
      let keep_end = (max - 1) / 2 in
      let buf = Buffer.create (String.length text) in
      for i = 0 to keep_start - 1 do
        Fuzzy.encode_cp buf cps.(i)
      done;
      Buffer.add_string buf "\u{2026}";
      for i = count - keep_end to count - 1 do
        Fuzzy.encode_cp buf cps.(i)
      done;
      Buffer.contents buf

(* dialog-select.tsx detailsWidth / ui/select.rs content_width:
   min(dialogWidth, terminal width) - 12. The panel itself caps
   at width - 2, but the details cut does not, so on a terminal
   narrower than the dialog the details keep two more cells. *)
let details_width ~width (state : state) =
  max 1 (min (dialog_width state.size) width - 12)

let command_palette ?theme ?color_enabled ?(commands = default_commands)
    ?(home = false) ?(has_sessions = false) ?(connected = false)
    ?(has_variants = false) ?(has_compaction_fold = false)
    ?(has_stuck_group = false)
    ?(has_session_find = false) ?(sidebar_open = false)
    ?(terminal_open = false) ?(terminal_available = true)
    ?(has_image_attachments = false) ?(has_editor_context = false)
    ?(rich_media = false)
    ?has_session_media ?(has_pip = false) ?(prompt_shown = true)
    ?(has_prompt_text = true) ?(has_stash = true) ?(has_revert = true)
    ?(has_highlights = true)
    ?(has_queued_prompts = true) ?(tabs_enabled = true)
    ?(tabs_toggle_available = false) ?(tabs_hidden = false)
    ?(settings = []) ?(sessions = [])
    ?(projects = []) ?(filter = "") ?remote_session ?(searching = false)
    () =
  let command_options =
    commands
    |> List.filter (fun item ->
           (* command-palette.tsx: no id, no row; the reachable
              command list already drops disabled commands and
              disabled/unfocused layers (keymap useCommands) *)
           item.palette && item.id <> ""
           && item.enabled && item.layer_enabled
           && item.layer_target_active
           && item.id <> "command.palette.show"
           (* app.tsx variant.list: palette only when the current
              model has variants *)
           && (item.id <> "variant.list" || has_variants)
           (* app.tsx: highlights registers only with release
              highlights *)
           && (item.id <> "opencode.highlights" || has_highlights)
           (* routes/session: enabled only with a foldable
              compaction shown (fold experiment on) *)
           && (item.id <> "session.compaction.toggle"
               || has_compaction_fold)
           (* scroll.rs: session.group.collapse enabled only
              while a sticky group header shows *)
           && (item.id <> "session.group.collapse" || has_stuck_group)
           (* routes/session: session.find enabled only with the
              session-find experiment *)
           && (item.id <> "session.find" || has_session_find)
           (* prompt/index.tsx: enabled only with attachments *)
           && (item.id <> "prompt.images.view" || has_image_attachments)
           (* prompt/index.tsx: enabled only with editor context *)
           && (item.id <> "prompt.editor_context.clear"
               || has_editor_context)
           (* prompt/editor.rs + stash.rs: editor/skills and the
              stash commands are enabled only while the prompt
              is shown (a permission/form or a read-only child
              hides it); stash also needs prompt text, pop/list
              a non-empty stash. Disabled commands are not
              reachable, so no palette row *)
           && (not
                 (List.mem item.id
                    [
                      "prompt.editor"; "prompt.skills"; "prompt.stash";
                      "prompt.stash.pop"; "prompt.stash.list";
                    ])
               || prompt_shown)
           && (item.id <> "prompt.stash" || has_prompt_text)
           && (not
                 (List.mem item.id
                    [ "prompt.stash.pop"; "prompt.stash.list" ])
               || has_stash)
           (* routes/session: redo enabled only with a staged
              revert, queued prompts only while some are queued;
              session.media.view enabled only while the session
              gallery is non-empty (media::has_media, which the
              rich-media flag alone does not imply) *)
           && (item.id <> "session.redo" || has_revert)
           && (item.id <> "session.queued_prompts" || has_queued_prompts)
           && (item.id <> "session.media.view"
               || Option.value has_session_media ~default:rich_media)
           (* media/pip.rs: the pip commands register only while
              the picture-in-picture is open *)
           && (not
                 (List.mem item.id
                    [
                      "media.pip.toggle"; "media.pip.expand";
                      "media.pip.close";
                    ])
               || has_pip)
           (* app.tsx: tab close/reopen enabled only with session
              tabs on *)
           && (not
                 (List.mem item.id
                    [ "session.tab.close"; "session.tab.reopen" ])
               || tabs_enabled)
           (* frame/mod.rs install_rail_command palette_when *)
           && (item.id <> "session.tabs.toggle" || tabs_toggle_available)
           (* session-frame.tsx: terminal rows register only while
              session terminals are available; close only while
              the terminal pane is open *)
           && (not
                 (List.mem item.id
                    [ "terminal.toggle"; "terminal.select";
                      "terminal.close"; "session.terminal" ])
               || terminal_available)
           && (item.id <> "terminal.close" || terminal_open)
           && not (home && List.mem item.id session_only_commands))
    |> List.map (fun (item : command) ->
           let title =
             match item.id with
             | "session.sidebar.toggle" ->
                 if sidebar_open then "Hide sidebar" else "Show sidebar"
             | "session.tabs.toggle" ->
                 if tabs_hidden then "Show tabs" else "Hide tabs"
             | "terminal.toggle" ->
                 if terminal_open then "Hide terminal pane"
                 else "Show terminal pane"
             | "prompt.images.view" ->
                 if rich_media then "View media attachments"
                 else "View image attachments"
             | _ -> item.title
           in
           make_item ~value:item.id ~title
             ?description:item.description ~category:item.group
             ~search_text:
               (item.id
               ^ Option.fold ~none:""
                   ~some:(fun d -> if d = "" then "" else " " ^ d)
                   item.description)
            ~search_footer:
              (String.concat " \u{00b7} "
                 (List.filter (fun part -> part <> "")
                    [ item.group; item.shortcut ]))
             ?footer:
               (if item.shortcut = "" then None else Some item.shortcut)
             ~suggested:
               (match item.id with
                | "session.list" -> has_sessions
                | "session.new" -> not home
                | "provider.connect" -> not connected
                | _ -> item.suggested)
             ())
  in
  let setting_options =
    List.map
      (fun setting ->
        make_item
          ~value:("setting:" ^ setting.setting_id)
          ~title:setting.setting_title ~category:setting.setting_category
          ~search_text:(String.concat " " setting.setting_keywords)
          ~search_footer:("Settings \u{00b7} " ^ setting.setting_category)
          ())
      settings
  in
  (* command-palette.tsx: an exact session id in the filter
     prepends that session. sessionID = parseSessionID(trimmed)
     ?? (data.session.get(trimmed) ? trimmed); a local miss runs
     the remote session.get resource, and Searching session…
     shows only while that lookup is loading. *)
  (* dialogs/palette.rs filter.trim() is Rust whitespace *)
  let trimmed = Fuzzy.trim_rust filter in
  let session_id =
    match parse_session_id filter with
    | Some _ as id -> id
    | None ->
        if
          trimmed <> ""
          && List.exists
               (fun (session : session_entry) -> session.id = trimmed)
               sessions
        then Some trimmed
        else None
  in
  let matched =
    match session_id with
    | Some id -> (
        match
          List.find_opt
            (fun (session : session_entry) -> session.id = id)
            sessions
        with
        | Some _ as local -> local
        | None -> (
            match remote_session with
            | Some (session : session_entry) when session.id = id ->
                Some session
            | _ -> None))
    | None -> None
  in
  let session_options =
    match matched with
    | None -> []
    | Some session ->
        let raw_name, canonical =
          match
            List.find_opt
              (fun (id, _, _) -> id = session.project_id)
              projects
          with
          | Some (_, name, canonical) -> (name, canonical)
          | None -> (None, None)
        in
        (* dialogs/session_list.rs project_name/session_label:
           canonical "/" has no name; a missing/empty name falls
           back to the canonical basename (basename("") and
           basename("/") are ""); an empty name labels the row
           with the directory basename alone. *)
        let path_basename =
          basename_of_path ~windows:Platform.is_windows
        in
        let project_name =
          match canonical with
          | Some "/" -> None
          | _ -> (
              match raw_name with
              | Some name when name <> "" -> Some name
              | _ ->
                  Some
                    (path_basename
                       (Option.value canonical ~default:"")))
        in
        let basename = path_basename session.directory in
        let name = Option.value project_name ~default:"" in
        let label =
          if
            name <> ""
            && Some session.directory <> canonical
            && Fuzzy.lowercase_string name
               <> Fuzzy.lowercase_string basename
          then name ^ " \u{00b7} " ^ basename
          else if name = "" then basename
          else name
        in
        let search_footer =
          (if session.archived then "Archived session" else (I18n.tr "Session"))
          ^ if label = "" then ""
            else " \u{00b7} " ^ truncate_chars 30 label
        in
        [
          make_item ~value:("session:" ^ session.id) ~title:session.title
            ~category:(I18n.tr "Session") ~search_text:trimmed
            ~search_footer ();
        ]
  in
  let dialog =
    create ?theme ?color_enabled ~kind:Commands ~title:(I18n.tr "Commands")
      ~title_placeholder:(I18n.tr "Search commands") ~flat:true
      ~filter_threshold:0.7 ~search_in_title:true
      ?no_match_view:
        (if session_id <> None && searching then
           Some "Searching session\u{2026}"
         else None)
      (session_options @ command_options @ setting_options)
  in
  { dialog with filter }

type model_entry = {
  provider_id : string;
  provider_name : string;
  model_id : string;
  name : string;
  favorite : bool;
  free : bool;
  detail_text : string option; (* model-options.tsx ModelDetail facts *)
  recent_rank : int option; (* model-preference recent order *)
  favorite_rank : int option; (* model-preference favorite order *)
  family : string option;
      (* dialogs/model.rs Row.version: models.dev family; with the
         unversioned title it groups a model's versions *)
  variants : string list; (* dialogs/model.rs Row.variants *)
  facts_text : string;
      (* dialogs/model.rs facts: context, price or Free, release
         month, beta/alpha, shown under the list *)
  deprecated : bool;
      (* dialogs/model.rs: deprecated models leave the catalog and
         the free list, but a deprecated favorite/recent keeps its
         Favorites/Recent row *)
}

(* dialogs/model.rs unversioned: the title without its version
   numbers, so GPT-6.2 Sol and GPT-6.1 Sol read the same while
   gpt-oss-20b and gpt-oss-120b do not: a number goes unless a
   letter or digit follows it. Words are the alphanumeric runs. *)
let model_unversioned title =
  let chars = Array.of_list (Fuzzy.codepoints (Fuzzy.lowercase_string title)) in
  let is_digit cp = cp >= 0x30 && cp <= 0x39 in
  let is_alnum = is_unicode_alphanumeric in
  let kept = Buffer.create (String.length title) in
  let at = ref 0 in
  while !at < Array.length chars do
    if not (is_digit chars.(!at)) then begin
      Fuzzy.encode_cp kept chars.(!at);
      incr at
    end
    else begin
      let start = !at in
      while
        !at < Array.length chars
        && (is_digit chars.(!at)
           || (chars.(!at) = 0x2E
              && !at + 1 < Array.length chars
              && is_digit chars.(!at + 1)))
      do
        incr at
      done;
      if !at < Array.length chars && is_alnum chars.(!at) then
        for i = start to !at - 1 do
          Fuzzy.encode_cp kept chars.(i)
        done
    end
  done;
  Buffer.contents kept |> Fuzzy.codepoints
  |> List.fold_left
       (fun (words, word) cp ->
         if is_alnum cp then (words, cp :: word)
         else if word = [] then (words, [])
         else (List.rev word :: words, []))
       ([], [])
  |> (fun (words, word) ->
       List.rev (if word = [] then words else List.rev word :: words))
  |> List.map (fun word ->
         let buf = Buffer.create 16 in
         List.iter (Fuzzy.encode_cp buf) word;
         Buffer.contents buf)
  |> String.concat " "

(* dialog-model.tsx: title Select model, placeholder Search models,
   category provider name (Free group last for opencode free models),
   favorite marker * in the trailing slot, footer actions
   connect integration ctrl+a / favorite ctrl+f. *)
(* dialogs/model.rs + dialogs/free_models.rs favorite action
   title: it reads the selected row (favorite_now), not the
   current model. On open the select focuses the current row
   when it is listed, else its first row. *)
let model_favorite_title options current current_identity =
  let visible =
    group_order
      (model_collapsed_visible []
         (List.filter (fun (item : item) -> not item.disabled) options))
  in
  let selected =
    let found =
      match current_identity with
      | Some identity ->
          List.find_opt
            (fun (item : item) -> item.model_identity = Some identity)
            visible
      | None -> (
          match current with
          | Some value ->
              List.find_opt (fun (item : item) -> item.value = value)
                visible
          | None -> None)
    in
    match found with
    | Some _ as found -> found
    | None -> List.nth_opt visible 0
  in
  match selected with
  | Some item when item.footer = Some "*" -> "unfavorite"
  | _ -> "favorite"

let model_dialog ?theme ?color_enabled ?current ?current_identity
    ?(connected = true)
    ?integration_id ?integration_name ?(discovering = false)
    ?(provider_key = Some "ctrl+a") ?(favorite_key = Some "ctrl+f")
    ?favorites_at_open ?recent_at_open ?recents_current models =
  (* dialogs/model.rs build: favorites_at_open is kept across
     rebuilds of one open dialog (cx.keep); dialogs/free_models.rs
     captures favorites and recents at open. A fresh open (no
     snapshot passed) captures the current lists; a refresh
     rebuild passes the open dialog's snapshot back in, so
     toggling a favorite only moves the marker until reopen. *)
  (* dialogs/model.rs favorites_at_open/recent are Vec<Model>:
     identity is the pair, so "a/b"+"c" and "a"+"b/c" do not
     share a snapshot entry the way their joined values would *)
  let identity_of model = (model.provider_id, model.model_id) in
  (* dialogs/model.rs current is Option<Model>: the pair decides
     focus/marker/kept/favorite-title; the joined string is only
     the generic select spelling *)
  let current =
    match (current, current_identity) with
    | Some _ as current, _ -> current
    | None, Some (provider_id, model_id) ->
        Some (provider_id ^ "/" ^ model_id)
    | None, None -> None
  in
  let favorites_at_open =
    match favorites_at_open with
    | Some snapshot -> snapshot
    | None ->
        models
        |> List.filter (fun model -> model.favorite)
        |> List.sort (fun a b ->
               compare
                 (Option.value a.favorite_rank ~default:max_int)
                 (Option.value b.favorite_rank ~default:max_int))
        |> List.map identity_of
  in
  let recent_at_open =
    match recent_at_open with
    | Some snapshot -> snapshot
    | None ->
        models
        |> List.filter (fun model -> model.recent_rank <> None)
        |> List.sort (fun a b ->
               compare
                 (Option.value a.recent_rank ~default:max_int)
                 (Option.value b.recent_rank ~default:max_int))
        |> List.map identity_of
  in
  let favorite_at_open model =
    List.mem (identity_of model) favorites_at_open
  in
  (* dialog-model.tsx footer actions carry the keymap label of
     model.dialog.provider / model.dialog.favorite; an unbound
     action is not drawn (dialog-select visibleActions) *)
  let footer_actions connect_title options =
    List.filter_map
      (fun (title, key) -> Option.map (fun key -> (title, key)) key)
      [
        (connect_title, provider_key);
        (model_favorite_title options current current_identity,
         favorite_key);
      ]
  in
  let footer_secondary = if provider_key = None then 0 else 1 in
  (* dialogs/model.rs marked / free_models.rs: the favorite
     marker's footer_fg is text.formfield.selected, kept on the
     highlighted row (ui/select.rs option_row) *)
  let marker =
    (Option.value theme ~default:Tui_theme.default).text_formfield.selected
  in
  let favorite_fg model = if model.favorite then Some marker else None in
  if (not connected) && integration_id = None then
    (* dialogs/free_models.rs: no connected provider -> Free
       models, free models only, favorites first, then most
       recently used, then server order. Its open-time snapshots
       are Model::key strings ("<providerID>/<modelID>"), unlike
       the connected catalog's Model pairs, so "a/b"+"c" and
       "a"+"b/c" share a favorite/recent entry here; the marker
       and favorite title still read the pair (favorite_now). *)
    let key_of_identity (provider_id, model_id) =
      provider_id ^ "/" ^ model_id
    in
    let favorite_keys = List.map key_of_identity favorites_at_open in
    let recent_keys = List.map key_of_identity recent_at_open in
    let favorite_at_open model =
      List.mem (key_of_identity (identity_of model)) favorite_keys
    in
    let recent_at_open_rank model =
      let key = key_of_identity (identity_of model) in
      let rec go index = function
        | [] -> max_int
        | value :: rest -> if value = key then index else go (index + 1) rest
      in
      go 0 recent_keys
    in
    let models =
      models
      |> List.filter (fun model -> model.free && not model.deprecated)
      |> List.mapi (fun index model -> (index, model))
      |> List.sort (fun (ia, a) (ib, b) ->
             (* free_models.rs options: favorites and recents as
                they stood at open, then server order *)
             let favorite =
               compare (not (favorite_at_open a)) (not (favorite_at_open b))
             in
             if favorite <> 0 then favorite
             else
               let recent =
                 compare (recent_at_open_rank a) (recent_at_open_rank b)
               in
               if recent <> 0 then recent else compare ia ib)
    in
    let options =
      models
      |> List.map (fun (index, model) ->
             make_item
               ~value:(model.provider_id ^ "/" ^ model.model_id)
               ~title:model.name
               (* dialogs/free_models.rs options: no description or
                  search description -- filtering does not name the
                  provider beside the title, unlike the connected
                  model search. search_category still carries the
                  provider for the search keys. *)
               (* order_rank is the server position: a search's
                  equal scores keep it, not the favorites/recent
                  list order above *)
               ~order_rank:index
               ?detail:model.detail_text
               ?footer:(if model.favorite then Some "*" else None)
               ?footer_fg:(favorite_fg model)
               ~search_footer:(if model.favorite then "*" else "")
               ~search_text:(model.provider_name ^ " " ^ model.model_id)
               ~search_category:model.provider_name ~free:model.free
               ~favorite_priority:(favorite_at_open model)
               ?recent_rank:model.recent_rank
               ~model_identity:(identity_of model) ())
    in
    create ?theme ?color_enabled ?current ?current_identity ~kind:Model
      ~free_models:true
      ~model_favorites_at_open:favorites_at_open
      ~model_recent_at_open:recent_at_open
      ~title:(I18n.tr "Free models") ~title_placeholder:(I18n.tr "Search") ~flat:true
      ~description:"Connect a provider for access to more models"
      ?empty_view:
        (if discovering then Some "Loading models\u{2026}" else None)
      ~empty_spinner:discovering
      ~footer_actions:(footer_actions "connect provider" options)
      ~footer_secondary
      options
  else
    (* dialogs/model.rs Catalog: Favorites and Recent sections
       first, and a model there stays in its provider group too.
       Providers follow POPULAR_PROVIDERS, then provider name
       (localeCompare); inside a provider the server order
       stands, free models are not moved first. The opencode
       Free group goes last. Input is newest release first. *)
    let show_sections = connected && integration_id = None in
    let free_group model =
      integration_id = None && model.free && model.provider_id = "opencode"
    in
    let category_of model =
      if not connected then ""
      else if free_group model then "Free"
      else model.provider_name
    in
    let item_of ~category ?description ?order_rank ?model_hidden
        ?(pinned = false) model =
      make_item
        ~value:(model.provider_id ^ "/" ^ model.model_id)
        ~title:model.name ~category ?description
        (* dialogs/model.rs section(): a Favorites/Recent row has
           no search description/footer, so a whitespace query
           (flattened) falls back to its provider description
           and its "Favorites"/"Recent" category footer; a
           catalog row names the provider and keeps the marker *)
        ?search_description:
          (if pinned then None else Some model.provider_name)
        (* dialogs/model.rs with_facts: the highlighted model's
           facts line under the list, on provider, Favorites,
           Recent and search rows alike; empty keeps the line.
           A deprecated favorite/recent has no catalog row, so
           pinned() adds no facts to it *)
        ?detail:
          (if pinned && model.deprecated then None
           else Some model.facts_text)
        ?footer:(if model.favorite then Some "*" else None)
        ?footer_fg:(favorite_fg model)
        ?search_footer:
          (if pinned then None
           else Some (if model.favorite then "*" else ""))
        ~search_text:(model.provider_name ^ " " ^ model.model_id)
        ~search_category:(category_of model) ~free:model.free
        ~favorite_priority:(favorite_at_open model)
        ?recent_rank:model.recent_rank
        ?order_rank ~model_variants:model.variants ?model_hidden
        ~model_pinned:pinned ~model_identity:(identity_of model) ()
    in
    (* dialog-model.tsx toOptions(favorites): the Favorites
       section follows local.model.favorite() order (most
       recently favorited first), not server order *)
    let favorites =
      if not show_sections then []
      else
        (* Catalog::of section(&favorites): the open-time list,
           in its own order; a model favorited since open joins
           only on reopen, one unfavorited since keeps its row
           (marker gone) *)
        List.filter_map
          (fun identity ->
            List.find_opt (fun model -> identity_of model = identity) models)
          favorites_at_open
    in
    let recents =
      if not show_sections then []
      else
        match recents_current with
        | Some identities ->
            (* dialogs/model.rs Catalog::of: the Recent section
               maps the preference list itself (local.recent(),
               read fresh on every catalog rebuild), filtered by
               the favorites-at-open set -- decode keeps duplicate
               entries, so a model listed twice in model.json
               gets two Recent rows, as a duplicated favorite
               gets two Favorites rows above. The ranks on the
               entries cannot carry that, so the caller passes
               the list; without one the ranks stand in. *)
            identities
            |> List.filter (fun identity ->
                   not (List.mem identity favorites_at_open))
            |> List.filter_map (fun identity ->
                   List.find_opt
                     (fun model -> identity_of model = identity)
                     models)
        | None ->
            models
            |> List.filter (fun model ->
                   (not (favorite_at_open model))
                   && model.recent_rank <> None)
            |> List.sort (fun a b ->
                   compare
                     (Option.value a.recent_rank ~default:max_int)
                     (Option.value b.recent_rank ~default:max_int))
    in
    let catalog =
      models
      |> List.filter (fun model -> not model.deprecated)
      |> List.mapi (fun index model -> (index, model))
      |> List.sort (fun (ia, a) (ib, b) ->
             if connected then
               let popular =
                 [
                   "opencode-go"; "opencode"; "google-ai-plan"; "openai";
                   "anthropic"; "claude-agent"; "github-copilot"; "google";
                   "openrouter"; "vercel";
                 ]
               in
               let provider_rank model =
                 let rec go index = function
                   | [] -> List.length popular
                   | id :: rest ->
                       if id = model.provider_id then index
                       else go (index + 1) rest
                 in
                 go 0 popular
               in
               let rank = compare (provider_rank a) (provider_rank b) in
               if rank <> 0 then rank
               else
                 let name =
                   Fuzzy.locale_compare a.provider_name b.provider_name
                 in
                 if name <> 0 then name else compare ia ib
             else
               let free = compare (not a.free) (not b.free) in
               if free <> 0 then free else compare ia ib)
      |> List.map snd
      (* dialogs/model.rs Catalog rows keep a duplicated
         provider/model as separate rows, and a search ranks
         equal tiers by row index, so the rank rides each row:
         keying it by identity would give both copies the last
         copy's rank and let a model between them jump ahead of
         the first. The pinned lookup below keeps the first
         copy, like ModelIndex::get (or_insert). *)
      |> List.mapi (fun index model -> (index, model))
    in
    let order_rank =
      let table = Hashtbl.create 1024 in
      List.iter
        (fun (index, model) ->
          if not (Hashtbl.mem table (identity_of model)) then
            Hashtbl.add table (identity_of model) index)
        catalog;
      fun model -> Hashtbl.find_opt table (identity_of model)
    in
    (* dialogs/model.rs collapsed: each group shows the newest
       version of a model (same family and unversioned title,
       newest first in list order) and one muted `+N more` row at
       its end for the rest; the current, favorite and recent
       models always show. Paid groups collapse first, then the
       Free group, each with its own newest set. *)
    let collapsed models =
      let newest = Hashtbl.create 256 in
      let rec go hidden acc = function
        | [] -> List.rev acc
        | (rank, model) :: rest ->
            let category = category_of model in
            let kept =
              model.favorite || model.recent_rank <> None
              ||
              match current_identity with
              | Some identity -> identity_of model = identity
              | None ->
                  current
                  = Some (model.provider_id ^ "/" ^ model.model_id)
            in
            let first =
              match model.family with
              | None -> true
              | Some family ->
                  let key =
                    ( model.provider_id,
                      family ^ "\n" ^ model_unversioned model.name )
                  in
                  if Hashtbl.mem newest key then false
                  else begin
                    Hashtbl.add newest key ();
                    true
                  end
            in
            let hidden_now = not (kept || first) in
            let hidden = if hidden_now then hidden + 1 else hidden in
            let item =
              item_of ~category ~order_rank:rank
                ?model_hidden:
                  (if hidden_now then Some category else None)
                model
            in
            let group_ends =
              match rest with
              | [] -> true
              | (_, next) :: _ -> category_of next <> category
            in
            if hidden > 0 && group_ends then
              let title = Printf.sprintf "+%d more" hidden in
              let more =
                make_item ~value:(category ^ "/") ~title ~category
                  ~title_muted:true ~model_more:category ()
              in
              go 0 (more :: item :: acc) rest
            else go hidden (item :: acc) rest
      in
      go 0 [] models
    in
    (* dialogs/model.rs options partitions on the category, so a
       provider literally named "Free" joins the Free group at
       the end instead of holding its provider-order place *)
    let paid, free =
      List.partition (fun (_, model) -> category_of model <> "Free") catalog
    in
    let options =
      if not connected then
        (* dialogs/model.rs Catalog::options, not connected (an
           integration was named, else free_models shows): rows
           carry no category and do not collapse; the free-first
           catalog order stands, with favorites at open first
           (stable). No Favorites/Recent sections. *)
        catalog
        |> List.stable_sort (fun (_, a) (_, b) ->
               compare (not (favorite_at_open a)) (not (favorite_at_open b)))
        |> List.map (fun (rank, model) ->
               item_of ~category:"" ~order_rank:rank model)
      else
        List.map
          (fun model ->
            item_of ~category:(I18n.tr "Favorites") ~description:model.provider_name
              ~pinned:true ?order_rank:(order_rank model) model)
          favorites
        @ List.map
            (fun model ->
              item_of ~category:(I18n.tr "Recent") ~description:model.provider_name
                ~pinned:true ?order_rank:(order_rank model) model)
            recents
        @ collapsed paid @ collapsed free
    in
    create ?theme ?color_enabled ?current ?current_identity ~kind:Model
      ~size:Large
      ~title:
        (match integration_name with
         | Some name when name <> "" -> name
         | _ -> "Select model")
      ~title_placeholder:"Search models" ~flat:true ~search_in_title:true
      ?empty_view:
        (if discovering then Some "Loading models\u{2026}" else None)
      ~empty_spinner:discovering
      ~footer_actions:
        (footer_actions
           (if connected then "connect integration"
            else "view all integrations")
           options)
      ~footer_secondary
      ~model_favorites_at_open:favorites_at_open
      ~model_recent_at_open:recent_at_open options

(* dialog-agent.tsx: title Select agent, placeholder Search agents,
   title is the agent id, description beside it, current marked. *)
let agent_dialog ?theme ?color_enabled ?current agents =
  let options =
    agents
    |> List.map (fun (id, description) ->
           make_item ~value:id ~title:id ?description ())
  in
  create ?theme ?color_enabled ?current ~kind:Agent ~title:"Select agent"
    ~title_placeholder:"Search agents" ~search_in_title:true options

(* dialog-session-list.tsx: server list limit 50 desc, parentID
   null, archived false, scoped to the picker project/directory
   unless allProjects; exact session id prepends even a child or
   archived session; pins are global (tabs disabled only) and
   lead under Pinned; remaining group Today or Date.toDateString;
   search matches the fallback title or id, case-insensitive. *)
(* util/time.rs Year (%Y): four digits inside 0..9999, a signed
   five outside (+10000, -0005) *)
let year_string year =
  if 0 <= year && year <= 9999 then Printf.sprintf "%04d" year
  else Printf.sprintf "%+05d" year

(* util/time.rs Zone::at: None outside the years chrono
   represents, -262143..262142, read off the UTC day *)
let ms_in_chrono_range ms =
  let floor_div a b =
    let q = Int64.div a b in
    if Int64.rem a b <> 0L && (a < 0L) <> (b < 0L) then Int64.pred q
    else q
  in
  let days = floor_div ms 86_400_000L in
  let z = Int64.add days 719_468L in
  let era = floor_div z 146_097L in
  let doe = Int64.sub z (Int64.mul era 146_097L) in
  let yoe =
    Int64.div
      (Int64.sub
         (Int64.add (Int64.sub doe (Int64.div doe 1460L))
            (Int64.div doe 36_524L))
         (Int64.div doe 146_096L))
      365L
  in
  let doy =
    Int64.sub doe
      (Int64.sub
         (Int64.add (Int64.mul 365L yoe) (Int64.div yoe 4L))
         (Int64.div yoe 100L))
  in
  let mp = Int64.div (Int64.add (Int64.mul 5L doy) 2L) 153L in
  let month = Int64.add mp (if mp < 10L then 3L else -9L) in
  let year =
    Int64.add (Int64.add yoe (Int64.mul era 400L))
      (if month <= 2L then 1L else 0L)
  in
  -262_143L <= year && year <= 262_142L

(* util/time.rs Zone::Local.at(at as i64): the float truncates
   toward zero, NaN reads as the epoch, a value past the i64
   range saturates, and an instant whose UTC year is outside
   the chrono years has no reading. The wall clock is the civil
   reading of the instant plus the local offset (localtime_r,
   answering 0 when it fails), so a year the C library cannot
   read still reads in UTC instead of wrapping. Returns
   (year, month, day, hour, minute). *)
let local_at_opt ms =
  let ms =
    if Float.is_nan ms then 0L
    else if ms >= 9223372036854775808. then Int64.max_int
    else if ms <= -9223372036854775809. then Int64.min_int
    else Int64.of_float ms
  in
  if not (ms_in_chrono_range ms) then None
  else
    let seconds = Int64.to_float ms /. 1000. in
    let offset =
      match Unix.localtime seconds with
      | exception Unix.Unix_error _ -> 0
      | tm ->
          (* days from civil (Howard Hinnant), as in
             Tui_automations.days_of_date *)
          let days_of_date year month day =
            let year = year - if month <= 2 then 1 else 0 in
            let era =
              if year >= 0 then year / 400 else (year - 399) / 400
            in
            let year_of_era = year - (era * 400) in
            let day_of_year =
              (((153 * (if month > 2 then month - 3 else month + 9)) + 2)
               / 5)
              + day - 1
            in
            (era * 146_097)
            + (year_of_era * 365) + (year_of_era / 4) - (year_of_era / 100)
            + day_of_year - 719_468
          in
          let as_utc =
            (float_of_int
               (days_of_date (tm.Unix.tm_year + 1900) (tm.tm_mon + 1)
                  tm.tm_mday)
             *. 86_400.)
            +. float_of_int
                 ((tm.tm_hour * 3600) + (tm.tm_min * 60) + tm.tm_sec)
          in
          int_of_float (as_utc -. Float.floor seconds)
    in
    let wall = Int64.add ms (Int64.mul (Int64.of_int offset) 1000L) in
    let floor_div a b =
      let q = Int64.div a b in
      if Int64.rem a b <> 0L && (a < 0L) <> (b < 0L) then Int64.pred q
      else q
    in
    let days = floor_div wall 86_400_000L in
    let time =
      Int64.to_int (Int64.sub wall (Int64.mul days 86_400_000L))
    in
    (* civil from days (Howard Hinnant), as in
       Tui_automations.date_from_days *)
    let shifted = Int64.to_int days + 719_468 in
    let era =
      if shifted >= 0 then shifted / 146_097
      else (shifted - 146_096) / 146_097
    in
    let day_of_era = shifted - (era * 146_097) in
    let year_of_era =
      (day_of_era - (day_of_era / 1460) + (day_of_era / 36_524)
       - (day_of_era / 146_096))
      / 365
    in
    let day_of_year =
      day_of_era
      - ((365 * year_of_era) + (year_of_era / 4) - (year_of_era / 100))
    in
    let month_shifted = ((5 * day_of_year) + 2) / 153 in
    let month =
      if month_shifted < 10 then month_shifted + 3 else month_shifted - 9
    in
    let year =
      year_of_era + (era * 400) + if month <= 2 then 1 else 0
    in
    let day = day_of_year - (((153 * month_shifted) + 2) / 5) + 1 in
    Some (year, month, day, time / 3_600_000, time / 60_000 mod 60)

(* dialogs/timeline.rs time(): Zone::Local.at(created as i64)
   short_time, empty when the instant has no reading (past the
   chrono years, saturating past the i64 range; NaN reads as the
   epoch). The fork dialog's prompt rows share it. *)
let timeline_time ms =
  match local_at_opt ms with
  | None -> ""
  | Some (_, _, _, hour, minute) ->
      let hour12 = match hour mod 12 with 0 -> 12 | h -> h in
      Printf.sprintf "%d:%02d %s" hour12 minute
        (if hour < 12 then "AM" else "PM")

let session_date_category ~now_ms updated_ms =
  (* session_list.rs date_string: Zone::Local.at(ms) falling
     back to the epoch for an out-of-range instant *)
  let localtime ms =
    if not (ms_in_chrono_range ms) then Unix.localtime 0.
    else
      try Unix.localtime (Int64.to_float ms /. 1000.)
      with Unix.Unix_error _ -> Unix.localtime 0.
  in
  let day ms =
    let tm = localtime ms in
    (tm.Unix.tm_year, tm.tm_yday)
  in
  if day updated_ms = day now_ms then "Today"
  else
    let tm = localtime updated_ms in
    let weekday =
      [| "Sun"; "Mon"; "Tue"; "Wed"; "Thu"; "Fri"; "Sat" |].(tm.tm_wday)
    in
    let month =
      [|
        "Jan"; "Feb"; "Mar"; "Apr"; "May"; "Jun"; "Jul"; "Aug"; "Sep";
        "Oct"; "Nov"; "Dec";
      |].(tm.tm_mon)
    in
    Printf.sprintf "%s %s %02d %s" weekday month tm.tm_mday
      (year_string (tm.tm_year + 1900))

(* dialogs/stash.rs datetime: timeline short_time and
   numeric_date (m/d/%Y) of the timestamp truncated to i64
   milliseconds -- NaN reads as the epoch, an out-of-range
   instant leaves both halves empty *)
let locale_datetime ms =
  let ms = if Float.is_nan ms then 0. else Float.trunc ms in
  match
    if
      (not (Float.is_finite ms))
      || not (ms_in_chrono_range (Int64.of_float ms))
    then None
    else
      try Some (Unix.localtime (ms /. 1000.))
      with Unix.Unix_error _ -> None
  with
  | None -> " \xc2\xb7 "
  | Some tm ->
      let hour12 = match tm.Unix.tm_hour mod 12 with 0 -> 12 | h -> h in
      Printf.sprintf "%d:%02d %s \xc2\xb7 %d/%d/%s" hour12 tm.tm_min
        (if tm.tm_hour < 12 then "AM" else "PM")
        (tm.tm_mon + 1) tm.tm_mday
        (year_string (tm.tm_year + 1900))

(* dialog-session-list.tsx matches() / session_list.rs
   local_sessions: toLowerCase / to_lowercase are Unicode, so a
   CAFÉ title matches a café query (ASCII lowering left É), and
   whole-string: a word-final Σ lowers to ς, not medial σ, so
   the lowering cannot run code point by code point *)
let lowercase_js = Fuzzy.lowercase_string

let session_contains haystack needle =
  let haystack = lowercase_js haystack in
  let needle = lowercase_js needle in
  let rec go index =
    index + String.length needle <= String.length haystack
    && (String.sub haystack index (String.length needle) = needle
       || go (index + 1))
  in
  needle = "" || go 0

let session_matches query (session : session_entry) =
  let query = Fuzzy.trim_rust query in
  query = "" || session_contains session.title query
  || session_contains session.id query

let session_exact_id = parse_session_id

(* context/keymap.tsx useShortcuts label: first bound key, the
   leader expanded to its key ("ctrl+x 1"); an unbound ("none")
   command has no label and its footer action is hidden
   (dialog-select.tsx visibleActions) *)
(* formatKeySequence with keymap.tsx formatOptions: key name
   aliases up/down/left/right arrows, pageup pgup, pagedown
   pgdn, delete del; modifier alias meta -> alt; the return
   token displays as enter (prompt.queue footer "ctrl+x enter") *)
let format_key_label key =
  let parts = String.split_on_char '+' key in
  let rec go = function
    | [] -> []
    | [ last ] ->
        [
          (match last with
           | "return" -> "enter"
           | "up" -> "\u{2191}"
           | "down" -> "\u{2193}"
           | "left" -> "\u{2190}"
           | "right" -> "\u{2192}"
           | "pageup" -> "pgup"
           | "pagedown" -> "pgdn"
           | "delete" -> "del"
           | other -> other);
        ]
    | modifier :: rest ->
        (if modifier = "meta" then "alt" else modifier) :: go rest
  in
  String.concat "+" (go parts)

let shortcut_label_of_key bindings key =
  if key = "none" || key = "" then None
  else if
    String.length key > 8 && String.sub key 0 8 = "<leader>"
  then
    (* formatOptions tokenDisplay: an unbound leader still
       displays as the default ctrl+x *)
    let leader = Tui_keybind.leader_key bindings in
    let leader =
      if leader = "" || leader = "none" then Tui_keybind.leader_default
      else leader
    in
    Some
      (leader ^ " "
      ^ format_key_label (String.sub key 8 (String.length key - 8)))
  else Some (format_key_label key)

let shortcut_label bindings name =
  match Tui_keybind.keys_for bindings name with
  | [] -> None
  | key :: _ -> shortcut_label_of_key bindings key

(* useShortcuts().all: every bound key, comma-joined; the
   command palette footer (command-palette.tsx shortcuts.all) *)
let shortcut_labels_all bindings name =
  match
    Tui_keybind.keys_for bindings name
    |> List.filter_map (shortcut_label_of_key bindings)
  with
  | [] -> None
  | labels -> Some (String.concat ", " labels)

(* dialog-session-list.tsx quickSwitchRange: first.slice(0, -1)
   is "" for an empty first label, never a crash *)
let quick_switch_range first last =
  let prefix =
    if first = "" then ""
    else String.sub first 0 (String.length first - 1)
  in
  if
    String.length first > 0
    && first.[String.length first - 1] = '1'
    && last = prefix ^ "9"
  then prefix ^ "1-9"
  else first ^ " through " ^ last

(* dialog-session-list.tsx !session.parentID: an empty parent id
   is falsy, so the session counts as a root row *)
let session_is_root (session : session_entry) =
  match session.parent_id with None | Some "" -> true | Some _ -> false

let session_options ?theme ?(now_ms = Message.now_ms ()) ?(all_projects = false)
    ?(delete_label = "ctrl+d")
    ?(tabs_enabled = true) ?(pinned = []) ?to_delete ~directory ~project_id
    ~filter sessions =
  let query = Fuzzy.trim_rust filter in
  let exact =
    match session_exact_id query with
    | Some id -> List.find_opt (fun (s : session_entry) -> s.id = id) sessions
    | None -> None
  in
  let scoped (session : session_entry) =
    (* dialogs/session_list.rs local_sessions scope: all projects,
       else the current project *and* picker directory exactly --
       a same-directory session belonging to another project, or a
       sibling directory of the same project, is out of scope.
       Legacy rows with no directory fall back to the project
       match; an unresolved (empty) project id on either side
       keeps the directory-only match those rows relied on. The
       global project (non-git directory) also scopes by
       directory alone: stored rows carry the directory-hash
       project id while the live session resolves to "global",
       so requiring equality emptied the whole list. *)
    all_projects
    || (session.directory = directory
        && (project_id = "" || project_id = "global"
           || session.project_id = "" || session.project_id = "global"
           || session.project_id = project_id))
    || (session.directory = "" && project_id <> ""
        && session.project_id = project_id)
  in
  let listed =
    sessions
    |> List.filter (fun (session : session_entry) ->
           session_is_root session && not session.archived
           && scoped session && session_matches query session)
    |> List.sort (fun a b ->
           let by = Int64.compare b.updated_ms a.updated_ms in
           if by <> 0 then by else String.compare b.id a.id)
  in
  let listed =
    let rec take n = function
      | [] -> []
      | _ when n <= 0 -> []
      | item :: rest -> item :: take (n - 1) rest
    in
    take 50 listed
  in
  let listed =
    match exact with
    | Some session ->
        session
        :: List.filter (fun (s : session_entry) -> s.id <> session.id) listed
    | None -> listed
  in
  let pinned_sessions =
    if tabs_enabled then []
    else
      pinned
      |> List.filter_map (fun id ->
             List.find_opt
               (fun (s : session_entry) ->
                 s.id = id
                 && ((session_is_root s && not s.archived
                      && session_matches query s)
                     (* the exact-id row is in the option map even
                        as a child/archived session, so a pin on it
                        still leads under Pinned (sessionMap /
                        session_list.rs options) *)
                     || (match exact with
                         | Some exact -> exact.id = id
                         | None -> false)))
               sessions)
  in
  let pinned_ids = List.map (fun (s : session_entry) -> s.id) pinned_sessions in
  let slot_of id =
    if tabs_enabled then None
    else
      let slots =
        pinned
        |> List.filter (fun id ->
               List.exists
                 (fun (s : session_entry) ->
                   s.id = id && session_is_root s && not s.archived)
                 sessions)
        |> fun ids ->
        let rec take n = function
          | [] -> []
          | _ when n <= 0 -> []
          | item :: rest -> item :: take (n - 1) rest
        in
        take 9 ids
      in
      (* slotByID is a Map built in order: a duplicated pin's
         last slot wins *)
      List.fold_left
        (fun acc (index, item) ->
          if item = id then Some (index + 1) else acc)
        None
        (List.mapi (fun index item -> (index, item)) slots)
  in
  let option category (session : session_entry) =
    let deleting = to_delete = Some session.id in
    make_item ~value:session.id
      ~title:
        (if deleting then
           "Press " ^ delete_label ^ " again to confirm"
         else session.title)
      ~category ?footer:session.footer
      ?gutter:
        (match session.gutter with
         | Some _ as gutter -> gutter
         | None -> Option.map string_of_int (slot_of session.id))
      ?row_bg:
        (if deleting then
           Option.map
             (fun (theme : Tui_theme.t) ->
               theme.background_action_destructive.focused)
             theme
         else None)
      ?row_fg:
        (if deleting then
           Option.map
             (fun (theme : Tui_theme.t) ->
               theme.text_action_destructive.focused)
             theme
         else None)
      ~search_text:session.id ()
  in
  List.map (option "Pinned") pinned_sessions
  @ (listed
     |> List.filter (fun (s : session_entry) ->
            not (List.mem s.id pinned_ids))
     |> List.map (fun (session : session_entry) ->
            option
              (session_date_category ~now_ms session.updated_ms)
              session))

let session_dialog ?theme ?color_enabled ?current ?(all_projects = false)
    ?(tabs_enabled = true) ?(pinned = []) ?to_delete ?(filter = "")
    ?(selected = 0) ?(navigated = false) ?(search_state = `Idle)
    ?keybinds ?(new_designs = true)
    ~directory ~project_id ?project_name sessions =
  (* dialog-session-list.tsx: action labels and the delete-arm
     title read the resolved keybinds (shortcuts.get); without
     bindings the keybind.ts defaults show *)
  let label name default =
    match keybinds with
    | None -> Some default
    | Some bindings -> shortcut_label bindings name
  in
  (* session_list.rs: an unbound delete key leaves the confirm
     title's key empty ("Press  again to confirm"), it does not
     fall back to the default binding *)
  let delete_label =
    match keybinds with
    | None -> "ctrl+d"
    | Some _ -> Option.value (label "session.delete" "ctrl+d") ~default:""
  in
  let options =
    session_options ?theme ~all_projects ~tabs_enabled ~pinned ?to_delete
      ~delete_label ~directory ~project_id ~filter sessions
  in
  let action title name default =
    match label name default with
    | Some key -> [ (title, key) ]
    | None -> []
  in
  let actions =
    (if tabs_enabled then []
     else action "pin/unpin" "session.pin.toggle" "ctrl+f")
    @ action "delete" "session.delete" "ctrl+d"
    @ action "rename" "session.rename" "ctrl+r"
  in
  let scope =
    ((if all_projects then "current directory" else "all projects"), "ctrl+a")
  in
  (* dialog-session-list.tsx footerHints + dialog-select.tsx
     grouping: new designs put the scope hint in the secondary
     (left) group and the actions primary (right), and hide the
     quick-switch hint; legacy groups by side -- actions and the
     switch hint left, the scope hint (side: "right") right.
     The switch hint shows only with tabs disabled and at least
     one quick slot (pinned root, unarchived). *)
  let switch_hint =
    if new_designs || tabs_enabled then []
    else
      let slots =
        pinned
        |> List.filter (fun id ->
               List.exists
                 (fun (s : session_entry) ->
                   s.id = id && session_is_root s && not s.archived)
                 sessions)
        |> List.filteri (fun i _ -> i < 9)
      in
      match
        ( slots,
          label "session.quick_switch.1" "ctrl+x 1",
          label "session.quick_switch.9" "ctrl+x 9" )
      with
      | _ :: _, Some first, Some last ->
          [ ("switch", quick_switch_range first last) ]
      | _ -> []
  in
  let footer_actions, footer_secondary =
    if new_designs then (scope :: actions, 1)
    else
      let left = actions @ switch_hint in
      (left @ [ scope ], List.length left)
  in
  (* dialog-session-list.tsx searchState wording *)
  let query = Fuzzy.trim_rust filter in
  let message, message_error =
    match search_state with
    | `Loading -> ("Loading sessions\u{2026}", false)
    | `Searching -> ("Searching sessions\u{2026}", false)
    | `Error ->
        ( (if query = "" then "Could not load sessions."
           else "Could not search sessions. Change the search to try again."),
          true )
    | `Idle ->
        ((if query = "" then "No sessions available" else "No sessions found"), false)
  in
  let dialog =
    create ?theme ?color_enabled ~kind:Sessions
      ~title:
        (match (all_projects, project_name) with
         | false, Some name when name <> "" -> "Sessions for " ^ name
         | _ -> (I18n.tr "Sessions"))
      ~title_placeholder:
        (match (all_projects, project_name) with
         | false, Some name when name <> "" ->
             "Search sessions in " ^ name
         | _ -> (I18n.tr "Search sessions"))
      ~size:Large ~search_in_title:true ~skip_filter:true ~focus_current:false
      ~preserve_selection:true
      ~new_designs
      ~empty_view:message ~no_match_view:message
      ~empty_error:message_error
      ~footer_actions ~footer_secondary options
  in
  {
    dialog with
    filter;
    selected =
      max 0 (min selected (max 0 (List.length options - 1)));
    current;
    navigated;
  }

(* --- key handling --- *)

type key =
  | Char of string
  | Enter
  | Escape
  | Up
  | Down
  | Left
  | Right
  | Ctrl_p
  | Ctrl_n
  | Page_up
  | Page_down
  | Home
  | End
  | Backspace
  | Ctrl_c
  | Ctrl_r
  | Ctrl_d
  | Ctrl_a
  | Ctrl_e
  | Ctrl_u
  | Ctrl_w
  | Ctrl_k
  | Ctrl_s
  | Delete
  | Tab
  | Other

type action = Continue | Close | Select of string

let strip_suggested value =
  let prefix = "suggested:" in
  if
    String.length value > String.length prefix
    && String.sub value 0 (String.length prefix) = prefix
  then String.sub value (String.length prefix)
         (String.length value - String.length prefix)
  else value

(* ui/select.rs remember_selection / move_index: the landed row
   is remembered by value and category; landing nowhere (an
   empty list) leaves the memory standing. *)
let remember (state : state) =
  match selected_option state with
  | Some item ->
      {
        state with
        selection_memory =
          Some (item.value, item.category, item.model_identity);
      }
  | None -> state

let move (state : state) delta =
  let count = List.length (visible_options state) in
  if state.locked || count = 0 then state
  else
    (* select-controller.ts moveSelection wrap: past either end
       jumps to the opposite end, not modulo (page keys) *)
    let raw = state.selected + delta in
    let next = if raw < 0 then count - 1 else if raw >= count then 0 else raw in
    remember
      { state with selected = next; navigated = true; move_fired = true; scroll_reveal = true; scroll_center = true }

(* dialog-select.tsx moveSection: jump to the first row of the
   next/previous category section, wrapping around; sections are
   the grouped (first-seen category) order of visible rows. A
   flattened list (flat && filtering) is one unnamed section, and
   a missing selection counts as section -1, exactly as the
   original's findIndex arithmetic. *)
let move_section (state : state) direction =
  if state.locked then state
  else
  let options = visible_options state in
  let sections =
    if state.flat && state.filter <> "" then
      match options with [] -> [] | _ -> [ ("", 0) ]
    else
      List.fold_left
        (fun acc (index, (item : item)) ->
          let category = Option.value item.category ~default:"" in
          if List.exists (fun (name, _) -> name = category) acc then acc
          else acc @ [ (category, index) ])
        []
        (List.mapi (fun index item -> (index, item)) options)
  in
  match sections with
  | [] -> state
  | _ ->
      let count = List.length sections in
      let current_index =
        (* ui/select.rs move_section: the selected row's category
           unwraps to "" when uncategorized, so it finds the
           unnamed section its rows render under (the TS
           findIndex left it at -1; the Rust select does not).
           Only a selection past the list -- flat.get(selected)
           is None, as a no-match filter leaves it -- counts as
           section -1; the clamped selected_option would name
           the last row's section instead. *)
        match
          if state.selected < 0 then None
          else List.nth_opt options state.selected
        with
        | None -> -1
        | Some item ->
            let category = Option.value item.category ~default:"" in
            let rec find index = function
              | [] -> -1
              | (name, _) :: rest ->
                  if name = category then index else find (index + 1) rest
            in
            find 0 sections
      in
      let next =
        List.nth sections
          (((current_index + direction) mod count + count) mod count)
      in
      remember
        { state with selected = snd next; navigated = true; move_fired = true; scroll_reveal = true; scroll_center = true }

(* Delete one grapheme cluster, not one code point: combining
   marks / ZWJ emoji / flags must not split (2.6.1 non-ASCII
   input class). *)
let drop_last_char s =
  match List.rev (Tui_util.graphemes s) with
  | [] -> s
  | last :: _ -> String.sub s 0 (String.length s - String.length last)

(* dialog-select.tsx filter effect: a nonempty filter selects
   the first row; clearing it reselects the current row (centered)
   unless focusCurrent is false (sessions, manage accounts),
   where the selection stays. Backspace on an already-empty
   filter changes nothing and must not jump to the top. *)
let with_filter (state : state) filter =
  if filter = state.filter then state
  else if filter <> "" then
    (* ui/select.rs filter_changed: a nonempty filter moves to
       the first row only when a row matches; with no match the
       selected index stands, so clearing the filter reconciles
       back to it (options_changed) instead of the top *)
    let matched = visible_options { state with filter } <> [] in
    let selected = if matched then 0 else state.selected in
    (* a match lands on its first row (remembered); no match
       keeps the row the filter last showed remembered, so
       clearing the filter can keep it by value *)
    let state =
      if matched then state
      else
        match selected_option state with
        | Some item ->
            {
              state with
              selection_memory =
                Some (item.value, item.category, item.model_identity);
            }
        | None -> state
    in
    remember
      { state with filter; selected; navigated = true; move_fired = matched; scroll_offset = 0; scroll_reveal = true; scroll_center = true }
  else
    (* ui/select.rs filter_changed(""): options_changed first
       (preserveSelection keeps the row by value), then the
       focusTarget/current row is reselected when focusCurrent.
       Without either, the index only clamps (palette). *)
    let target =
      if state.focus_current then
        match state.focus_target with
        | Some _ as value -> value
        | None -> state.current
      else None
    in
    (* the current model row is reselected by its pair when the
       pair is known (dialogs/model.rs current: Option<Model>);
       a focus target still wins over it *)
    let target_identity =
      if state.focus_current && state.focus_target = None then
        state.current_identity
      else None
    in
    let find_matching matches =
      let options = visible_options { state with filter = "" } in
      let rec find index = function
        | [] -> None
        | (item : item) :: rest ->
            if matches item then Some index else find (index + 1) rest
      in
      find 0 options
    in
    let find_value value =
      find_matching (fun item -> item.value = value)
    in
    (* ui/select.rs options_changed: the remembered row is kept
       by value unless preserveSelection is off AND there is no
       focusTarget/current to reselect (current() is None) --
       only then does the index merely clamp (palette). A
       remembered row that is gone reconciles to the clamped
       index, never past the end of the cleared list; a
       focusTarget/current that is gone leaves that
       preserved/clamped selection standing. A value shown in
       several categories keeps its copy in the remembered
       category (index_in), not the first copy. *)
    let clamped =
      let count = List.length (visible_options { state with filter = "" }) in
      max 0 (min state.selected (max 0 (count - 1)))
    in
    let find_in_category (value, category, identity) =
      let options = visible_options { state with filter = "" } in
      let copies =
        List.filter_map
          (fun (index, (item : item)) ->
            if
              item.value = value
              && (identity = None || item.model_identity = identity)
            then Some (index, item)
            else None)
          (List.mapi (fun index item -> (index, item)) options)
      in
      match
        List.find_opt (fun (_, item) -> item.category = category) copies
      with
      | Some (index, _) -> Some index
      | None -> (
          match copies with (index, _) :: _ -> Some index | [] -> None)
    in
    (* the remembered row: the one the filter shows, or, after a
       no-match filter showed nothing, the one it last showed *)
    let previous =
      match selected_option state with
      | Some item ->
          Some (item.value, item.category, item.model_identity)
      | None -> state.selection_memory
    in
    let preserved =
      if
        state.preserve_selection || target <> None
        || target_identity <> None
      then
        match previous with
        | Some previous -> (
            match find_in_category previous with
            | Some index -> index
            | None -> clamped)
        | None -> clamped
      else clamped
    in
    let keep state =
      if
        state.preserve_selection || target <> None
        || target_identity <> None
      then remember state
      else state
    in
    let target_index =
      match target_identity with
      | Some identity ->
          find_matching (fun item -> item.model_identity = Some identity)
      | None -> (
          match target with
          | Some value -> find_value value
          | None -> None)
    in
    match (target, target_identity) with
    | Some _, _ | _, Some _ -> (
        match target_index with
        | Some index ->
            remember
              { state with filter; selected = index; navigated = false; move_fired = true; scroll_offset = 0; scroll_reveal = true; scroll_center = true }
        | None ->
            keep
              { state with filter; selected = preserved; move_fired = false; scroll_center = false; scroll_reveal = true })
    | None, None ->
        keep
          { state with filter; selected = preserved; move_fired = false; scroll_center = false; scroll_reveal = true }


(* --- prompt cursor editing (hide_list + render_filter) ---
   The filter is the prompt text; the cursor is a byte offset
   kept on grapheme boundaries. Left/Right/Home/End and
   Ctrl-A/E/U/W/K/Delete/Backspace edit at the cursor instead
   of only appending. *)
let with_filter_cursor (state : state) filter =
  let state = with_filter state filter in
  { state with filter_cursor = String.length state.filter }

let prompt_mode (state : state) =
  state.hide_list && state.render_filter && not state.locked

let body_mode (state : state) =
  state.hide_list && not state.render_filter

let grapheme_offsets text =
  let rec go offset = function
    | [] -> [ offset ]
    | g :: rest -> offset :: go (offset + String.length g) rest
  in
  go 0 (Tui_util.graphemes text)

let clamp_cursor (state : state) =
  let len = String.length state.filter in
  let cursor = max 0 (min len state.filter_cursor) in
  (* snap back to a grapheme boundary *)
  let offsets = grapheme_offsets state.filter in
  List.fold_left
    (fun acc offset -> if offset <= cursor then offset else acc)
    0 offsets

let with_cursor (state : state) filter cursor =
  let state = { state with filter; filter_cursor = cursor } in
  { state with filter_cursor = clamp_cursor state }

let prompt_edit (state : state) key =
  let text = state.filter in
  let cursor = clamp_cursor state in
  let before = String.sub text 0 cursor in
  let after =
    String.sub text cursor (String.length text - cursor)
  in
  let offsets = grapheme_offsets text in
  let prev_offset =
    List.fold_left
      (fun acc offset -> if offset < cursor then offset else acc)
      0 offsets
  in
  let next_offset =
    match List.find_opt (fun offset -> offset > cursor) offsets with
    | Some offset -> offset
    | None -> String.length text
  in
  match key with
  | Left -> Some { state with filter_cursor = prev_offset }
  | Right -> Some { state with filter_cursor = next_offset }
  | Home | Ctrl_a -> Some { state with filter_cursor = 0 }
  | End | Ctrl_e ->
      Some { state with filter_cursor = String.length text }
  | Backspace ->
      if cursor = 0 then Some state
      else
        Some
          (with_cursor state
             (String.sub text 0 prev_offset ^ after)
             prev_offset)
  | Delete ->
      if cursor >= String.length text then Some state
      else
        Some
          (with_cursor state
             (before
              ^ String.sub text next_offset
                  (String.length text - next_offset))
             cursor)
  | Ctrl_u -> Some (with_cursor state after 0)
  | Ctrl_k -> Some (with_cursor state before cursor)
  | Ctrl_w ->
      (* delete word before cursor: trailing spaces, then the
         word itself (grapheme-safe via offsets) *)
      let graphemes = Tui_util.graphemes before in
      let rec drop_spaces = function
        | [] -> []
        | g :: rest when String.trim g = "" -> drop_spaces rest
        | kept -> kept
      in
      let rec drop_word = function
        | [] -> []
        | g :: rest when String.trim g <> "" -> drop_word rest
        | kept -> kept
      in
      let kept =
        graphemes |> List.rev |> drop_spaces |> drop_word
        |> List.rev
      in
      let kept_text = String.concat "" kept in
      Some
        (with_cursor state (kept_text ^ after)
           (String.length kept_text))
  | Char inserted ->
      Some
        (with_cursor state (before ^ inserted ^ after)
           (cursor + String.length inserted))
  | _ -> None

(* Select search box cursor editing: same editor as the
   prompt (Left/Right/Ctrl-A/E/U/W/K/Delete/Backspace/Char
   at the cursor), Home/End stay list navigation. A filter
   change reconciles the selection like typing always did. *)
let filter_edit (state : state) key =
  if
    state.hide_list || not state.render_filter || state.locked
  then None
  else
    match key with
    | Left | Right | Ctrl_a | Ctrl_e | Ctrl_u | Ctrl_w | Ctrl_k
    | Delete | Backspace | Char _ -> (
        match prompt_edit state key with
        | None -> None
        | Some edited ->
            if edited.filter = state.filter then Some edited
            else
              Some
                {
                  (with_filter state edited.filter) with
                  filter_cursor = edited.filter_cursor;
                })
    | _ -> None

(* alert/confirm body scrolling: Up/Down line, PageUp/Down
   page, Home/End ends; clamped at render/layout *)
let body_scroll_step (state : state) key =
  let page = 10 in
  match key with
  | Up | Ctrl_p ->
      Some { state with body_scroll = max 0 (state.body_scroll - 1) }
  | Down | Ctrl_n ->
      Some { state with body_scroll = state.body_scroll + 1 }
  | Page_up ->
      Some
        { state with body_scroll = max 0 (state.body_scroll - page) }
  | Page_down ->
      Some { state with body_scroll = state.body_scroll + page }
  | Home -> Some { state with body_scroll = 0 }
  | End -> Some { state with body_scroll = max_int / 2 }
  | _ -> None

(* dialog-select.tsx keymap: navigation/submit resolve through
   the dialog.select.* keybind registry; escape/ctrl+c close,
   backspace/typing filter. [key_string] is the canonical
   config/keybind.ts notation for the event. *)
let step_bound bindings key_string (state : state) key =
  let state = { state with move_fired = false } in
  let preempt =
    if prompt_mode state then prompt_edit state key
    else if body_mode state then body_scroll_step state key
    else filter_edit state key
  in
  match preempt with
  | Some state -> (state, Continue)
  | None ->
  let bound name =
    match key_string with
    | Some ks -> Tui_keybind.matches bindings name ks
    | None -> false
  in
  if state.section_navigation && key_string = Some "alt+up" then
    (move_section state (-1), Continue)
  else if state.section_navigation && key_string = Some "alt+down" then
    (move_section state 1, Continue)
  else if bound "dialog.select.prev" then (move state (-1), Continue)
  else if bound "dialog.select.next" then (move state 1, Continue)
  else if bound "dialog.select.page_up" then (move state (-10), Continue)
  else if bound "dialog.select.page_down" then (move state 10, Continue)
  else if bound "dialog.select.home" then
    if state.locked then (state, Continue)
    else
      (remember { state with selected = 0; navigated = true; move_fired = visible_options state <> []; scroll_reveal = true; scroll_center = false }, Continue)
  else if bound "dialog.select.end" then
    (* ui/select.rs dialog.select.end: no row, no move -- the
       selected index stands, as on a no-match filter *)
    let count = List.length (visible_options state) in
    if state.locked || count = 0 then (state, Continue)
    else
    (remember { state with selected = count - 1; navigated = true; move_fired = true; scroll_reveal = true; scroll_center = false }, Continue)
  else if bound "dialog.select.submit" then
    if state.locked then (state, Continue)
    else
    match selected_option state with
    | None -> (state, Continue)
    | Some item -> (state, Select (strip_suggested item.value))
  else
    match key with
    | Escape -> (state, Close)
    | Ctrl_c when state.filter <> "" ->
        (* ui/dialog.tsx: ctrl+c clears the focused editor text
           before it closes the dialog *)
        (with_filter state "", Continue)
    | Ctrl_c -> (state, Close)
    | Backspace when state.render_filter && not state.locked ->
        (with_filter_cursor state (drop_last_char state.filter),
         Continue)
    | Char text when state.render_filter && not state.locked ->
        (with_filter_cursor state (state.filter ^ text), Continue)
    | _ -> (state, Continue)

let step (state : state) key =
  let state = { state with move_fired = false } in
  let preempt =
    if prompt_mode state then prompt_edit state key
    else if body_mode state then body_scroll_step state key
    else filter_edit state key
  in
  match preempt with
  | Some state -> (state, Continue)
  | None -> (
      match key with
  | Escape -> (state, Close)
  | Ctrl_c when state.filter <> "" -> (with_filter state "", Continue)
  | Ctrl_c -> (state, Close)
  | Up | Ctrl_p -> (move state (-1), Continue)
  | Down | Ctrl_n -> (move state 1, Continue)
  | Page_up -> (move state (-10), Continue)
  | Page_down -> (move state 10, Continue)
  | Home when state.locked -> (state, Continue)
  | Home -> (remember { state with selected = 0; navigated = true; move_fired = visible_options state <> []; scroll_reveal = true; scroll_center = false }, Continue)
  | End when state.locked -> (state, Continue)
  | End ->
      let count = List.length (visible_options state) in
      if count = 0 then (state, Continue)
      else
        (remember { state with selected = count - 1; navigated = true; move_fired = true; scroll_reveal = true; scroll_center = false }, Continue)
  | Enter when state.locked -> (state, Continue)
  | Enter -> (
      match selected_option state with
      | None -> (state, Continue)
      | Some item -> (state, Select (strip_suggested item.value)))
  | Backspace when state.render_filter && not state.locked ->
      (with_filter_cursor state (drop_last_char state.filter),
       Continue)
  | Char text when state.render_filter && not state.locked ->
      (with_filter_cursor state (state.filter ^ text), Continue)
      | Backspace | Char _ | Left | Right | Ctrl_r | Ctrl_d | Ctrl_a
        | Ctrl_e | Ctrl_u | Ctrl_w | Ctrl_k | Ctrl_s | Delete | Tab | Other ->
          (state, Continue))

(* Outside a dialog: ctrl+p opens the palette; leader ctrl+x then a
   key runs the bound command (config/keybind.ts). *)
(* registerTimedLeader: pending until deadline (epoch seconds),
   config leader.timeout default 2000ms *)
type leader_state = Idle | Leader_pending of float

type global_action =
  | Open_palette
  | Run_command of string
  | Leader_armed
  | Noop

let leader_commands =
  [
    ("q", "app.exit");
    ("n", "session.new");
    ("l", "session.list");
    ("m", "model.list");
    ("a", "agent.list");
    ("b", "session.sidebar.toggle");
    ("v", "session.tabs.toggle");
    ("s", "opencode.status");
    ("x", "session.export");
    ("g", "session.timeline");
    ("c", "session.compact");
    ("u", "session.undo");
    ("r", "session.redo");
    ("e", "prompt.editor");
    ("t", "terminal.toggle");
    ("f", "session.find");
    ("y", "messages.copy");
  ]

let global_step leader key =
  match (leader, key) with
  | Idle, Ctrl_p -> (Idle, Open_palette)
  | Idle, Char "\024" ->
      (Leader_pending (Unix.gettimeofday () +. 2.0), Leader_armed)
  | Leader_pending _, Char text -> (
      match List.assoc_opt text leader_commands with
      | Some command -> (Idle, Run_command command)
      | None -> (Idle, Noop))
  | Leader_pending _, _ -> (Idle, Noop)
  | Idle, _ -> (Idle, Noop)

(* --- rendering --- *)

let text_width = Tui.text_width
let truncate = Tui.truncate

let styled ?color state = Tui_theme.style ~enabled:(Option.value color ~default:state.color_enabled)

(* Group visible options by category in first-seen order; filtering
   flattens (dialog-select.tsx flatten when flat && filter). *)
let grouped (state : state) =
  let options = visible_options state in
  if state.flat && state.filter <> "" then [ ("", options) ]
  else begin
    (* Linear grouping: the model dialog can hold thousands of
       options; the naive append-per-item version spun the CPU for
       seconds on /models. Categories keep first-seen order, items
       keep their order within a category. *)
    let order = ref [] in
    let table : (string, item list ref) Hashtbl.t = Hashtbl.create 64 in
    List.iter
      (fun (item : item) ->
        let category = Option.value item.category ~default:"" in
        match Hashtbl.find_opt table category with
        | Some items -> items := item :: !items
        | None ->
            order := category :: !order;
            Hashtbl.add table category (ref [ item ]))
      options;
    List.rev_map
      (fun category -> (category, List.rev !(Hashtbl.find table category)))
      !order
  end


(* dialog-select.tsx optionDescription / optionFooter *)
let flatten (state : state) = state.flat && state.filter <> ""

(* ui/select.rs look / dialog-select.tsx optionDescription: an
   empty search description falls back to a non-empty
   description; grouped, only a description equal to its
   category ("" when uncategorized) is suppressed, so an empty
   description under a named category still shows (the row
   carries the separating space). An empty footer -- including
   an empty search footer, which blocks the category/footer
   fallback -- shows nothing. *)
let option_description (state : state) (item : item) =
  let nonempty = function Some text when text <> "" -> Some text | _ -> None in
  if flatten state then
    match nonempty item.search_description with
    | Some _ as value -> value
    | None -> nonempty item.description
  else
    match item.description with
    | Some text when text <> Option.value item.category ~default:"" ->
        Some text
    | _ -> None

let option_footer (state : state) (item : item) =
  let footer =
    if flatten state then
      match item.search_footer with
      | Some _ as value -> value
      | None -> (
          match item.category with
          | Some _ as value -> value
          | None -> item.footer)
    else item.footer
  in
  match footer with Some text when text <> "" -> Some text | _ -> None

(* ui/select.rs shown_title: the title cut to its title_width
   (61 by default), from the left when the option asks. Title
   spans replace it wholesale in option_row, uncut. *)
let shown_title (item : item) =
  match item.title_spans with
  | Some spans -> String.concat "" (List.map fst spans)
  | None ->
      if item.no_truncate then item.title
      else
        let limit = Option.value item.title_width ~default:61 in
        if item.truncate_left then truncate_left_chars limit item.title
        else truncate_chars limit item.title

(* ui/select.rs option_row: the title spans of one drawn line,
   colors kept; a span may itself carry line breaks, so the
   spans are split into lines before the line is picked. *)
let title_span_line_segments (item : item) line =
  match item.title_spans with
  | None -> None
  | Some spans ->
      let lines =
        List.fold_left
          (fun lines (part, color) ->
            match String.split_on_char '\n' part with
            | [] -> lines
            | first :: rest ->
                let lines =
                  match lines with
                  | [] -> [ [ (first, color) ] ]
                  | current :: done_lines ->
                      (current @ [ (first, color) ]) :: done_lines
                in
                List.fold_left
                  (fun lines segment -> [ (segment, color) ] :: lines)
                  lines rest)
          [] spans
        |> List.rev
      in
      List.nth_opt lines line

let breaks text =
  let count = ref 0 in
  String.iter (fun c -> if c = '\n' then incr count) text;
  !count

(* ui/select.rs option_rows: a row is as tall as its title and
   description lines or its footer lines, whichever is more
   (queued prompts carry multi-line titles), plus its details,
   which are separate entries here. *)
let option_row_height (state : state) (item : item) =
  (* ui/select.rs option_rows: description spans replace the
     description, so their breaks count instead of its -- even
     an empty span list, which counts none. *)
  let description_breaks =
    match item.description_spans with
    | Some spans ->
        List.fold_left (fun total (part, _) -> total + breaks part) 0 spans
    | None ->
        breaks (Option.value (option_description state item) ~default:"")
  in
  (* ui/select.rs option_rows: title spans count their own
     breaks, and a choice footer's breaks never count *)
  let title_breaks =
    match item.title_spans with
    | Some spans ->
        List.fold_left (fun total (part, _) -> total + breaks part) 0 spans
    | None -> breaks (shown_title item)
  in
  let footer_breaks =
    if item.choice_footer then 0
    else breaks (Option.value (option_footer state item) ~default:"")
  in
  1 + max (title_breaks + description_breaks) footer_breaks

let footer_visible ~active (item : item) =
  (not item.footer_selected_only) || active

(* Listed entries in render order: category headers (paddingTop 1
   unless first), option rows, detail lines under their row. *)
type entry =
  | Category of string * bool (* title, first *)
  | Option_row of int * item (* flat index *)
  | Detail_line of string

(* One-slot memo like visible_options: entries is rebuilt
   by layout, the pixel renderer and the line renderer on
   every frame; keyed by the physical visible-options list
   (memoized above for large lists) plus flat/filter, which
   is all grouped reads. *)
let entries_cache :
    (item list * bool * string * entry list) option ref =
  ref None

let rec entries (state : state) =
  let visible = visible_options state in
  match !entries_cache with
  | Some (options, flat, filter, result)
    when List.length visible > 500 && options == visible
         && flat = state.flat && filter = state.filter ->
      result
  | _ ->
      let result = entries_uncached state in
      if List.length visible > 500 then
        entries_cache :=
          Some (visible, state.flat, state.filter, result);
      result

and entries_uncached (state : state) =
  let index = ref 0 in
  let first = ref true in
  grouped state
  |> List.concat_map (fun (category, items) ->
         let header =
           if category = "" then []
           else [ Category (category, !first) ]
         in
         first := false;
         let rows =
           items
           |> List.concat_map (fun item ->
                  let row = Option_row (!index, item) in
                  incr index;
                  row :: List.map (fun d -> Detail_line d) item.details)
         in
         header @ rows)

(* Laid-out height: a category header takes a row per line of
   its name (plus the blank row unless first), an option row
   its option_row_height. *)
let entry_height (state : state) = function
  | Category (title, first) -> (if first then 1 else 2) + breaks title
  | Option_row (_, item) -> option_row_height state item
  | Detail_line _ -> 1

(* ui/select.rs list height counts one row per option, detail
   and header; line breaks in titles do not count, so a list of
   multi-line rows keeps its height and scrolls instead. *)
let counted_entry_height = function
  | Category (_, first) -> if first then 1 else 2
  | Option_row _ | Detail_line _ -> 1

(* --- geometry (ui/dialog.tsx + dialog-select.tsx) ---
   Box width dialogWidth capped at terminal-2, top gap height/4,
   paddingTop 1, header (search-in-title 1 row; otherwise title +
   optional description + blank + search input), gap 1, list
   scrollbox maxHeight floor(height/2)-6, reserved detail area,
   footerGap 1 + footer band 3 when actions exist, else one blank
   row at the bottom. Shared by the pixel renderer and mouse
   hit-testing so they cannot drift. *)
type layout = {
  box_x : int;
  box_y : int;
  box_width : int;
  header_y : int;
  header_height : int;
  list_y : int;
  list_height : int;
  scroll_offset : int; (* first visible entry row, in entry rows *)
  detail_y : int option;
  detail_height : int;
  footer_y : int option; (* band content row *)
  box_height : int;
  tight : bool; (* fit dialog dropped its vertical spacing *)
}


(* word-wrap line count (wrapMode="word"), for header/detail sizing *)
let wrap_line_count width text =
  if width <= 0 then 1
  else
    text |> String.split_on_char '\n'
    |> List.fold_left
         (fun total line ->
           let words =
             String.split_on_char ' ' line |> List.filter (fun w -> w <> "")
           in
           let lines, _ =
             List.fold_left
               (fun (lines, col) word ->
                 let w = text_width word in
                 if col = 0 then (lines, w)
                 else if col + 1 + w <= width then (lines, col + 1 + w)
                 else (lines + 1, w))
               (1, 0) words
           in
           total + lines)
         0

(* dialog-select.tsx searchInTitle: new-designs only, and not
   when renderFilter is off *)
let search_in_title (state : state) =
  state.new_designs && state.search_in_title && state.render_filter

(* DialogLayout inset: select dialogs pad to DIALOG_LIST_INSET
   (header/footer line up with the list gutter), the generic
   confirm/alert/prompt/show dialogs keep DIALOG_INSET. *)
let inset_of (state : state) =
  if state.hide_list then dialog_inset else dialog_list_inset

(* confirm/alert/show body message (DialogConfirm/DialogAlert
   children, not the header description): always shown, word
   wrapped, below a blank row under the header. It occupies the
   list area of the layout model. A prompt description instead
   sits in the header block above the input, also always shown
   (dialog-prompt.tsx description element). Only a select
   dialog's header description is new-designs-only. *)
let body_message (state : state) =
  if state.hide_list && not state.render_filter then state.description
  else None

let header_height ~width (state : state) =
  if search_in_title state then 1
  else if body_message state <> None then 1
  else
    1
    + (match
         (* ui/dialog.rs header: an empty description draws no
            row under the title *)
         if state.hide_list || state.new_designs then state.description
         else None
       with
       | Some text when text <> "" ->
           let inner =
             max 1
               (min (dialog_width state.size) (max 1 (width - 2))
               - (2 * inset_of state))
           in
           max 1 (wrap_line_count inner text)
       | Some _ | None -> 0)
    + (if state.render_filter then
         1
         + (if state.multiline_filter then
              let text =
                if state.filter = "" then state.title_placeholder
                else state.filter
              in
              let lines =
                List.length (String.split_on_char '\n' text)
              in
              max 3 (min 8 lines + if lines > 8 then 1 else 0)
            else 1)
       else 0)

(* word-wrap (wrapMode="word"), same algorithm as
   Tui_screens.wrap_words, for the line renderer *)
let wrap_words width text =
  if width <= 0 then [ text ]
  else
    text |> String.split_on_char '\n'
    |> List.concat_map (fun paragraph ->
           let words =
             String.split_on_char ' ' paragraph
             |> List.filter (( <> ) "")
           in
           match words with
           | [] -> [ "" ]
           | _ ->
               let lines, current =
                 List.fold_left
                   (fun (lines, current) word ->
                     let word =
                       if text_width word > width then truncate width word
                       else word
                     in
                     if current = "" then (lines, word)
                     else if
                       text_width current + 1 + text_width word <= width
                     then (lines, current ^ " " ^ word)
                     else (lines @ [ current ], word))
                   ([], "") words
               in
               lines @ [ current ])

(* alert/confirm body window: wrapped lines capped to the
   terminal, scrolled by body_scroll (Up/Down/PageUp/PageDown/
   Home/End, wheel), with a position indicator row reserved
   when the body overflows. Shared by both renderers. *)
let body_cap ~height = max 1 (height - (height / 4) - 8)

let body_wrapped ~width (state : state) =
  match body_message state with
  | None -> []
  | Some text ->
      let bw =
        min (dialog_width state.size) (max 1 (width - 2))
      in
      wrap_words (max 1 (bw - (2 * dialog_inset))) text

let body_window ~width ~height (state : state) =
  let lines = body_wrapped ~width state in
  let total = List.length lines in
  let cap = body_cap ~height in
  if total <= cap then lines
  else
    let window = max 1 (cap - 1) in
    let offset =
      max 0 (min (max 0 (total - window)) state.body_scroll)
    in
    let visible =
      List.filteri
        (fun i _ -> i >= offset && i < offset + window)
        lines
    in
    visible
    @ [
        Printf.sprintf "↑/↓ scroll · %d-%d of %d" (offset + 1)
          (offset + List.length visible) total;
      ]

(* dialog-select.tsx detail area: an explicit detail always
   reserves it; with clippedDescriptionDetail a row also reserves
   it when its description does not fit beside the (61-cell
   truncated) title, and the selected row's clipped description
   shows there, clamped to the rows left below the list. *)
let detail_row_text_width ~width (state : state) =
  min (dialog_width state.size) (max 0 (width - 2))
  - (2 * dialog_list_inset)

let detail_max_rows ~width ~height ~list_height (state : state) =
  let top =
    if state.centered then 0
    else int_of_float (Float.ceil (float_of_int height /. 4.0))
  in
  let header =
    if search_in_title state then 1
    else
      1
      + (match state.description with
         | Some text when state.new_designs && text <> "" -> 1
         | _ -> 0)
      + if state.render_filter then 2 else 0
  in
  let footer =
    if state.footer_actions <> [] || state.footer_text <> None then 3 else 0
  in
  let chrome = 3 + header + footer + 1 in
  ignore width;
  height - top - chrome - list_height

let clipped_detail ~width ~height ~list_height (state : state)
    (item : item) =
  let row_width = detail_row_text_width ~width state in
  let limit = height / 2 - 6 in
  if
    (not state.clipped_description_detail)
    || row_width < 10 || limit <= 0
    || detail_max_rows ~width ~height ~list_height state <= 0
    || item.detail <> None
  then None
  else
    (* dialog-select.tsx optionClippedDetail reads
       optionDescription/optionFooter, so a description equal
       to its category (suppressed on the row) never clips into
       the detail area, and a flattened row's search
       description/footer are what count *)
    match option_description state item with
    | None | Some "" -> None
    | Some description ->
        let trailing =
          match option_footer state item with
          | Some footer ->
              max 0 (text_width footer - item.footer_overhang) + 1
          | None -> 0
        in
        let title = shown_title item in
        if
          text_width title + 1 + text_width description
          <= row_width - trailing
        then None
        else Some description

(* dialog-select.tsx clampDetail: word-split into at most
   maxLines rows, the last truncated with an ellipsis *)
let clamp_detail text width max_lines =
  let truncate_width text =
    if text_width text <= width then text
    else if width <= 0 then ""
    else truncate (width - 1) text ^ "\xe2\x80\xa6"
  in
  let rec go lines rest =
    if rest = "" then text
    else if text_width rest <= width then
      String.concat "\n" (lines @ [ rest ])
    else if List.length lines = max_lines - 1 then
      String.concat "\n" (lines @ [ truncate_width rest ])
    else
      let fit = truncate width rest in
      let space =
        if
          String.length fit < String.length rest
          && rest.[String.length fit] = ' '
        then String.length fit
        else
          match String.rindex_opt fit ' ' with
          | Some index -> index
          | None -> -1
      in
      (* dialog-select.tsx clampDetail: the fallback split is
         fit.length || 1 in UTF-16 units, so a first character
         wider than the row still lands whole on its line (a
         byte split would corrupt it); the line is trimEnd and
         the rest trimStart, JS whitespace in full -- tabs,
         NBSP and the Unicode spaces, FEFF included -- not
         only the ASCII space the split itself looks for *)
      let split =
        if space > 0 then space
        else if fit <> "" then String.length fit
        else
          let decode = String.get_utf_8_uchar rest 0 in
          max 1 (Uchar.utf_decode_length decode)
      in
      let trim_js_side ~leading text =
        let cps = Fuzzy.codepoints text in
        let rec drop = function
          | cp :: rest when Fuzzy.is_js_whitespace cp -> drop rest
          | kept -> kept
        in
        let kept =
          if leading then drop cps else List.rev (drop (List.rev cps))
        in
        let buf = Buffer.create (String.length text) in
        List.iter (Fuzzy.encode_cp buf) kept;
        Buffer.contents buf
      in
      let line =
        trim_js_side ~leading:false (String.sub rest 0 split)
      in
      let rest =
        trim_js_side ~leading:true
          (String.sub rest split (String.length rest - split))
      in
      go (lines @ [ line ]) rest
  in
  go [] text

let detail_text ~width ~height ~list_height (state : state) =
  match selected_option state with
  | Some (item : item) -> (
      match item.detail with
      | Some _ as detail -> detail
      | None ->
          Option.map
            (fun description ->
              clamp_detail description
                (detail_row_text_width ~width state)
                (detail_max_rows ~width ~height ~list_height state))
            (clipped_detail ~width ~height ~list_height state item))
  | None -> None

(* dialog-select.tsx hasDetail / ui/select.rs detailed: the
   detail area reserves whenever an option carries a detail or
   a clipped description, in either design (the settings and
   model callers only set detail under new designs; no caller
   sets clippedDescriptionDetail since par375 aligned the skill
   dialog with dialogs/skill.rs) *)
let has_detail ~width ~height ~list_height (state : state) =
  List.exists
    (fun (item : item) ->
      item.detail <> None
      || clipped_detail ~width ~height ~list_height state item <> None)
    (visible_options state)

(* --- DialogFooter geometry (ui/dialog.tsx) ---
   secondary actions left, primary right. New designs: raised
   band, each item padded 1 cell a side (hover), secondary
   columnGap 1 / primary gap 1, secondary wraps. Legacy: plain
   text, gap 2, no band/padding. Narrow (<60): secondary group
   stacks in a column. [inset] is the DialogFooter inset prop
   (1 for DialogSelect, 0 for DialogLayout panels); the layout
   itself pads DIALOG_INSET, and the band gives back the item
   padding cell so labels keep their column. Cells are
   (action index, row, x, width) with x relative to the box. *)
(* dialog-model.tsx favorite action title is a function of the
   selected option: "unfavorite" on a favorite row, else
   "favorite" (new designs; legacy keeps the static "Favorite"). *)
let effective_footer_actions (state : state) =
  if state.kind <> Model then state.footer_actions
  else
    let favorite =
      match selected_option state with
      | Some item -> item.footer = Some "*"
      | None -> false
    in
    List.map
      (fun (title, key) ->
        if title = "favorite" || title = "unfavorite" then
          ((if favorite then "unfavorite" else "favorite"), key)
        else (title, key))
      state.footer_actions

let footer_item_width (title, key) =
  text_width title + if key = "" then 0 else 1 + text_width key

let footer_cells ~new_designs ~inset ~box_width ~width ~secondary actions =
  let indexed = List.mapi (fun i action -> (i, action)) actions in
  let rec split n acc = function
    | rest when n <= 0 -> (List.rev acc, rest)
    | [] -> (List.rev acc, [])
    | item :: rest -> split (n - 1) (item :: acc) rest
  in
  let secondary_items, primary_items = split secondary [] indexed in
  let pad = if new_designs then 1 else 0 in
  let cell_w action = footer_item_width action + (2 * pad) in
  let left = dialog_inset + inset - pad in
  let right = box_width - dialog_inset - inset + pad in
  let narrow = width < 60 in
  let primary_gap = if new_designs then 1 else 2 in
  let primary_width =
    List.fold_left (fun acc (_, a) -> acc + cell_w a) 0 primary_items
    + (primary_gap * max 0 (List.length primary_items - 1))
  in
  let primary_cells =
    let start = right - primary_width in
    let _, cells =
      List.fold_left
        (fun (x, acc) (index, action) ->
          (x + cell_w action + primary_gap, (index, 0, x, cell_w action) :: acc))
        (start, []) primary_items
    in
    List.rev cells
  in
  let secondary_cells =
    if narrow then
      List.mapi
        (fun row (index, action) -> (index, row, left, cell_w action))
        secondary_items
    else
      let gap = if new_designs then 1 else 2 in
      (* secondary wraps within the space left of the primary
         group (flexWrap + flexShrink under new designs; legacy
         keeps one row and may overflow like the original) *)
      let limit =
        if new_designs && primary_items <> [] then right - primary_width - 2
        else right
      in
      let _, _, cells =
        List.fold_left
          (fun (x, row, acc) (index, action) ->
            let w = cell_w action in
            let x, row =
              if x > left && x + w > limit then (left, row + 1) else (x, row)
            in
            (x + w + gap, row, (index, row, x, w) :: acc))
          (left, 0, []) secondary_items
      in
      List.rev cells
  in
  secondary_cells @ primary_cells

let footer_rows ~new_designs ~inset ~box_width ~width ~secondary actions =
  match actions with
  | [] -> 0
  | _ ->
      footer_cells ~new_designs ~inset ~box_width ~width ~secondary actions
      |> List.fold_left (fun acc (_, row, _, _) -> max acc (row + 1)) 1


let layout ~width ~height (state : state) =
  let width = max 1 width and height = max 1 height in
  let bw = min (dialog_width state.size) (max 1 (width - 2)) in
  let box_x = max 0 ((width - bw) / 2) in
  let header_h = header_height ~width state in
  let listed = entries state in
  let total_rows =
    List.fold_left (fun acc e -> acc + entry_height state e) 0 listed
  in
  let counted_rows =
    List.fold_left (fun acc e -> acc + counted_entry_height e) 0 listed
  in
  let limit = max 0 (height / 2 - 6) in
  let list_height =
    match body_message state with
    | Some text ->
        max 1
          (min (body_cap ~height)
             (wrap_line_count (max 1 (bw - (2 * dialog_inset))) text))
    | None ->
        if state.hide_list then 0
        else if listed = [] then 1
        else min counted_rows limit
  in
  let detail_height =
    if has_detail ~width ~height ~list_height state then
      1
      + (match detail_text ~width ~height ~list_height state with
         | Some text ->
             let inner = max 1 (bw - (2 * dialog_list_inset)) in
             max 1 (wrap_line_count inner text)
         | None -> 1)
    else 0
  in
  let has_footer =
    state.footer_actions <> [] || state.buttons <> []
    || state.footer_text <> None
  in
  (* loose box: pad + header + gap + list + detail + footer
     gap/band or trailing pad (DialogLayout chrome). The footer
     term is blank + content + bottom row: a new-designs footer
     band pads its content with a row above and below (rows + 3
     with the gap), a legacy footer / DialogButtons row /
     footer text is blank + row + bottom pad. *)
  let footer_row_count =
    if state.footer_actions <> [] then
      footer_rows ~new_designs:state.new_designs ~inset:1 ~box_width:bw
        ~width ~secondary:state.footer_secondary
        (effective_footer_actions state)
    else if has_footer then 1
    else 0
  in
  let footer_term =
    if state.footer_actions <> [] then
      footer_row_count + if state.new_designs then 3 else 2
    else if has_footer then 3
    else 1
  in
  let loose_height =
    1 + header_h + 1 + list_height + detail_height + footer_term
  in
  (* ui/dialog.tsx fit/tight: tight once content exceeds the
     terminal, dropping pad/gap/trailing rows; top gap raised
     so nothing is cut *)
  let tight = state.fit && loose_height > height in
  let box_height = if tight then loose_height - 3 else loose_height in
  let base_y = int_of_float (Float.ceil (float_of_int height /. 4.0)) in
  let box_y =
    if state.centered then max 0 ((height - box_height) / 2)
    else if state.fit then
      let trailing = if tight then 0 else 1 in
      max 0 (min base_y (height - (box_height - trailing)))
    else base_y
  in
  let head = if tight then header_h else 1 + header_h + 1 in
  let list_y = box_y + head in
  let selected_row =
    let rec go row = function
      | [] -> 0
      | Option_row (index, _) :: _ when index = state.selected -> row
      | entry :: rest -> go (row + entry_height state entry) rest
    in
    go 0 listed
  in
  let scroll_offset =
    if list_height <= 0 then 0
    else
      let base =
        if
          (not state.navigated) && state.focus_current
          && (state.focus_target <> None || state.current <> None)
        then
          (* dialog-select.tsx scrollAfterLayout(center=true) on
             open, for focusTarget as well as current
             (ui/select.rs focus_initial); clearing the filter
             reselects it centered too (with_filter) *)
          selected_row - (list_height / 2)
        else state.scroll_offset
      in
      (* scrollToSelection(center=true) on move/section/filter:
         the selected row sits mid-list, clamped at both ends.
         center=false (home/end, options refresh): scroll only
         when the selection leaves the view; reveal at the near
         edge, first option scrolls to 0 (category header
         visible). Wheel/hover set scroll_reveal=false and
         navigated=true: the view moves alone, and the initial
         current-centering above must not override it. *)
      let desired =
        if state.scroll_center then selected_row - (list_height / 2)
        else if not state.scroll_reveal then base
        else if selected_row < base then
          if state.selected = 0 then 0 else selected_row
        else if selected_row >= base + list_height then
          selected_row - list_height + 1
        else base
      in
      max 0 (min (max 0 (total_rows - list_height)) desired)
  in
  let after_list = list_y + list_height + detail_height in
  (* first footer content row: the blank gap row sits at
     after_list, and a new-designs footer band adds its own top
     padding row before the actions. Buttons/footer-text/legacy
     actions start one row below the gap. *)
  let footer_y =
    if has_footer then
      Some
        (after_list
        + if tight then 0
          else if state.footer_actions <> [] && state.new_designs then 2
          else 1)
    else None
  in
  {
    box_x;
    box_y;
    box_width = bw;
    header_y = box_y + if tight then 0 else 1;
    header_height = header_h;
    list_y;
    list_height;
    scroll_offset;
    detail_y =
      (if detail_height > 0 then Some (list_y + list_height) else None);
    detail_height;
    footer_y;
    box_height;
    tight;
  }

(* Entry at a terminal cell, if it is an option row. *)
let option_at ~width ~height (state : state) ~x ~y =
  let lay = layout ~width ~height state in
  if x < lay.box_x || x >= lay.box_x + lay.box_width then None
  else if y < lay.list_y || y >= lay.list_y + lay.list_height then None
  else
    let target = lay.scroll_offset + (y - lay.list_y) in
    let rec go row = function
      | [] -> None
      | entry :: rest ->
          let h = entry_height state entry in
          if target >= row && target < row + h then
            match entry with
            | Option_row (index, item) -> Some (index, item)
            | _ -> None
          else go (row + h) rest
    in
    go 0 (entries state)

(* Persist the effective view offset after a keyboard move, like
   the original scrollbox: the next reveal starts from here. *)
let sync_scroll ~width ~height (state : state) =
  let lay = layout ~width ~height state in
  (* the centered offset is now the scrollbox position; a later
     resize/refresh keeps it instead of recentering *)
  if lay.scroll_offset = state.scroll_offset && not state.scroll_center
  then state
  else
    { state with scroll_offset = lay.scroll_offset; scroll_center = false }

(* dialog-select.tsx scrollbox wheel: the view scrolls, the
   selection stays (scrollAcceleration default step 3 rows). *)
let wheel_step ~width ~height (state : state) delta =
  if body_mode state then
    {
      state with
      body_scroll = max 0 (state.body_scroll + delta);
      navigated = true;
    }
  else
  let lay = layout ~width ~height state in
  let total_rows =
    List.fold_left (fun acc e -> acc + entry_height state e) 0 (entries state)
  in
  let max_offset = max 0 (total_rows - lay.list_height) in
  {
    state with
    scroll_offset = max 0 (min max_offset (lay.scroll_offset + delta));
    scroll_reveal = false;
    scroll_center = false;
    navigated = true;
  }

let inside_box ~width ~height (state : state) ~x ~y =
  let lay = layout ~width ~height state in
  x >= lay.box_x && x < lay.box_x + lay.box_width && y >= lay.box_y
  && y < lay.box_y + lay.box_height

(* esc close label cell span in the header row *)
let close_at ~width ~height (state : state) ~x ~y =
  let lay = layout ~width ~height state in
  y = lay.header_y
  && x >= lay.box_x + lay.box_width - inset_of state - 3
  && x < lay.box_x + lay.box_width - inset_of state

(* DialogButtons cell span: right-aligned at the layout inset,
   each button padded 1 cell a side, no gap (ui/dialog.tsx
   DialogButtons onMouseOver/onMouseUp). *)
let button_at ~width ~height (state : state) ~x ~y =
  let lay = layout ~width ~height state in
  match lay.footer_y with
  | Some fy when y = fy && state.buttons <> [] ->
      let total =
        List.fold_left
          (fun acc label -> acc + text_width label + 2)
          0 state.buttons
      in
      let start = lay.box_x + lay.box_width - inset_of state - total in
      let rec go index cx = function
        | [] -> None
        | label :: rest ->
            let w = text_width label + 2 in
            if x >= cx && x < cx + w then Some index
            else go (index + 1) (cx + w) rest
      in
      go 0 start state.buttons
  | _ -> None

(* Footer action index at a cell: the exact cells the footer
   renders (footer_cells), including narrow stacking. *)
let footer_action_at ~width ~height (state : state) ~x ~y =
  let lay = layout ~width ~height state in
  match lay.footer_y with
  | Some fy when y >= fy ->
      footer_cells ~new_designs:state.new_designs ~inset:1
        ~box_width:lay.box_width ~width
        ~secondary:state.footer_secondary
        (effective_footer_actions state)
      |> List.find_map (fun (index, row, cx, w) ->
             if y = fy + row && x >= lay.box_x + cx && x < lay.box_x + cx + w
             then Some index
             else None)
  | _ -> None

(* --- mouse (dialog-select.tsx onMouseMove/Down/Up, dialog.tsx
   backdrop + esc label) --- *)

type mouse_kind = Mouse_move | Mouse_down | Mouse_up

type mouse_action =
  | Mouse_continue
  | Mouse_close
  | Mouse_select of string
  | Mouse_footer of int
  | Mouse_button of int (* DialogButtons index *)

let mouse_step ~width ~height (state : state) kind ~x ~y =
  let state = { state with move_fired = false } in
  match kind with
  (* ui/select.rs row_mouse: a press leaves the rows alone (the
     release selects); DialogButtons likewise act on hover/up.
     The backdrop dismiss flag is the caller's press handling. *)
  | Mouse_down -> (state, Mouse_continue)
  | Mouse_move when state.locked && button_at ~width ~height state ~x ~y = None ->
      (state, Mouse_continue)
  | Mouse_move -> (
      match button_at ~width ~height state ~x ~y with
      | Some index ->
          (* DialogButtons onMouseOver sets the active button *)
          ({ state with selected = index }, Mouse_continue)
      | None -> (
          match option_at ~width ~height state ~x ~y with
          | Some (index, _) ->
              let lay = layout ~width ~height state in
              ( remember
                  {
                    state with
                    selected = index;
                    navigated = true;
                    move_fired = index <> state.selected;
                    scroll_offset = lay.scroll_offset;
                    scroll_reveal = false;
                    scroll_center = false;
                  },
                Mouse_continue )
          | None -> (state, Mouse_continue)))
  | Mouse_up -> (
      match button_at ~width ~height state ~x ~y with
      | Some index -> ({ state with selected = index }, Mouse_button index)
      | None -> (
          match option_at ~width ~height state ~x ~y with
          | Some (index, item) when not state.locked ->
              let lay = layout ~width ~height state in
              ( remember
                  {
                    state with
                    selected = index;
                    navigated = true;
                    move_fired = true;
                    scroll_offset = lay.scroll_offset;
                    scroll_reveal = false;
                    scroll_center = false;
                  },
                Mouse_select (strip_suggested item.value) )
          | Some _ -> (state, Mouse_continue)
          | None ->
              if close_at ~width ~height state ~x ~y then
                (state, Mouse_close)
              else
                match footer_action_at ~width ~height state ~x ~y with
                | Some index -> (state, Mouse_footer index)
                | None ->
                    if inside_box ~width ~height state ~x ~y then
                      (state, Mouse_continue)
                    else (state, Mouse_close)))

(* component/spinner.tsx: SPINNER_FRAMES at 80ms while
   animations run, "⋯" when they are off. The session-list /
   open-dialog running gutter carries the "◐" sentinel from
   the snapshot layer; it renders as this spinner, never as
   the sentinel glyph itself. *)
let spinner_frames =
  [ "⠋"; "⠙"; "⠹"; "⠸"; "⠼"; "⠴"; "⠦"; "⠧"; "⠇"; "⠏" ]

let spinner_glyph ~frame ~animations =
  if not animations then "\u{22ef}"
  else
    List.nth spinner_frames
      (((frame mod List.length spinner_frames)
       + List.length spinner_frames)
      mod List.length spinner_frames)

(* prompt text as typed; the original DialogPrompt textarea
   shows only the hardware cursor at the edit position, no
   in-text cursor glyph (a drawn block next to the hardware
   cursor read as a double cursor). Secret prompts show a
   fixed eight stars whatever the real length (length must
   not leak), hardware cursor after the stars. *)
let prompt_display_single (state : state) =
  if state.filter = "" then state.title_placeholder
  else if state.mask_filter then "********"
  else state.filter

(* hardware-cursor column inside the dialog input row, from
   the input's left edge: edit position for plain text, after
   the fixed stars for secret prompts, 0 over the placeholder *)
let prompt_cursor_col (state : state) =
  if state.filter = "" then 0
  else if state.multiline_filter then
    let cursor = clamp_cursor state in
    let before = String.sub state.filter 0 cursor in
    let line =
      match List.rev (String.split_on_char '\n' before) with
      | last :: _ -> last
      | [] -> ""
    in
    if state.mask_filter then
      if String.trim line = "" then 0 else 8
    else text_width line
  else if state.mask_filter then 8
  else
    let cursor = clamp_cursor state in
    text_width (String.sub state.filter 0 cursor)

(* multiline prompt textbox rows: at least 3, at most 8,
   one masked row per line (secret), hardware cursor on the
   cursor's line; extra lines collapse to a count row *)
let prompt_lines (state : state) =
  if not state.multiline_filter then [ prompt_display_single state ]
  else
    let text =
      if state.filter = "" then state.title_placeholder
      else state.filter
    in
    let lines = String.split_on_char '\n' text in
    let cursor_line =
      if state.filter = "" then 0
      else
        let cursor = clamp_cursor state in
        String.sub state.filter 0 cursor
        |> String.split_on_char '\n' |> List.length |> pred
    in
    let shown =
      List.mapi
        (fun _i line ->
          let shown =
            if state.filter = "" then line
            else if state.mask_filter then
              if String.trim line = "" then "" else "********"
            else line
          in
          shown)
        lines
    in
    let total = List.length shown in
    let cap = 8 in
    let window =
      if total <= cap then shown
      else
        let start =
          max 0 (min (total - cap) (cursor_line - (cap / 2)))
        in
        List.filteri (fun i _ -> i >= start && i < start + cap) shown
        @ [ Printf.sprintf "… %d lines total" total ]
    in
    window
    @ List.init
        (max 0 (3 - List.length window))
        (fun _ -> "")

let prompt_display (state : state) =
  String.concat "\n" (prompt_lines state)

(* hardware-cursor row inside the prompt block (0-based) and
   the block's row count, for multiline textboxes whose
   cursor line is not the last row *)
let prompt_cursor_row (state : state) =
  if not state.multiline_filter then 0
  else
    let lines =
      String.split_on_char '\n'
        (if state.filter = "" then state.title_placeholder
         else state.filter)
    in
    let total = List.length lines in
    let cursor_line =
      if state.filter = "" then 0
      else
        let cursor = clamp_cursor state in
        String.sub state.filter 0 cursor
        |> String.split_on_char '\n' |> List.length |> pred
    in
    let cap = 8 in
    if total <= cap then cursor_line
    else
      let start =
        max 0 (min (total - cap) (cursor_line - (cap / 2)))
      in
      cursor_line - start

let prompt_row_count (state : state) =
  List.length (prompt_lines state)
let render_lines ?color ?(frame = 0) ?(animations = true) ~width ~height
    (state : state) =
  let theme = state.theme in
  let width, height = Tui_util.clamp_terminal_size width height in
  let box_width = min (dialog_width state.size) (max 1 (width - 2)) in
  let left = max 0 ((width - box_width) / 2) in
  let lay = layout ~width ~height state in
  let top = lay.box_y in
  let tight = lay.tight in
  let bg = theme.dialog_background_base in
  let blank_backdrop = String.make width ' ' in
  let dialog_line segments =
    (* segments: (visible_width, rendered) covering box_width cells *)
    let rendered = String.concat "" (List.map snd segments) in
    let visible = List.fold_left (fun acc (w, _) -> acc + w) 0 segments in
    String.make left ' ' ^ rendered
    ^ styled ?color state ~bg (String.make (max 0 (box_width - visible)) ' ')
    ^ String.make (max 0 (width - left - box_width)) ' '
  in
  let inset_line ?(inset = inset_of state) text fg bold =
    let visible = truncate (box_width - (inset * 2)) text in
    dialog_line
      [
        (inset, styled ?color state ~bg (String.make inset ' '));
        (text_width visible, styled ?color state ~fg ~bg ~bold visible);
      ]
  in
  (* header: search input in place of the title, esc at the right *)
  let search_visible =
    if state.filter = "" then state.title_placeholder
    else if state.mask_filter then "********"
    else state.filter
  in
  let search_fg =
    if state.filter = "" then theme.text_muted else theme.text_base
  in
  let header =
    let inner = box_width - (dialog_list_inset * 2) in
    let shown = truncate (max 0 (inner - 4)) search_visible in
    let gap = max 1 (inner - text_width shown - 3) in
    dialog_line
      [
        (dialog_list_inset, styled ?color state ~bg (String.make dialog_list_inset ' '));
        (text_width shown, styled ?color state ~fg:search_fg ~bg shown);
        (gap, styled ?color state ~bg (String.make gap ' '));
        (3, styled ?color state ~fg:theme.text_muted ~bg "esc");
      ]
  in
  (* ui/select.rs option_line: a value shown twice is marked
     current on every copy in the first copy's category
     (index_of == index_in(category) does not name the row), and
     on no copy in another category (Favorites vs provider) *)
  let is_current_value (item : item) =
    match state.current_identity with
    | Some identity -> item.model_identity = Some identity
    | None -> (
        match state.current with
        | Some value -> value = item.value
        | None -> false)
  in
  let first_current_category =
    List.find_map
      (fun (item : item) ->
        if is_current_value item then Some item.category else None)
      (visible_options state)
  in
  let row index (item : item) =
    let active = (not state.locked) && index = state.selected in
    let current =
      item.current
      || (is_current_value item
         && first_current_category = Some item.category)
    in
    let description = option_description state item in
    (* ui/select.rs option_row: an option's own bg/fg apply only
       on the active row (the stash/delete confirm row) *)
    let row_bg =
      if active then
        Option.value item.row_bg ~default:theme.background_action_primary.focused
      else bg
    in
    let title_fg =
      (* ui/select.rs title spans keep their color on the active
         row too (the muted `+N more` row) *)
      if item.title_muted then theme.text_muted
      else if active then
        Option.value item.row_fg ~default:theme.text_action_primary.focused
      else if current && not state.new_designs then
        theme.text_formfield.selected
      else theme.text_base
    in
    let secondary_fg =
      if active then theme.text_action_secondary.focused else theme.text_muted
    in
    (* ui/select.rs option_row: footer_fg wins and stays on the
       active row; footerColor only off the active row *)
    let footer_fg =
      match item.footer_fg with
      | Some color -> color
      | None ->
          if active then secondary_fg
          else if item.footer_danger then theme.text_feedback_error.base
          else if item.footer_warning then theme.text_feedback_warning.base
          else if item.footer_success then theme.text_feedback_success.base
          else if item.footer_info then theme.text_feedback_info.base
          else secondary_fg
    in
    (* legacy rows have no selection bar (1-cell scroll pad) and
       mark current with ●; new designs ┃ + ▪ *)
    let bar = if active && state.new_designs then "┃" else " " in
    (* DialogSelectRow: a gutter takes the current marker's cell.
       dialog-session-list.tsx sessionStatusGutter colors: the
       attention ! / ? is feedback-warning bold (the focused
       row color wins there), the running spinner takes the row
       color, and the slot-number / open-tab ▪ fallbacks are
       hue.accent[200]. The bare current marker is
       text.formfield.selected under new designs, the row text
       color otherwise. *)
    let marker, marker_fg, marker_bold =
      match item.gutter with
      | Some ("!" | "?" as glyph) ->
          ( glyph,
            (if active then theme.text_action_primary.focused
             else theme.text_feedback_warning.base),
            true )
      | Some "\u{25d0}" ->
          ( spinner_glyph ~frame ~animations,
            (if current && not active then theme.text_formfield.selected
             else title_fg),
            false )
      | Some glyph
        when glyph = "\u{25aa}"
             || (glyph <> ""
                 && String.for_all
                      (fun c -> c >= '0' && c <= '9')
                      glyph) ->
          (glyph, Tui_theme.hue_get theme.hue.accent 200, false)
      | Some "\u{2713}" ->
          (* dialogs/integration list_options: the connected
             check's gutter ignores the row color, always
             feedback success *)
          ("\u{2713}", theme.text_feedback_success.base, false)
      | Some "x" ->
          (* feature-plugins/system/plugins.tsx: a failed
             plugin's gutter x is feedback error, kept on the
             highlighted row *)
          ("x", theme.text_feedback_error.base, false)
      | Some glyph ->
          (* ui/select.rs option_row: a gutter draws in the row
             color it is handed -- formfield.selected for the
             current row off the highlight, else the row text *)
          ( glyph,
            (if current && not active then
               theme.text_formfield.selected
             else title_fg),
            false )
      | None ->
          if current then
            ( (if state.new_designs then "▪" else "●"),
              (if state.new_designs then theme.text_formfield.selected
               else title_fg),
              false )
          else (" ", theme.text_formfield.selected, false)
    in
    (* bar(1) + padding to list inset, marker in the gutter cell.
       ui/select.rs option_row: the title (61 chars) and the
       description after it form one text, so a multi-line title
       or description takes that many rows, the footer beside
       them from the top; the bar and marker sit on the first. *)
    let title_col = dialog_list_inset in
    let footer_lines =
      String.split_on_char '\n' (Option.value (option_footer state item) ~default:"")
    in
    let footer_width =
      List.fold_left (fun acc line -> max acc (text_width line)) 0 footer_lines
    in
    let title_budget =
      box_width - title_col - dialog_list_inset + item.footer_overhang
      - (if footer_width = 0 then 0 else footer_width + 1)
    in
    let title_lines = String.split_on_char '\n' (shown_title item) in
    let text_lines =
      match description with
      | None -> List.map (fun line -> (line, "")) title_lines
      | Some text -> (
          match String.split_on_char '\n' text with
          | [] -> List.map (fun line -> (line, "")) title_lines
          | first :: rest ->
              let rec attach = function
                | [] -> [ ("", " " ^ first) ]
                | [ last ] -> [ (last, " " ^ first) ]
                | line :: lines -> (line, "") :: attach lines
              in
              attach title_lines @ List.map (fun line -> ("", line)) rest)
    in
    let height = max (List.length text_lines) (List.length footer_lines) in
    List.init height (fun i ->
        let title_line, description_line =
          match List.nth_opt text_lines i with
          | Some pair -> pair
          | None -> ("", "")
        in
        let footer_text =
          if footer_visible ~active item then
            Option.value (List.nth_opt footer_lines i) ~default:""
          else ""
        in
        (* Row text adapts to the panel width with an
           ellipsis, never a hard cut mid-value (theme
           colour hexes were sliced at the box edge). *)
        let ellipsize budget text =
          if budget <= 0 then ""
          else if text_width text <= budget then text
          else if budget = 1 then "\xe2\x80\xa6"
          else truncate (budget - 1) text ^ "\xe2\x80\xa6"
        in
        let title_visible = ellipsize (max 0 title_budget) title_line in
        let description_visible =
          let budget = title_budget - text_width title_visible in
          ellipsize budget description_line
        in
        (* description spans keep their colors (automations
           columns); width matches the plain description *)
        let description_segment =
          match (i, item.description_spans) with
          | 0, Some spans ->
              let budget =
                max 0 (title_budget - text_width title_visible - 1)
              in
              let rec render budget = function
                | [] -> ("", 0)
                | (cell, span_color) :: spans ->
                    let shown = truncate budget cell in
                    let rest, rest_width =
                      render (max 0 (budget - text_width shown)) spans
                    in
                    ( styled ?color state
                        ~fg:
                          (* ui/select.rs description spans: a
                             color of its own stays on the
                             highlighted row *)
                          (match span_color with
                           | Some span_color -> span_color
                           | None -> secondary_fg)
                        ~bg:row_bg shown
                      ^ rest,
                      text_width shown + rest_width )
              in
              let rendered, rendered_width = render budget spans in
              ( 1 + rendered_width,
                styled ?color state ~fg:secondary_fg ~bg:row_bg " "
                ^ rendered )
          | _ ->
              ( text_width description_visible,
                styled ?color state ~fg:secondary_fg ~bg:row_bg
                  description_visible )
        in
        (* ui/select.rs option_row: title spans keep their own
           colors, clipped to the row budget like the plain title *)
        let title_segment =
          match title_span_line_segments item i with
          | Some segments ->
              let rec render budget = function
                | [] -> ("", 0)
                | (part, span_color) :: rest ->
                    let shown = truncate budget part in
                    let rendered, rendered_width =
                      render
                        (max 0 (budget - text_width shown))
                        rest
                    in
                    ( styled ?color state
                        ~fg:
                          (match span_color with
                           | Some span_color -> span_color
                           | None -> title_fg)
                        ~bg:row_bg
                        ~bold:(active && not state.new_designs)
                        shown
                      ^ rendered,
                      text_width shown + rendered_width )
              in
              render (max 0 title_budget) segments
          | None ->
              ( styled ?color state ~fg:title_fg ~bg:row_bg
                  ~bold:(active && not state.new_designs) title_visible,
                text_width title_visible )
        in
        let used = title_col + snd title_segment + fst description_segment in
        (* the footer cell is as wide as its widest line; shorter
           lines sit at its left, not right-aligned *)
        let gap =
          max 0
            (box_width - dialog_list_inset + item.footer_overhang
            - footer_width - used)
        in
        dialog_line
          [
            ( 1,
              styled ?color state
                ~fg:(Option.value item.row_bg ~default:theme.text_formfield.focused)
                ~bg:row_bg (if i = 0 then bar else " ") );
            (1, styled ?color state ~bg:row_bg " ");
            ( 1,
              styled ?color state ~fg:marker_fg ~bg:row_bg
                ~bold:(marker_bold && i = 0)
                (if i = 0 then marker else " ") );
            (1, styled ?color state ~bg:row_bg " ");
            (snd title_segment, fst title_segment);
            description_segment;
            (gap, styled ?color state ~bg:row_bg (String.make gap ' '));
            ( text_width footer_text,
              styled ?color state ~fg:footer_fg ~bg:row_bg
                ~bold:item.footer_bold footer_text );
            ( max 0 (footer_width - text_width footer_text),
              styled ?color state ~bg:row_bg
                (String.make (max 0 (footer_width - text_width footer_text)) ' ') );
          ])
  in
  let list_lines =
    let options = visible_options state in
    if state.hide_list then
      (* confirm/alert/show body message: muted, word-wrapped,
         windowed with scroll indicator when it overflows *)
      body_window ~width ~height state
      |> List.map (fun line ->
             inset_line ~inset:dialog_inset line theme.text_muted false)
    else if options = [] then
      [
        inset_line
          (* dialogs/model.rs empty view: Spinner glyph, a gap,
             then the label; the no-match text has no spinner *)
          ((if
              state.empty_spinner
              && not (state.render_filter && state.filter <> "")
            then spinner_glyph ~frame ~animations ^ " "
            else "")
           ^ empty_message state)
          (if state.empty_error then theme.text_feedback_error.base
           else theme.text_muted)
          false;
      ]
    else
      (* Render only the visible window: building a styled
         line for every option made each frame (and each
         Down/filter/Esc key) O(n) in row rendering -- a
         13.5k-entry git panel took seconds per keypress.
         Entry heights are the same units layout computed
         scroll_offset/list_height in, so slicing by them
         paints the identical window. *)
      let window_start = lay.scroll_offset in
      let window_end = window_start + lay.list_height in
      let render_entry = function
        | Category (category, first) ->
            (if first then [] else [ dialog_line [] ])
            @ List.map
                (fun line -> inset_line line theme.text_muted true)
                (String.split_on_char '\n' category)
        | Option_row (index, item) -> row index item
        | Detail_line detail ->
            [
              inset_line
                (truncate_middle_chars (details_width ~width state) detail)
                theme.text_muted false;
            ]
      in
      let rec drop count lines =
        if count <= 0 then lines
        else
          match lines with
          | [] -> []
          | _ :: rest -> drop (count - 1) rest
      in
      let rec take count lines =
        if count <= 0 then []
        else
          match lines with
          | [] -> []
          | line :: rest -> line :: take (count - 1) rest
      in
      let rec go offset acc = function
        | [] -> List.rev acc
        | entry :: rest ->
            let height = entry_height state entry in
            if offset + height <= window_start || offset >= window_end
            then go (offset + height) acc rest
            else
              let lines =
                render_entry entry
                |> drop (max 0 (window_start - offset))
                |> take (window_end - max offset window_start)
              in
              go (offset + height) (List.rev_append lines acc) rest
      in
      go 0 [] (entries state)
  in
  let footer_lines =
    match (state.buttons, state.footer_text, effective_footer_actions state) with
    | _ :: _, _, _ ->
        let rendered =
          state.buttons
          |> List.mapi (fun index label ->
                 let active = index = state.selected in
                 styled ?color state
                   ~fg:
                     (if active then theme.text_action_primary.focused
                      else theme.text_muted)
                   ~bg:
                     (if active then
                        theme.background_action_primary.focused
                      else bg)
                   (" " ^ label ^ " "))
          |> String.concat ""
        in
        let visible =
          List.fold_left
            (fun acc label -> acc + text_width label + 2)
            0 state.buttons
        in
        (if tight then [] else [ dialog_line [] ])
        @ [
          dialog_line
            [
              ( max 0 (box_width - inset_of state - visible),
                styled ?color state ~bg
                  (String.make
                     (max 0 (box_width - inset_of state - visible))
                     ' ') );
              (visible, rendered);
            ];
        ]
    | [], Some footer, [] ->
        (if tight then [] else [ dialog_line [] ])
        @ [ inset_line footer theme.text_muted false ]
    | _, _, [] -> []
    | _, _, actions ->
        (* DialogFooter: secondary left, primary right; raised
           band + hover padding under new designs, plain legacy *)
        let band_bg =
          if state.new_designs then theme.dialog_background_raised_high
          else bg
        in
        let cells =
          footer_cells ~new_designs:state.new_designs ~inset:1 ~box_width
            ~width ~secondary:state.footer_secondary actions
        in
        let rows =
          List.fold_left (fun acc (_, row, _, _) -> max acc (row + 1)) 1 cells
        in
        let pad = if state.new_designs then 1 else 0 in
        let render_row row =
          let row_cells =
            cells
            |> List.filter (fun (_, r, _, _) -> r = row)
            |> List.sort (fun (_, _, a, _) (_, _, b, _) -> compare a b)
          in
          let segments, _ =
            List.fold_left
              (fun (segments, cursor) (index, _, cx, w) ->
                let title, key = List.nth actions index in
                let gap = max 0 (cx - cursor) in
                let label =
                  styled ?color state ~bg:band_bg (String.make pad ' ')
                  ^ styled ?color state ~fg:theme.text_base ~bg:band_bg title
                  ^ (if key = "" then ""
                     else
                       styled ?color state ~fg:theme.text_muted ~bg:band_bg
                         (" " ^ key))
                  ^ styled ?color state ~bg:band_bg (String.make pad ' ')
                in
                ( segments
                  @ [
                      (gap, styled ?color state ~bg:band_bg (String.make gap ' '));
                      (w, label);
                    ],
                  cx + w ))
              ([], 0) row_cells
          in
          (* band spans the whole box; legacy line is dialog bg *)
          String.make left ' '
          ^ String.concat "" (List.map snd segments)
          ^ styled ?color state ~bg:band_bg
              (String.make
                 (max 0
                    (box_width
                    - List.fold_left (fun acc (w, _) -> acc + w) 0 segments))
                 ' ')
          ^ String.make (max 0 (width - left - box_width)) ' '
        in
        (if tight then []
         else
           [ dialog_line [] ]
           @
           if state.new_designs then
             [
               String.make left ' '
               ^ styled ?color state ~bg:band_bg
                   (String.make box_width ' ')
               ^ String.make (max 0 (width - left - box_width)) ' ';
             ]
           else [])
        @ List.init rows render_row
  in
  let body_lines =
    if search_in_title state then []
    else
      (* DialogHeader: title left, esc close label right *)
      (let inset = inset_of state in
       let inner = box_width - (2 * inset) in
       let shown = truncate (max 0 (inner - 4)) state.title in
       let gap = max 1 (inner - text_width shown - 3) in
       dialog_line
         [
           (inset, styled ?color state ~bg (String.make inset ' '));
           ( text_width shown,
             styled ?color state ~fg:theme.text_base ~bg
               ~bold:(not state.new_designs) shown );
           (gap, styled ?color state ~bg (String.make gap ' '));
           (3, styled ?color state ~fg:theme.text_muted ~bg "esc");
         ])
      :: (match
            if body_message state <> None then None
            else if state.hide_list || state.new_designs then
              state.description
            else None
          with
          | Some text when text <> "" ->
              wrap_words
                (max 1 (box_width - (2 * inset_of state)))
                text
              |> List.map (fun line ->
                     inset_line line theme.text_muted false)
          | Some _ | None -> [])
      @
      if state.render_filter then
        dialog_line []
        :: List.map
             (fun line ->
               inset_line line
                 (if state.filter = "" then theme.text_muted
                  else theme.text_base)
                 false)
             (prompt_lines state)
      else []
  in
  let pad = if tight then [] else [ dialog_line [] ] in
  let list_lines =
    if state.hide_list then list_lines
    else
      (* already windowed above; pad to the list height *)
      list_lines
      @ List.init
          (max 0 (lay.list_height - List.length list_lines))
          (fun _ -> dialog_line [])
  in
  (* ui/select.rs detail area below the list: a blank row, then
     the selected row's detail wrapped at the list inset; the
     area stays (empty) while the highlight moves *)
  let detail_lines =
    if lay.detail_height = 0 then []
    else
      let text =
        Option.value
          (detail_text ~width ~height ~list_height:lay.list_height state)
          ~default:""
      in
      dialog_line []
      :: (wrap_words (max 1 (box_width - (2 * dialog_list_inset))) text
          |> List.map (fun line ->
                 inset_line ~inset:dialog_list_inset line
                   theme.dialog_footer_text_muted false))
  in
  let dialog =
    pad
    @ (if search_in_title state then [ header ] else body_lines)
    @ pad @ list_lines @ detail_lines @ footer_lines @ pad
  in
  let dialog =
    if List.length dialog > height - top then
      List.filteri (fun i _ -> i < height - top) dialog
    else dialog
  in
  let lines =
    List.init top (fun _ -> blank_backdrop) @ dialog
  in
  let lines =
    if List.length lines > height then
      List.filteri (fun i _ -> i < height) lines
    else lines @ List.init (height - List.length lines) (fun _ -> blank_backdrop)
  in
  lines

let render ?color ~width ~height state =
  String.concat "\r\n" (render_lines ?color ~width ~height state)
