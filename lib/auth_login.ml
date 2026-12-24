(* auth login/logout/export/import/switch flow logic, mirroring
   opencode: packages/cli/src/commands/handlers/auth/{login,logout,
   switch,export,import,account,shared,form}.ts, the LoginParams in
   commands.ts (target, --method, repeatable --answer key=value, at
   most 100), and the Integration method/attempt shapes in
   packages/schema/src/integration.ts. The server client, prompts and
   browser opening are injected callbacks, so the whole flow is a
   mockable state machine; no real login happens here. *)

(* --- Integration methods (Integration.Method) --- *)

type form_field = {
  key : string;
  field_type : string; (* string|number|integer|boolean|multiselect|external *)
  title : string option;
  description : string option;
  required : bool;
  hidden : bool;
  when_ : (string * string * Json.t) list; (* key, "eq"|"neq", value *)
  format : string option; (* email|uri|date|date-time *)
  min_length : int option;
  max_length : int option;
  pattern : string option;
  minimum : float option;
  maximum : float option;
  min_items : int option;
  max_items : int option;
  options : (string * string) list; (* value, label *)
  has_options : bool;
      (* ui/form.rs FormStringField.options is Some, even when
         empty: a string field with options=[] is a select (only
         Skip, or nothing when required), not a text prompt, and
         validation rejects every value without custom *)
  option_descriptions : (string * string) list; (* value, description *)
  placeholder : string option;
  custom : bool;
  default : Json.t option;
  url : string option; (* external fields *)
}

let form_field ?title ?description ?(required = false) ?(hidden = false)
    ?(when_ = []) ?format ?min_length ?max_length ?pattern ?minimum ?maximum
    ?min_items ?max_items ?(options = []) ?has_options
    ?(option_descriptions = []) ?placeholder ?(custom = false) ?default ?url
    ~key field_type =
  {
    key;
    field_type;
    title;
    description;
    required;
    hidden;
    when_;
    format;
    min_length;
    max_length;
    pattern;
    minimum;
    maximum;
    min_items;
    max_items;
    options;
    has_options = Option.value has_options ~default:(options <> []);
    option_descriptions;
    placeholder;
    custom;
    default;
    url;
  }

type method_ =
  | Key_method of { label : string option; form : form_field list option }
  | OAuth_method of {
      id : string;
      label : string;
      form : form_field list option;
    }
  | Command_method of { id : string; label : string; command : string list }
  | External_method of {
      id : string;
      label : string;
      form : form_field list option;
    }
  | Env_method of { names : string list }

type integration = {
  id : string;
  name : string;
  metadata_source : string option;
  methods : method_ list;
  connections : Auth_models.connection list;
  experimental_status : Auth_models.status option;
}

let method_id = function
  | Key_method _ -> "key"
  | OAuth_method { id; _ } -> id
  | Command_method { id; _ } -> id
  | External_method { id; _ } -> id
  | Env_method _ -> "env"

let method_label integration = function
  | Key_method { label; _ } ->
      Option.value label
        ~default:(Printf.sprintf "Enter your %s API key" integration.name)
  | OAuth_method { label; _ } -> label
  | Command_method { label; _ } -> label
  | External_method { label; _ } -> label
  | Env_method _ -> "env"

let method_form = function
  | Key_method { form; _ } -> form
  | OAuth_method { form; _ } -> form
  | External_method { form; _ } -> form
  | Command_method _ | Env_method _ -> None

(* shared.ts connectMethods: drop env, key methods sort last (stable). *)
let connect_methods integration =
  integration.methods
  |> List.filter (function Env_method _ -> false | _ -> true)
  |> List.stable_sort (fun a b ->
         compare
           (match a with Key_method _ -> 1 | _ -> 0)
           (match b with Key_method _ -> 1 | _ -> 0))

(* shared.ts loadIntegrations order: opencode-go first, stable. *)
let sort_integrations integrations =
  List.stable_sort
    (fun a b ->
      compare
        (if a.id = "opencode-go" then 0 else 1)
        (if b.id = "opencode-go" then 0 else 1))
    integrations

let strip_trailing_slashes text =
  let len = ref (String.length text) in
  while !len > 0 && text.[!len - 1] = '/' do
    decr len
  done;
  String.sub text 0 !len

(* shared.ts resolveIntegration. *)
let resolve_integration integrations target =
  let normalized = strip_trailing_slashes target in
  match List.find_opt (fun item -> item.id = normalized) integrations with
  | Some integration -> Ok integration
  | None -> (
      let matches =
        List.filter
          (fun item ->
            (* auth.rs resolve_integration: name.to_lowercase()
               is Rust Unicode lowercase, not ASCII *)
            Fuzzy.lowercase_string item.name
            = Fuzzy.lowercase_string normalized)
          integrations
      in
      match matches with
      | [ integration ] -> Ok integration
      | [] -> Error (Printf.sprintf "Integration not found: %s" target)
      | _ ->
          Error
            (Printf.sprintf "Integration name \"%s\" is ambiguous: %s" target
               (String.concat ", " (List.map (fun item -> item.id) matches))))

(* shared.ts resolveMethod. *)
let resolve_method methods target =
  (* auth.rs resolve_method: label/target to_lowercase() is
     Rust Unicode lowercase, not ASCII *)
  let normalized = Fuzzy.lowercase_string target in
  let matches =
    List.filter
      (function
        | Key_method { label; _ } ->
            normalized = "key"
            || (match label with
                | Some label -> Fuzzy.lowercase_string label = normalized
                | None -> false)
        | OAuth_method { id; label; _ }
        | Command_method { id; label; _ }
        | External_method { id; label; _ } ->
            id = target || Fuzzy.lowercase_string label = normalized
        | Env_method _ -> false)
      methods
  in
  match matches with
  | [ method_ ] -> Ok method_
  | [] ->
      let available = String.concat ", " (List.map method_id methods) in
      Error
        (Printf.sprintf "Authentication method not found: %s%s" target
           (if available = "" then "" else ". Available: " ^ available))
  | _ ->
      Error (Printf.sprintf "Authentication method \"%s\" is ambiguous" target)

(* login.ts loginChoices. *)
let integration_priority =
  [
    ("opencode-go", 0);
    ("opencode", 1);
    ("google-ai-plan", 2);
    ("openai", 3);
    ("anthropic", 4);
    ("claude-agent", 5);
    ("github-copilot", 6);
    ("google", 7);
  ]

type choice = {
  value : string;
  label : string;
  category : string; (* "MCP" | "Popular" | "Services" *)
  connected : bool;
}

let login_choices integrations =
  let priority id =
    Option.value (List.assoc_opt id integration_priority)
      ~default:(List.length integration_priority)
  in
  integrations
  |> List.filter (fun integration -> connect_methods integration <> [])
  |> List.filter (fun integration ->
         integration.id <> "opencode-go"
         || List.exists
              (function
                | Auth_models.Credential_connection _ -> true
                | Auth_models.Env_connection _ -> false)
              integration.connections)
  |> List.stable_sort (fun a b ->
         let mcp item = if item.metadata_source = Some "mcp" then 0 else 1 in
         match compare (mcp a) (mcp b) with
         | 0 -> (
             match compare (priority a.id) (priority b.id) with
             | 0 -> (
                 (* auth.rs login_choices: locale_compare on
                    name, then id -- case folds in the primary
                    order, so "apple" precedes "Banana" *)
                 match Fuzzy.locale_compare a.name b.name with
                 | 0 -> Fuzzy.locale_compare a.id b.id
                 | other -> other)
             | other -> other)
         | other -> other)
  |> List.map (fun integration ->
         {
           value = integration.id;
           label = integration.name;
           category =
             (if integration.metadata_source = Some "mcp" then "MCP"
              else if List.mem_assoc integration.id integration_priority then
                "Popular"
              else "Services");
           connected = integration.connections <> [];
         })

(* --- Form answers (auth/form.ts answerForm) --- *)

type answer = (string * Json.t) list

(* cli commands/auth.rs active(): an array answer (a list of
   strings) includes the condition value read as text -- a string
   as itself, a number in JS spelling (1.0 -> "1", 1e2 -> "100",
   1e21 -> "1e+21"), a bool as "true"/"false", and an unknown
   value (null, an object, an array from a newer server) as its
   compact JSON text, so "{}" and "null" are the spellings that
   match, never "[object Object]". A non-string item never
   matches. A scalar compares strictly, by type. The TUI form
   (Connect.form_field_active) reads an unknown value as ""
   instead, as dialogs/integration/form.rs when_string does. *)
let unknown_when_text value =
  let number_text raw =
    let float_text () =
      match float_of_string_opt raw with
      | None -> raw
      | Some number ->
          (* serde keeps -0.0 signed; JS spelling drops the sign *)
          let text =
            if number = 0. && 1. /. number < 0. then "-0"
            else Json.js_number_text number
          in
          let text =
            match String.index_opt text 'e' with
            | Some at
              when at + 1 < String.length text && text.[at + 1] = '+' ->
                String.sub text 0 (at + 1)
                ^ String.sub text (at + 2) (String.length text - at - 2)
            | _ -> text
          in
          if String.contains text '.' || String.contains text 'e' then text
          else text ^ ".0"
    in
    if
      String.contains raw '.' || String.contains raw 'e'
      || String.contains raw 'E'
    then float_text ()
    else if raw = "-0" then "-0.0" (* serde reads -0 as f64 -0.0 *)
    else if Int64.of_string_opt raw <> None then raw
    else if
      raw <> ""
      && raw.[0] <> '-'
      && (String.length raw < 20
         || (String.length raw = 20 && raw <= "18446744073709551615"))
    then raw
    else float_text ()
  in
  let rec go = function
    | Json.Null -> "null"
    | Json.Bool value -> string_of_bool value
    | Json.Number raw -> number_text raw
    | Json.String _ as text -> Json.to_string text
    | Json.Array items -> "[" ^ String.concat "," (List.map go items) ^ "]"
    | Json.Object fields ->
        "{"
        ^ String.concat ","
            (List.map
               (fun (key, item) -> Json.to_string (Json.String key) ^ ":" ^ go item)
               fields)
        ^ "}"
  in
  go value

