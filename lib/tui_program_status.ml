(* context/program-status.ts (2.6.6) + the session-tabs.tsx /
   mini/footer.ts session selection feeding it: OSC 7501 program
   status. One root summary record plus a record for each session
   working, blocked on input, or (terminal-results experiment)
   holding an unread done/error result. The renderer side
   (OpenTUI setProgramStatus) emits ESC ] 7501 ; <fields> ST with
   colon-separated key=value fields (mini/footer.test.ts reports:
   "state=working:id=ses_mini:app=opencode",
   "state=blocked:kind=question:app=opencode", "state=clear:id=..",
   "state=clear", and a leading "?" support query). *)

type kind = Permission | Question

let kind_to_string = function Permission -> "permission" | Question -> "question"

type pending_state =
  | Blocked of kind * string option (* kind, message *)
  | Working
  | Done
  | Error

type pending = {
  session_id : string;
  pending_title : string option;
  pending_state : pending_state;
}

(* One record as sent. [id] is None for the root summary and for a
   root clear; [app] is None only on clears. *)
type record = {
  state : string; (* idle | working | blocked | done | error | clear *)
  id : string option;
  kind : string option;
  app : string option;
  title : string option;
  message : string option;
}

let app_name = "opencode"
let root_key = ""

(* clip: records reject control characters and oversized fields, so
   normalize to one line within the byte limit, leaving room for the
   3-byte ellipsis and dropping a code point the byte cut split.
   JS \s also covers the Unicode spaces; the byte scan below folds
   the common ones (NBSP, U+2000..U+200A, U+2028/2029, U+202F,
   U+205F, U+3000, U+FEFF) the same way. *)
let clip input bytes =
  let text = Option.value input ~default:"" in
  let buf = Buffer.create (String.length text) in
  let pending_space = ref false in
  let emit_space () =
    if Buffer.length buf > 0 then pending_space := true
  in
  let emit chunk =
    if !pending_space then begin
      Buffer.add_char buf ' ';
      pending_space := false
    end;
    Buffer.add_string buf chunk
  in
  let n = String.length text in
  let rec go i =
    if i < n then begin
      let c = Char.code text.[i] in
      if c < 0x80 then begin
        if c <= 0x1f || c = 0x7f then emit_space ()
        else if
          c = 0x20 || c = 0x09 || c = 0x0a || c = 0x0b || c = 0x0c
          || c = 0x0d
        then emit_space ()
        else emit (String.sub text i 1);
        go (i + 1)
      end
      else begin
        let len =
          if c >= 0xf0 then 4 else if c >= 0xe0 then 3 else 2
        in
        let len = min len (n - i) in
        let chunk = String.sub text i len in
        (* U+0080..U+009F controls are C2 80..C2 9F *)
        let control =
          len = 2 && c = 0xc2
          && Char.code text.[i + 1] >= 0x80
          && Char.code text.[i + 1] <= 0x9f
        in
        let space =
          List.mem chunk
            [
              "\xc2\xa0"; (* U+00A0 *)
              "\xe1\x9a\x80"; (* U+1680 *)
              "\xe2\x80\x80"; "\xe2\x80\x81"; "\xe2\x80\x82";
              "\xe2\x80\x83"; "\xe2\x80\x84"; "\xe2\x80\x85";
              "\xe2\x80\x86"; "\xe2\x80\x87"; "\xe2\x80\x88";
              "\xe2\x80\x89"; "\xe2\x80\x8a"; (* U+2000..U+200A *)
              "\xe2\x80\xa8"; "\xe2\x80\xa9"; (* U+2028/2029 *)
              "\xe2\x80\xaf"; (* U+202F *)
              "\xe2\x81\x9f"; (* U+205F *)
              "\xe3\x80\x80"; (* U+3000 *)
              "\xef\xbb\xbf"; (* U+FEFF *)
            ]
        in
        if control || space then emit_space () else emit chunk;
        go (i + len)
      end
    end
  in
  go 0;
  let text = Buffer.contents buf in
  if text = "" then None
  else if String.length text <= bytes then Some text
  else begin
    let cut = ref (bytes - 3) in
    (* back off a split code point: continuation bytes are 10xxxxxx *)
    while
      !cut > 0
      && Char.code text.[!cut] land 0xc0 = 0x80
    do
      decr cut
    done;
    (* a truncated sequence at the cut (lead byte whose continuations
       fell off) decodes to U+FFFD in JS and is stripped *)
    let kept = String.sub text 0 !cut in
    let kept =
      let len = String.length kept in
      let rec last_lead i =
        if i < 0 then None
        else if Char.code kept.[i] land 0xc0 = 0x80 then last_lead (i - 1)
        else Some i
      in
      match last_lead (len - 1) with
      | Some i when Char.code kept.[i] >= 0xc0 ->
          let need =
            if Char.code kept.[i] >= 0xf0 then 4
            else if Char.code kept.[i] >= 0xe0 then 3
            else 2
          in
          if len - i < need then String.sub kept 0 i else kept
      | _ -> kept
    in
    Some (kept ^ "\xe2\x80\xa6" (* … *))
  end

