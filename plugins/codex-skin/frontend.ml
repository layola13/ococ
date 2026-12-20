(* codex-skin frontend renderer: the plugin's own TUI process,
   reproducing the Muse TUI layout cell by cell (see
   CODEX-TUI-PARITY.md for the item-by-item comparison against
   codex-rs/tui).

   Covered: 2-column gutter, session header, getting-started,
   user/assistant/reasoning/error cells, exec cells (Ran/Running
   + "  │ " command continuations capped at 2 + "  └ " output
   preview of 3 rows + "+N lines (⌃t to view transcript)"),
   exploring aggregation (• Explored + Read/Search/List),
   plan cells (Updated Plan ✔/□), approval decision cells
   (✔/✗), patch cells (• Edited file (+N -M) + diff rows),
   pending-input preview sections, context-left percentage,
   summary shimmer on the working header with reasoning-title
   3.5s sampling + fade/reveal handoff, Ansi256/Ansi16 color
   downgrade, and the ctrl+t transcript pager (full-height
   overlay, ↑/↓/pgup/pgdn/home/end/q/esc). *)
open Plugin_sdk

(* ---------- color level / downgrade ---------- *)

type color_level = True_color | Ansi256 | Ansi16 | No_color

let color_level =
  if Sys.getenv_opt "NO_COLOR" <> None then No_color
  else
    match Sys.getenv_opt "COLORTERM" with
    | Some ("truecolor" | "24bit") -> True_color
    | _ -> (
        match Sys.getenv_opt "TERM" with
        | Some term ->
            let contains needle =
              let n = String.length needle and h = String.length term in
              let rec go i =
                i + n <= h && (String.sub term i n = needle || go (i + 1))
              in
              go 0
            in
            if contains "256color" || contains "kitty" || contains "wezterm"
               || contains "ghostty" || contains "alacritty"
            then
              if contains "ghostty" then True_color else Ansi256
            else if term = "dumb" then No_color
            else Ansi16
        | None -> Ansi16)

(* xterm 256 palette (16..255) for Ansi256 quantization:
   nearest by CIE76 Lab distance (terminal_palette.rs). *)
let xterm_rgb index =
  if index < 232 then
    let n = index - 16 in
    let level = function 0 -> 0 | v -> 55 + (40 * v) in
    (level (n / 36), level (n / 6 mod 6), level (n mod 6))
  else
    let v = 8 + (10 * (index - 232)) in
    (v, v, v)

let lab (r, g, b) =
  let linear c =
    let c = float_of_int c /. 255. in
    if c <= 0.04045 then c /. 12.92
    else Float.pow ((c +. 0.055) /. 1.055) 2.4
  in
  let r = linear r and g = linear g and b = linear b in
  let x = (r *. 0.4124) +. (g *. 0.3576) +. (b *. 0.1805) in
  let y = (r *. 0.2126) +. (g *. 0.7152) +. (b *. 0.0722) in
  let z = (r *. 0.0193) +. (g *. 0.1192) +. (b *. 0.9505) in
  let f t =
    if t > 0.008856 then Float.pow t (1. /. 3.)
    else (7.787 *. t) +. (16. /. 116.)
  in
  let fx = f (x /. 0.95047) and fy = f y and fz = f (z /. 1.08883) in
  ( (116. *. fy) -. 16.,
    500. *. (fx -. fy),
    200. *. (fy -. fz) )

let quantize256 rgb =
  let target = lab rgb in
  let best = ref 16 and best_d = ref infinity in
  for i = 16 to 255 do
    let l, a, b = lab (xterm_rgb i) in
    let tl, ta, tb = target in
    let d =
      ((l -. tl) ** 2.) +. ((a -. ta) ** 2.) +. ((b -. tb) ** 2.)
    in
    if d < !best_d then begin
      best_d := d;
      best := i
    end
  done;
  !best

let parse_rgb text =
  match String.split_on_char ';' text |> List.map int_of_string_opt with
  | [ Some r; Some g; Some b ] -> (r, g, b)
  | _ -> (230, 230, 230)

(* named ANSI fallback for Ansi16: nearest basic hue *)
let ansi16_code (r, g, b) =
  let mx = max r (max g b) and mn = min r (min g b) in
  if mx - mn < 30 then if mx > 160 then "37" else "90"
  else if r = mx && g > b + 40 then "33"
  else if r = mx then "31"
  else if g = mx then "32"
  else if b = mx && r > g + 40 then "35"
  else if b = mx && g > r + 40 then "36"
  else "34"

