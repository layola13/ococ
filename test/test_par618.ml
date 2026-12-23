(* par618: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run: routes/home.tsx,
   feature-plugins/{home/footer,prompt/{footer,goal,btw}}.tsx,
   component/prompt/{index,autocomplete,metadata,move,
   draft-stash,local-attachment}.tsx/ts, component/dialog-stash.tsx,
   prompt/{attachment,codec,content,directory-completion,
   directory-recents,display,frecency,history,mention,parse,part,
   reference-completion,restore,stash,traits}.ts/tsx,
   routes/session/composer/{index,tabs,subagents-tab,shell-tab,
   scripts-tab,terminals-tab}.tsx/ts).

   Gap fixed: listReferenceEntries splits the typed subdir on
   the server path flavor's separators
   (prompt/reference-completion.ts: serverPathFlavor of the
   reference root, rawSegments split on /[\\/]/ for win32, an
   absolute rawSubdir lists nothing). The replica split only on
   "/", so under a Windows reference root "@docs/src\sub/"
   listed nothing instead of walking src/sub, and a rooted
   "@docs/\src/" would have matched src once the backslash
   split landed without the isAbsolute gate. A POSIX root
   keeps the backslash as a filename character, and the leaf
   (after the last "/") is never split in either flavor. The
   editor-context subsystem and the composer draft media strip
   remain the known gaps recorded earlier, not new findings. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par618: " ^ name)

let opt ?(is_directory = false) ?server_path ~kind ~display value =
  Tui_input.completion_option ~is_directory ?server_path ~kind ~display
    value

let values text candidates =
  let state =
    Tui_input.refresh_autocomplete (Tui_input.of_text text) candidates
  in
  match state.autocomplete with
  | Some ac ->
      List.map
        (fun (o : Tui_input.completion_option) -> o.value)
        ac.options
  | None -> []

let nested_files =
  [
    opt ~kind:Tui_input.OReference ~display:"docs/src/a.txt"
      "docs/src/a.txt";
    opt ~kind:Tui_input.OReference ~is_directory:true
      ~display:"docs/src/sub/" "docs/src/sub/";
    opt ~kind:Tui_input.OReference ~display:"docs/src/sub/b.txt"
      "docs/src/sub/b.txt";
    opt ~kind:Tui_input.OReference ~display:"docs/src/sub/c.txt"
      "docs/src/sub/c.txt";
  ]

let candidates_for root =
  {
    Tui_input.no_candidates with
    references =
      [
        opt ~kind:Tui_input.OReference ~is_directory:true
          ~server_path:root ~display:"@docs" "docs";
      ];
    files = nested_files;
  }

(* --- win32 flavor: backslash separators walk like slashes --- *)

let () =
  let win = candidates_for "C:\\refs\\docs" in
  check "win backslash subdir walks"
    (values "@docs/src\\sub/" win
     = [ "docs/src/sub/b.txt"; "docs/src/sub/c.txt" ]);
  check "win mixed separators walk"
    (values "@docs/src\\sub/b" win = [ "docs/src/sub/b.txt" ]);
  check "win dot segment skipped"
    (values "@docs/src\\.\\sub/b" win = [ "docs/src/sub/b.txt" ]);
  check "win empty segment skipped"
    (values "@docs/src\\\\sub/" win
     = [ "docs/src/sub/b.txt"; "docs/src/sub/c.txt" ]);
  check "win slash subdir still walks"
    (values "@docs/src/sub/" win
     = [ "docs/src/sub/b.txt"; "docs/src/sub/c.txt" ]);
  check "win line range rides the nested pick"
    (values "@docs/src\\sub/b#2-3" win
     = [ "docs/src/sub/b.txt#2-3" ]);
  check "exact alias keeps no line range"
    (values "@docs#2" win = [ "docs" ]);
  let unc = candidates_for "\\\\server\\share\\docs" in
  check "unc backslash root is win flavor"
    (values "@docs/src\\sub/b" unc = [ "docs/src/sub/b.txt" ]);
  let unc_slash = candidates_for "//server/share/docs" in
  check "unc slash root is win flavor"
    (values "@docs/src\\sub/b" unc_slash = [ "docs/src/sub/b.txt" ])

(* --- win32 flavor: dotdot and absolute subdirs list nothing --- *)

let () =
  let win = candidates_for "C:\\refs\\docs" in
  check "win backslash dotdot lists nothing"
    (values "@docs/src\\..\\sub/" win = []);
  check "win rooted subdir lists nothing"
    (values "@docs/\\src/" win = []);
  check "win drive subdir lists nothing"
    (values "@docs/C:\\src/" win = []);
  check "win unc subdir lists nothing"
    (values "@docs/\\\\server\\src/" win = []);
  (* the leaf after the last slash is a substring query, never
     split: "src\sub" as a leaf matches no direct entry name *)
  check "win leaf is not split" (values "@docs/src\\sub" win = [])

(* --- posix flavor: a backslash is a filename character --- *)

let () =
  let literal_files =
    [
      opt ~kind:Tui_input.OReference ~display:"docs/src\\sub/b.txt"
        "docs/src\\sub/b.txt";
      opt ~kind:Tui_input.OReference ~display:"docs/src/sub/b.txt"
        "docs/src/sub/b.txt";
    ]
  in
  let posix root =
    {
      Tui_input.no_candidates with
      references =
        [
          opt ~kind:Tui_input.OReference ~is_directory:true
            ~server_path:root ~display:"@docs" "docs";
        ];
      files = literal_files;
    }
  in
  check "posix backslash directory matches literally"
    (values "@docs/src\\sub/" (posix "/refs/docs")
     = [ "docs/src\\sub/b.txt" ]);
  check "posix slash subdir matches only the slash directory"
    (values "@docs/src/sub/" (posix "/refs/docs")
     = [ "docs/src/sub/b.txt" ]);
  (* serverPathFlavor needs a slash after the drive colon, and
     a third slash defeats the //host form: both stay posix *)
  check "drive-relative root stays posix flavor"
    (values "@docs/src\\sub/" (posix "C:docs")
     = [ "docs/src\\sub/b.txt" ]);
  check "triple-slash root stays posix flavor"
    (values "@docs/src\\sub/" (posix "///docs")
     = [ "docs/src\\sub/b.txt" ])
