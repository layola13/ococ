(* layout-markers TUI plugin for ococ
   Shows colored blocks at screen corners and middle positions.
   Top row:    LT (red)    MT (yellow)    RT (magenta)
   Middle row: ML (green)  CENTER (white/blue) MR (cyan)
   Bottom row: LB (blue)   MB (bright yellow)  RB (bright green)

   Feature: /layout-markers toggles marker visibility.
*)

let emit json =
  output_string stdout (Json.to_string json ^ "\n");
  flush stdout

let string_field name json =
  match Json.find name json with Some (Json.String s) -> Some s | _ -> None

let int_field name json default =
  match Json.find name json with
  | Some (Json.Number n) -> (match int_of_string_opt n with Some v -> v | None -> default)
  | Some (Json.String n) -> (match int_of_string_opt n with Some v -> v | None -> default)
  | _ -> default

let ansi code text = "\027[" ^ code ^ "m" ^ text ^ "\027[0m"
let block code label = ansi code ("■ " ^ label)

(* visible length ignoring ANSI SGR escapes and counting UTF-8 codepoints *)
let visible_len s =
  let n = String.length s in
  let rec loop i count in_esc =
    if i >= n then count
    else
      let c = s.[i] in
      if in_esc then loop (i + 1) count (c <> 'm')
      else if c = '\027' then loop (i + 1) count true
      else
        let len =
          let code = Char.code c in
          if code < 0x80 then 1
          else if code < 0xE0 then 2
          else if code < 0xF0 then 3
          else 4
        in
        loop (i + len) (count + 1) false
  in
  loop 0 0 false

let pad3 width left mid right =
  let l = visible_len left in
  let m = visible_len mid in
  let r = visible_len right in
  if width <= l + m + r + 2 then left ^ " " ^ mid ^ " " ^ right
  else
    let total = width - l - m - r in
    let left_gap = total / 2 in
    let right_gap = total - left_gap in
    left ^ String.make left_gap ' ' ^ mid ^ String.make right_gap ' ' ^ right

let read_tty_size () =
  (* Prefer real tty size; slot_render width from host may be sidebar width. *)
  let try_cmd cmd =
    try
      let ic = Unix.open_process_in cmd in
      let line = try input_line ic with End_of_file -> "" in
      ignore (Unix.close_process_in ic);
      line
    with _ -> ""
  in
  let parse_two line =
    match String.split_on_char ' ' (String.trim line) |> List.filter (( <> ) "") with
    | [ rows; cols ] -> (
        match (int_of_string_opt rows, int_of_string_opt cols) with
        | Some r, Some c -> Some (r, c)
        | _ -> None)
    | _ -> None
  in
  let from_stty = parse_two (try_cmd "stty size </dev/tty 2>/dev/null") in
  let from_tput () =
    let cols = try_cmd "tput cols </dev/tty 2>/dev/null" |> String.trim in
    let lines = try_cmd "tput lines </dev/tty 2>/dev/null" |> String.trim in
    match (int_of_string_opt lines, int_of_string_opt cols) with
    | Some r, Some c -> Some (r, c)
    | _ -> None
  in
  match from_stty with
  | Some rc -> Some rc
  | None -> from_tput ()

let detect_width fallback =
  match read_tty_size () with
  | Some (_, cols) when cols > 10 -> cols
  | _ -> fallback

let slot_texts_for width =
  let w = max 20 width in
  let top =
    pad3 w
      (block "1;31" "LT")   (* red - left top *)
      (block "1;33" "MT")   (* yellow - middle top *)
      (block "1;35" "RT")   (* magenta - right top *)
  in
  let mid =
    pad3 w
      (block "1;32" "ML")   (* green - middle left *)
      (block "1;37;44" " CENTER ") (* white on blue - center *)
      (block "1;36" "MR")   (* cyan - middle right *)
  in
  let bottom =
    pad3 w
      (block "1;34" "LB")   (* blue - left bottom *)
      (block "1;93" "MB")   (* bright yellow - middle bottom *)
      (block "1;92" "RB")   (* bright green - right bottom *)
  in
  [
    ("prepend", "app", top);
    ("append", "app", bottom);
    ("prepend", "session.composer.top", mid);
    ("prepend", "home.footer", mid);
  ]

let slot_texts_json ~visible width =
  if not visible then Json.Array []
  else
    Json.Array
      (List.map
         (fun (placement, path, text) ->
           Json.Object
             [
               ("placement", Json.String placement);
               ("path", Json.String path);
               ("text", Json.String text);
             ])
         (slot_texts_for width))

let commands_json =
  Json.Array
    [
      Json.Object
        [
          ("key", Json.String "layout-markers.toggle");
          ("id", Json.String "layout-markers.toggle");
          ("title", Json.String "Toggle layout markers");
          ("description", Json.String "Show/hide the 9 colored layout marker blocks");
          ("slash", Json.String "layout-markers");
        ];
    ]

let ready ~visible width =
  emit
    (Json.Object
       [
         ("type", Json.String "ready");
         ("id", Json.String "layout-markers");
         ("commands", commands_json);
         ("bindings", Json.Array []);
         ("modes", Json.Array []);
         ("toasts", Json.Array [ Json.Object [ ("message", Json.String "layout-markers loaded (9 markers). Use /layout-markers to toggle.") ] ]);
         ("slots", Json.Array [
            Json.String "prepend:app";
            Json.String "append:app";
            Json.String "prepend:session.composer.top";
            Json.String "prepend:home.footer";
          ]);
         ("slotTexts", slot_texts_json ~visible width);
         ("pages", Json.Array []);
       ])

let () =
  let width = detect_width 100 in
  let visible = ref true in
  ready ~visible:!visible width;
  let rec loop last_width =
    match input_line stdin with
    | exception End_of_file -> ()
    | line -> (
        match Json.parse line with
        | Error _ -> loop last_width
        | Ok json -> (
            match string_field "type" json with
            | Some "slot_render" ->
                (* Ignore host-provided width (can be sidebar width); use real tty width. *)
                let width = detect_width last_width in
                emit
                  (Json.Object
                     [
                       ("type", Json.String "slot_render_result");
                       ("slotTexts", slot_texts_json ~visible:!visible width);
                     ]);
                loop width
            | Some "dispatch" ->
                let id = Option.value (string_field "id" json) ~default:"" in
                let width = detect_width last_width in
                if id = "layout-markers.toggle" || id = "layout-markers" then begin
                  visible := not !visible;
                  let msg = if !visible then "layout markers: shown" else "layout markers: hidden" in
                  emit
                    (Json.Object
                       [
                         ("type", Json.String "dispatch_result");
                         ("toasts", Json.Array [ Json.Object [ ("message", Json.String msg) ] ]);
                         ("slotTexts", slot_texts_json ~visible:!visible width);
                       ]);
                  loop width
                end else begin
                  emit
                    (Json.Object
                       [
                         ("type", Json.String "dispatch_result");
                         ("error", Json.String ("Unknown command: " ^ id));
                         ("toasts", Json.Array []);
                         ("slotTexts", slot_texts_json ~visible:!visible width);
                       ]);
                  loop width
                end
            | Some "cleanup" ->
                emit (Json.Object [ ("type", Json.String "cleanup_result") ]);
                ()
            | _ -> loop last_width))
  in
  loop width
