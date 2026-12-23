(* par666: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run: routes/home.tsx,
   feature-plugins/{home/footer,prompt/{footer,goal,btw}}.tsx,
   component/{logo,prompt/{index,autocomplete,metadata,move,
   draft-stash,local-attachment}}.tsx/ts, prompt/{attachment,
   codec,content,directory-completion,directory-recents,display,
   frecency,history,mention,parse,part,reference-completion,
   restore,stash,traits}.ts/tsx, routes/session/composer/
   {index,tabs,scripts-tab,shell-tab,subagents-tab,
   terminals-tab}.tsx/ts).

   Gap fixed: nested @alias/... listing filtered walked entries
   by alias prefix alone, so when references repeat a name the
   entries of every same-named root were listed (and a longer
   alias's subtree leaked the shorter alias's entries under the
   same prefix).  matchReferenceQuery picks one reference --
   longest name, first registered among equals (toSorted is
   stable) -- and listReferenceEntries walks only its root, so
   entries whose server path lies outside the matched root are
   now dropped; entries without a server path stay.  The
   command display sort and the paste-label expansion order
   likewise take the JS stable sort.  The editor-context
   subsystem, the ses_ mention and the composer draft media
   strip remain the known gaps recorded earlier.  The rest of
   this test pins edge semantics probed in this lane that no
   earlier par test names directly. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par666: " ^ name)

(* --- feature-plugins/prompt/footer.tsx promptFooterLayout:
   available = width - min(28, width/2) over the already
   terminal-minus-8 width; every candidate is tried with the
   shortcuts before any is tried without them, so extras shed
   to keep the shortcuts and the shortcuts shed only when no
   candidate fits beside them.  An empty usage still leaves
   the shortcuts their own branch, and nothing fitting at all
   hides both. --- *)

let () =
  let layout = Tui_util.prompt_footer_layout in
  check "footer room reserves the location half"
    (Tui_util.prompt_footer_room 64 = 28
    && Tui_util.prompt_footer_room 36 = 14
    && Tui_util.prompt_footer_room 100 = 64
    && Tui_util.prompt_footer_room 8 = 0
    && Tui_util.prompt_footer_room 0 = 0);
  (* width 56 -> available 28: core+extras+shortcuts and
     core+one-extra+shortcuts overflow, core+shortcuts fits *)
  check "footer sheds all extras before shortcuts"
    (layout ~width:56 ~core:[ "12345678" ]
       ~extras:[ "abcdefghij"; "klmnopqrst" ]
       ~shortcuts:[ "ctrl+p commands" ]
     = ([ "12345678" ], true));
  (* shortcuts too wide beside even the core: the fullest
     usage that fits alone wins, extras included *)
  check "footer keeps extras when shortcuts cannot fit"
    (layout ~width:56 ~core:[ "12345678" ]
       ~extras:[ "abcdefghij"; "klmnopqrst" ]
       ~shortcuts:[ String.make 30 's' ]
     = ([ "12345678"; "abcdefghij" ], false));
  check "footer neither usage nor shortcuts fit"
    (layout ~width:56 ~core:[ String.make 40 'c' ] ~extras:[]
       ~shortcuts:[ String.make 40 's' ]
     = ([], false));
  check "footer zero width hides both"
    (layout ~width:0 ~core:[ "c" ] ~extras:[] ~shortcuts:[ "s" ]
     = ([], false));
  (* no core: the extras are still usage candidates, and the
     empty candidate they shed to is not a usage row *)
  check "footer extras without core"
    (layout ~width:56 ~core:[] ~extras:[ "cache" ]
       ~shortcuts:[ "ctrl+p commands" ]
     = ([ "cache" ], true));
  check "footer no usage at all keeps fitting shortcuts"
    (layout ~width:56 ~core:[] ~extras:[]
       ~shortcuts:[ "ctrl+p commands" ]
     = ([], true))

(* --- component/prompt/metadata.tsx: the variant and the usage
   limit ride in every candidate and in the truncated suffix,
   so a long model truncates to the 9-cell floor rather than
   shedding them; an empty variant or limit text is falsy and
   shows no segment at all --- *)

