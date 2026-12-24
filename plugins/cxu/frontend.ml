(* split-view frontend renderer: the plugin's own layout
   process. It owns ALL split rendering -- pane geometry,
   separator, other-pane header/status, transcript-tail
   wrapping and slicing, frame composition. The host is a
   generic frame client: it sends the terminal size,
   direction/ratio/scroll, its live pane's rendered lines
   (at the size this renderer last requested) and the other
   session's raw tail lines/title/status, and paints the
   full-frame lines returned here. *)
open Plugin_sdk

let spinner_frames =
  [| "⠋"; "⠙"; "⠹"; "⠸"; "⠼"; "⠴"; "⠦"; "⠧"; "⠇"; "⠏" |]

let spinner_frame frame =
  let n = Array.length spinner_frames in
  spinner_frames.(((frame mod n) + n) mod n)

(* Pane rectangles: (main x,y,w,h), (other x,y,w,h). The
   separator column/row sits between them. *)
let geometry ~width ~height ~direction ~ratio =
  let ratio = max 20 (min 80 ratio) in
  match direction with
  | "left" ->
      let main_w = max 10 ((width - 1) * ratio / 100) in
      let other_w = max 10 (width - 1 - main_w) in
      ( (other_w + 1, 0, width - other_w - 1, height),
        (0, 0, other_w, height) )
  | "down" ->
      let main_h = max 5 ((height - 1) * ratio / 100) in
      ((0, 0, width, main_h), (0, main_h + 1, width, height - main_h - 1))
  | "up" ->
      let main_h = max 5 ((height - 1) * ratio / 100) in
      let other_h = max 5 (height - 1 - main_h) in
      ( (0, other_h + 1, width, height - other_h - 1),
        (0, 0, width, other_h) )
  | _ ->
      (* right *)
      let main_w = max 10 ((width - 1) * ratio / 100) in
      ((0, 0, main_w, height), (main_w + 1, 0, width - main_w - 1, height))

(* pad/truncate to exactly [width] cells (ANSI in main-pane
   lines passes through; width counts visible cells) *)
let pad width line =
  if fe_width line <= width then fe_pad width line
  else begin
    let buf = Buffer.create (String.length line) in
    let used = ref 0 in
    let i = ref 0 in
    while !i < String.length line && !used < width do
      if line.[!i] = '\027' && !i + 1 < String.length line
         && line.[!i + 1] = '['
      then begin
        let start = !i in
        i := !i + 2;
        while !i < String.length line
              && not (line.[!i] >= '@' && line.[!i] <= '~')
        do incr i done;
        if !i < String.length line then incr i;
        Buffer.add_string buf (String.sub line start (!i - start))
      end
      else begin
        let rest = String.sub line !i (String.length line - !i) in
        match fe_codepoints rest with
        | (cp, ch) :: _ ->
            let cw = fe_cp_width cp in
            if !used + cw <= width then begin
              Buffer.add_string buf ch;
              used := !used + cw
            end;
            i := !i + String.length ch
        | [] -> i := String.length line
      end
    done;
    fe_pad width (Buffer.contents buf)
  end

let take_last n lines =
  let excess = List.length lines - n in
  if excess <= 0 then lines
  else
    let rec drop k = function
      | [] -> []
      | _ :: rest when k > 0 -> drop (k - 1) rest
      | kept -> kept
    in
    drop excess lines

(* Word-aware wrap matching the host transcript wrap: break at
   the last space that fits, hard-split long words. *)
let wrap_line width line =
  if width <= 0 then [ line ]
  else if line = "" then [ "" ]
  else fe_wrap width line

let style ~enabled ?fg ?bg text =
  if (not enabled) || text = "" then text
  else
    let params =
      (match fg with Some fg -> [ "38;2;" ^ fg ] | None -> [])
      @ match bg with Some bg -> [ "48;2;" ^ bg ] | None -> []
    in
    match params with
    | [] -> text
    | _ -> "\027[" ^ String.concat ";" params ^ "m" ^ text ^ "\027[0m"

