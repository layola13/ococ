(* Differential scenario: deps (slice 25). Mirror of
   deps_rattle.inc, same labels in the same order.
   Assumes p/pi/pb helpers and Deps + Which_util verbatim.
   Real FS fixture under /tmp/xhj_rattle25_deps_fix,
   rebuilt at entry; the Rattle side mirrors the same
   tree in a fake FS with identical path strings. Sys
   env is pinned with Unix.putenv (empty string stands
   in for unset overrides; PATH always explicit). *)
let deps_fix = "/tmp/xhj_rattle25_deps_fix"
let deps_j = Filename.concat
let deps_d1 = deps_j deps_fix "d1"
let deps_d2 = deps_j deps_fix "d2"
let deps_bin = deps_j deps_fix "bin"
let deps_bin2 = deps_j deps_fix "bin2"
let deps_all = deps_j deps_fix "all_tools"
let deps_scratch = deps_j deps_fix "scratch"
let deps_ff = deps_j deps_fix "override_ffmpeg"
let deps_rgov = deps_j deps_fix "override_rg"

let deps_mkdir_p dir =
  let rec go d =
    if d <> "" && d <> "." && not (Sys.file_exists d) then begin
      go (Filename.dirname d);
      try Unix.mkdir d 0o755 with Unix.Unix_error (Unix.EEXIST, _, _) -> ()
    end
  in
  go dir

let deps_write path perm =
  deps_mkdir_p (Filename.dirname path);
  let oc = open_out path in
  output_string oc "#!/bin/sh\nexit 0\n";
  close_out oc;
  Unix.chmod path perm

let deps_exec path = deps_write path 0o755
let deps_plain path = deps_write path 0o644

let deps_po label = function
  | None -> p label "None"
  | Some s -> p label ("Some:" ^ s)

let deps_pl label xs = List.iter (fun x -> p label x) xs

let deps_dep_str (d : Deps.dep) =
  d.name ^ "|" ^ d.purpose ^ "|" ^ string_of_bool d.required

let deps_pdeps label deps = deps_pl label (List.map deps_dep_str deps)

let deps_log = ref []
let deps_flush_log label =
  deps_pl label !deps_log;
  deps_log := []

let deps_logging_getenv pairs name =
  deps_log := !deps_log @ [ name ];
  List.assoc_opt name pairs

let deps_getenv_of pairs name = List.assoc_opt name pairs

let deps_try label f =
  match f () with
  | s -> p label s
  | exception e -> p label ("err:" ^ Printexc.to_string e)

let deps_check_str (code, msg) =
  (match code with None -> "None" | Some c -> "Some:" ^ string_of_int c)
  ^ "|" ^ msg

let deps_mgr_str = function
  | None -> "None"
  | Some Deps.Apt -> "Apt"
  | Some Deps.Brew -> "Brew"
  | Some Deps.Pacman -> "Pacman"
  | Some Deps.Dnf -> "Dnf"

let deps_read_file path =
  if Sys.file_exists path && not (Sys.is_directory path) then begin
    let ic = open_in_bin path in
    let s = really_input_string ic (in_channel_length ic) in
    close_in ic;
    s
  end
  else "<absent>"

let deps_marker_state label state_dir =
  pb (label ^ ".marker") (Sys.file_exists (Deps.marker_path state_dir))

