(* par686: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run:
   packages/tui/src/prompt/{reference-completion,parse,
   attachment,directory-completion}.ts,
   component/prompt/autocomplete.tsx,
   feature-plugins/prompt/footer.tsx, routes/home.tsx).

   No provable new 1:1 gap found in this pass (par674/par678/
   par682 had just rescanned the same surfaces; the
   editor-context subsystem and the composer draft media strip
   remain the known gaps recorded earlier, not new findings).
   These probes pin edge semantics no earlier par test names
   directly: mentionSearchBase hash chains, the createFilePart
   line-range suffix at zero/equal/exponent ends,
   promptAttachmentLabel kind arms and zero-padded numbering,
   directoryAutocompleteMatches on a slash-only name,
   expandDirectory stripping exactly one leading @, and the
   promptFooterLayout available-width boundary at odd widths. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par686: " ^ name)

let () =
  (* --- prompt/reference-completion.ts mentionSearchBase:
     parseFileLineRange strips only the last complete range,
     then one bare trailing # goes only when the base is
     longer than one char, so an earlier range or hash in the
     name survives and a leading # range is not a range --- *)
  let base = Tui_input.mention_search_base in
  check "search base hash range" (base "a##1" = "a");
  check "search base hash only range" (base "##7" = "#");
  check "search base leading range kept" (base "#7" = "#7");
  check "search base earlier range kept" (base "a#7#9" = "a#7")

let () =
  (* --- autocomplete.tsx createFilePart filename suffix:
     #0- is the single line 0 (endLine 0, not open), an equal
     end prints no dash, an end below the start is open, and
     a huge start prints as the JS double --- *)
  let file =
    Tui_input.completion_option ~kind:Tui_input.OFile ~display:"a.ts"
      "a.ts"
  in
  let values query =
    List.map
      (fun (o : Tui_input.completion_option) -> o.value)
      (Tui_input.with_line_range query [ file ])
  in
  check "line range zero open suffix" (values "a#0-" = [ "a.ts#0" ]);
  check "line range equal end suffix" (values "a#7-7" = [ "a.ts#7" ]);
  check "line range end below start open"
    (values "a#7-0" = [ "a.ts#7-" ]);
  check "line range exponent suffix"
    (values "a#1000000000000000000000" = [ "a.ts#1e+21" ])

let () =
  (* --- prompt/attachment.ts promptAttachmentLabel: the kind
     arms are case-sensitive data: prefixes but a case-folded
     file: video extension, numbering reads a zero-padded
     label through Number, and only same-kind labels count --- *)
  check "label data image uppercase scheme"
    (Prompt_attach.label_for [] "DATA:image/png;base64,x" = None);
  check "label file bare video extension"
    (Prompt_attach.label_for [] "file:.mp4" = Some "[Video 1]");
  let chip label uri : Tui_input.file_chip =
    {
      uri;
      name = None;
      description = None;
      path = None;
      server = None;
      label;
      start = 0;
      stop = String.length label;
    }
  in
  check "label zero padded counts on"
    (Prompt_attach.label_for
       [ chip "[Image 007]" "data:image/png;base64,a" ]
       "data:image/png;base64,b"
     = Some "[Image 8]");
  check "label other kind does not count"
    (Prompt_attach.label_for
       [ chip "[PDF 9]" "data:application/pdf;base64,a" ]
       "data:image/png;base64,b"
     = Some "[Image 1]")

let () =
  (* --- prompt/directory-completion.ts
     directoryAutocompleteMatches: leading slashes and
     backslashes shed before the dot check and the prefix
     test, so a slash-only name is the empty value, which an
     empty query matches and a typed one does not --- *)
  check "directory matches slash only empty"
    (Tui_input.directory_matches "/" "");
  check "directory matches slash only typed"
    (not (Tui_input.directory_matches "/" "a"));
  check "directory matches backslash dotdir hidden"
    (not (Tui_input.directory_matches "\\\\.git" ""));
  check "directory matches backslash dotdir typed"
    (Tui_input.directory_matches "\\\\.git" ".g")

let () =
  (* --- autocomplete.tsx expandDirectory: displayText sheds
     exactly one leading @ (selectedPath) in both modes, so a
     directory named @@foo expands to @foo/, and the
     reference branch still fixes a trailing backslash --- *)
  let popup text mode index value =
    let opt =
      Tui_input.completion_option ~is_directory:true
        ~kind:Tui_input.OFile ~display:value value
    in
    {
      (Tui_input.of_text text) with
      cursor = String.length text;
      autocomplete =
        Some
          {
            Tui_input.mode;
            index;
            query = "";
            options = [ opt ];
            selected = 0;
            failed = false;
            confirming = None;
          };
    }
  in
  let expanded text mode index value =
    (fst
       (Tui_input.autocomplete_complete (popup text mode index value)))
      .Tui_input.text
  in
  check "expand directory double at"
    (expanded "/cd @@" Tui_input.Directory 4 "@@foo" = "/cd @foo/");
  check "expand reference double at backslash"
    (expanded "@@" Tui_input.Reference 0 "@@foo\\" = "@@foo/")

let () =
  (* --- feature-plugins/prompt/footer.tsx promptFooterLayout:
     available is width - min(28, floor(width / 2)), so an odd
     width keeps the extra cell: usage plus shortcuts at
     exactly 12 cells fits at width 23 and sheds the
     shortcuts (not the usage) at width 22 --- *)
  let layout = Tui_util.prompt_footer_layout in
  check "footer odd width exact fit"
    (layout ~width:23 ~core:[ "1234567" ] ~extras:[]
       ~shortcuts:[ "ab" ]
     = ([ "1234567" ], true));
  check "footer even width sheds shortcuts"
    (layout ~width:22 ~core:[ "1234567" ] ~extras:[]
       ~shortcuts:[ "ab" ]
     = ([ "1234567" ], false))

let () = print_endline "par686 ok"
