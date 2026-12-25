(* par656: compaction divider hover vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/tui/src/routes/session/index.tsx CompactionMessage).

   Gap fixed: a foldable compaction divider carries its own
   hover signal upstream -- labelColor() is theme.text.base
   while the pointer is over the divider row, so the +/- sign,
   the "Compaction"/"Provider compaction" label, the usage
   segment and the find-match badge take text.base, while the
   rules and the cancelled segment keep color() (muted, or the
   error color on a failure).  A non-foldable divider (fold
   experiment off, running, failed, empty summary) never
   hovers.  The replica had group-header hover only (par652):
   compaction spans were excluded from the mouse hit test and
   the divider kept its resting color under the pointer.  The
   compaction disclosure key now rides the same hover plumbing
   (is_transcript_hover_key, hover owner = the compaction
   message, so only its chunk carries the hover in its
   render-cache params). *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par656: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let theme = Tui_theme.default
let styled fg text = Tui_theme.style ~fg text

let tokens : Message.tokens =
  {
    input = 1000.;
    output = 200.;
    reasoning = 50.;
    cache_read = 500.;
    cache_write = 25.;
  }

let compaction ?(id = "comp656") status =
  Message.Compaction
    {
      base = { Message.id; metadata = None; time_created = 1_000L; extra = [] };
      reason = "auto";
      status;
    }

let completed ?native_messages summary =
  Message.Compaction_completed
    {
      model = None;
      credentialID = None;
      native_messages = (native_messages : Message.json list option);
      native_extra = [];
      summary;
      cost = None;
      tokens = Some tokens;
    }

let render ?compaction_fold ?hovered_key ?find messages =
  Tui_message.render_messages ~color:true ?compaction_fold ?hovered_key
    ?find ~width:80 messages
  |> String.concat "\n"

(* --- key classification / owner --- *)

let () =
  check "compaction transcript hover key"
    (Tui_message.is_transcript_hover_key "compaction:comp656");
  check "compaction not a group header"
    (not (Tui_message.is_group_hover_key "compaction:comp656"));
  check "activity still hovers"
    (Tui_message.is_transcript_hover_key "activity:msg1:0");
  check "turn usage hovers (par660)"
    (Tui_message.is_transcript_hover_key "turn-usage:msg1");
  check "subagent hovers (par672)"
    (Tui_message.is_transcript_hover_key "subagent:ses1");
  check "bare compaction prefix does not hover"
    (not (Tui_message.is_transcript_hover_key "compaction:"));
  check "compaction owner"
    (Tui_message.hover_owner_message "compaction:comp656"
     = Some "comp656");
  check "compaction owner keeps later colons"
    (Tui_message.hover_owner_message "compaction:a:b" = Some "a:b")

(* --- foldable divider: label/usage base under the pointer,
   rules muted, resting paint unchanged, cache follows --- *)

