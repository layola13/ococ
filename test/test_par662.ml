(* par662: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run:
   packages/tui/src/component/prompt/{index,autocomplete,metadata,
   move}.tsx, prompt/{history,display,parse,content,attachment,
   directory-completion,reference-completion,local-attachment,
   draft-stash,stash,frecency}.ts/tsx, routes/home.tsx,
   feature-plugins/{home,prompt}/footer.tsx,
   routes/session/composer/tabs.ts).

   No provable new 1:1 gap found in this lane (par642/par646/
   par650/par654 had just rescanned the same surfaces and par658
   fixed the /cd parent-chain prefix; the editor-context
   subsystem and the composer draft media strip remain the known
   gaps recorded earlier, not new findings).  This test pins
   edge semantics probed in this lane; zero library change. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par662: " ^ name)

let entry text mode : Tui_input.history_entry =
  { text; mode; pasted = []; mentions = []; files = []; raw = None }

(* --- prompt/history.tsx usePromptHistory.move --- *)

let () =
  let history = [ entry "old" Normal; entry "new" Shell ] in
  let state =
    { (Tui_input.of_text ~history "draft") with mode = Shell }
  in
  (* Down at the live draft goes nowhere; up recalls newest
     first, saving the draft (text and mode) for the way back. *)
  check "history down at draft" (Tui_input.history_move state 1 = None);
  let recalled, state =
    match Tui_input.history_move state (-1) with
    | Some pair -> pair
    | None -> failwith "par662: history recall"
  in
  check "history newest first" (recalled.text = "new");
  let state = Tui_input.apply_history_entry state recalled false in
  check "history recall mode" (state.mode = Shell);
  check "history recall cursor home" (state.cursor = 0);
  (* An edited shown entry refuses to move in either direction
     while it is non-empty; clearing it lets the move through
     (the guard is `index < 0 && input && entry.text !== input`). *)
  let edited = { state with text = "new!" } in
  check "history edited refuses up"
    (Tui_input.history_move edited (-1) = None);
  check "history edited refuses down"
    (Tui_input.history_move edited 1 = None);
  let cleared = { state with text = "" } in
  check "history cleared moves"
    (match Tui_input.history_move cleared (-1) with
     | Some (older, _) -> older.text = "old"
     | None -> false);
  (* At the oldest entry up is out of bounds; down walks back
     to the saved draft with its mode, cursor at the end. *)
  let _, state =
    match Tui_input.history_move state (-1) with
    | Some pair -> pair
    | None -> failwith "par662: history older"
  in
  let state =
    Tui_input.apply_history_entry state (entry "old" Normal) false
  in
  check "history oldest bound" (Tui_input.history_move state (-1) = None);
  let _, state =
    match Tui_input.history_move state 1 with
    | Some pair -> pair
    | None -> failwith "par662: history forward"
  in
  let state =
    Tui_input.apply_history_entry state (entry "new" Shell) true
  in
  check "history next cursor end" (state.cursor = 3);
  let draft, state =
    match Tui_input.history_move state 1 with
    | Some pair -> pair
    | None -> failwith "par662: history draft"
  in
  check "history draft restored"
    (draft.text = "draft" && draft.mode = Shell);
  check "history index reset" (state.history_index = 0)

(* --- component/prompt/index.tsx pasteInputText --- *)

let () =
  let paste = Tui_input.paste (Tui_input.create ()) in
  (* A small paste inserts the normalized text verbatim (CRLF
     and lone CR become LF); trimming only feeds the fold
     decision and the folded content. *)
  check "paste small verbatim"
    ((paste "  hello\r\nworld\r  ").text = "  hello\nworld\n  ");
  (* Fold thresholds are strict: 150 chars stays, 151 folds
     with a "~1 lines" label; 2 lines stays, 3 folds. *)
  let chars n = String.make n 'x' in
  check "paste 150 stays" ((paste (chars 150)).pasted = []);
  let folded = paste (chars 151) in
  check "paste 151 folds"
    (folded.text = "[Pasted ~1 lines] "
    && List.length folded.pasted = 1);
  check "paste 2 lines stays" ((paste "a\nb").pasted = []);
  check "paste 3 lines folds"
    ((paste "a\nb\nc").text = "[Pasted ~3 lines] ");
  (* config prompt.paste = "full" never folds. *)
  check "paste full never folds"
    ((Tui_input.paste
        (Tui_input.create ~paste_full:true ())
        "a\nb\nc")
       .text
     = "a\nb\nc");
  (* Pasting the same folded text again beside its chip
     expands the chip instead of adding a second one; the
     trailing space pasteText appended stays. *)
  let expanded = Tui_input.paste folded (chars 151) in
  check "paste again expands"
    (expanded.text = chars 151 ^ " " && expanded.pasted = []);
  (* A different folded paste beside the chip folds normally. *)
  let other = Tui_input.paste folded "a\nb\nc" in
  check "paste different folds"
    (other.text = "[Pasted ~1 lines] [Pasted ~3 lines] "
    && List.length other.pasted = 2)

(* --- prompt/content.ts normalizePromptContent --- *)

let () =
  let normalize = Tui_input.normalize_editor_content in
  check "editor single lf stripped" (normalize "hello\n" = "hello");
  check "editor single crlf stripped" (normalize "hello\r\n" = "hello");
  check "editor no newline kept" (normalize "hello" = "hello");
  (* A trailing newline on multi-line content is the prompt's
     own and stays, as does a lone trailing CR. *)
  check "editor multiline kept" (normalize "a\nb\n" = "a\nb\n");
  check "editor blank line kept" (normalize "a\n\n" = "a\n\n");
  check "editor lone cr kept" (normalize "hello\r" = "hello\r");
  check "editor crlf after cr kept" (normalize "a\r\r\n" = "a\r\r\n")