let field_active field answer =
  if field.field_type = "external" || field.when_ = [] then true
  else
    List.for_all
      (fun (key, op, expected) ->
        match List.assoc_opt key answer with
        | None -> false
        | Some value ->
            let matches =
              match value with
              | Json.Array items ->
                  let want =
                    match expected with
                    | Json.String want -> want
                    | Json.Number want -> (
                        match float_of_string_opt want with
                        | Some number -> Json.js_number_text number
                        | None -> want)
                    | Json.Bool want -> string_of_bool want
                    | unknown -> unknown_when_text unknown
                  in
                  List.exists
                    (function Json.String text -> text = want | _ -> false)
                    items
              | Json.String _ | Json.Number _ | Json.Bool _ ->
                  Json.equal value expected
              | _ -> false (* auth.rs: other shapes never match *)
            in
            if op = "eq" then matches else not matches)
      field.when_

let is_url text =
  let starts prefix =
    String.length text > String.length prefix
    && String.sub text 0 (String.length prefix) = prefix
  in
  starts "http://" || starts "https://"

(* ui/form.rs email(): [^\s@]+@[^\s@]+\.[^\s@]+ with the
   domain dot needing text on both sides of SOME dot (".a.b"
   and "a.." pass, ".com" / "com." / "." do not), where \s is
   Rust char::is_whitespace (White_Space: NEL U+0085 counts,
   FEFF does not), not the JS whitespace set. *)
let valid_email text =
  match String.split_on_char '@' text with
  | [ local; domain ] ->
      local <> ""
      && (let len = String.length domain in
          let rec dot i =
            i < len - 1 && ((domain.[i] = '.' && i > 0) || dot (i + 1))
          in
          dot 0)
      && not
           (List.exists
              (fun (cp, _) -> Fuzzy.is_rust_whitespace cp)
              (Tui_util.codepoints text))
  | _ -> false

let valid_date text =
  let digit index = text.[index] >= '0' && text.[index] <= '9' in
  String.length text = 10
  && text.[4] = '-' && text.[7] = '-'
  && List.for_all digit [ 0; 1; 2; 3; 5; 6; 8; 9 ]
  &&
  let year = int_of_string (String.sub text 0 4) in
  let month = int_of_string (String.sub text 5 2) in
  let day = int_of_string (String.sub text 8 2) in
  let leap = year mod 4 = 0 && (year mod 100 <> 0 || year mod 400 = 0) in
  let days =
    match month with
    | 1 | 3 | 5 | 7 | 8 | 10 | 12 -> 31
    | 4 | 6 | 9 | 11 -> 30
    | 2 -> if leap then 29 else 28
    | _ -> 0
  in
  month >= 1 && month <= 12 && day >= 1 && day <= days

