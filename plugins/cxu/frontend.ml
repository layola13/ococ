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
   separator column/row sits between them. Every size is
   clamped into the frame: on a tiny terminal panes shrink
   to zero rather than going negative or past the edge,
   and the two panes plus separator always sum to the
   frame size. Minimum pane sizes (10 cols / 5 rows) only
   apply when both panes can have them. *)
let geometry ~width ~height ~direction ~ratio =
  let width = max 0 width and height = max 0 height in
  let ratio = max 20 (min 80 ratio) in
  let split_size total minimum =
    let avail = max 0 (total - 1) in
    let desired = avail * ratio / 100 in
    let main =
      if avail >= 2 * minimum then
        max minimum (min (avail - minimum) desired)
      else max 0 (min avail desired)
    in
    (main, avail - main)
  in
  match direction with
  | "left" ->
      let main_w, other_w = split_size width 10 in
      ( (other_w + 1, 0, main_w, height),
        (0, 0, other_w, height) )
  | "down" ->
      let main_h, other_h = split_size height 5 in
      ((0, 0, width, main_h), (0, main_h + 1, width, other_h))
  | "up" ->
      let main_h, other_h = split_size height 5 in
      ( (0, other_h + 1, width, main_h),
        (0, 0, width, other_h) )
  | _ ->
      (* right *)
      let main_w, other_w = split_size width 10 in
      ((0, 0, main_w, height), (main_w + 1, 0, other_w, height))

(* pad/truncate to exactly [width] cells (ANSI in main-pane
   lines passes through; width counts visible cells) *)
let pad width line =
  let width = max 0 width in
  if width = 0 then ""
  else if fe_width line <= width then fe_pad width line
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

let style ~enabled ?fg ?bg ?(bold = false) text =
  if (not enabled) || text = "" then text
  else
    let params =
      (if bold then [ "1" ] else [])
      @ (match fg with Some fg -> [ "38;2;" ^ fg ] | None -> [])
      @ match bg with Some bg -> [ "48;2;" ^ bg ] | None -> []
    in
    match params with
    | [] -> text
    | _ -> "\027[" ^ String.concat ";" params ^ "m" ^ text ^ "\027[0m"


(* Header copy follows the shared cxu locale store
   (docs/I18N.md): OPENCODE_LOCALE, else cxu-lang.json in
   the config dir, aliases tc/zh-Hant/zh-HK -> zh-TW and
   cn/zh-Hans/zh-CN -> zh, unsupported -> en. The renderer
   binary does not link cxu_lang_common (build.sh), so the
   few header strings live here. *)
let locale () =
  let normalize raw =
    match String.lowercase_ascii (String.trim raw) with
    | "tc" | "zh-hant" | "zh-hk" | "zh-tw" -> "zh-TW"
    | "cn" | "zh-hans" | "zh-cn" | "zh" -> "zh"
    | "en" | "ja" | "ko" | "vi" | "de" | "fr" | "es" | "pt" as
      code ->
        code
    | other -> (
        match String.index_opt other '-' with
        | Some index -> (
            match String.sub other 0 index with
            | "en" | "ja" | "ko" | "vi" | "de" | "fr" | "es"
            | "pt" as code ->
                code
            | _ -> "en")
        | None -> "en")
  in
  match Sys.getenv_opt "OPENCODE_LOCALE" with
  | Some raw when raw <> "" -> normalize raw
  | _ -> (
      let path =
        match Sys.getenv_opt "CXU_LANG_STORE" with
        | Some path when path <> "" -> path
        | _ ->
            Filename.concat (Split_common.config_dir ())
              "cxu-lang.json"
      in
      try
        let ic = open_in_bin path in
        let text =
          really_input_string ic (in_channel_length ic)
        in
        close_in ic;
        match Json.parse text with
        | Ok json -> (
            match Json.find "locale" json with
            | Some (Json.String raw) -> normalize raw
            | _ -> "en")
        | Error _ -> "en"
      with _ -> "en")

(* focus, maximize, restore, close, resize, bottom:
   short verb forms of cxu's splitView.* strings, so the
   hint fits beside a truncated title *)