let deps_build_fixture () =
  ignore (Sys.command ("rm -rf " ^ deps_fix));
  List.iter deps_mkdir_p [ deps_d1; deps_d2; deps_bin; deps_scratch ];
  deps_exec (deps_j deps_d1 "sqlite3");
  deps_exec (deps_j deps_d1 "curl");
  deps_exec (deps_j deps_d2 "sqlite3");
  deps_exec (deps_j deps_d2 "git");
  deps_plain (deps_j deps_d1 "zstd");
  deps_mkdir_p (deps_j deps_d1 "gzip");
  deps_exec (deps_j deps_bin "ffmpeg");
  deps_exec (deps_j deps_bin "rg");
  Unix.symlink (deps_j deps_d1 "sqlite3") (deps_j deps_d1 "openssl");
  Unix.symlink (deps_j deps_fix "nope") (deps_j deps_d1 "dangling");
  Unix.symlink deps_d2 (deps_j deps_d1 "dirlink");
  deps_exec deps_ff;
  deps_plain (deps_j deps_fix "override_plain");
  deps_mkdir_p (deps_j deps_fix "override_dir");
  deps_exec deps_rgov;
  deps_exec (deps_j deps_scratch "localtool");
  deps_exec (deps_j deps_bin2 "ripgrep/2.0/rg");
  deps_exec (deps_j deps_bin2 "ripgrep/10.0/rg");
  deps_plain (deps_j deps_bin2 "ripgrep/1.0/rg");
  deps_plain (deps_j deps_bin2 "ripgrep/README");
  deps_mkdir_p (deps_j deps_bin2 "ripgrep/0.5/rg");
  deps_plain (deps_j deps_fix "binfile");
  deps_plain (deps_j deps_fix "bin3/ripgrep");
  List.iter
    (fun t -> deps_exec (deps_j deps_all t))
    [ "sqlite3"; "curl"; "zstd"; "gzip"; "ffmpeg"; "git"; "openssl"; "rg";
      "apt-get" ];
  let mgr name tools =
    List.iter (fun t -> deps_exec (deps_j (deps_j deps_fix name) t)) tools;
    deps_mkdir_p (deps_j deps_fix name)
  in
  mgr "mgr_all" [ "apt-get"; "brew"; "pacman"; "dnf" ];
  mgr "mgr_bpd" [ "brew"; "pacman"; "dnf" ];
  mgr "mgr_pd" [ "pacman"; "dnf" ];
  mgr "mgr_d" [ "dnf" ];
  mgr "mgr_none" [];
  mgr "mgr_sudo" [ "apt-get"; "brew"; "pacman"; "dnf"; "sudo" ];
  deps_plain (deps_j deps_fix "mgr_aptplain/apt-get");
  deps_exec (deps_j deps_fix "mgr_aptplain/brew");
  mgr "gate_missing" [ "apt-get"; "sudo"; "curl" ];
  mgr "gate_opt" [ "sqlite3"; "apt-get"; "sudo" ];
  mgr "gate_nosudo" [ "apt-get" ];
  mgr "gate_brew" [ "brew" ];
  mgr "gate_fix" [ "apt-get"; "sudo" ]

