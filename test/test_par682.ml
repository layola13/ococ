(* par682: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run:
   packages/tui/src/prompt/{display,content,part,parse,traits}.ts,
   component/prompt/{index,autocomplete}.tsx, routes/home.tsx).

   No provable new 1:1 gap found in this pass (par674/par678 had
   just rescanned the same surfaces; the editor-context subsystem
   and the composer draft media strip remain the known gaps
   recorded earlier, not new findings).  These probes pin edge
   semantics no earlier par test names directly: the JS \s set
   behind the mention/slash triggers beyond NBSP/ideographic
   space, slash-trigger backtracking past a non-trigger slash,
   expandTrackedPastedText equal-start stability, and
   normalizePromptContent multi-newline bodies. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par682: " ^ name)

let () =
  (* --- prompt/display.ts mentionTriggerIndex/slashTriggerIndex:
     /\s/ is the full JS whitespace set, so U+FEFF, U+2028 and
     U+1680 before the trigger all count, while U+0085 (NEL,
     whitespace in Unicode but not in JS \s) does not; the same
     set inside the query kills the trigger --- *)
  let feff = "\xef\xbb\xbf" in
  let ls = "\xe2\x80\xa8" in
  let ogham = "\xe1\x9a\x80" in
  let nel = "\xc2\x85" in
  check "mention feff before"
    (Tui_input.mention_trigger (feff ^ "@fi") 6 = Some 3);
  check "mention ls before"
    (Tui_input.mention_trigger (ls ^ "@fi") 6 = Some 3);
  check "mention ogham before"
    (Tui_input.mention_trigger (ogham ^ "@fi") 6 = Some 3);
  check "mention nel before"
    (Tui_input.mention_trigger (nel ^ "@fi") 5 = None);
  check "mention feff in query"
    (Tui_input.mention_trigger ("@fi" ^ feff) 6 = None);
  check "slash feff before"
    (Tui_input.slash_trigger (feff ^ "/co") 6 = Some 3);
  check "slash nel before"
    (Tui_input.slash_trigger (nel ^ "/co") 5 = None)

let () =
  (* --- prompt/display.ts slashTriggerIndex: the scan walks
     left past a slash whose preceding char is not whitespace,
     so "a/b /cmd" triggers on the second slash; a query
     holding whitespace or a second slash returns undefined
     immediately without trying earlier slashes --- *)
  check "slash second trigger"
    (Tui_input.slash_trigger "a/b /cmd" 8 = Some 4);
  check "slash path no trigger"
    (Tui_input.slash_trigger " /a/b" 5 = None);
  check "slash earlier not retried"
    (Tui_input.slash_trigger "/ok /a/b" 8 = None);
  check "mention last at wins"
    (Tui_input.mention_trigger "@a @b" 5 = Some 3);
  check "mention query ws no retry"
    (Tui_input.mention_trigger "@a b@c" 6 = None)

let () =
  (* --- prompt/part.ts expandTrackedPastedText: ranges sort by
     descending start with JS sort stability, so two ranges at
     the same start expand in list order and the second
     replacement overwrites the first one's span --- *)
  check "expand equal starts stable"
    (Tui_input.expand_tracked "xy" [ (0, 1, "A"); (0, 1, "B") ]
     = "By");
  check "expand disjoint right first"
    (Tui_input.expand_tracked "abcd" [ (0, 1, "X"); (2, 3, "Y") ]
     = "XbYd");
  check "expand empty ranges" (Tui_input.expand_tracked "ab" [] = "ab")

let () =
  (* --- prompt/content.ts normalizePromptContent: only a lone
     trailing newline on a body with no other \r or \n is the
     editor's; doubled trailing newlines and a \r\n after a
     multi-line body stay verbatim --- *)
  check "normalize double lf"
    (Tui_input.normalize_editor_content "a\n\n" = "a\n\n");
  check "normalize double crlf"
    (Tui_input.normalize_editor_content "a\r\n\r\n" = "a\r\n\r\n");
  check "normalize multiline crlf"
    (Tui_input.normalize_editor_content "a\nb\r\n" = "a\nb\r\n");
  check "normalize cr body lf"
    (Tui_input.normalize_editor_content "a\rb\n" = "a\rb\n");
  check "normalize single crlf"
    (Tui_input.normalize_editor_content "ab\r\n" = "ab")

let () = print_endline "par682 ok"
