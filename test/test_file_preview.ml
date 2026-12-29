(* Transcript file-path click preview (user addition, 214):
   paths in assistant answers (bare relative/absolute, markdown
   link targets, code spans) paint as links only when the file
   exists under the session directory, a plain click opens a
   scrollable preview panel (Esc returns), images reuse the
   image preview, video/binary show info + external open, and
   in a web container (Cloud Shell/Codespaces/Gitpod) the click
   registers only that file behind a token-gated preview URL
   (md rendered, txt/code plain, image/video native). Sensitive
   files are refused visibly; traversal and wrong tokens 403. *)

open Ocaml_opencode_lib

let check name cond =
  if not cond then begin
    Printf.eprintf "FAIL %s\n" name;
    exit 1
  end

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let write_file path content =
  let oc = open_out_bin path in
  output_string oc content;
  close_out oc

let () =
  let dir = Filename.temp_file "fileprev" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  let sub = Filename.concat dir "ocb1/deliverables/x" in
  ignore (Sys.command ("mkdir -p " ^ Filename.quote sub));
  let report = Filename.concat sub "REPORT.md" in
  write_file report "# Title\n\nhello **world**\n\n```ocaml\nlet x = 1\n```\n";
  let mp4 = Filename.concat dir "speech.mp4" in
  write_file mp4 "\000\000\000\024ftypmp42fakevideo";
  let env_file = Filename.concat dir ".env" in
  write_file env_file "SECRET=1\n";
  (* --- candidate scanning --- *)
  let cands =
    File_preview.candidates
      "see ocb1/deliverables/x/REPORT.md and speech.mp4, also \
       https://example.com/a.md and version 1.2.3 and nope.txt."
  in
  let paths = List.map (fun (_, _, p) -> p) cands in
  check "cand rel" (List.mem "ocb1/deliverables/x/REPORT.md" paths);
  check "cand bare" (List.mem "speech.mp4" paths);
  check "cand no url" (not (List.exists (contains "example.com") paths));
  check "cand trailing dot trimmed" (List.mem "nope.txt" paths);
  (* --- resolve: exists only, relative to session directory --- *)
  check "resolve rel"
    (File_preview.resolve ~directory:dir "ocb1/deliverables/x/REPORT.md"
     = Some report);
  check "resolve missing"
    (File_preview.resolve ~directory:dir "nope.txt" = None);
  check "resolve abs"
    (File_preview.resolve ~directory:"/nonexistent" mp4 = Some mp4);
  check "resolve url none"
    (File_preview.resolve ~directory:dir "https://example.com/a.md" = None);
  (* --- sensitivity + classification --- *)
  check "sensitive env" (File_preview.is_sensitive_path env_file);
  check "sensitive key" (File_preview.is_sensitive_path "/x/id_rsa");
  check "sensitive token" (File_preview.is_sensitive_path "/x/api_token.txt");
  check "not sensitive" (not (File_preview.is_sensitive_path report));
  check "kind md" (File_preview.kind_of_path report = File_preview.Markdown);
  check "kind mp4" (File_preview.kind_of_path mp4 = File_preview.Video);
  (* --- load: text lines, sensitive refused, binary info --- *)
  (match File_preview.load report with
   | File_preview.Text { lines; _ } ->
       check "load md lines" (List.mem "# Title" lines)
   | _ -> check "load md" false);
  (match File_preview.load env_file with
   | File_preview.Refused msg -> check "refused msg" (contains msg "ensitive")
   | _ -> check "load env refused" false);
  (match File_preview.load mp4 with
   | File_preview.Info lines ->
       check "mp4 info" (List.exists (fun l -> contains l "speech.mp4") lines)
   | _ -> check "load mp4 info" false);
  (match File_preview.load (Filename.concat dir "gone.md") with
   | File_preview.Refused _ -> ()
   | _ -> check "load gone refused" false);
  (* --- markdown rendering for the web page --- *)
  let html = File_preview.md_to_html "# Hi\n\n- a\n- b\n\n`code` <x>\n" in
  check "md h1" (contains html "<h1>Hi</h1>");
  check "md li" (contains html "<li>a</li>");
  check "md escapes" (contains html "&lt;x&gt;");
  (* --- token-gated registry + route --- *)
  let id, token = File_preview.register report in
  let page =
    File_preview.handle ~path:("/file-preview/" ^ id)
      ~query:("token=" ^ token)
  in
  (match page with
   | Some (200, _, body) ->
       check "page renders md" (contains body "<h1>Title</h1>");
       check "page title" (contains body "REPORT.md")
   | _ -> check "page 200" false);
  (match
     File_preview.handle ~path:("/file-preview/" ^ id) ~query:"token=wrong"
   with
   | Some (403, _, _) -> ()
   | _ -> check "wrong token 403" false);
  (match
     File_preview.handle
       ~path:("/file-preview/" ^ id ^ "/../../etc/passwd")
       ~query:("token=" ^ token)
   with
   | Some (404, _, _) | Some (403, _, _) -> ()
   | _ -> check "traversal refused" false);
  (match
     File_preview.handle ~path:"/file-preview/nope" ~query:("token=" ^ token)
   with
   | Some (403, _, _) -> ()
   | _ -> check "unknown id 403" false);
  (* video page uses a native <video> over the raw route *)
  let vid, vtoken = File_preview.register mp4 in
  (match
     File_preview.handle ~path:("/file-preview/" ^ vid)
       ~query:("token=" ^ vtoken)
   with
   | Some (200, _, body) -> check "video tag" (contains body "<video")
   | _ -> check "video page" false);
  (match
     File_preview.handle
       ~path:("/file-preview/" ^ vid ^ "/raw")
       ~query:("token=" ^ vtoken)
   with
   | Some (200, mime, _) -> check "raw mime" (mime = "video/mp4")
   | _ -> check "raw 200" false);
  (* sensitive files never serve, even registered *)
  let sid, stoken = File_preview.register env_file in
  (match
     File_preview.handle ~path:("/file-preview/" ^ sid)
       ~query:("token=" ^ stoken)
   with
   | Some (403, _, body) -> check "sensitive 403 msg" (contains body "ensitive")
   | _ -> check "sensitive route 403" false);
  (* --- recent files from transcript texts, newest first --- *)
  let recent =
    File_preview.recent_files ~directory:dir
      [ "first ocb1/deliverables/x/REPORT.md"; "then speech.mp4 and gone.md" ]
  in
  check "recent order" (recent = [ mp4; report ]);
  (* --- markdown paint + click hit-test --- *)
  let resolver = File_preview.resolver ~directory:dir in
  let text =
    "Report at ocb1/deliverables/x/REPORT.md and [clip](speech.mp4) \
     and missing/nope.md end"
  in
  let lines =
    Tui_message.markdown_lines ~color:false ~width:200 ~file_link:resolver
      text
  in
  let joined = String.concat "\n" lines in
  check "painted path kept" (contains joined "ocb1/deliverables/x/REPORT.md");
  check "no marker in frame" (not (contains joined "\005"));
  let col_of needle =
    let line = List.hd lines in
    let rec go i =
      if i + String.length needle <= String.length line
         && String.sub line i (String.length needle) = needle
      then i
      else go (i + 1)
    in
    go 0
  in
  check "click md path"
    (Tui_message.markdown_file_link_at ~file_link:resolver ~width:200 ~row:0
       ~col:(col_of "REPORT.md") text
     = Some report);
  check "click link label"
    (Tui_message.markdown_file_link_at ~file_link:resolver ~width:200 ~row:0
       ~col:(col_of "clip") text
     = Some mp4);
  check "click missing none"
    (Tui_message.markdown_file_link_at ~file_link:resolver ~width:200 ~row:0
       ~col:(col_of "nope.md") text
     = None);
  check "click plain none"
    (Tui_message.markdown_file_link_at ~file_link:resolver ~width:200 ~row:0
       ~col:0 text
     = None);
  (* --- reference-style links + table cells ---
     A usage resolves through its definition (anywhere in the
     document, first definition wins) into the same resolver
     as an inline target; the shown text is unchanged, an
     undefined reference never links, and a definition inside
     fenced code does not count.  Table cells link inline,
     reference, bare and code-span paths like prose, with the
     grid layout byte-identical to the no-resolver render. *)
  let click_needle ?(width = 80) text needle =
    let lines =
      Tui_message.markdown_lines ~color:false ~width ~file_link:resolver
        text
    in
    let rec find row = function
      | [] -> None
      | line :: rest ->
          let n = String.length line and m = String.length needle in
          let rec go i =
            if i + m > n then None
            else if String.sub line i m = needle then
              Tui_message.markdown_file_link_at ~file_link:resolver ~width
                ~row ~col:(Tui.text_width (String.sub line 0 i)) text
            else go (i + 1)
          in
          (match go 0 with
           | Some _ as hit -> hit
           | None -> find (row + 1) rest)
    in
    find 0 lines
  in
  let report_rel = "ocb1/deliverables/x/REPORT.md" in
  check "ref full"
    (click_needle
       ("see [the report][r] end\n\n[r]: " ^ report_rel)
       "the report"
     = Some report);
  check "ref collapsed"
    (click_needle
       ("see [REPORT.md][] end\n\n[REPORT.md]: " ^ report_rel)
       "REPORT.md"
     = Some report);
  check "ref shortcut"
    (click_needle ("see [r] end\n\n[r]: " ^ report_rel) "r"
     = Some report);
  check "ref title"
    (click_needle
       ("see [the report][r] end\n\n[r]: " ^ report_rel
        ^ " \"the title\"")
       "the report"
     = Some report);
  check "ref dest next line"
    (click_needle ("see [x][r]\n\n[r]:\n  " ^ report_rel) "x"
     = Some report);
  check "ref angle dest"
    (click_needle ("see [x][r]\n\n[r]: <" ^ report_rel ^ "> 't'") "x"
     = Some report);
  check "ref duplicate first wins"
    (click_needle
       ("see [x][r]\n\n[r]: " ^ report_rel ^ "\n[r]: speech.mp4")
       "x"
     = Some report);
  check "ref label normalized"
    (click_needle
       ("see [x][The  Report]\n\n[the report]: " ^ report_rel)
       "x"
     = Some report);
  check "ref undefined full none"
    (click_needle "see [x][nope] end" "x" = None);
  check "ref undefined shortcut none"
    (click_needle "see [nope] end" "nope" = None);
  check "ref undefined rendering unchanged"
    (Tui_message.markdown_lines ~color:false ~width:80
       ~file_link:resolver "see [nope] end"
     = [ "see nope end" ]);
  check "ref https none"
    (click_needle
       "see [web][w] end\n\n[w]: https://example.com/a.md" "web"
     = None);
  check "ref missing file none"
    (click_needle "see [x][r]\n\n[r]: gone.md" "x" = None);
  check "ref definition in fence ignored"
    (click_needle
       ("see [x][r]\n\n```\n[r]: " ^ report_rel ^ "\n```")
       "x"
     = None);
  (* sensitive destination: exactly the inline-link gating --
     it paints and resolves, the preview refuses on open *)
  check "ref sensitive parity with inline"
    (click_needle "see [cfg][e]\n\n[e]: .env" "cfg"
     = click_needle "see [cfg](.env) end" "cfg");
  check "ref sensitive resolves to refusal"
    (match click_needle "see [cfg][e]\n\n[e]: .env" "cfg" with
     | Some path -> (
         match File_preview.load path with
         | File_preview.Refused _ -> true
         | _ -> false)
     | None -> false);
  check "ref image"
    (click_needle "see ![alt][r]\n\n[r]: speech.mp4" "alt"
     = Some mp4);
  check "ref in heading"
    (click_needle ("# see [r]\n\n[r]: " ^ report_rel) "r"
     = Some report);
  check "ref in list"
    (click_needle ("- see [r]\n\n[r]: " ^ report_rel) "r"
     = Some report);
  check "ref in quote"
    (click_needle ("> see [r]\n\n[r]: " ^ report_rel) "r"
     = Some report);
  check "ref definition line itself not a link"
    (click_needle ("[r]: " ^ report_rel) "REPORT.md" = None);
  (* a definition arriving later re-renders the usage *)
  check "ref cache before definition"
    (click_needle "see [x][late] end" "x" = None);
  check "ref cache after definition"
    (click_needle
       ("see [x][late] end\n\n[late]: " ^ report_rel)
       "x"
     = Some report);
  check "table inline link"
    (click_needle
       "| name | file |\n| --- | --- |\n| vid | [clip](speech.mp4) |"
       "clip"
     = Some mp4);
  check "table bare path"
    (click_needle
       "| name | file |\n| --- | --- |\n| clip | speech.mp4 |"
       "speech.mp4"
     = Some mp4);
  check "table reference link"
    (click_needle
       ("| name | file |\n| --- | --- |\n| rep | [the report][r] |\n\n[r]: "
        ^ report_rel)
       "the report"
     = Some report);
  check "table header bare path"
    (click_needle "| speech.mp4 | x |\n| --- | --- |\n| a | b |"
       "speech.mp4"
     = Some mp4);
  check "table code span path"
    (click_needle "| f |\n| --- |\n| `speech.mp4` |" "speech.mp4"
     = Some mp4);
  let plain_table =
    "| a | b | c |\n| :--- | :---: | ---: |\n| 1 | 22 | 333 |"
  in
  check "table alignment unchanged plain"
    (Tui_message.markdown_lines ~color:false ~width:60
       ~file_link:resolver plain_table
     = Tui_message.markdown_lines ~color:false ~width:60 plain_table);
  let link_table =
    "| name | file |\n| :--- | ---: |\n| clip | [clip](speech.mp4) |\n| rep | [the report][r] |\n\n[r]: "
    ^ report_rel
  in
  check "table alignment unchanged with links"
    (Tui_message.markdown_lines ~color:false ~width:60
       ~file_link:resolver link_table
     = Tui_message.markdown_lines ~color:false ~width:60 link_table);
  (* a wrapped link label inside a cell still resolves on its
     continuation row, and the neighbouring cell on the shared
     visual row does not resolve to this cell's file *)
  let wrapped_table =
    "| first cell here | second |\n| --- | --- |\n| [the very long report label][r] | plaincell |\n\n[r]: "
    ^ report_rel
  in
  check "table wrapped label resolves"
    (click_needle ~width:40 wrapped_table "long" = Some report);
  check "table neighbouring cell clean"
    (click_needle ~width:40 wrapped_table "plaincel" = None);
  (* --- TUI flow: click path -> panel -> scroll -> Esc back --- *)
  let long = Filename.concat dir "long.txt" in
  write_file long
    (String.concat "\n"
       (List.init 60 (fun i -> Printf.sprintf "line %d" i)));
  let session =
    Session.create
      ~location:{ Session.directory = dir; workspaceID = None }
      "ses_filepreview0000000000000aa"
  in
  Session.add_assistant session
    "Done. Report: ocb1/deliverables/x/REPORT.md clip speech.mp4      notes long.txt missing nope.md";
  let tui =
    Tui.create ~model:"test-model" ~provider:"test" ~directory:dir
      ~color_enabled:false session
  in
  let state = Tui_app.create ~width:100 ~height:30 tui in
  let screen state =
    Tui_app.render_lines ~color:false ~width:100 ~height:30 state
    |> String.concat "\n"
  in
  let find_cell lines label =
    let rec go y = function
      | [] -> failwith ("label not rendered: " ^ label)
      | line :: rest ->
          let n = String.length line and m = String.length label in
          let rec search i =
            if i + m > n then None
            else if String.sub line i m = label then
              Some (Tui.text_width (String.sub line 0 i), y)
            else search (i + 1)
          in
          (match search 0 with
           | Some cell -> cell
           | None -> go (y + 1) rest)
    in
    go 0 lines
  in
  let click state (x, y) =
    let state, _ =
      Tui_app.step_term_event state (`Mouse (`Press `Left, (x, y), []))
    in
    Tui_app.step_term_event state (`Mouse (`Release, (x, y), []))
  in
  let lines = Tui_app.render_lines ~color:false ~width:100 ~height:30 state in
  let cell = find_cell lines "REPORT.md" in
  let state, _ = click state cell in
  check "click opens panel" (contains (screen state) "# Title");
  check "panel shows path" (contains (screen state) "REPORT.md");
  let state, _ =
    Tui_app.step_term_event state (`Key (`Escape, []))
  in
  check "esc returns" (not (contains (screen state) "# Title"));
  check "transcript intact" (contains (screen state) "speech.mp4");
  (* mp4 click: info panel with external-open hint *)
  let lines = Tui_app.render_lines ~color:false ~width:100 ~height:30 state in
  let state, _ = click state (find_cell lines "speech.mp4") in
  check "mp4 info panel" (contains (screen state) "Video: press o");
  let state, _ = Tui_app.step_term_event state (`Key (`Escape, [])) in
  (* long text scrolls with j *)
  let lines = Tui_app.render_lines ~color:false ~width:100 ~height:30 state in
  let state, _ = click state (find_cell lines "long.txt") in
  check "long first line" (contains (screen state) "line 0");
  let state =
    List.fold_left
      (fun state _ ->
        fst
          (Tui_app.step_term_event state
             (`Key (`ASCII 'j', []))))
      state
      (List.init 30 (fun i -> i))
  in
  check "scrolled" (contains (screen state) "line 30");
  let state, _ = Tui_app.step_term_event state (`Key (`Escape, [])) in
  (* keyboard: /files list, Enter opens newest (long.txt) *)
  let state, _ = Tui_app.dispatch_slash state "files" in
  check "files list" (contains (screen state) "Recent files");
  check "list has mp4" (contains (screen state) "speech.mp4");
  let state, _ = Tui_app.step_term_event state (`Key (`ASCII 'M', [ `Ctrl ])) in
  check "enter opens newest" (contains (screen state) "line 0");
  let state, _ = Tui_app.step_term_event state (`Key (`Escape, [])) in
  (* leader+z opens the same list *)
  let state, _ =
    Tui_app.step_term_event state
      (`Key (`ASCII 'X', [ `Ctrl ]))
  in
  let state, _ =
    Tui_app.step_term_event state
      (`Key (`ASCII 'z', []))
  in
  check "leader+z list" (contains (screen state) "Recent files");
  let _state, _ = Tui_app.step_term_event state (`Key (`Escape, [])) in
  print_endline "file_preview ok"
