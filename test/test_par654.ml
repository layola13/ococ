(* par654: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run: routes/home.tsx,
   feature-plugins/{home/footer,prompt/footer}.tsx,
   component/prompt/{index,autocomplete,metadata,move}.tsx,
   prompt/{attachment,content,directory-completion,
   directory-recents,frecency,parse,traits}.ts/tsx,
   routes/session/composer/tabs.ts, cli-rs routes/home.rs
   paint_logo).

   No provable new 1:1 gap found in this lane (par642/par646/
   par650 had just rescanned the same surfaces; the
   editor-context subsystem and the composer draft media strip
   remain the known gaps recorded earlier, not new findings).
   This test pins edge semantics probed in this lane; zero
   library change. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par654: " ^ name)

(* --- routes/home.rs paint_logo + routes/home.tsx logoWidth --- *)

let () =
  (* height < 12 hides the logo at any width; width < 22 shows
     only the 4-cell "go" form; width < 44 the 19-cell stacked
     form; otherwise the full 39-cell side-by-side form.  The
     boundaries are strict less-than. *)
  check "logo hidden height 11" (Tui.logo_width ~width:80 ~height:11 = 0);
  check "logo shown height 12" (Tui.logo_width ~width:80 ~height:12 = 39);
  check "logo go width 21" (Tui.logo_width ~width:21 ~height:40 = 4);
  check "logo stacked width 22" (Tui.logo_width ~width:22 ~height:40 = 19);
  check "logo stacked width 43" (Tui.logo_width ~width:43 ~height:40 = 19);
  check "logo full width 44" (Tui.logo_width ~width:44 ~height:40 = 39);
  check "logo hidden beats go" (Tui.logo_width ~width:10 ~height:11 = 0)

(* --- routes/session/composer/tabs.ts busyTab --- *)

let () =
  let tab = Tui_sidebar.busy_tab in
  (* Subagents win even under the script that started them, then
     scripts/media jobs, then shells, else subagents. *)
  check "busy subagents first"
    (tab ~scripts:1 ~images:1 ~videos:1 ~subagents:1 ~shells:1
     = Tui_sidebar.Subagents);
  check "busy scripts jobs"
    (tab ~scripts:1 ~images:0 ~videos:0 ~subagents:0 ~shells:1
     = Tui_sidebar.Jobs);
  check "busy images jobs"
    (tab ~scripts:0 ~images:1 ~videos:0 ~subagents:0 ~shells:0
     = Tui_sidebar.Jobs);
  check "busy videos jobs"
    (tab ~scripts:0 ~images:0 ~videos:1 ~subagents:0 ~shells:0
     = Tui_sidebar.Jobs);
  check "busy shells shell"
    (tab ~scripts:0 ~images:0 ~videos:0 ~subagents:0 ~shells:1
     = Tui_sidebar.Shell);
  check "busy idle subagents"
    (tab ~scripts:0 ~images:0 ~videos:0 ~subagents:0 ~shells:0
     = Tui_sidebar.Subagents)

(* --- prompt/frecency.tsx parseFrecency / calculateFrecency --- *)

let () =
  let entries =
    Prompt_attach.parse_frecency
      "{\"path\":\"/a\",\"frequency\":1,\"lastOpen\":100}\n\
       not json\n\
       {\"path\":\"/b\",\"frequency\":2,\"lastOpen\":300}\n\
       {\"path\":\"/a\",\"frequency\":5,\"lastOpen\":200}\n"
  in
  (* Latest line per path wins, bad lines drop, order is
     lastOpen descending. *)
  check "frecency dedup count" (List.length entries = 2);
  check "frecency sorted desc"
    (List.map (fun e -> e.Prompt_attach.frecency_path) entries
     = [ "/b"; "/a" ]);
  check "frecency latest wins"
    ((List.nth entries 1).frequency = 5.);
  (* frequency / (1 + ageDays): one day old halves the score,
     an unknown path scores 0. *)
  let day = 86400000. in
  check "frecency decay"
    (Prompt_attach.frecency_score entries ~now_ms:(200. +. day) "/a"
     = 2.5);
  check "frecency unknown zero"
    (Prompt_attach.frecency_score entries ~now_ms:0. "/zzz" = 0.)

(* --- prompt/directory-completion.ts matches/search --- *)

let () =
  (* Dot-directories stay hidden on an empty leaf query and
     appear once the user types the dot; prefix match is
     case-insensitive; leading slashes are stripped. *)
  check "dotdir hidden empty" (not (Tui_input.directory_matches ".git" ""));
  check "dotdir shown typed" (Tui_input.directory_matches ".git" ".g");
  check "directory prefix case"
    (Tui_input.directory_matches "Src" "s"
     && not (Tui_input.directory_matches "Src" "r"));
  check "directory strip slashes"
    (Tui_input.directory_matches "//src" "s");
  (* "~" and "../.." resolve to a directory with an empty leaf
     query and a prefix that keeps what was typed. *)
  let dir, prefix, query =
    Tui_input.directory_search ~root:"/proj" ~home:"/home/u" "~"
  in
  check "directory tilde" (dir = "/home/u" && prefix = "~/" && query = "");
  let dir, prefix, query =
    Tui_input.directory_search ~root:"/proj/sub" ~home:"/home/u" "../.."
  in
  check "directory dotdot"
    (prefix = "../../" && query = "" && dir <> "")

(* --- prompt/attachment.ts promptAttachmentLabel --- *)

let () =
  let chip label uri : Tui_input.file_chip =
    {
      uri;
      name = None;
      description = None;
      path = None;
      server = None;
      label;
      start = 0;
      stop = 0;
    }
  in
  (* Numbering continues past the highest existing label of the
     same kind, not the count; other kinds do not interfere. *)
  check "image label past highest"
    (Prompt_attach.label_for
       [ chip "[Image 3]" "data:image/png;base64,a";
         chip "[PDF 9]" "data:application/pdf;base64,b" ]
       "data:image/png;base64,c"
     = Some "[Image 4]");
  (* An identical image (same uri and name/description metadata)
     reuses its label; a PDF never reuses. *)
  check "image label reuse"
    (Prompt_attach.label_for
       [ chip "[Image 3]" "data:image/png;base64,a" ]
       "data:image/png;base64,a"
     = Some "[Image 3]");
  check "pdf label no reuse"
    (Prompt_attach.label_for
       [ chip "[PDF 3]" "data:application/pdf;base64,a" ]
       "data:application/pdf;base64,a"
     = Some "[PDF 4]");
  (* A pasted local video stays file: until sent; the extension
     match is case-insensitive and anchored at the end. *)
  check "video file label"
    (Prompt_attach.label_for [] "file:///tmp/clip.MP4" = Some "[Video 1]");
  check "video not suffix"
    (Prompt_attach.label_for [] "file:///tmp/clip.mp4.bak" = None);
  check "unsupported attachment"
    (Prompt_attach.label_for [] "data:text/plain;base64,a" = None);
  print_endline "par654 ok"
