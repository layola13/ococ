(* par604: transcript export sanitize vs opencode v2.6.6
   (source read as text only, never compiled or run:
   core/src/session/transfer.ts redact/sanitize,
   tui routes/session session.export).

   Gap fixed: transfer.ts redact keeps a value whose JS trim is
   empty verbatim (`value.trim() ? "[redacted:..]" : value`).
   The replica tested with OCaml String.trim (ASCII only), so a
   sanitized export replaced JS-whitespace-only content -- a
   prompt, title, shell command or tool output made only of
   NBSP / U+3000 / U+FEFF / LS / PS / OGHAM / U+2000-U+200A /
   U+202F / U+205F -- with "[redacted:...]", losing content the
   original keeps.  U+0085 (NEL) is not JS whitespace, so a
   NEL-only value still redacts on both sides. *)

open Ocaml_opencode_lib

let contains text needle =
  let n = String.length text and m = String.length needle in
  let rec go i = i + m <= n && (String.sub text i m = needle || go (i + 1)) in
  m = 0 || go 0

let check name cond = if not cond then failwith ("par604: " ^ name)

let () =
  let session =
    Session.create ~title:"\u{00a0}" ~time_created:1700000000000L
      ~time_updated:1700000060000L "ses_par604"
  in
  let messages =
    [
      (* JS-whitespace-only user text: kept verbatim *)
      Message.user ~id:"msg_nbsp" "\u{00a0}\u{3000}";
      Message.user ~id:"msg_feff" "\u{feff}";
      Message.user ~id:"msg_ls" " \u{2028}\u{2029}\t";
      Message.user ~id:"msg_ogham" "\u{1680}\u{2003}\u{202f}\u{205f}";
      (* ASCII whitespace only: kept on both sides *)
      Message.user ~id:"msg_ascii" "  \n\t ";
      (* NEL is not JS whitespace: redacted *)
      Message.user ~id:"msg_nel" "\u{0085}";
      (* real content, even JS-whitespace padded: redacted *)
      Message.user ~id:"msg_real" "\u{00a0}secret\u{3000}";
      Message.shell ~id:"msg_shell" ~shellID:"sh1" ~command:"\u{00a0}"
        ~status:"exited"
        ~output:
          {
            Message.output = "\u{3000}";
            cursor = 3;
            size = 3;
            truncated = false;
          }
        ();
    ]
  in
  List.iter (fun m -> ignore (Session.add_message session m)) messages;
  let exported =
    Session_cmd.export
      {
        Session_cmd.session;
        project_id = "proj_par604";
        directory = "/tmp/par604";
      }
      ~sanitize:true ()
  in
  check "nbsp/ideographic user text kept"
    (contains exported "\"\u{00a0}\u{3000}\""
    && not (contains exported "[redacted:text:msg_nbsp]"));
  check "feff user text kept"
    (contains exported "\"\u{feff}\""
    && not (contains exported "[redacted:text:msg_feff]"));
  check "ls/ps user text kept"
    (not (contains exported "[redacted:text:msg_ls]"));
  check "ogham/en-space/nnbsp/mmsp user text kept"
    (not (contains exported "[redacted:text:msg_ogham]"));
  check "ascii whitespace user text kept"
    (not (contains exported "[redacted:text:msg_ascii]"));
  check "nel-only user text redacted"
    (contains exported "[redacted:text:msg_nel]");
  check "padded real user text redacted"
    (contains exported "[redacted:text:msg_real]"
    && not (contains exported "secret"));
  check "nbsp shell command kept"
    (not (contains exported "[redacted:shell-command:msg_shell]"));
  check "ideographic shell output kept"
    (not (contains exported "[redacted:shell-output:msg_shell]"));
  check "nbsp session title kept"
    (not (contains exported "[redacted:session-title:ses_par604]"));
  check "directory still redacted"
    (contains exported "/[redacted:session-directory:ses_par604]")
