(* par570: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run: routes/home.tsx,
   component/prompt/{index,autocomplete,metadata,move,
   draft-stash,local-attachment}.tsx/ts, prompt/{attachment,
   content,directory-completion,display,frecency,history,
   mention,parse,restore}.ts/tsx, feature-plugins/{home,prompt}
   footer/btw/goal, routes/session/composer/{index,tabs,
   subagents-tab,shell-tab,scripts-tab,terminals-tab}.tsx/ts,
   util/session.ts; Rust cli-rs tui home/composer read only as a
   cross-check, TS wins where they diverge).

   No provable 1:1 gap found in this lane: home padding /
   placeholders / update notification, submit and queue gates,
   clearPrompt retention, paste folding and re-paste expansion,
   history append/remove, autocomplete insert/move, directory
   completion and recents, attachment labels, metadata shedding,
   frecency parsing/scoring, and composer tab movement were
   rechecked item by item and matched (editor-context and the
   composer draft media strip remain the known gaps recorded
   earlier, not new findings). This test pins edge semantics
   probed in this lane that par562/par566 did not pin; zero
   library change. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par570: " ^ name)

let entry text =
  { Tui_input.text; mode = Tui_input.Normal; pasted = []; mentions = [];
      raw = None;
    files = [] }

(* --- component/prompt/index.tsx clearPrompt retention: a
       skill-only mention does not retain the draft, a reference
       mention is a file part and does --- *)

let () =
  let mention kind =
    { Tui_input.kind; name = "x"; start = 0; stop = 2; text = "@x";
      path = None }
  in
  let skill =
    { (Tui_input.of_text "@x") with mentions = [ mention Tui_input.Skill ] }
  in
  check "clear skill-only not retained"
    ((Tui_input.clear_prompt skill).history = []);
  let reference =
    { (Tui_input.of_text "@x") with
      mentions = [ mention Tui_input.Reference ] }
  in
  check "clear reference-only retained"
    (List.length (Tui_input.clear_prompt reference).history = 1)

(* --- prompt/history.tsx appendPrompt / removePrompt: appending
       an empty entry still adds the blank-line separator and
       does not carry the shell mode over; removing a restored
       entry joins the halves with a blank line unless a side
       already ends/starts with a newline --- *)

let () =
  let s = { (Tui_input.of_text "draft") with mode = Tui_input.Shell } in
  let s = Tui_input.append_entry s (entry "") in
  check "append empty keeps separator" (s.text = "draft\n\n");
  check "append empty mode not carried" (s.mode = Tui_input.Normal);
  let s =
    { (Tui_input.of_text "aa\n\nbb cc") with restored = [ ("bb", 4) ] }
  in
  check "remove restored joiner"
    ((Tui_input.clear_restored s).text = "aa\n\n cc");
  let s = { (Tui_input.of_text "aa bb cc") with restored = [ ("bb", 3) ] } in
  check "remove restored no separator"
    ((Tui_input.clear_restored s).text = "aa \n\n cc")

(* --- prompt/restore.ts expandPromptInputPastedText: ranges are
       spliced in start order; a range past the end appends --- *)

let () =
  check "expand past end"
    (Tui_input.expand_tracked "abc" [ (9, 12, "X") ] = "abcX");
  check "expand two ranges"
    (Tui_input.expand_tracked "a-b-c" [ (4, 5, "C"); (0, 1, "A") ]
     = "A-b-C")

(* --- prompt/display.ts mention/slash triggers and parse.ts
       parseSlashHead with the /\s/ separator (prompt/index.tsx
       argumentSlash): NBSP and CR are JS \s, an @ inside a word
       is no mention, a slash inside the query kills the slash
       trigger (offsets are ococ byte offsets) --- *)

let () =
  check "mention after nbsp"
    (Tui_input.mention_trigger "a\194\160@x" 5 = Some 3);
  check "mention inside word" (Tui_input.mention_trigger "a@x" 3 = None);
  check "slash inner slash" (Tui_input.slash_trigger "/a/b" 4 = None);
  check "slash after word" (Tui_input.slash_trigger "a /b" 4 = Some 2);
  check "slash nbsp in query"
    (Tui_input.slash_trigger "/a\194\160b" 5 = None);
  check "slash head nbsp separator"
    (Tui_input.slash_head_js "/cd\194\160/tmp x" = Some ("cd", "/tmp x"));
  check "slash head cr separator"
    (Tui_input.slash_head_js "/cd\r/tmp" = Some ("cd", "/tmp"))

(* --- prompt/directory-completion.ts: "../.." searches the
       resolved parent with the typed prefix kept, "~//etc"
       resolves the absolute parent to / while keeping the ~//
       prefix, "..." is a plain leaf query; dot-directories stay
       hidden on an empty leaf; recents abbreviate only paths
       under home --- *)

let () =
  let search query =
    let directory, prefix, leaf =
      Tui_input.directory_search ~root:"/proj" ~home:"/home/u" query
    in
    (Tui_input.normalize_posix_path directory, prefix, leaf)
  in
  check "dir dotdot chain" (search "../.." = ("/", "../../", ""));
  check "dir tilde double slash"
    (search "~//etc" = ("/", "~//", "etc"));
  check "dir triple dot leaf" (search "..." = ("/proj", "", "..."));
  check "dir matches hidden empty"
    (not (Tui_input.directory_matches ".git" ""));
  check "dir matches hidden dot" (Tui_input.directory_matches ".git" ".");
  check "dir matches case" (Tui_input.directory_matches "Src" "s");
  check "recent root home"
    (Tui_input.directory_recent_value ~home:"/" "/etc" = "~/etc");
  check "recent home itself"
    (Tui_input.directory_recent_value ~home:"/home/u" "/home/u" = "~");
  check "recent sibling prefix"
    (Tui_input.directory_recent_value ~home:"/home/u" "/home/u2/x"
     = "/home/u2/x")

