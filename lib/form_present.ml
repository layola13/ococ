(* Form presentation seam (form.ts Form.ask + tui FormPrompt):
   the core form service blocks the asking tool until the attached
   surface answers. The TUI installs a presenter that renders the
   form as a dialog over the session; without one (serve, run,
   mini) the caller falls back to its own surface handling.
   Before this seam the TUI fell through to a cooked-terminal
   prompt while notty owned stdin in raw mode, so provider
   selection (websearch) and question forms hung invisibly. *)

(* schema/src/form.ts Field: string/number/integer/boolean/
   multiselect/external, with the when visibility conditions and
   the constraint members (format/length/pattern/placeholder,
   minimum/maximum, min/maxItems) the TUI validates against
   (util/form.ts formValidateValue) and the core re-validates on
   reply (core/src/form.ts validateAnswer). *)
type when_condition = {
  when_key : string;
  when_op : string; (* "eq" | "neq" *)
  when_value : Json.t;
}

type field = {
  key : string;
  title : string option;
  description : string option;
  type_ : string;
  required : bool;
  custom : bool;
  hidden : bool;
  default : Json.t option;
  options : (string * string * string option) list;
  has_options : bool;
      (* schema StringField options is optional: a present but
         empty options array is still an options field in
         form.tsx (not textual, single submits directly, custom
         row when custom), unlike an absent one *)
  format : string option;
  min_length : int option;
  max_length : int option;
  pattern : string option;
  placeholder : string option;
  minimum : float option;
  maximum : float option;
  min_items : int option;
  max_items : int option;
  when_ : when_condition list;
  url : string option; (* external fields *)
}

let make_field ?title ?description ?(required = false) ?(custom = false)
    ?(hidden = false) ?default ?(options = []) ?has_options ?format ?min_length
    ?max_length ?pattern ?placeholder ?minimum ?maximum ?min_items
    ?max_items ?(when_ = []) ?url ~key type_ =
  {
    key;
    title;
    description;
    type_;
    required;
    custom;
    hidden;
    default;
    options;
    has_options = Option.value has_options ~default:(options <> []);
    format;
    min_length;
    max_length;
    pattern;
    placeholder;
    minimum;
    maximum;
    min_items;
    max_items;
    when_;
    url;
  }

type outcome =
  | Answered of (string * Json.t) list
  | Cancelled

type presenter =
  session_id:string option ->
  title:string ->
  message:string option ->
  fields:field list ->
  timeout_ms:int option ->
  outcome option

let presenter : presenter option ref = ref None

(* routes/session/form.rs SessionForms context.waiting: the
   forms pending in the viewed session's subtree, summed over
   its owners; the title row reads "1 of N" while more than
   one waits. The presenter blocks its asking thread, so a
   second ask from another session registers here while the
   first still shows. Global forms (no session) never count:
   the original sums subtree owners only, and a global form
   shows only once no subtree form waits. *)
let pending_mutex = Mutex.create ()
let pending_next = ref 0
let pending_forms : (int * string) list ref = ref []

let register_pending owner =
  Mutex.lock pending_mutex;
  incr pending_next;
  let id = !pending_next in
  pending_forms := (id, owner) :: !pending_forms;
  Mutex.unlock pending_mutex;
  id

let unregister_pending id =
  Mutex.lock pending_mutex;
  pending_forms :=
    List.filter (fun (pending, _) -> pending <> id) !pending_forms;
  Mutex.unlock pending_mutex

let waiting_count ~owners =
  Mutex.lock pending_mutex;
  let count =
    List.fold_left
      (fun acc (_, owner) ->
        if owner <> "" && List.mem owner owners then acc + 1 else acc)
      0 !pending_forms
  in
  Mutex.unlock pending_mutex;
  count

let waiting_label waiting =
  if waiting > 1 then Some (Printf.sprintf "1 of %d" waiting) else None

(* form.tsx message memo: metadata.message, shown under the
   title when it is a non-empty string *)
let present ~session_id ~title ~message ~fields ~timeout_ms =
  match !presenter with
  | None -> None
  | Some present ->
      let pending =
        register_pending (Option.value session_id ~default:"")
      in
      Fun.protect
        ~finally:(fun () -> unregister_pending pending)
        (fun () -> present ~session_id ~title ~message ~fields ~timeout_ms)