(* Record IDs must be 1-32 bytes of [A-Za-z0-9_.+-], but session IDs
   only need a "ses" prefix: anything else hashes to ses_<sha256[0:16]>. *)
let record_id id =
  let valid =
    let len = String.length id in
    len >= 1 && len <= 32
    && String.for_all
         (fun c ->
           (c >= 'a' && c <= 'z')
           || (c >= 'A' && c <= 'Z')
           || (c >= '0' && c <= '9')
           || c = '_' || c = '.' || c = '+' || c = '-')
         id
  in
  if valid then id
  else "ses_" ^ String.sub (Lite_stub.sha256_hex id) 0 16

let record_of ?id (session : pending) =
  let title = clip session.pending_title 192 in
  match session.pending_state with
  | Blocked (kind, message) ->
      {
        state = "blocked";
        id;
        kind = Some (kind_to_string kind);
        app = Some app_name;
        title;
        message = clip message 2048;
      }
  | Working ->
      { state = "working"; id; kind = None; app = Some app_name; title; message = None }
  | Done ->
      { state = "done"; id; kind = None; app = Some app_name; title; message = None }
  | Error ->
      { state = "error"; id; kind = None; app = Some app_name; title; message = None }

let root_record (sessions : pending list) =
  let blocked =
    List.filter
      (fun (session : pending) ->
        match session.pending_state with Blocked _ -> true | _ -> false)
      sessions
  in
  match blocked with
  | [ one ] -> record_of one
  | first :: _ :: _ ->
      let kind_of (session : pending) =
        match session.pending_state with
        | Blocked (kind, _) -> Some kind
        | _ -> None
      in
      let first_kind = kind_of first in
      {
        state = "blocked";
        id = None;
        kind =
          (if List.for_all (fun s -> kind_of s = first_kind) blocked then
             Option.map kind_to_string first_kind
           else None);
        app = Some app_name;
        title = None;
        message =
          Some
            (Printf.sprintf "%d sessions need input" (List.length blocked));
      }
  | [] ->
      let rec pick = function
        | [] ->
            {
              state = "idle";
              id = None;
              kind = None;
              app = Some app_name;
              title = None;
              message = None;
            }
        | (state, label) :: rest -> (
            let matches =
              List.filter (fun (session : pending) -> session.pending_state = state) sessions
            in
            match matches with
            | [] -> pick rest
            | [ one ] -> record_of one
            | _ ->
                {
                  state =
                    (match state with
                     | Working -> "working"
                     | Error -> "error"
                     | Done -> "done"
                     | Blocked _ -> "blocked");
                  id = None;
                  kind = None;
                  app = Some app_name;
                  title = None;
                  message =
                    Some
                      (Printf.sprintf "%d sessions %s"
                         (List.length matches) label);
                })
      in
      (* unread results stay below work, failures before successes *)
      pick [ (Working, "working"); (Error, "failed"); (Done, "done") ]

(* programStatusReports: root first, then one record per session in
   input order, keyed by record id. *)
let reports (sessions : pending list) =
  (root_key, root_record sessions)
  :: List.map
       (fun session ->
         let id = record_id session.session_id in
         (id, record_of ~id session))
       sessions

let clear_record id =
  {
    state = "clear";
    id = (if id = root_key then None else Some id);
    kind = None;
    app = None;
    title = None;
    message = None;
  }

(* createProgramStatus effect: clear records of sessions no longer
   pending (in sent order), then send each report that differs from
   what was sent. [deliver] returns whether the terminal took the
   record; a refused record is not remembered, so the next sync
   retries it. Returns the new sent list. *)