let () =
  let message = compaction (completed "summary text") in
  let messages = [ message ] in
  let resting =
    render ~compaction_fold:true messages
  in
  check "resting label muted"
    (contains resting "+ Compaction \u{00b7} 1.5K in \u{00b7} 250 out");
  check "resting label not base"
    (not (contains resting (styled theme.text_base " + Compaction")));
  let hovered =
    render ~compaction_fold:true ~hovered_key:"compaction:comp656"
      messages
  in
  check "hovered label base"
    (contains hovered (styled theme.text_base " + Compaction"));
  check "hovered usage base"
    (contains hovered
       (styled theme.text_base " \u{00b7} 1.5K in \u{00b7} 250 out"));
  (* the left rule run keeps the resting (muted) color: its
     length is whatever centering left, read off the plain
     divider *)
  let plain = Tui_util.strip_ansi hovered in
  let rule_len =
    let rec go i =
      if i + 3 <= String.length plain
         && String.sub plain i 3 = "\u{2500}"
      then go (i + 3)
      else i / 3
    in
    go 0
  in
  check "hovered rules stay muted"
    (rule_len > 0
    && contains hovered
         (styled theme.text_muted
            (String.concat ""
               (List.init rule_len (fun _ -> "\u{2500}")))));
  check "hovered label not muted"
    (not (contains hovered (styled theme.text_muted " + Compaction")));
  (* leaving the row restores the resting color: the cached
     chunk must not keep the hover paint *)
  let resting_again = render ~compaction_fold:true messages in
  check "resting again after hover"
    (resting_again = resting
    && not
         (contains resting_again
            (styled theme.text_base " + Compaction")));
  (* another row's key does not light this divider *)
  let other =
    render ~compaction_fold:true ~hovered_key:"compaction:other656"
      messages
  in
  check "other key resting" (other = resting)

(* --- provider compaction label hovers the same way --- *)

let () =
  let message =
    compaction (completed ~native_messages:[] "summary text")
  in
  let hovered =
    render ~compaction_fold:true ~hovered_key:"compaction:comp656"
      [ message ]
  in
  check "hovered provider label base"
    (contains hovered
       (styled theme.text_base " + Provider compaction"))

(* --- find-match badge takes labelColor too --- *)

let () =
  let message = compaction (completed "summary needle needle") in
  let find : Tui_message.find_view =
    {
      fv_query = "needle";
      fv_current = Some ("comp656", "message", 0);
      fv_found = None;
      fv_counts = [ ("comp656", 2) ];
    }
  in
  let hovered =
    render ~compaction_fold:true ~hovered_key:"compaction:comp656"
      ~find [ message ]
  in
  check "hovered badge base on match bg"
    (contains hovered
       (Tui_theme.style ~fg:theme.text_base
          ~bg:theme.find_background_match "2 matches"));
  check "hovered badge separator base"
    (contains hovered (styled theme.text_base " \u{00b7} "))

(* --- non-foldable dividers never hover --- *)

let () =
  let message = compaction (completed "summary text") in
  (* fold experiment off: no +/-, label stays muted *)
  let no_fold =
    render ~compaction_fold:false ~hovered_key:"compaction:comp656"
      [ message ]
  in
  check "fold off label muted"
    (contains no_fold " Compaction"
    && not (contains no_fold (styled theme.text_base " Compaction")));
  (* empty summary cannot fold *)
  let empty =
    render ~compaction_fold:true ~hovered_key:"compaction:comp656"
      [ compaction (completed "  ") ]
  in
  check "empty summary label muted"
    (not (contains empty (styled theme.text_base " Compaction")));
  (* a failure shows its error color, hover or not *)
  let failed =
    compaction
      (Message.Compaction_failed
         {
           error =
             {
               Message.type_ = "provider";
               message = "boom";
               status = None;
               retryAfterMs = None;
               response_body = None;
             };
           cost = None;
           tokens = Some tokens;
         })
  in
  let failed_hovered =
    render ~compaction_fold:true ~hovered_key:"compaction:comp656"
      [ failed ]
  in
  check "failed label error color"
    (contains failed_hovered "\u{2717} Compaction"
    && not
         (contains failed_hovered
            (styled theme.text_base " \u{2717} Compaction")));
  (* a running compaction streams, no hover color *)
  let running =
    compaction (Message.Compaction_running { summary = "partial" })
  in
  let running_hovered =
    render ~compaction_fold:true ~hovered_key:"compaction:comp656"
      [ running ]
  in
  check "running label muted"
    (contains running_hovered "Compaction"
    && not
         (contains running_hovered
            (styled theme.text_base " Compaction")))

(* --- app mouse flow: Drag over the divider row sets the
   hover, Drag away clears it, painted frame follows --- *)

let () =
  let session = Session.create_new ~title:"Alpha" () in
  Session.add_user session "hi";
  ignore
    (Session.add_message session
       (compaction (completed "summary text")));
  let tui =
    Tui.create ~model:"m" ~provider:"test" ~directory:"/tmp/proj"
      ~color_enabled:true ~compaction_fold:true session
  in
  let app = Tui_app.create ~width:80 ~height:40 tui in
  let lines =
    Tui_app.render_lines ~color:false ~width:80 ~height:40 app
  in
  let row =
    let rec find i = function
      | [] -> failwith "par656: compaction divider row not found"
      | line :: rest ->
          if contains line "+ Compaction" then i else find (i + 1) rest
    in
    find 0 lines
  in
  let mouse x y = `Mouse (`Drag, (x, y), []) in
  let app, _ = Tui_app.step_term_event app (mouse 10 row) in
  check "hover key set"
    (app.transcript_hovered = Some "compaction:comp656");
  let painted =
    Tui_app.render_lines ~color:true ~width:80 ~height:40 app
    |> String.concat "\n"
  in
  check "frame hovered base"
    (contains painted (styled theme.text_base " + Compaction"));
  let app, _ = Tui_app.step_term_event app (mouse 10 (row + 3)) in
  check "hover cleared off row" (app.transcript_hovered = None);
  let painted =
    Tui_app.render_lines ~color:true ~width:80 ~height:40 app
    |> String.concat "\n"
  in
  check "frame resting muted"
    (not (contains painted (styled theme.text_base " + Compaction")));
  print_endline "par656 ok"
