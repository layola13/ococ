(* par690: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run:
   packages/tui/src/{routes/home.tsx,component/logo.tsx,logo.ts,
   component/prompt/{index,autocomplete,metadata}.tsx,
   component/prompt/local-attachment.ts,
   feature-plugins/{home,prompt}/footer.tsx,
   prompt/{history.tsx,stash.tsx,frecency.tsx,attachment.ts},
   util/locale.ts}).

   No provable new 1:1 gap found in this pass (the
   editor-context subsystem and the composer draft media strip
   remain the known gaps recorded earlier, not new findings).
   These probes pin edge semantics no earlier par test names
   directly: Locale.titlecase word boundaries, placeholder
   trimEnd/tiny widths, logo block row counts, metadata limit
   shedding widths, history append cap/duplicate arms,
   appendPrompt/removePrompt separator and chip arms,
   autocomplete hide/expand/destructive arms, and the
   local-attachment/history/frecency parse edges. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par690: " ^ name)

let session = Session.create_new ~title:"par690" ()

let () =
  (* --- util/locale.ts titlecase: /\b\w/g uppercases only a word
     char at a boundary; "_" and digits are word chars, so the
     letter after them stays, and "-" starts a new word --- *)
  check "titlecase plain" (Tui.titlecase "build" = "Build");
  check "titlecase hyphen" (Tui.titlecase "my-agent" = "My-Agent");
  check "titlecase underscore lead" (Tui.titlecase "_plan" = "_plan");
  check "titlecase digit lead" (Tui.titlecase "9lives" = "9lives");
  check "titlecase underscore mid" (Tui.titlecase "a_b" = "A_b");
  check "titlecase space" (Tui.titlecase "plan mode" = "Plan Mode");
  check "titlecase empty" (Tui.titlecase "" = "")

let () =
  (* --- component/prompt/index.tsx placeholderText:
     takeWidth then trimEnd, so a cut landing after a space
     sheds it; the width floor is 1 however narrow --- *)
  let state =
    {
      (Tui.create ~agent:"build" session) with
      Tui.placeholder_index = 1;
    }
  in
  check "placeholder trimEnd after cut"
    (Tui.placeholder_visible ~terminal_width:43 state
     = "Ask anything\u{2026} \"What is the tech stack");
  check "placeholder width floor"
    (Tui.placeholder_visible ~terminal_width:5 state = "A");
  check "placeholder zero width floor"
    (Tui.placeholder_visible ~terminal_width:0 state = "A");
  let shell =
    { state with Tui.mode = Tui.Shell; placeholder_index = 4 }
  in
  check "placeholder shell index wraps"
    (Tui.placeholder_text shell
     = "Run a command\u{2026} \"git status\"")

let () =
  (* --- component/logo.tsx: row counts per form (hidden, go
     slice(1), stacked left slice(1) over right, side by side) --- *)
  let state = Tui.create ~agent:"build" ~color_enabled:false session in
  let rows ~width ~height =
    List.length (Tui.logo_block ~width ~height state)
  in
  check "logo rows hidden" (rows ~width:80 ~height:11 = 0);
  check "logo rows go" (rows ~width:21 ~height:12 = 3);
  check "logo rows stacked" (rows ~width:22 ~height:12 = 7);
  check "logo rows stacked 43" (rows ~width:43 ~height:12 = 7);
  check "logo rows full" (rows ~width:44 ~height:12 = 4)

let () =
  (* --- feature-plugins/prompt/footer.tsx shell hint and
     component/prompt/metadata.tsx limit shedding: the limit
     rides every candidate, auto sheds before the provider, and
     the truncated model keeps variant then limit --- *)
  check "shell hint narrow" (Tui.shell_footer_hints 43 = "esc shell");
  check "shell hint wide"
    (Tui.shell_footer_hints 44 = "esc exit shell mode");
  let state =
    Tui.create ~agent:"build" ~model:"model-x" ~provider:"prov"
      ~variant:"high" ~auto:true ~limit_label:("9 left", false) session
  in
  let text ~width =
    Tui.metadata_layout_text
      (Tui.metadata_layout ~width ~terminal_width:80 state)
  in
  check "metadata limit full"
    (text ~width:40
     = "Build auto \u{00b7} model-x prov \u{00b7} high  9 left");
  check "metadata limit sheds auto"
    (text ~width:39
     = "Build \u{00b7} model-x prov \u{00b7} high  9 left");
  check "metadata limit sheds provider"
    (text ~width:34
     = "Build \u{00b7} model-x \u{00b7} high  9 left");
  (* min-9 truncation floor: a 7-cell model survives whole even
     when the row still overflows *)
  check "metadata limit truncate floor" (text ~width:29 = text ~width:34);
  let long =
    Tui.create ~agent:"build" ~model:"abcdefg hij" ~provider:"prov"
      ~variant:"high" ~limit_label:("9 left", true) session
  in
  check "metadata truncate sheds space before ellipsis"
    (Tui.metadata_layout_text
       (Tui.metadata_layout ~width:29 ~terminal_width:80 long)
     = "Build \u{00b7} abcdefg\u{2026} \u{00b7} high  9 left")