let sync ~sent sessions deliver =
  let next_reports = reports sessions in
  let sent = ref sent in
  let send key record =
    if deliver record then
      if record.state = "clear" then
        sent := List.remove_assoc key !sent
      else if List.mem_assoc key !sent then
        sent :=
          List.map
            (fun (k, v) -> if k = key then (k, record) else (k, v))
            !sent
      else sent := !sent @ [ (key, record) ]
  in
  List.iter
    (fun (key, _) ->
      if key <> root_key && not (List.mem_assoc key next_reports) then
        send key (clear_record key))
    !sent;
  List.iter
    (fun (key, record) ->
      if List.assoc_opt key !sent <> Some record then send key record)
    next_reports;
  !sent

(* onCleanup: clear the root (records die with it). *)
let clear_root ~sent deliver =
  if deliver (clear_record root_key) then
    List.remove_assoc root_key sent
  else sent

(* OSC 7501 wire form. Field order follows the mini footer reports
   (state, id, kind, app, then title/message). Values keep spaces
   ((I18n.tr "Permission needs input")); the field separators and the escape
   introducer itself are percent-encoded so a title cannot forge
   fields. *)
let encode_value value =
  let buf = Buffer.create (String.length value) in
  String.iter
    (fun c ->
      match c with
      | '%' | ':' | '=' | ';' | '\027' | '\007' ->
          Buffer.add_string buf (Printf.sprintf "%%%02X" (Char.code c))
      | _ -> Buffer.add_char buf c)
    value;
  Buffer.contents buf

let encode record =
  let fields =
    [ ("state", Some record.state); ("id", record.id); ("kind", record.kind);
      ("app", record.app); ("title", record.title);
      ("message", record.message) ]
    |> List.filter_map (fun (key, value) ->
           Option.map (fun value -> key ^ "=" ^ encode_value value) value)
  in
  "\027]7501;" ^ String.concat ":" fields ^ "\027\\"

(* Support query the renderer sends before the first report. *)
let query = "\027]7501;?\027\\"

(* ---- session selection (session-tabs.tsx) ---- *)

(* programSessions: the tab strip is shared between terminals, so
   only tabs visited in this terminal (plus the viewed session)
   contribute; a tab closed here drops out even if another terminal
   reopens it, until it is viewed again. [previous] is the last
   visited set. Order: open tabs in strip order, then the viewed
   session if it was not among them. *)
let local_sessions ~tabs_enabled ~tab_ids ~viewed ~previous =
  let tabs = if tabs_enabled then tab_ids else [] in
  let kept =
    List.filter
      (fun id -> Some id = viewed || List.mem id previous)
      tabs
  in
  match viewed with
  | Some id when not (List.mem id kept) -> kept @ [ id ]
  | _ -> kept

type session_status = {
  status_id : string;
  status_title : string option;
  attention : kind option;
  busy : bool;
  unread : bool;
  outcome : string option; (* succeeded | failed | interrupted *)
  has_jobs : bool; (* a running job can wake the session again *)
}

(* The sessions() callback: blocked outranks working; an unread
   result reports only with the terminal-results experiment, never
   for the viewed session while this terminal is focused (reading it
   should not flash a badge while session.view is in flight), only
   for succeeded/failed outcomes, and not while a job can wake it. *)
let pending_of ~terminal_results ~focused ~viewed statuses =
  List.filter_map
    (fun status ->
      let make state =
        Some
        {
          session_id = status.status_id;
          pending_title = status.status_title;
          pending_state = state;
        }
      in
      match status.attention with
      | Some Permission ->
          make (Blocked (Permission, Some (I18n.tr "Permission needs input")))
      | Some Question ->
          make (Blocked (Question, Some "Input needs response"))
      | None ->
          if status.busy then make Working
          else if not terminal_results || not status.unread then None
          else if Some status.status_id = viewed && focused <> Some false
          then None
          else if status.has_jobs then None
          else
            match status.outcome with
            | Some "succeeded" -> make Done
            | Some "failed" -> make Error
            | _ -> None)
    statuses

(* ---- mini footer selection (mini/footer.ts) ---- *)

(* The mini sessions() callback: one session, blocked on the
   permission/form footer first, then working while a turn runs,
   a prompt is sending/queued, or a subagent tab runs. No
   done/error reporting in mini. *)
let mini_pending ~session_id ~title ~view ~running ~queued
    ~subagent_running =
  let make state =
    [ { session_id; pending_title = title; pending_state = state } ]
  in
  match view with
  | `Permission ->
      make (Blocked (Permission, Some (I18n.tr "Permission needs input")))
  | `Form -> make (Blocked (Question, Some "Input needs response"))
  | `Prompt ->
      if running || queued > 0 || subagent_running then make Working
      else []
