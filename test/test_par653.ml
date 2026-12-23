(* par653: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   routes/session/permission.tsx EditBody, component/
   patch-diff.tsx, util/diff.ts splitPatchHunks, and the
   cli-rs ui/src/diff.rs twin).

   Gap fixed: the permission edit-diff body parsed its patch
   with a private sscanf reader instead of the shared
   patch-diff reading the transcript already uses
   (Tui_message.parse_diff / Tui_util.parse_hunk_header).
   A hunk header whose counts are present on only one side
   (@@ -5 +5,2 @@, the shape git emits when one line becomes
   two) matched neither sscanf form, so the header was
   dropped and every row kept counting from 1.  The same
   reader dropped blank context lines inside a hunk,
   rendered "\ No newline at end of file" as a context row
   (shifting later numbers), dropped in-hunk ---/+++ content
   rows as file headers, showed the first hunk's @@ header
   row (patch-diff shows only later hunks'), and sized the
   line-number gutter from the rows present instead of the
   headers' reach (patch-diff minDigits).  The permission
   body now reads the patch the same way as the transcript. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par653: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let render ?(width = 100) ?diff_view diff =
  let request =
    Permission.make_request ~session_id:"ses_1" ~action:"edit"
      ~resources:[ "file.txt" ]
      ~tool_input:
        (Message.Object [ ("path", Message.String "file.txt") ])
      ~metadata:[ ("diff", diff) ] ()
  in
  let tui = Tui.create ~color_enabled:false (Session.create "ses_1") in
  let live = Tui_live.request_permission (Tui_live.create tui) request in
  Tui_live.permission_lines ~color:false ~height:40 ~width ?diff_view live
  |> String.concat "\n"

let () =
  (* mixed-count headers: count omitted on the one-line side *)
  let text = render "@@ -5 +5,2 @@\n-old\n+new a\n+new b\n" in
  check "mixed old-omitted numbers"
    (contains text "5   - old" && contains text "5 + new a"
    && contains text "6 + new b");
  check "first hunk header hidden" (not (contains text "@@"));
  let text = render "@@ -5,2 +5 @@\n-old a\n-old b\n+new\n" in
  check "mixed new-omitted numbers"
    (contains text "5   - old a" && contains text "6   - old b"
    && contains text "5 + new");
  (* split view reads the same header *)
  let text =
    render ~diff_view:"split" "@@ -5 +5,2 @@\n-old\n+new a\n+new b\n"
  in
  check "split mixed numbers"
    (contains text "5 - old" && contains text "6 + new b");

  (* only later hunks get a header row *)
  let text =
    render
      "@@ -1 +1 @@\n-a\n+b\n@@ -10 +10 @@\n-c\n+d\n"
  in
  check "later hunk header shown"
    (contains text "@@ -10 +10 @@" && not (contains text "@@ -1 +1 @@"));
  check "later hunk numbers"
    (contains text "10    - c" && contains text "10 + d");

  (* blank context line inside a hunk is a row; the trailing
     newline is not *)
  let text = render "@@ -1,3 +1,3 @@\n first\n\n last\n" in
  check "blank context row" (contains text " 2 2 ");
  check "blank context numbering" (contains text "3 3   last");

  (* "\ No newline at end of file" is not a row and does not
     shift the numbers after it *)
  let text =
    render
      "@@ -1,2 +1,2 @@\n-old\n\\ No newline at end of file\n+new\n tail\n"
  in
  check "no-newline marker hidden"
    (not (contains text "No newline"));
  check "no-newline numbering" (contains text "2 2   tail");

  (* ---/+++ inside a hunk are content rows; outside they are
     file headers *)
  let text =
    render
      "diff --git a/f b/f\n--- a/f\n+++ b/f\n@@ -1,2 +1,2 @@\n\
       --- old dash\n+++ new dash\n ctx\n"
  in
  check "in-hunk dash rows kept"
    (contains text "- -- old dash" && contains text "+ ++ new dash");
  check "file headers hidden"
    (not (contains text "diff --git") && not (contains text "a/f"));

  (* gutter width comes from the headers' reach
     (start + count - 1), not the rows present *)
  let text = render "@@ -98,5 +98,5 @@\n ctx\n" in
  check "gutter minDigits from header" (contains text " 98  98");

  (* CRLF patches read the same, with no stray carriage return *)
  let text = render "@@ -5 +5,2 @@\r\n-old\r\n+new\r\n+new2\r\n" in
  check "crlf numbers"
    (contains text "5   - old" && contains text "6 + new2"
    && not (contains text "\r"));

  print_endline "par653 ok"
