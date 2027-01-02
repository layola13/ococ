(* par793: bare <background-result> XML must not show in the
   waterfall (user screenshot 2027-01-02). The synthetic notice
   itself renders only the "↳ Actor finished · description"
   heading (SessionNoticeMessageV2); when the model reproduces
   the harness XML in its own text (system prompt forbids it,
   models still do), the tag lines are stripped at render and
   the body markdown renders normally. History/prompt shape
   untouched. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par793: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i = i + n <= h && (String.sub haystack i n = needle || go (i + 1)) in
  n = 0 || go 0

let join = String.concat "\n"

let () =
  let quoted =
    "before\n\n\
     <background-result kind=\"subagent\" \
     sessionID=\"ses_x\" state=\"completed\" \
     description=\"续转写剩5项\">\n\
     真实 SHA: `36c5c72`。\n\
     当前 **38/42已转写、剩4**。\n\
     </background-result>\n\n\
     after"
  in
  let rendered =
    Tui_message.text_part_lines ~color:false ~width:80 quoted |> join
  in
  check "no opening tag" (not (contains rendered "<background-result"));
  check "no closing tag" (not (contains rendered "</background-result>"));
  check "no sessionID attr" (not (contains rendered "sessionID="));
  check "body kept" (contains rendered "38/42已转写");
  check "body markdown rendered" (not (contains rendered "**38/42"));
  check "surrounding kept"
    (contains rendered "before" && contains rendered "after");
  (* inline mention in prose / code stays (not a block quote) *)
  let mention =
    Tui_message.text_part_lines ~color:false ~width:80
      "the `<background-result>` tag arrives later"
    |> join
  in
  check "inline mention kept" (contains mention "<background-result>");
  (* unclosed tag at line start is harness-shaped: strip line *)
  let unclosed =
    Tui_message.text_part_lines ~color:false ~width:80
      "<background-result kind=\"shell\" id=\"j1\" state=\"completed\">\n\
       output line"
    |> join
  in
  check "unclosed opening stripped"
    (not (contains unclosed "<background-result"));
  check "unclosed body kept" (contains unclosed "output line");
  print_endline "par793 ok"