(* --- prompt/attachment.ts label: only Image reuses an existing
       label for the same uri, PDF/Video always take max+1; a
       file: video needs the extension at the very end --- *)

let () =
  let chip label uri =
    { Tui_input.uri; name = None; description = None; path = None;
      server = None; label; start = 0; stop = String.length label }
  in
  check "label pdf no reuse"
    (Prompt_attach.label_for
       [ chip "[PDF 3]" "data:application/pdf;base64,x" ]
       "data:application/pdf;base64,x"
     = Some "[PDF 4]");
  check "label video file upper"
    (Prompt_attach.label_for [] "file:///tmp/A.MP4" = Some "[Video 1]");
  check "label video query not video"
    (Prompt_attach.label_for [] "file:///tmp/a.mp4?x=1" = None);
  check "label image leading zeros"
    (Prompt_attach.label_for
       [ chip "[Image 007]" "data:image/png;base64,y" ]
       "data:image/png;base64,x"
     = Some "[Image 8]")

(* --- component/prompt/metadata.tsx: shell mode shows "Shell",
       terminal width < 44 drops agent and provider, 44 keeps
       both --- *)

let () =
  let session = Session.create_new ~title:"par570" () in
  let tui =
    Tui.create ~agent:"build" ~model:"m" ~provider:"p"
      ~directory:"/tmp" ~color_enabled:false session
  in
  check "meta shell"
    (Tui.metadata_visible ~width:80 ~terminal_width:80
       { tui with Tui.mode = Tui.Shell }
     = "Shell");
  check "meta narrow drops agent provider"
    (Tui.metadata_visible ~width:80 ~terminal_width:43 tui = "m");
  check "meta width44 keeps agent provider"
    (Tui.metadata_visible ~width:80 ~terminal_width:44 tui
     = "Build \194\183 m p")

(* --- component/prompt/autocomplete.tsx move wraps; prompt
       paste folds at 3 lines and an adjacent re-paste of the
       same text expands the chip --- *)

let () =
  let opt v = Tui_input.completion_option ~kind:Tui_input.OFile ~display:v v in
  let ac =
    { Tui_input.mode = Tui_input.Reference; index = 0; query = "";
      options = [ opt "a"; opt "b" ]; selected = 0; failed = false;
      confirming = None }
  in
  let s = { (Tui_input.of_text "@") with autocomplete = Some ac } in
  let s = Tui_input.autocomplete_move s (-1) in
  check "autocomplete move wraps"
    (match s.autocomplete with Some a -> a.selected = 1 | None -> false);
  let big = "l1\nl2\nl3" in
  let s = Tui_input.paste (Tui_input.create ()) big in
  check "paste folded" (s.text = "[Pasted ~3 lines] " && s.cursor = 18);
  let s = Tui_input.paste s big in
  check "paste again expands" (s.text = "l1\nl2\nl3 ")

(* --- prompt/frecency.tsx: a __proto__ path never becomes an
       entry, a null line voids the whole file, and the score
       frequency / (1 + age_days) goes negative for a future
       lastOpen --- *)

let () =
  let entries =
    Prompt_attach.parse_frecency
      "{\"path\":\"__proto__\",\"frequency\":9,\"lastOpen\":9}\n\
       {\"path\":\"/a\",\"frequency\":1,\"lastOpen\":1}\n"
  in
  check "frecency proto dropped" (List.length entries = 1);
  let entries =
    Prompt_attach.parse_frecency
      "null\n{\"path\":\"/a\",\"frequency\":1,\"lastOpen\":1}\n"
  in
  check "frecency null line voids file" (entries = []);
  check "frecency future score"
    (Prompt_attach.frecency_score
       [ { Prompt_attach.frecency_path = "/a"; frequency = 10.;
           last_open = 86400000. *. 2.; frecency_raw = None } ]
       ~now_ms:0. "/a"
     = -10.)

(* --- routes/session/composer/terminals-tab.tsx: selection may
       be undefined (-1); select is then a no-op, down lands on
       the first row, up lands on "+ New terminal" --- *)

let () =
  let c =
    Tui_sidebar.create_composer ~open_:true
      ~registered:[ Tui_sidebar.Terminals ] ()
  in
  let c =
    { c with
      Tui_sidebar.active_tab = Tui_sidebar.Terminals;
      entries =
        [ (Tui_sidebar.Terminals, [ "t1"; "+ New terminal" ]) ];
      selected = -1 }
  in
  let _, action = Tui_sidebar.step_composer c Tui_sidebar.Return in
  check "terminals return unselected"
    (action = Tui_sidebar.Composer_continue);
  let c', _ = Tui_sidebar.step_composer c Tui_sidebar.Down in
  check "terminals down unselected" (c'.selected = 0);
  let c', _ = Tui_sidebar.step_composer c Tui_sidebar.Up in
  check "terminals up unselected" (c'.selected = 1)