let other_lines json ~width ~height =
  let colors =
    match Json.find "colors" json with Some colors -> colors | None -> json
  in
  let enabled = fe_bool "colorEnabled" json in
  let spinner =
    if fe_bool "minimalUi" json then "⋯"
    else spinner_frame (fe_int "otherFrame" json)
  in
  let scroll = fe_int "scroll" json in
  let header =
    style ~enabled ~fg:(fe_string "muted" colors)
      ~bg:(fe_string "raised" colors)
      (pad width
         (" "
         ^ (if fe_bool "otherRunning" json then "\u{25cf} "
            else "\u{25cb} ")
         ^ fe_string "otherTitle" json
         ^ (if fe_bool "otherRunning" json then "  " ^ spinner else "")
         ^ if scroll > 0 then
             Printf.sprintf "  ↑%d (alt+pgdn bottom)" scroll
           else "  (click/F6 focus · F8 maximize · alt+←→ resize)"))
  in
  let status_line =
    match Json.find "otherStatus" json with
    | Some (Json.String status) when height >= 3 ->
        [
          style ~enabled ~fg:(fe_string "base" colors)
            (pad width (" " ^ spinner ^ " " ^ status));
        ]
    | _ -> []
  in
  let body_height = max 0 (height - 1 - List.length status_line) in
  let body =
    let rec collect acc count = function
      | [] -> acc
      | line :: rest ->
          if count >= body_height then acc
          else
            let rows =
              wrap_line (max 1 (width - 1)) line
              |> List.map (fun row -> pad width (" " ^ row))
            in
            collect (rows :: acc) (count + List.length rows) rest
    in
    collect [] 0
      (List.filteri
         (fun i _ -> i >= scroll)
         (List.rev (fe_strings "otherLines" json)))
    |> List.concat |> take_last body_height
  in
  let lines = header :: body @ status_line in
  lines
  @ List.init (max 0 (height - List.length lines)) (fun _ -> pad width "")

let render json =
  let width = max 1 (fe_int "width" json) in
  let height = max 1 (fe_int "height" json) in
  let (mx, my, mw, mh), (ox, oy, ow, oh) =
    geometry ~width ~height
      ~direction:(fe_string "direction" json)
      ~ratio:(fe_int "ratio" json)
  in
  let main_lines = fe_strings "mainLines" json in
  let other = other_lines json ~width:ow ~height:oh in
  let colors =
    match Json.find "colors" json with Some colors -> colors | None -> json
  in
  let enabled = fe_bool "colorEnabled" json in
  let separator_v =
    style ~enabled ~fg:(fe_string "border" colors) "│"
  in
  let nth lines i = Option.value (List.nth_opt lines i) ~default:"" in
  let lines =
    List.init height (fun y ->
        if ow = width then
          (* horizontal split *)
          if y >= my && y < my + mh then pad width (nth main_lines (y - my))
          else if y >= oy && y < oy + oh then pad width (nth other (y - oy))
          else
            style ~enabled ~fg:(fe_string "border" colors)
              (String.make width '-')
        else
          let left, right =
            if mx = 0 then (main_lines, other) else (other, main_lines)
          in
          let left_w = if mx = 0 then mw else ow in
          let right_w = if mx = 0 then ow else mw in
          pad left_w (nth left y)
          ^ separator_v
          ^ pad right_w (nth right y))
  in
  Json.Object
    [
      ( "lines",
        Json.Array (List.map (fun line -> Json.String line) lines) );
      ("mainWidth", Json.Number (string_of_int mw));
      ("mainHeight", Json.Number (string_of_int mh));
      ( "otherRect",
        Json.Array
          (List.map
             (fun n -> Json.Number (string_of_int n))
             [ ox; oy; ow; oh ]) );
    ]

let () = serve_layout ~name:"split-view" ~render