(* routes/session/form.tsx FormPrompt view state: the form
   replaces the prompt in the session route (not a dialog).
   Single boolean/options field submits directly; multi-field
   forms get field tabs plus a Submit review tab. [custom] is
   form.tsx store.custom: the per-field custom-answer text,
   kept across tab switches and option picks; [text] is the
   current field's textarea buffer (textual or custom edit). *)
type view = {
  view_title : string;
  view_message : string option;
  view_fields : field list;
  tab : int; (* fields index, or List.length fields = review *)
  answers : (string * Json.t) list;
  custom : (string * string) list;
  selected : int;
  editing : bool; (* custom-answer textarea focused *)
  text : string; (* textual / custom input *)
  error : string;
  review_scroll : int; (* Submit review scrollbox offset, rows *)
  external_ready : string list;
      (* form.tsx store.externalReady: external keys whose link
         was opened or copied, so enter confirms instead of
         reopening *)
  effect : [ `Open_external of string | `Copy_external of string ] option;
      (* pending openUrl/clipboard side effect for the surface
         loop; it reports back through [external_opened] /
         [external_copied] / [external_failed] *)
}

type view_key =
  | Tab_key
  | Shift_tab_key
  | Left_key
  | Right_key
  | Up_key
  | Down_key
  | Enter_key
  | Space_key
  | Escape_key
  | Ctrl_c_key
  | Ctrl_d_key
  | Backspace_key
  | Char_key of string

let textual (field : field) =
  field.type_ = "number" || field.type_ = "integer"
  || (field.type_ = "string" && not field.has_options)

(* ui/form.rs rows(): only boolean (Yes/No), multiselect and
   string-with-options carry choice rows; a number, external or
   unknown field that happens to carry options shows none *)
let rows (field : field) =
  if field.type_ = "boolean" then
    [ (Json.Bool true, "Yes", None); (Json.Bool false, "No", None) ]
  else if
    field.type_ = "multiselect"
    || (field.type_ = "string" && field.has_options)
  then
    List.map
      (fun (value, label, description) ->
        (Json.String value, label, description))
      field.options
  else []

let has_custom (field : field) =
  field.custom
  && (field.type_ = "multiselect"
     || (field.type_ = "string" && field.has_options))

let answer_of view key = List.assoc_opt key view.answers

(* ui/form.rs visible_fields: the known answer kinds plus
   external; an unknown kind never shows (mini gates on it
   separately with its unsupported wording) *)
let known_type type_ =
  List.mem type_
    [ "string"; "number"; "integer"; "boolean"; "multiselect"; "external" ]

(* form.tsx fields memo: external fields always show; an answer
   field shows only while every when condition holds against the
   answers of the active fields before it. An unanswered (or
   inactive, hence unanswerable) referenced field makes the
   condition false for both ops, so hiding cascades. *)
let active_fields view =
  let rec go answers acc = function
    | [] -> List.rev acc
    | field :: rest ->
        if not (known_type field.type_) then go answers acc rest
        else if field.type_ = "external" then go answers (field :: acc) rest
        else
          let active =
            List.for_all
              (fun condition ->
                match List.assoc_opt condition.when_key answers with
                | None -> false
                | Some value ->
                    let hit =
                      match value with
                      | Json.Array items ->
                          List.exists
                            (fun item -> Json.equal item condition.when_value)
                            items
                      | _ -> Json.equal value condition.when_value
                    in
                    if condition.when_op = "eq" then hit else not hit)
              field.when_
          in
          if active then
            let answers =
              match answer_of view field.key with
              | Some value -> (field.key, value) :: answers
              | None -> answers
            in
            go answers (field :: acc) rest
          else go answers acc rest
  in
  go [] [] view.view_fields

(* form.tsx single memo: only a lone boolean or string-with-options
   field submits directly. A lone multiselect/textual/external
   field still gets field tabs plus the Submit review tab, so the
   user confirms once more at the end. *)
let single view =
  match active_fields view with
  | [ field ] ->
      field.type_ = "boolean"
      || (field.type_ = "string" && field.has_options)
  | _ -> false

let confirm view =
  (not (single view)) && view.tab >= List.length (active_fields view)

let current_field view = List.nth_opt (active_fields view) view.tab

let external_field view =
  match current_field view with
  | Some field when field.type_ = "external" -> Some field
  | _ -> None

let custom_input view (field : field) =
  Option.value (List.assoc_opt field.key view.custom) ~default:""

let set_custom view key value =
  {
    view with
    custom =
      (key, value) :: List.filter (fun (k, _) -> k <> key) view.custom;
  }

(* form.tsx rows memo: a multiselect answer carrying values
   outside the configured options (defaults, earlier custom
   picks) grows extra rows for them, except the value currently
   held in the custom input, which the custom row represents. *)
let rows_of view (field : field) =
  let configured = rows field in
  if field.type_ <> "multiselect" then configured
  else
    match answer_of view field.key with
    | Some (Json.Array values) ->
        let known =
          List.map (fun (value, _, _) -> value) configured
        in
        (* ui/form.rs rows(): the extra row is dropped only for
           the value the custom map actually holds -- an unset
           custom does not hide an empty-string answer row *)
        let custom = List.assoc_opt field.key view.custom in
        let extra =
          List.filter_map
            (fun value ->
              match value with
              | Json.String item
                when (not (List.mem value known))
                     && custom <> Some item ->
                  Some (value, item, None)
              | _ -> None)
            values
        in
        configured @ extra
    | _ -> configured

(* routes/session/form.rs answer(): an empty multiselect answer
   is stored as undefined (omitted from the reply), not [], when
   ANY visible field with the key is an optional multiselect
   (fields().iter().any(...)), so an optional twin drops a
   required twin's [] and a non-multiselect first twin does not
   keep it; an inactive twin is not visible and does not count *)
let set_answer view key value =
  let drop =
    match value with
    | Json.Array [] ->
        List.exists
          (fun (field : field) ->
            field.key = key && field.type_ = "multiselect"
            && not field.required)
          (active_fields view)
    | _ -> false
  in
  {
    view with
    answers =
      (if drop then [] else [ (key, value) ])
      @ List.filter (fun (k, _) -> k <> key) view.answers;
    error = "";
  }

let remove_answer view key =
  {
    view with
    answers = List.filter (fun (k, _) -> k <> key) view.answers;
    error = "";
  }

(* util/form.ts formLabel: an untitled external field labels by
   its URL, any other untitled field by its key *)
let field_label (field : field) =
  match field.title with
  | Some title -> title
  | None ->
      if field.type_ = "external" then
        Option.value field.url ~default:field.key
      else field.key

(* util/form.ts formSelected: array answers select row 0; an
   unmatched string answer on a custom field selects the custom
   row; anything else unmatched selects row 0. *)
let selected_for_value (field : field) field_rows = function
  | None | Some (Json.Array _) -> 0
  | Some value ->
      let rec find i = function
        | [] ->
            (* formSelected: only a custom *string* answer lands
               on the custom row; any other unmatched value
               selects the first row *)
            if has_custom field
               && (match value with Json.String _ -> true | _ -> false)
            then List.length field_rows
            else 0
        | (row_value, _, _) :: rest ->
            if row_value = value then i else find (i + 1) rest
      in
      find 0 field_rows

let selected_for view (field : field) =
  selected_for_value field (rows_of view field) (answer_of view field.key)

(* util/form.ts formDisplayValue label fallback String(item):
   a number answer renders as JS prints it (1e2 -> "100",
   1.50 -> "1.5"), not its raw JSON text *)
let scalar_text = function
  | Json.String value -> value
  | Json.Bool value -> string_of_bool value
  | Json.Number value -> (
      match float_of_string_opt value with
      | Some number -> Json.js_number_text number
      | None -> value)
  | _ -> ""

let text_for view (field : field) =
  if textual field then
    (* form.tsx textarea initialValue: input() || displayValue
       (answer) -- an empty custom entry (commitInput stores
       custom "" after committing) falls back to the committed
       answer, and a cleared answer shows empty instead of
       resurrecting the field default *)
    match List.assoc_opt field.key view.custom with
    | Some text when text <> "" -> text
    | _ -> (
        match answer_of view field.key with
        | Some (Json.Array values) ->
            if values = [] then "(none)"
            else String.concat ", " (List.map scalar_text values)
        | Some value -> scalar_text value
        | None -> "")
  else custom_input view field

let focus_tab view tab =
  let count = List.length (active_fields view) in
  (* form.tsx tabs(): a single field has one tab, so tab/left/
     right navigation stays on it instead of reaching review *)
  let tab =
    if single view then 0
    else ((tab mod (count + 1)) + count + 1) mod (count + 1)
  in
  let view = { view with tab; editing = false; error = ""; review_scroll = 0 } in
  match current_field view with
  | None -> view
  | Some field ->
      {
        view with
        selected = selected_for view field;
        text = text_for view field;
      }

(* Object.fromEntries (formInitialValues, reply): a repeated
   field key keeps its first position and takes the last value,
   and integer-like keys order numerically before string keys. *)
let from_entries entries =
  Model_preference.js_order
    (List.fold_left
       (fun acc (key, value) ->
         if List.mem_assoc key acc then
           List.map
             (fun (other, existing) ->
               if other = key then (other, value) else (other, existing))
             acc
         else acc @ [ (key, value) ])
       [] entries)

let create_view ~title ~fields =
  (* util/form.ts formInitialValues: answer fields (never
     external) start from their typed default as-is *)
  let answers =
    from_entries
      (List.filter_map
         (fun (field : field) ->
           match field.default with
           (* ui/form.rs initial_values: external and unknown
              fields carry no initial answer *)
           | Some default
             when known_type field.type_ && field.type_ <> "external" ->
               Some (field.key, default)
           | _ -> None)
         fields)
  in
  (* formInitialValues custom: a string-options custom field
     whose default is not a configured option starts with that
     default in the custom input. *)
  let custom =
    from_entries
      (List.filter_map
         (fun (field : field) ->
           match field.default with
           | Some (Json.String default)
             when field.type_ = "string" && field.has_options
                  && field.custom
                  && not
                       (List.exists
                          (fun (value, _, _) -> value = default)
                          field.options) ->
               Some (field.key, default)
           | _ -> None)
         fields)
  in
  let view =
    focus_tab
      {
        view_title = title;
        view_message = None;
        view_fields = fields;
        tab = 0;
        answers;
        custom;
        selected = 0;
        editing = false;
        text = "";
        error = "";
        review_scroll = 0;
        external_ready = [];
        effect = None;
      }
      0
  in
  (* form.tsx initial store.selected is
     formSelected(configuredFields[0], its default): the first
     answer field in configured order, even when an external or
     when-hidden field precedes it and tab 0 shows another field.
     The value is that field's own default, not the answers map:
     a later twin sharing the key overwrites answers[key] in
     formInitialValues, but does not move the initial row (mini
     differs -- createFormBodyState reads initial.answers[key]).
     Tabbing to a field recomputes its selection from the
     answers map; the initial row is whatever that first
     configured field dictates. *)
  match
    List.find_opt (fun (field : field) -> field.type_ <> "external") fields
  with
  | Some first ->
      { view with selected = selected_for_value first (rows first) first.default }
  | None -> view

(* JS string length counts UTF-16 code units; minLength/
   maxLength compare against that, not UTF-8 bytes. *)
let utf16_length text =
  let length = String.length text in
  let rec loop i units =
    if i >= length then units
    else
      let byte = Char.code text.[i] in
      if byte < 0x80 then loop (i + 1) (units + 1)
      else if byte < 0xe0 then loop (i + 2) (units + 1)
      else if byte < 0xf0 then loop (i + 3) (units + 1)
      else loop (i + 4) (units + 2)
  in
  loop 0 0

(* form.rs truncate(label, max) + tabbed(): labels count
   chars (codepoints), not graphemes or display width, so a
   wide-char label keeps max-1 chars and the tabbed threshold
   sums char counts + 3 per tab. Overlong labels trim trailing
   whitespace before the ellipsis: head.trim_end() is the Rust
   White_Space set (NEL counts, FEFF does not), matching the
   char count above, not the JS trimEnd set form.tsx uses. *)
let label_char_count label = List.length (Tui_util.codepoints label)

let truncate_label max label =
  let chars = Tui_util.codepoints label in
  if List.length chars <= max then label
  else
    let head =
      List.filteri (fun i _ -> i < max - 1) chars
    in
    let rec trim = function
      | (cp, _) :: rest when Fuzzy.is_rust_whitespace cp -> trim rest
      | rest -> rest
    in
    (head |> List.rev |> trim |> List.rev |> List.map snd
   |> String.concat "")
    ^ "\u{2026}"

(* util/form.ts formValidateValue, wording and check order
   verbatim, over the full constraint set. *)
let validate_field view (field : field) =
  match answer_of view field.key with
  | None -> if field.required then Some "Answer required" else None
  | Some value ->
      if
        field.required
        && (value = Json.String "" || value = Json.Array [])
      then
        Some
          (if field.type_ = "multiselect" then
             "Select at least one option"
           else "Answer required")
      else if field.type_ = "string" then
        match value with
        | Json.String text ->
            if
              match field.min_length with
              | Some min -> utf16_length text < min
              | None -> false
            then
              Some
                (Printf.sprintf "Must be at least %d characters"
                   (Option.get field.min_length))
            else if
              match field.max_length with
              | Some max -> utf16_length text > max
              | None -> false
            then
              Some
                (Printf.sprintf "Must be at most %d characters"
                   (Option.get field.max_length))
            else if
              match field.pattern with
              | Some pattern ->
                  Auth_login.form_pattern_match pattern text <> Some true
              | None -> false
            then
              let pattern = Option.get field.pattern in
              Some
                (match Auth_login.form_pattern_match pattern text with
                 | None -> "Invalid pattern: " ^ pattern
                 | _ -> "Must match pattern: " ^ pattern)
            else if
              field.format = Some "email"
              && not (Auth_login.valid_email text)
            then Some "Expected an email address"
            else if
              field.format = Some "uri"
              && Auth_login.form_url_error text <> None
            then Auth_login.form_url_error text
            else if
              field.format = Some "date"
              && not (Auth_login.valid_date text)
            then Some "Expected a date (YYYY-MM-DD)"
            else if
              field.format = Some "date-time"
              && not (Auth_login.form_valid_date_time text)
            then Some "Expected a date and time"
            else if
              field.has_options && not field.custom
              && not
                   (List.exists
                      (fun (option, _, _) -> option = text)
                      field.options)
            then Some "Select an available option"
            else None
        | _ -> Some "Expected text"
      else if field.type_ = "number" || field.type_ = "integer" then
        match value with
        | Json.Number text -> (
            match float_of_string_opt text with
            | None -> Some "Expected a number"
            | Some number when not (Float.is_finite number) ->
                (* ui/form.rs validate: non-finite is not a number *)
                Some "Expected a number"
            | Some number ->
                if field.type_ = "integer" && not (Float.is_integer number)
                then Some "Expected an integer"
                else if
                  match field.minimum with
                  | Some minimum -> number < minimum
                  | None -> false
                then
                  Some
                    ("Must be at least "
                    ^ Json.js_number_text (Option.get field.minimum))
                else if
                  match field.maximum with
                  | Some maximum -> number > maximum
                  | None -> false
                then
                  Some
                    ("Must be at most "
                    ^ Json.js_number_text (Option.get field.maximum))
                else None)
        | _ -> Some "Expected a number"
      else if field.type_ = "boolean" then
        match value with
        | Json.Bool _ -> None
        | _ -> Some "Expected yes or no"
      else if field.type_ <> "multiselect" then
        (* ui/form.rs validate: external and unknown fields have
           no value check past the required/empty gate above *)
        None
      else
        match value with
        | Json.Array values ->
            if
              match field.min_items with
              | Some min -> List.length values < min
              | None -> false
            then
              Some
                (Printf.sprintf "Select at least %d"
                   (Option.get field.min_items))
            else if
              match field.max_items with
              | Some max -> List.length values > max
              | None -> false
            then
              Some
                (Printf.sprintf "Select at most %d"
                   (Option.get field.max_items))
            else if
              (not field.custom)
              && List.exists
                   (fun item ->
                     not
                       (List.exists
                          (fun (option, _, _) ->
                            Json.String option = item)
                          field.options))
                   values
            then Some "Select only available options"
            else None
        | _ -> Some "Expected selections"

(* form.tsx submit(): an unacknowledged external field errors
   first, then the first invalid active answer field. Inactive
   fields are neither required nor answerable, so they never
   block and never reach the reply. *)
let validate view =
  let fields = active_fields view in
  match
    List.find_opt
      (fun (field : field) ->
        field.type_ = "external"
        && answer_of view field.key <> Some (Json.Bool true))
      fields
  with
  | Some field ->
      Some ("External action must be acknowledged: " ^ field_label field)
  | None ->
      List.find_map
        (fun (field : field) ->
          if field.type_ = "external" then None
          else validate_field view field)
        fields

(* form.tsx answered/completed over the active fields: external
   completes on acknowledgement, an answer field only when its
   current answer validates. *)
let answered_count view =
  List.length
    (List.filter
       (fun (field : field) ->
         if field.type_ = "external" then
           answer_of view field.key = Some (Json.Bool true)
         else
           answer_of view field.key <> None
           && validate_field view field = None)
       (active_fields view))

(* form.tsx reply(): Object.fromEntries over only active
   fields' defined answers. *)
let reply_answers view =
  from_entries
    (List.filter_map
       (fun (field : field) ->
         Option.map
           (fun value -> (field.key, value))
           (answer_of view field.key))
       (active_fields view))

let advance view =
  if single view then
    match validate view with
    | Some error -> ({ view with error }, None)
    | None -> (view, Some (Answered (reply_answers view)))
  else (focus_tab view (view.tab + 1), None)

let drop_last text =
  match List.rev (Tui_util.graphemes text) with
  | [] -> text
  | last :: _ ->
      String.sub text 0 (String.length text - String.length last)

let toggle_multi view (field : field) value =
  let values =
    match answer_of view field.key with
    | Some (Json.Array values) -> values
    | _ -> []
  in
  (* ui/form.rs toggle_multiselect removes the first occurrence
     only: a duplicated default keeps its other copy *)
  let rec remove_first = function
    | [] -> []
    | v :: rest -> if v = value then rest else v :: remove_first rest
  in
  let values =
    if List.mem value values then remove_first values
    else values @ [ value ]
  in
  set_answer view field.key (Json.Array values)

(* util/form.ts formSetMultiselectCustom: replace the previous
   custom value in the selection with [next] (empty removes it),
   never duplicate. *)
let set_multiselect_custom view (field : field) next =
  let previous = custom_input view field in
  let values =
    match answer_of view field.key with
    | Some (Json.Array values) -> values
    | _ -> []
  in
  (* ui/form.rs set_multiselect_custom likewise removes the
     first occurrence of the previous custom value only *)
  let rec remove_first = function
    | [] -> []
    | v :: rest ->
        if v = Json.String previous then rest else v :: remove_first rest
  in
  let values = if previous = "" then values else remove_first values in
  let values =
    if next <> "" && not (List.mem (Json.String next) values) then
      values @ [ Json.String next ]
    else values
  in
  set_answer view field.key (Json.Array values)

(* routes/session/form.rs update_custom: typing in the custom
   textarea updates the answer live, so closing the edit
   (esc/up) keeps the typed answer instead of discarding it.
   Re-reporting the custom text already stored is a no-op: it
   does not resurrect an answer a row toggle/pick since removed *)
let update_custom view (field : field) text =
  if List.assoc_opt field.key view.custom = Some text then { view with text }
  else
    let view =
      if field.type_ = "multiselect" then
        set_multiselect_custom view field text
      else if text = "" then remove_answer view field.key
      else set_answer view field.key (Json.String text)
    in
    { (set_custom view field.key text) with text }

let custom_picked view (field : field) =
  let input = custom_input view field in
  if input = "" then false
  else
    match answer_of view field.key with
    | Some (Json.Array values) -> List.mem (Json.String input) values
    | Some value -> value = Json.String input
    | None -> false

(* routes/session/form.rs trims with Rust str::trim (Unicode
   Pattern_White_Space: includes U+0085, excludes U+FEFF), not
   ASCII-only String.trim and not the JS trim set. *)
let rust_trim text =
  let whitespace cp =
    (cp >= 0x09 && cp <= 0x0d)
    || cp = 0x20 || cp = 0x85 || cp = 0xa0 || cp = 0x1680
    || (cp >= 0x2000 && cp <= 0x200a)
    || cp = 0x2028 || cp = 0x2029 || cp = 0x202f || cp = 0x205f
    || cp = 0x3000
  in
  let cps = Array.of_list (Fuzzy.codepoints text) in
  let first = ref 0 in
  while !first < Array.length cps && whitespace cps.(!first) do
    incr first
  done;
  let last = ref (Array.length cps) in
  while !last > !first && whitespace cps.(!last - 1) do
    decr last
  done;
  let buf = Buffer.create (String.length text) in
  for i = !first to !last - 1 do
    Fuzzy.encode_cp buf cps.(i)
  done;
  Buffer.contents buf

(* Rust f64 FromStr grammar (form.rs commit_input parse): an
   optional sign, then inf/infinity/nan (any case) or a decimal
   with optional fraction/exponent. OCaml float_of_string also
   takes hex floats and digit underscores, which Rust rejects
   (parse failure -> NaN -> "Expected a number"). *)
let parse_rust_float text =
  let len = String.length text in
  let digit i = i < len && text.[i] >= '0' && text.[i] <= '9' in
  let rec digits i = if digit i then digits (i + 1) else i in
  let start = if len > 0 && (text.[0] = '+' || text.[0] = '-') then 1 else 0 in
  let rest =
    String.lowercase_ascii (String.sub text start (len - start))
  in
  if rest = "inf" || rest = "infinity" || rest = "nan" then
    float_of_string_opt text
  else
    let i = digits start in
    let i, int_digits = (i, i > start) in
    let i, frac_digits =
      if i < len && text.[i] = '.' then
        let j = digits (i + 1) in
        (j, j > i + 1)
      else (i, false)
    in
    if not (int_digits || frac_digits) then None
    else
      let i =
        if i < len && (text.[i] = 'e' || text.[i] = 'E') then
          let j =
            if i + 1 < len && (text.[i + 1] = '+' || text.[i + 1] = '-')
            then i + 2
            else i + 1
          in
          let k = digits j in
          if k > j then k else -1
        else i
      in
      if i <> len then None else float_of_string_opt text

(* form.tsx commitInput: commit the trimmed textarea text.
   Returns (view, ok); on a validation error the view carries
   the error and the caller stays (tab) or still leaves
   backwards (shift-tab). *)
let commit_input view =
  match current_field view with
  | None -> (view, false)
  | Some field ->
      let text = rust_trim view.text in
      let is_textual = textual field in
      let is_multi = field.type_ = "multiselect" in
      if text = "" then
        if is_multi && not is_textual then
          let view = set_multiselect_custom view field "" in
          ({ (set_custom view field.key "") with editing = false }, true)
        else if field.required then
          ({ view with error = "Answer required" }, false)
        else
          let view = remove_answer view field.key in
          ({ (set_custom view field.key "") with editing = false }, true)
      else
        let committed =
          if is_textual && (field.type_ = "number" || field.type_ = "integer")
          then
            match parse_rust_float text with
            | None -> Error "Expected a number"
            | Some number when not (Float.is_finite number) ->
                Error "Expected a number"
            | Some number ->
                (* form.tsx commitInput validates the parsed
                   value (integer/minimum/maximum) before
                   answering; the answer is the f64 itself, JS
                   printing keeps 1e20 / 1e-7 exact *)
                let candidate =
                  set_answer view field.key
                    (Json.Number (Json.js_number_text number))
                in
                (match validate_field candidate field with
                 | Some error -> Error error
                 | None -> Ok candidate)
          else if is_multi && not is_textual then
            Ok (set_multiselect_custom view field text)
          else
            (* textual string and custom choice commits validate
               too (length/pattern/format/options): a failed
               commit keeps the edit open with the error *)
            let candidate =
              set_answer view field.key (Json.String text)
            in
            (match validate_field candidate field with
             | Some error -> Error error
             | None -> Ok candidate)
        in
        (match committed with
         | Error error -> ({ view with error }, false)
         | Ok view ->
             (* a committed value that is a configured string
                option is not a custom answer *)
             let configured =
               field.type_ = "string"
               && List.exists
                    (fun (option, _, _) -> option = text)
                    field.options
             in
             let view =
               set_custom view field.key (if configured then "" else text)
             in
             ({ view with editing = false; text }, true))

(* form.tsx submitInput: tab/shift-tab/return on a textarea.
   A failed commit blocks forward motion only. *)
let submit_input view direction =
  let view, ok = commit_input view in
  if not ok then
    if direction < 0 then focus_tab view (view.tab - 1) else view
  else if single view then view
  else focus_tab view (view.tab + direction)

(* form.tsx pick: validate, answer, then reply (single) or
   advance to the next tab. *)
let pick view (field : field) value =
  let candidate = set_answer view field.key value in
  match validate_field candidate field with
  | Some error -> ({ view with error }, None)
  | None -> advance candidate

(* form.tsx selectOption: enter/space/digit/mouse-up on a row. *)
let select_option_at view (field : field) =
  let field_rows = rows_of view field in
  if has_custom field && view.selected = List.length field_rows then
    if field.type_ <> "multiselect" then
      ({ view with editing = true; text = custom_input view field }, None)
    else if custom_picked view field then
      (toggle_multi view field (Json.String (custom_input view field)), None)
    else
      ({ view with editing = true; text = custom_input view field }, None)
  else
    match List.nth_opt field_rows view.selected with
    | None -> (view, None)
    | Some (value, _, _) ->
        if field.type_ = "multiselect" then
          (toggle_multi view field value, None)
        else pick view field value

(* form.tsx openExternal/copyExternal/acknowledgeExternal: the
   surface loop performs the side effect and reports back;
   ready is set only on success, an open failure surfaces the
   copy-manually error, a copy failure toasts (surface-side). *)
let external_opened view key =
  {
    view with
    effect = None;
    error = "";
    external_ready =
      if List.mem key view.external_ready then view.external_ready
      else key :: view.external_ready;
  }

let external_copied = external_opened

let external_failed view =
  {
    view with
    effect = None;
    error =
      "Could not open the browser. Copy the URL and continue manually.";
  }

let acknowledge_external view (field : field) =
  if answer_of view field.key = Some (Json.Bool true) then
    (focus_tab view (view.tab + 1), None)
  else if not (List.mem field.key view.external_ready) then
    ( { view with
        error = "";
        effect = Some (`Open_external (Option.value field.url ~default:""));
      },
      None )
  else
    let view = set_answer view field.key (Json.Bool true) in
    (focus_tab view (view.tab + 1), None)

let step_view view key =
  let field = current_field view in
  let is_textual =
    match field with Some field -> textual field | None -> false
  in
  (* form.tsx keymap interceptor: while the custom row is
     selected (other()) and the edit is not open, a typed
     character is consumed as custom input before the plain
     layer's h/l tab, j/k selection and digit-pick commands
     can see it -- typing "j" there starts the answer "j",
     it does not move. Arrows still navigate. Mini keeps its
     own h/l navigation (mini_live translates them to arrows
     before delegating), so this is the session form only. *)
  let on_custom =
    match field with
    | Some field ->
        has_custom field && (not is_textual) && not view.editing
        && view.selected = List.length (rows_of view field)
    | None -> false
  in
  (* form.tsx keymap layers: the editing/textual layer
     (priority 1) owns escape/tab/shift-tab/up/return and
     prompt.clear (ctrl+c); the plain layer owns app.exit
     (ctrl+c/ctrl+d), left/h, right/l, tab/shift-tab and, per
     stage, digits/up/down/j/k/return/space/escape. *)
  match key with
  | Escape_key ->
      if view.editing && not is_textual then
        ({ view with editing = false }, None)
      else (view, Some Cancelled)
  | Ctrl_c_key ->
      if view.editing || is_textual then
        if view.text <> "" then
          (* prompt.clear: clear the textarea; a custom edit
             live-updates the answer to empty, a textual field
             keeps its committed answer until the next commit *)
          let view =
            match field with
            | Some field when view.editing && not is_textual ->
                update_custom view field ""
            | _ -> { view with text = "" }
          in
          (view, None)
        else if is_textual then (view, Some Cancelled)
        else ({ view with editing = false }, None)
      else (view, Some Cancelled)
  | Ctrl_d_key ->
      if view.editing || is_textual then (view, None)
      else (view, Some Cancelled)
  | Tab_key ->
      if view.editing || is_textual then (submit_input view 1, None)
      else (focus_tab view (view.tab + 1), None)
  | Shift_tab_key ->
      if view.editing || is_textual then (submit_input view (-1), None)
      else (focus_tab view (view.tab - 1), None)
  | Left_key when not view.editing && not is_textual ->
      (focus_tab view (view.tab - 1), None)
  | Char_key "h"
    when not view.editing && not is_textual && not on_custom ->
      (focus_tab view (view.tab - 1), None)
  | Right_key when not view.editing && not is_textual ->
      (focus_tab view (view.tab + 1), None)
  | Char_key "l"
    when not view.editing && not is_textual && not on_custom ->
      (focus_tab view (view.tab + 1), None)
  | _ -> (
      match field with
      | None -> (
          (* review / Submit tab: enter submits, up/k down/j
             scroll the review (form.rs confirm layer) *)
          match key with
          | Enter_key -> (
              match validate view with
              | Some error -> ({ view with error }, None)
              | None -> (view, Some (Answered (reply_answers view))))
          | Up_key | Char_key "k" ->
              ( { view with
                  review_scroll = max 0 (view.review_scroll - 1)
                },
                None )
          | Down_key | Char_key "j" ->
              ({ view with review_scroll = view.review_scroll + 1 }, None)
          | _ -> (view, None))
      | Some field when field.type_ = "external" -> (
          (* form.tsx external key layer: return acknowledges
             (open link, then I finished, then continue), c
             copies the link; navigation keys already ran above *)
          match key with
          | Enter_key -> acknowledge_external view field
          | Char_key "c" ->
              ( { view with
                  effect =
                    Some
                      (`Copy_external (Option.value field.url ~default:""));
                },
                None )
          | _ -> (view, None))
      | Some field ->
          let field_rows = rows_of view field in
          let row_count =
            List.length field_rows + if has_custom field then 1 else 0
          in
          let move delta =
            if row_count = 0 then view
            else
              {
                view with
                selected =
                  ((view.selected + delta) mod row_count + row_count)
                  mod row_count;
              }
          in
          let edit_text text =
            if view.editing && not is_textual then
              update_custom view field text
            else { view with text }
          in
          (match key with
          | Up_key ->
              if view.editing && not is_textual then
                (* leave the custom edit upwards (single-line
                   buffer: the cursor is always on the top row);
                   on the first row there is nowhere to leave to *)
                if view.selected = 0 then (view, None)
                else
                  ( { view with
                      editing = false;
                      selected = view.selected - 1;
                    },
                    None )
              else if is_textual then (view, None)
              else (move (-1), None)
          | Down_key ->
              if view.editing || is_textual then (view, None)
              else (move 1, None)
          | Char_key "k"
            when not is_textual && not view.editing && not on_custom ->
              (move (-1), None)
          | Char_key "j"
            when not is_textual && not view.editing && not on_custom ->
              (move 1, None)
          | Char_key digit
            when (not is_textual) && not view.editing && not on_custom
                 && String.length digit = 1
                 && digit.[0] >= '1' && digit.[0] <= '9' ->
              let index = Char.code digit.[0] - Char.code '1' in
              if index < row_count then
                select_option_at { view with selected = index } field
              else (view, None)
          | Backspace_key when is_textual || view.editing ->
              (edit_text (drop_last view.text), None)
          | Space_key when is_textual || view.editing ->
              (edit_text (view.text ^ " "), None)
          | Char_key text when is_textual || view.editing ->
              (edit_text (view.text ^ text), None)
          | Space_key when field.type_ = "multiselect" ->
              select_option_at view field
          | Char_key text
            when has_custom field
                 && ((view.selected = List.length field_rows
                      (* form.tsx keymap interceptor: a typed
                         character starts the custom edit only
                         when it is a single non-control,
                         non-line/paragraph-separator character
                         (/^[^\p{C}\p{Zl}\p{Zp}]$/u); space is
                         excluded too and arrives as Space_key *)
                      && (match Tui_util.codepoints text with
                          | [ (cp, _) ] ->
                              (* \p{C}: Cc, Cf (soft hyphen, Arabic
                                 format marks, bidi/word-joiner
                                 controls, interlinear annotation,
                                 tag characters), Co private use
                                 in all three planes, and the
                                 FDD0-FDEF / xFFFE / xFFFF
                                 noncharacters; Zl/Zp above *)
                              cp >= 0x20
                              && not (cp >= 0x7f && cp < 0xa0)
                              && cp <> 0x2028 && cp <> 0x2029
                              && cp <> 0x00ad
                              && not (cp >= 0x0600 && cp <= 0x0605)
                              && cp <> 0x061c && cp <> 0x06dd
                              && cp <> 0x070f
                              && not (cp >= 0x0890 && cp <= 0x0891)
                              && cp <> 0x08e2 && cp <> 0x180e
                              && not (cp >= 0x200b && cp <= 0x200f)
                              && not (cp >= 0x202a && cp <= 0x202e)
                              && not (cp >= 0x2060 && cp <= 0x2064)
                              && not (cp >= 0x2066 && cp <= 0x206f)
                              && cp <> 0xfeff
                              && not (cp >= 0xfff9 && cp <= 0xfffb)
                              && cp <> 0x110bd && cp <> 0x110cd
                              && not (cp >= 0x13430 && cp <= 0x1343f)
                              && not (cp >= 0x1bca0 && cp <= 0x1bca3)
                              && not (cp >= 0x1d173 && cp <= 0x1d182)
                              && cp <> 0xe0001
                              && not (cp >= 0xe0020 && cp <= 0xe007f)
                              && not (cp >= 0xe000 && cp <= 0xf8ff)
                              && not (cp >= 0xf0000 && cp <= 0xffffd)
                              && not (cp >= 0x100000 && cp <= 0x10fffd)
                              && not (cp >= 0xfdd0 && cp <= 0xfdef)
                              && cp land 0xffff < 0xfffe
                          | _ -> false))
                     (* paste: a multi-grapheme chunk jumps to the
                        custom row from anywhere (pasteCustom) *)
                     || List.length (Tui_util.graphemes text) > 1) ->
              (* typing on the custom row starts the edit with
                 that character (keymap interceptor) *)
              let view =
                {
                  view with
                  selected = List.length field_rows;
                  editing = true;
                  text = custom_input view field;
                }
              in
              (update_custom view field (view.text ^ text), None)
          | Enter_key ->
              if is_textual then (submit_input view 1, None)
              else if view.editing then
                let text = rust_trim view.text in
                let view, ok = commit_input view in
                if (not ok) || field.type_ = "multiselect" || text = ""
                then (view, None)
                else advance view
              else select_option_at view field
          | _ -> (view, None)))

