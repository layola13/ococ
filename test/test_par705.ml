(* par705: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only via git show v2.6.6:<path>, never
   compiled or run, reference tree untouched).

   Gap fixed: diff-viewer.tsx DiffViewer seeds its mode from
   props.initialMode ?? memory.source ?? config.data.diffs?.source
   ?? "branch" (line 106), falling back to "branch" when the
   pick is not among the offered sources (turn only with a
   session, line 107); onSwitchSource remembers the pick in
   memory.source, so reopening keeps it over the config seed
   (diff-viewer.test.tsx "reopening remembers the last source
   choice instead of the initial %s setting").  ococ accepted
   diffs.source in the config schema (tui_effects.ml) but
   screens_of_env always started at "branch" with branch files
   (tui_data.ml), and refresh_data replaced a switched source
   with the fresh snapshot's.  Now the config seed is wired
   (turn loads the session turn diff) and a switched source
   survives refresh. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par705: " ^ name)

module F = Tui_feature

let () =
  (* --- initial source precedence (diff-viewer.tsx:106-107) --- *)
  let init = F.diff_initial_source in
  check "explicit beats memory and config"
    (init ~explicit:"committed" ~memory:"working" ~config:"turn"
       ~has_session:true ()
     = "committed");
  check "memory beats config"
    (init ~memory:"working" ~config:"committed" ~has_session:true ()
     = "working");
  check "config seeds"
    (init ~config:"working" ~has_session:false () = "working");
  check "default branch" (init ~has_session:true () = "branch");
  check "turn needs session"
    (init ~config:"turn" ~has_session:false () = "branch");
  check "turn with session"
    (init ~config:"turn" ~has_session:true () = "turn");
  (* an out-of-sources pick falls to branch, not to the next
     preference *)
  check "explicit turn without session no fallthrough"
    (init ~explicit:"turn" ~memory:"working" ~config:"committed"
       ~has_session:false ()
     = "branch");
  check "unknown config branch"
    (init ~config:"auto" ~has_session:true () = "branch")

let write path text =
  let oc = open_out path in
  output_string oc text;
  close_out oc

let screens_with_config label config_text ~current_session_id =
  let tmp =
    Filename.concat (Filename.get_temp_dir_name ())
      ("par705-" ^ label ^ "-" ^ string_of_int (Unix.getpid ()))
  in
  Tui_effects.mkdir_p tmp;
  write (Filename.concat tmp "cli.json") config_text;
  let paths : Platform.Paths.t =
    {
      home = tmp;
      data = tmp;
      cache = tmp;
      config = tmp;
      state = tmp;
      tmp;
      bin = tmp;
      log = tmp;
      repos = tmp;
      db = Filename.concat tmp "opencode.db";
    }
  in
  let store = Session_store.create_store () in
  let session =
    match Session_store.create store ~title:"Par705" () with
    | Ok session -> session
    | Error _ -> failwith "create session"
  in
  let env : Tui_data.env =
    {
      paths;
      directory = tmp;
      version = "2.6.6";
      channel = "latest";
      store;
      deep = None;
      current_session_id =
        (if current_session_id then Some session.id else None);
      server_urls = [];
      signed_in = false;
      fetch_limits = (fun () -> None);
      project_info = None;
      fetch_update = (fun _ -> Ok {|{"version":"2.6.6"}|});
      model_name = None;
      tokens = None;
      cost = 0.;
    }
  in
  Tui_data.screens_of_env env

let () =
  (* --- config diffs.source seeds screens (diff-viewer.tsx:106;
     original test: source "working" opens on Uncommitted) --- *)
  let screens =
    screens_with_config "working" {|{"diffs":{"source":"working"}}|}
      ~current_session_id:false
  in
  check "screens config working" (screens.diff_source = "working");
  let screens =
    screens_with_config "turn-session" {|{"diffs":{"source":"turn"}}|}
      ~current_session_id:true
  in
  check "screens config turn with session"
    (screens.diff_source = "turn");
  let screens =
    screens_with_config "turn-home" {|{"diffs":{"source":"turn"}}|}
      ~current_session_id:false
  in
  check "screens config turn without session branch"
    (screens.diff_source = "branch");
  let screens =
    screens_with_config "none" {|{}|} ~current_session_id:true
  in
  check "screens no config branch" (screens.diff_source = "branch")

let diff_file file : F.diff_file =
  { file; patch = ""; additions = 0; deletions = 0; status = "modified" }

let () =
  (* --- remembered switch survives refresh (memory.source over
     the config seed); a same-source fresh load still lands --- *)
  let dir = Filename.get_temp_dir_name () in
  let data =
    {
      Tui_wiring.empty_data with
      screens =
        {
          Tui_screens.default_data with
          diff_source = "working";
          diff_source_detail = Some "vs HEAD";
          diff_files = [ diff_file "mine.txt" ];
        };
    }
  in
  let state =
    Tui_wiring.create_state ~width:120 ~height:30 ~directory:dir ~data
      (Session.create_new ())
  in
  let fresh =
    {
      Tui_wiring.empty_data with
      screens =
        {
          Tui_screens.default_data with
          diff_source = "branch";
          diff_source_detail = Some "vs main";
          diff_files = [ diff_file "fresh.txt" ];
        };
    }
  in
  let state = Tui_wiring.refresh_data state fresh in
  check "refresh keeps switched source"
    (state.screens.diff_source = "working"
    && state.screens.diff_source_detail = Some "vs HEAD"
    && List.map (fun (f : F.diff_file) -> f.file) state.screens.diff_files
       = [ "mine.txt" ]);
  let fresh_same =
    {
      Tui_wiring.empty_data with
      screens =
        {
          Tui_screens.default_data with
          diff_source = "working";
          diff_source_detail = Some "vs HEAD";
          diff_files = [ diff_file "landed.txt" ];
        };
    }
  in
  let state = Tui_wiring.refresh_data state fresh_same in
  check "refresh same source lands"
    (List.map (fun (f : F.diff_file) -> f.file) state.screens.diff_files
     = [ "landed.txt" ])

let () = print_endline "par705 ok"
