(* par709: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only via git show v2.6.6:<path>, never
   compiled or run, reference tree untouched).

   Gap fixed (mini scrollback entry tones): scrollback.shared.ts
   entryLook over theme.ts entry tones paints user text.base,
   assistant markdown.text, reasoning/tool/system text.muted
   (tool start shares the muted body tone; the final summary is
   phase "final" -> system), and error feedback.error with
   TextAttributes.BOLD. ococ's Mini.entry_lines painted user,
   assistant and tool all text.base and error without bold, and
   Mini_service.paint_entry likewise dropped the bold. A failed
   tool commit is bold error in the original (entryFailed) but
   the ococ entry model carries no toolState, so it remains
   muted tool text (leftover).

   Rescanned without a further provable gap: sidebar
   {context,limit,mcp,todo,footer}.tsx (incl. the mcp collapsed
   label lacking todo's length>2 gate), routes/session/
   {sidebar,form}.tsx, feature-plugins/system/diff-viewer{,
   -file-tree,-file-menu,-image}.tsx + diff-viewer-file-tree-
   utils.ts, util/{diff,form}.ts, mini/{form.shared,
   footer.width,footer.form,permission.shared,session.shared,
   scrollback.shared,variant.shared,verbosity,mono,splash}.ts. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par709: " ^ name)

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i = i + n <= h && (String.sub haystack i n = needle || go (i + 1)) in
  n = 0 || go 0

let entry kind text = { Mini.kind; text; detail = "" }

let theme = Tui_theme.default

(* entryLook + theme.ts entry tones, per kind *)
let tone = function
  | Mini.User -> (theme.text_base, false)
  | Mini.Assistant -> (theme.markdown.text, false)
  | Mini.Reasoning | Mini.Tool | Mini.System | Mini.Summary ->
      (theme.text_muted, false)
  | Mini.Error_entry -> (theme.text_feedback_error.base, true)

let body = function
  | Mini.User -> "\u{203a} hi"
  | _ -> "hi"

let kinds =
  [
    Mini.User;
    Mini.Assistant;
    Mini.Reasoning;
    Mini.Tool;
    Mini.System;
    Mini.Summary;
    Mini.Error_entry;
  ]

let () =
  (* the tones the mapping distinguishes are actually distinct
     in the default theme, so the pins below cannot pass by
     aliasing *)
  check "base <> muted" (theme.text_base <> theme.text_muted);
  check "markdown <> base" (theme.markdown.text <> theme.text_base);
  check "error <> muted"
    (theme.text_feedback_error.base <> theme.text_muted);
  (* Mini.entry_lines: one styled segment per kind *)
  (if Sys.getenv_opt "NO_COLOR" = None then
     List.iter
       (fun kind ->
         let fg, bold = tone kind in
         let expected = Tui_theme.style ~fg ~bold (body kind) in
         match Mini.entry_lines ~width:40 ~mono:false (entry kind "hi") with
         | [ line ] ->
             check "entry_lines tone" (contains line expected);
             (* only error carries the bold SGR param *)
             check "entry_lines bold only error"
               (contains line "\027[1;" = (kind = Mini.Error_entry))
         | _ -> check "entry_lines one line" false)
       kinds);
  (* mono scrollback stays plain ASCII, no SGR at all *)
  List.iter
    (fun kind ->
      match Mini.entry_lines ~width:40 ~mono:true (entry kind "hi") with
      | [ line ] -> check "mono no sgr" (not (contains line "\027["))
      | _ -> check "mono one line" false)
    kinds;
  (* Mini_service.paint_entry: same tones, error bold *)
  let service_theme = Mini_service.theme_of_tui theme in
  List.iter
    (fun kind ->
      let fg, bold = tone kind in
      check "paint_entry tone"
        (Mini_service.paint_entry service_theme (entry kind "hi") "hi"
        = Tui_theme.style ~fg ~bold "hi"))
    kinds;
  check "paint_entry disabled plain"
    (Mini_service.paint_entry ~enabled:false service_theme
       (entry Mini.Error_entry "hi") "hi"
    = "hi");
  print_endline "test_par709 ok"