let header_strings = function
  | "zh" -> ("聚焦", "最大化", "恢复", "关闭", "调整大小", "到底部")
  | "zh-TW" -> ("聚焦", "最大化", "恢複", "關閉", "調整大小", "到底部")
  | "ja" ->
      ("フォーカス", "最大化", "復元", "閉じる", "リサイズ", "最下部")
  | "ko" -> ("포커스", "최대화", "복원", "닫기", "크기 조정", "맨 아래")
  | "vi" ->
      ("tiêu điểm", "Phóng to", "Khôi phục", "Đóng",
       "đổi kích thước", "xuống cuối")
  | "de" ->
      ( "Fokus", "Maximieren", "Wiederherstellen", "Schließen",
        "Größe ändern", "ans Ende" )
  | "fr" ->
      ( "focus", "Agrandir", "Restaurer", "Fermer",
        "redimensionner", "en bas" )
  | "es" ->
      ( "enfocar", "Maximizar", "Restaurar", "Cerrar",
        "redimensionar", "al final" )
  | "pt" ->
      ( "foco", "Maximizar", "Restaurar", "Fechar",
        "redimensionar", "ao fim" )
  | _ -> ("focus", "Maximize", "Restore", "Close", "resize", "bottom")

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
  (* Focused/maximized: explicit frame fields win, else
     the stored layout (only when it is on and its
     direction matches this frame, so a stale layout from
     a previous split cannot highlight this one). *)
  let stored = Split_common.read_state () in
  let stored_applies =
    stored.Split_common.on
    && stored.Split_common.direction
       = fe_string "direction" json
  in
  let focused =
    if Json.find "otherFocused" json <> None then
      fe_bool "otherFocused" json
    else if Json.find "focused" json <> None then
      fe_bool "focused" json
      || fe_string "focused" json = "other"
    else stored_applies && stored.Split_common.focused = "other"
  in
  let maximized =
    if Json.find "maximized" json <> None then
      fe_bool "maximized" json
    else stored_applies && stored.Split_common.maximized
  in
  let focus_s, maximize_s, restore_s, close_s, resize_s, bottom_s =
    header_strings (locale ())
  in
  let hint =
    if scroll > 0 then
      Printf.sprintf "  ↑%d (alt+pgdn %s)" scroll bottom_s
    else
      Printf.sprintf "  (click/F6 %s · F8 %s · %s · alt+←→ %s)"
        focus_s
        (if maximized then restore_s else maximize_s)
        close_s resize_s
  in
  let short_hint =
    if scroll > 0 then hint
    else
      Printf.sprintf "  (F8 %s · %s)"
        (if maximized then restore_s else maximize_s)
        close_s
  in
  let prefix =
    " "
    ^ (if fe_bool "otherRunning" json then "\u{25cf} "
       else "\u{25cb} ")
  in
  let suffix =
    if fe_bool "otherRunning" json then
      "  " ^ spinner
      ^
      (match Json.find "otherStatus" json with
       | Some (Json.String status) -> " " ^ status
       | _ -> "")
    else ""
  in
  (* Title truncates with an ellipsis; the hint is kept
     while it fits, shortened next, dropped last. *)
  let header_text =
    let title = fe_string "otherTitle" json in
    let room hint =
      width - fe_width prefix - fe_width suffix - fe_width hint
    in
    if room hint >= 1 then
      prefix ^ fe_truncate (room hint) title ^ suffix ^ hint
    else if room short_hint >= 1 then
      prefix ^ fe_truncate (room short_hint) title ^ suffix
      ^ short_hint
    else
      prefix
      ^ fe_truncate
          (max 0 (width - fe_width prefix - fe_width suffix))
          title
      ^ suffix
  in
  let header =
    style ~enabled ~bold:focused
      ~fg:
        (fe_string
           (if focused then "base" else "muted")
           colors)
      ~bg:(fe_string "raised" colors)
      (pad width header_text)
  in
  (* host-rendered other pane (same session renderer as the
     live pane): lines already carry markdown/table/tool/
     composer/footer formatting at pane width -- compose
     them verbatim under the header, never re-wrap *)
  let rendered = fe_bool "otherRendered" json in
  let status_line =
    if rendered then []
    else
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
    if rendered then
      fe_strings "otherLines" json
      |> List.filteri (fun i _ -> i < body_height)
      |> List.map (pad width)
    else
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
  let direction = fe_string "direction" json in
  let (mx, my, mw, mh), (ox, oy, ow, oh) =
    geometry ~width ~height ~direction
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
        if direction = "up" || direction = "down" then
          (* horizontal split *)
          if y >= my && y < my + mh then pad width (nth main_lines (y - my))
          else if y >= oy && y < oy + oh then pad width (nth other (y - oy))
          else
            style ~enabled ~fg:(fe_string "border" colors)
              (String.concat ""
                 (List.init width (fun _ -> "─")))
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