let () =
  let session = Session.create_new ~title:"par666" () in
  let state =
    Tui.create ~agent:"build" ~model:(String.make 30 'a')
      ~variant:"high" ~limit_label:("$5 left", true) session
  in
  let layout = Tui.metadata_layout ~width:30 ~terminal_width:80 state in
  check "metadata truncation keeps variant and limit"
    (layout.m_model = String.make 8 'a' ^ "\u{2026}"
    && layout.m_variant = Some "high"
    && layout.m_limit = Some ("$5 left", true));
  check "metadata truncated row text"
    (Tui.metadata_layout_text layout
     = "Build \u{b7} " ^ String.make 8 'a'
       ^ "\u{2026} \u{b7} high  $5 left");
  let empty =
    Tui.create ~agent:"build" ~model:"m" ~provider:"p" ~variant:""
      ~limit_label:("", true) session
  in
  check "metadata empty variant and limit show nothing"
    (Tui.metadata_visible ~width:80 ~terminal_width:80 empty
     = "Build \u{b7} m p")

(* --- input.word.forward/backward (config/keybind.ts): a step
   skips spaces, then one run of word chars (alphanumeric,
   underscore, non-ASCII) or one run of punctuation; only
   space/tab/newline/CR are spaces, so a vertical tab is
   punctuation and a no-break space joins the word --- *)

let () =
  let fwd = Tui_input.word_forward and back = Tui_input.word_backward in
  check "word forward over word chars" (fwd "foo_bar baz" 0 = 7);
  check "word forward stops at punctuation" (fwd "foo.bar" 0 = 3);
  check "word forward over punctuation run" (fwd "foo...bar" 3 = 6);
  check "word forward skips leading spaces" (fwd "  foo" 0 = 5);
  check "word forward trailing spaces reach the end"
    (fwd "foo  " 3 = 5);
  check "word forward digits and underscore" (fwd "a1_ b" 0 = 3);
  check "word forward nbsp joins the word"
    (fwd "a\u{a0}b" 0 = String.length "a\u{a0}b");
  check "word forward vertical tab is punctuation"
    (fwd "a\x0bb" 1 = 2);
  check "word backward over word chars" (back "foo bar" 7 = 4);
  check "word backward stops at punctuation" (back "foo.bar" 7 = 4);
  check "word backward over punctuation run" (back "foo...bar" 6 = 3);
  check "word backward skips spaces then punctuation"
    (back "foo. bar" 5 = 3);
  check "word backward at the start" (back "foo" 0 = 0);
  check "word forward at the end" (fwd "foo" 3 = 3)

(* --- visual column to offset (prompt textarea up/down): a
   column inside a wide grapheme lands before it, never inside
   it, and a column past the row end clamps to the row end --- *)

let () =
  let state = Tui_input.of_text "a\u{4e2d}\u{6587}b" in
  let at col =
    Tui_input.offset_at_visual_col state 0
      (String.length state.text) col
  in
  check "visual col zero" (at 0 = 0);
  check "visual col after ascii" (at 1 = 1);
  check "visual col inside wide char lands before it" (at 2 = 1);
  check "visual col after wide char" (at 3 = 4);
  check "visual col inside second wide char" (at 4 = 4);
  check "visual col after second wide char" (at 5 = 7);
  check "visual col at row end" (at 6 = 8);
  check "visual col past row end clamps" (at 99 = 8)

(* --- chip range adjustment on an edit (syncExtmarksWithPrompt
   Parts): a chip ending at the edit start stays, a chip
   starting at the edit end shifts by the length delta, an
   overlapped chip drops; an insertion at a chip's start
   pushes it right, at its end leaves it.  A mentionless
   agent/skill drops on the first edit, a mentionless file or
   reference part stays. --- *)

let () =
  let adjust = Tui_input.adjust_range in
  check "chip ending at edit start stays" (adjust 5 8 2 (0, 5) = Some (0, 5));
  check "chip starting at edit end shifts" (adjust 5 8 2 (8, 10) = Some (7, 9));
  check "chip spanning the edit drops" (adjust 5 8 2 (5, 8) = None);
  check "chip overlapped at its tail drops" (adjust 5 8 2 (3, 7) = None);
  check "insertion at chip start pushes it"
    (adjust 5 5 3 (5, 8) = Some (8, 11));
  check "insertion at chip end leaves it" (adjust 5 5 3 (2, 5) = Some (2, 5));
  let mention kind text : Tui_input.mention =
    { kind; name = "x"; start = 0; stop = String.length text; text; path = None }
  in
  check "mentionless agent drops on edit"
    (not (Tui_input.sync_keeps_mention (mention Agent "")));
  check "mentionless skill drops on edit"
    (not (Tui_input.sync_keeps_mention (mention Skill "")));
  check "mentionless file stays on edit"
    (Tui_input.sync_keeps_mention (mention File ""));
  check "mentionless reference stays on edit"
    (Tui_input.sync_keeps_mention (mention Reference ""));
  check "named agent stays on edit"
    (Tui_input.sync_keeps_mention (mention Agent "@x"))

