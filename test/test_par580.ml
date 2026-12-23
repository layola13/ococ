(* par580: transcript/message/part/tool/footer/markdown/media/
   permission/compaction rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run: routes/session/{index,
   message-parts,permission,rows,gallery}.tsx/ts,
   util/{collapse-tool-output,tool-display,permission,media,
   locale}.ts, component/{media-source,media/{model,strip,
   source}}.ts/tsx, feature-plugins/{prompt,home,sidebar}/
   footer.tsx, plugin/markdown.ts, ui/{inline-math,session-link,
   file-path}.ts/tsx, context/thinking.ts).

   Gap fixed: the grapheme segmenter's jamo V class ran
   U+1160..U+11FF, swallowing the whole T block (U+11A8..),
   so GB8 (LVT|T x T) never fired for main-block jamo: an
   LVT syllable plus a trailing T jamo split into two
   clusters.  The
   original segments with Intl.Segmenter (util/locale.ts
   graphemes, ui/file-path.tsx take, util/collapse-tool-
   output.ts collapseShellCommand), where V ends at U+11A7.
   The rest pins lane edges probed in this rescan. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par580: " ^ name)

(* --- UAX #29 GB6-GB8 jamo sequences (Intl.Segmenter) --- *)

let () =
  let g = Tui_util.graphemes in
  (* GB8: LVT x T stays one cluster *)
  check "lvt+t one cluster" (g "\u{ac01}\u{11a8}" = [ "\u{ac01}\u{11a8}" ]);
  check "lvt+t+x" (g "\u{ac01}\u{11a8}x" = [ "\u{ac01}\u{11a8}"; "x" ]);
  (* GB7: LV x T and V x T stay one cluster *)
  check "lv+t one cluster" (g "\u{ac00}\u{11a8}" = [ "\u{ac00}\u{11a8}" ]);
  check "v+t one cluster" (g "\u{1161}\u{11a8}" = [ "\u{1161}\u{11a8}" ]);
  (* GB6/GB7: L x V x T stays one cluster *)
  check "l+v+t one cluster"
    (g "\u{1100}\u{1161}\u{11a8}" = [ "\u{1100}\u{1161}\u{11a8}" ]);
  (* GB8 covers T x T too: a run of trailing jamo is one
     cluster with its syllable *)
  check "t+t one cluster" (g "\u{11a8}\u{11a9}" = [ "\u{11a8}\u{11a9}" ]);
  check "lvt+t+t one cluster"
    (g "\u{ac01}\u{11a8}\u{11a9}" = [ "\u{ac01}\u{11a8}\u{11a9}" ]);
  (* extended jamo blocks keep their classes *)
  check "ext l+v+t one cluster"
    (g "\u{a960}\u{d7b0}\u{d7fb}" = [ "\u{a960}\u{d7b0}\u{d7fb}" ]);
  check "ext t+t one cluster"
    (g "\u{d7fb}\u{d7fc}" = [ "\u{d7fb}\u{d7fc}" ])

(* --- collapseShellCommand counts grapheme clusters: a shell
       command whose last cluster is LVT+T fits a 2-cell line
       exactly, with no ellipsis (collapse-tool-output.ts) --- *)

let () =
  let output, overflow, lines =
    Tui_util.collapse_shell_command "\u{ac01}\u{11a8}" 1 2
  in
  check "shell command lvt+t fits" (output = "\u{ac01}\u{11a8}");
  check "shell command lvt+t no overflow" (not overflow);
  check "shell command lvt+t one line" (lines = 1)

(* --- reasoningSummary: the title class [^*\n]+ admits a bare
       \r, and only the four \r?\n\r?\n blank lines close it
       (context/thinking.ts) --- *)

let () =
  let title, body =
    Tui_message.reasoning_summary "**a\rb**\n\nbody"
  in
  check "reasoning title keeps bare cr" (title = Some "a\rb");
  check "reasoning body after blank line" (body = "body");
  let title, _ =
    Tui_message.reasoning_summary "**a**\r\n\r\nbody"
  in
  check "reasoning crlf blank line closes" (title = Some "a");
  let title, body =
    Tui_message.reasoning_summary "**a**\rbody"
  in
  check "reasoning bare cr does not close" (title = None);
  check "reasoning unclosed keeps content" (body = "**a**\rbody")

(* --- permissionAlwaysLines: an empty save list still reads
       as the patterns form with no pattern rows
       (util/permission.ts) --- *)

let () =
  check "permission always empty save"
    (Tui_util.permission_always_lines ~action:"edit" ~save:[]
     = [ "This will always allow the following patterns for this project." ]);
  check "permission always star among others"
    (Tui_util.permission_always_lines ~action:"edit" ~save:[ "*"; "src/*" ]
     = [
         "This will always allow the following patterns for this project.";
         "- *";
         "- src/*";
       ])

(* --- collapseTail: one earlier line is singular, and a
       one-line budget is the label alone
       (util/collapse-tool-output.ts) --- *)

let () =
  check "collapse tail singular"
    (Tui_util.collapse_tail "aaaa\nbbbb" 2 5 = "(1 earlier line)");
  check "collapse tail plural"
    (Tui_util.collapse_tail "a\nb" 1 100 = "(2 earlier lines)")
