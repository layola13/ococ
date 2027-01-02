(* Differential scenario: file_access (slice 25).
   Mirror of file_access_rattle.inc, line for line.
   Assumes p/pi/pb helpers and module File_access
   (file_access.ml copied verbatim from cat-sla/lib).
   real_prefix/resolve run against a real fixture tree
   at /tmp/fa-diff25 created below (dirs, files, symlink
   escape/chain/dangling/loop); the Rattle fake FsHost
   mirrors that tree's lstat/realpath/readlink answers
   exactly, plus "/" and "/tmp", with every other path
   answering Unix_error (None). Non-fixture absolute
   paths use /fa-nonexistent-xyz so ancestors are absent
   except the root. type_following/exists are scripted
   fakes with a call log, identical on both sides. *)

let fa_log : string list ref = ref []
let fa_markers : string list ref = ref []
let fa_type_result : File_access.kind option ref = ref None
let fa_raise_type : string option ref = ref None
let fa_raise_exists : string option ref = ref None

let fa_flush label =
  List.iter (fun s -> p (label ^ ".log") s) !fa_log;
  fa_log := []

let fa_reset ?(markers = []) ?(type_result = None) ?(raise_type = None)
    ?(raise_exists = None) () =
  fa_log := [];
  fa_markers := markers;
  fa_type_result := type_result;
  fa_raise_type := raise_type;
  fa_raise_exists := raise_exists

let fa_opt = function None -> "none" | Some s -> "some:" ^ s

let fa_show_list label xs =
  pi (label ^ ".len") (List.length xs);
  List.iter (fun s -> p (label ^ ".item") s) xs

let fa_show_ext label (e : File_access.external_directory) =
  p (label ^ ".action") e.action;
  p (label ^ ".directory") e.directory;
  p (label ^ ".resource") e.resource;
  p (label ^ ".save") (fa_opt e.save)

let fa_show_target label (t : File_access.target) =
  p (label ^ ".absolute") t.absolute;
  p (label ^ ".resource") t.resource;
  p (label ^ ".meta") (t.environment_id ^ "|" ^ fa_opt t.machine);
  match t.external_directory with
  | None -> p (label ^ ".external") "none"
  | Some e -> fa_show_ext (label ^ ".external") e

let fa_base = "/tmp/fa-diff25"

let fa_ctx ?(ready = true) ?(directory = fa_base ^ "/proj")
    ?(project_directory = fa_base ^ "/proj")
    ?(home = "/fa-home-xyz/u") () : File_access.context =
  {
    directory;
    project_directory;
    home;
    environment_id = "env1";
    type_following =
      (fun path ->
        fa_log := !fa_log @ [ "type " ^ path ];
        (match !fa_raise_type with Some m -> failwith m | None -> ());
        !fa_type_result);
    exists =
      (fun path ->
        fa_log := !fa_log @ [ "exists " ^ path ];
        (match !fa_raise_exists with Some m -> failwith m | None -> ());
        List.mem path !fa_markers);
    ready;
  }

let fa_target ?(absolute = "/a/b/c") ?(machine = None) ?extd () :
    File_access.target =
  {
    absolute;
    resource = "r";
    external_directory = extd;
    environment_id = "env9";
    machine;
  }

let fa_ext ?(action = "external_directory") ?save resource :
    File_access.external_directory =
  { action; directory = "/d"; resource; save }