(* --- prompt/display.ts mention/slash triggers --- *)

let () =
  let mention text = Tui_input.mention_trigger text (String.length text) in
  let slash text = Tui_input.slash_trigger text (String.length text) in
  check "mention at start" (mention "@src" = Some 0);
  check "mention after space" (mention "see @src" = Some 4);
  check "mention inside token" (mention "foo@bar" = None);
  check "mention query whitespace" (mention "@src file" = None);
  check "mention none" (mention "plain" = None);
  check "slash at start" (slash "/model" = Some 0);
  (* A slash after whitespace triggers in display.ts but
     autocomplete.tsx only opens command completion at index
     0, so refresh leaves "hi /mo" alone. *)
  check "slash after space index" (slash "hi /mo" = Some 3);
  let state =
    Tui_input.refresh_autocomplete
      (Tui_input.of_text "hi /mo")
      Tui_input.no_candidates
  in
  check "slash after space no popup" (state.autocomplete = None);
  check "slash inner slash" (slash "/tmp/file" = None);
  check "slash query whitespace" (slash "/mo del" = None);
  check "slash url" (slash "https://x" = None)

(* --- prompt/parse.ts parseFileLineRange / parseSlashHead --- *)

let () =
  let range input = (Tui_util.parse_file_line_range input).line_range in
  let base input = (Tui_util.parse_file_line_range input).base in
  check "range single" (range "a.ts#7" = Some (7., Some 7.));
  check "range span" (range "a.ts#7-9" = Some (7., Some 9.));
  check "range open end" (range "a.ts#7-" = Some (7., None));
  (* `#0-`: Number("") is 0 and 0 >= 0, so the end is line 0,
     not open; an end before the start is open. *)
  check "range zero open" (range "a.ts#0-" = Some (0., Some 0.));
  check "range backwards open" (range "a.ts#9-7" = Some (9., None));
  check "range hash at start" (range "#7" = None && base "#7" = "#7");
  check "range non numeric" (range "a.ts#x" = None);
  check "range last hash wins"
    (base "report#2026.md#3" = "report#2026.md"
    && range "report#2026.md#3" = Some (3., Some 3.));
  (* parseSlashHead with /\s/: the head must start at offset 0,
     any JS whitespace separates, arguments are verbatim after
     that one separator; "/" alone has an empty name. *)
  check "slash head basic"
    (Tui_input.slash_head_js "/cd  /tmp" = Some ("cd", " /tmp"));
  check "slash head leading space"
    (Tui_input.slash_head_js " /cd /tmp" = None);
  check "slash head tab" (Tui_input.slash_head_js "/cd\t/tmp" = Some ("cd", "/tmp"));
  check "slash head bare" (Tui_input.slash_head_js "/cd" = Some ("cd", ""));
  check "slash head root" (Tui_input.slash_head_js "/" = Some ("", ""));
  check "slash head empty" (Tui_input.slash_head_js "" = None)

(* --- util/locale.ts titlecase (agent label), prompt/footer.tsx
   shell hint, autocomplete.tsx description collapse,
   directory-completion.ts recents/matches edges --- *)

let () =
  (* /\b\w/g is ASCII-only: a digit or underscore at a boundary
     uppercases to itself and shields the next letter; a
     non-ASCII letter is a non-word char, so the ASCII letter
     after it is at a boundary. *)
  check "titlecase agent" (Tui.titlecase "build" = "Build");
  check "titlecase hyphen" (Tui.titlecase "foo-bar baz" = "Foo-Bar Baz");
  check "titlecase underscore shields" (Tui.titlecase "_foo" = "_foo");
  check "titlecase digit shields" (Tui.titlecase "2fa" = "2fa");
  check "titlecase non-ascii boundary"
    (Tui.titlecase "\u{00e9}clair" = "\u{00e9}Clair");
  (* Shell footer hint shortens under width 44. *)
  check "shell hint narrow" (Tui.shell_footer_hints 43 = "esc shell");
  check "shell hint wide"
    (Tui.shell_footer_hints 44 = "esc exit shell mode");
  (* Description rows collapse every JS whitespace run
     (NBSP included) to one space, edges dropped. *)
  check "description collapse"
    (Tui_input.collapse_whitespace "  a \t\n b\u{00a0}c " = "a b c");
  check "description collapse blank"
    (Tui_input.collapse_whitespace " \t\n" = "");
  (* A sibling literally named "..foo" under home is inside it;
     only ".." itself or "../" escapes.  Home "/" still
     abbreviates. *)
  check "recent dotdot-name inside"
    (Tui_input.directory_recent_value ~home:"/home/u" "/home/u/..foo"
     = "~/..foo");
  check "recent root home"
    (Tui_input.directory_recent_value ~home:"/" "/src" = "~/src");
  check "recent unresolved stays"
    (Tui_input.directory_recent_value ~home:"/home/u" "/home/u/../x"
     = "/home/u/../x");
  (* Dot-directories match a ".." leaf only when the name really
     starts with two dots. *)
  check "matches dotdot name"
    (Tui_input.directory_matches "..foo" "..");
  check "matches dotdot rejects dotgit"
    (not (Tui_input.directory_matches ".git" ".."));
  print_endline "par662 ok"
