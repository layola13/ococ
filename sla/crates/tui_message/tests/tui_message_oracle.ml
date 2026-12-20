(* Differential oracle for sla/crates/tui_message: drives the
   real lib/tui_message.ml with real lib/tui_theme.ml and
   lib/tui_util.ml. Unported dependencies are face stubs
   (message_stub.ml verbatim shapes + scripted now_ms,
   tui_stub.ml text_width/truncate, tui_screens_stub.ml
   format_reset_time; TZ=UTC0). Prints one fact per line;
   the SLA harness prints the same lines. *)

let esc s =
  let buf = Buffer.create (String.length s * 2) in
  String.iter
    (fun c ->
      let code = Char.code c in
      if code >= 32 && code < 127 && c <> '\\' && c <> '|' then
        Buffer.add_char buf c
      else Buffer.add_string buf (Printf.sprintf "\\x%02x" code))
    s;
  Buffer.contents buf

let b01 b = if b then "1" else "0"
let out tag value = Printf.printf "%s|%s\n" tag value
let outs tag s = out tag (esc s)
let outi tag n = out tag (string_of_int n)
let outb tag b = out tag (b01 b)
let outl tag lines =
  outi (tag ^ "#") (List.length lines);
  List.iteri (fun i l -> outs (Printf.sprintf "%s.%d" tag i) l) lines
let opt_i = function None -> "-" | Some n -> string_of_int n
let opt_f = function None -> "-" | Some f -> string_of_float f
let opt_s = function None -> "-" | Some s -> esc s

module M = Message
module T = Tui_message

let base id time_created : M.base =
  { id; metadata = None; time_created }

let base_meta id time_created metadata : M.base =
  { id; metadata = Some metadata; time_created }

let model : M.model_ref =
  { id = "gpt-x"; providerID = "openai"; variant = None }

let err type_ message : M.error =
  { type_; message; status = None; retryAfterMs = None }

let tokens input output reasoning : M.tokens =
  { input; output; reasoning; cache_read = 10.; cache_write = 5. }

let text_part text : M.assistant_content =
  M.Text { text; native = None }

let reasoning_part ?time_created ?time_completed text :
    M.assistant_content =
  M.Reasoning { text; native = None; time_created; time_completed }

let tool_part ?(id = "tool1") ?time_completed name state :
    M.assistant_content =
  M.Tool
    { id; name; executed = None; native = None; state;
      time_created = 1000L; time_ran = None; time_completed }

let streaming input : M.tool_state = M.Streaming { input }
let running input metadata : M.tool_state =
  M.Running { input; metadata; data = None }
let completed input content metadata : M.tool_state =
  M.Completed { input; content; metadata }
let error_state input error content metadata : M.tool_state =
  M.Error { input; error; content; metadata }
let tool_text text : M.tool_content = M.ToolText { text }
let tool_file uri name : M.tool_content =
  M.ToolFile { uri; mime = "text/plain"; name }

let user ?files ?skills id time_created text : M.t =
  M.User { base = base id time_created; text; files;
           agents = None; skills }

let assistant ?(agent = "build") ?finish ?error ?retry ?tokens
    ?time_first_token ?time_streamed ?time_completed id time_created
    content : M.t =
  M.Assistant
    { base = base id time_created; agent; model;
      credentialID = None; content; snapshot = None; finish;
      rawFinish = None; native = None; cost = None; tokens; error;
      retry; time_first_token; time_streamed; time_completed }