let action_label view =
  if confirm view then "submit"
  else
    match current_field view with
    | None -> "submit"
    | Some field when field.type_ = "external" ->
        if answer_of view field.key = Some (Json.Bool true) then
          "continue"
        else if List.mem field.key view.external_ready then "I finished"
        else "open link"
    | Some field ->
        if field.type_ = "multiselect" then
          let other =
            has_custom field
            && view.selected = List.length (rows_of view field)
          in
          if other && view.editing then "done"
          else if other && custom_input view field = "" then "edit"
          else "toggle"
        else if single view then "submit"
        else "confirm"

(* form.tsx placeholder memo for the textual textarea *)
let placeholder (field : field) =
  if field.type_ = "string" then
    match field.placeholder with
    (* routes/session/form.rs placeholder(): the field's own
       placeholder wins as-is -- a present-but-empty one stays
       empty, it does not fall through to the format *)
    | Some placeholder -> placeholder
    | None -> (
        match field.format with
        | Some "email" -> "name@example.com"
        | Some "uri" -> "https://example.com"
        | Some "date" -> "YYYY-MM-DD"
        | Some "date-time" -> "YYYY-MM-DDTHH:MM:SSZ"
        | _ -> "Type your answer")
  else if field.type_ = "number" || field.type_ = "integer" then
    match (field.minimum, field.maximum) with
    | Some minimum, Some maximum ->
        Json.js_number_text minimum ^ "-" ^ Json.js_number_text maximum
    | Some minimum, None -> "at least " ^ Json.js_number_text minimum
    | None, Some maximum -> "at most " ^ Json.js_number_text maximum
    | None, None -> "Type your answer"
  else "Type your answer"