let fg rgb text =
  match color_level with
  | No_color -> text
  | True_color -> fe_style ~fg:rgb text
  | Ansi256 ->
      "\027[38;5;" ^ string_of_int (quantize256 (parse_rgb rgb)) ^ "m"
      ^ text ^ "\027[0m"
  | Ansi16 -> "\027[" ^ ansi16_code (parse_rgb rgb) ^ "m" ^ text ^ "\027[0m"

let bg_rgb (r, g, b) text =
  match color_level with
  | No_color | Ansi16 -> text
  | True_color ->
      Printf.sprintf "\027[48;2;%d;%d;%dm%s\027[0m" r g b text
  | Ansi256 ->
      "\027[48;5;" ^ string_of_int (quantize256 (r, g, b)) ^ "m" ^ text
      ^ "\027[0m"

let accent = "99;168;248" (* style.rs dark accent #63A8F8 *)
let red = "224;108;96"
let green = "76;175;125"
let magenta = "198;120;221"
let cyan = "86;182;194"

let dim text =
  if color_level = No_color then text else "\027[2m" ^ text ^ "\027[0m"

let bold text =
  if color_level = No_color then text else "\027[1m" ^ text ^ "\027[0m"

let italic_dim text =
  if color_level = No_color then text else "\027[2;3m" ^ text ^ "\027[0m"

let strike_dim text =
  if color_level = No_color then text else "\027[2;9m" ^ text ^ "\027[0m"

(* user/composer/plan fill: unknown-bg fallback #444444 *)
let filled width text = bg_rgb (68, 68, 68) (fe_pad width text)

let home_relative directory =
  match Sys.getenv_opt "HOME" with
  | Some home
    when String.length directory >= String.length home
         && String.sub directory 0 (String.length home) = home ->
      "~"
      ^ String.sub directory (String.length home)
          (String.length directory - String.length home)
  | _ -> directory

(* ---------- state ---------- *)

let started = ref false
let shortcuts = ref false
let working_since = ref None
let all_settled : (string * string * string) list ref = ref []
let pager_open = ref false
let pager_offset = ref 0 (* lines from bottom; 0 = follow tail *)
let last_height = ref 24
let last_width = ref 80

(* reasoning-title sampling (status_indicator_widget.rs) *)
let sample_title = ref "Working"
let sample_outgoing : string option ref = ref None
let sample_next : float option ref = ref None
let header_started_at = ref 0.
let sample_is_reasoning = ref false

(* ---------- header ---------- *)

let header_lines ~width json =
  let version = fe_string "version" json in
  let directory = home_relative (fe_string "directory" json) in
  [
    "";
    fe_pad width
      ("  " ^ fg accent ">_ " ^ bold "OpenAI Codex"
      ^ dim (" (v" ^ version ^ ")"));
    fe_pad width (dim ("     " ^ fe_truncate (max 1 (width - 5)) directory));
    "";
    fe_pad width
      (dim "  To get started, describe a task or try one of these commands:");
    "";
    fe_pad width
      ("  /init" ^ dim " - create an AGENTS.md file with instructions for Codex");
    fe_pad width
      ("  /status"
      ^ dim " - show current session configuration and token usage");
    fe_pad width
      ("  /permissions" ^ dim " - choose what Codex is allowed to do");
    fe_pad width
      ("  /model"
      ^ dim " - choose what model and reasoning effort to use");
    fe_pad width
      ("  /review" ^ dim " - review my current changes and find issues");
    "";
  ]

let wrap_prefixed ~width ~first ~cont ~style text =
  let body_width = max 10 (width - 2) in
  let lines =
    String.split_on_char '\n' text
    |> List.concat_map (fun line ->
           if line = "" then [ "" ] else fe_wrap body_width line)
  in
  List.mapi
    (fun i line -> fe_pad width ((if i = 0 then first else cont) ^ style line))
    lines

(* ---------- tool detail parsing ---------- *)

let detail_fields detail =
  match Json.parse detail with
  | Ok (Json.Object fields) -> fields
  | _ -> []

let detail_string fields name =
  match List.assoc_opt name fields with
  | Some (Json.String s) -> s
  | _ -> ""

let tool_name_of text =
  match String.split_on_char '\n' text with h :: _ -> String.trim h | [] -> ""

let tool_output_of text =
  match String.split_on_char '\n' text with
  | _ :: rest -> rest
  | [] -> []

let is_exec name =
  List.mem name [ "shell"; "bash"; "exec"; "run"; "command" ]

let explore_kind name =
  match name with
  | "read" | "view" | "cat" -> Some "Read"
  | "grep" | "search" | "glob" | "find" -> Some "Search"
  | "list" | "ls" -> Some "List"
  | _ -> None

let explore_target name fields =
  let first_of names =
    List.find_map
      (fun n ->
        match detail_string fields n with "" -> None | s -> Some s)
      names
  in
  match explore_kind name with
  | Some "Read" ->
      Option.value
        (first_of [ "filePath"; "path"; "file"; "filename" ])
        ~default:name
  | Some "Search" ->
      let query =
        Option.value
          (first_of [ "pattern"; "query"; "regex" ])
          ~default:""
      in
      let path = first_of [ "path"; "directory"; "include" ] in
      if query = "" then name
      else
        query
        ^ (match path with Some p -> dim " in " ^ p | None -> "")
  | Some "List" ->
      Option.value (first_of [ "path"; "directory" ]) ~default:name
  | _ -> name

(* ---------- cells ---------- *)

let exec_lines ~width ~running name detail output =
  let fields = detail_fields detail in
  let command =
    match
      List.find_map
        (fun n ->
          match detail_string fields n with "" -> None | s -> Some s)
        [ "command"; "cmd"; "script" ]
    with
    | Some c -> c
    | None -> if detail <> "" && detail.[0] <> '{' then detail else name
  in
  let title = if running then "Running" else "Ran" in
  let bullet =
    if running then dim "•" else fg green (bold "•")
  in
  let head_prefix = bullet ^ " " ^ bold title ^ " " in
  let head_width = max 10 (width - fe_width head_prefix) in
  let logical = String.split_on_char '\n' command in
  let first_line = match logical with h :: _ -> h | [] -> "" in
  let rest_lines = match logical with _ :: r -> r | [] -> [] in
  let wrapped_first = fe_wrap head_width first_line in
  let head_shown = match wrapped_first with h :: _ -> h | [] -> "" in
  let overflow =
    (match wrapped_first with _ :: r -> r | [] -> [])
    |> List.concat_map (fe_wrap (max 10 (width - 4)))
  in
  let cont_all =
    overflow
    @ List.concat_map (fe_wrap (max 10 (width - 4))) rest_lines
  in
  let cont_shown, cont_hidden =
    if List.length cont_all <= 2 then (cont_all, 0)
    else
      ( List.filteri (fun i _ -> i < 2) cont_all,
        List.length cont_all - 2 )
  in
  let output_rows =
    output
    |> List.concat_map (fun line ->
           if line = "" then [ "" ] else fe_wrap (max 10 (width - 4)) line)
  in
  let shown, hidden =
    if List.length output_rows <= 3 then (output_rows, 0)
    else
      ( List.filteri (fun i _ -> i < 3) output_rows,
        List.length output_rows - 3 )
  in
  [ fe_pad width (head_prefix ^ head_shown) ]
  @ List.map (fun line -> fe_pad width (dim ("  │ " ^ line))) cont_shown
  @ (if cont_hidden > 0 then
       [
         fe_pad width
           (dim
              (Printf.sprintf "  │ … +%d line%s" cont_hidden
                 (if cont_hidden = 1 then "" else "s")));
       ]
     else [])
  @ (if output_rows = [] then
       if running then [] else [ fe_pad width (dim "  └ (no output)") ]
     else
       List.mapi
         (fun i line ->
           fe_pad width (dim ((if i = 0 then "  └ " else "    ") ^ line)))
         shown
       @
       if hidden > 0 then
         [
           fe_pad width
             (dim
                (Printf.sprintf "    +%d line%s (⌃t to view transcript)"
                   hidden
                   (if hidden = 1 then "" else "s")));
         ]
       else [])
  @ [ "" ]

let exploring_lines ~width ~running items =
  (* items: (title, target) with consecutive Read merged *)
  let merged =
    List.fold_left
      (fun acc (title, target) ->
        match (acc, title) with
        | (("Read", prev) :: rest), "Read" ->
            let names = String.split_on_char ',' prev |> List.map String.trim in
            if List.mem target names then acc
            else ("Read", prev ^ dim ", " ^ target) :: rest
        | _ -> (title, target) :: acc)
      [] items
    |> List.rev
  in
  let head =
    (if running then dim "•" else dim "•")
    ^ " "
    ^ bold (if running then "Exploring" else "Explored")
  in
  [ fe_pad width head ]
  @ List.mapi
      (fun i (title, target) ->
        fe_pad width
          (dim (if i = 0 then "  └ " else "    ")
          ^ fg accent title ^ " " ^ target))
      merged
  @ [ "" ]

let plan_lines ~width detail =
  let fields = detail_fields detail in
  let todos =
    match List.assoc_opt "todos" fields with
    | Some (Json.Array items) -> items
    | _ -> (
        match List.assoc_opt "steps" fields with
        | Some (Json.Array items) -> items
        | _ -> [])
  in
  let step_of item =
    match item with
    | Json.Object f ->
        let text =
          match
            List.find_map
              (fun n ->
                match List.assoc_opt n f with
                | Some (Json.String s) when s <> "" -> Some s
                | _ -> None)
              [ "content"; "step"; "text"; "title" ]
          with
          | Some s -> s
          | None -> ""
        in
        let status = detail_string f "status" in
        (text, status)
    | Json.String s -> (s, "")
    | _ -> ("", "")
  in
  let steps = List.map step_of todos |> List.filter (fun (t, _) -> t <> "") in
  [ fe_pad width (dim "• " ^ bold "Updated Plan") ]
  @ (if steps = [] then
       [ fe_pad width (dim "  └ " ^ italic_dim "(no steps provided)") ]
     else
       List.mapi
         (fun i (text, status) ->
           let marker, styled =
             match status with
             | "completed" | "complete" | "done" ->
                 ("✔ ", strike_dim text)
             | "in_progress" | "inProgress" | "active" ->
                 (fg accent (bold "□ "), fg accent (bold text))
             | _ -> (dim "□ ", dim text)
           in
           fe_pad width
             (dim (if i = 0 then "  └ " else "    ") ^ marker ^ styled))
         steps)
  @ [ "" ]

let patch_lines ~width detail output =
  let fields = detail_fields detail in
  let path =
    match
      List.find_map
        (fun n ->
          match detail_string fields n with "" -> None | s -> Some s)
        [ "filePath"; "path"; "file" ]
    with
    | Some p -> p
    | None -> "file"
  in
  let diff_text =
    let from_detail =
      List.find_map
        (fun n ->
          match detail_string fields n with "" -> None | s -> Some s)
        [ "diff"; "patch"; "newString"; "content" ]
    in
    match from_detail with
    | Some d -> d
    | None -> String.concat "\n" output
  in
  let lines = String.split_on_char '\n' diff_text in
  let added =
    List.length
      (List.filter
         (fun l -> String.length l > 0 && l.[0] = '+')
         lines)
  in
  let removed =
    List.length
      (List.filter
         (fun l -> String.length l > 0 && l.[0] = '-')
         lines)
  in
  let counts =
    "(" ^ fg green (Printf.sprintf "+%d" added) ^ " "
    ^ fg red (Printf.sprintf "-%d" removed) ^ ")"
  in
  let body =
    lines
    |> List.filter (fun l -> String.trim l <> "")
    |> List.mapi (fun i line ->
           let sign, content, style =
             if String.length line > 0 && line.[0] = '+' then
               ("+", String.sub line 1 (String.length line - 1), `Add)
             else if String.length line > 0 && line.[0] = '-' then
               ("-", String.sub line 1 (String.length line - 1), `Del)
             else (" ", line, `Ctx)
           in
           let rendered =
             Printf.sprintf "    %d %s%s" (i + 1) sign content
           in
           match style with
           | `Add -> bg_rgb (33, 58, 43) (fe_pad width (fg green rendered))
           | `Del -> bg_rgb (74, 34, 29) (fe_pad width (fg red rendered))
           | `Ctx -> fe_pad width rendered)
  in
  let shown, _hidden =
    if List.length body <= 10 then (body, 0)
    else (List.filteri (fun i _ -> i < 10) body, List.length body - 10)
  in
  [
    fe_pad width
      (dim "• " ^ bold "Edited" ^ " " ^ path ^ " " ^ counts);
  ]
  @ shown @ [ "" ]

let approval_lines ~width json =
  match Json.find "approval" json with
  | Some (Json.Object fields) ->
      let action = detail_string fields "action" in
      let resources =
        match List.assoc_opt "resources" fields with
        | Some (Json.Array items) ->
            List.filter_map
              (function Json.String s -> Some s | _ -> None)
              items
        | _ -> []
      in
      let target =
        match resources with r :: _ -> r | [] -> action
      in
      [
        fe_pad width
          (fg green "✔ " ^ "You " ^ bold "approved" ^ " codex to run "
          ^ dim target ^ " " ^ bold "this time");
        "";
      ]
  | _ -> []

let tool_lines ~width ~running (text, detail) =
  let name = tool_name_of text in
  let output = tool_output_of text in
  if is_exec name then exec_lines ~width ~running name detail output
  else if name = "todowrite" || name = "update_plan" || name = "plan" then
    plan_lines ~width detail
  else if
    List.mem name [ "edit"; "write"; "apply_patch"; "patch"; "multiedit" ]
  then patch_lines ~width detail output
  else
    (* generic tool cell *)
    let shown, hidden =
      if List.length output <= 3 then (output, 0)
      else
        ( List.filteri (fun i _ -> i < 3) output,
          List.length output - 3 )
    in
    [ fe_pad width (fg green (bold "•") ^ " " ^ bold name) ]
    @ List.mapi
        (fun i line ->
          fe_pad width (dim ((if i = 0 then "  └ " else "    ") ^ line)))
        shown
    @ (if hidden > 0 then
         [
           fe_pad width
             (dim
                (Printf.sprintf "    +%d lines (⌃t to view transcript)"
                   hidden));
         ]
       else [])
    @ [ "" ]

(* group consecutive exploring tools into one Explored cell *)
let entries_lines ~width ~running entries =
  let rec go acc = function
    | [] -> List.concat (List.rev acc)
    | ("tool", text, detail) :: rest
      when explore_kind (tool_name_of text) <> None ->
        let rec collect items = function
          | ("tool", t, d) :: r when explore_kind (tool_name_of t) <> None ->
              let name = tool_name_of t in
              collect
                (( Option.value (explore_kind name) ~default:"Run",
                   explore_target name (detail_fields d) )
                :: items)
                r
          | rest -> (List.rev items, rest)
        in
        let items, rest =
          collect
            [
              ( Option.value (explore_kind (tool_name_of text)) ~default:"Run",
                explore_target (tool_name_of text) (detail_fields detail) );
            ]
            rest
        in
        go (exploring_lines ~width ~running items :: acc) rest
    | (kind, text, detail) :: rest ->
        go (entry_lines ~width ~running (kind, text, detail) :: acc) rest
  and entry_lines ~width ~running (kind, text, detail) =
    let text = String.trim text in
    if text = "" && kind <> "tool" then []
    else
      match kind with
      | "user" ->
          let lines =
            wrap_prefixed ~width ~first:(bold (dim "› ")) ~cont:"  "
              ~style:(fun l -> l) text
          in
          filled width "" :: List.map (filled width) lines
          @ [ filled width ""; "" ]
      | "assistant" ->
          wrap_prefixed ~width ~first:(dim "• ") ~cont:"  "
            ~style:(fun l -> l) text
          @ [ "" ]
      | "reasoning" ->
          let body =
            if
              String.length text >= 9
              && String.sub text 0 9 = "Thinking:"
            then String.trim (String.sub text 9 (String.length text - 9))
            else text
          in
          wrap_prefixed ~width ~first:(dim "• ") ~cont:"  "
            ~style:italic_dim body
          @ [ "" ]
      | "error" ->
          let lines =
            String.split_on_char '\n' text
            |> List.concat_map (fun line ->
                   if line = "" then [ "" ]
                   else fe_wrap (max 10 (width - 2)) line)
          in
          List.mapi
            (fun i line ->
              fe_pad width (fg red ((if i = 0 then "■ " else "") ^ line)))
            lines
          @ [ "" ]
      | "tool" -> tool_lines ~width ~running (text, detail)
      | _ ->
          wrap_prefixed ~width ~first:(dim "• ") ~cont:"  "
            ~style:(fun l -> l) text
          @ [ "" ]
  in
  go [] entries

(* ---------- shimmer / working header ---------- *)

let blend (r1, g1, b1) (r2, g2, b2) alpha =
  let mix a b = int_of_float ((alpha *. float_of_int a) +. ((1. -. alpha) *. float_of_int b)) in
  (mix r1 r2, mix g1 g2, mix b1 b2)

(* summary_shimmer.rs: 600ms delay, 1s sweep / 4s interval,
   fade 0.1s, reveal 0.74s, soft edge 2 cols *)
let shimmer_header ~now ~elapsed_since_start text =
  if color_level <> True_color then dim text
  else
    let fg_rgb = (240, 240, 240) and bg_rgb' = (16, 16, 16) in
    let elapsed = elapsed_since_start in
    let outgoing = !sample_outgoing in
    match outgoing with
    | Some old when elapsed < 0.1 ->
        let alpha = 0.5 *. (1. -. (elapsed /. 0.1)) in
        let r, g, b = blend fg_rgb bg_rgb' alpha in
        fe_style ~fg:(Printf.sprintf "%d;%d;%d" r g b) old
    | _ ->
        let sweep_time, reveal =
          match outgoing with
          | Some _ ->
              (elapsed, min 1.0 ((1.08 *. elapsed /. 0.74) -. 0.08))
          | None -> (max 0. (elapsed -. 0.6), 1.0)
        in
        let sweep = min (mod_float sweep_time 4.0) 1.0 in
        let width = float_of_int (max 1 (fe_width text)) in
        let half = max (0.25 *. width) 3.0 in
        let travel = max (1.75 *. width) (width +. (2. *. half)) in
        let position = (sweep *. travel) -. half in
        let edge = reveal *. (width +. 2.0) in
        ignore now;
        let buf = Buffer.create 256 in
        let col = ref 0 in
        List.iter
          (fun (_cp, ch) ->
            let w = fe_width ch in
            let center = float_of_int !col +. (float_of_int w /. 2.) in
            let distance =
              min (abs_float (center -. position) /. half) 1.0
            in
            let intensity =
              0.5 *. (1. +. cos (Float.pi *. distance))
            in
            let opacity =
              max 0. (min 1. ((edge -. center) /. 2.0))
            in
            let alpha = (0.5 +. (0.5 *. intensity)) *. opacity in
            if opacity <= 0. then
              Buffer.add_string buf (String.make (max 1 w) ' ')
            else begin
              let r, g, b = blend fg_rgb bg_rgb' alpha in
              Buffer.add_string buf
                (fe_style ~fg:(Printf.sprintf "%d;%d;%d" r g b) ch)
            end;
            col := !col + w)
          (fe_codepoints text);
        Buffer.contents buf

let reasoning_title live =
  (* last usable line of the live reasoning entry *)
  let reasoning =
    List.filter_map
      (function
        | "reasoning", text, _ -> Some text
        | _ -> None)
      live
  in
  match List.rev reasoning with
  | [] -> None
  | text :: _ ->
      let lines = String.split_on_char '\n' text |> List.rev in
      List.find_map
        (fun line ->
          let line = String.trim line in
          let line =
            if
              String.length line >= 9
              && String.sub line 0 9 = "Thinking:"
            then String.trim (String.sub line 9 (String.length line - 9))
            else line
          in
          let stripped =
            let rec strip s =
              if String.length s > 0 && s.[0] = '#' then
                strip (String.sub s 1 (String.length s - 1))
              else String.trim s
            in
            strip line
          in
          if
            stripped = "" || stripped = "*" || stripped = "<"
            || (String.length stripped >= 4
                && String.sub stripped 0 4 = "<!--")
          then None
          else
            let cleaned =
              (* **bold**rest -> boldrest *)
              let buf = Buffer.create (String.length stripped) in
              let i = ref 0 in
              while !i < String.length stripped do
                if
                  !i + 1 < String.length stripped
                  && stripped.[!i] = '*' && stripped.[!i + 1] = '*'
                then i := !i + 2
                else begin
                  Buffer.add_char buf stripped.[!i];
                  incr i
                end
              done;
              Buffer.contents buf
            in
            Some cleaned)
        lines

let update_sample ~now ~running live =
  if not running then begin
    sample_title := "Working";
    sample_outgoing := None;
    sample_next := None;
    sample_is_reasoning := false;
    header_started_at := now
  end
  else
    match reasoning_title live with
    | None ->
        if !sample_is_reasoning then begin
          (* keep last reasoning title through tool phase *)
          ()
        end
        else if !sample_title <> "Working" then begin
          sample_title := "Working";
          sample_outgoing := None;
          header_started_at := now
        end
    | Some title ->
        if color_level <> True_color then begin
          (* no sampling without palette: immediate *)
          if title <> !sample_title then header_started_at := now;
          sample_title := title;
          sample_is_reasoning := true;
          sample_outgoing := None
        end
        else begin
          let due =
            match !sample_next with Some t -> t | None -> now
          in
          if now >= due then begin
            let late = mod_float (now -. due) 3.5 in
            sample_next := Some (now +. 3.5 -. late);
            if title <> !sample_title then begin
              sample_outgoing := Some !sample_title;
              sample_title := title;
              header_started_at := now
            end;
            sample_is_reasoning := true
          end
        end

let elapsed_text seconds =
  let s = int_of_float seconds in
  if s < 60 then Printf.sprintf "%ds" s
  else if s < 3600 then Printf.sprintf "%dm %02ds" (s / 60) (s mod 60)
  else
    Printf.sprintf "%dh %02dm %02ds" (s / 3600) (s mod 3600 / 60)
      (s mod 60)

(* ---------- pending preview / context ---------- *)

let pending_lines ~width json =
  let items =
    match Json.find "pendingTexts" json with
    | Some (Json.Array arr) ->
        List.filter_map
          (function
            | Json.Object f ->
                Some (detail_string f "text", detail_string f "delivery")
            | _ -> None)
          arr
    | _ -> []
  in
  let steers = List.filter (fun (_, d) -> d = "steer") items in
  let queued = List.filter (fun (_, d) -> d <> "steer") items in
  let section title hint entries style =
    if entries = [] then []
    else
      [ fe_pad width (dim "• " ^ title ^ hint) ]
      @ List.concat_map
          (fun (text, _) ->
            let lines =
              String.split_on_char '\n' text
              |> List.concat_map (fe_wrap (max 10 (width - 4)))
            in
            let shown =
              if List.length lines <= 3 then lines
              else List.filteri (fun i _ -> i < 3) lines @ [ "…" ]
            in
            List.mapi
              (fun i line ->
                fe_pad width
                  (dim (if i = 0 then "  ↳ " else "    ") ^ style line))
              shown)
          entries
      @ [ "" ]
  in
  section "Messages to be submitted after next tool call"
    (dim " (press " ^ bold "esc" ^ dim " to interrupt and send immediately)")
    steers dim
  @ section "Queued follow-up inputs" "" queued italic_dim
  @
  if queued <> [] then
    [ fe_pad width (dim "    shift+← edit last queued message"); "" ]
  else []

let context_left json =
  let used = fe_int "contextUsed" json in
  let limit = fe_int "contextLimit" json in
  if limit <= 12000 then None
  else
    let effective = limit - 12000 in
    let used' = max 0 (used - 12000) in
    let remaining = max 0 (effective - used') in
    let percent =
      int_of_float
        (Float.round
           (max 0.
              (min 100.
                 (100. *. float_of_int remaining
                  /. float_of_int effective))))
    in
    Some percent

(* ---------- pager ---------- *)

let pager_lines ~width ~height json live =
  let body_height = max 1 (height - 5) in
  let all =
    entries_lines ~width ~running:false !all_settled
    @ entries_lines ~width ~running:true live
  in
  let total = List.length all in
  let max_offset = max 0 (total - body_height) in
  if !pager_offset > max_offset then pager_offset := max_offset;
  if !pager_offset < 0 then pager_offset := 0;
  let start = max 0 (total - body_height - !pager_offset) in
  let body =
    List.filteri (fun i _ -> i >= start && i < start + body_height) all
  in
  let body =
    body
    @ List.init (max 0 (body_height - List.length body)) (fun _ -> "")
  in
  let title = "/ T R A N S C R I P T /" in
  let rule =
    let buf = Buffer.create width in
    while Buffer.length buf < width do
      Buffer.add_string buf "/ "
    done;
    String.sub (Buffer.contents buf) 0 width
  in
  let header =
    dim
      (title
      ^ String.sub rule (min (String.length title) width)
          (max 0 (width - String.length title)))
  in
  ignore json;
  let status, hints =
    if !pager_offset > 0 then
      (fe_pad width (" " ^ bold "end" ^ dim " latest"), [ ""; "" ])
    else
      ( fe_pad width (" " ^ dim "ctrl+space select"),
        [
          fe_pad width
            (dim " ↑/↓ to scroll · pgup/pgdn to page · home/end to jump");
          fe_pad width
            (dim " q close · esc browse prompts");
        ] )
  in
  [ fe_pad width header ] @ body @ [ ""; status ] @ hints

(* ---------- render ---------- *)

let render json =
  let width = max 20 (fe_int "width" json) in
  let height = max 10 (fe_int "height" json) in
  last_width := width;
  last_height := height;
  if fe_bool "reset" json then begin
    started := false;
    all_settled := []
  end;
  let settled_entries = fe_entries_detail "settled" json in
  all_settled := !all_settled @ settled_entries;
  let live = fe_entries_detail "live" json in
  let running = fe_bool "running" json in
  let now =
    match Json.find "now" json with
    | Some (Json.Number n) ->
        float_of_string_opt n |> Option.value ~default:0.
    | _ -> 0.
  in
  if !pager_open then
    {
      settled = [];
      live = [];
      footer = pager_lines ~width ~height json live;
      cursor_row = 0;
      cursor_col = 0;
    }
  else begin
    let header =
      if !started then []
      else begin
        started := true;
        header_lines ~width json
      end
    in
    let settled =
      header @ entries_lines ~width ~running:false settled_entries
    in
    let live_lines = entries_lines ~width ~running live in
    (match (running, !working_since) with
     | true, None ->
         working_since := Some now;
         header_started_at := now
     | false, _ -> working_since := None
     | _ -> ());
    update_sample ~now ~running live;
    let working =
      if running then
        let elapsed =
          match !working_since with
          | Some since -> elapsed_text (now -. since)
          | None -> "0s"
        in
        let bullet =
          if color_level = True_color then fg accent "•"
          else if int_of_float (now /. 0.6) mod 2 = 0 then "•"
          else dim "◦"
        in
        let title =
          shimmer_header ~now
            ~elapsed_since_start:(now -. !header_started_at)
            !sample_title
        in
        [
          fe_pad width
            (bullet ^ " " ^ title ^ " " ^ dim ("(" ^ elapsed ^ " • ")
            ^ bold "esc" ^ dim " to interrupt)");
          "";
        ]
      else []
    in
    let overlay =
      if !shortcuts then
        [
          fe_pad width (bold "Keyboard shortcuts");
          fe_pad width (dim "  enter" ^ "  submit (steer while running)");
          fe_pad width (dim "  tab" ^ "  queue message while running");
          fe_pad width (dim "  esc" ^ "  interrupt / edit previous message");
          fe_pad width (dim "  ctrl+c" ^ "  interrupt / quit");
          fe_pad width (dim "  ctrl+t" ^ "  transcript pager");
          fe_pad width (dim "  /opencode" ^ "  back to opencode frontend");
          "";
        ]
      else []
    in
    let input = fe_string "input" json in
    let shell = fe_bool "shell" json in
    let inner = max 10 (width - 3) in
    let logical =
      if input = "" then [ "" ]
      else
        String.split_on_char '\n' input
        |> List.concat_map (fun line ->
               if line = "" then [ "" ] else fe_wrap inner line)
    in
    let max_rows = 6 in
    let shown_rows, hidden_above =
      let n = List.length logical in
      if n <= max_rows then (logical, false)
      else (List.filteri (fun i _ -> i >= n - max_rows) logical, true)
    in
    let prompt_glyph =
      if shell then fg "255;135;135" (bold "!") else bold "›"
    in
    let composer_rows =
      List.mapi
        (fun i line ->
          let prefix =
            if i = 0 && not hidden_above then prompt_glyph ^ " " else "  "
          in
          let body =
            if input = "" then dim "Ask Codex to do anything" else line
          in
          filled width (prefix ^ body))
        shown_rows
    in
    let composer = filled width "" :: composer_rows @ [ filled width "" ] in
    let pending = pending_lines ~width json in
    let approval = approval_lines ~width json in
    let cursor_row =
      List.length working + List.length pending + List.length approval
      + List.length overlay + 1
      + (List.length shown_rows - 1)
    in
    let cursor_col =
      if input = "" then 2
      else
        let last = List.nth shown_rows (List.length shown_rows - 1) in
        2 + fe_width last
    in
    let pending_count = fe_int "pending" json in
    let left =
      if fe_bool "exitArmed" json then bold "ctrl+c" ^ dim " again to quit"
      else if running && input <> "" then
        bold "tab" ^ dim " to queue message"
      else if running then bold "esc" ^ dim " to interrupt"
      else if pending_count > 0 then
        dim (string_of_int pending_count ^ " queued · ")
        ^ bold "?" ^ dim " for shortcuts"
      else bold "?" ^ dim " for shortcuts"
    in
    let context =
      match context_left json with
      | Some percent -> dim (Printf.sprintf " · %d%% context left" percent)
      | None -> ""
    in
    let right =
      fg cyan (fe_string "model" json)
      ^ dim " · "
      ^ fg green (home_relative (fe_string "directory" json))
      ^ context
    in
    let footer_line =
      let left_w = fe_width left and right_w = fe_width right in
      let gap = max 1 (width - 4 - left_w - right_w) in
      fe_pad width ("  " ^ left ^ String.make gap ' ' ^ right ^ "  ")
    in
    {
      settled;
      live = live_lines;
      footer =
        working @ pending @ approval @ overlay @ composer @ [ footer_line ];
      cursor_row;
      cursor_col;
    }
  end

let () =
  serve_frontend ~name:"codex"
    ~exit_slashes:[ "opencode"; "codex-skin"; "codex-off" ]
    ~keys:[ "ctrl+t"; "ctrl+p" ] ~render
    ~on_key:(fun key _ ->
      let page = max 1 (!last_height - 5) in
      match key with
      | "ctrl+t" ->
          if !pager_open then begin
            pager_open := false;
            "unmodal"
          end
          else begin
            pager_open := true;
            pager_offset := 0;
            "modal"
          end
      | "ctrl+p" ->
          shortcuts := not !shortcuts;
          "repaint"
      | "up" | "k" ->
          pager_offset := !pager_offset + 1;
          "repaint"
      | "down" | "j" ->
          pager_offset := max 0 (!pager_offset - 1);
          "repaint"
      | "pageup" ->
          pager_offset := !pager_offset + page;
          "repaint"
      | "pagedown" | " " ->
          pager_offset := max 0 (!pager_offset - page);
          "repaint"
      | "ctrl+u" ->
          pager_offset := !pager_offset + ((page + 1) / 2);
          "repaint"
      | "ctrl+d" ->
          pager_offset := max 0 (!pager_offset - ((page + 1) / 2));
          "repaint"
      | "home" ->
          pager_offset := 1_000_000;
          "repaint"
      | "end" ->
          pager_offset := 0;
          "repaint"
      | "q" | "ctrl+c" | "esc" ->
          pager_open := false;
          "unmodal"
      | _ -> "repaint")