let () =
  (* ---- modes / spinner / helpers ---- *)
  List.iter
    (fun s ->
      outs ("verb_of." ^ s)
        (T.string_of_verbosity (T.verbosity_of_string s)))
    [ "low"; "medium"; "high"; "bogus"; "" ];
  outl "spinner_frames" T.spinner_frames;
  outi "spinner_interval" T.spinner_interval_ms;
  List.iter
    (fun f -> outs (Printf.sprintf "spinner_frame.%d" f)
        (T.spinner_frame f))
    [ 0; 1; 9; 10; -1; -11; 123 ];
  List.iter
    (fun s -> outs ("titlecase." ^ esc s) (T.titlecase s))
    [ "build agent"; "gpt-5 codex"; "a_b c"; "123abc def"; "";
      "HELLO world" ];
  List.iter
    (fun n -> outs (Printf.sprintf "duration.%d" n) (T.duration_ms n))
    [ 0; 1; 999; 1000; 1500; 59999; 60000; 61000; 3599999;
      3600000; 3661000; 86399999; 86400000; 90061000; -5 ];
  outb "contains.1" (T.contains "hello world" "wor");
  outb "contains.2" (T.contains "hello" "");
  outb "contains.3" (T.contains "hello" "z");
  outs "replace.1" (T.replace_all ~pattern:"ab" ~with_:"X" "ababab");
  outs "replace.2" (T.replace_all ~pattern:"" ~with_:"X" "abc");
  outs "replace.3" (T.replace_all ~pattern:"\n" ~with_:" " "a\nb\nc");
  outs "trim.1" (T.trim "  hi \t\n");
  outb "starts.1" (T.starts_with "he" "hello");
  outb "starts.2" (T.starts_with "hello!" "hello");

  (* ---- wrap / pad / agent color / spinner / knight ---- *)
  outl "wrap.1" (T.wrap 10 "the quick brown fox jumps over");
  outl "wrap.2" (T.wrap 5 "abcdefghij klm");
  outl "wrap.3" (T.wrap 8 "one\n\nthree four");
  outl "wrap.4" (T.wrap 1 "a b c");
  outl "wrap.5" (T.wrap 10 "");
  outl "wrap.6" (T.wrap 6 "你好世界你好世界 test");
  outs "pad.1" (T.pad_to 8 "hi" "hi");
  outs "pad.2" (T.pad_to 2 "hello" "hello");
  List.iter
    (fun i ->
      let c = T.agent_color Tui_theme.default i in
      out (Printf.sprintf "agent_color.%d" i)
        (Printf.sprintf "%d,%d,%d,%d" c.r c.g c.b c.a))
    [ 0; 1; 4; 5; -1; 12 ];
  outs "spinner_line.1" (T.spinner_line "Working");
  outs "spinner_line.2" (T.spinner_line ~color:false "Working");
  outs "spinner_line.3" (T.spinner_line ~animations:false "Working");
  outs "spinner_line.4" (T.spinner_line ~frame:3 "");
  outs "spinner_line.5"
    (T.spinner_line ~theme:Tui_theme.opencode_light ~frame:2 "Hi");
  outi "knight_width" T.knight_rider_width;
  outi "knight_total" T.knight_rider_total_frames;
  List.iter
    (fun f ->
      let pos, forward, holding, hp, ht, mp, mt =
        T.knight_rider_state f in
      out (Printf.sprintf "knight_state.%d" f)
        (Printf.sprintf "%d,%s,%s,%d,%d,%d,%d" pos (b01 forward)
           (b01 holding) hp ht mp mt);
      let p, fw = T.knight_rider_position f in
      out (Printf.sprintf "knight_pos.%d" f)
        (Printf.sprintf "%d,%s" p (b01 fw));
      outs (Printf.sprintf "knight_line.%d" f)
        (T.knight_rider_line ~frame:f ()))
    [ 0; 3; 7; 8; 12; 16; 17; 20; 23; 24; 40; 53; 54; -1 ];
  outs "knight_plain" (T.knight_rider_line ~color:false ~frame:2 ());
  outs "knight_noanim" (T.knight_rider_line ~animations:false ());
  outs "interrupt.1" (T.interrupt_hint ~armed:false ());
  outs "interrupt.2" (T.interrupt_hint ~armed:true ());
  outs "interrupt.3" (T.interrupt_hint ~color:false ~armed:true ());

  (* ---- visible width / wrap_styled ---- *)
  outi "visible.1" (T.visible_width "hello");
  outi "visible.2"
    (T.visible_width (T.spinner_line ~frame:0 "Working"));
  outi "visible.3" (T.visible_width "你好世界");
  outi "visible.4" (T.visible_width "\027[38;2;1;2;3mab\027[0mcd");
  outl "wrap_styled.1" (T.wrap_styled 10 "the quick brown fox");
  outl "wrap_styled.2"
    (T.wrap_styled 8 (T.inline_markdown ~color:true
        ~theme:Tui_theme.default ~mode:T.Rendered
        ~base_fg:Tui_theme.default.text_base
        "a **bold words here** and more text"));
  outl "wrap_styled.3"
    (T.wrap_styled 10 "see https://example.com/a/very/long/path end");
  outl "wrap_styled.4" (T.wrap_styled 5 "abcdefghijklm");
  outl "wrap_styled.5" (T.wrap_styled 10 "");
  outl "wrap_styled.6" (T.wrap_styled 10 "   ");
  outl "wrap_styled.7"
    (T.wrap_styled 6 "你好世界你好世界你好");

  (* ---- inline markdown ---- *)
  let inline_cases =
    [ "plain text here";
      "a **bold** and *italic* and ***both*** end";
      "use `code span` and ``tick ` inside`` done";
      "a [link label](https://example.com/x) here";
      "an ![alt text](img.png) image";
      "~~struck~~ and __strong__ _em_ a_b_c";
      "escape \\*star\\* and &amp; &lt;tag&gt; &nbsp;end";
      "visit https://example.com/path?q=1. or www.example.com/a, mail me@example.com now";
      "<https://auto.example.com> and <user@example.com> and <b>html</b>";
      "[ref link][id] and [shortcut] and [collapsed][] end";
      "[def]: https://example.com";
      "**bold *nested italic* text** tail";
      "unclosed **bold and `code";
      "a * b * c and 2 * 3";
      "title [x](url \"the title\") end";
      "code ` spaced ` end";
      "<!-- comment --> after";
      "ftp://files.example.com/x end";
    ]
  in
  List.iteri
    (fun i text ->
      outs (Printf.sprintf "inline.r.%d" i)
        (T.inline_markdown ~color:true ~theme:Tui_theme.default
           ~mode:T.Rendered
           ~base_fg:Tui_theme.default.markdown.text text);
      outs (Printf.sprintf "inline.s.%d" i)
        (T.inline_markdown ~color:true ~theme:Tui_theme.default
           ~mode:T.Source
           ~base_fg:Tui_theme.default.markdown.text text);
      outs (Printf.sprintf "inline.p.%d" i)
        (T.inline_markdown ~color:false ~theme:Tui_theme.default
           ~mode:T.Rendered
           ~base_fg:Tui_theme.default.markdown.text text))
    inline_cases;
  outs "inline.light"
    (T.inline_markdown ~color:true ~theme:Tui_theme.opencode_light
       ~mode:T.Rendered
       ~base_fg:Tui_theme.opencode_light.markdown.text
       "a **bold** [x](y)");

  (* ---- syntax ---- *)
  List.iter
    (fun lang ->
      out ("norm_lang." ^ esc lang)
        (opt_s (T.normalize_syntax_lang (Some lang))))
    [ "ts"; "tsx"; "js"; "py"; "sh"; "yml"; "jsonc"; "md"; "diff";
      "rs"; "ml"; "rb"; "golang"; "h"; "c++"; "cs"; "kt"; "svg";
      "scss"; "postgres"; "toml"; "zig"; "text"; ""; "unknownlang";
      "Python extra"; "rust{linenos}" ];
  out "norm_lang.none" (opt_s (T.normalize_syntax_lang None));
  List.iter
    (fun lang ->
      outl ("lang_kw." ^ lang)
        (T.syntax_lang_keywords (Some lang)))
    [ "python"; "bash"; "typescript"; "go"; "rust"; "ocaml"; "sql";
      "ruby"; "lua"; "java"; "yaml" ];
  outl "lang_kw.none" (T.syntax_lang_keywords None);
  outl "syntax_keywords" T.syntax_keywords;
  outl "syntax_import" T.syntax_import_keywords;
  outl "syntax_builtins" T.syntax_builtins;
  outl "syntax_constants" T.syntax_constants;
  let syntax_cases =
    [ (Some "typescript",
       "const x: number = foo(1, \"hi\"); // TODO fix");
      (Some "python", "def foo(x): return x + 1  # comment");
      (Some "python", "@decorator\nclass Foo: pass");
      (Some "ocaml", "let x = Some 42 (* note *) in match x with");
      (Some "bash", "echo $HOME/${USER} # hi");
      (Some "json", "{\"key\": \"value\", \"n\": 1.5e3, \"b\": true}");
      (Some "diff", "@@ -1,2 +1,2 @@");
      (Some "diff", "+added line");
      (Some "diff", "-removed line");
      (Some "diff", " context line");
      (Some "markdown", "# Heading");
      (Some "markdown", "> quote");
      (Some "rust", "fn main() { let s = \"a\\n\"; println!(\"{}\", s); }");
      (Some "javascript", "const t = `hi ${name} bye ${x + 1} end`;");
      (Some "html", "<div class=\"box\">text</div>");
      (Some "sql", "SELECT name FROM users WHERE id = 1 -- note");
      (Some "go", "func main() { x := 0x1F }");
      (None, "plain code block text");
      (Some "typescript", "import { x } from \"./mod\"; export default x;");
      (Some "c", "int main(void) { /* block */ return 0; }");
    ]
  in
  List.iteri
    (fun i (lang, line) ->
      outs (Printf.sprintf "syntax.%d" i)
        (T.syntax_line ?lang ~color:true ~theme:Tui_theme.default
           line);
      outs (Printf.sprintf "syntax_plain.%d" i)
        (T.syntax_line ?lang ~color:false ~theme:Tui_theme.default
           line))
    syntax_cases;

  (* ---- heading / hr / setext / list / table ---- *)
  List.iter
    (fun line ->
      out ("heading." ^ esc line)
        (match T.heading_level line with
         | Some (level, text) ->
             Printf.sprintf "%d:%s" level (esc text)
         | None -> "-"))
    [ "# Title"; "## Sub ##"; "   ### Deep"; "####### No";
      "#NoSpace"; "plain"; "#"; "###### Six" ];
  List.iter
    (fun line -> outb ("hr." ^ esc line) (T.is_hr line))
    [ "---"; "***"; "___"; "- - -"; "--"; "-*-"; "  ---  " ];
  List.iter
    (fun line ->
      out ("setext." ^ esc line)
        (opt_i (T.setext_level line)))
    [ "==="; "---"; "="; "-"; "=-"; "" ];
  List.iter
    (fun line ->
      out ("list_item." ^ esc line)
        (match T.list_item line with
         | Some (indent, `Bullet c, text) ->
             Printf.sprintf "%d:B%c:%s" indent c (esc text)
         | Some (indent, `Number label, text) ->
             Printf.sprintf "%d:N%s:%s" indent label (esc text)
         | None -> "-"))
    [ "- item"; "  * star"; "+ plus"; "1. first"; "12) twelfth";
      "1234567890. too many"; "-no"; "plain" ];
  List.iter
    (fun line -> outl ("split_row." ^ esc line) (T.split_table_row line))
    [ "| a | b |"; "a | b"; "| `x|y` | z |"; "| a \\| b | c |";
      "single" ];
  List.iter
    (fun line ->
      out ("table_delim." ^ esc line)
        (match T.table_delimiter line with
         | Some aligns ->
             String.concat ","
               (List.map
                  (function
                    | T.Align_left -> "L"
                    | T.Align_center -> "C"
                    | T.Align_right -> "R")
                  aligns)
         | None -> "-"))
    [ "| --- | :---: | ---: |"; "--- | ---"; "| a | b |"; "nope";
      "| :- |" ];
  outl "table.1"
    (T.render_table ~color:false ~theme:Tui_theme.default
       ~mode:T.Rendered ~base_fg:Tui_theme.default.markdown.text
       ~width:40 [ "Name"; "Age" ] [ T.Align_left; T.Align_right ]
       [ [ "alice"; "30" ]; [ "bo"; "4" ] ]);
  outl "table.2"
    (T.render_table ~color:true ~theme:Tui_theme.default
       ~mode:T.Rendered ~base_fg:Tui_theme.default.markdown.text
       ~width:24 [ "**Head**"; "Mid" ]
       [ T.Align_center; T.Align_left ]
       [ [ "a longer cell here"; "x" ] ]);
  outl "table.3"
    (T.render_table ~color:false ~theme:Tui_theme.default
       ~mode:T.Source ~base_fg:Tui_theme.default.markdown.text
       ~width:60 [ "A" ] [ T.Align_left ] [ [ "only" ]; [] ]);

  (* ---- block markdown ---- *)
  let md_cases =
    [ "# Title\n\nHello **world**, this is a paragraph that wraps around the width nicely.\n\n- one\n- two [x] done\n- [ ] todo\n\n1. first\n2. second";
      "Para one line\ncontinued here.\n\n---\n\n> quoted **text**\n> more quote";
      "```typescript\nconst x = 1;\n// hi\n```\n\nafter";
      "~~~\nplain fence\n~~~";
      "| A | B |\n| --- | ---: |\n| 1 | 22 |\n| 333 | 4 |";
      "Setext Title\n============\n\nbody text";
      "    indented code\n\nnormal";
      "<div>\nhtml **not md**\n</div>\n\nafter";
      "hard break here  \nnext line\nsoft\nwrap";
      "## Sub\n\n- [x] checked\n- [ ] open\n  - nested item";
      "";
      "\n\n";
      "single";
    ]
  in
  List.iteri
    (fun i text ->
      outl (Printf.sprintf "md.%d" i)
        (T.markdown_lines ~color:false ~width:40 text);
      outl (Printf.sprintf "md_color.%d" i)
        (T.markdown_lines ~color:true ~width:40 text);
      outl (Printf.sprintf "md_src.%d" i)
        (T.markdown_lines ~color:false ~mode:T.Source ~width:40
           text);
      outl (Printf.sprintf "md_narrow.%d" i)
        (T.markdown_lines ~color:false ~width:16 text))
    md_cases;
  let entries, bytes, cap = T.cache_stats T.markdown_line_cache in
  out "md_cache_stats"
    (Printf.sprintf "%d,%d,%d" entries bytes cap);

  (* ---- diff ---- *)
  let patch1 =
    "diff --git a/x b/x\nindex 123..456\n--- a/x\n+++ b/x\n\
     @@ -1,3 +1,3 @@\n context\n-old line\n+new line\n tail\n\
     @@ -10,2 +10,2 @@\n-a\n+b\n"
  in
  outl "parse_diff.1"
    (List.map
       (function
         | T.Hunk s -> "H:" ^ s
         | T.Added (n, s) -> Printf.sprintf "A%d:%s" n s
         | T.Removed (n, s) -> Printf.sprintf "R%d:%s" n s
         | T.Context (a, b, s) -> Printf.sprintf "C%d,%d:%s" a b s
         | T.Meta s -> "M:" ^ s)
       (T.parse_diff patch1));
  outl "parse_diff.2"
    (List.map
       (function
         | T.Hunk s -> "H:" ^ s
         | T.Added (n, s) -> Printf.sprintf "A%d:%s" n s
         | T.Removed (n, s) -> Printf.sprintf "R%d:%s" n s
         | T.Context (a, b, s) -> Printf.sprintf "C%d,%d:%s" a b s
         | T.Meta s -> "M:" ^ s)
       (T.parse_diff "@@ -5 +7 @@\n\n+x\n"));
  outl "diff_unified"
    (T.diff_lines ~color:false ~view:T.Unified ~width:40 patch1);
  outl "diff_unified_color"
    (T.diff_lines ~color:true ~view:T.Unified ~width:40 patch1);
  outl "diff_split"
    (T.diff_lines ~color:false ~view:T.Split ~width:60 patch1);
  outl "diff_auto_wide"
    (T.diff_lines ~color:false ~view:T.Auto ~width:130 patch1);
  outl "diff_nowrap"
    (T.diff_lines ~color:false ~view:T.Unified ~wrap:T.Wrap_none
       ~width:20
       "@@ -1,1 +1,1 @@\n-a very long removed line that exceeds\n+short\n");
  outl "diff_wrap"
    (T.diff_lines ~color:false ~view:T.Unified ~wrap:T.Wrap_word
       ~width:20
       "@@ -1,1 +1,1 @@\n-a very long removed line that exceeds\n+short\n");
  outl "diff_empty" (T.diff_lines ~color:false ~width:40 "");

  (* ---- reasoning / text parts ---- *)
  outl "indent3" (T.indent3 [ "a"; "b" ]);
  outl "text_part.1" (T.text_part_lines ~color:false ~width:40
    "  Hello **world**  ");
  outl "text_part.2" (T.text_part_lines ~color:false ~width:40 "   ");
  outs "reasoning_content.1"
    (T.reasoning_content "thinking [REDACTED] more [REDACTED] end");
  outs "reasoning_content.2" (T.reasoning_content "  plain  ");
  List.iteri
    (fun i text ->
      let title, body = T.reasoning_summary text in
      out (Printf.sprintf "reasoning_summary.%d" i)
        (opt_s title ^ "|" ^ esc body))
    [ "**Plan**\n\nbody here"; "**Plan**\nnot blank";
      "no title body"; "**Multi word title**\r\n\r\nbody  \n" ];
  let reasoning = reasoning_part ~time_created:1000L
      ~time_completed:3500L "**Plan**\n\nthinking body text" in
  outl "reasoning_part.show"
    (T.reasoning_part_lines ~color:false ~thinking:T.Show ~width:40
       reasoning);
  outl "reasoning_part.hide"
    (T.reasoning_part_lines ~color:false ~thinking:T.Hide ~width:40
       reasoning);
  outl "reasoning_part.expanded"
    (T.reasoning_part_lines ~color:false ~thinking:T.Hide
       ~expanded:true ~width:40 reasoning);
  outl "reasoning_part.streaming"
    (T.reasoning_part_lines ~color:false ~thinking:T.Hide ~width:40
       (reasoning_part "**Working**\n\npartial"));
  outl "reasoning_part.empty"
    (T.reasoning_part_lines ~color:false ~width:40
       (reasoning_part "[REDACTED]"));
  outl "reasoning_part.color"
    (T.reasoning_part_lines ~color:true ~thinking:T.Show ~width:40
       reasoning);
  outl "reasoning_part.notreasoning"
    (T.reasoning_part_lines ~color:false ~width:40 (text_part "hi"));
  let group =
    [ reasoning_part ~time_created:0L ~time_completed:1000L
        "**First**\n\na";
      reasoning_part ~time_created:1000L ~time_completed:2500L
        "**Second**\n\nb";
      text_part "ignored" ]
  in
  outl "reasoning_group.1"
    (T.reasoning_group_lines ~color:false ~width:40 group);
  outl "reasoning_group.2"
    (T.reasoning_group_lines ~color:false ~width:40
       [ reasoning_part "**Live**\n\npartial" ]);
  outl "reasoning_group.3"
    (T.reasoning_group_lines ~color:false ~width:40 []);
  outl "reasoning_group.color"
    (T.reasoning_group_lines ~color:true ~width:40 group);

  (* ---- tool helpers ---- *)
  let fields =
    [ ("s", M.String "v"); ("i", M.Int 3); ("f", M.Float 1.5);
      ("b", M.Bool true) ]
  in
  out "json_string" (opt_s (T.json_string fields "s"));
  out "json_string.miss" (opt_s (T.json_string fields "i"));
  out "json_number.i" (opt_f (T.json_number fields "i"));
  out "json_number.f" (opt_f (T.json_number fields "f"));
  out "json_number.miss" (opt_f (T.json_number fields "s"));
  let show_fields fs =
    String.concat "," (List.map fst fs) in
  outs "tool_input.streaming"
    (show_fields (T.tool_input (streaming "x")));
  outs "tool_input.running"
    (show_fields (T.tool_input (running fields fields)));
  outs "tool_metadata.completed_none"
    (show_fields (T.tool_metadata (completed fields [] None)));
  outs "tool_metadata.error"
    (show_fields
       (T.tool_metadata
          (error_state fields (err "x" "y") None (Some fields))));
  out "tool_output.streaming" (opt_s (T.tool_output (streaming "x")));
  out "tool_output.running" (opt_s (T.tool_output (running [] [])));
  out "tool_output.completed"
    (opt_s (T.tool_output
        (completed [] [ tool_text "a"; tool_file "file:///x" None;
                        tool_file "file:///y" (Some "y.txt") ]
           None)));
  out "tool_output.error_none"
    (opt_s (T.tool_output
        (error_state [] (err "x" "y") None None)));
  List.iter
    (fun name ->
      outs ("canonical." ^ name) (T.canonical_tool_name name);
      outs ("display." ^ name) (T.tool_display name))
    [ "bash"; "task"; "apply_patch"; "read"; "mystery" ];
  outb "denied.1" (T.denied_error "user dismissed the question");
  outb "denied.2" (T.denied_error "boom");
  outs "strikethrough.1" (T.strikethrough ~color:true "gone");
  outs "strikethrough.2" (T.strikethrough ~color:false "gone");
  outl "inline_row.1"
    (T.inline_tool_row ~color:false ~icon:"→" ~pending:"Reading…"
       ~complete:true "Read x");
  outl "inline_row.2"
    (T.inline_tool_row ~color:false ~icon:"→" ~pending:"Reading…"
       ~complete:false "Read x");
  outl "inline_row.3"
    (T.inline_tool_row ~color:false ~spinner:true ~icon:"→"
       ~pending:"Reading…" ~complete:false "Read x");
  outl "inline_row.4"
    (T.inline_tool_row ~color:true ~failed:true ~denied:true
       ~error:"line1\nline2" ~error_expanded:true ~icon:"✗"
       ~pending:"P" ~complete:true "Label");
  outl "block_tool.1"
    (T.block_tool_lines ~color:false ~width:30 ~header:"# Title"
       [ ("body", "body"); ("", "") ]);
  outl "block_tool.2"
    (T.block_tool_lines ~color:true ~width:30
       (T.plain_body ~color:true ~theme:Tui_theme.default
          [ "one"; "two" ]));
  outl "collapse.1" (T.collapse_output "a\nb\nc" 10);
  outl "collapse.2"
    (T.collapse_output
       (String.concat "\n"
          (List.init 15 (fun i -> "line" ^ string_of_int i))) 5);
  outl "collapse.3" (T.collapse_output "a\nb" 1);
  outl "metadata_files"
    (List.map
       (fun (path, patch) -> opt_s path ^ ":" ^ esc patch)
       (T.metadata_files
          [ ("files",
             M.Array
               [ M.Object
                   [ ("relativePath", M.String "a.txt");
                     ("patch", M.String "@@ -1 +1 @@") ];
                 M.Object [ ("path", M.String "b.txt") ];
                 M.Object [ ("patch", M.String "p2") ];
                 M.String "junk" ]) ]));

  (* ---- tool part lines ---- *)
  let tool_cases : (string * M.assistant_content) list =
    [ ("shell_done",
       tool_part "bash"
         (completed [ ("command", M.String "ls -la") ]
            [ tool_text "file1\nfile2" ] None));
      ("shell_running",
       tool_part "shell"
         (running [ ("command", M.String "make build");
                    ("workdir", M.String "/tmp/x") ] []));
      ("shell_streaming", tool_part "shell" (streaming "{\"comm"));
      ("shell_error",
       tool_part "shell"
         (error_state [ ("command", M.String "false") ]
            (err "tool" "exit 1") None None));
      ("read",
       tool_part "read"
         (completed [ ("path", M.String "src/main.ml");
                      ("offset", M.Int 10); ("limit", M.Int 5) ]
            [] None));
      ("read_pending", tool_part "read" (running [] []));
      ("glob",
       tool_part "glob"
         (completed [ ("pattern", M.String "*.ml");
                      ("path", M.String "lib") ] []
            (Some [ ("count", M.Int 3) ])));
      ("grep",
       tool_part "grep"
         (completed [ ("pattern", M.String "foo") ] []
            (Some [ ("matches", M.Int 1) ])));
      ("webfetch",
       tool_part "webfetch"
         (completed [ ("url", M.String "https://x.example") ] []
            None));
      ("websearch",
       tool_part "websearch"
         (completed [ ("query", M.String "ocaml") ] []
            (Some [ ("provider", M.String "exa") ])));
      ("write_done",
       tool_part "write"
         (completed [ ("path", M.String "a.txt");
                      ("content", M.String "one\ntwo") ] [] None));
      ("write_pending",
       tool_part "write"
         (running [ ("path", M.String "a.txt") ] []));
      ("edit",
       tool_part "edit"
         (completed [ ("path", M.String "a.txt") ] []
            (Some [ ("files",
                     M.Array
                       [ M.Object
                           [ ("relativePath", M.String "a.txt");
                             ("patch",
                              M.String
                                "@@ -1,2 +1,2 @@\n-old\n+new\n") ] ]) ])));
      ("edit_preparing",
       tool_part "edit" (running [ ("path", M.String "a.txt") ] []));
      ("patch",
       tool_part "apply_patch"
         (completed [] []
            (Some [ ("files",
                     M.Array
                       [ M.Object
                           [ ("path", M.String "a.txt");
                             ("patch",
                              M.String "@@ -1 +1 @@\n-a\n+b\n") ];
                         M.Object
                           [ ("path", M.String "b.txt");
                             ("patch",
                              M.String "@@ -2 +2 @@\n-c\n+d\n") ] ]) ])));
      ("patch_failed",
       tool_part "apply_patch"
         (error_state [] (err "tool" "nope") None None));
      ("subagent",
       tool_part "task"
         (completed [ ("description", M.String "explore code");
                      ("agent", M.String "explore") ] [] None));
      ("subagent_continue",
       tool_part "task"
         (running [ ("description", M.String "more");
                    ("sessionID", M.String "ses_1") ] []));
      ("execute",
       tool_part "execute"
         (completed [] []
            (Some
               [ ("toolCalls",
                  M.Array
                    [ M.Object
                        [ ("tool", M.String "read");
                          ("status", M.String "completed");
                          ("input",
                           M.Object
                             [ ("path", M.String "a.txt");
                               ("n", M.Int 2);
                               ("f", M.Float 1.5);
                               ("b", M.Bool true) ]) ];
                      M.Object
                        [ ("tool", M.String "shell");
                          ("status", M.String "error") ] ]);
                 ("files",
                  M.Array
                    [ M.Object
                        [ ("file", M.String "a.txt");
                          ("status", M.String "modified");
                          ("patch",
                           M.String "@@ -1 +1 @@\n-a\n+b\n") ];
                      M.Object
                        [ ("file", M.String "b.txt");
                          ("status", M.String "added");
                          ("additions", M.Int 3);
                          ("deletions", M.Int 1) ];
                      M.Object
                        [ ("file", M.String "c.txt");
                          ("status", M.String "deleted") ] ]) ])));
      ("todowrite",
       tool_part "todowrite"
         (completed
            [ ("todos",
               M.Array
                 [ M.Object
                     [ ("content", M.String "first");
                       ("status", M.String "completed") ];
                   M.Object
                     [ ("content", M.String "second");
                       ("status", M.String "in_progress") ];
                   M.Object
                     [ ("content", M.String "third");
                       ("status", M.String "cancelled") ];
                   M.Object [ ("content", M.String "fourth") ] ]) ]
            [] None));
      ("todo_error",
       tool_part "todowrite"
         (error_state [] (err "tool" "x") None None));
      ("question_answered",
       tool_part "question"
         (completed
            [ ("questions",
               M.Array
                 [ M.Object [ ("question", M.String "Pick?") ];
                   M.Object [ ("question", M.String "Why?") ] ]) ]
            []
            (Some
               [ ("answers",
                  M.Array
                    [ M.Array [ M.String "yes"; M.String "no" ];
                      M.String "because" ]) ])));
      ("question_pending",
       tool_part "question"
         (running
            [ ("questions",
               M.Array
                 [ M.Object [ ("question", M.String "Pick?") ] ]) ]
            []));
      ("skill",
       tool_part "skill"
         (completed [ ("id", M.String "sk1") ] []
            (Some [ ("name", M.String "review") ])));
      ("generic",
       tool_part "mystery"
         (completed [ ("a", M.String "1"); ("n", M.Int 2);
                      ("f", M.Float 2.); ("g", M.Float 2.5);
                      ("b", M.Bool false);
                      ("obj", M.Object []) ] [] None));
      ("generic_running",
       tool_part "mystery" (running [ ("a", M.String "1") ] []));
      ("denied",
       tool_part "question"
         (error_state [] (err "tool" "user dismissed") None None));
    ]
  in
  List.iter
    (fun (name, part) ->
      outl ("tool." ^ name)
        (T.tool_part_lines ~color:false ~width:50 part);
      outl ("tool_color." ^ name)
        (T.tool_part_lines ~color:true ~width:50 part))
    tool_cases;
  outl "tool.nottool"
    (T.tool_part_lines ~color:false ~width:50 (text_part "hi"));
  outl "tool.edit_wide"
    (T.tool_part_lines ~color:false ~width:130
       (List.assoc "edit" tool_cases));

  (* ---- chip / user / footer ---- *)
  outs "chip.1"
    (T.chip ~color:false ~theme:Tui_theme.default ~label:"L"
       ~value:"v");
  outs "chip.2"
    (T.chip ~color:true ~theme:Tui_theme.default ~label:"L"
       ~value:"v");
  let user1 =
    user
      ~files:[ M.Object [ ("mime", M.String "text/plain");
                          ("name", M.String "a.txt") ];
               M.Object [ ("mime", M.String "image/png");
                          ("source",
                           M.Object
                             [ ("uri", M.String "file:///b.png") ]) ];
               M.Object
                 [ ("mime",
                    M.String "application/x-directory");
                   ("name", M.String "src") ] ]
      ~skills:[ M.Object [ ("name", M.String "review") ];
                M.Object [ ("name", M.String "test") ] ]
      "u1" 1000L "hello **world**\nsecond line" in
  outl "user.1" (T.user_lines ~color:false ~width:50 user1);
  outl "user.2" (T.user_lines ~color:true ~width:50 user1);
  outl "user.pending"
    (T.user_lines ~color:false ~pending:true ~width:50 user1);
  outl "user.empty"
    (T.user_lines ~color:false ~width:50 (user "u2" 0L "  "));
  outl "user.agent"
    (T.user_lines ~color:true ~agent_index:2 ~width:50
       (user "u3" 0L "hi"));
  outl "user.notuser"
    (T.user_lines ~color:false ~width:50
       (assistant "a0" 0L []));
  let asst1 =
    assistant ~finish:"stop" ~tokens:(tokens 100. 50. 10.)
      ~time_completed:6000L "a1" 1000L [ text_part "hi" ] in
  outl "footer.1"
    (T.assistant_footer_lines ~color:false ~width:80 asst1);
  outl "footer.2"
    (T.assistant_footer_lines ~color:true ~width:80
       ~model_name:"GPT X" ~duration:2500
       ~tokens_per_second:12.34 ~copy_icon:`Copy asst1);
  outl "footer.3"
    (T.assistant_footer_lines ~color:false ~width:40
       ~copy_icon:`Check asst1);
  outl "footer.narrow"
    (T.assistant_footer_lines ~color:false ~width:20 asst1);
  outl "footer.error"
    (T.assistant_footer_lines ~color:false ~width:80
       (assistant ~error:(err "api" "boom happened") "a2" 0L []));
  outl "footer.interrupted"
    (T.assistant_footer_lines ~color:false ~width:80
       (assistant ~finish:"interrupted" "a3" 0L []));
  outl "footer.free_limit"
    (T.assistant_footer_lines ~color:false ~width:80
       (assistant
          ~error:{ Message.type_ = "free_limit"; message = "";
                   status = None; retryAfterMs = Some 47100000 }
          "a4" 0L []));
  outl "footer.retry"
    (T.assistant_footer_lines ~color:false ~width:80
       (assistant
          ~retry:{ Message.attempt = 2; at = 1700000065000L;
                   error = err "api" "slow down" }
          "a5" 0L []));
  outl "footer.notassistant"
    (T.assistant_footer_lines ~color:false ~width:80
       (user "u9" 0L "hi"));

  (* ---- message_lines_flat: every kind ---- *)
  let flat_cases : (string * M.t) list =
    [ ("user", user1);
      ("assistant",
       assistant ~finish:"stop" "af" 1000L
         [ reasoning_part ~time_created:1000L
             ~time_completed:2000L "**Think**\n\nbody";
           text_part "answer **here**";
           tool_part "read"
             (completed [ ("path", M.String "a.txt") ] [] None) ]);
      ("assistant_streaming",
       assistant "as" 1000L
         [ reasoning_part "**Live**\n\npartial";
           text_part "typing" ]);
      ("synthetic",
       M.Synthetic
         { base = base "syn1" 0L; text = "synthetic note";
           description = None });
      ("synthetic_subagent",
       M.Synthetic
         { base = base_meta "syn2" 0L
             [ ("source", M.String "subagent");
               ("agent", M.String "explore");
               ("model", M.String "gpt-x");
               ("state", M.String "completed") ];
           text = "sub result"; description = Some "did work" });
      ("synthetic_shell",
       M.Synthetic
         { base = base_meta "syn3" 0L
             [ ("source", M.String "shell");
               ("command", M.String "ls") ];
           text = "shell out"; description = None });
      ("synthetic_codemode",
       M.Synthetic
         { base = base_meta "syn4" 0L
             [ ("source", M.String "codemode");
               ("code", M.String "run()") ];
           text = "code out"; description = None });
      ("system",
       M.System { base = base "sys1" 0L; text = "system prompt";
                  description = Some "sys desc" });
      ("system_nodesc",
       M.System { base = base "sys2" 0L; text = "system prompt";
                  description = None });
      ("skill",
       M.Skill { base = base "sk1" 0L; skill = "review";
                 name = "Review"; text = "skill body" });
      ("model_switched",
       M.ModelSelected
         { base = base "ms1" 0L;
           model = { Message.id = "gpt-y"; providerID = "openai";
                     variant = Some "high" };
           previous = Some model });
      ("agent_switched",
       M.AgentSelected { base = base "ag1" 0L; agent = "plan";
                         previous = Some "build" });
      ("location_switched",
       M.LocationSwitched
         { base = base "loc1" 0L;
           location = { Message.directory = "/tmp/proj";
                        workspaceID = None };
           projectID = None; subpath = None; previous = None });
      ("compaction_running",
       M.Compaction
         { base = base "c1" 0L; reason = "auto";
           status = M.Compaction_running { summary = "" } });
      ("compaction_completed",
       M.Compaction
         { base = base "c2" 0L; reason = "manual";
           status =
             M.Compaction_completed
               { model = None; credentialID = None;
                 native_messages = None; native_extra = [];
                 summary = "the summary"; cost = None;
                 tokens = Some (tokens 10. 5. 0.) } });
      ("compaction_failed",
       M.Compaction
         { base = base "c3" 0L; reason = "auto";
           status =
             M.Compaction_failed
               { error = err "api" "compact boom"; cost = None;
                 tokens = None } });
      ("idle",
       M.Idle { base = base "i1" 0L; outcome = "completed";
                error = None });
      ("idle_error",
       M.Idle { base = base "i2" 0L; outcome = "error";
                error = Some (err "api" "idle boom") });
      ("shell",
       M.Shell
         { base = base "sh1" 0L; shellID = "shell_1";
           command = "ls -la"; status = "exited"; exit = Some 0.;
           output = Some { Message.output = "a.txt\nb.txt";
                           cursor = 11; size = 11;
                           truncated = false };
           time_completed = Some 2000L });
      ("shell_running",
       M.Shell
         { base = base "sh2" 0L; shellID = "shell_2";
           command = "sleep 9"; status = "running"; exit = None;
           output = None; time_completed = None });
    ]
  in
  List.iter
    (fun (name, message) ->
      outl ("flat." ^ name)
        (T.message_lines_flat ~color:false ~width:60 message);
      outl ("flat_color." ^ name)
        (T.message_lines_flat ~color:true ~width:60 message);
      outb ("static." ^ name) (T.message_static message);
      outs ("cache_id." ^ name) (T.message_cache_id message))
    flat_cases;
  outl "flat.thinking_show"
    (T.message_lines_flat ~color:false ~thinking:T.Show ~width:60
       (List.assoc "assistant" flat_cases));
  outl "flat.expanded"
    (T.message_lines_flat ~color:false
       ~expanded_groups:[ "af:0" ] ~width:60
       (List.assoc "assistant" flat_cases));
  outs "reasoning_group_key" (T.reasoning_group_key "af" 0);
  outs "reasoning_group_key.2" (T.reasoning_group_key "af" 3);
  outl "reasoning_group_keys"
    (T.reasoning_group_keys
       (List.map snd flat_cases));

  (* ---- turn metrics ---- *)
  let hist : M.t list =
    [ user "mu1" 0L "first";
      assistant ~finish:"stop" ~tokens:(tokens 100. 60. 10.)
        ~time_first_token:1000L ~time_streamed:3500L
        ~time_completed:4000L "ma1" 500L
        [ text_part "a" ];
      user "mu2" 5000L "second";
      assistant ~tokens:(tokens 50. 30. 0.)
        ~time_streamed:8500L ~time_completed:9000L "ma2" 6000L
        [ text_part "b" ];
      assistant ~error:(err "api" "x") "ma3" 9500L [];
      M.Synthetic
        { base = base_meta "msyn" 9600L
            [ ("source", M.String "subagent") ];
          text = "t"; description = None } ]
  in
  outi "turn_input.1" (T.turn_input_index hist 1 true);
  outi "turn_input.2" (T.turn_input_index hist 3 false);
  outi "turn_input.3" (T.turn_input_index hist 0 true);
  outi "turn_input.4" (T.turn_input_index hist 6 true);
  outb "turn_legacy.hist" (T.turn_legacy hist);
  List.iter
    (fun id ->
      let message = List.find (fun m -> M.id m = id) hist in
      out ("turn_duration." ^ id)
        (opt_i (T.turn_duration hist message));
      out ("turn_tps." ^ id)
        (opt_f (T.turn_tokens_per_second hist message)))
    [ "ma1"; "ma2"; "ma3"; "mu1" ];
  let legacy_hist : M.t list =
    [ user "lu1" 0L "x";
      assistant ~tokens:(tokens 10. 20. 0.)
        ~time_streamed:2500L ~time_completed:3000L "la1" 1000L
        [ text_part "a" ] ]
  in
  outb "turn_legacy.legacy" (T.turn_legacy legacy_hist);
  out "turn_duration.legacy"
    (opt_i (T.turn_duration legacy_hist (List.nth legacy_hist 1)));
  out "turn_tps.legacy"
    (opt_f (T.turn_tokens_per_second legacy_hist
        (List.nth legacy_hist 1)));
  let metrics_lines table =
    Hashtbl.fold
      (fun id (d, t) acc ->
        (id ^ ":" ^ opt_i d ^ ":" ^ opt_f t) :: acc)
      table []
    |> List.sort String.compare
  in
  outl "metrics_map" (metrics_lines (T.turn_metrics_map hist));
  outl "metrics_map.again"
    (metrics_lines (T.turn_metrics_map hist));
  outl "metrics_map.empty" (metrics_lines (T.turn_metrics_map []));
  outl "metrics_map.legacy"
    (metrics_lines (T.turn_metrics_map legacy_hist));

  (* ---- grouping / projection / chunks ---- *)
  List.iter
    (fun name -> outb ("exploration." ^ name) (T.exploration_tool name))
    [ "read"; "Read"; "grep"; "bash"; "websearch" ];
  let instruction_msg =
    M.Synthetic
      { base = base_meta "inst1" 0L
          [ ("instruction",
             M.Object
               [ ("paths",
                  M.Array [ M.String "AGENTS.md";
                            M.String "docs/x.md" ]) ]) ];
        text = "instructions"; description = None } in
  outl "instruction_paths"
    (T.instruction_paths_of_message instruction_msg);
  outl "instruction_paths.none"
    (T.instruction_paths_of_message user1);
  let kind_name = function
    | T.GActivity -> "activity"
    | T.GReasoning -> "reasoning"
    | T.GExploration -> "exploration"
    | T.GInstructions -> "instructions"
  in
  List.iter
    (fun (name, part) ->
      List.iter
        (fun (vname, verbosity) ->
          outl ("part_path." ^ name ^ "." ^ vname)
            (List.map kind_name
               (T.part_group_path ~verbosity part)))
        [ ("low", T.Low); ("medium", T.Medium); ("high", T.High) ];
      outb ("tool_active." ^ name) (T.tool_is_active part);
      outs ("busy_label." ^ name) (T.busy_label part))
    [ ("text", text_part "hi");
      ("reasoning", reasoning_part "**T**\n\nb");
      ("read", tool_part "read" (running [] []));
      ("shell", tool_part "shell"
          (completed [ ("command", M.String "ls") ] [] None));
      ("question", tool_part "question" (running [] [])) ];
  let transcript : M.t list =
    [ user "tu1" 0L "do the thing";
      assistant ~finish:"stop" ~tokens:(tokens 100. 40. 5.)
        ~time_completed:5000L "ta1" 1000L
        [ reasoning_part ~time_created:1000L
            ~time_completed:2000L "**Plan**\n\nsteps";
          tool_part ~id:"t1" "read"
            (completed [ ("path", M.String "a.txt") ] [] None);
          tool_part ~id:"t2" "glob"
            (completed [ ("pattern", M.String "*.ml") ] []
               (Some [ ("count", M.Int 2) ]));
          tool_part ~id:"t3" "shell"
            (completed [ ("command", M.String "ls") ]
               [ tool_text "out" ] None);
          text_part "done **now**" ];
      instruction_msg;
      assistant "ta2" 6000L
        [ tool_part ~id:"t4" "grep" (running
              [ ("pattern", M.String "foo") ] []);
          reasoning_part "**Live**\n\npartial" ] ]
  in
  let describe_entry (entry : T.transcript_entry) =
    Printf.sprintf "%s:%d:%s:%s" (M.id entry.te_message)
      entry.te_part_index
      (match entry.te_part with
       | None -> "none"
       | Some (M.Text _) -> "text"
       | Some (M.Reasoning _) -> "reasoning"
       | Some (M.Compaction_part _) -> "compaction"
       | Some (M.Tool { name; _ }) -> "tool:" ^ name)
      (b01 entry.te_footer)
  in
  let rec describe_node = function
    | T.TEntry entry -> "E(" ^ describe_entry entry ^ ")"
    | T.TGroup { kind; children; completed; key } ->
        Printf.sprintf "G(%s,%s,%s)[%s]" (kind_name kind) key
          (b01 completed)
          (String.concat ";" (List.map describe_node children))
  in
  List.iter
    (fun (vname, verbosity) ->
      let entries = T.entries_of_messages ~verbosity transcript in
      outl ("entries." ^ vname)
        (List.map
           (fun (entry, path) ->
             describe_entry entry ^ "|"
             ^ String.concat "," (List.map kind_name path))
           entries);
      let nodes = T.build_nodes entries in
      outl ("nodes." ^ vname) (List.map describe_node nodes);
      outl ("node_entries." ^ vname)
        (List.concat_map
           (fun node -> List.map describe_entry (T.node_entries node))
           nodes))
    [ ("low", T.Low); ("medium", T.Medium); ("high", T.High) ];
  let entry0 =
    { T.te_message = List.nth transcript 1; te_part_index = 2;
      te_part = None; te_footer = false } in
  List.iter
    (fun (kind, level) ->
      outs (Printf.sprintf "group_key.%s.%d" (kind_name kind) level)
        (T.group_key_of ~level kind entry0))
    [ (T.GReasoning, 0); (T.GReasoning, 1); (T.GActivity, 0);
      (T.GExploration, 0); (T.GInstructions, 0) ];
  let ctx_low =
    T.make_render_ctx ~color:false ~width:60 transcript in
  let ctx_high =
    T.make_render_ctx ~color:false ~verbosity:T.High ~width:60
      transcript in
  List.iter
    (fun (ctx_name, ctx) ->
      List.iter
        (fun kind ->
          outb (Printf.sprintf "group_expanded.%s.%s" ctx_name
                  (kind_name kind))
            (T.group_expanded ctx kind "some:key");
          outb (Printf.sprintf "group_expanded_on.%s.%s" ctx_name
                  (kind_name kind))
            (T.group_expanded
               { ctx with rc_expanded_groups = [ "some:key" ] }
               kind "some:key"))
        [ T.GActivity; T.GReasoning; T.GExploration; T.GInstructions ])
    [ ("low", ctx_low); ("high", ctx_high) ];
  outl "render_entry.footer"
    (T.render_entry ctx_low
       { T.te_message = List.nth transcript 1; te_part_index = -1;
         te_part = None; te_footer = true });
  outl "render_entry.text"
    (T.render_entry ctx_low
       { T.te_message = List.nth transcript 1; te_part_index = 4;
         te_part = Some (text_part "done **now**");
         te_footer = false });
  let all_entries =
    List.map fst (T.entries_of_messages ~verbosity:T.Low transcript)
  in
  let act_open, act_open_active =
    T.activity_summary all_entries false in
  out "activity_summary.open"
    (esc act_open ^ "|" ^ b01 act_open_active);
  let act_closed, act_closed_active =
    T.activity_summary all_entries true in
  out "activity_summary.closed"
    (esc act_closed ^ "|" ^ b01 act_closed_active);
  outs "exploration_label.open" (T.exploration_label all_entries false);
  outs "exploration_label.closed"
    (T.exploration_label all_entries true);
  let nodes_low =
    T.build_nodes (T.entries_of_messages ~verbosity:T.Low transcript)
  in
  List.iteri
    (fun i node ->
      let lines, summaries = T.render_node ctx_low node in
      outl (Printf.sprintf "render_node.%d" i) lines;
      outl (Printf.sprintf "render_node_summaries.%d" i)
        (List.map (fun (k, o) -> k ^ ":" ^ string_of_int o)
           summaries))
    nodes_low;
  let chunks, summaries = T.render_projection ctx_low transcript in
  List.iteri
    (fun i lines -> outl (Printf.sprintf "projection.%d" i) lines)
    chunks;
  outl "projection_summaries"
    (List.map
       (fun (k, c, o) -> Printf.sprintf "%s:%d:%d" k c o)
       summaries);
  outl "message_lines.assistant"
    (T.message_lines ~color:false ~width:60 (List.nth transcript 1));
  outl "message_lines.copy"
    (T.message_lines ~color:false ~copy_icon:`Copy ~width:60
       (List.nth transcript 1));
  outl "message_lines.copied"
    (T.message_lines ~color:false ~copy_icon:`Check ~width:60
       (List.nth transcript 1));
  outi "chunk_height.0" (T.chunk_height []);
  outi "chunk_height.3" (T.chunk_height [ "a"; "b"; "c" ]);
  outl "group_summary_rows"
    (List.map (fun (k, r) -> k ^ ":" ^ string_of_int r)
       (T.group_summary_rows ~color:false ~width:60 transcript));
  List.iter
    (fun (vname, verbosity) ->
      let chunks =
        T.message_chunks ~color:false ~verbosity ~width:60
          transcript in
      List.iteri
        (fun i lines ->
          outl (Printf.sprintf "chunks.%s.%d" vname i) lines)
        chunks;
      outl ("render_messages." ^ vname)
        (T.render_messages ~color:false ~verbosity ~width:60
           transcript))
    [ ("low", T.Low); ("medium", T.Medium); ("high", T.High) ];
  outl "chunks.grouping_none"
    (List.concat
       (T.message_chunks ~color:false ~grouping:T.Grouping_none
          ~width:60 transcript));
  outl "chunks.expanded"
    (List.concat
       (T.message_chunks ~color:false
          ~expanded_groups:[ "activity:ta1:0" ] ~width:60
          transcript));
  outl "chunks.copy_icons"
    (List.concat
       (T.message_chunks ~color:false ~copy_icons:true
          ~copied_id:"ta1" ~width:60 transcript));
  outl "chunks.again"
    (List.concat
       (T.message_chunks ~color:false ~width:60 transcript));
  let entries, bytes, cap = T.cache_stats T.message_cache in
  out "message_cache_stats"
    (Printf.sprintf "%d,%d,%d" entries bytes cap);
  outl "footer_rows"
    (List.map (fun (id, row) -> id ^ ":" ^ string_of_int row)
       (T.assistant_footer_rows ~color:false ~width:60 transcript));
  List.iter
    (fun (name, height, offset) ->
      let total, off, lines =
        T.render_messages_window ~color:false ~height ~offset
          ~width:60 transcript in
      out ("window." ^ name)
        (Printf.sprintf "%d,%d" total off);
      outl ("window_lines." ^ name) lines)
    [ ("tail", 5, None); ("head", 5, Some 0); ("mid", 4, Some 3);
      ("all", 100, None); ("zero", 0, None);
      ("past", 5, Some 999) ];

  (* ---- bounded cache direct ---- *)
  let cache =
    T.bounded_cache ~entry_cap:2 ~byte_cap:100000
      ~size_of:T.lines_bytes in
  outi "lines_bytes" (T.lines_bytes [ "ab"; "cde" ]);
  out "cache.find.miss"
    (match T.cache_find cache "a" with
     | Some _ -> "hit" | None -> "miss");
  T.cache_put cache "a" [ "1" ];
  T.cache_put cache "b" [ "22" ];
  T.cache_put cache "c" [ "333" ];
  let entries, bytes, cap = T.cache_stats cache in
  out "cache.stats.1" (Printf.sprintf "%d,%d,%d" entries bytes cap);
  List.iter
    (fun key ->
      out ("cache.find." ^ key)
        (match T.cache_find cache key with
         | Some lines -> String.concat "," lines
         | None -> "miss"))
    [ "a"; "b"; "c" ];
  T.cache_put cache "d" [ "4444" ];
  let entries, bytes, _ = T.cache_stats cache in
  out "cache.stats.2" (Printf.sprintf "%d,%d" entries bytes);
  List.iter
    (fun key ->
      out ("cache.find2." ^ key)
        (match T.cache_find cache key with
         | Some lines -> String.concat "," lines
         | None -> "miss"))
    [ "b"; "c"; "d" ];
  let small =
    T.bounded_cache ~entry_cap:100 ~byte_cap:400
      ~size_of:T.lines_bytes in
  T.cache_put small "big" [ String.make 200 'x' ];
  let entries, bytes, _ = T.cache_stats small in
  out "cache.stats.big_skip" (Printf.sprintf "%d,%d" entries bytes);
  print_endline "done|1"