(* --- prompt/attachment.ts promptAttachmentLabel: numbering is
   past the highest existing label of the same kind, read as a
   number, so a recalled [Image 007] counts on from 7 and a
   [PDF 9] does not move the image count --- *)

let () =
  let chip label : Tui_input.file_chip =
    {
      uri = "data:image/png;base64,AAA";
      name = None;
      description = None;
      path = None;
      server = None;
      label;
      start = 0;
      stop = String.length label;
    }
  in
  let label files uri = Prompt_attach.label_for files uri in
  check "image label counts past leading zeros"
    (label [ chip "[Image 007]" ] "data:image/png;base64,BBB"
     = Some "[Image 8]");
  check "pdf label does not move image count"
    (label [ chip "[PDF 9]" ] "data:image/png;base64,BBB"
     = Some "[Image 1]");
  check "image label does not move pdf count"
    (label [ chip "[Image 9]" ] "data:application/pdf;base64,BBB"
     = Some "[PDF 1]");
  check "malformed label does not count"
    (label [ chip "[Image x]"; chip "[Image 2] " ]
       "data:image/png;base64,BBB"
     = Some "[Image 1]");
  check "unsupported inline attachment has no label"
    (label [] "data:text/plain;base64,BBB" = None)

(* --- component/prompt/local-attachment.ts: keptVideoExtension
   slices six chars (the "video/"/"image/" prefix) and strips
   to word chars, plus and minus; normalizePastedFilepath
   strips quote runs at both ends, maps a WSL drive, unescapes
   backslashes except before a line terminator, and keeps a
   trailing backslash --- *)

let () =
  check "kept extension known mime"
    (Prompt_attach.kept_extension "image/jpeg" = ".jpeg");
  check "kept extension unknown video subtype"
    (Prompt_attach.kept_extension "video/x-matroska" = ".x-matroska");
  check "kept extension unknown image subtype"
    (Prompt_attach.kept_extension "image/heic" = ".heic");
  check "kept extension strips punctuation"
    (Prompt_attach.kept_extension "video/mp4; codecs=x" = ".mp4codecsx");
  let norm = Prompt_attach.normalize_filepath in
  check "normalize strips quote runs" (norm "'\"/tmp/x.png\"'" = "/tmp/x.png");
  check "normalize wsl drive" (norm "C:\\Users\\a.png" = "/mnt/c/Users/a.png");
  check "normalize unescapes backslash" (norm "/tmp/a\\ b.png" = "/tmp/a b.png");
  check "normalize keeps trailing backslash" (norm "/tmp/a\\" = "/tmp/a\\");
  check "normalize backslash before newline is literal"
    (norm "/tmp/a\\\nb" = "/tmp/a\\\nb")

(* --- prompt/reference-completion.ts matchReferenceQuery +
   listReferenceEntries: a nested @alias/... lists only the
   matched reference's root -- duplicate names take the first
   registered root, a longer alias shadows the shorter one's
   subtree, and a sibling root sharing the string prefix is
   outside.  Entries without a server path stay. --- *)

