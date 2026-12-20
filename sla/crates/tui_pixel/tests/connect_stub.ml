(* Stub face: verbatim extractions from the real module
   (unported dependency; see sla/GAPS.md AD3-tui_pixel-2). *)

(* verbatim lib/connect.ml 241-248 *)
let rename_title = "Rename account"
let rename_placeholder = "Account name"

(* keybind.ts dialog.integration.* *)
let rename_key = "ctrl+r"
let delete_key = "ctrl+d"
let copy_key = "tab"
let rename_action_title = "rename"

(* verbatim lib/connect.ml 476-476 *)
let key_placeholder = "API key"

(* verbatim lib/connect.ml 500-509 *)
type attempt = {
  attempt_id : string;
  url : string;
  instructions : string;
  notice : string option;
  mode : [ `Auto | `Code ];
  paste : bool;
  expires_ms : int;
}


(* verbatim lib/connect.ml 538-621 *)
(* Device-flow codes such as "R283-GOUEO"; when present they are
   copied instead of the URL. OAUTH_CODE = /[A-Z0-9]{4}-[A-Z0-9]{4,5}/ *)
let oauth_code instructions =
  let len = String.length instructions in
  let is_code_char c =
    (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')
  in
  let rec scan i =
    if i + 9 > len then None
    else if
      is_code_char instructions.[i]
      && is_code_char instructions.[i + 1]
      && is_code_char instructions.[i + 2]
      && is_code_char instructions.[i + 3]
      && instructions.[i + 4] = '-'
      && is_code_char instructions.[i + 5]
      && is_code_char instructions.[i + 6]
      && is_code_char instructions.[i + 7]
      && is_code_char instructions.[i + 8]
    then
      let tail =
        if i + 9 < len && is_code_char instructions.[i + 9] then 10 else 9
      in
      Some (String.sub instructions i tail)
    else scan (i + 1)
  in
  scan 0

let copy_value attempt =
  Option.value (oauth_code attempt.instructions) ~default:attempt.url

let copy_action_title attempt =
  if oauth_code attempt.instructions <> None then "copy code"
  else "copy link"

(* OAuthAuto keys when there is no paste prompt: open is return in
   the new designs, "o" in the legacy footer; copy is "c". *)
let open_key ~new_designs = if new_designs then "return" else "o"
let copy_shortcut = "c"

let code_placeholder = "Authorization code"
let paste_placeholder = "Redirect URL"

let paste_waiting_text =
  "Waiting for authorization\xe2\x80\xa6 Press enter to open the link. If \
   the browser can't reach this machine, paste the URL it was redirected \
   to."

(* Paste prompt: empty confirm opens the link instead. *)
let paste_submit value =
  if String.trim value = "" then `Open else `Complete value

let code_submit code = if code = "" then None else Some code

(* LinkRows: at most two rows, broken where a URL would wrap, the
   second truncated. Width is dialog medium minus insets. *)
let link_rows ~terminal_width url =
  let width =
    min (Tui_dialog.dialog_width Tui_dialog.Medium) (terminal_width - 2)
    - (Tui_dialog.dialog_inset * 2)
  in
  let width = max 1 width in
  if String.length url <= width then [ url ]
  else
    let head = String.sub url 0 width in
    let last_index char =
      let rec find i =
        if i < 0 then -1 else if head.[i] = char then i else find (i - 1)
      in
      find (width - 1)
    in
    let cut =
      max (last_index '/') (max (last_index '?') (last_index '&'))
    in
    let at = if cut > 0 && cut < width then cut + 1 else width in
    [
      String.sub url 0 at;
      Tui.truncate width (String.sub url at (String.length url - at));
    ]

(* --- form answers (dialog-integration formAnswer) --- *)

(* Fields are answered in order; inactive fields (when) are skipped,
   hidden non-external fields take their default, cancel aborts the
   whole method. Auth_login.field_active is the same when logic. *)

(* verbatim lib/connect.ml 836-837 *)
let skip_title = "Skip"
let type_your_own_title = "Type your own answer"