(* form.tsx review row: external shows Acknowledged /
   (acknowledgement required); an answer field's validation
   error replaces the value, an unanswered optional field is
   "(not answered)". *)
let display_value view (field : field) =
  if field.type_ = "external" then
    if answer_of view field.key = Some (Json.Bool true) then
      "Acknowledged"
    else "(acknowledgement required)"
  else
  match validate_field view field with
  | Some error -> error
  | None -> (
      match answer_of view field.key with
      | None -> "(not answered)"
      | Some (Json.Array values) ->
          if values = [] then "(none)"
          else
            String.concat ", "
              (List.map
                 (fun value ->
                   match
                     List.find_opt
                       (fun (row_value, _, _) -> row_value = value)
                       (rows field)
                   with
                   | Some (_, label, _) -> label
                   | None -> scalar_text value)
                 values)
      | Some value -> (
          match
            List.find_opt
              (fun (row_value, _, _) -> row_value = value)
              (rows field)
          with
          | Some (_, label, _) -> label
          | None -> scalar_text value))

(* routes/session/form.rs review_view: the scrollbox height and
   the footer's scroll hint read an estimate, not the field
   count -- each visible field takes
   ceil((chars(name) + 1 + chars(value)) / available) rows, at
   least one, where name is the label truncated to 40 chars
   plus ":", value is the review display value, and available
   is the app width minus 12 (at least 1). Char counts, not
   display width: a CJK answer estimates half its cells. The
   box caps at review_max_height (terminal height - 14, at
   least 3); the hint shows only when the estimate passes it. *)