let () =
  let opt ?description ?(is_directory = false) ?server_path ~kind
      ~display value =
    Tui_input.completion_option ?description ~is_directory ?server_path
      ~kind ~display value
  in
  let refreshed text candidates =
    let state =
      Tui_input.refresh_autocomplete (Tui_input.of_text text) candidates
    in
    match state.autocomplete with Some ac -> ac.options | None -> []
  in
  let paths options =
    List.map
      (fun (o : Tui_input.completion_option) -> o.server_path)
      options
  in
  let references =
    [
      opt ~kind:Tui_input.OReference ~is_directory:true
        ~server_path:"/refs/one" ~display:"@docs" "docs";
      opt ~kind:Tui_input.OReference ~is_directory:true
        ~server_path:"/refs/two" ~display:"@docs" "docs";
    ]
  in
  let files =
    [
      opt ~kind:Tui_input.OReference ~server_path:"/refs/one/a.txt"
        ~display:"docs/a.txt" "docs/a.txt";
      opt ~kind:Tui_input.OReference ~server_path:"/refs/two/b.txt"
        ~display:"docs/b.txt" "docs/b.txt";
      opt ~kind:Tui_input.OReference ~server_path:"/refs/one2/c.txt"
        ~display:"docs/c.txt" "docs/c.txt";
      opt ~kind:Tui_input.OReference ~display:"docs/d.txt" "docs/d.txt";
    ]
  in
  let candidates = { Tui_input.no_candidates with references; files } in
  check "duplicate alias lists first root only"
    (paths (refreshed "@docs/" candidates)
    = [ Some "/refs/one/a.txt"; None ]);
  let candidates =
    {
      candidates with
      references =
        [
          opt ~kind:Tui_input.OReference ~is_directory:true
            ~server_path:"/refs/one/" ~display:"@docs" "docs";
          List.nth references 1;
        ];
    }
  in
  check "root trailing slash"
    (paths (refreshed "@docs/" candidates)
    = [ Some "/refs/one/a.txt"; None ]);
  let references =
    [
      opt ~kind:Tui_input.OReference ~is_directory:true
        ~server_path:"/refs/docs" ~display:"@docs" "docs";
      opt ~kind:Tui_input.OReference ~is_directory:true
        ~server_path:"/refs/sub" ~display:"@docs/sub" "docs/sub";
    ]
  in
  let files =
    [
      opt ~kind:Tui_input.OReference ~server_path:"/refs/docs/top.txt"
        ~display:"docs/top.txt" "docs/top.txt";
      opt ~kind:Tui_input.OReference
        ~server_path:"/refs/docs/sub/from-docs.txt"
        ~display:"docs/sub/from-docs.txt" "docs/sub/from-docs.txt";
      opt ~kind:Tui_input.OReference
        ~server_path:"/refs/sub/from-sub.txt"
        ~display:"docs/sub/from-sub.txt" "docs/sub/from-sub.txt";
    ]
  in
  let candidates = { Tui_input.no_candidates with references; files } in
  check "longest alias root wins"
    (paths (refreshed "@docs/sub/" candidates)
    = [ Some "/refs/sub/from-sub.txt" ]);
  check "shorter alias direct entries"
    (paths (refreshed "@docs/" candidates)
    = [ Some "/refs/docs/top.txt" ]);
  (* autocomplete.tsx commands sort is stable: duplicate displays
     keep registration order *)
  let commands =
    [
      opt ~kind:Tui_input.OCommand ~description:"first" ~display:"/dup"
        "dup";
      opt ~kind:Tui_input.OCommand ~description:"aaa" ~display:"/aaa"
        "aaa";
      opt ~kind:Tui_input.OCommand ~description:"second" ~display:"/dup"
        "dup";
    ]
  in
  check "duplicate command displays stable"
    (List.map
       (fun (o : Tui_input.completion_option) -> o.description)
       (refreshed "/" { Tui_input.no_candidates with commands })
    = [ Some "aaa"; Some "first"; Some "second" ])

(* --- prompt/part.ts expandPastedTextPlaceholders: toSorted by
   source start is stable, so paste chips sharing a start expand
   in composer order --- *)

let () =
  let root = Filename.get_temp_dir_name () in
  let session =
    Session.create_new ~projectID:"par666"
      ~location:{ Session.directory = root; workspaceID = None }
      ()
  in
  let tui =
    Tui.create ~agent:"build" ~model:"some-model" ~provider:"opencode"
      ~directory:root ~color_enabled:false session
  in
  let base = Tui_app.create ~width:80 ~height:24 tui in
  let label = "[Pasted ~3 lines]" in
  let chip text =
    { Tui_input.text; label; start = 0; stop = String.length label }
  in
  let state =
    {
      base with
      Tui_app.input =
        {
          base.Tui_app.input with
          Tui_input.text = label ^ " and " ^ label;
          pasted = [ chip "FIRST"; chip "SECOND" ];
          anchor = None;
          cursor = 39;
        };
    }
  in
  check "equal-start pastes expand in order"
    (Tui_app.clipboard_text state (label ^ " and " ^ label)
    = "FIRST and SECOND")

let () = print_endline "par666 ok"
