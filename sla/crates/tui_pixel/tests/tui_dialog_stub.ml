(* Stub face: verbatim extractions from the real module
   (unported dependency; see sla/GAPS.md AD3-tui_pixel-2). *)

(* verbatim lib/tui_dialog.ml 14-279 *)
type kind = Commands | Model | Agent | Sessions

type item = {
  value : string;
  title : string;
  description : string option;
  search_description : string option;
  footer : string option;
  search_footer : string option;
  category : string option;
  search_text : string;
  current : bool;
  disabled : bool;
  suggested : bool;
  footer_danger : bool; (* footerColor = feedback error (usage limits) *)
  footer_selected_only : bool; (* usage model rows: footer on selected only *)
  details : string list; (* muted lines under the row *)
  detail : string option; (* reserved detail area below the list *)
  gutter : string option; (* marker cell glyph (connect check) *)
  footer_warning : bool; (* footerColor = feedback warning *)
  row_bg : Tui_theme.color option; (* activeBackground override *)
  row_fg : Tui_theme.color option; (* activeColor override *)
}

let make_item ?description ?search_description ?footer ?search_footer ?category
    ?(search_text = "") ?(current = false) ?(disabled = false)
    ?(suggested = false) ?(footer_danger = false)
    ?(footer_selected_only = false) ?(details = []) ?detail ?gutter
    ?(footer_warning = false) ?row_bg ?row_fg ~value ~title () =
  {
    value;
    title;
    description;
    search_description;
    footer;
    search_footer;
    category;
    search_text;
    current;
    disabled;
    suggested;
    footer_danger;
    footer_selected_only;
    details;
    detail;
    gutter;
    footer_warning;
    row_bg;
    row_fg;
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
  flat : bool;
  filter_threshold : float;
  size : size;
  footer_actions : (string * string) list; (* title, key label *)
  footer_secondary : int; (* leading actions on the left (selection none) *)
  navigated : bool; (* false until move/filter: initial current centered *)
  scroll_offset : int; (* scrollbox view offset, in entry rows *)
  scroll_reveal : bool; (* keyboard move reveals selection minimally;
                           wheel scrolls the view alone *)
  description : string option; (* muted line under the title *)
  search_in_title : bool;
  render_filter : bool;
  empty_view : string option; (* replaces "No items available" *)
  no_match_view : string option; (* replaces "No results found" *)
  empty_error : bool; (* empty view in feedback-error color *)
  skip_filter : bool; (* DialogSelect skipFilter: caller searches *)
  buttons : string list; (* DialogButtons row, active = selected *)
  footer_text : string option; (* muted footer line *)
  hide_list : bool; (* alert/confirm/prompt body, no select list *)
  centered : bool; (* ui/dialog.tsx centered: justifyContent center *)
  fit : bool; (* ui/dialog.tsx fit: raise top gap, then tight *)
  new_designs : bool; (* config useNewDesigns: on unless turned off *)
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

let create ?(flat = false) ?(filter_threshold = 0.0) ?current ?(size = Medium)
    ?(footer_actions = []) ?(footer_secondary = 0) ?description ?(search_in_title = false) ?(render_filter = true)
    ?empty_view ?no_match_view ?(empty_error = false) ?(skip_filter = false)
    ?(buttons = []) ?footer_text ?(hide_list = false) ?(centered = false)
    ?(fit = false) ?(new_designs = true)
    ?(theme = Tui_theme.default)
    ?(color_enabled = true) ~kind ~title ~title_placeholder options =
  let selected =
    match current with
    | None -> 0
    | Some value -> (
        let rec find index = function
          | [] -> 0
          | item :: rest ->
              if item.value = value then index else find (index + 1) rest
        in
        find 0
          (group_order
             (List.filter (fun item -> not item.disabled) options)))
  in
  {
    kind;
    title;
    title_placeholder;
    options;
    filter = "";
    selected;
    current;
    flat;
    filter_threshold;
    size;
    footer_actions;
    footer_secondary;
    navigated = false;
    scroll_offset = 0;
    scroll_reveal = true;
    description;
    search_in_title;
    render_filter;
    empty_view;
    no_match_view;
    empty_error;
    skip_filter;
    buttons;
    footer_text;
    hide_list;
    centered;
    fit;
    new_designs;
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

let visible_options (state : state) =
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
                   (item.category = Some "Session"
                   && String.length item.value > 8
                   && String.sub item.value 0 8 = "session:"))
            enabled
    | Model | Agent | Sessions -> enabled)
  else if state.kind = Model then
    (* dialog-model.tsx search: fuzzysort keys title/category
       over the single model list (category = provider name,
       carried in search_description for Favorites/Recent rows),
       favorites prioritized; dialog-model-free.tsx: title only *)
    let free = state.title = "Free models" in
    let arr = Array.of_list enabled in
    Fuzzy.go ~threshold:state.filter_threshold
      ~keys:(fun (item : item) ->
        if free then [ Some item.title ]
        else [ Some item.title; item.search_description ])
      ~score_fn:(fun scores _combined _index ->
        List.fold_left ( +. ) 0.0 scores)
      (String.lowercase_ascii state.filter) enabled
    |> List.map (fun i -> arr.(i))
    |> List.stable_sort (fun a b ->
           compare (a.footer <> Some "*") (b.footer <> Some "*"))
  else
    visible_scored state.filter state.filter_threshold enabled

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
  if state.filter <> "" then
    Option.value state.no_match_view ~default:"No results found"
  else Option.value state.empty_view ~default:"No items available"