let entry text =
  {
    Tui_input.text;
    mode = Tui_input.Normal;
    pasted = [];
    mentions = [];
    files = [];
    raw = None;
  }

let () =
  (* --- prompt/history.tsx append: a consecutive duplicate is
     suppressed whole-entry (mode included), and the list caps
     at the newest 50 --- *)
  let state = Tui_input.create () in
  let state = Tui_input.append_history state (entry "one") in
  let state = Tui_input.append_history state (entry "one") in
  check "history duplicate suppressed"
    (List.length state.Tui_input.history = 1);
  let state =
    Tui_input.append_history state
      { (entry "one") with mode = Tui_input.Shell }
  in
  check "history duplicate mode differs"
    (List.length state.Tui_input.history = 2);
  let state =
    List.fold_left
      (fun state i ->
        Tui_input.append_history state
          (entry (Printf.sprintf "e%d" i)))
      (Tui_input.create ())
      (List.init 51 (fun i -> i + 1))
  in
  check "history cap keeps newest"
    (List.length state.Tui_input.history = 50
     && (List.hd state.Tui_input.history).Tui_input.text = "e2"
     && (List.nth state.Tui_input.history 49).Tui_input.text = "e51")

let () =
  (* --- prompt/history.tsx appendPrompt/removePrompt via
     draft-stash.ts: the blank separator is always added after a
     non-empty draft (even one ending in a newline), an empty
     restored prompt leaves it behind, and removal rejoins the
     sides only when neither already touches a newline --- *)
  let appended =
    Tui_input.append_entry (Tui_input.of_text "hi\n") (entry "x")
  in
  check "append after newline keeps separator"
    (appended.Tui_input.text = "hi\n\n\nx");
  check "append after newline redo"
    ((Tui_input.clear_restored appended).Tui_input.text = "hi\n");
  let appended =
    Tui_input.append_entry (Tui_input.of_text "hi") (entry "")
  in
  check "append empty leaves separator"
    (appended.Tui_input.text = "hi\n\n"
     && (Tui_input.clear_restored appended).Tui_input.text = "hi\n\n");
  let state =
    {
      (Tui_input.of_text "a\n\nrestoredtyped") with
      Tui_input.restored = [ ("restored", 3) ];
    }
  in
  check "remove rejoins with separator"
    ((Tui_input.clear_restored state).Tui_input.text
     = "a\n\ntyped");
  let state =
    {
      (Tui_input.of_text "a\n\nrestored\n\ntyped") with
      Tui_input.restored = [ ("restored", 3) ];
    }
  in
  check "remove keeps existing separator"
    ((Tui_input.clear_restored state).Tui_input.text
     = "a\n\ntyped");
  (* chips inside the removed range drop, later chips shift,
     a mentionless agent stays *)
  let mention name start stop text =
    {
      Tui_input.kind = Tui_input.Agent;
      name;
      start;
      stop;
      text;
      path = None;
    }
  in
  let state =
    {
      (Tui_input.of_text "a\n\n@in rest @out") with
      Tui_input.restored = [ ("@in rest", 3) ];
      mentions =
        [
          mention "in" 3 6 "@in";
          mention "out" 12 16 "@out";
          mention "ghost" 0 0 "";
        ];
    }
  in
  let cleared = Tui_input.clear_restored state in
  check "remove drops inside chip shifts later"
    (cleared.Tui_input.text = "a\n\n @out"
     && List.map
          (fun (m : Tui_input.mention) -> (m.name, m.start, m.stop))
          cleared.Tui_input.mentions
        = [ ("out", 4, 8); ("ghost", 0, 0) ])

let popup mode index options selected =
  {
    (Tui_input.of_text "@x") with
    Tui_input.autocomplete =
      Some
        {
          Tui_input.mode;
          index;
          query = "x";
          options;
          selected;
          failed = false;
          confirming = None;
        };
  }

let () =
  (* --- component/prompt/autocomplete.tsx hide(removeToken):
     only the command token is deleted; expandDirectory strips
     one "@" and trailing whitespace before adding the slash,
     and a backslash ending becomes "/" in reference mode --- *)
  let opt value =
    Tui_input.completion_option ~kind:Tui_input.OFile
      ~is_directory:true ~display:value value
  in
  let state =
    {
      (Tui_input.of_text "/cmd") with
      Tui_input.autocomplete =
        Some
          {
            Tui_input.mode = Tui_input.Command;
            index = 0;
            query = "cmd";
            options = [];
            selected = 0;
            failed = false;
            confirming = None;
          };
    }
  in
  check "hide removes command token"
    ((Tui_input.autocomplete_hide state true).Tui_input.text = "");
  check "hide keeps command token"
    ((Tui_input.autocomplete_hide state false).Tui_input.text = "/cmd");
  let state = popup Tui_input.Reference 0 [ opt "src\\" ] 0 in
  let state, _ = Tui_input.autocomplete_complete state in
  check "expand backslash directory" (state.Tui_input.text = "@src/");
  let state = popup Tui_input.Directory 0 [ opt "@foo " ] 0 in
  let state, _ = Tui_input.autocomplete_complete state in
  check "expand strips at and trailing space"
    (state.Tui_input.text = "foo/");
  (* triggerDestructive: the second ctrl+d removes the recent
     and clamps the selection to the shrunk list *)
  let recent value =
    Tui_input.completion_option ~kind:Tui_input.OFile
      ~is_directory:true ~display:value ~description:"recent"
      ~server_path:value value
  in
  let state =
    popup Tui_input.Directory 0 [ recent "/a"; recent "/b" ] 1
  in
  let state, _ = Tui_input.autocomplete_destructive state in
  check "destructive arms first"
    (match state.Tui_input.autocomplete with
     | Some ac -> ac.Tui_input.confirming = Some "/b"
     | None -> false);
  let state, action = Tui_input.autocomplete_destructive state in
  check "destructive removes and clamps"
    (action = Tui_input.Remove_directory_recent "/b"
     &&
     match state.Tui_input.autocomplete with
     | Some ac ->
         ac.Tui_input.selected = 0
         && ac.Tui_input.confirming = None
         && List.length ac.Tui_input.options = 1
     | None -> false)