let review_max_height height = max 3 (height - 14)

let review_lines ~app_width view =
  let available = max 1 (app_width - 12) in
  List.fold_left
    (fun total field ->
      let name = truncate_label 40 (field_label field) ^ ":" in
      let value = display_value view field in
      let chars = label_char_count name + 1 + label_char_count value in
      total + max 1 ((chars + available - 1) / available))
    0 (active_fields view)

(* The review scrollbox's actual content rows at column [width]
   (the paint wraps "name: value" grapheme by grapheme into
   width - 3 cells, a newline in the value flushing its row),
   as opposed to the char-count estimate above that sizes the
   box. A CJK answer takes twice the rows its estimate gave
   the box, and those rows are scrollable. *)
let review_row_count ~width view =
  let room = max 1 (width - 3) in
  List.fold_left
    (fun total field ->
      let text =
        truncate_label 40 (field_label field)
        ^ ": " ^ display_value view field
      in
      let rows = ref 0 in
      let used = ref 0 in
      let started = ref false in
      List.iter
        (fun grapheme ->
          if grapheme = "\n" then begin
            incr rows;
            used := 0;
            started := false
          end
          else begin
            let w = max 1 (Tui_util.grapheme_width grapheme) in
            if !used > 0 && !used + w > room then begin
              incr rows;
              used := 0
            end;
            used := !used + w;
            started := true
          end)
        (Tui_util.graphemes text);
      total + !rows + if !started || !rows = 0 then 1 else 0)
    0 (active_fields view)

