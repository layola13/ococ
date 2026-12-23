(* par665: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   context/session-tabs-model.ts cycleSessionTab,
   feature-plugins/sidebar/{context,limit,mcp,todo}.tsx builtin
   order, feature-plugins/system/diff-viewer-file-tree-utils.ts
   buildFileTree/flattenFileTree, mini/footer.prompt.tsx files
   memo display suffixes, routes/session/form.tsx
   acknowledgeExternal, util/form.ts formSelected).

   No provable gap found in this pass (the TS/Rust divergences
   in formUnsupported order, placeholder emptiness and
   fileTreeRowStatus reviewed-first are already settled on the
   cli-rs side in tree); these probes pin the edges above,
   which no earlier par test names directly. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par665: " ^ name)

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  go 0

let () =
  (* --- cycleSessionTab: the candidate ring is a full turn,
     so a lone match on the active tab cycles back to itself,
     and a missing active enters at the first tab going
     forward and the last going backward --- *)
  let tab id = Tui_sidebar.make_tab ~title:id id in
  let tabs = [ tab "a"; tab "b"; tab "c" ] in
  let cyc ?matches active dir =
    Option.map
      (fun (t : Tui_sidebar.tab) -> t.session_id)
      (Tui_sidebar.cycle_tab ?matches tabs active dir)
  in
  check "cycle forward" (cyc "b" 1 = Some "c");
  check "cycle backward" (cyc "b" (-1) = Some "a");
  check "cycle wraps forward" (cyc "c" 1 = Some "a");
  check "cycle wraps backward" (cyc "a" (-1) = Some "c");
  check "cycle missing active forward" (cyc "gone" 1 = Some "a");
  check "cycle missing active backward" (cyc "gone" (-1) = Some "c");
  check "cycle lone match is the active tab"
    (cyc ~matches:(fun t -> t.session_id = "a") "a" 1 = Some "a");
  check "cycle no match" (cyc ~matches:(fun _ -> false) "a" 1 = None);
  check "cycle empty"
    (Tui_sidebar.cycle_tab [] "a" 1 = None);
  (* duplicate ids: findIndex anchors on the first, so the
     matching twin later in the ring is the one reached *)
  let dup =
    [
      Tui_sidebar.make_tab ~title:"first" "a";
      tab "b";
      Tui_sidebar.make_tab ~title:"twin" "a";
    ]
  in
  check "cycle duplicate reaches the twin"
    (match
       Tui_sidebar.cycle_tab
         ~matches:(fun t -> t.session_id = "a")
         dup "a" 1
     with
     | Some t -> t.title = Some "twin"
     | None -> false);

  (* --- builtin sidebar sections: registration order Context,
     Limit, MCP, Todo; a disabled plugin id drops only its
     section, an unknown id disables nothing --- *)
  let sidebar =
    Tui_sidebar.create_sidebar ~color_enabled:false ~tokens:100
      ~limit_left:5.
      ~mcp:[ { Tui_sidebar.name = "srv"; status = Tui_sidebar.Connected } ]
      ~todos:
        [ { Tui_sidebar.content = "ship"; status = Tui_sidebar.Pending } ]
      ~disabled_sections:
        [ "opencode.sidebar.limit"; "opencode.sidebar.mcp" ]
      ()
  in
  check "unknown section id stays enabled"
    (Tui_sidebar.section_enabled sidebar "opencode.sidebar.nope");
  check "disabled section id off"
    (not (Tui_sidebar.section_enabled sidebar "opencode.sidebar.mcp"));
  let sections =
    Tui_sidebar.builtin_sections ~color:false ~width:42 sidebar
  in
  check "two sections survive" (List.length sections = 2);
  check "context first"
    (contains (String.concat "\n" (List.nth sections 0)) "Context");
  check "todo last"
    (contains (String.concat "\n" (List.nth sections 1)) "Todo");

  (* --- buildFileTree: empty segments vanish (leading,
     doubled and trailing slashes), a shared directory is one
     node, and same-name files keep input order by node id --- *)
  let file name : Tui_feature.diff_file =
    { file = name; patch = ""; additions = 0; deletions = 0; status = "modified" }
  in
  let tree =
    Tui_feature.build_file_tree
      [ file "//a//b.txt"; file "a/c.txt"; file "a/b.txt"; file ""; file "/" ]
  in
  let rows = Tui_feature.flatten_file_tree tree in
  check "tree row names"
    (List.map (fun (r : Tui_feature.tree_row) -> r.row_name) rows
    = [ "a"; "b.txt"; "b.txt"; "c.txt" ]);
  check "tree duplicate order by id"
    (List.filter_map
       (fun (r : Tui_feature.tree_row) -> r.row_file_index)
       rows
    = [ 0; 2; 1 ]);
  let trailing =
    Tui_feature.flatten_file_tree
      (Tui_feature.build_file_tree [ file "x/y/" ])
  in
  check "trailing slash is a file row"
    (List.map (fun (r : Tui_feature.tree_row) -> r.row_name) trailing
    = [ "x"; "y" ]);

  (* --- mini files memo: the display is the first @path suffix
     that fits, else the shortest suffix even when it does not
     fit; a directory keeps its trailing slash in every
     suffix and in the width test --- *)
  let display ~width path =
    match
      Mini_service.mention_options ~width ~query:"" ~agents:[]
        ~files:[ path ] ~references:[]
    with
    | [ option ] -> Mini_service.completion_display option
    | _ -> "?"
  in
  check "file display shortest fitting suffix"
    (display ~width:12 "src/components/Button.tsx" = "@Button.tsx");
  check "file display wider keeps more"
    (display ~width:22 "src/components/Button.tsx"
    = "@components/Button.tsx");
  check "file display no fit keeps shortest"
    (display ~width:5 "src/components/Button.tsx" = "@Button.tsx");
  check "directory display keeps trailing slash"
    (display ~width:12 "src/components/" = "@components/");
  check "directory display slash counts toward width"
    (display ~width:11 "src/components/" = "@components/");

  (* --- acknowledgeExternal: unready opens the link and stays,
     ready answers true and advances, an already-acknowledged
     field just advances even when not ready --- *)
  let ext =
    Form_present.make_field ~key:"ext" ~url:"https://example.com" "external"
  in
  let name = Form_present.make_field ~key:"name" "string" in
  let view = Form_present.create_view ~title:"Ask" ~fields:[ ext; name ] in
  let opened, _ = Form_present.acknowledge_external view ext in
  check "ack unready opens"
    (opened.effect = Some (`Open_external "https://example.com")
    && opened.tab = 0
    && Form_present.answer_of opened "ext" = None);
  let ready = { view with external_ready = [ "ext" ] } in
  let acked, _ = Form_present.acknowledge_external ready ext in
  check "ack ready answers and advances"
    (Form_present.answer_of acked "ext" = Some (Json.Bool true)
    && acked.tab = 1);
  let done_view =
    { view with answers = [ ("ext", Json.Bool true) ] }
  in
  let again, _ = Form_present.acknowledge_external done_view ext in
  check "ack again only advances"
    (again.tab = 1 && again.effect = None);

  (* --- formSelected: an unmatched custom string lands on the
     custom row past the options; any other unmatched value
     (a number on a string field, an array) selects row 0 --- *)
  let option value : Mini_service.form_option =
    { value; label = value; description = None }
  in
  let choice =
    Mini_service.form_field ~key:"pick" ~custom:true
      ~options:[ option "a"; option "b" ]
      Mini_service.F_string
  in
  let selected field value =
    Mini_service.form_selected (Some field) value
  in
  check "selected configured row"
    (selected choice (Some (Mini_service.Str "b")) = 1);
  check "selected custom row"
    (selected choice (Some (Mini_service.Str "zzz")) = 2);
  check "selected number falls to first row"
    (selected choice (Some (Mini_service.Num 1.)) = 0);
  check "selected array falls to first row"
    (selected choice (Some (Mini_service.Str_list [ "b" ])) = 0);
  let boolean = Mini_service.form_field ~key:"ok" Mini_service.F_boolean in
  check "selected boolean no row"
    (selected boolean (Some (Mini_service.Bool false)) = 1);
  check "selected no value first row" (selected choice None = 0);
  print_endline "par665 ok"
