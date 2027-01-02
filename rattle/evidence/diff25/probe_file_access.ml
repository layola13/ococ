(* Probe for file_access oracle semantics (slice 25).
   Oracle copied verbatim to file_access.ml in this dir.
   Prints labeled values; %S quoting exposes control bytes. *)
open File_access

let ps label s = Printf.printf "%s %S\n" label s
let pb label b = Printf.printf "%s %b\n" label b
let plist label xs =
  Printf.printf "%s [%s]\n" label
    (String.concat "; " (List.map (Printf.sprintf "%S") xs))

let kind_s = function File -> "file" | Directory -> "dir"
let opt_s f = function None -> "none" | Some x -> "some:" ^ f x

let show_ext label (e : external_directory) =
  Printf.printf "%s action=%S directory=%S resource=%S save=%s\n" label
    e.action e.directory e.resource (opt_s (fun s -> s) e.save)

let show_target label (t : target) =
  Printf.printf "%s absolute=%S resource=%S env=%S machine=%s\n" label
    t.absolute t.resource t.environment_id
    (opt_s (fun s -> s) t.machine);
  match t.external_directory with
  | None -> Printf.printf "%s.external none\n" label
  | Some e -> show_ext (label ^ ".external") e

let log = ref []
let log_add s = log := !log @ [ s ]
let log_flush label =
  List.iter (fun s -> Printf.printf "%s.log %S\n" label s) !log;
  log := []