let form_pattern_match pattern value =
  (* util/form.ts formValidateValue pattern arm: new RegExp(pattern)
     with no flags, .test(value) (unanchored). The matcher works
     over codepoints, not bytes, so "." is one character (never a
     line terminator \n \r U+2028 U+2029), a quantifier binds the
     whole character ("é+" repeats é, not its last UTF-8 byte),
     and class ranges span codepoints. Supported: ^ $ . * + ?
     {n} {n,} {n,m} (lazy ? suffix), [...] [^...] with \d \D \w
     \W \s \S set items and ranges, (?:...) (...) (?<name>...)
     groups, | alternation, \b \B ASCII word boundaries, \d \w
     ASCII and \s the JS whitespace set, \n \r \t \f \v \0,
     \xHH, \uHHHH and escaped literals. Returns None for a
     pattern outside the subset or malformed in both clients
     (lookahead/backreference per cli-rs V18, a quantifier with
     nothing to repeat or doubled, {n,m} with n > m, a class
     range out of order, an unterminated group/class/escape):
     the caller reports Invalid pattern. *)
  let pat =
    Tui_util.codepoints pattern |> List.map fst |> Array.of_list
  in
  let vals =
    Tui_util.codepoints value |> List.map fst |> Array.of_list
  in
  let plen = Array.length pat in
  let vlen = Array.length vals in
  let pos = ref 0 in
  let fail = ref false in
  let peek () = if !pos < plen then Some pat.(!pos) else None in
  let peek2 () =
    if !pos + 1 < plen then Some pat.(!pos + 1) else None
  in
  let is_digit cp = cp >= 0x30 && cp <= 0x39 in
  let is_word cp =
    is_digit cp
    || (cp >= 0x41 && cp <= 0x5A)
    || (cp >= 0x61 && cp <= 0x7A)
    || cp = 0x5F
  in
  let hex_value cp =
    if is_digit cp then Some (cp - 0x30)
    else if cp >= 0x61 && cp <= 0x66 then Some (cp - 0x61 + 10)
    else if cp >= 0x41 && cp <= 0x46 then Some (cp - 0x41 + 10)
    else None
  in
  (* \xHH / \uHHHH when the full hex run is present; otherwise the
     letter stands for itself (JS Annex B: /\xZZ/ matches "xZZ",
     /\u{41}/ is u repeated 41 times). *)
  let hex_escape letter count =
    let rec read index acc =
      if index = count then Some acc
      else if !pos + index < plen then
        match hex_value pat.(!pos + index) with
        | Some digit -> read (index + 1) ((acc * 16) + digit)
        | None -> None
      else None
    in
    match read 0 0 with
    | Some cp ->
        pos := !pos + count;
        cp
    | None -> letter
  in
  (* One escape after the backslash, as a set predicate or a
     single codepoint. [in_class] turns \b into backspace. *)
  let escape ~in_class =
    match peek () with
    | None ->
        fail := true;
        `Cp 0
    | Some cp ->
        incr pos;
        (match cp with
         | 0x64 -> `Set is_digit (* \d *)
         | 0x44 -> `Set (fun c -> not (is_digit c))
         | 0x77 -> `Set is_word (* \w *)
         | 0x57 -> `Set (fun c -> not (is_word c))
         | 0x73 -> `Set Tui_util.is_js_whitespace (* \s *)
         | 0x53 -> `Set (fun c -> not (Tui_util.is_js_whitespace c))
         | 0x62 when in_class -> `Cp 0x08 (* [\b] backspace *)
         | 0x6E -> `Cp 0x0A
         | 0x72 -> `Cp 0x0D
         | 0x74 -> `Cp 0x09
         | 0x66 -> `Cp 0x0C
         | 0x76 -> `Cp 0x0B
         | 0x30 -> `Cp 0x00
         | 0x78 -> `Cp (hex_escape cp 2)
         | 0x75 -> `Cp (hex_escape cp 4)
         | _ when (not in_class) && cp >= 0x31 && cp <= 0x39 ->
             (* \1..\9: a backreference in JS, uncompilable in the
                Rust client (V18); report Invalid pattern *)
             fail := true;
             `Cp cp
         | _ -> `Cp cp)
  in
  let rec parse_alt () =
    let first = parse_seq () in
    if peek () = Some 0x7C then (
      incr pos;
      first :: parse_alt ())
    else [ first ]
  and parse_seq () =
    match peek () with
    | None | Some 0x7C | Some 0x29 -> []
    | Some (0x2A | 0x2B | 0x3F) ->
        (* a quantifier with nothing to repeat *)
        fail := true;
        incr pos;
        parse_seq ()
    | Some _ ->
        let atom = parse_atom () in
        let lo, hi = parse_quantifier () in
        (atom, lo, hi) :: parse_seq ()
  and parse_quantifier () =
    let lazy_suffix () =
      if peek () = Some 0x3F then incr pos
    in
    let bounds =
      match peek () with
      | Some 0x2A ->
          incr pos;
          lazy_suffix ();
          Some (0, max_int)
      | Some 0x2B ->
          incr pos;
          lazy_suffix ();
          Some (1, max_int)
      | Some 0x3F ->
          incr pos;
          lazy_suffix ();
          Some (0, 1)
      | Some 0x7B -> (
          let start = !pos in
          incr pos;
          let read_int () =
            let n = ref None in
            while
              match peek () with Some cp -> is_digit cp | None -> false
            do
              let digit = pat.(!pos) - 0x30 in
              n :=
                Some
                  (min 1_000_000_000
                     ((Option.value !n ~default:0 * 10) + digit));
              incr pos
            done;
            !n
          in
          match read_int () with
          | Some lo when peek () = Some 0x7D ->
              incr pos;
              lazy_suffix ();
              Some (lo, lo)
          | Some lo when peek () = Some 0x2C -> (
              incr pos;
              match read_int () with
              | hi when peek () = Some 0x7D ->
                  incr pos;
                  lazy_suffix ();
                  let hi = Option.value hi ~default:max_int in
                  if lo > hi then fail := true;
                  Some (lo, hi)
              | _ ->
                  pos := start;
                  None)
          | _ ->
              pos := start;
              None)
      | _ -> None
    in
    match bounds with
    | None -> (1, 1)
    | Some bounds ->
        (* a second quantifier right after the first (a**, a*+)
           is malformed in both clients *)
        (match peek () with
         | Some (0x2A | 0x2B | 0x3F) -> fail := true
         | _ -> ());
        bounds
  and parse_atom () =
    match peek () with
    | None ->
        fail := true;
        `Char (fun _ -> false)
    | Some 0x5E ->
        incr pos;
        `Anchor_start
    | Some 0x24 ->
        incr pos;
        `Anchor_end
    | Some 0x2E ->
        incr pos;
        `Char
          (fun cp ->
            cp <> 0x0A && cp <> 0x0D && cp <> 0x2028 && cp <> 0x2029)
    | Some 0x28 ->
        incr pos;
        (match (peek (), peek2 ()) with
         | Some 0x3F, Some 0x3A -> pos := !pos + 2
         | Some 0x3F, Some 0x3C ->
             (* (?<name>...) captures; (?<= / (?<! lookbehind does
                not compile in the Rust client (V18) *)
             let name_start = !pos + 2 in
             let rec scan index =
               if index < plen && pat.(index) <> 0x3E then scan (index + 1)
               else index
             in
             let name_end = scan name_start in
             let valid_name =
               name_end < plen && name_end > name_start
               && (let first = pat.(name_start) in
                   is_word first && not (is_digit first))
               && List.for_all is_word
                    (List.init (name_end - name_start) (fun i ->
                         pat.(name_start + i)))
             in
             if valid_name then pos := name_end + 1 else fail := true
         | Some 0x3F, _ -> fail := true
         | _ -> ());
        let alternatives = parse_alt () in
        if peek () = Some 0x29 then incr pos else fail := true;
        `Group alternatives
    | Some 0x5B ->
        incr pos;
        let negated =
          if peek () = Some 0x5E then (
            incr pos;
            true)
          else false
        in
        let items = ref [] in
        let first = ref true in
        while
          !pos < plen && (pat.(!pos) <> 0x5D || !first)
        do
          first := false;
          let item =
            if pat.(!pos) = 0x5C then (
              incr pos;
              escape ~in_class:true)
            else
              let cp = pat.(!pos) in
              incr pos;
              `Cp cp
          in
          match item with
          | `Set predicate -> items := predicate :: !items
          | `Cp lo ->
              if
                peek () = Some 0x2D
                && peek2 () <> Some 0x5D
                && peek2 () <> None
              then (
                incr pos;
                let hi_item =
                  if pat.(!pos) = 0x5C then (
                    incr pos;
                    escape ~in_class:true)
                  else
                    let cp = pat.(!pos) in
                    incr pos;
                    `Cp cp
                in
                match hi_item with
                | `Set predicate ->
                    (* [\d-z] / [a-\d]: the dash is a literal *)
                    items :=
                      predicate
                      :: (fun cp -> cp = 0x2D)
                      :: (fun cp -> cp = lo)
                      :: !items
                | `Cp hi ->
                    if hi < lo then fail := true;
                    items :=
                      (fun cp -> cp >= lo && cp <= hi) :: !items)
              else items := (fun cp -> cp = lo) :: !items
        done;
        if peek () = Some 0x5D then incr pos else fail := true;
        let items = !items in
        `Char
          (fun cp ->
            let inside = List.exists (fun item -> item cp) items in
            if negated then not inside else inside)
    | Some 0x5C ->
        incr pos;
        (match peek () with
         | Some 0x62 ->
             incr pos;
             `Boundary true
         | Some 0x42 ->
             incr pos;
             `Boundary false
         | _ -> (
             match escape ~in_class:false with
             | `Set predicate -> `Char predicate
             | `Cp cp -> `Char (fun c -> c = cp)))
    | Some cp ->
        incr pos;
        `Char (fun c -> c = cp)
  in
  let alternatives = parse_alt () in
  if !fail || !pos <> plen then None
  else
    (* Backtracking match of one alternative sequence against the
       value starting at [start]; JS RegExp.test is unanchored. *)
    let boundary_at index =
      let before = index > 0 && is_word vals.(index - 1) in
      let after = index < vlen && is_word vals.(index) in
      before <> after
    in
    let rec match_seq seq index k =
      match seq with
      | [] -> k index
      | (atom, lo, hi) :: rest ->
          let rec repeat count index =
            let zero_width_holds =
              match atom with
              | `Anchor_start -> index = 0
              | `Anchor_end -> index = vlen
              | `Boundary want -> boundary_at index = want
              | `Char _ | `Group _ -> false
            in
            let can_more =
              count < hi
              &&
              match atom with
              | `Anchor_start | `Anchor_end | `Boundary _ ->
                  zero_width_holds && count = 0
              | `Char test -> index < vlen && test vals.(index)
              | `Group _ -> true
            in
            let step () =
              match atom with
              | `Anchor_start | `Anchor_end | `Boundary _ ->
                  (* a zero-width atom repeats in place: ^\{2\}
                     still matches at the start *)
                  repeat (max (count + 1) lo) index
              | `Char _ -> repeat (count + 1) (index + 1)
              | `Group alternatives ->
                  List.exists
                    (fun alt ->
                      match_seq alt index (fun next ->
                          if next > index then repeat (count + 1) next
                          else
                            (* an empty group match can repeat in
                               place, so it satisfies any lower
                               bound: (a|) and (?:)\{5\} match "" *)
                            match_seq rest index k))
                    alternatives
            in
            (count >= lo && match_seq rest index k)
            || (can_more && step ())
          in
          repeat 0 index
    in
    let rec search start =
      if start > vlen then false
      else if
        List.exists
          (fun alt -> match_seq alt start (fun _ -> true))
          alternatives
      then true
      else search (start + 1)
    in
    Some (search 0)

let form_valid_url_shape value =
  (* util/form.ts validURL: new URL(value) succeeds. The WHATWG
     parser trims leading/trailing C0-or-space and drops tab/LF/CR
     anywhere; a scheme is required; the special schemes
     (http/https/ws/wss/ftp) need a non-empty host (any run of
     slashes/backslashes, or none, before the authority) with a
     numeric port <= 65535 when present (leading zeros are just
     zeros: :00080 is port 80); a domain ending in a number is
     parsed as IPv4 (999.1.1.1, example.123, 1.2.65536 and
     0x100000000 reject, 0x7f.1 / 0177.0.0.1 / a trailing dot
     stay), after percent-decoding (%39%39%39.1.1.1 rejects);
     a bracketed host must be an IPv6 literal ([foo], [1::2::3],
     [::ffff:999.1.1.1] reject). file:// takes the same host
     (empty allowed) but no port; a non-special scheme with //
     takes an opaque host (forbidden code points and a bad
     bracket/port reject, an empty host stays); other schemes
     accept an opaque rest, even empty ("a:") or with spaces.
     ui/form.rs goes through the same WHATWG parser (url crate). *)
  let normalized =
    let len = String.length value in
    let rec first i =
      if i < len && value.[i] <= ' ' then first (i + 1) else i
    in
    let rec last i =
      if i > 0 && value.[i - 1] <= ' ' then last (i - 1) else i
    in
    let lo = first 0 and hi = last len in
    if lo >= hi then ""
    else
      String.sub value lo (hi - lo)
      |> String.to_seq
      |> Seq.filter (fun c -> c <> '\t' && c <> '\n' && c <> '\r')
      |> String.of_seq
  in
  let len = String.length normalized in
  let rec scheme_end i =
    if i >= len then None
    else if normalized.[i] = ':' then Some i
    else if
      (normalized.[i] >= 'a' && normalized.[i] <= 'z')
      || (normalized.[i] >= 'A' && normalized.[i] <= 'Z')
      || (i > 0
          && ((normalized.[i] >= '0' && normalized.[i] <= '9')
             || normalized.[i] = '+' || normalized.[i] = '-'
             || normalized.[i] = '.'))
    then scheme_end (i + 1)
    else None
  in
  let percent_decode text =
    let buf = Buffer.create (String.length text) in
    let hex c =
      if c >= '0' && c <= '9' then Some (Char.code c - 48)
      else if c >= 'a' && c <= 'f' then Some (Char.code c - 87)
      else if c >= 'A' && c <= 'F' then Some (Char.code c - 55)
      else None
    in
    let rec go i =
      if i < String.length text then
        match
          if text.[i] = '%' && i + 2 < String.length text then
            match (hex text.[i + 1], hex text.[i + 2]) with
            | Some hi, Some lo -> Some ((hi * 16) + lo)
            | _ -> None
          else None
        with
        | Some byte ->
            Buffer.add_char buf (Char.chr byte);
            go (i + 3)
        | None ->
            Buffer.add_char buf text.[i];
            go (i + 1)
    in
    go 0;
    Buffer.contents buf
  in
  (* WHATWG IPv4 number: 0x hex, a leading 0 octal, else
     decimal; a bare prefix is zero, and a value past 2^32-1
     caps above every limit *)
  let ipv4_number part =
    if part = "" then None
    else
      let radix, rest =
        if
          String.length part >= 2 && part.[0] = '0'
          && (part.[1] = 'x' || part.[1] = 'X')
        then (16, String.sub part 2 (String.length part - 2))
        else if part.[0] = '0' then
          (8, String.sub part 1 (String.length part - 1))
        else (10, part)
      in
      if rest = "" then Some 0L
      else
        let digit c =
          if c >= '0' && c <= '9' then Char.code c - 48
          else if c >= 'a' && c <= 'f' then Char.code c - 87
          else if c >= 'A' && c <= 'F' then Char.code c - 55
          else -1
        in
        let rec go i acc =
          if i >= String.length rest then Some acc
          else
            let value = digit rest.[i] in
            if value < 0 || value >= radix then None
            else
              go (i + 1)
                (min 4294967296L
                   (Int64.add
                      (Int64.mul acc (Int64.of_int radix))
                      (Int64.of_int value)))
        in
        go 0 0L
  in
  let domain_ok host =
    let parts = String.split_on_char '.' (percent_decode host) in
    let parts =
      match List.rev parts with
      | "" :: (_ :: _ as rest) -> List.rev rest
      | _ -> parts
    in
    let last =
      match List.rev parts with last :: _ -> last | [] -> ""
    in
    let ends_in_number =
      last <> ""
      && (String.for_all (fun c -> c >= '0' && c <= '9') last
          || ipv4_number last <> None)
    in
    if not ends_in_number then true
    else if List.length parts > 4 then false
    else
      let numbers = List.map ipv4_number parts in
      if List.exists (fun value -> value = None) numbers then false
      else
        let values = List.map (Option.value ~default:0L) numbers in
        let limit =
          match List.length values with
          | 1 -> 4294967296L
          | 2 -> 16777216L
          | 3 -> 65536L
          | _ -> 256L
        in
        let rec within = function
          | [] -> true
          | [ last ] -> last < limit
          | value :: rest -> value <= 255L && within rest
        in
        within values
  in
  let ipv6_ok inside =
    let hex_group group =
      let length = String.length group in
      length >= 1 && length <= 4
      && String.for_all
           (fun c ->
             (c >= '0' && c <= '9')
             || (c >= 'a' && c <= 'f')
             || (c >= 'A' && c <= 'F'))
           group
    in
    let groups_of text =
      if text = "" then Some []
      else
        let parts = String.split_on_char ':' text in
        if List.for_all hex_group parts then Some parts else None
    in
    (* an embedded dotted quad counts as two groups *)
    let inside =
      if not (String.contains inside '.') then Some inside
      else
        match String.rindex_opt inside ':' with
        | None -> None
        | Some colon ->
            let quad =
              String.sub inside (colon + 1)
                (String.length inside - colon - 1)
            in
            let piece part =
              part <> ""
              && String.for_all (fun c -> c >= '0' && c <= '9') part
              &&
              let stripped =
                let rec drop i =
                  if i < String.length part && part.[i] = '0' then
                    drop (i + 1)
                  else String.sub part i (String.length part - i)
                in
                drop 0
              in
              stripped = ""
              || (String.length stripped <= 3
                  && int_of_string stripped <= 255)
            in
            (match String.split_on_char '.' quad with
             | [ a; b; c; d ] when List.for_all piece [ a; b; c; d ] ->
                 Some (String.sub inside 0 colon ^ ":0:0")
             | _ -> None)
    in
    match inside with
    | None -> false
    | Some inside -> (
        let rec find_double from =
          if from + 1 >= String.length inside then None
          else if inside.[from] = ':' && inside.[from + 1] = ':' then
            Some from
          else find_double (from + 1)
        in
        match find_double 0 with
        | None -> (
            match groups_of inside with
            | Some groups -> List.length groups = 8
            | None -> false)
        | Some index ->
            let left = String.sub inside 0 index in
            let right =
              String.sub inside (index + 2)
                (String.length inside - index - 2)
            in
            let rec has_double from =
              from + 1 < String.length right
              && ((right.[from] = ':' && right.[from + 1] = ':')
                  || has_double (from + 1))
            in
            if has_double 0 then false
            else
              match (groups_of left, groups_of right) with
              | Some left, Some right ->
                  List.length left + List.length right <= 7
              | _ -> false)
  in
  let port_ok = function
    | None | Some "" -> true
    | Some digits ->
        String.for_all (fun c -> c >= '0' && c <= '9') digits
        &&
        let stripped =
          let rec drop i =
            if i < String.length digits && digits.[i] = '0' then
              drop (i + 1)
            else String.sub digits i (String.length digits - i)
          in
          drop 0
        in
        stripped = ""
        || (String.length stripped <= 5
            && int_of_string stripped <= 65535)
  in
  let authority_ok ~kind authority =
    let host_port =
      match String.rindex_opt authority '@' with
      | Some at ->
          String.sub authority (at + 1)
            (String.length authority - at - 1)
      | None -> authority
    in
    let bracketed = String.starts_with ~prefix:"[" host_port in
    let host, port =
      if bracketed then
        match String.index_opt host_port ']' with
        | Some close ->
            let host = String.sub host_port 0 (close + 1) in
            let tail =
              String.sub host_port (close + 1)
                (String.length host_port - close - 1)
            in
            if tail = "" then (host, None)
            else if String.starts_with ~prefix:":" tail then
              (host, Some (String.sub tail 1 (String.length tail - 1)))
            else (host, Some tail)
        | None -> (host_port, Some "invalid")
      else
        match String.rindex_opt host_port ':' with
        | Some colon ->
            ( String.sub host_port 0 colon,
              Some
                (String.sub host_port (colon + 1)
                   (String.length host_port - colon - 1)) )
        | None -> (host_port, None)
    in
    let port_ok =
      match kind with
      | `File -> port = None
      | `Special | `Opaque -> port_ok port
    in
    let host_ok =
      if bracketed then
        String.length host >= 2
        && host.[String.length host - 1] = ']'
        && ipv6_ok (String.sub host 1 (String.length host - 2))
      else
        let forbidden =
          String.exists
            (fun c ->
              c <= ' '
              || List.mem c
                   [ '<'; '>'; '^'; '`'; '{'; '|'; '}'; '['; ']'; '\\' ])
            host
        in
        match kind with
        | `Special -> host <> "" && not forbidden && domain_ok host
        | `File -> host = "" || (not forbidden && domain_ok host)
        | `Opaque -> not forbidden
    in
    host_ok && port_ok
  in
  let authority_of rest start stop_chars =
    let rec stop i =
      if i < String.length rest && not (List.mem rest.[i] stop_chars)
      then stop (i + 1)
      else i
    in
    String.sub rest start (stop start - start)
  in
  match scheme_end 0 with
  | Some index when index > 0 ->
      let scheme =
        String.lowercase_ascii (String.sub normalized 0 index)
      in
      let rest = String.sub normalized (index + 1) (len - index - 1) in
      if List.mem scheme [ "http"; "https"; "ws"; "wss"; "ftp" ] then
        let rec skip_slashes i =
          if i < String.length rest && (rest.[i] = '/' || rest.[i] = '\\')
          then skip_slashes (i + 1)
          else i
        in
        authority_ok ~kind:`Special
          (authority_of rest (skip_slashes 0) [ '/'; '\\'; '?'; '#' ])
      else if scheme = "file" then
        let slash c = c = '/' || c = '\\' in
        if
          String.length rest >= 2 && slash rest.[0] && slash rest.[1]
        then
          authority_ok ~kind:`File
            (authority_of rest 2 [ '/'; '\\'; '?'; '#' ])
        else true
      else if String.starts_with ~prefix:"//" rest then
        authority_ok ~kind:`Opaque (authority_of rest 2 [ '/'; '?'; '#' ])
      else true
  | _ -> false

(* api-types js.rs parse_url (deviation A10-ascii-hosts): a
   special-scheme host (http/https/ws/wss/ftp, plus file://) that
   is not ASCII after percent-decoding is rejected before the
   WHATWG parse, with its own message naming the raw input; the
   userinfo is not part of the host, the port is. Non-special
   schemes keep their opaque rest, non-ASCII included. *)
let form_url_non_ascii_host value =
  let normalized =
    let len = String.length value in
    let rec first i =
      if i < len && value.[i] <= ' ' then first (i + 1) else i
    in
    let rec last i =
      if i > 0 && value.[i - 1] <= ' ' then last (i - 1) else i
    in
    let lo = first 0 and hi = last len in
    if lo >= hi then ""
    else
      String.sub value lo (hi - lo)
      |> String.to_seq
      |> Seq.filter (fun c -> c <> '\t' && c <> '\n' && c <> '\r')
      |> String.of_seq
  in
  match String.index_opt normalized ':' with
  | None -> false
  | Some colon -> (
      let scheme =
        String.lowercase_ascii (String.sub normalized 0 colon)
      in
      let rest =
        String.sub normalized (colon + 1)
          (String.length normalized - colon - 1)
      in
      let slash c = c = '/' || c = '\\' in
      let authority_source =
        if List.mem scheme [ "http"; "https"; "ws"; "wss"; "ftp" ]
        then
          let rec skip i =
            if i < String.length rest && slash rest.[i] then skip (i + 1)
            else i
          in
          let start = skip 0 in
          Some (String.sub rest start (String.length rest - start))
        else if
          scheme = "file" && String.length rest >= 2 && slash rest.[0]
          && slash rest.[1]
        then Some (String.sub rest 2 (String.length rest - 2))
        else None
      in
      match authority_source with
      | None -> false
      | Some source ->
          let authority =
            let rec stop i =
              if
                i < String.length source
                && not (slash source.[i] || source.[i] = '?' || source.[i] = '#')
              then stop (i + 1)
              else i
            in
            String.sub source 0 (stop 0)
          in
          let host_port =
            match String.rindex_opt authority '@' with
            | Some at ->
                String.sub authority (at + 1)
                  (String.length authority - at - 1)
            | None -> authority
          in
          let hex_digit c =
            if c >= '0' && c <= '9' then Some (Char.code c - Char.code '0')
            else if c >= 'a' && c <= 'f' then
              Some (Char.code c - Char.code 'a' + 10)
            else if c >= 'A' && c <= 'F' then
              Some (Char.code c - Char.code 'A' + 10)
            else None
          in
          let rec decodes_ascii i =
            if i >= String.length host_port then true
            else if Char.code host_port.[i] >= 0x80 then false
            else if
              host_port.[i] = '%' && i + 2 < String.length host_port
            then
              match (hex_digit host_port.[i + 1], hex_digit host_port.[i + 2]) with
              | Some hi, Some lo -> hi * 16 + lo < 0x80 && decodes_ascii (i + 1)
              | _ -> decodes_ascii (i + 1)
            else decodes_ascii (i + 1)
          in
          not (decodes_ascii 0))

(* ui/form.rs validate, uri arm: the non-ASCII-host error text
   verbatim, else "Expected a URL"; [None] when valid. *)
let form_url_error value =
  if form_url_non_ascii_host value then
    Some
      (value
       ^ ": a host name must be ASCII; write an international name \
          in its punycode (xn--) form")
  else if form_valid_url_shape value then None
  else Some "Expected a URL"

let form_valid_url value = form_url_error value = None

let form_valid_date_time value =
  (* ui/form.rs date_time(): parse_rfc3339, else the chrono-style
     "%Y-%m-%dT%H:%M:%S%.f" / "%Y-%m-%dT%H:%M" /
     "%Y-%m-%d %H:%M:%S" / bare "%Y-%m-%d" of util/time.rs
     fields(). That parser trims Pattern_White_Space before
     every number, takes 1-2 digits per field (the year 1-4,
     or signed with any length), bounds second at 60 (a leap
     second counts), and the space literal trims any amount,
     none included; a fraction point needs a digit after it.
     The RFC 3339 arm is strict-width and is the only zoned
     shape (Z/z or +-HH:MM, a U+2212 minus counts, offset
     hours below 24), so "2026-01-01T12:00Z",
     "2026-01-01 12:00" and a "-0530" offset do not validate,
     while "2026-1-1", "2026-01-01T1:2" and ":60" do. *)
  let len = String.length value in
  let digit i = i < len && value.[i] >= '0' && value.[i] <= '9' in
  let pattern_ws cp =
    (cp >= 0x09 && cp <= 0x0d)
    || cp = 0x20 || cp = 0x85 || cp = 0x200e || cp = 0x200f
    || cp = 0x2028 || cp = 0x2029
  in
  let rec trim_ws i =
    if i >= len then i
    else
      let cp, step = Tui_util.decode value i in
      if pattern_ws cp then trim_ws (i + step) else i
  in
  (* util/time.rs number(): at least [min], at most [max] ASCII
     digits, the i64 accumulation checked *)
  let number i min max =
    let rec go j count acc =
      if count < max && digit j then
        let d = Int64.of_int (Char.code value.[j] - 48) in
        if acc > Int64.div (Int64.sub Int64.max_int d) 10L then None
        else go (j + 1) (count + 1) (Int64.add (Int64.mul acc 10L) d)
      else if count >= min then Some (j, acc)
      else None
    in
    go i 0 0L
  in
  (* Date::new: the chrono year range and the month's last day *)
  let valid_ymd year month day =
    let leap = year mod 4 = 0 && (year mod 100 <> 0 || year mod 400 = 0) in
    let last =
      match month with
      | 2 -> if leap then 29 else 28
      | 4 | 6 | 9 | 11 -> 30
      | 1 | 3 | 5 | 7 | 8 | 10 | 12 -> 31
      | _ -> 0
    in
    year >= -262143 && year <= 262142 && day >= 1 && day <= last
  in
  (* fields() over a format of numeric fields, literals, the
     trimming space literal and the optional %.f fraction *)
  let fields format =
    let rec go i year month day = function
      | [] -> i = len && valid_ymd year month day
      | `Lit c :: rest ->
          i < len && value.[i] = c && go (i + 1) year month day rest
      | `Space :: rest -> go (trim_ws i) year month day rest
      | `Frac :: rest ->
          (* nanosecond(): a digit, then any number more *)
          if i < len && value.[i] = '.' then
            let rec digits j = if digit j then digits (j + 1) else j in
            let j = digits (i + 1) in
            j > i + 1 && go j year month day rest
          else go i year month day rest
      | `Year :: rest -> (
          let i = trim_ws i in
          let signed =
            if i < len && value.[i] = '-' then Some (i + 1, -1L)
            else if i < len && value.[i] = '+' then Some (i + 1, 1L)
            else None
          in
          match signed with
          | Some (start, sign) -> (
              match number start 1 max_int with
              | Some (j, v) ->
                  let v = Int64.mul sign v in
                  v >= -2147483648L && v <= 2147483647L
                  && go j (Int64.to_int v) month day rest
              | None -> false)
          | None -> (
              match number i 1 4 with
              | Some (j, v) -> go j (Int64.to_int v) month day rest
              | None -> false))
      | (`Month | `Day | `Hour | `Minute | `Second) as field :: rest -> (
          let lo, hi =
            match field with
            | `Month -> (1, 12)
            | `Day -> (1, 31)
            | `Hour -> (0, 23)
            | `Minute -> (0, 59)
            | _ -> (0, 60)
          in
          match number (trim_ws i) 1 2 with
          | Some (j, v) ->
              let v = Int64.to_int v in
              v >= lo && v <= hi
              && go j year
                   (if field = `Month then v else month)
                   (if field = `Day then v else day)
                   rest
          | None -> false)
    in
    go 0 0 0 0 format
  in
  let date = [ `Year; `Lit '-'; `Month; `Lit '-'; `Day ] in
  let rfc3339 =
    let fixed i n =
      match number i n n with
      | Some (_, v) -> Some (Int64.to_int v)
      | None -> None
    in
    len >= 19
    && List.mem value.[10] [ 'T'; 't'; ' ' ]
    && value.[4] = '-' && value.[7] = '-' && value.[13] = ':'
    && value.[16] = ':'
    &&
    match
      ( fixed 0 4,
        fixed 5 2,
        fixed 8 2,
        fixed 11 2,
        fixed 14 2,
        fixed 17 2 )
    with
    | Some year, Some month, Some day, Some hour, Some minute, Some second
      when valid_ymd year month day && hour <= 23 && minute <= 59
           && second <= 60 ->
        let rest =
          if 19 < len && value.[19] = '.' then
            let rec digits j = if digit j then digits (j + 1) else j in
            let j = digits 20 in
            if j > 20 then Some j else None
          else Some 19
        in
        (match rest with
         | None -> false
         | Some i ->
             if i + 1 = len && (value.[i] = 'Z' || value.[i] = 'z') then
               true
             else
               let start =
                 if i < len && (value.[i] = '+' || value.[i] = '-') then
                   Some (i + 1)
                 else if
                   i + 2 < len
                   && Char.code value.[i] = 0xe2
                   && Char.code value.[i + 1] = 0x88
                   && Char.code value.[i + 2] = 0x92
                 then Some (i + 3)
                 else None
               in
               (match start with
                | Some start ->
                    start + 5 = len
                    && value.[start + 2] = ':'
                    && digit start && digit (start + 1)
                    && digit (start + 3) && digit (start + 4)
                    && value.[start + 3] <= '5'
                    && (Char.code value.[start] - 48) * 10
                       + Char.code value.[start + 1]
                       - 48
                       < 24
                | None -> false))
    | _ -> false
  in
  rfc3339
  || fields
       (date
       @ [ `Lit 'T'; `Hour; `Lit ':'; `Minute; `Lit ':'; `Second; `Frac ])
  || fields (date @ [ `Lit 'T'; `Hour; `Lit ':'; `Minute ])
  || fields
       (date @ [ `Space; `Hour; `Lit ':'; `Minute; `Lit ':'; `Second ])
  || fields date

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

(* form.ts validateText + formValidateValue essentials. Returns the
   bare message; callers prefix "<key>: ". *)
let validate_value field value =
  (* tui/src/util/form.ts formValidateValue, wording verbatim. *)
  match value with
  | None -> if field.required then Some "Answer required" else None
  | Some value ->
      if
        field.required
        && (value = Json.String "" || value = Json.Array [])
      then
        Some
          (if field.field_type = "multiselect" then
             "Select at least one option"
           else "Answer required")
      else
        (match field.field_type with
         | "string" -> (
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
                   | Some pattern -> form_pattern_match pattern text <> Some true
                   | None -> false
                 then
                   let pattern = Option.get field.pattern in
                   Some
                     (match form_pattern_match pattern text with
                      | None -> "Invalid pattern: " ^ pattern
                      | _ -> "Must match pattern: " ^ pattern)
                 else if
                   field.format = Some "email" && not (valid_email text)
                 then Some "Expected an email address"
                 else if
                   field.format = Some "uri" && form_url_error text <> None
                 then form_url_error text
                 else if
                   field.format = Some "date" && not (valid_date text)
                 then Some "Expected a date (YYYY-MM-DD)"
                 else if
                   field.format = Some "date-time"
                   && not (form_valid_date_time text)
                 then Some "Expected a date and time"
                 else if
                   field.has_options && not field.custom
                   && not
                        (List.exists
                           (fun (option, _) -> option = text)
                           field.options)
                 then Some "Select an available option"
                 else None
             | _ -> Some "Expected text")
         | "number" | "integer" -> (
             match Json.as_float value with
             | None -> Some "Expected a number"
             | Some number ->
                 if not (Float.is_finite number) then
                   Some "Expected a number"
                 else if
                   field.field_type = "integer"
                   && not (Float.is_integer number)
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
         | "boolean" -> (
             match value with
             | Json.Bool _ -> None
             | _ -> Some "Expected yes or no")
         | "multiselect" -> (
             match value with
             | Json.Array items ->
                 if
                   match field.min_items with
                   | Some min -> List.length items < min
                   | None -> false
                 then
                   Some
                     (Printf.sprintf "Select at least %d"
                        (Option.get field.min_items))
                 else if
                   match field.max_items with
                   | Some max -> List.length items > max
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
                               (fun (option, _) ->
                                 Json.String option = item)
                               field.options))
                        items
                 then Some "Select only available options"
                 else None
             | _ -> Some "Expected selections")
         | _ -> None)

(* answerForm: --answer key=value parsing, unknown/inactive/external
   errors verbatim; missing values come from [prompt_field] (the
   interactive prompt in the CLI wiring), hidden fields take their
   default. [fields = None] with no answers yields [None]. *)
let answer_form ?(prompt_field = fun _ -> Error "interactive prompt required")
    fields supplied =
  let supplied_map = ref [] in
  let rec parse = function
    | [] -> Ok ()
    | item :: rest -> (
        match String.index_opt item '=' with
        | Some separator when separator >= 1 ->
            let key = String.sub item 0 separator in
            let value =
              String.sub item (separator + 1)
                (String.length item - separator - 1)
            in
            let known =
              match fields with
              | Some fields -> List.exists (fun field -> field.key = key) fields
              | None -> false
            in
            if not known then Error (Printf.sprintf "Unknown form field: %s" key)
            else (
              supplied_map := (key, value) :: List.remove_assoc key !supplied_map;
              parse rest)
        | _ -> Error "Expected --answer key=value")
  in
  match parse supplied with
  | Error _ as error -> error
  | Ok () -> (
      match fields with
      | None -> Ok None
      | Some fields ->
          let rec loop answer = function
            | [] -> Ok (Some (List.rev answer))
            | field :: rest ->
                if not (field_active field answer) then
                  if List.mem_assoc field.key !supplied_map then
                    Error
                      (Printf.sprintf "Form field is not active: %s" field.key)
                  else loop answer rest
                else
                  let provided = List.assoc_opt field.key !supplied_map in
                  (* auth.rs unknown_answer: a field type this client
                     does not know still answers, but only as a
                     selection list -- a non-array value reads
                     "Expected selections", a non-empty one needs
                     the field's custom flag, and a hidden default
                     that is not a form value contributes nothing. *)
                  let unknown =
                    not
                      (List.mem field.field_type
                         [ "string"; "number"; "integer"; "boolean";
                           "multiselect"; "external" ])
                  in
                  (* auth.rs form_value (form.ts decodeAnswer over
                     Form.Value): only a string, bool, number or
                     array of strings is a form value; an object,
                     null or an array holding anything else does
                     not decode. *)
                  let form_value = function
                    | ( Json.String _ | Json.Bool _ | Json.Number _
                      | Json.Array _ ) as value
                      when (match value with
                            | Json.Array items ->
                                List.for_all
                                  (function
                                    | Json.String _ -> true | _ -> false)
                                  items
                            | _ -> true) ->
                        Some value
                    | _ -> None
                  in
                  let supplied_value input =
                    match Json.parse input with
                    | Ok value -> (
                        match form_value value with
                        | Some value -> Ok (Some value)
                        | None ->
                            Error
                              (Printf.sprintf
                                 "Expected a JSON value for form field: %s"
                                 field.key))
                    | Error _ ->
                        Error
                          (Printf.sprintf
                             "Expected a JSON value for form field: %s"
                             field.key)
                  in
                  let value_result =
                    match provided with
                    | Some input ->
                        if field.field_type = "external" then
                          Error
                            (Printf.sprintf
                               "External form field requires interactive \
                                confirmation: %s"
                               field.key)
                        else if field.field_type = "string" then
                          Ok (Some (Json.String input))
                        else supplied_value input
                    | None ->
                        if unknown && field.hidden then
                          Ok
                            (match field.default with
                             | Some value -> form_value value
                             | None -> None)
                        else if field.field_type <> "external" && field.hidden
                        then Ok field.default
                        else if unknown then
                          (* auth.rs unknown_answer prompts for text
                             and reads it as a supplied answer; an
                             empty entry is no answer. *)
                          match prompt_field field with
                          | Ok (Some (Json.String "")) -> Ok None
                          | Ok (Some (Json.String text)) ->
                              supplied_value text
                          | other -> other
                        else prompt_field field
                  in
                  (match value_result with
                   | Error _ as error -> error
                   | Ok value ->
                       let invalid =
                         if unknown then
                           match value with
                           | None ->
                               if field.required then
                                 Some "Answer required"
                               else None
                           | Some (Json.String "" | Json.Array [])
                             when field.required ->
                               Some "Answer required"
                           | Some (Json.Array items) ->
                               if items <> [] && not field.custom then
                                 Some "Select only available options"
                               else None
                           | Some _ -> Some "Expected selections"
                         else if field.field_type = "external" then None
                         else validate_value field value
                       in
                       (match invalid with
                        | Some message ->
                            Error (Printf.sprintf "%s: %s" field.key message)
                        | None ->
                            loop
                              (match value with
                               | Some value -> (field.key, value) :: answer
                               | None -> answer)
                              rest))
          in
          loop [] fields)

(* --- Login flow (login.ts) --- *)

type attempt = {
  attempt_id : string; (* "con_" ^ ascending *)
  url : string;
  instructions : string;
  mode : string; (* "auto" | "code" *)
  paste : bool;
  notice : string option;
  created_ms : int;
  expires_ms : int;
}

type attempt_status =
  | Pending
  | Complete
  | Failed of string
  | Expired

type command_attempt = {
  command_attempt_id : string;
  command_created_ms : int;
  command_expires_ms : int;
}

type command_status =
  | Command_pending of string option
  | Command_complete
  | Command_failed of string
  | Command_expired

(* UI events the clack prompts/spinners/log lines produce, in order. *)
type event =
  | Intro of string
  | Outro of string
  | Spinner_start of string
  | Spinner_stop of string * int (* message, code *)
  | Log_info of string
  | Log_step of string
  | Log_success of string
  | Log_error of string
  | Log_message of string
  | Open_url of string

type client = {
  load_integrations : unit -> (integration list, string) result;
  wellknown_add : string -> (unit, string) result;
  connect_key :
    integration_id:string ->
    key:string ->
    answer:answer option ->
    (unit, string) result;
  connect_external :
    integration_id:string ->
    method_id:string ->
    answer:answer option ->
    (unit, string) result;
  oauth_connect :
    integration_id:string ->
    method_id:string ->
    answer:answer option ->
    label:string option ->
    (attempt, string) result;
  oauth_status :
    integration_id:string -> attempt_id:string -> (attempt_status, string) result;
  oauth_complete :
    integration_id:string ->
    attempt_id:string ->
    code:string ->
    (unit, string) result;
  oauth_cancel : integration_id:string -> attempt_id:string -> unit;
  command_connect :
    integration_id:string ->
    method_id:string ->
    (command_attempt, string) result;
  command_status :
    integration_id:string ->
    attempt_id:string ->
    (command_status, string) result;
  command_cancel : integration_id:string -> attempt_id:string -> unit;
  (* Interactive prompts; Error carries the prompt failure message. *)
  select_integration : choice list -> (string, string) result;
  select_method : (string * string) list -> (string, string) result;
  prompt_secret : string -> (string, string) result;
  prompt_code : string -> (string, string) result;
  prompt_field : form_field -> (Json.t option, string) result;
  sleep_ms : int -> unit;
  emit : event -> unit;
}

type login_input = {
  target : string option;
  method_target : string option;
  answers : string list;
  interactive : bool; (* stdin and stdout are TTYs *)
}

let ( let* ) = Result.bind

let require_interactive input message =
  if input.interactive then Ok () else Error message

(* auth.rs is_web_url: a target that parses as an http(s) URL
   (the WHATWG parse behind form_valid_url_shape -- scheme case,
   surrounding C0/space and embedded tab/LF/CR, backslash or
   missing slashes all read as the parser reads them) names a
   provider to discover; a non-ASCII special-scheme host is an
   error naming the target, whatever the scheme, and never an
   integration name; anything else that does not parse, or
   parses under another scheme, is an integration name. *)
let is_web_url target =
  if form_url_non_ascii_host target then
    Error
      (target
       ^ ": a host name must be ASCII; write an international name \
          in its punycode (xn--) form")
  else if not (form_valid_url_shape target) then Ok false
  else
    let normalized =
      let len = String.length target in
      let rec first i =
        if i < len && target.[i] <= ' ' then first (i + 1) else i
      in
      let rec last i =
        if i > 0 && target.[i - 1] <= ' ' then last (i - 1) else i
      in
      let lo = first 0 and hi = last len in
      if lo >= hi then ""
      else
        String.sub target lo (hi - lo)
        |> String.to_seq
        |> Seq.filter (fun c -> c <> '\t' && c <> '\n' && c <> '\r')
        |> String.of_seq
    in
    match String.index_opt normalized ':' with
    | Some colon ->
        let scheme =
          String.lowercase_ascii (String.sub normalized 0 colon)
        in
        Ok (scheme = "http" || scheme = "https")
    | None -> Ok false

let find_integration client input =
  let* () =
    match input.target with
    | Some target -> (
        match is_web_url target with
        | Error _ as error -> error
        | Ok false -> Ok ()
        | Ok true ->
            client.emit
              (Spinner_start "Discovering authentication provider...");
            (match client.wellknown_add target with
             | Ok () ->
                 client.emit
                   (Spinner_stop ("Authentication provider discovered", 0));
                 Ok ()
             | Error _ as error ->
                 client.emit (Spinner_stop ("Discovery failed", 1));
                 error))
    | None -> Ok ()
  in
  let* integrations = client.load_integrations () in
  let integrations = sort_integrations integrations in
  match input.target with
  | Some target -> resolve_integration integrations target
  | None ->
      let choices = login_choices integrations in
      if choices = [] then
        Error "No authentication integrations are available"
      else
        let* id = client.select_integration choices in
        resolve_integration integrations id

let choose_method client input methods =
  match input.method_target with
  | Some target -> resolve_method methods target
  | None -> (
      match methods with
      | [ method_ ] -> Ok method_
      | _ ->
          let* () =
            require_interactive input
              "Pass --method when running without an interactive terminal"
          in
          let options =
            List.map
              (fun method_ ->
                match method_ with
                | Key_method { label; _ } ->
                    ("key", Option.value label ~default:"API key")
                | OAuth_method { id; label; _ }
                | Command_method { id; label; _ }
                | External_method { id; label; _ } ->
                    (id, label)
                | Env_method _ -> ("env", "env"))
              methods
          in
          let* id = client.select_method options in
          resolve_method methods id)

let with_spinner client start ok_message fail_message run =
  client.emit (Spinner_start start);
  match run () with
  | Ok value ->
      client.emit (Spinner_stop (ok_message, 0));
      Ok value
  | Error _ as error ->
      client.emit (Spinner_stop (fail_message, 1));
      error

let key_login client input integration label answer =
  let* () =
    require_interactive input "API key input requires an interactive terminal"
  in
  let message =
    Option.value label
      ~default:(Printf.sprintf "Enter your %s API key" integration.name)
  in
  let* key = client.prompt_secret message in
  if key = "" then Error "Required"
  else
    with_spinner client "Saving credential..."
      (Printf.sprintf "Connected to %s" integration.name)
      "Authentication failed"
      (fun () ->
        client.connect_key ~integration_id:integration.id ~key ~answer)

let external_login client integration method_id answer =
  with_spinner client "Saving credential..."
    (Printf.sprintf "Connected to %s" integration.name)
    "Authentication failed"
    (fun () ->
      client.connect_external ~integration_id:integration.id ~method_id
        ~answer)

let wait_for_oauth client integration_id attempt_id =
  let rec loop () =
    let* status = client.oauth_status ~integration_id ~attempt_id in
    match status with
    | Pending ->
        client.sleep_ms 500;
        loop ()
    | status -> Ok status
  in
  loop ()

let oauth_login client input integration method_id answer =
  client.emit (Spinner_start "Starting authorization...");
  match
    client.oauth_connect ~integration_id:integration.id ~method_id ~answer
      ~label:None
  with
  | Error _ as error ->
      client.emit (Spinner_stop ("Authentication failed", 1));
      error
  | Ok attempt ->
      (* Finalizer: cancel the attempt on the way out, success or not
         (login.ts addFinalizer, errors ignored). *)
      let finish result =
        client.oauth_cancel ~integration_id:integration.id
          ~attempt_id:attempt.attempt_id;
        result
      in
      client.emit (Spinner_stop ("Authorization started", 0));
      client.emit (Log_info attempt.instructions);
      (match attempt.notice with
       | Some notice -> client.emit (Log_info notice)
       | None -> ());
      client.emit (Log_info attempt.url);
      if input.interactive then client.emit (Open_url attempt.url);
      let result =
        if attempt.mode = "code" then
          let* () =
            require_interactive input
              "This login requires an interactive terminal to enter the \
               authorization code"
          in
          let* code = client.prompt_code "Paste the authorization code" in
          if code = "" then Error "Required"
          else
            with_spinner client "Completing authorization..."
              (Printf.sprintf "Connected to %s" integration.name)
              "Authentication failed"
              (fun () ->
                client.oauth_complete ~integration_id:integration.id
                  ~attempt_id:attempt.attempt_id ~code)
        else (
          client.emit (Log_step "Waiting for authorization...");
          (* The original races the status wait against a paste prompt
             when the attempt allows it; the mockable sequence checks
             status first, then offers the paste prompt once per
             pending round. *)
          let rec wait () =
            let* status =
              client.oauth_status ~integration_id:integration.id
                ~attempt_id:attempt.attempt_id
            in
            match status with
            | Pending ->
                if attempt.paste && input.interactive then
                  let* code =
                    client.prompt_code
                      "If the browser can't reach this machine, paste the \
                       URL it was redirected to"
                  in
                  if code = "" then Error "Required"
                  else
                    match
                      client.oauth_complete ~integration_id:integration.id
                        ~attempt_id:attempt.attempt_id ~code
                    with
                    | Ok () -> wait_for_oauth client integration.id attempt.attempt_id
                    | Error message ->
                        client.emit (Log_error message);
                        wait ()
                else (
                  client.sleep_ms 500;
                  wait ())
            | status -> Ok status
          in
          let* status = wait () in
          match status with
          | Complete ->
              client.emit
                (Log_success
                   (Printf.sprintf "Connected to %s" integration.name));
              Ok ()
          | Failed message -> Error message
          | Expired | Pending -> Error "Authorization expired")
      in
      finish result

let command_login client integration method_id =
  client.emit (Spinner_start "Starting authentication command...");
  match client.command_connect ~integration_id:integration.id ~method_id with
  | Error _ as error ->
      client.emit (Spinner_stop ("Authentication failed", 1));
      error
  | Ok started ->
      let finish result =
        client.command_cancel ~integration_id:integration.id
          ~attempt_id:started.command_attempt_id;
        result
      in
      client.emit (Spinner_stop ("Authentication command started", 0));
      client.emit (Log_step "Waiting for authentication command...");
      let printed = ref 0 in
      let update message =
        let end_index =
          match String.rindex_opt message '\n' with
          | Some index -> index + 1
          | None -> 0
        in
        if end_index > !printed then (
          let output =
            String.trim
              (String.sub message !printed (end_index - !printed))
          in
          printed := end_index;
          if output <> "" then client.emit (Log_message output))
      in
      let rec wait () =
        let* status =
          client.command_status ~integration_id:integration.id
            ~attempt_id:started.command_attempt_id
        in
        match status with
        | Command_pending message ->
            (match message with Some message -> update message | None -> ());
            client.sleep_ms 500;
            wait ()
        | status -> Ok status
      in
      let result =
        let* status = wait () in
        match status with
        | Command_complete ->
            client.emit
              (Log_success (Printf.sprintf "Connected to %s" integration.name));
            Ok ()
        | Command_failed message -> Error message
        | Command_expired | Command_pending _ ->
            Error "Authentication expired"
      in
      finish result

let login client input =
  let* () =
    match input.target with
    | Some _ -> Ok ()
    | None ->
        require_interactive input
          "Pass an integration ID or name when running without an \
           interactive terminal"
  in
  client.emit (Intro "Connect an integration");
  let* integration = find_integration client input in
  let methods = connect_methods integration in
  if methods = [] then
    Error
      (Printf.sprintf "%s has no interactive login methods" integration.name)
  else
    let* method_ = choose_method client input methods in
    let form =
      match method_ with Command_method _ -> None | _ -> method_form method_
    in
    let* answer =
      answer_form ~prompt_field:client.prompt_field form input.answers
    in
    let* () =
      match method_ with
      | Key_method { label; _ } ->
          key_login client input integration label answer
      | Command_method { id; _ } -> command_login client integration id
      | External_method { id; _ } -> external_login client integration id answer
      | OAuth_method { id; _ } ->
          oauth_login client input integration id answer
      | Env_method _ ->
          Error
            (Printf.sprintf "%s has no interactive login methods"
               integration.name)
    in
    client.emit (Outro "Done");
    Ok ()

(* --- Logout / switch (account.ts + logout.ts + switch.ts) --- *)

let credential_connections integration =
  List.filter_map
    (function
      | Auth_models.Credential_connection { id; label; _ } -> Some (id, label)
      | Auth_models.Env_connection _ -> None)
    integration.connections

let env_connection_names integration =
  List.filter_map
    (function
      | Auth_models.Env_connection { name; _ } -> Some name
      | Auth_models.Credential_connection _ -> None)
    integration.connections

let choose_account_integration integrations target =
  match target with
  | Some target -> resolve_integration integrations target
  | None ->
      let configured =
        List.filter
          (fun integration -> credential_connections integration <> [])
          integrations
      in
      if configured = [] then Error "No stored credentials found"
      else
        (* The picker itself is CLI wiring; callers pass the picked id
           back as [target]. *)
        Error "Select integration"

let choose_credential integration action target =
  let credentials = credential_connections integration in
  if credentials = [] then
    let environment = env_connection_names integration in
    if environment <> [] && action = "log out" then
      Error
        (Printf.sprintf
           "%s is authenticated through %s; unset the environment variable \
            to disconnect"
           integration.name (String.concat ", " environment))
    else
      Error (Printf.sprintf "No stored credentials for %s" integration.name)
  else
    match target with
    | Some target -> (
        match List.find_opt (fun (id, _) -> id = target) credentials with
        | Some (id, _) -> Ok id
        | None -> (
            let matches =
              List.filter
                (fun (_, label) ->
                  (* auth.rs choose_credential: label.to_lowercase()
                     is Rust Unicode lowercase, not ASCII *)
                  Fuzzy.lowercase_string label
                  = Fuzzy.lowercase_string target)
                credentials
            in
            match matches with
            | [ (id, _) ] -> Ok id
            | [] ->
                Error
                  (Printf.sprintf "Credential not found for %s: %s"
                     integration.name target)
            | _ ->
                Error
                  (Printf.sprintf
                     "Credential label \"%s\" is ambiguous. Use an ID: %s"
                     target
                     (String.concat ", " (List.map fst matches)))))
    | None -> Error (Printf.sprintf "Select %s account to %s" integration.name action)

type account_input = {
  account_target : string option;
  credential_target : string option;
  account_interactive : bool;
}

let account_flow ~intro ~action ~progress ~success ~failure ~perform client
    input =
  let require message =
    if input.account_interactive then Ok () else Error message
  in
  let* () =
    match input.account_target with
    | Some _ -> Ok ()
    | None ->
        require
          "Pass an integration ID or name when running without an \
           interactive terminal"
  in
  let* () =
    match input.credential_target with
    | Some _ -> Ok ()
    | None ->
        require
          "Pass a credential ID or label when running without an \
           interactive terminal"
  in
  client.emit (Intro intro);
  let* integrations = client.load_integrations () in
  let* integration =
    choose_account_integration (sort_integrations integrations)
      input.account_target
  in
  let* credential_id =
    choose_credential integration action input.credential_target
  in
  let* () =
    with_spinner client progress
      (Printf.sprintf "%s %s" success integration.name)
      failure
      (fun () -> perform credential_id)
  in
  client.emit (Outro "Done");
  Ok ()

let logout ~remove client input =
  account_flow ~intro:"Log out of an account" ~action:"log out"
    ~progress:"Removing credential..." ~success:"Removed account from"
    ~failure:"Failed to remove credential" ~perform:remove client input

let switch ~activate client input =
  account_flow ~intro:"Switch account" ~action:"switch to"
    ~progress:"Switching account..." ~success:"Switched account for"
    ~failure:"Failed to switch account" ~perform:activate client input

(* --- Export / import (export.ts + import.ts) --- *)

let export_warning =
  "Warning: the output contains secrets; redirect it to a file or pipe it \
   to auth import"

(* Returns (stderr warning option, stdout text). *)
let export_output ~tty ~integrations ~target entries =
  let* integration_id =
    match target with
    | None -> Ok None
    | Some target ->
        let* integration = resolve_integration integrations target in
        Ok (Some integration.id)
  in
  let credentials =
    List.filter
      (fun (entry : Credential.entry) ->
        match integration_id with
        | None -> true
        | Some id -> entry.integration_id = id)
      entries
  in
  Ok
    ( (if tty then Some export_warning else None),
      Json.to_string_pretty
        (Json.Array (List.map Credential.entry_to_json credentials))
      ^ "\n" )

let import_no_input_error =
  "Pipe auth export output into stdin or pass a file to import"

(* cli commands/auth.rs legacy::decode (the Effect Schema messages
   of credential-legacy.ts Entry/Value, form.ts Answer): an export
   file decodes entry by entry in schema field order, and a failure
   reads "<message>\n  at [<index>][\"<key>\"]...". A legacy key
   credential's configuration is a form answer (string, number,
   bool or string-array values only) merging over its metadata;
   metadata itself is checked last, after the value's own fields,
   and an unknown or missing value type reads as the union. *)
let legacy_import_entries items =
  let fail message at = Error (message ^ "\n  at " ^ at) in
  let field_at at key = at ^ "[\"" ^ key ^ "\"]" in
  let object_fields value at =
    match value with
    | Json.Object fields -> Ok fields
    | _ -> fail "Expected object" at
  in
  let field fields key at =
    match Json.find key (Json.Object fields) with
    | Some value -> Ok value
    | None -> fail "Missing key" (field_at at key)
  in
  let string_field fields key at name =
    let* value = field fields key at in
    match value with
    | Json.String text -> Ok text
    | _ -> fail ("Expected " ^ name) (field_at at key)
  in
  let answer value at =
    let* fields = object_fields value at in
    let rec check = function
      | [] -> Ok fields
      | (key, item) :: rest -> (
          match item with
          | Json.String _ | Json.Number _ | Json.Bool _ -> check rest
          | Json.Array values -> (
              let rec strings index = function
                | [] -> check rest
                | Json.String _ :: tail -> strings (index + 1) tail
                | _ :: _ ->
                    fail "Expected string"
                      (field_at at key ^ "[" ^ string_of_int index ^ "]")
              in
              strings 0 values)
          | _ -> fail "Expected Form.Value" (field_at at key))
    in
    check fields
  in
  let metadata fields at configuration =
    let* base =
      match Json.find "metadata" (Json.Object fields) with
      | None -> Ok None
      | Some (Json.Object metadata) -> Ok (Some metadata)
      | Some _ -> fail "Expected object" (field_at at "metadata")
    in
    match configuration with
    | None -> Ok base
    | Some configuration ->
        (* {...metadata, ...configuration}: a configuration value
           wins, keeping the metadata key's position *)
        let base = Option.value base ~default:[] in
        let merged =
          List.map
            (fun (key, value) ->
              ( key,
                Option.value (List.assoc_opt key configuration)
                  ~default:value ))
            base
          @ List.filter
              (fun (key, _) -> not (List.mem_assoc key base))
              configuration
        in
        Ok (Some merged)
  in
  let credential value at =
    let union =
      fail
        "Expected { readonly \"type\": \"oauth\", ... } | { readonly \
         \"type\": \"key\", ... } | { readonly \"type\": \"external\", \
         ... }"
        at
    in
    match value with
    | Json.Object fields -> (
        match Json.find "type" (Json.Object fields) with
        | Some (Json.String "oauth") ->
            let* method_id =
              string_field fields "methodID" at "Integration.MethodID"
            in
            let* refresh = string_field fields "refresh" at "string" in
            let* access = string_field fields "access" at "string" in
            let* expires_value = field fields "expires" at in
            let* expires =
              match expires_value with
              | Json.Number _ -> (
                  match Json.as_float expires_value with
                  | Some number
                    when Float.is_integer number && number >= 0. ->
                      Ok
                        (if number >= 4611686018427387904. then max_int
                         else int_of_float number)
                  | _ -> fail "Expected an integer" (field_at at "expires"))
              | _ -> fail "Expected number" (field_at at "expires")
            in
            let* metadata = metadata fields at None in
            Ok
              (Credential.OAuth
                 { method_id; refresh; access; expires; metadata })
        | Some (Json.String "key") ->
            let* key = string_field fields "key" at "string" in
            let* configuration =
              match Json.find "configuration" (Json.Object fields) with
              | None -> Ok None
              | Some configuration ->
                  let* configuration =
                    answer configuration (field_at at "configuration")
                  in
                  Ok (Some configuration)
            in
            let* metadata = metadata fields at configuration in
            Ok (Credential.Key { key; metadata })
        | Some (Json.String "external") ->
            let* method_id =
              string_field fields "methodID" at "Integration.MethodID"
            in
            let* metadata = metadata fields at None in
            Ok (Credential.External { method_id; metadata })
        | _ -> union)
    | _ -> union
  in
  let entry index item =
    let at = "[" ^ string_of_int index ^ "]" in
    let* fields = object_fields item at in
    let* id = string_field fields "id" at "Credential.ID" in
    let* integration_id =
      string_field fields "integrationID" at "Integration.ID"
    in
    let* label = string_field fields "label" at "string" in
    let* active_value = field fields "active" at in
    let* active =
      match active_value with
      | Json.Bool active -> Ok active
      | _ -> fail "Expected boolean" (field_at at "active")
    in
    let* value = field fields "value" at in
    let* value = credential value (field_at at "value") in
    Ok { Credential.id; integration_id; label; active; value }
  in
  let rec decode index = function
    | [] -> Ok []
    | item :: rest ->
        let* entry = entry index item in
        let* entries = decode (index + 1) rest in
        Ok (entry :: entries)
  in
  decode 0 items

(* Import into the credential store: existing ids are skipped (the
   original also treats a create conflict as skipped); the exported
   active selection is adopted only for integrations new to the
   destination. Returns the stderr summary line. *)
let import_text store text =
  let* json =
    match Json.parse text with
    | Ok json -> Ok json
    | Error _ -> Error "Expected a valid JSON string"
  in
  let* items =
    match json with
    | Json.Array items -> Ok items
    | _ -> Error "Expected array"
  in
  let* credentials = legacy_import_entries items in
  let existing = Credential.all store in
  let existing_ids = List.map (fun entry -> entry.Credential.id) existing in
  let existing_integrations =
    List.map (fun entry -> entry.Credential.integration_id) existing
  in
  let imported = ref 0 in
  let seen_ids = ref existing_ids in
  List.iter
    (fun (entry : Credential.entry) ->
      if not (List.mem entry.id !seen_ids) then (
        seen_ids := entry.id :: !seen_ids;
        let activate =
          entry.active
          && not (List.mem entry.integration_id existing_integrations)
        in
        ignore
          (Credential.create store ~id:entry.id ~label:entry.label
             ~activate ~integration_id:entry.integration_id entry.value);
        incr imported))
    credentials;
  let total = List.length credentials in
  Ok
    (Printf.sprintf "Imported %d %s%s" !imported
       (if !imported = 1 then "credential" else "credentials")
       (if total > !imported then
          Printf.sprintf ", skipped %d already present" (total - !imported)
        else ""))