let file_access_run () =
  ignore (Sys.command ("rm -rf " ^ fa_base));
  ignore
    (Sys.command
       ("mkdir -p " ^ fa_base ^ "/proj/sub " ^ fa_base
       ^ "/outside/deep && touch " ^ fa_base ^ "/proj/file.txt "
       ^ fa_base ^ "/outside/out.txt"));
  Unix.symlink "../outside" (fa_base ^ "/proj/link_out");
  Unix.symlink (fa_base ^ "/proj") (fa_base ^ "/out_link");
  Unix.symlink (fa_base ^ "/nope-target") (fa_base ^ "/proj/dangling");
  Unix.symlink "../gone/x" (fa_base ^ "/proj/dangling_rel");
  Unix.symlink "loop2" (fa_base ^ "/loop1");
  Unix.symlink "loop1" (fa_base ^ "/loop2");
  Unix.symlink "selfloop" (fa_base ^ "/selfloop");
  Unix.symlink "link_out" (fa_base ^ "/proj/chain");
  Unix.symlink "file.txt" (fa_base ^ "/proj/file_link");
  (* lexical helpers *)
  List.iter
    (fun s -> fa_show_list "fa.split" (File_access.split s))
    [ ""; "/"; "a//b/"; "."; "/a/./b" ];
  List.iter
    (fun s -> p "fa.normalize" (File_access.normalize_absolute s))
    [
      ""; "a/b"; "//a///b//"; "/a/./b/../c"; "/../.."; "/a/../../b";
      "/.../..a/a.."; "/a\\b/c"; "a/./../b"; "/\000x/y";
    ];
  List.iter
    (fun s -> pb "fa.is_absolute" (File_access.is_absolute s))
    [ ""; "/"; "a"; "\\a" ];
  List.iter
    (fun (d, i) -> p "fa.lexical" (File_access.resolve_lexical d i))
    [
      ("/a/b", "c"); ("/a/b", "/c"); ("a/b", "c"); ("", "c");
      ("/a/b", ""); ("/a/b", ".."); ("/", "a"); ("/a", "//b//c");
    ];
  List.iter
    (fun s -> p "fa.dirname" (File_access.dirname s))
    [ ""; "a"; "a/b"; "/"; "/a/"; "/a/b/../c" ];
  List.iter
    (fun (d, n) -> p "fa.join" (File_access.join d n))
    [
      ("/a", "b"); ("/a", ""); ("", "b"); ("/a", "/b"); ("/a", "..");
      ("/", "*"); ("", "*"); ("/a/b", "../c");
    ];
  List.iter
    (fun (a, b) -> p "fa.relative" (File_access.relative a b))
    [
      ("/a/b", "/a/b"); ("/a/b", "/a/b/c"); ("/a/b/c", "/a");
      ("/a/b", "/c/d"); ("/", "/a"); ("/a", "/"); ("/a/bc", "/a/b");
      ("/A/b", "/a/b");
    ];
  List.iter
    (fun (a, b) -> pb "fa.contains" (File_access.contains a b))
    [
      ("/a/b", "/a/b"); ("/a/b", "/a/b/c"); ("/a/b", "/a/bc");
      ("/a", "/a/.."); ("/", "/a"); ("/a", "/"); ("/a", "/a/..foo");
      ("/A", "/a/b"); ("", "/a"); ("/a", "");
    ];
  List.iter
    (fun s -> p "fa.windows" (File_access.windows_path ~win32:true s))
    [
      "/cygdrive/c/foo"; "/cygdrive/c"; "/cygdrive/C:/foo";
      "/cygdrive/c:\\foo"; "/cygdrive/cc/foo"; "/cygdrive/1/foo";
      "/cygdrive/"; "/cygdrive/c:"; "/cygdrive/c:x"; "/mnt/d/x";
      "/mnt/dd/x"; "/c/x"; "/c"; "/c:"; "/c:\\x"; "/cc/x"; "/";
      "c:/x"; "/CYGDRIVE/c/x"; "/z";
    ];
  List.iter
    (fun s -> p "fa.windows_nowin" (File_access.windows_path s))
    [ "/cygdrive/c/foo"; "/c/x" ];
  List.iter
    (fun (win32, home, dir, input) ->
      p "fa.resolve_path"
        (File_access.resolve_path ~win32 ~home dir input))
    [
      (false, "/home/u", "/work", "~");
      (false, "/home/u", "/work", "~/x");
      (false, "/home/u", "/work", "~/../x");
      (false, "relhome", "/work", "~");
      (false, "relhome", "/work", "~/x");
      (false, "", "/work", "~");
      (false, "", "/work", "~/x");
      (false, "/home/u", "/work", "~user/x");
      (false, "/home/u", "/work", "~\\x");
      (true, "/home/u", "/work", "~\\x");
      (true, "/home/u", "/work", "/cygdrive/c/foo");
      (true, "/home/u", "/work", "/c/foo");
      (false, "/home/u", "/work", "");
      (true, "C:/Users/u", "/work", "~/x");
    ];
  (* external_directory_request / key / always / parent *)
  let show_req label targets =
    match File_access.external_directory_request targets with
    | None -> p label "none"
    | Some (action, resources, save) ->
        p (label ^ ".action_resources")
          (action ^ "|" ^ String.concat "|" resources);
        p (label ^ ".save")
          (match save with
           | None -> "none"
           | Some xs -> "some:" ^ String.concat "|" xs)
  in
  show_req "fa.req_empty" [];
  show_req "fa.req_noext" [ fa_target () ];
  show_req "fa.req_one_save"
    [ fa_target ~extd:(fa_ext ~save:"/s/*" "/r/*") () ];
  show_req "fa.req_one_nosave" [ fa_target ~extd:(fa_ext "/r") () ];
  show_req "fa.req_dup_first_save"
    [
      fa_target ~extd:(fa_ext ~save:"/first/*" "/r/*") ();
      fa_target ~extd:(fa_ext "/r/*") ();
    ];
  show_req "fa.req_dup_first_nosave"
    [
      fa_target ~extd:(fa_ext "/r/*") ();
      fa_target ~extd:(fa_ext ~save:"/second/*" "/r/*") ();
    ];
  show_req "fa.req_mixed"
    [
      fa_target ~extd:(fa_ext ~save:"/a/*" "/a/*") ();
      fa_target ~extd:(fa_ext "/b") ();
      fa_target ~extd:(fa_ext ~save:"/c/*" "/c/*") ();
    ];
  show_req "fa.req_bogus_empty_save"
    [ fa_target ~extd:(fa_ext ~action:"bogus" ~save:"" "/r") () ];
  p "fa.key" (File_access.key ~environment_id:"env1" "/a/b");
  p "fa.key" (File_access.key ~environment_id:"" "/a");
  p "fa.key" (File_access.key ~environment_id:"a:b" "/x");
  p "fa.key"
    (File_access.key ~environment_id:"\xc3\xa9\xe2\x82\xac" "/x");
  p "fa.key" (File_access.key ~environment_id:"e" "");
  p "fa.always" (File_access.always (fa_target ()));
  p "fa.always" (File_access.always (fa_target ~machine:(Some "m1") ()));
  p "fa.always" (File_access.always (fa_target ~machine:(Some "") ()));
  List.iter
    (fun absolute ->
      let d, e = File_access.parent (fa_target ~absolute ()) in
      p "fa.parent" (d ^ "|" ^ e))
    [ "/a/b/c"; "/"; "a/b"; ""; "/a/../b/c/" ];
  (* project_root *)
  let pr label dir markers =
    fa_reset ~markers ();
    (try
       p label
         (fa_opt
            (File_access.project_root ~exists:(fa_ctx ()).exists dir))
     with Failure m -> p label ("failure:" ^ m));
    fa_flush label
  in
  pr "fa.pr_git_self" "/a/b/c" [ "/a/b/c/.git" ];
  pr "fa.pr_hg_ancestor" "/a/b/c" [ "/a/.hg" ];
  pr "fa.pr_none" "/a/b" [];
  pr "fa.pr_root_marker" "/a" [ "/.git" ];
  pr "fa.pr_relative" "a/b" [ "/a/.git" ];
  fa_reset ~raise_exists:(Some "boom-exists") ();
  (try
     p "fa.pr_raise"
       (fa_opt
          (File_access.project_root ~exists:(fa_ctx ()).exists "/a/b"))
   with Failure m -> p "fa.pr_raise" ("failure:" ^ m));
  fa_flush "fa.pr_raise";
  (* external_boundary *)
  let eb label ?(ready = true) ?(markers = []) ?(type_result = None)
      ?(raise_type = None) ?(raise_exists = None) ~absolute ~kind () =
    fa_reset ~markers ~type_result ~raise_type ~raise_exists ();
    (try
       fa_show_ext label
         (File_access.external_boundary (fa_ctx ~ready ()) ~absolute ~kind)
     with Failure m -> p label ("failure:" ^ m));
    fa_flush label
  in
  eb "fa.eb_kind_dir" ~markers:[ "/ext/.git" ] ~absolute:"/ext/dir"
    ~kind:(Some File_access.Directory) ();
  eb "fa.eb_kind_file_no_root" ~absolute:"/ext/file.txt"
    ~kind:(Some File_access.File) ();
  eb "fa.eb_type_dir" ~markers:[ "/ext/.hg" ]
    ~type_result:(Some File_access.Directory) ~absolute:"/ext/dir"
    ~kind:None ();
  eb "fa.eb_type_none_ready" ~absolute:"/ext/ghost" ~kind:None ();
  eb "fa.eb_cold_none" ~ready:false ~absolute:"/ext/ghost" ~kind:None ();
  eb "fa.eb_cold_file" ~ready:false ~absolute:"/ext/file.txt"
    ~kind:(Some File_access.File) ();
  eb "fa.eb_cold_dir" ~ready:false ~absolute:"/ext/dir"
    ~kind:(Some File_access.Directory) ();
  eb "fa.eb_unnorm_dir" ~absolute:"/a/../b"
    ~kind:(Some File_access.Directory) ();
  eb "fa.eb_unnorm_cold" ~ready:false ~absolute:"/a/../b" ~kind:None ();
  eb "fa.eb_root_file" ~markers:[ "/.git" ] ~absolute:"/"
    ~kind:(Some File_access.File) ();
  eb "fa.eb_empty_dir" ~absolute:"" ~kind:(Some File_access.Directory) ();
  eb "fa.eb_raise_type" ~raise_type:(Some "boom-type")
    ~absolute:"/ext/x" ~kind:None ();
  eb "fa.eb_raise_exists" ~raise_exists:(Some "boom-exists")
    ~absolute:"/ext/x" ~kind:(Some File_access.File) ();
  (* real_prefix *)
  List.iter
    (fun path -> p "fa.real_prefix" (File_access.real_prefix path))
    [
      fa_base ^ "/proj/file.txt";
      fa_base ^ "/proj/nope/deeper";
      fa_base ^ "/proj/link_out/deep";
      fa_base ^ "/proj/link_out/nope/x";
      fa_base ^ "/out_link/sub";
      fa_base ^ "/proj/chain/deep";
      fa_base ^ "/proj/file_link/suffix";
      fa_base ^ "/proj/dangling";
      fa_base ^ "/proj/dangling/suffix";
      fa_base ^ "/proj/dangling_rel/suffix";
      fa_base ^ "/loop1";
      fa_base ^ "/loop1/suffix";
      fa_base ^ "/selfloop";
      "/";
      "";
      "a/b";
      fa_base ^ "/proj/link_out/../file.txt";
      "/fa-nonexistent-xyz/a/b";
      "/tmp/a\000b";
      fa_base ^ "/proj/" ^ String.make 260 'x';
    ];
  List.iter
    (fun depth ->
      pi "fa.real_depth" depth;
      p "fa.real_depth_loop"
        (File_access.real_prefix_depth depth (fa_base ^ "/loop1")))
    [ 38; 39; 40; 41; -5 ];
  p "fa.real_depth_dangling"
    (File_access.real_prefix_depth 100 (fa_base ^ "/proj/dangling"));
  (* resolve *)
  let rs label ?(ready = true) ?(markers = []) ?(type_result = None)
      ?(raise_type = None) ?(raise_exists = None) ?kind
      ?working_directory ?directory ?project_directory input =
    fa_reset ~markers ~type_result ~raise_type ~raise_exists ();
    (try
       fa_show_target label
         (File_access.resolve
            (fa_ctx ~ready ?directory ?project_directory ())
            ?kind ?working_directory input)
     with Failure m -> p label ("failure:" ^ m));
    fa_flush label
  in
  rs "fa.rs_internal_rel" "sub/file.txt";
  rs "fa.rs_internal_self" "";
  rs "fa.rs_worktree_only" ~directory:(fa_base ^ "/proj/sub")
    (fa_base ^ "/proj/other");
  rs "fa.rs_escape" ~markers:[ fa_base ^ "/outside/.git" ]
    "../outside/out.txt";
  rs "fa.rs_external_kind_dir" ~kind:File_access.Directory
    ~markers:[ fa_base ^ "/outside/deep/.git" ]
    (fa_base ^ "/outside/deep");
  rs "fa.rs_external_cold" ~ready:false (fa_base ^ "/outside/out.txt");
  rs "fa.rs_symlink_escape" ~markers:[ fa_base ^ "/outside/.git" ]
    "link_out/out.txt";
  rs "fa.rs_outside_link_in" ~markers:[ fa_base ^ "/out_link/.git" ]
    (fa_base ^ "/out_link/sub");
  rs "fa.rs_dangling" ~markers:[ fa_base ^ "/.git" ] "dangling";
  rs "fa.rs_loop_inside" ~directory:fa_base ~project_directory:fa_base
    "loop1";
  rs "fa.rs_home_tilde" ~markers:[ "/fa-home-xyz/u/.git" ] "~/x";
  rs "fa.rs_windows_literal" ~markers:[ "/cygdrive/c/.git" ]
    "/cygdrive/c/foo";
  rs "fa.rs_working_override"
    ~working_directory:(fa_base ^ "/outside") "out.txt";
  rs "fa.rs_worktree_root_excluded"
    ~directory:"/fa-nonexistent-xyz/a" ~project_directory:"/"
    ~markers:[ "/fa-nonexistent-xyz/.git" ] "/fa-nonexistent-xyz/b";
  rs "fa.rs_project_relative" ~directory:"/fa-nonexistent-xyz/a"
    ~project_directory:"fa-nonexistent-xyz" "/fa-nonexistent-xyz/b";
  rs "fa.rs_internal_raise" ~raise_type:(Some "boom-type")
    ~raise_exists:(Some "boom-exists") "sub/file.txt";
  rs "fa.rs_external_raise_type" ~raise_type:(Some "boom-type")
    (fa_base ^ "/outside/out.txt");
  rs "fa.rs_nul_input" "a\000b";
  ignore (Sys.command ("rm -rf " ^ fa_base))