let () =
  (* ---- split / normalize_absolute / is_absolute ---- *)
  List.iter
    (fun s -> plist ("split " ^ Printf.sprintf "%S" s) (split s))
    [ ""; "/"; "a//b/"; "."; ".."; "/a/./b"; "a\\b"; "//" ];
  List.iter
    (fun s -> ps ("normalize " ^ Printf.sprintf "%S" s) (normalize_absolute s))
    [
      ""; "/"; "a/b"; "//a///b//"; "/a/./b/../c"; "/../.."; "/a/../../b";
      "."; ".."; "/.../..a/a.."; "/a\\b/c"; "/a/b/"; "a/./../b";
      "/a//../b"; "/\000x/y"; "/a/b/../../../.."; "./a"; "../a";
    ];
  List.iter
    (fun s -> pb ("is_abs " ^ Printf.sprintf "%S" s) (is_absolute s))
    [ ""; "/"; "a"; "//"; "\\a"; "~/a" ];
  (* ---- resolve_lexical / dirname / join ---- *)
  List.iter
    (fun (d, i) ->
      ps
        (Printf.sprintf "lexical %S %S" d i)
        (resolve_lexical d i))
    [
      ("/a/b", "c"); ("/a/b", "/c"); ("a/b", "c"); ("", "c"); ("/a/b", "");
      ("/a/b", "."); ("/a/b", ".."); ("/a/b", "../.."); ("/", "a");
      ("/a/", "b"); ("a", "/b"); ("/a", "//b//c"); ("/a", "b\\c");
    ];
  List.iter
    (fun s -> ps ("dirname " ^ Printf.sprintf "%S" s) (dirname s))
    [ ""; "a"; "a/b"; "/"; "/a"; "/a/"; "/a/b"; "/a/b/../c"; "//a//b//"; "." ];
  List.iter
    (fun (d, n) -> ps (Printf.sprintf "join %S %S" d n) (join d n))
    [
      ("/a", "b"); ("/a", ""); ("", "b"); ("/a", "/b"); ("/a", "..");
      ("/a/b", "../c"); ("/", "*"); ("/a", "*"); ("", "*"); ("/a", ".git");
      ("/a/", "b"); ("a", "b");
    ];
  (* ---- relative / contains ---- *)
  List.iter
    (fun (a, b) ->
      ps (Printf.sprintf "relative %S %S" a b) (relative a b))
    [
      ("/a/b", "/a/b"); ("/a/b", "/a/b/c"); ("/a/b/c", "/a"); ("/a/b", "/c/d");
      ("/", "/a"); ("/a", "/"); ("/", "/"); ("/a/bc", "/a/b");
      ("a/b", "/a/c"); ("", "/a"); ("/a", ""); ("/A/b", "/a/b");
      ("/a/..foo", "/a/..foo/bar");
    ];
  List.iter
    (fun (a, b) ->
      pb (Printf.sprintf "contains %S %S" a b) (contains a b))
    [
      ("/a/b", "/a/b"); ("/a/b", "/a/b/c"); ("/a/b", "/a/bc"); ("/a", "/a/..");
      ("/", "/a"); ("/", "/"); ("/a", "/"); ("/a", "/a/..foo");
      ("/a", "/a/..."); ("/a", "/a/..x/y"); ("/a/b", "/a"); ("/A", "/a/b");
      ("", "/a"); ("/a", ""); ("/a", "/a/."); ("/a", "/a/b/../c");
    ];
  (* ---- windows_path ---- *)
  List.iter
    (fun s -> ps ("win32 " ^ Printf.sprintf "%S" s) (windows_path ~win32:true s))
    [
      "/cygdrive/c/foo"; "/cygdrive/c"; "/cygdrive/C:/foo";
      "/cygdrive/c:\\foo"; "/cygdrive/cc/foo"; "/cygdrive/1/foo";
      "/cygdrive/"; "/cygdrive"; "/cygdrive/c:"; "/cygdrive/c:x";
      "/cygdrive/c//x"; "/mnt/d/x"; "/mnt/dd/x"; "/mnt/"; "/mnt/d";
      "/c/x"; "/c"; "/C:/x"; "/c:"; "/c:\\x"; "/cc/x"; "/1/x"; "/";
      "/ab"; "c:/x"; "cygdrive/c/x"; "/CYGDRIVE/c/x"; "/Mnt/c/x";
      "/cygdrive/c/foo/bar"; ""; "~"; "~/x"; "/z"; "/Z:/";
    ];
  List.iter
    (fun s -> ps ("nowin " ^ Printf.sprintf "%S" s) (windows_path s))
    [ "/cygdrive/c/foo"; "/c/x"; "C:\\x" ];
  pb "win_default_is_false"
    (windows_path "/c/x" = windows_path ~win32:false "/c/x");
  (* ---- resolve_path ---- *)
  let rp ?(win32 = false) ~home dir input =
    ps
      (Printf.sprintf "resolve_path win=%b home=%S dir=%S in=%S" win32 home
         dir input)
      (resolve_path ~win32 ~home dir input)
  in
  rp ~home:"/home/u" "/work" "~";
  rp ~home:"/home/u" "/work" "~/x";
  rp ~home:"/home/u" "/work" "~/";
  rp ~home:"/home/u" "/work" "~/../x";
  rp ~home:"/home/u" "/work" "~/a/../../b";
  rp ~home:"relhome" "/work" "~";
  rp ~home:"relhome" "/work" "~/x";
  rp ~home:"" "/work" "~";
  rp ~home:"" "/work" "~/x";
  rp ~home:"~" "/work" "~";
  rp ~home:"/home/u" "/work" "~user/x";
  rp ~home:"/home/u" "/work" "~~";
  rp ~home:"/home/u" "/work" "~\\x";
  rp ~win32:true ~home:"/home/u" "/work" "~\\x";
  rp ~win32:true ~home:"/home/u" "/work" "~\\";
  rp ~win32:true ~home:"/home/u" "/work" "/cygdrive/c/foo";
  rp ~win32:true ~home:"/home/u" "/work" "/c/foo";
  rp ~home:"/home/u" "/work" "/cygdrive/c/foo";
  rp ~home:"/home/u" "/work" "";
  rp ~home:"/home/u" "/work" "/";
  rp ~home:"/home/u/" "/work" "~/x";
  rp ~home:"/home/u" "reldir" "x";
  rp ~home:"C:/Users/u" "/work" "~";
  rp ~win32:true ~home:"C:/Users/u" "/work" "~/x";
  (* ---- external_directory_request ---- *)
  let ext ?(action = "external_directory") ?save resource : external_directory =
    { action; directory = "/d-" ^ resource; resource; save }
  in
  let tgt ?extd () : target =
    {
      absolute = "/a";
      resource = "/a";
      external_directory = extd;
      environment_id = "env";
      machine = None;
    }
  in
  let show_req label targets =
    match external_directory_request targets with
    | None -> Printf.printf "%s none\n" label
    | Some (action, resources, save) ->
        Printf.printf "%s action=%S resources=[%s] save=%s\n" label action
          (String.concat "; " (List.map (Printf.sprintf "%S") resources))
          (match save with
           | None -> "none"
           | Some xs ->
               "some:[" ^ String.concat "; " (List.map (Printf.sprintf "%S") xs)
               ^ "]")
  in
  show_req "req.empty" [];
  show_req "req.noext" [ tgt (); tgt () ];
  show_req "req.one_save" [ tgt ~extd:(ext ~save:"/s/*" "/r/*") () ];
  show_req "req.one_nosave" [ tgt ~extd:(ext "/r") () ];
  show_req "req.dup_resource_first_wins"
    [
      tgt ~extd:(ext ~save:"/first/*" "/r/*") ();
      tgt ~extd:(ext "/r/*") ();
    ];
  show_req "req.dup_nosave_first"
    [
      tgt ~extd:(ext "/r/*") ();
      tgt ~extd:(ext ~save:"/second/*" "/r/*") ();
    ];
  show_req "req.mixed_save"
    [
      tgt ~extd:(ext ~save:"/a/*" "/a/*") ();
      tgt ~extd:(ext "/b") ();
      tgt ~extd:(ext ~save:"/c/*" "/c/*") ();
    ];
  show_req "req.all_save_order"
    [
      tgt ~extd:(ext ~save:"/b/*" "/b/*") ();
      tgt ();
      tgt ~extd:(ext ~save:"/a/*" "/a/*") ();
    ];
  show_req "req.bogus_action" [ tgt ~extd:(ext ~action:"bogus" ~save:"/s" "/r") () ];
  show_req "req.empty_save_string" [ tgt ~extd:(ext ~save:"" "/r") () ];
  (* ---- key / always / parent ---- *)
  ps "key.basic" (key ~environment_id:"env1" "/a/b");
  ps "key.empty_env" (key ~environment_id:"" "/a");
  ps "key.colon_env" (key ~environment_id:"a:b" "/x");
  ps "key.utf8_env" (key ~environment_id:"\xc3\xa9\xe2\x82\xac" "/x");
  ps "key.empty_abs" (key ~environment_id:"e" "");
  let base_tgt : target =
    {
      absolute = "/a/b/c";
      resource = "r";
      external_directory = None;
      environment_id = "env9";
      machine = None;
    }
  in
  ps "always.none" (always base_tgt);
  ps "always.machine" (always { base_tgt with machine = Some "m1" });
  ps "always.empty_machine" (always { base_tgt with machine = Some "" });
  let show_parent label t =
    let d, e = parent t in
    Printf.printf "%s dir=%S env=%S\n" label d e
  in
  show_parent "parent.basic" base_tgt;
  show_parent "parent.root" { base_tgt with absolute = "/" };
  show_parent "parent.relative" { base_tgt with absolute = "a/b" };
  show_parent "parent.empty" { base_tgt with absolute = "" };
  show_parent "parent.unnorm" { base_tgt with absolute = "/a/../b/c/" };
  (* ---- project_root ---- *)
  let markers = ref [] in
  let exists_logged p =
    log_add ("exists " ^ p);
    List.mem p !markers
  in
  let pr label dir ms =
    markers := ms;
    log := [];
    let r = project_root ~exists:exists_logged dir in
    Printf.printf "%s %s\n" label (opt_s (fun s -> s) r);
    log_flush label
  in
  pr "pr.git_at_self" "/a/b/c" [ "/a/b/c/.git" ];
  pr "pr.hg_ancestor" "/a/b/c" [ "/a/.hg" ];
  pr "pr.both_git_first" "/a/b" [ "/a/b/.git"; "/a/b/.hg" ];
  pr "pr.none_to_root" "/a/b" [];
  pr "pr.root_marker" "/a" [ "/.git" ];
  pr "pr.root_dir" "/" [ "/.hg" ];
  pr "pr.root_none" "/" [];
  pr "pr.unnorm_dir" "/a/x/../b/" [ "/a/b/.git" ];
  pr "pr.relative_dir" "a/b" [ "/a/.git" ];
  pr "pr.empty_dir" "" [ "/.git" ];
  pr "pr.nearest_wins" "/a/b/c" [ "/a/.git"; "/a/b/.git" ];
  (try
     let _ =
       project_root
         ~exists:(fun p ->
           log_add ("exists " ^ p);
           if p = "/a/.git" then failwith "boom-exists" else false)
         "/a/b"
     in
     ps "pr.raise" "no-raise"
   with Failure m -> ps "pr.raise" ("failure:" ^ m));
  log_flush "pr.raise";
  (* ---- external_boundary ---- *)
  let mk_ctx ?(ready = true) ?(type_result = None) ?(markers' = [])
      ?(raise_type = None) ?(raise_exists = None) () : context =
    {
      directory = "/work";
      project_directory = "/work";
      home = "/home/u";
      environment_id = "env1";
      type_following =
        (fun p ->
          log_add ("type " ^ p);
          (match raise_type with Some m -> failwith m | None -> ());
          type_result);
      exists =
        (fun p ->
          log_add ("exists " ^ p);
          (match raise_exists with Some m -> failwith m | None -> ());
          List.mem p markers');
      ready;
    }
  in
  let eb label ctx ~absolute ~kind =
    log := [];
    (try
       show_ext label (external_boundary ctx ~absolute ~kind)
     with Failure m -> ps label ("failure:" ^ m));
    log_flush label
  in
  eb "eb.kind_dir_ready" (mk_ctx ~markers':[ "/ext/.git" ] ())
    ~absolute:"/ext/dir" ~kind:(Some Directory);
  eb "eb.kind_file_ready_root"
    (mk_ctx ~markers':[ "/.git" ] ()) ~absolute:"/ext/file.txt"
    ~kind:(Some File);
  eb "eb.kind_file_no_root" (mk_ctx ()) ~absolute:"/ext/file.txt"
    ~kind:(Some File);
  eb "eb.kind_none_type_dir"
    (mk_ctx ~type_result:(Some Directory) ~markers':[ "/ext/.hg" ] ())
    ~absolute:"/ext/dir" ~kind:None;
  eb "eb.kind_none_type_file"
    (mk_ctx ~type_result:(Some File) ()) ~absolute:"/ext/file.txt" ~kind:None;
  eb "eb.kind_none_type_none_ready" (mk_ctx ()) ~absolute:"/ext/ghost"
    ~kind:None;
  eb "eb.cold_kind_none" (mk_ctx ~ready:false ()) ~absolute:"/ext/ghost"
    ~kind:None;
  eb "eb.cold_kind_file" (mk_ctx ~ready:false ()) ~absolute:"/ext/file.txt"
    ~kind:(Some File);
  eb "eb.cold_kind_dir" (mk_ctx ~ready:false ()) ~absolute:"/ext/dir"
    ~kind:(Some Directory);
  eb "eb.unnorm_dir_kind" (mk_ctx ()) ~absolute:"/a/../b" ~kind:(Some Directory);
  eb "eb.unnorm_file_kind" (mk_ctx ()) ~absolute:"/a/../b/c" ~kind:(Some File);
  eb "eb.unnorm_cold" (mk_ctx ~ready:false ()) ~absolute:"/a/../b" ~kind:None;
  eb "eb.root_file" (mk_ctx ()) ~absolute:"/" ~kind:(Some File);
  eb "eb.root_dir" (mk_ctx ()) ~absolute:"/" ~kind:(Some Directory);
  eb "eb.root_cold" (mk_ctx ~ready:false ()) ~absolute:"/" ~kind:None;
  eb "eb.empty_file" (mk_ctx ()) ~absolute:"" ~kind:(Some File);
  eb "eb.empty_dir" (mk_ctx ()) ~absolute:"" ~kind:(Some Directory);
  eb "eb.empty_cold" (mk_ctx ~ready:false ()) ~absolute:"" ~kind:None;
  eb "eb.raise_type"
    (mk_ctx ~raise_type:(Some "boom-type") ()) ~absolute:"/ext/x" ~kind:None;
  eb "eb.raise_type_not_called_kind_some"
    (mk_ctx ~raise_type:(Some "boom-type") ()) ~absolute:"/ext/x"
    ~kind:(Some File);
  eb "eb.raise_exists"
    (mk_ctx ~raise_exists:(Some "boom-exists") ()) ~absolute:"/ext/x"
    ~kind:(Some File);
  eb "eb.raise_exists_cold_not_called"
    (mk_ctx ~ready:false ~raise_exists:(Some "boom-exists") ())
    ~absolute:"/ext/x" ~kind:(Some File);
  (* ---- real_prefix on a real fixture ---- *)
  let base = "/tmp/fa-probe25" in
  ignore (Sys.command ("rm -rf " ^ base));
  ignore
    (Sys.command
       ("mkdir -p " ^ base ^ "/proj/sub " ^ base ^ "/outside/deep && touch "
       ^ base ^ "/proj/file.txt " ^ base ^ "/outside/out.txt"));
  Unix.symlink "../outside" (base ^ "/proj/link_out");
  Unix.symlink (base ^ "/proj") (base ^ "/out_link");
  Unix.symlink (base ^ "/nope-target") (base ^ "/proj/dangling");
  Unix.symlink "../gone/x" (base ^ "/proj/dangling_rel");
  Unix.symlink "loop2" (base ^ "/loop1");
  Unix.symlink "loop1" (base ^ "/loop2");
  Unix.symlink "selfloop" (base ^ "/selfloop");
  Unix.symlink "link_out" (base ^ "/proj/chain");
  Unix.symlink "file.txt" (base ^ "/proj/file_link");
  List.iter
    (fun p -> ps ("real_prefix " ^ p) (real_prefix p))
    [
      base ^ "/proj/file.txt";
      base ^ "/proj";
      base ^ "/proj/nope/deeper";
      base ^ "/proj/link_out";
      base ^ "/proj/link_out/deep";
      base ^ "/proj/link_out/nope/x";
      base ^ "/out_link/sub";
      base ^ "/proj/chain/deep";
      base ^ "/proj/file_link";
      base ^ "/proj/file_link/suffix";
      base ^ "/proj/dangling";
      base ^ "/proj/dangling/suffix";
      base ^ "/proj/dangling_rel";
      base ^ "/proj/dangling_rel/suffix";
      base ^ "/loop1";
      base ^ "/loop1/suffix";
      base ^ "/selfloop";
      "/";
      "/tmp";
      "";
      "a/b";
      base ^ "/proj/link_out/../file.txt";
      base ^ "/proj/./sub/../file.txt";
      "/fa-nonexistent-xyz/a/b";
      base ^ "/proj/" ^ String.make 300 'x';
    ];
  ps "real_prefix_depth_39_loop" (real_prefix_depth 39 (base ^ "/loop1"));
  ps "real_prefix_depth_40_loop" (real_prefix_depth 40 (base ^ "/loop1"));
  ps "real_prefix_depth_41_loop" (real_prefix_depth 41 (base ^ "/loop1"));
  ps "real_prefix_depth_100_dangling"
    (real_prefix_depth 100 (base ^ "/proj/dangling"));
  (try
     ps "real_prefix.nul" (real_prefix "/tmp/a\000b")
   with
   | Failure m -> ps "real_prefix.nul" ("failure:" ^ m)
   | Invalid_argument m -> ps "real_prefix.nul" ("invalid:" ^ m)
   | Unix.Unix_error (e, f, a) ->
       ps "real_prefix.nul"
         ("unix:" ^ Unix.error_message e ^ ":" ^ f ^ ":" ^ a));
  (* ---- resolve ---- *)
  let resolve_ctx ?(ready = true) ?(type_result = None) ?(markers' = [])
      ?(raise_type = None) ?(raise_exists = None)
      ?(directory = base ^ "/proj") ?(project_directory = base ^ "/proj")
      ?(home = "/home/u") ?(environment_id = "env1") () : context =
    {
      directory;
      project_directory;
      home;
      environment_id;
      type_following =
        (fun p ->
          log_add ("type " ^ p);
          (match raise_type with Some m -> failwith m | None -> ());
          type_result);
      exists =
        (fun p ->
          log_add ("exists " ^ p);
          (match raise_exists with Some m -> failwith m | None -> ());
          List.mem p markers');
      ready;
    }
  in
  let rs label ctx ?kind ?working_directory input =
    log := [];
    (try
       show_target label (resolve ctx ?kind ?working_directory input)
     with
     | Failure m -> ps label ("failure:" ^ m)
     | Invalid_argument m -> ps label ("invalid:" ^ m));
    log_flush label
  in
  rs "rs.internal_rel" (resolve_ctx ()) "sub/file.txt";
  rs "rs.internal_self" (resolve_ctx ()) "";
  rs "rs.internal_dot" (resolve_ctx ()) ".";
  rs "rs.internal_abs" (resolve_ctx ()) (base ^ "/proj/sub");
  rs "rs.worktree_only_resource"
    (resolve_ctx ~directory:(base ^ "/proj/sub") ())
    (base ^ "/proj/other");
  rs "rs.escape_dotdot" (resolve_ctx ()) "../outside/out.txt";
  rs "rs.external_abs" (resolve_ctx ~markers':[ base ^ "/outside/.git" ] ())
    (base ^ "/outside/out.txt");
  rs "rs.external_kind_dir" (resolve_ctx ()) ~kind:Directory
    (base ^ "/outside/deep");
  rs "rs.external_kind_file" (resolve_ctx ()) ~kind:File
    (base ^ "/outside/out.txt");
  rs "rs.external_type_dir"
    (resolve_ctx ~type_result:(Some Directory) ()) (base ^ "/outside/deep");
  rs "rs.external_cold" (resolve_ctx ~ready:false ())
    (base ^ "/outside/out.txt");
  rs "rs.external_cold_kind_file" (resolve_ctx ~ready:false ()) ~kind:File
    (base ^ "/outside/out.txt");
  rs "rs.symlink_escape" (resolve_ctx ()) "link_out/out.txt";
  rs "rs.symlink_escape_kind_file" (resolve_ctx ()) ~kind:File
    "link_out/out.txt";
  rs "rs.symlink_escape_cold" (resolve_ctx ~ready:false ()) "link_out/out.txt";
  rs "rs.outside_link_in" (resolve_ctx ()) (base ^ "/out_link/sub");
  rs "rs.dangling_inside" (resolve_ctx ()) "dangling";
  rs "rs.dangling_suffix" (resolve_ctx ()) "dangling/x";
  rs "rs.loop_inside"
    (resolve_ctx ~directory:base ~project_directory:base ()) "loop1";
  rs "rs.home_tilde" (resolve_ctx ()) "~/x";
  rs "rs.home_tilde_exact" (resolve_ctx ~home:(base ^ "/proj") ()) "~";
  rs "rs.home_tilde_backslash" (resolve_ctx ()) "~\\x";
  rs "rs.windows_literal" (resolve_ctx ()) "/cygdrive/c/foo";
  rs "rs.working_override" (resolve_ctx ())
    ~working_directory:(base ^ "/outside") "out.txt";
  rs "rs.working_override_escape" (resolve_ctx ())
    ~working_directory:(base ^ "/outside") "../proj/file.txt";
  rs "rs.worktree_root_excluded"
    (resolve_ctx ~directory:"/fa-nonexistent-xyz/a"
       ~project_directory:"/" ())
    "/fa-nonexistent-xyz/b";
  rs "rs.directory_root" (resolve_ctx ~directory:"/" ~project_directory:"/" ())
    "/fa-nonexistent-xyz/b";
  rs "rs.project_empty" (resolve_ctx ~project_directory:"" ())
    "/fa-nonexistent-xyz/b";
  rs "rs.project_relative"
    (resolve_ctx ~directory:"/fa-nonexistent-xyz/a"
       ~project_directory:"fa-nonexistent-xyz" ())
    "/fa-nonexistent-xyz/b";
  rs "rs.directory_empty" (resolve_ctx ~directory:"" ~project_directory:"" ())
    "x";
  rs "rs.internal_raise_probes_not_called"
    (resolve_ctx ~raise_type:(Some "boom-type")
       ~raise_exists:(Some "boom-exists") ())
    "sub/file.txt";
  rs "rs.external_raise_type"
    (resolve_ctx ~raise_type:(Some "boom-type") ())
    (base ^ "/outside/out.txt");
  rs "rs.external_raise_exists_kind_some"
    (resolve_ctx ~raise_exists:(Some "boom-exists") ()) ~kind:File
    (base ^ "/outside/out.txt");
  rs "rs.nul_input" (resolve_ctx ()) "a\000b";
  rs "rs.nul_working"
    (resolve_ctx ~directory:"/tmp/a\000b" ()) "/fa-nonexistent-xyz/b";
  rs "rs.nul_project"
    (resolve_ctx ~project_directory:"/tmp/a\000b" ())
    "/fa-nonexistent-xyz/b";
  rs "rs.nul_project_internal_via_working"
    (resolve_ctx ~project_directory:"/tmp/a\000b" ()) "sub/file.txt";
  ignore (Sys.command ("rm -rf " ^ base))
