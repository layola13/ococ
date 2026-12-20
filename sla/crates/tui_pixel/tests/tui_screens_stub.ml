(* Stub face: verbatim extractions from the real module
   (unported dependency; see sla/GAPS.md AD3-tui_pixel-2). *)

(* verbatim lib/tui_screens.ml 22-58 *)
let truncate_locale max_length text =
  if Tui.text_width text <= max_length then text
  else if max_length <= 0 then ""
  else Tui.truncate (max_length - 1) text ^ "…"

(* ui/file-path.tsx truncateFilePath (segment-aware compaction,
   Tui_util.truncate_file_path) *)
let truncate_file_path max_length text =
  Tui_util.truncate_file_path text max_length

let wrap_words width text =
  if width <= 0 then [ text ]
  else
    text |> String.split_on_char '\n'
    |> List.concat_map (fun paragraph ->
           let words =
             String.split_on_char ' ' paragraph |> List.filter (( <> ) "")
           in
           match words with
           | [] -> [ "" ]
           | _ ->
               let lines, current =
                 List.fold_left
                   (fun (lines, current) word ->
                     let word =
                       if Tui.text_width word > width then
                         Tui.truncate width word
                       else word
                     in
                     if current = "" then (lines, word)
                     else if Tui.text_width current + 1 + Tui.text_width word <= width
                     then (lines, current ^ " " ^ word)
                     else (lines @ [ current ], word))
                   ([], "") words
               in
               lines @ [ current ])


(* verbatim lib/tui_screens.ml 390-396 *)
type highlight = { highlight_title : string; body : string }

let highlights_title version = "What's new in " ^ version
let highlights_max_height ~terminal_height =
  max 6 (terminal_height * 60 / 100 - 2)

(* backtick code spans lose the backticks in rendering *)

(* verbatim lib/tui_screens.ml 420-438 *)
type pair_info = {
  links : string list;
  localhost : string option;
  minutes : int;
  loopback : bool;
}

type pair_load =
  | Pair_loading
  | Pair_failed of string
  | Pair_loaded of pair_info

let pair_title = "Pair"
let pair_loading = "Loading server information…"
let pair_error_title = "Could not load server information"
let pair_error_hint = "Close and reopen Pair to try again."
let pair_loopback_hint =
  "Run `opencode service set hostname 0.0.0.0` to access the service remotely."


(* verbatim lib/tui_screens.ml 544-584 *)
type update_state =
  | Update_checking
  | Update_available
  | Update_available_version of string
  | Update_installing of string (* version *)
  | Update_installed
  | Update_installed_version of string
  | Update_current
  | Update_unavailable of string
  | Update_failed of string
  | Update_check_failed of string

let update_title = function
  | Update_installing _ -> "Updating OpenCode"
  | Update_available | Update_available_version _ | Update_failed _ ->
      "Update available"
  | _ -> "Update"

let update_lines = function
  | Update_checking -> [ "Checking for updates…" ]
  | Update_available | Update_available_version _ ->
      [
        "An update is available. After installing, you'll be prompted to restart OpenCode.";
      ]
  | Update_installing version -> [ "Installing OpenCode " ^ version ^ "…" ]
  | Update_installed | Update_installed_version _ ->
      [
        "Update successful! Restart closes OpenCode, then run opencode to use the new version.";
      ]
  | Update_current -> [ "OpenCode is already up to date." ]
  | Update_unavailable message -> [ message ]
  | Update_failed message | Update_check_failed message -> [ message ]

(* buttons(): installing none; Skip always, then Update/Restart *)
let update_buttons = function
  | Update_installing _ -> []
  | Update_available | Update_available_version _ -> [ "Skip"; "Update" ]
  | Update_installed | Update_installed_version _ -> [ "Skip"; "Restart" ]
  | _ -> [ "Skip" ]

type update_action = Update_skip | Update_install | Update_restart | Update_none

(* verbatim lib/tui_screens.ml 790-806 *)
type image_item = { uri : string; mention : string option }

let image_title ~index ~count =
  Printf.sprintf "Image %d of %d" (index + 1) count

let image_height ~terminal_height = max 3 (terminal_height - 8)

let image_clamp_index ~count initial =
  max 0 (min (count - 1) initial)

let image_move ~count index direction =
  if count < 2 then index else (index + direction + count) mod count

