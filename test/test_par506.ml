(* par506: composer/home rescan vs opencode v2.6.6 (original
   read as text only, never compiled or run: TS routes/home.tsx,
   component/prompt/{index,autocomplete,metadata,move,
   draft-stash,local-attachment}.tsx/ts, prompt/{parse,display,
   content,mention,history,stash,frecency,attachment,codec,
   restore,traits,reference-completion,directory-completion,
   directory-recents}.ts(x), feature-plugins/{home,prompt}/
   footer.tsx, util/locale.ts; cli-rs twins routes/home.rs,
   prompt/{editor,submit,shell,paste,history,draft,attach,
   metadata,external_editor}.rs, plugins/{home,prompt}_footer.rs).

   No provable 1:1 gap found in this lane: editor-content
   normalization, file line ranges, attachment labels and
   kept-media naming, history move/dedup, append/remove
   restored-prompt boundaries, clear retention, metadata
   shell/narrow forms and placeholder truncation all match
   the original text.  This test pins the edge semantics
   probed in this lane so a later change cannot silently
   drift them; zero library change. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par506: " ^ name)

let mention kind name start stop text : Tui_input.mention =
  { kind; name; start; stop; text; path = None }

let chip ?(name = None) ?(description = None) ?(path = None) label start stop
    uri : Tui_input.file_chip =
  { uri; name; description; path; server = None; label; start; stop }

let entry ?(mode = Tui_input.Normal) text : Tui_input.history_entry =
  { text; mode; pasted = []; mentions = []; files = []; raw = None }

let () =
  (* content.ts normalizePromptContent: only a single trailing
     newline on otherwise single-line content is the editor's;
     a lone CRLF/LF normalizes to empty, a CR anywhere else in
     the body keeps the whole content *)
  check "normalize crlf"
    (Tui_input.normalize_editor_content "abc\r\n" = "abc");
  check "normalize lf" (Tui_input.normalize_editor_content "abc\n" = "abc");
  check "normalize lone crlf"
    (Tui_input.normalize_editor_content "\r\n" = "");
  check "normalize lone lf" (Tui_input.normalize_editor_content "\n" = "");
  check "normalize two lines"
    (Tui_input.normalize_editor_content "a\nb\n" = "a\nb\n");
  check "normalize cr in body"
    (Tui_input.normalize_editor_content "a\rb\n" = "a\rb\n");
  check "normalize cr only"
    (Tui_input.normalize_editor_content "abc\r" = "abc\r");
  check "normalize empty" (Tui_input.normalize_editor_content "" = "");
  (* prompt.editor: an editor result that normalizes to empty
     clears the prompt (content was "\n", truthy), mentionless
     parts stay, mentioned parts drop *)
  let state =
    {
      (Tui_input.of_text "@agent hi") with
      Tui_input.mentions =
        [
          mention Tui_input.Agent "agent" 0 6 "@agent";
          mention Tui_input.Agent "ghost" 0 0 "";
        ];
      files = [ chip "" 0 0 "data:image/png;base64,AA==" ];
    }
  in
  let cleared = Tui_input.apply_editor_result state (Some "\n") in
  check "editor newline clears" (cleared.Tui_input.text = "");
  check "editor clear keeps mentionless"
    (List.length cleared.Tui_input.mentions = 1
    && (List.hd cleared.Tui_input.mentions).Tui_input.name = "ghost");
  check "editor clear keeps mentionless file"
    (List.length cleared.Tui_input.files = 1);
  check "editor empty keeps prompt"
    ((Tui_input.apply_editor_result state (Some "")).Tui_input.text
    = "@agent hi");
  check "editor none keeps prompt"
    ((Tui_input.apply_editor_result state None).Tui_input.text
    = "@agent hi");

  (* parse.ts parseFileLineRange: end before start runs to the
     end of file, #0 is line 0, leading zeros collapse, a hash
     at index 0 or a non-digit tail is no range *)
  let range input = (Tui_util.parse_file_line_range input).line_range in
  check "range reversed" (range "a.ts#7-3" = Some (7., None));
  check "range zero" (range "a.ts#0" = Some (0., Some 0.));
  check "range zero open" (range "a.ts#0-" = Some (0., Some 0.));
  check "range leading zeros" (range "a.ts#007-009" = Some (7., Some 9.));
  check "range hash first" (range "#7" = None);
  check "range tail junk" (range "a.ts#7x" = None);
  check "range double dash" (range "a.ts#7-9-11" = None);
  check "range last hash" (range "a#b.ts#7" = Some (7., Some 7.));
  check "range base last hash"
    ((Tui_util.parse_file_line_range "a#b.ts#7").base = "a#b.ts");
  (* reference-completion.ts mentionSearchBase: a bare trailing
     # strips only when something precedes it *)
  check "search base bare hash" (Tui_input.mention_search_base "a#" = "a");
  check "search base lone hash" (Tui_input.mention_search_base "#" = "#");
  check "search base double hash"
    (Tui_input.mention_search_base "a##" = "a#");
  check "search base range then hash"
    (Tui_input.mention_search_base "a#7#" = "a#7");
  (* parse.ts parseSlashHead default separator is space/tab/
     newline only: a CR or NBSP stays in the name *)
  check "slash head cr in name"
    (Tui_util.parse_slash_head "/cd\r/tmp"
    = Some ("cd\r/tmp", "", 8));
  check "slash head nbsp in name"
    (match Tui_util.parse_slash_head "/cd\u{00a0}/tmp" with
     | Some (name, "", _) -> name = "cd\u{00a0}/tmp"
     | _ -> false);

  (* attachment.ts promptAttachmentLabel: only an Image reuses
     an identical existing label; the counter is per kind, so
     [Image 5] does not raise a PDF, and a label that is not
     exactly [Kind N] never counts *)
  let files =
    [
      chip ~name:(Some "a.png") "[Image 5]" 0 9 "data:image/png;base64,AA==";
      chip "[PDF 2]" 0 7 "data:application/pdf;base64,AA==";
      chip "[Image x]" 0 9 "data:image/png;base64,BB==";
      chip "[Image 3] " 0 10 "data:image/png;base64,CC==";
    ]
  in
  check "label image counts own kind"
    (Prompt_attach.label_for files "data:image/png;base64,DD=="
    = Some "[Image 6]");
  check "label pdf counts own kind"
    (Prompt_attach.label_for files "data:application/pdf;base64,DD=="
    = Some "[PDF 3]");
  check "label video fresh"
    (Prompt_attach.label_for files "data:video/mp4;base64,DD=="
    = Some "[Video 1]");
  check "label image reuse"
    (Prompt_attach.label_for ~name:"a.png" files
       "data:image/png;base64,AA=="
    = Some "[Image 5]");
  check "label image reuse needs name"
    (Prompt_attach.label_for files "data:image/png;base64,AA=="
    = Some "[Image 6]");
  check "label pdf never reuses"
    (Prompt_attach.label_for files "data:application/pdf;base64,AA=="
    = Some "[PDF 3]");
  check "label unsupported"
    (Prompt_attach.label_for files "data:text/plain;base64,AA==" = None);
  check "label file video"
    (Prompt_attach.label_for [] "file:///tmp/clip.MOV" = Some "[Video 1]");
  check "label file non-video"
    (Prompt_attach.label_for [] "file:///tmp/clip.mkv" = None);

  (* local-attachment.ts keptVideoExtension + history.tsx
     persistablePrompt's data-media gate + isServerFile *)
  check "kept ext jpeg" (Prompt_attach.kept_extension "image/jpeg" = ".jpeg");
  check "kept ext unknown image"
    (Prompt_attach.kept_extension "image/heic" = ".heic");
  check "kept ext unknown video"
    (Prompt_attach.kept_extension "video/x-matroska" = ".x-matroska");
  check "kept ext case folds"
    (Prompt_attach.kept_extension "IMAGE/PNG" = ".png");
  check "data media bare"
    (Prompt_attach.data_media_uri "data:image/png;base64,AA=="
    = Some ("image/png", "AA=="));
  check "data media charset no"
    (Prompt_attach.data_media_uri "data:image/png;charset=utf-8;base64,AA=="
    = None);
  check "data media empty subtype"
    (Prompt_attach.data_media_uri "data:image/;base64,AA==" = None);
  check "data media pdf no"
    (Prompt_attach.data_media_uri "data:application/pdf;base64,AA==" = None);
  check "server file plain"
    (Prompt_attach.is_server_file (chip "" 0 0 "file:///srv/a.png"));
  check "server file mention no"
    (not
       (Prompt_attach.is_server_file
          (chip "@a.png" 0 6 "file:///srv/a.png")));
  check "server file empty path"
    (Prompt_attach.is_server_file
       (chip ~path:(Some "") "" 0 0 "file:///srv/a.png"));
  check "server file local path no"
    (not
       (Prompt_attach.is_server_file
          (chip ~path:(Some "/tmp/a.png") "" 0 0 "file:///srv/a.png")));

  (* history.tsx usePromptHistory.move: an emptied recalled
     entry still moves (input "" is falsy), the live draft
     restores with its mode, and append resets navigation *)
  let state =
    {
      (Tui_input.of_text "draft") with
      Tui_input.mode = Tui_input.Shell;
      history = [ entry "old"; entry ~mode:Tui_input.Shell "new" ];
    }
  in
  let recalled, state =
    match Tui_input.history_move state (-1) with
    | Some pair -> pair
    | None -> failwith "par506: recall"
  in
  check "recall newest" (recalled.Tui_input.text = "new");
  let state = Tui_input.apply_history_entry state recalled false in
  let state = { state with Tui_input.text = "" } in
  let older, state =
    match Tui_input.history_move state (-1) with
    | Some pair -> pair
    | None -> failwith "par506: emptied recall moves"
  in
  check "emptied recall moves up" (older.Tui_input.text = "old");
  let state = Tui_input.apply_history_entry state older false in
  let back, state =
    match Tui_input.history_move state 1 with
    | Some pair -> pair
    | None -> failwith "par506: recall down"
  in
  check "recall down to newest" (back.Tui_input.text = "new");
  let state = Tui_input.apply_history_entry state back true in
  let draft, state =
    match Tui_input.history_move state 1 with
    | Some pair -> pair
    | None -> failwith "par506: draft restore"
  in
  check "draft restored" (draft.Tui_input.text = "draft");
  check "draft mode restored" (draft.Tui_input.mode = Tui_input.Shell);
  check "draft index reset" (state.Tui_input.history_index = 0);
  (* isDuplicateEntry is whole-entry JSON: same text in shell
     mode is not a duplicate of the normal entry *)
  let state = { (Tui_input.create ()) with history = [ entry "ls" ] } in
  let state = Tui_input.append_history state (entry ~mode:Tui_input.Shell "ls") in
  check "duplicate needs mode" (List.length state.Tui_input.history = 2);
  let state = Tui_input.append_history state (entry ~mode:Tui_input.Shell "ls") in
  check "duplicate exact dropped" (List.length state.Tui_input.history = 2);

  (* history.tsx appendPrompt/removePrompt boundaries: a chip
     ending exactly at the removed range start survives, one
     starting exactly at its end shifts, one overlapping drops;
     mentionless parts ride along untouched *)
  let state =
    {
      (Tui_input.of_text "keep") with
      Tui_input.mentions =
        [ mention Tui_input.Agent "agent" 0 4 "keep" ];
    }
  in
  let restored =
    {
      (entry "back") with
      Tui_input.mentions =
        [
          mention Tui_input.Agent "b" 0 4 "back";
          mention Tui_input.Agent "ghost" 0 0 "";
        ];
      files = [ chip "" 0 0 "data:image/png;base64,AA==" ];
    }
  in
  let appended = Tui_input.append_entry state restored in
  check "append text" (appended.Tui_input.text = "keep\n\nback");
  check "append shifts chip"
    ((List.nth appended.Tui_input.mentions 1).Tui_input.start = 6);
  check "append mentionless unshifted"
    ((List.nth appended.Tui_input.mentions 2).Tui_input.start = 0);
  let removed = Tui_input.remove_restored_at appended "back" 6 in
  check "remove text" (removed.Tui_input.text = "keep");
  check "remove keeps boundary chip"
    (List.exists
       (fun (m : Tui_input.mention) -> m.name = "agent" && m.start = 0)
       removed.Tui_input.mentions);
  check "remove drops restored chip"
    (not
       (List.exists
          (fun (m : Tui_input.mention) -> m.name = "b")
          removed.Tui_input.mentions));
  check "remove keeps mentionless"
    (List.exists
       (fun (m : Tui_input.mention) -> m.name = "ghost")
       removed.Tui_input.mentions
    && List.length removed.Tui_input.files = 1);
  (* typed-after text rejoins with a blank line only when
     neither side already ends/starts with a newline *)
  let typed = { appended with Tui_input.text = "keep\n\nback more" } in
  check "remove rejoins"
    ((Tui_input.remove_restored_at typed "back" 6).Tui_input.text
    = "keep\n\n more");
  let typed_nl = { appended with Tui_input.text = "keep\n\nback\nmore" } in
  check "remove keeps newline join"
    ((Tui_input.remove_restored_at typed_nl "back" 6).Tui_input.text
    = "keep\nmore");

  (* clearPrompt retention: a mentionless agent retains (the
     agents list is non-empty), a skill plus short text does
     not, and the mode survives the clear *)
  let kept state =
    List.length (Tui_input.clear_prompt state).Tui_input.history
  in
  let with_mention m =
    { (Tui_input.of_text "hi") with Tui_input.mentions = [ m ] }
  in
  check "clear mentionless agent kept"
    (kept (with_mention (mention Tui_input.Agent "a" 0 0 "")) = 1);
  check "clear skill dropped"
    (kept (with_mention (mention Tui_input.Skill "s" 0 2 "@s")) = 0);
  let shell =
    {
      (Tui_input.of_text "ls -la") with
      Tui_input.mode = Tui_input.Shell;
      mentions = [ mention Tui_input.Agent "a" 0 0 "" ];
    }
  in
  check "clear keeps shell mode"
    ((Tui_input.clear_prompt shell).Tui_input.mode = Tui_input.Shell);

  (* metadata.tsx: shell reads Shell with no model even when
     an agent is resolved; no agent blanks the row; variant
     sheds with the provider, never before auto *)
  let session = Session.create_new ~title:"Par506" () in
  let meta =
    Tui.create ~agent:"build" ~model:"model-x" ~provider:"prov"
      ~variant:"high" ~auto:true ~color_enabled:false session
  in
  check "metadata variant full"
    (Tui.metadata_visible ~width:100 ~terminal_width:80 meta
    = "Build auto \u{00b7} model-x prov \u{00b7} high");
  check "metadata shell"
    (Tui.metadata_visible ~width:100 ~terminal_width:80
       { meta with Tui.mode = Tui.Shell }
    = "Shell");
  check "metadata no agent blank"
    (Tui.metadata_visible ~width:100 ~terminal_width:80
       { meta with Tui.agent = "" }
    = "");
  check "metadata narrow variant stays"
    (Tui.metadata_visible ~width:100 ~terminal_width:40 meta
    = "auto model-x \u{00b7} high");

  (* placeholderText: takeWidth then trimEnd, so a cut landing
     on the space before the example leaves no trailing space;
     width 44 is the narrow-formula boundary *)
  let tui =
    {
      (Tui.create ~agent:"build" ~model:"m" ~provider:"p"
         ~color_enabled:false session)
      with
      Tui.placeholder_index = 1
    }
  in
  let shown = Tui.placeholder_visible ~terminal_width:20 tui in
  check "placeholder no trailing space"
    (shown = "" || shown.[String.length shown - 1] <> ' ');
  check "placeholder tiny width"
    (Tui.text_width (Tui.placeholder_visible ~terminal_width:6 tui) <= 1);
  print_endline "par506 ok"