let () =
  (* --- component/prompt/local-attachment.ts mime table and
     keptVideoExtension, prompt/history.tsx data-media gate,
     promptServer origin, isServerFile --- *)
  check "mime dotfile none" (Prompt_attach.mime_of_path ".png" = None);
  check "mime upper ext"
    (Prompt_attach.mime_of_path "a.PNG" = Some "image/png");
  check "mime trailing slash"
    (Prompt_attach.mime_of_path "a.png/" = Some "image/png");
  check "mime double ext none"
    (Prompt_attach.mime_of_path "a.tar.gz" = None);
  check "kept ext jpeg first"
    (Prompt_attach.kept_extension "image/jpeg" = ".jpeg");
  check "kept ext case folded"
    (Prompt_attach.kept_extension "IMAGE/JPEG" = ".jpeg");
  check "kept ext unknown subtype"
    (Prompt_attach.kept_extension "video/x-matroska" = ".x-matroska");
  check "kept ext strips dot"
    (Prompt_attach.kept_extension "video/vnd.foo+bar" = ".vndfoo+bar");
  check "kept ext short mime" (Prompt_attach.kept_extension "v" = ".");
  check "data media empty subtype"
    (Prompt_attach.data_media_uri "data:image/;base64,x" = None);
  check "data media empty payload"
    (Prompt_attach.data_media_uri "data:image/png;base64,"
     = Some ("image/png", ""));
  check "data media case sensitive"
    (Prompt_attach.data_media_uri "data:IMAGE/png;base64,x" = None);
  check "data media charset rejected"
    (Prompt_attach.data_media_uri
       "data:video/mp4;charset=utf-8;base64,x"
     = None);
  check "prompt server default port"
    (Prompt_attach.prompt_server (Some "https://EXAMPLE.com:443/p")
     = "https://example.com");
  check "prompt server kept port"
    (Prompt_attach.prompt_server (Some "http://example.com:8080")
     = "http://example.com:8080");
  check "prompt server opaque"
    (Prompt_attach.prompt_server (Some "file:///tmp") = "null");
  check "prompt server unparseable"
    (Prompt_attach.prompt_server (Some "not a url") = "");
  let chip label path =
    {
      Tui_input.uri = "file:///x.png";
      name = None;
      description = None;
      path;
      server = None;
      label;
      start = 0;
      stop = 0;
    }
  in
  check "server file mentionless"
    (Prompt_attach.is_server_file (chip "" None));
  check "server file empty path"
    (Prompt_attach.is_server_file (chip "" (Some "")));
  check "server file at mention"
    (not (Prompt_attach.is_server_file (chip "@x.png" None)));
  check "server file local path"
    (not (Prompt_attach.is_server_file (chip "" (Some "/x.png"))))

let () =
  (* --- prompt/history.tsx parsePromptHistory: invalid lines
     skip, the newest 50 stay; prompt/frecency.tsx score decays
     by age in days, a future lastOpen amplifying --- *)
  let line i =
    Printf.sprintf "{\"text\":\"e%d\",\"pasted\":[]}" i
  in
  let text =
    "not json\n"
    ^ String.concat "\n" (List.init 51 (fun i -> line (i + 1)))
    ^ "\n{\"text\":1,\"pasted\":[]}\n"
  in
  let entries = Prompt_attach.parse_history text in
  check "parse history cap and skip"
    (List.length entries = 50
     && (List.hd entries).Tui_input.text = "e2");
  let entries =
    Prompt_attach.parse_frecency
      "{\"path\":\"/a\",\"frequency\":10,\"lastOpen\":0}\n"
  in
  let day = 86400000. in
  check "frecency future amplifies"
    (Prompt_attach.frecency_score entries ~now_ms:(-.day /. 2.) "/a"
     = 20.);
  check "frecency unknown zero"
    (Prompt_attach.frecency_score entries ~now_ms:0. "/zzz" = 0.)

let () = print_endline "par690 ok"