let deps_run () =
  let saved_cwd = Sys.getcwd () in
  let saved_path = Sys.getenv_opt "PATH" in
  let saved_ff = Sys.getenv_opt "OPENCODE_FFMPEG_PATH" in
  let saved_rg = Sys.getenv_opt "OPENCODE_RIPGREP_PATH" in
  let saved_umask = Unix.umask 0o022 in
  deps_build_fixture ();
  Sys.chdir deps_scratch;
  Unix.putenv "PATH" deps_scratch;
  Unix.putenv "OPENCODE_FFMPEG_PATH" "";
  Unix.putenv "OPENCODE_RIPGREP_PATH" "";
  let path12 = deps_d1 ^ ":" ^ deps_d2 in
  (* tables and pure functions *)
  deps_pdeps "deps.required" Deps.required_deps;
  deps_pdeps "deps.optional" Deps.optional_deps;
  List.iter
    (fun n -> deps_po ("deps.env-override." ^ n) (Deps.env_override n))
    [ "rg"; "ffmpeg"; "RG"; ""; "sqlite3" ];
  List.iter
    (fun (m, mn) ->
      List.iter
        (fun n ->
          p ("deps.package." ^ mn ^ "." ^ n) (Deps.package_name m n))
        [ "rg"; "sqlite3"; "curl" ])
    [ (Deps.Apt, "apt"); (Deps.Brew, "brew"); (Deps.Pacman, "pacman");
      (Deps.Dnf, "dnf") ];
  List.iter
    (fun s -> p ("deps.marker-path." ^ s) (Deps.marker_path s))
    [ ""; "."; "/"; "a"; "a/"; "a//" ];
  List.iteri
    (fun i a ->
      pb (Printf.sprintf "deps.yes.%d" i) (Deps.yes_answer a))
    [ None; Some ""; Some "y"; Some "Y"; Some "yes"; Some " Yes ";
      Some "\ty\r\n"; Some "\x0cy\x0c"; Some "\x0by\x0b"; Some "yeah";
      Some "n"; Some "\xc2\xa0y" ];
  p "deps.mlm-empty" (Deps.missing_list_message []);
  p "deps.mlm-two"
    (Deps.missing_list_message
       [ { Deps.name = "sqlite3"; purpose = "db"; required = true };
         { Deps.name = "rg"; purpose = "grep"; required = false } ]);
  (* find_tool battery *)
  deps_po "deps.find.sqlite-order"
    (Deps.find_tool ~path:(Some path12) "sqlite3");
  deps_po "deps.find.sqlite-order-rev"
    (Deps.find_tool ~path:(Some (deps_d2 ^ ":" ^ deps_d1)) "sqlite3");
  deps_po "deps.find.git" (Deps.find_tool ~path:(Some path12) "git");
  deps_po "deps.find.zstd-plain" (Deps.find_tool ~path:(Some path12) "zstd");
  deps_po "deps.find.gzip-dir" (Deps.find_tool ~path:(Some path12) "gzip");
  deps_po "deps.find.openssl-link"
    (Deps.find_tool ~path:(Some path12) "openssl");
  deps_po "deps.find.dangling" (Deps.find_tool ~path:(Some path12) "dangling");
  deps_po "deps.find.dirlink" (Deps.find_tool ~path:(Some path12) "dirlink");
  deps_po "deps.find.ffmpeg-nobin" (Deps.find_tool ~path:(Some path12) "ffmpeg");
  deps_po "deps.find.ffmpeg-bin"
    (Deps.find_tool ~path:(Some path12) ~bin:(Some deps_bin) "ffmpeg");
  deps_po "deps.find.ffmpeg-empty-path-bin"
    (Deps.find_tool ~path:(Some "") ~bin:(Some deps_bin) "ffmpeg");
  deps_po "deps.find.ffmpeg-empty-bin"
    (Deps.find_tool ~path:(Some path12) ~bin:(Some "") "ffmpeg");
  deps_po "deps.find.slash"
    (Deps.find_tool ~path:(Some deps_d2) (deps_j deps_d1 "sqlite3"));
  deps_po "deps.find.slash-nonexec"
    (Deps.find_tool ~path:(Some path12) (deps_j deps_d1 "zstd"));
  deps_po "deps.find.empty-name" (Deps.find_tool ~path:(Some path12) "");
  deps_po "deps.find.localtool-empty-path"
    (Deps.find_tool ~path:(Some "") "localtool");
  deps_po "deps.find.dot-slash" (Deps.find_tool ~path:(Some "") "./localtool");
  pb "deps.present.curl" (Deps.present ~path:(Some path12) "curl");
  pb "deps.present.zstd" (Deps.present ~path:(Some path12) "zstd");
  deps_po "deps.find-in-path.git"
    (Deps.find_in_path ~path:(Some path12) "git");
  deps_po "deps.find.null-name" (Deps.find_tool ~path:(Some path12) "a\x00b");
  (* getenv defaulting against Sys env *)
  Unix.putenv "PATH" deps_d2;
  Unix.putenv "OPENCODE_FFMPEG_PATH" deps_ff;
  Unix.putenv "OPENCODE_RIPGREP_PATH" deps_rgov;
  deps_po "deps.sys.path-pinned-override-ignored"
    (Deps.find_tool ~path:(Some path12) "ffmpeg");
  deps_po "deps.sys.custom-getenv-override"
    (Deps.find_tool ~path:(Some path12)
       ~getenv:(Some (deps_getenv_of [ ("OPENCODE_FFMPEG_PATH", deps_ff) ]))
       "ffmpeg");
  deps_po "deps.sys.custom-getenv-path-still-sys"
    (Deps.find_tool ~getenv:(Some (deps_getenv_of [])) "git");
  deps_po "deps.sys.default-ffmpeg-override" (Deps.find_tool "ffmpeg");
  deps_po "deps.sys.default-rg-override" (Deps.find_tool "rg");
  Unix.putenv "OPENCODE_FFMPEG_PATH" "";
  Unix.putenv "OPENCODE_RIPGREP_PATH" "";
  Unix.putenv "PATH" deps_scratch;
  (* ffmpeg authoritative override *)
  let ff_env v = Some (deps_getenv_of [ ("OPENCODE_FFMPEG_PATH", v) ]) in
  deps_po "deps.ffmpeg.override-exec"
    (Deps.find_tool ~path:(Some deps_bin) ~getenv:(ff_env deps_ff) "ffmpeg");
  deps_po "deps.ffmpeg.override-plain"
    (Deps.find_tool ~path:(Some deps_bin)
       ~getenv:(ff_env (deps_j deps_fix "override_plain")) "ffmpeg");
  deps_po "deps.ffmpeg.override-dir"
    (Deps.find_tool ~path:(Some deps_bin)
       ~getenv:(ff_env (deps_j deps_fix "override_dir")) "ffmpeg");
  deps_po "deps.ffmpeg.override-empty"
    (Deps.find_tool ~path:(Some deps_bin) ~getenv:(ff_env "") "ffmpeg");
  deps_po "deps.ffmpeg.override-relative"
    (Deps.find_tool ~path:(Some deps_bin) ~getenv:(ff_env "ffmpeg") "ffmpeg");
  let calls = ref 0 in
  let flip_ffmpeg name =
    incr calls;
    if name = "OPENCODE_FFMPEG_PATH" && !calls >= 2 then Some deps_ff
    else None
  in
  deps_po "deps.ffmpeg.flip-none-then-exec"
    (Deps.find_tool ~path:(Some "") ~getenv:(Some flip_ffmpeg) "ffmpeg");
  pi "deps.ffmpeg.flip-calls" !calls;
  (* rg override and downloaded *)
  let rg_env v = Some (deps_getenv_of [ ("OPENCODE_RIPGREP_PATH", v) ]) in
  deps_po "deps.rg.path-wins"
    (Deps.find_tool ~path:(Some deps_bin) ~getenv:(rg_env deps_rgov) "rg");
  deps_po "deps.rg.override-exec"
    (Deps.find_tool ~path:(Some "") ~getenv:(rg_env deps_rgov) "rg");
  deps_po "deps.rg.override-plain"
    (Deps.find_tool ~path:(Some "")
       ~getenv:(rg_env (deps_j deps_fix "override_plain")) "rg");
  deps_po "deps.rg.downloaded-sorted"
    (Deps.find_tool ~path:(Some "") ~bin:(Some deps_bin2) "rg");
  deps_exec (deps_j deps_bin2 "ripgrep/16.0.0/rg");
  deps_po "deps.rg.downloaded-pinned"
    (Deps.find_tool ~path:(Some "") ~bin:(Some deps_bin2) "rg");
  deps_plain (deps_j deps_bin2 "ripgrep/16.0.0/rg");
  deps_po "deps.rg.downloaded-pinned-plain"
    (Deps.find_tool ~path:(Some "") ~bin:(Some deps_bin2) "rg");
  deps_po "deps.rg.override-bad-downloaded"
    (Deps.find_tool ~path:(Some "") ~bin:(Some deps_bin2)
       ~getenv:(rg_env (deps_j deps_fix "nope")) "rg");
  deps_po "deps.rg.override-wins-downloaded"
    (Deps.find_tool ~path:(Some "") ~bin:(Some deps_bin2)
       ~getenv:(rg_env deps_rgov) "rg");
  deps_po "deps.rg.downloaded-no-bin"
    (Deps.find_tool ~path:(Some "") ~bin:(Some (deps_j deps_fix "nobin")) "rg");
  deps_po "deps.rg.downloaded-bin-file"
    (Deps.find_tool ~path:(Some "") ~bin:(Some (deps_j deps_fix "binfile")) "rg");
  deps_po "deps.rg.downloaded-root-file"
    (Deps.find_tool ~path:(Some "") ~bin:(Some (deps_j deps_fix "bin3")) "rg");
  deps_po "deps.downloaded-direct" (Deps.downloaded_rg deps_bin2);
  deps_po "deps.downloaded-empty-bin" (Deps.downloaded_rg "");
  deps_po "deps.downloaded-null-bin" (Deps.downloaded_rg "/tmp/\x00bin");
  (* getenv consultation order *)
  let probe_log label name path pairs =
    deps_log := [];
    deps_po label
      (Deps.find_tool ~path:(Some path)
         ~getenv:(Some (deps_logging_getenv pairs)) name);
    deps_flush_log (label ^ ".getenv")
  in
  probe_log "deps.log.sqlite" "sqlite3" path12 [];
  probe_log "deps.log.rg-missing" "rg" "" [];
  probe_log "deps.log.rg-found" "rg" deps_bin
    [ ("OPENCODE_RIPGREP_PATH", deps_rgov) ];
  probe_log "deps.log.ffmpeg-missing" "ffmpeg" "" [];
  probe_log "deps.log.curl-missing" "curl" ""
    [ ("OPENCODE_FFMPEG_PATH", deps_ff) ];
  (* missing *)
  deps_pdeps "deps.missing.custom"
    (Deps.missing ~path:(Some path12)
       [ { Deps.name = "git"; purpose = "g"; required = false };
         { Deps.name = "zstd"; purpose = "z"; required = true };
         { Deps.name = "git"; purpose = "g2"; required = false };
         { Deps.name = "curl"; purpose = "c"; required = false } ]);
  deps_pdeps "deps.missing.empty"
    (Deps.missing ~path:(Some path12) []);
  deps_pdeps "deps.missing-all.bin"
    (Deps.missing_all ~path:(Some path12) ~bin:(Some deps_bin) ());
  deps_pdeps "deps.missing-all.empty"
    (Deps.missing_all ~path:(Some "") ());
  (* managers, hints, argv *)
  let detect label dir =
    p label (deps_mgr_str (Deps.detect_manager ~path:(Some dir) ()))
  in
  detect "deps.detect.all" (deps_j deps_fix "mgr_all");
  detect "deps.detect.bpd" (deps_j deps_fix "mgr_bpd");
  detect "deps.detect.pd" (deps_j deps_fix "mgr_pd");
  detect "deps.detect.dnf" (deps_j deps_fix "mgr_d");
  detect "deps.detect.none" (deps_j deps_fix "mgr_none");
  detect "deps.detect.apt-plain" (deps_j deps_fix "mgr_aptplain");
  detect "deps.detect.empty-path" "";
  Unix.putenv "PATH" (deps_j deps_fix "mgr_pd");
  p "deps.detect.sys-path" (deps_mgr_str (Deps.detect_manager ()));
  Unix.putenv "PATH" deps_scratch;
  let hint label dir names =
    p label (Deps.install_hint ~path:(Some dir) names)
  in
  hint "deps.hint.apt" (deps_j deps_fix "mgr_all") [ "sqlite3"; "rg"; "curl" ];
  hint "deps.hint.brew" (deps_j deps_fix "mgr_bpd") [ "sqlite3"; "rg" ];
  hint "deps.hint.pacman" (deps_j deps_fix "mgr_pd") [ "sqlite3"; "rg" ];
  hint "deps.hint.dnf" (deps_j deps_fix "mgr_d") [ "sqlite3"; "rg" ];
  hint "deps.hint.none" (deps_j deps_fix "mgr_none") [ "sqlite3"; "rg" ];
  hint "deps.hint.apt-empty" (deps_j deps_fix "mgr_all") [];
  hint "deps.hint.dup" (deps_j deps_fix "mgr_all") [ "rg"; "rg" ];
  let argv label path euid m names =
    match Deps.install_argv ~path:(Some path) ~euid m names with
    | None -> p label "None"
    | Some xs -> deps_pl label xs
  in
  argv "deps.argv.apt-root" (deps_j deps_fix "mgr_sudo") 0 Deps.Apt
    [ "sqlite3"; "rg" ];
  argv "deps.argv.apt-sudo" (deps_j deps_fix "mgr_sudo") 1000 Deps.Apt
    [ "sqlite3"; "rg" ];
  argv "deps.argv.apt-nosudo" (deps_j deps_fix "mgr_all") 1000 Deps.Apt
    [ "sqlite3" ];
  argv "deps.argv.brew-nosudo" (deps_j deps_fix "mgr_all") 1000 Deps.Brew
    [ "sqlite3"; "rg" ];
  argv "deps.argv.pacman-neg-euid" (deps_j deps_fix "mgr_sudo") (-1)
    Deps.Pacman [ "curl" ];
  argv "deps.argv.dnf-empty" (deps_j deps_fix "mgr_sudo") 0 Deps.Dnf [];
  argv "deps.argv.apt-empty-nosudo" (deps_j deps_fix "mgr_all") 1000 Deps.Apt [];
  (* check *)
  let check label ?path ?bin ?getenv () =
    p label (deps_check_str (Deps.check ?path ?bin ?getenv ()))
  in
  check "deps.check.all" ~path:(Some deps_all) ();
  check "deps.check.optional" ~path:(Some path12) ();
  check "deps.check.required-apt" ~path:(Some (deps_j deps_fix "mgr_all")) ();
  check "deps.check.required-none" ~path:(Some (deps_j deps_fix "mgr_none")) ();
  check "deps.check.required-brew" ~path:(Some (deps_j deps_fix "mgr_bpd")) ();
  check "deps.check.empty" ~path:(Some "") ();
  check "deps.check.sqlite-bin" ~path:(Some "") ~bin:(Some deps_d1) ();
  check "deps.check.overrides" ~path:(Some deps_d1)
    ~getenv:
      (Some
         (deps_getenv_of
            [ ("OPENCODE_FFMPEG_PATH", deps_ff);
              ("OPENCODE_RIPGREP_PATH", deps_rgov) ]))
    ();
  check "deps.check.hint-ignores-bin" ~path:(Some (deps_j deps_fix "mgr_none"))
    ~bin:(Some (deps_j deps_fix "mgr_all")) ();
  deps_log := [];
  ignore
    (Deps.check ~path:(Some "")
       ~getenv:(Some (deps_logging_getenv [])) ());
  pi "deps.check.getenv-calls" (List.length !deps_log);
  (* first_run_message *)
  p "deps.frm.all" (Deps.first_run_message ~path:(Some deps_all) ());
  p "deps.frm.some"
    (Deps.first_run_message ~path:(Some path12) ~bin:(Some deps_bin) ());
  p "deps.frm.some-nohint"
    (Deps.first_run_message ~path:(Some path12) ~bin:(Some deps_bin)
       ~hint:false ());
  p "deps.frm.all-nohint"
    (Deps.first_run_message ~path:(Some deps_all) ~hint:false ());
  p "deps.frm.empty" (Deps.first_run_message ~path:(Some "") ());
  deps_log := [];
  ignore
    (Deps.first_run_message ~path:(Some path12)
       ~getenv:(Some (deps_logging_getenv [])) ());
  pi "deps.frm.getenv-calls" (List.length !deps_log);
  let flip_frm label first_bad =
    let ff_calls = ref 0 in
    let getenv name =
      if name = "OPENCODE_FFMPEG_PATH" then begin
        incr ff_calls;
        if !ff_calls = 5 then
          Some (if first_bad then deps_j deps_fix "nope" else deps_ff)
        else if !ff_calls = 12 then
          Some (if first_bad then deps_ff else deps_j deps_fix "nope")
        else None
      end
      else None
    in
    p label
      (Deps.first_run_message ~path:(Some deps_all)
         ~getenv:(Some getenv) ());
    pi (label ^ ".ff-calls") !ff_calls
  in
  flip_frm "deps.frm.flip-ok-bad" false;
  flip_frm "deps.frm.flip-bad-ok" true;
  (* first_run *)
  let state1 = deps_j deps_fix "state1/nested/deep" in
  deps_po "deps.first.fresh"
    (Deps.first_run ~path:(Some deps_all) ~state_dir:state1 ());
  deps_marker_state "deps.first.fresh" state1;
  p "deps.first.marker-contents"
    (deps_read_file (Deps.marker_path state1));
  pi "deps.first.state-perm"
    ((Unix.stat state1).Unix.st_perm land 0o777);
  deps_log := [];
  deps_po "deps.first.second"
    (Deps.first_run ~path:(Some deps_all)
       ~getenv:(Some (deps_logging_getenv [])) ~state_dir:state1 ());
  pi "deps.first.second-getenv-calls" (List.length !deps_log);
  let state_file = deps_j deps_fix "state_file" in
  deps_plain state_file;
  deps_po "deps.first.state-file"
    (Deps.first_run ~path:(Some deps_all) ~state_dir:state_file ());
  deps_po "deps.first.state-under-file"
    (Deps.first_run ~path:(Some deps_all)
       ~state_dir:(deps_j state_file "sub") ());
  let state_marker_dir = deps_j deps_fix "state_marker_dir" in
  deps_mkdir_p (Deps.marker_path state_marker_dir);
  deps_po "deps.first.marker-dir"
    (Deps.first_run ~path:(Some deps_all) ~state_dir:state_marker_dir ());
  deps_po "deps.first.state-empty"
    (Deps.first_run ~path:(Some deps_all) ~state_dir:"" ());
  pb "deps.first.empty-marker" (Sys.file_exists (deps_j deps_scratch "deps-checked"));
  Sys.remove (deps_j deps_scratch "deps-checked");
  deps_po "deps.first.state-dot"
    (Deps.first_run ~path:(Some deps_all) ~state_dir:"." ());
  pb "deps.first.dot-marker" (Sys.file_exists (deps_j deps_scratch "deps-checked"));
  Sys.remove (deps_j deps_scratch "deps-checked");
  let state_raise = deps_j deps_fix "state_raise" in
  deps_try "deps.first.getenv-raise" (fun () ->
      match
        Deps.first_run ~path:(Some deps_all)
          ~getenv:(Some (fun _ -> failwith "boom-getenv"))
          ~state_dir:state_raise ()
      with
      | None -> "None"
      | Some msg -> "Some:" ^ msg);
  deps_marker_state "deps.first.getenv-raise" state_raise;
  (* run_install *)
  Unix.putenv "PATH" "/usr/bin:/bin";
  pi "deps.run.empty" (Deps.run_install []);
  pi "deps.run.true" (Deps.run_install [ "/bin/true" ]);
  pi "deps.run.false" (Deps.run_install [ "/bin/false" ]);
  pi "deps.run.exit42" (Deps.run_install [ "/bin/sh"; "-c"; "exit 42" ]);
  pi "deps.run.signal"
    (Deps.run_install [ "/bin/sh"; "-c"; "kill -TERM $$" ]);
  pi "deps.run.missing-abs" (Deps.run_install [ "/nope/x" ]);
  pi "deps.run.missing-bare" (Deps.run_install [ "nope-tool-xyz" ]);
  pi "deps.run.bare-true" (Deps.run_install [ "true" ]);
  pi "deps.run.empty-prog" (Deps.run_install [ "" ]);
  pi "deps.run.null-arg" (Deps.run_install [ "/bin/true"; "a\x00b" ]);
  pi "deps.run.null-prog" (Deps.run_install [ "/bin/tr\x00ue" ]);
  Unix.putenv "PATH" deps_scratch;
  (* gate *)
  let gate_case label ~path ~state_dir ~interactive ~answers ~run_code
      ?(euid = 1000) ?(run_effect = false) ?getenv () =
    let writes = ref [] in
    let reads = ref 0 in
    let runs = ref [] in
    let queue = ref answers in
    let result =
      Deps.gate ~path:(Some path) ?getenv ~state_dir ~interactive
        ~read_line:(fun () ->
          incr reads;
          match !queue with
          | [] -> None
          | a :: rest ->
              queue := rest;
              a)
        ~write:(fun s -> writes := !writes @ [ s ])
        ~run_command:(fun argv ->
          runs := !runs @ [ argv ];
          if run_effect then
            List.iter
              (fun t -> deps_exec (deps_j path t))
              [ "sqlite3"; "curl"; "zstd"; "gzip"; "ffmpeg"; "git";
                "openssl"; "rg" ];
          run_code)
        ~euid ()
    in
    p label (deps_check_str (result.exit_code, result.message));
    pi (label ^ ".reads") !reads;
    List.iteri
      (fun i w -> p (Printf.sprintf "%s.write%d" label i) w)
      !writes;
    (match !runs with
     | [] -> p (label ^ ".run") "None"
     | argv :: _ -> p (label ^ ".run") (String.concat "\x1f" argv));
    deps_marker_state label state_dir
  in
  let gate_missing = deps_j deps_fix "gate_missing" in
  gate_case "deps.gate.first-yes0" ~path:gate_missing
    ~state_dir:(deps_j deps_fix "gstate1") ~interactive:true
    ~answers:[ Some "y" ] ~run_code:0 ();
  gate_case "deps.gate.first-yes7" ~path:gate_missing
    ~state_dir:(deps_j deps_fix "gstate2") ~interactive:true
    ~answers:[ Some "yes" ] ~run_code:7 ();
  gate_case "deps.gate.first-no" ~path:gate_missing
    ~state_dir:(deps_j deps_fix "gstate3") ~interactive:true
    ~answers:[ Some "n" ] ~run_code:0 ();
  gate_case "deps.gate.first-eof" ~path:gate_missing
    ~state_dir:(deps_j deps_fix "gstate4") ~interactive:true ~answers:[]
    ~run_code:0 ();
  gate_case "deps.gate.first-noninteractive" ~path:gate_missing
    ~state_dir:(deps_j deps_fix "gstate5") ~interactive:false
    ~answers:[ Some "y" ] ~run_code:0 ();
  gate_case "deps.gate.later-required" ~path:gate_missing
    ~state_dir:(deps_j deps_fix "gstate1") ~interactive:true
    ~answers:[ Some "y" ] ~run_code:0 ();
  gate_case "deps.gate.later-noninteractive" ~path:gate_missing
    ~state_dir:(deps_j deps_fix "gstate1") ~interactive:false
    ~answers:[ Some "y" ] ~run_code:0 ();
  let gate_opt = deps_j deps_fix "gate_opt" in
  gate_case "deps.gate.first-optional" ~path:gate_opt
    ~state_dir:(deps_j deps_fix "gstate6") ~interactive:true
    ~answers:[ Some "y" ] ~run_code:0 ();
  gate_case "deps.gate.later-optional" ~path:gate_opt
    ~state_dir:(deps_j deps_fix "gstate6") ~interactive:true
    ~answers:[ Some "y" ] ~run_code:0 ();
  gate_case "deps.gate.first-all" ~path:deps_all
    ~state_dir:(deps_j deps_fix "gstate7") ~interactive:true
    ~answers:[ Some "y" ] ~run_code:0 ();
  gate_case "deps.gate.first-no-manager" ~path:(deps_j deps_fix "mgr_none")
    ~state_dir:(deps_j deps_fix "gstate8") ~interactive:true
    ~answers:[ Some "y" ] ~run_code:0 ();
  gate_case "deps.gate.first-nosudo" ~path:(deps_j deps_fix "gate_nosudo")
    ~state_dir:(deps_j deps_fix "gstate9") ~interactive:true
    ~answers:[ Some "y" ] ~run_code:0 ();
  gate_case "deps.gate.first-root" ~path:(deps_j deps_fix "gate_nosudo")
    ~state_dir:(deps_j deps_fix "gstate10") ~interactive:true
    ~answers:[ Some "y" ] ~run_code:0 ~euid:0 ();
  gate_case "deps.gate.first-brew" ~path:(deps_j deps_fix "gate_brew")
    ~state_dir:(deps_j deps_fix "gstate11") ~interactive:true
    ~answers:[ Some "y" ] ~run_code:0 ();
  gate_case "deps.gate.install-fixes" ~path:(deps_j deps_fix "gate_fix")
    ~state_dir:(deps_j deps_fix "gstate_fix") ~interactive:true
    ~answers:[ Some "y" ] ~run_code:0 ~run_effect:true ();
  let gate_count label =
    deps_log := [];
    let result =
      Deps.gate ~path:(Some gate_missing)
        ~getenv:(Some (deps_logging_getenv []))
        ~state_dir:(deps_j deps_fix "gstate12") ~interactive:false
        ~read_line:(fun () -> None) ~write:(fun _ -> ())
        ~run_command:(fun _ -> 0) ~euid:0 ()
    in
    p label (deps_check_str (result.exit_code, result.message));
    pi (label ^ ".getenv-calls") (List.length !deps_log)
  in
  gate_count "deps.gate.count-first";
  gate_count "deps.gate.count-later";
  (* exceptions *)
  deps_try "deps.exc.getenv" (fun () ->
      match
        Deps.find_tool ~path:(Some path12)
          ~getenv:(Some (fun _ -> failwith "boom")) "curl"
      with
      | None -> "None"
      | Some s -> "Some:" ^ s);
  let gate_raise label state_dir ~read_line ~write ~run_command ?getenv () =
    deps_try label (fun () ->
        let result =
          Deps.gate ~path:(Some gate_missing) ?getenv ~state_dir
            ~interactive:true ~read_line ~write ~run_command ~euid:0 ()
        in
        deps_check_str (result.exit_code, result.message));
    deps_marker_state label state_dir
  in
  gate_raise "deps.exc.gate-read" (deps_j deps_fix "gstate13")
    ~read_line:(fun () -> failwith "boom-read")
    ~write:(fun _ -> ()) ~run_command:(fun _ -> 0) ();
  gate_raise "deps.exc.gate-run" (deps_j deps_fix "gstate14")
    ~read_line:(fun () -> Some "y") ~write:(fun _ -> ())
    ~run_command:(fun _ -> failwith "boom-run") ();
  let write_calls = ref 0 in
  gate_raise "deps.exc.gate-write" (deps_j deps_fix "gstate15")
    ~read_line:(fun () -> None)
    ~write:(fun _ ->
      incr write_calls;
      failwith "boom-write")
    ~run_command:(fun _ -> 0) ();
  pi "deps.exc.gate-write.calls" !write_calls;
  gate_raise "deps.exc.gate-getenv" (deps_j deps_fix "gstate16")
    ~read_line:(fun () -> Some "y") ~write:(fun _ -> ())
    ~run_command:(fun _ -> 0)
    ~getenv:(Some (fun _ -> failwith "boom-gate-getenv")) ();
  Sys.chdir saved_cwd;
  (match saved_path with Some v -> Unix.putenv "PATH" v | None -> ());
  (match saved_ff with
   | Some v -> Unix.putenv "OPENCODE_FFMPEG_PATH" v
   | None -> Unix.putenv "OPENCODE_FFMPEG_PATH" "");
  (match saved_rg with
   | Some v -> Unix.putenv "OPENCODE_RIPGREP_PATH" v
   | None -> Unix.putenv "OPENCODE_RIPGREP_PATH" "");
  ignore (Unix.umask saved_umask)