let image_footer_label ~failed ~index item =
  if failed then "No preview"
  else Option.value item.mention ~default:("Image " ^ string_of_int (index + 1))


(* verbatim lib/tui_screens.ml 827-876 *)
type media_kind = Media_image | Media_video | Media_other

type media_item = {
  media_id : string;
  kind : media_kind;
  mime : string;
  uri : string;
  name : string option;
  path : string option; (* absolute path on this terminal's machine *)
  source : string option; (* file:// the sent copy was read from *)
  mention : string option;
}

let media_make ?name ?path ?source ?mention ~id ~kind ~mime uri =
  { media_id = id; kind; mime; uri; name; path; source; mention }

(* model.ts MEDIA_EXTENSIONS: note .bmp/.svg/.avif are absent *)
let media_mime_of_name name =
  let lower = String.lowercase_ascii name in
  List.find_map
    (fun (ext, mime) ->
      if Filename.check_suffix lower ext then Some mime else None)
    [
      (".gif", "image/gif");
      (".jpeg", "image/jpeg");
      (".jpg", "image/jpeg");
      (".png", "image/png");
      (".webp", "image/webp");
      (".mp4", "video/mp4");
      (".mov", "video/quicktime");
      (".m4v", "video/x-m4v");
    ]

(* model.ts mediaKind: mime wins; a missing/generic mime sniffs the
   name's extension; any other concrete mime is "other" *)
let media_kind_of ~mime ?name () =
  let type_ = String.lowercase_ascii mime in
  let starts prefix =
    String.length type_ >= String.length prefix
    && String.sub type_ 0 (String.length prefix) = prefix
  in
  if starts "image/" then Media_image
  else if starts "video/" then Media_video
  else if type_ <> "" && type_ <> "application/octet-stream" then Media_other
  else
    match Option.bind name media_mime_of_name with
    | Some sniffed ->
        if String.sub sniffed 0 6 = "image/" then Media_image else Media_video
    | None -> Media_other


(* verbatim lib/tui_screens.ml 877-1134 *)
let media_playable_mimes = [ "video/mp4"; "video/quicktime"; "video/x-m4v" ]

(* model.ts isPlayableVideo: container only, codec unknown till open *)
let media_is_playable item =
  item.kind = Media_video
  && List.exists
       (fun mime -> List.mem mime media_playable_mimes)
       (String.lowercase_ascii item.mime
       :: (match media_mime_of_name (Option.value item.path ~default:(Option.value item.name ~default:"")) with
           | Some mime -> [ mime ]
           | None -> []))

let media_basename name =
  (* a backslash separates only in a Windows path (model.ts
     mediaName via pathFlavor) *)
  let windows =
    String.length name >= 3
    && ((name.[1] = ':' && (name.[2] = '\\' || name.[2] = '/'))
       || (String.length name >= 2 && name.[0] = '\\' && name.[1] = '\\'))
  in
  let sep = if windows then '\\' else '/' in
  match String.rindex_opt name sep with
  | Some i when windows || true ->
      let base = String.sub name (i + 1) (String.length name - i - 1) in
      if windows then
        match String.rindex_opt base '/' with
        | Some j -> String.sub base (j + 1) (String.length base - j - 1)
        | None -> base
      else base
  | _ -> name

let media_name item =
  match item.name with
  | Some name when media_basename name <> "" -> media_basename name
  | _ -> (
      match item.kind with
      | Media_image -> "Image"
      | Media_video -> "Video"
      | Media_other -> "File")

let media_percent_decode text =
  let hex c =
    if c >= '0' && c <= '9' then Some (Char.code c - Char.code '0')
    else if c >= 'a' && c <= 'f' then Some (Char.code c - Char.code 'a' + 10)
    else if c >= 'A' && c <= 'F' then Some (Char.code c - Char.code 'A' + 10)
    else None
  in
  let buffer = Buffer.create (String.length text) in
  let rec go i =
    if i < String.length text then
      if
        text.[i] = '%' && i + 2 < String.length text
        && hex text.[i + 1] <> None && hex text.[i + 2] <> None
      then begin
        Buffer.add_char buffer
          (Char.chr
             ((Option.get (hex text.[i + 1]) * 16)
             + Option.get (hex text.[i + 2])));
        go (i + 3)
      end
      else begin
        Buffer.add_char buffer text.[i];
        go (i + 1)
      end
  in
  go 0;
  Buffer.contents buffer

(* model.ts mediaPath: local path, else the file: URL's path
   (uri first, then source); Windows drive/UNC keep backslashes *)
let media_path item =
  match item.path with
  | Some _ as path -> path
  | None ->
      let url =
        let lower = String.lowercase_ascii item.uri in
        if String.length lower >= 5 && String.sub lower 0 5 = "file:" then
          Some item.uri
        else item.source
      in
      (match url with
       | None -> None
       | Some url ->
           let lower = String.lowercase_ascii url in
           if not (String.length lower >= 5 && String.sub lower 0 5 = "file:")
           then None
           else
             let rest = String.sub url 5 (String.length url - 5) in
             let host, pathname =
               if String.length rest >= 2 && String.sub rest 0 2 = "//" then
                 let after = String.sub rest 2 (String.length rest - 2) in
                 match String.index_opt after '/' with
                 | Some i ->
                     ( String.sub after 0 i,
                       String.sub after i (String.length after - i) )
                 | None -> (after, "")
               else ("", rest)
             in
             let pathname = media_percent_decode pathname in
             if host <> "" then
               Some
                 ("\\\\" ^ host
                 ^ String.map (fun c -> if c = '/' then '\\' else c) pathname)
             else if
               String.length pathname >= 3
               && pathname.[0] = '/'
               && ((pathname.[1] >= 'a' && pathname.[1] <= 'z')
                  || (pathname.[1] >= 'A' && pathname.[1] <= 'Z'))
               && pathname.[2] = ':'
             then
               Some
                 (String.map
                    (fun c -> if c = '/' then '\\' else c)
                    (String.sub pathname 1 (String.length pathname - 1)))
             else Some pathname)

(* model.ts mediaSource/mediaFileKey: a file spelling names the
   file (drive letter upper-cased), other URIs name their content *)
let media_source_key item =
  match media_path item with
  | Some path ->
      if
        String.length path >= 2
        && path.[1] = ':'
        && path.[0] >= 'a' && path.[0] <= 'z'
      then String.make 1 (Char.uppercase_ascii path.[0])
           ^ String.sub path 1 (String.length path - 1)
      else path
  | None -> item.uri

(* model.ts viewerMedia: each file once at first appearance; the
   index is [item]'s file, or the last item without one *)
let media_viewer_items ?item items =
  let seen = ref [] in
  let unique =
    List.filter
      (fun entry ->
        let key = media_source_key entry in
        if List.mem_assoc key !seen then false
        else begin
          seen := (key, List.length !seen) :: !seen;
          true
        end)
      items
  in
  let index =
    match item with
    | Some item -> Option.value (List.assoc_opt (media_source_key item) !seen) ~default:0
    | None -> List.length unique - 1
  in
  (unique, max 0 index)

(* viewer.tsx unsupported() *)
let media_playable_hint =
  "The viewer plays MP4, MOV and M4V files with H.264 video and AAC audio."

let media_unsupported item =
  match item.kind with
  | Media_other -> Some [ "No preview for this file"; item.mime ]
  | Media_video when not (media_is_playable item) ->
      Some
        [
          "Can't play " ^ (if item.mime = "" then "this video" else item.mime);
          media_playable_hint;
        ]
  | _ -> None

(* tile.tsx formatDuration / seek-bar.tsx formatTimecode *)
let media_format_duration seconds =
  let total = max 0 (int_of_float (Float.round seconds)) in
  let minutes = total / 60 in
  let clock = Printf.sprintf "%d:%02d" (minutes mod 60) (total mod 60) in
  if total >= 3600 then
    Printf.sprintf "%d:%s" (total / 3600)
      (if String.length clock < 5 then "0" ^ clock else clock)
  else clock

let media_format_timecode seconds =
  media_format_duration (Float.floor (max 0. seconds))

(* viewer.tsx geometry: roomy at height >= 22 (header/stage/
   controls gain a margin row), filmstrip over 1 item at
   height >= 24 (CARD_HEIGHT 4 + name row, marginTop 1) *)
let media_roomy ~height = height >= 22
let media_filmstrip ~height ~count = count > 1 && height >= 24

(* viewer.tsx strip(): cards share the width evenly within
   [12,18], the window keeps the current item near its middle *)
let media_strip ~width ~count ~index =
  if count <= 0 then (12, 0, 0)
  else
    let room = width - 4 + 2 in
    let card = max 12 (min 18 (room / count - 2)) in
    let shown = max 1 (min count (room / (card + 2))) in
    let first = max 0 (min (count - shown) (index - (shown / 2))) in
    (card, first, shown)

(* pip.tsx geometry: width clamp(round(w/3), min(24,w), 48);
   video height from aspect (16/9 until metadata), at most half
   the terminal; until dragged it sits right, above the prompt
   (top = h - videoHeight - 10), clamped on screen *)
let media_pip_width ~width = max (min 24 width) (min 48 ((width + 1) / 3))

let media_pip_video_height ~width ~height ?aspect () =
  let aspect = Option.value aspect ~default:(16. /. 9.) in
  (* cellAspect defaults to 2 without a pixel resolution *)
  max 2 (min (int_of_float (Float.round (float_of_int width /. (aspect *. 2.)))) (height / 2))

let media_pip_place ~width ~height ~pip_width ~video_height ?moved () =
  let left, top =
    match moved with
    | Some place -> place
    | None -> (width - pip_width - 2, height - video_height - 10)
  in
  ( max 0 (min (width - pip_width) left),
    max 0 (min (height - video_height - 2) top) )

(* seek-bar.tsx TransportControls: the total goes before the bar
   would shrink below 10 cells (gap 2 viewer / 1 pip) *)
let media_show_total ~bar_width ~total ~gap ~shown =
  bar_width >= 10 + (if shown then 0 else String.length total + gap)

(* seek-bar.tsx SeekBar head column *)
let media_seek_head ~width ~position ~duration =
  if duration > 0. && width > 1 then
    int_of_float
      (Float.round (min duration position /. duration *. float_of_int (width - 1)))
  else 0

(* viewer.tsx KEYS panel content *)
let media_keys_groups =
  [
    ( "Playback",
      [
        ("space", "Play or pause");
        ("⇧← ⇧→", "Seek 5 seconds");
        (", .", "Step one frame");
        ("0–9", "Jump to 0–90%");
        ("↑ ↓", "Volume");
        ("m", "Mute");
        ("l", "Loop");
      ] );
    ("Navigate", [ ("← →", "Previous or next"); ("p", "Picture-in-picture"); ("esc", "Close") ]);
    ( "View",
      [
        ("+ -", "Zoom");
        ("f", "Fit, fill, actual size");
        ("r", "Reset zoom");
        ("⇧← ⇧→", "Pan a zoomed picture");
        ("drag", "Pan a zoomed picture");
        ("i", "Details");
        ("c", "Copy path");
        ("?", "Keys");
      ] );
  ]

(* ---------- DialogShellOutput ---------- *)


(* verbatim lib/tui_screens.ml 1135-1201 *)
type shell_status =
  | Shell_running
  | Shell_timeout
  | Shell_killed
  | Shell_exited of int option

let shell_page_bytes = 64 * 1024
let shell_poll_interval_ms = 1000
let shell_title = "Shell output"
let shell_omitted = "Earlier output omitted · showing recent output"
let shell_loading = "Loading output…"
let shell_no_output =
  "No captured output. Output redirected to files is not shown here."
let shell_missing = "Shell output is no longer available."
let shell_retrying = "Unable to read shell output. Retrying…"
let shell_height ~terminal_height =
  max 3 (terminal_height * 60 / 100 - 6)

let shell_status_label = function
  | Shell_running -> "Running"
  | Shell_timeout -> "Timed out"
  | Shell_killed -> "Killed"
  | Shell_exited None -> "Exited"
  | Shell_exited (Some code) -> "Exited · code " ^ string_of_int code

(* stripAnsi + CRLF normalization (text memo) *)
let shell_text output =
  let buffer = Buffer.create (String.length output) in
  let rec go i =
    if i < String.length output then
      if output.[i] = '\027' && i + 1 < String.length output && output.[i + 1] = '['
      then begin
        let rec skip j =
          if j >= String.length output then j
          else
            let c = output.[j] in
            if c >= '@' && c <= '~' then j + 1 else skip (j + 1)
        in
        go (skip (i + 2))
      end
      else if output.[i] = '\r' then begin
        Buffer.add_char buffer '\n';
        go (if i + 1 < String.length output && output.[i + 1] = '\n' then i + 2 else i + 1)
      end
      else begin
        Buffer.add_char buffer output.[i];
        go (i + 1)
      end
  in
  go 0;
  Buffer.contents buffer

(* tail page: keep last PAGE_BYTES, omitted when head was skipped *)
let shell_tail output =
  if String.length output <= shell_page_bytes then (output, false)
  else
    ( String.sub output (String.length output - shell_page_bytes)
        shell_page_bytes,
      true )

type shell_copy = Shell_copy_command | Shell_copy_output

let shell_copy_action ~copied kind =
  let name = match kind with Shell_copy_command -> "command" | Shell_copy_output -> "output" in
  if copied = Some kind then ("✓ copied", "")
  else ("copy " ^ name, match kind with Shell_copy_command -> "c" | Shell_copy_output -> "o")


(* verbatim lib/tui_screens.ml 1234-1242 *)
type error_details = {
  error_title : string;
  source : string option;
  error : string;
  context : string option;
  diagnostic_ref : string option;
}

(* util/error-details.ts *)

(* verbatim lib/tui_screens.ml 1269-1269 *)
let error_max_height = 20

(* verbatim lib/tui_screens.ml 1314-1343 *)
let go_url = "https://opencode.ai/go"
let go_upsell_title = "Free limit reached"
let go_upsell_body =
  [
    "You've used today's free messages.";
    "OpenCode Go gives you reliable access to the best open-source \
     models for $10/month.";
  ]

(* v2.5.1 binary FreeLimitNotice/DialogGoUpsell reset line:
   local h:mm AM/PM of now + retryAfterMs *)
let format_reset_time ms =
  let tm = Unix.localtime (ms /. 1000.) in
  let hour = tm.Unix.tm_hour in
  let suffix = if hour < 12 then "AM" else "PM" in
  let hour12 = match hour mod 12 with 0 -> 12 | h -> h in
  Printf.sprintf "%d:%02d %s" hour12 tm.Unix.tm_min suffix

let go_upsell_body_with_reset reset =
  match reset with
  | None -> go_upsell_body
  | Some time ->
      [
        "You've used today's free messages. Resets at " ^ time ^ ".";
        "OpenCode Go gives you reliable access to the best open-source \
         models for $10/month.";
      ]

(* ACTIONS order; the dialog opens with subscribe selected *)
let go_upsell_actions = [ "don't show again"; "dismiss"; "subscribe" ]

(* verbatim lib/tui_screens.ml 1394-1424 *)
type go_upsell_attempt = {
  go_url : string;
  go_instructions : string option;
}

(* OAUTH_CODE /[A-Z0-9]{4}-[A-Z0-9]{4,5}/ in the instructions
   switches the copy action from copy link to copy code *)
let go_upsell_has_code instructions =
  let is_code_char c =
    (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')
  in
  let n = String.length instructions in
  let run i =
    let rec go j = if j < n && is_code_char instructions.[j] then go (j + 1) else j in
    go i - i
  in
  let rec search i =
    if i >= n then false
    else if is_code_char instructions.[i] then
      let first = run i in
      if
        first >= 4 && i + first < n && instructions.[i + first] = '-'
        && (let second = run (i + first + 1) in second >= 4 && second <= 5)
      then true
      else search (i + first)
    else search (i + 1)
  in
  search 0

(* ---------- DialogWorkspaceFileChanges ---------- *)


(* verbatim lib/tui_screens.ml 1425-1442 *)
type workspace_file_change = {
  change_file : string;
  change_status : string; (* added / deleted / modified *)
  change_additions : int;
  change_deletions : int;
}

let workspace_file_changes_title = "File Changes Found"
let workspace_file_changes_message =
  "Do you want to move these changes with the session?"

let workspace_change_status_label = function
  | "added" -> "A"
  | "deleted" -> "D"
  | _ -> "M"

(* ---------- /btw Answer (feature-plugins/prompt/btw.tsx) ---------- *)


(* verbatim lib/tui_screens.ml 1443-1448 *)
let btw_title = "/btw"
let btw_max_height ~terminal_height =
  max 8 (terminal_height * 60 / 100)

(* ---------- GoalDialog (feature-plugins/prompt/goal.tsx) ---------- *)


(* verbatim lib/tui_screens.ml 1449-1484 *)
type goal_status = Goal_active | Goal_paused | Goal_complete

type goal_view = {
  goal_objective : string;
  goal_status : goal_status;
  goal_reason : string option;
}

let goal_title = "Goal"

(* footer.tsx GoalStatus label *)
let goal_footer_label = function
  | Goal_active -> "◎ goal"
  | Goal_paused -> "◎ goal paused"
  | Goal_complete -> "◎ goal met"

let goal_status_label = function
  | Goal_active -> "Active"
  | Goal_paused -> "Paused"
  | Goal_complete -> "Met"

(* actions(): pause/resume by status, clear always *)
let goal_actions = function
  | Goal_active -> [ ("pause", "p"); ("clear", "x") ]
  | Goal_paused -> [ ("resume", "r"); ("clear", "x") ]
  | Goal_complete -> [ ("clear", "x") ]

let goal_max_height ~terminal_height =
  max 3
    (min (terminal_height * 60 / 100)
       (terminal_height
        - int_of_float (Float.ceil (float_of_int terminal_height /. 4.0))
        - 8))

(* ---------- DialogExecute (routes/session/dialog-execute.tsx) ---------- *)


(* verbatim lib/tui_screens.ml 1485-1510 *)
type execute_copy = Execute_copy_code | Execute_copy_output

type execute_view = {
  execute_code : string option;
  execute_output : string option;
  execute_status : string;
  execute_failed : bool;
  execute_completed : bool;
}

let execute_title = "execute"
let execute_max_height ~terminal_height =
  max 3 (terminal_height * 70 / 100 - 6)

let execute_copy_action ~copied kind =
  let name =
    match kind with Execute_copy_code -> "code" | Execute_copy_output -> "output"
  in
  if copied = Some kind then ("✓ copied", "")
  else
    ( "copy " ^ name,
      match kind with Execute_copy_code -> "c" | Execute_copy_output -> "o" )

(* ---------- DialogAlert / export (ui/dialog-alert.tsx,
   ui/dialog-export-options.tsx, ui/dialog-export-result.tsx) ---------- *)


(* verbatim lib/tui_screens.ml 1511-1528 *)
type export_format = Export_markdown | Export_json
type export_location = Export_project | Export_temp

type export_options = {
  export_format : export_format;
  export_location : export_location;
  export_thinking : bool;
  export_tools : bool;
  export_sanitize : bool;
  (* legacy focus: markdown/json/thinking/tools/sanitize/copy/export *)
  export_active : string;
}

let export_title = "Export session"
let export_result_title = "Session exported"

(* ---------- Toast (ui/toast.tsx) ---------- *)


(* verbatim lib/tui_screens.ml 1529-1555 *)
type toast_variant = Toast_info | Toast_success | Toast_warning | Toast_error

type toast = {
  toast_title : string option;
  message : string;
  variant : toast_variant;
  duration_ms : int;
  action_label : string option;
}

let toast_make ?title ?(duration_ms = 5000) ?action_label ~variant message =
  { toast_title = title; message; variant; duration_ms; action_label }

let toast_error message = toast_make ~variant:Toast_error message

type toast_queue = {
  current : toast option;
  queue : toast list;
  paused : bool;
  remaining_ms : int;
  started_at_ms : float;
}

let toast_empty =
  { current = None; queue = []; paused = false; remaining_ms = 0; started_at_ms = 0.0 }

(* show(): replace current unless paused or a queue already formed *)

(* verbatim lib/tui_screens.ml 1635-1642 *)
let toast_pending state = List.length state.queue

let toast_variant_color theme = function
  | Toast_info -> theme.Tui_theme.text_feedback_info.base
  | Toast_success -> theme.Tui_theme.text_feedback_success.base
  | Toast_warning -> theme.Tui_theme.text_feedback_warning.base
  | Toast_error -> theme.Tui_theme.text_feedback_error.base


(* verbatim lib/tui_screens.ml 1737-1743 *)
type shell_view = {
  shell_command : string;
  shell_status : shell_status;
  shell_output : string option;
  shell_omitted : bool;
  shell_error : string option;
}