(* form.tsx review scrollbox / form.rs scroll_review:
   scrollBy clamps at the content end, so pressing down past
   the last row and then up moves at once. The stored offset
   must clamp the same way -- to actual rows minus the box
   (the estimate capped at review_max_height) -- or the
   overshoot is remembered and the first up presses do
   nothing while the paint's own clamp hides it. *)
let clamp_review_scroll ~app_width ~width ~height view =
  if view.review_scroll <= 0 then { view with review_scroll = 0 }
  else
  let box =
    min (review_lines ~app_width view) (review_max_height height)
  in
  let max_scroll = max 0 (review_row_count ~width view - box) in
  { view with review_scroll = max 0 (min view.review_scroll max_scroll) }

(* form.tsx mouse layer: option onMouseMove/onMouseDown selects,
   onMouseUp selectOption (the Enter semantics); tab onMouseUp
   selectTabFromMouse commits a textual/custom edit first and
   only moves backwards when that commit fails validation. *)
let select_option view index = { view with selected = index }

let select_tab view tab =
  let is_textual =
    match current_field view with
    | Some field -> textual field
    | None -> false
  in
  if (not is_textual) && not view.editing then focus_tab view tab
  else
    let view, ok = commit_input view in
    if ok || tab < view.tab then focus_tab view tab else view

let confirm_option view = step_view view Enter_key

(* form.rs paste (bracketed paste and prompt.paste alike): a
   textual field or an open custom edit takes the text into its
   textarea (newlines kept); otherwise the paste jumps to the
   custom row, appends to the custom answer and opens the edit.
   A confirm tab, or a choice field without custom, takes
   nothing -- a pasted "1" or "j" must never pick/move. *)
let paste_view view text =
  (* form.rs on_paste / paste_clipboard: strip ANSI sequences
     and fold CRLF/CR to LF before the text lands anywhere *)
  let text =
    let text = Tui_util.strip_ansi text in
    let buf = Buffer.create (String.length text) in
    let rec go i =
      if i < String.length text then
        if text.[i] = '\r' then (
          Buffer.add_char buf '\n';
          go
            (if i + 1 < String.length text && text.[i + 1] = '\n'
             then i + 2
             else i + 1))
        else (
          Buffer.add_char buf text.[i];
          go (i + 1))
    in
    go 0;
    Buffer.contents buf
  in
  match current_field view with
  | None -> (view, None)
  | Some field ->
      if textual field then ({ view with text = view.text ^ text }, None)
      else if view.editing then
        (update_custom view field (view.text ^ text), None)
      else if has_custom field then
        let view =
          {
            view with
            selected = List.length (rows_of view field);
            editing = true;
            text = custom_input view field;
          }
        in
        (update_custom view field (view.text ^ text), None)
      else (view, None)