(* --- constructors mirroring each dialog --- *)

(* verbatim lib/tui_dialog.ml 1222-1568 *)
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

let option_description (state : state) (item : item) =
  if flatten state then
    match item.search_description with
    | Some _ as value -> value
    | None -> item.description
  else
    match item.description with
    | Some text when Some text <> item.category -> Some text
    | _ -> None

let option_footer (state : state) (item : item) =
  if flatten state then
    match item.search_footer with
    | Some _ as value -> value
    | None -> (
        match item.category with
        | Some _ as value -> value
        | None -> item.footer)
  else item.footer

let footer_visible ~active (item : item) =
  (not item.footer_selected_only) || active

(* Listed entries in render order: category headers (paddingTop 1
   unless first), option rows, detail lines under their row. *)
type entry =
  | Category of string * bool (* title, first *)
  | Option_row of int * item (* flat index *)
  | Detail_line of string

let entries (state : state) =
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

let entry_height = function Category (_, first) -> if first then 1 else 2 | _ -> 1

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

let header_height ~width (state : state) =
  if search_in_title state then 1
  else
    1
    + (match if state.new_designs then state.description else None with
       | Some text ->
           let inner = max 1 (min (dialog_width state.size) (max 1 (width - 2)) - (2 * dialog_list_inset)) in
           max 1 (wrap_line_count inner text)
       | None -> 0)
    + (if state.render_filter then 2 else 0)

let detail_text (state : state) =
  match selected_option state with
  | Some (item : item) -> item.detail
  | None -> None

let has_detail (state : state) =
  state.new_designs
  && List.exists (fun (item : item) -> item.detail <> None) (visible_options state)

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
    List.fold_left (fun acc e -> acc + entry_height e) 0 listed
  in
  let limit = max 0 (height / 2 - 6) in
  let list_height =
    if state.hide_list then 0
    else if listed = [] then 1
    else min total_rows limit
  in
  let detail_height =
    if has_detail state then
      1
      + (match detail_text state with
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
     gap/band or trailing pad (DialogLayout chrome) *)
  let footer_row_count =
    if state.footer_actions <> [] then
      footer_rows ~new_designs:state.new_designs ~inset:1 ~box_width:bw
        ~width ~secondary:state.footer_secondary state.footer_actions
    else if has_footer then 1
    else 0
  in
  let loose_height =
    1 + header_h + 1 + list_height + detail_height
    + if has_footer then 3 + footer_row_count else 1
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
      | entry :: rest -> go (row + entry_height entry) rest
    in
    go 0 listed
  in
  let scroll_offset =
    if list_height <= 0 then 0
    else
      let base =
        if (not state.navigated) && state.current <> None then
          (* dialog-select.tsx scrollAfterLayout(center=true) on open *)
          selected_row - (list_height / 2)
        else state.scroll_offset
      in
      (* scrollToSelection(center=false): scroll only when the
         selection leaves the view; reveal at the near edge,
         first option scrolls to 0 (category header visible).
         Wheel sets scroll_reveal=false: view moves alone. *)
      let desired =
        if not state.scroll_reveal then base
        else if selected_row < base then
          if state.selected = 0 then 0 else selected_row
        else if selected_row >= base + list_height then
          selected_row - list_height + 1
        else base
      in
      max 0 (min (max 0 (total_rows - list_height)) desired)
  in
  let after_list = list_y + list_height + detail_height in
  let footer_y =
    if has_footer then
      Some (after_list + if tight then 1 else 2)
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

