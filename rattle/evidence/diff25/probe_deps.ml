(* Probe for lib/deps.ml (oracle verbatim deps.ml +
   which_util.ml in this dir). Real FS fixture in a temp
   dir; Sys env manipulated via Unix.putenv (probe process
   only). Prints %S-quoted results. *)

let root = Filename.temp_dir "deps_probe" ""
let j = Filename.concat
let d1 = j root "d1"
let d2 = j root "d2"
let bin = j root "bin"

let mkdir_p dir =
  let rec go d =
    if d <> "" && d <> "." && not (Sys.file_exists d) then begin
      go (Filename.dirname d);
      try Unix.mkdir d 0o755 with Unix.Unix_error (Unix.EEXIST, _, _) -> ()
    end
  in
  go dir

let write_file path contents perm =
  mkdir_p (Filename.dirname path);
  let oc = open_out path in
  output_string oc contents;
  close_out oc;
  Unix.chmod path perm

let exec_file path = write_file path "#!/bin/sh\nexit 0\n" 0o755
let plain_file path = write_file path "x\n" 0o644

let show_opt = function None -> "None" | Some s -> Printf.sprintf "Some %S" s
let show_list xs = "[" ^ String.concat "; " (List.map (Printf.sprintf "%S") xs) ^ "]"

let p label value = Printf.printf "%s = %s\n" label value
let ps label s = p label (Printf.sprintf "%S" s)
let po label o = p label (show_opt o)
let pb label b = p label (string_of_bool b)
let pi label i = p label (string_of_int i)
let pl label xs = p label (show_list xs)

let dep_name (d : Deps.dep) =
  Printf.sprintf "%s|%s|%b" d.name d.purpose d.required

let getenv_of pairs name = List.assoc_opt name pairs

let log = ref []
let logging_getenv pairs name =
  log := !log @ [ name ];
  List.assoc_opt name pairs

let () =
  Printf.printf "root = %S\n" root;
  (* fixture *)
  List.iter mkdir_p [ d1; d2; bin ];
  exec_file (j d1 "sqlite3");
  exec_file (j d1 "curl");
  exec_file (j d2 "sqlite3");
  exec_file (j d2 "git");
  plain_file (j d1 "zstd");
  mkdir_p (j d1 "gzip");
  exec_file (j bin "ffmpeg");
  exec_file (j bin "rg");
  Unix.symlink (j d1 "sqlite3") (j d1 "openssl");
  Unix.symlink (j root "nope") (j d1 "dangling");
  Unix.symlink d2 (j d1 "dirlink");
  exec_file (j root "override_ffmpeg");
  plain_file (j root "override_plain");
  mkdir_p (j root "override_dir");
  exec_file (j root "override_rg");

  (* tables *)
  pl "required_deps" (List.map dep_name Deps.required_deps);
  pl "optional_deps" (List.map dep_name Deps.optional_deps);
  List.iter
    (fun n -> po ("env_override " ^ Printf.sprintf "%S" n) (Deps.env_override n))
    [ "rg"; "ffmpeg"; "RG"; "FFmpeg"; ""; "rg "; "sqlite3"; "curl" ];

  (* find_tool: PATH order, bin append, file kinds *)
  let path12 = d1 ^ ":" ^ d2 in
  po "find sqlite3 d1:d2" (Deps.find_tool ~path:(Some path12) "sqlite3");
  po "find sqlite3 d2:d1" (Deps.find_tool ~path:(Some (d2 ^ ":" ^ d1)) "sqlite3");
  po "find git d1:d2" (Deps.find_tool ~path:(Some path12) "git");
  po "find zstd plain-file" (Deps.find_tool ~path:(Some path12) "zstd");
  po "find gzip dir" (Deps.find_tool ~path:(Some path12) "gzip");
  po "find openssl symlink-exec" (Deps.find_tool ~path:(Some path12) "openssl");
  po "find dangling symlink" (Deps.find_tool ~path:(Some path12) "dangling");
  po "find dirlink symlink-dir" (Deps.find_tool ~path:(Some path12) "dirlink");
  po "find ffmpeg path-only" (Deps.find_tool ~path:(Some path12) "ffmpeg");
  po "find ffmpeg path+bin" (Deps.find_tool ~path:(Some path12) ~bin:(Some bin) "ffmpeg");
  po "find rg path+bin" (Deps.find_tool ~path:(Some path12) ~bin:(Some bin) "rg");
  po "find ffmpeg empty-path+bin"
    (Deps.find_tool ~path:(Some "") ~bin:(Some bin) "ffmpeg");
  po "find ffmpeg empty-path empty-bin"
    (Deps.find_tool ~path:(Some "") ~bin:(Some "") "ffmpeg");
  po "find ffmpeg path empty-bin"
    (Deps.find_tool ~path:(Some path12) ~bin:(Some "") "ffmpeg");
  po "find slash-name" (Deps.find_tool ~path:(Some d2) (j d1 "sqlite3"));
  po "find slash-nonexec" (Deps.find_tool ~path:(Some path12) (j d1 "zstd"));
  po "find empty-name" (Deps.find_tool ~path:(Some path12) "");
  po "find dotdot-name" (Deps.find_tool ~path:(Some path12) "..");
  pb "present curl" (Deps.present ~path:(Some path12) "curl");
  pb "present zstd" (Deps.present ~path:(Some path12) "zstd");
  po "find_in_path git" (Deps.find_in_path ~path:(Some path12) "git");

  (* getenv defaulting: path Some + no getenv => overrides ignored;
     path Some + getenv Some => honored; path None + getenv Some =>
     which still uses Sys PATH; path None + no getenv => Sys env *)
  let ff = j root "override_ffmpeg" in
  let rgov = j root "override_rg" in
  Unix.putenv "PATH" d2;
  Unix.putenv "OPENCODE_FFMPEG_PATH" ff;
  Unix.putenv "OPENCODE_RIPGREP_PATH" rgov;
  po "find ffmpeg path=Some getenv=default(sys set)"
    (Deps.find_tool ~path:(Some path12) "ffmpeg");
  po "find ffmpeg path=Some getenv=Some"
    (Deps.find_tool ~path:(Some path12)
       ~getenv:(Some (getenv_of [ ("OPENCODE_FFMPEG_PATH", ff) ])) "ffmpeg");
  po "find git path=None getenv=Some(empty) sysPATH=d2"
    (Deps.find_tool ~getenv:(Some (getenv_of [])) "git");
  po "find curl path=None getenv=Some(empty) sysPATH=d2"
    (Deps.find_tool ~getenv:(Some (getenv_of [])) "curl");
  po "find ffmpeg path=None getenv=default sys override"
    (Deps.find_tool "ffmpeg");
  po "find rg path=None getenv=default sys override"
    (Deps.find_tool "rg");
  Unix.putenv "OPENCODE_FFMPEG_PATH" "";
  Unix.putenv "OPENCODE_RIPGREP_PATH" "";
  po "find ffmpeg sys override empty, sysPATH=d2" (Deps.find_tool "ffmpeg");

  (* ffmpeg authoritative override *)
  let ff_env v = Some (getenv_of [ ("OPENCODE_FFMPEG_PATH", v) ]) in
  po "ffmpeg override exec, PATH has bin too"
    (Deps.find_tool ~path:(Some bin) ~getenv:(ff_env ff) "ffmpeg");
  po "ffmpeg override plain, PATH has ffmpeg"
    (Deps.find_tool ~path:(Some bin) ~getenv:(ff_env (j root "override_plain")) "ffmpeg");
  po "ffmpeg override dir, PATH has ffmpeg"
    (Deps.find_tool ~path:(Some bin) ~getenv:(ff_env (j root "override_dir")) "ffmpeg");
  po "ffmpeg override missing, PATH has ffmpeg"
    (Deps.find_tool ~path:(Some bin) ~getenv:(ff_env (j root "nope")) "ffmpeg");
  po "ffmpeg override empty, PATH has ffmpeg"
    (Deps.find_tool ~path:(Some bin) ~getenv:(ff_env "") "ffmpeg");
  po "ffmpeg override relative exec name"
    (Deps.find_tool ~path:(Some bin) ~getenv:(ff_env "ffmpeg") "ffmpeg");
  (* stateful getenv: second consult after which fails *)
  let calls = ref 0 in
  let flip_ffmpeg name =
    incr calls;
    if name = "OPENCODE_FFMPEG_PATH" && !calls >= 2 then Some ff else None
  in
  po "ffmpeg getenv None-then-exec, PATH empty"
    (Deps.find_tool ~path:(Some "") ~getenv:(Some flip_ffmpeg) "ffmpeg");
  pi "ffmpeg flip getenv calls" !calls;
  let calls2 = ref 0 in
  let flip_ffmpeg2 name =
    incr calls2;
    if name = "OPENCODE_FFMPEG_PATH" && !calls2 >= 2 then Some ff else Some ""
  in
  po "ffmpeg getenv empty-then-exec, PATH empty"
    (Deps.find_tool ~path:(Some "") ~getenv:(Some flip_ffmpeg2) "ffmpeg");
  pi "ffmpeg flip2 getenv calls" !calls2;
  let calls3 = ref 0 in
  let bad_ffmpeg name =
    incr calls3;
    if name = "OPENCODE_FFMPEG_PATH" then Some (j root "nope") else None
  in
  po "ffmpeg override bad authoritative calls"
    (Deps.find_tool ~path:(Some bin) ~getenv:(Some bad_ffmpeg) "ffmpeg");
  pi "ffmpeg bad getenv calls" !calls3;

  (* rg override fallthrough + downloaded *)
  let rg_env v =
    Some (getenv_of [ ("OPENCODE_RIPGREP_PATH", v) ])
  in
  po "rg PATH wins over override"
    (Deps.find_tool ~path:(Some bin) ~getenv:(rg_env rgov) "rg");
  po "rg override exec PATH empty"
    (Deps.find_tool ~path:(Some "") ~getenv:(rg_env rgov) "rg");
  po "rg override plain no bin"
    (Deps.find_tool ~path:(Some "") ~getenv:(rg_env (j root "override_plain")) "rg");
  po "rg override empty no bin"
    (Deps.find_tool ~path:(Some "") ~getenv:(rg_env "") "rg");
  (* downloaded fixture: bin2/ripgrep/<ver>/rg *)
  let bin2 = j root "bin2" in
  exec_file (j bin2 "ripgrep/2.0/rg");
  exec_file (j bin2 "ripgrep/10.0/rg");
  plain_file (j bin2 "ripgrep/1.0/rg");
  plain_file (j bin2 "ripgrep/README");
  mkdir_p (j bin2 "ripgrep/0.5/rg");
  po "rg downloaded sorted-first-exec"
    (Deps.find_tool ~path:(Some "") ~bin:(Some bin2) "rg");
  exec_file (j bin2 "ripgrep/16.0.0/rg");
  po "rg downloaded 16.0.0 preferred"
    (Deps.find_tool ~path:(Some "") ~bin:(Some bin2) "rg");
  plain_file (j bin2 "ripgrep/16.0.0/rg");
  po "rg downloaded 16.0.0 plain falls to sorted"
    (Deps.find_tool ~path:(Some "") ~bin:(Some bin2) "rg");
  po "rg override bad falls to downloaded"
    (Deps.find_tool ~path:(Some "") ~bin:(Some bin2)
       ~getenv:(rg_env (j root "nope")) "rg");
  po "rg downloaded bin missing"
    (Deps.find_tool ~path:(Some "") ~bin:(Some (j root "nobin")) "rg");
  let binfile = j root "binfile" in
  plain_file binfile;
  po "rg downloaded bin is file"
    (Deps.find_tool ~path:(Some "") ~bin:(Some binfile) "rg");
  let bin3 = j root "bin3" in
  plain_file (j bin3 "ripgrep");
  po "rg downloaded ripgrep is file"
    (Deps.find_tool ~path:(Some "") ~bin:(Some bin3) "rg");
  po "downloaded_rg direct bin2" (Deps.downloaded_rg bin2);
  po "downloaded_rg empty bin (cwd)" (Deps.downloaded_rg "");
  po "curl override env ignored"
    (Deps.find_tool ~path:(Some "")
       ~getenv:(Some (getenv_of [ ("OPENCODE_FFMPEG_PATH", ff) ])) "curl");

  (* getenv consultation order / short-circuit *)
  let probe_log label name path pairs =
    log := [];
    let r = Deps.find_tool ~path:(Some path) ~getenv:(Some (logging_getenv pairs)) name in
    po label r;
    pl (label ^ " getenv-log") !log
  in
  probe_log "log sqlite3 found" "sqlite3" path12 [];
  probe_log "log curl missing" "curl" "" [];
  probe_log "log rg missing no override" "rg" "" [];
  probe_log "log rg found in PATH" "rg" bin [ ("OPENCODE_RIPGREP_PATH", rgov) ];
  probe_log "log ffmpeg found in PATH" "ffmpeg" bin [];
  probe_log "log ffmpeg missing" "ffmpeg" "" [];

  (* missing: order, duplicates, custom deps *)
  let custom : Deps.dep list =
    [
      { name = "git"; purpose = "g"; required = false };
      { name = "zstd"; purpose = "z"; required = true };
      { name = "git"; purpose = "g2"; required = false };
      { name = "curl"; purpose = "c"; required = false };
    ]
  in
  pl "missing custom"
    (List.map dep_name (Deps.missing ~path:(Some path12) custom));
  pl "missing empty list" (List.map dep_name (Deps.missing ~path:(Some path12) []));
  pl "missing_all path12+bin"
    (List.map dep_name (Deps.missing_all ~path:(Some path12) ~bin:(Some bin) ()));
  pl "missing_all empty path"
    (List.map dep_name (Deps.missing_all ~path:(Some "") ()));

  (* managers *)
  let mgr_dir name tools =
    let dir = j root name in
    mkdir_p dir;
    List.iter (fun t -> exec_file (j dir t)) tools;
    dir
  in
  let mgr_name = function
    | None -> "None"
    | Some Deps.Apt -> "Apt"
    | Some Deps.Brew -> "Brew"
    | Some Deps.Pacman -> "Pacman"
    | Some Deps.Dnf -> "Dnf"
  in
  let detect label dir = p label (mgr_name (Deps.detect_manager ~path:(Some dir) ())) in
  detect "detect all" (mgr_dir "mgr_all" [ "apt-get"; "brew"; "pacman"; "dnf" ]);
  detect "detect brew+pacman+dnf" (mgr_dir "mgr_bpd" [ "brew"; "pacman"; "dnf" ]);
  detect "detect pacman+dnf" (mgr_dir "mgr_pd" [ "pacman"; "dnf" ]);
  detect "detect dnf" (mgr_dir "mgr_d" [ "dnf" ]);
  detect "detect none" (mgr_dir "mgr_none" []);
  let apt_plain = j root "mgr_aptplain" in
  plain_file (j apt_plain "apt-get");
  exec_file (j apt_plain "brew");
  detect "detect apt-get plain falls to brew" apt_plain;
  Unix.putenv "PATH" (j root "mgr_pd");
  p "detect path=None sysPATH" (mgr_name (Deps.detect_manager ()));
  detect "detect empty path" "";

  (* package_name / install_hint / install_argv *)
  List.iter
    (fun (m, mn) ->
      List.iter
        (fun n -> ps (Printf.sprintf "package %s %S" mn n) (Deps.package_name m n))
        [ "rg"; "sqlite3"; "curl"; ""; "ripgrep"; "sqlite" ])
    [ (Deps.Apt, "Apt"); (Deps.Brew, "Brew"); (Deps.Pacman, "Pacman"); (Deps.Dnf, "Dnf") ];
  let hint label dir names = ps label (Deps.install_hint ~path:(Some dir) names) in
  hint "hint apt" (j root "mgr_all") [ "sqlite3"; "rg"; "curl" ];
  hint "hint brew" (j root "mgr_bpd") [ "sqlite3"; "rg" ];
  hint "hint pacman" (j root "mgr_pd") [ "sqlite3"; "rg" ];
  hint "hint dnf" (j root "mgr_d") [ "sqlite3"; "rg" ];
  hint "hint none raw names" (j root "mgr_none") [ "sqlite3"; "rg" ];
  hint "hint apt empty" (j root "mgr_all") [];
  hint "hint none empty" (j root "mgr_none") [];
  hint "hint apt dup" (j root "mgr_all") [ "rg"; "rg" ];
  let sudo_dir = mgr_dir "mgr_sudo" [ "apt-get"; "brew"; "pacman"; "dnf"; "sudo" ] in
  let argv label path euid m names =
    p label
      (match Deps.install_argv ~path:(Some path) ~euid m names with
       | None -> "None"
       | Some xs -> show_list xs)
  in
  argv "argv apt root" sudo_dir 0 Deps.Apt [ "sqlite3"; "rg" ];
  argv "argv apt euid1000 sudo" sudo_dir 1000 Deps.Apt [ "sqlite3"; "rg" ];
  argv "argv apt euid1000 nosudo" (j root "mgr_all") 1000 Deps.Apt [ "sqlite3" ];
  argv "argv brew euid1000 nosudo" (j root "mgr_all") 1000 Deps.Brew [ "sqlite3"; "rg" ];
  argv "argv pacman euid-1 sudo" sudo_dir (-1) Deps.Pacman [ "curl" ];
  argv "argv dnf root empty" sudo_dir 0 Deps.Dnf [];
  argv "argv apt euid1000 empty nosudo" (j root "mgr_all") 1000 Deps.Apt [];

  (* check *)
  let all_dir = j root "all_tools" in
  List.iter
    (fun t -> exec_file (j all_dir t))
    [ "sqlite3"; "curl"; "zstd"; "gzip"; "ffmpeg"; "git"; "openssl"; "rg"; "apt-get" ];
  let check label ?path ?bin ?getenv () =
    let code, msg = Deps.check ?path ?bin ?getenv () in
    p label
      (Printf.sprintf "(%s, %S)"
         (match code with None -> "None" | Some c -> "Some " ^ string_of_int c)
         msg)
  in
  check "check all present" ~path:(Some all_dir) ();
  check "check optional missing subset" ~path:(Some path12) ();
  check "check required missing apt in path" ~path:(Some (j root "mgr_all")) ();
  check "check required missing no manager" ~path:(Some (j root "mgr_none")) ();
  check "check required missing brew" ~path:(Some (j root "mgr_bpd")) ();
  check "check empty path" ~path:(Some "") ();
  check "check sqlite via bin optional missing"
    ~path:(Some "") ~bin:(Some d1) ();
  check "check ffmpeg+rg via override"
    ~path:(Some d1)
    ~getenv:
      (Some
         (getenv_of
            [ ("OPENCODE_FFMPEG_PATH", ff); ("OPENCODE_RIPGREP_PATH", rgov) ]))
    ();

  (* marker_path *)
  List.iter
    (fun s -> ps (Printf.sprintf "marker_path %S" s) (Deps.marker_path s))
    [ ""; "."; "/"; "a"; "a/"; "a//"; "a/b" ];

  (* first_run_message *)
  ps "frm all present"
    (Deps.first_run_message ~path:(Some all_dir) ());
  ps "frm some missing hint"
    (Deps.first_run_message ~path:(Some path12) ~bin:(Some bin) ());
  ps "frm some missing nohint"
    (Deps.first_run_message ~path:(Some path12) ~bin:(Some bin) ~hint:false ());
  ps "frm all present nohint"
    (Deps.first_run_message ~path:(Some all_dir) ~hint:false ());
  ps "frm empty path hint apt absent"
    (Deps.first_run_message ~path:(Some "") ());
  (* double-pass counting via getenv log *)
  log := [];
  ignore
    (Deps.first_run_message ~path:(Some path12)
       ~getenv:(Some (logging_getenv [])) ());
  pi "frm getenv calls (2 passes)" (List.length !log);
  pl "frm getenv log" !log;
  (* stateful flip between passes: ffmpeg override exec in
     pass1 (missing_names) then bad in pass2 (line label) *)
  let ff_calls = ref 0 in
  let flip2 name =
    if name = "OPENCODE_FFMPEG_PATH" then begin
      incr ff_calls;
      (* missing pass first (ffmpeg = 5th FFMPEG consult);
         then @ evaluates right-to-left: optional lines
         before required line, ffmpeg line = 12th consult *)
      if !ff_calls = 5 then Some ff
      else if !ff_calls = 12 then Some (j root "nope")
      else None
    end
    else None
  in
  ps "frm flip ffmpeg pass1-ok pass2-bad"
    (Deps.first_run_message ~path:(Some all_dir) ~getenv:(Some flip2) ());
  pi "frm flip ff_calls total" !ff_calls;
  let ff_calls_b = ref 0 in
  let flip2b name =
    if name = "OPENCODE_FFMPEG_PATH" then begin
      incr ff_calls_b;
      if !ff_calls_b = 5 then Some (j root "nope")
      else if !ff_calls_b = 12 then Some ff
      else None
    end
    else None
  in
  ps "frm flip ffmpeg pass1-bad pass2-ok"
    (Deps.first_run_message ~path:(Some all_dir) ~getenv:(Some flip2b) ());

  (* first_run *)
  let state1 = j root "state1/nested/deep" in
  (match Deps.first_run ~path:(Some all_dir) ~state_dir:state1 () with
   | None -> p "first_run fresh" "None"
   | Some msg -> ps "first_run fresh" msg);
  pb "first_run marker exists" (Sys.file_exists (Deps.marker_path state1));
  let ic = open_in (Deps.marker_path state1) in
  let contents = really_input_string ic (in_channel_length ic) in
  close_in ic;
  ps "first_run marker contents" contents;
  log := [];
  (match
     Deps.first_run ~path:(Some all_dir)
       ~getenv:(Some (logging_getenv [])) ~state_dir:state1 ()
   with
   | None -> p "first_run second" "None"
   | Some msg -> ps "first_run second" msg);
  pi "first_run second getenv calls" (List.length !log);
  let state_file = j root "state_file" in
  plain_file state_file;
  (match Deps.first_run ~path:(Some all_dir) ~state_dir:state_file () with
   | None -> p "first_run state is file" "None"
   | Some msg -> ps "first_run state is file" msg);
  let state_under_file = j state_file "sub" in
  (match Deps.first_run ~path:(Some all_dir) ~state_dir:state_under_file () with
   | None -> p "first_run state under file" "None"
   | Some msg -> ps "first_run state under file" msg);
  let state_marker_dir = j root "state_marker_dir" in
  mkdir_p (Deps.marker_path state_marker_dir);
  (match Deps.first_run ~path:(Some all_dir) ~state_dir:state_marker_dir () with
   | None -> p "first_run marker is dir" "None"
   | Some msg -> ps "first_run marker is dir" msg);
  (* state_dir "" and "." in a scratch cwd *)
  let scratch = j root "scratch" in
  mkdir_p scratch;
  let cwd = Sys.getcwd () in
  Sys.chdir scratch;
  (match Deps.first_run ~path:(Some all_dir) ~state_dir:"" () with
   | None -> p "first_run state empty" "None"
   | Some msg -> ps "first_run state empty" msg);
  pb "first_run empty marker in cwd" (Sys.file_exists (j scratch "deps-checked"));
  Sys.remove (j scratch "deps-checked");
  (match Deps.first_run ~path:(Some all_dir) ~state_dir:"." () with
   | None -> p "first_run state dot" "None"
   | Some msg -> ps "first_run state dot" msg);
  pb "first_run dot marker in cwd" (Sys.file_exists (j scratch "deps-checked"));
  Sys.chdir cwd;
  (* getenv raising in message: marker already written *)
  let state_raise = j root "state_raise" in
  (match
     Deps.first_run ~path:(Some all_dir)
       ~getenv:(Some (fun _ -> failwith "boom-getenv"))
       ~state_dir:state_raise ()
   with
   | _ -> p "first_run getenv raise" "no-raise"
   | exception e -> ps "first_run getenv raise" (Printexc.to_string e));
  pb "first_run raise marker written"
    (Sys.file_exists (Deps.marker_path state_raise));

  (* missing_list_message / yes_answer *)
  ps "mlm empty" (Deps.missing_list_message []);
  ps "mlm two"
    (Deps.missing_list_message
       [
         { Deps.name = "sqlite3"; purpose = "db"; required = true };
         { Deps.name = "rg"; purpose = "grep"; required = false };
       ]);
  List.iter
    (fun a ->
      pb
        (Printf.sprintf "yes_answer %s"
           (match a with None -> "None" | Some s -> Printf.sprintf "Some %S" s))
        (Deps.yes_answer a))
    [
      None; Some ""; Some "y"; Some "Y"; Some "yes"; Some "YES"; Some " Yes ";
      Some "\ty\r\n"; Some "\x0cy\x0c"; Some "yeah"; Some "y e s"; Some "n";
      Some "yes please"; Some "\xc2\xa0y"; Some "y\x00"; Some "\x0by\x0b";
    ];

  (* run_install *)
  Unix.putenv "PATH" "/usr/bin:/bin";
  pi "run_install []" (Deps.run_install []);
  pi "run_install /bin/true" (Deps.run_install [ "/bin/true" ]);
  pi "run_install /bin/false" (Deps.run_install [ "/bin/false" ]);
  pi "run_install sh exit42"
    (Deps.run_install [ "/bin/sh"; "-c"; "exit 42" ]);
  pi "run_install sh signal"
    (Deps.run_install [ "/bin/sh"; "-c"; "kill -TERM $$" ]);
  pi "run_install missing abs" (Deps.run_install [ "/nope/x" ]);
  pi "run_install missing bare" (Deps.run_install [ "nope-tool-xyz" ]);
  pi "run_install bare true PATH" (Deps.run_install [ "true" ]);
  pi "run_install empty prog" (Deps.run_install [ "" ]);
  (match Deps.run_install [ "/bin/true"; "a\x00b" ] with
   | code -> pi "run_install null arg" code
   | exception e -> ps "run_install null arg" (Printexc.to_string e));
  (match Deps.run_install [ "/bin/tr\x00ue" ] with
   | code -> pi "run_install null prog" code
   | exception e -> ps "run_install null prog" (Printexc.to_string e));

  (* gate *)
  let gate_case label ~path ~state_dir ~interactive ~answers ~run_code
      ?(euid = 1000) ?getenv () =
    let writes = ref [] in
    let reads = ref 0 in
    let runs = ref [] in
    let answer_queue = ref answers in
    let read_line () =
      incr reads;
      match !answer_queue with
      | [] -> None
      | a :: rest ->
          answer_queue := rest;
          a
    in
    let result =
      Deps.gate ~path:(Some path) ?getenv ~state_dir ~interactive ~read_line
        ~write:(fun s -> writes := !writes @ [ s ])
        ~run_command:(fun argv ->
          runs := !runs @ [ argv ];
          run_code)
        ~euid ()
    in
    p label
      (Printf.sprintf "exit=%s msg=%S reads=%d"
         (match result.exit_code with
          | None -> "None"
          | Some c -> "Some " ^ string_of_int c)
         result.message !reads);
    List.iteri (fun i w -> ps (Printf.sprintf "%s write%d" label i) w) !writes;
    List.iteri
      (fun i argv -> pl (Printf.sprintf "%s run%d" label i) argv)
      !runs;
    pb (label ^ " marker") (Sys.file_exists (Deps.marker_path state_dir))
  in
  let gate_path_missing = j root "gate_missing" in
  List.iter
    (fun t -> exec_file (j gate_path_missing t))
    [ "apt-get"; "sudo"; "curl" ];
  (* sqlite3 + most optional missing, apt+sudo present *)
  gate_case "gate first yes run0" ~path:gate_path_missing
    ~state_dir:(j root "gstate1") ~interactive:true
    ~answers:[ Some "y" ] ~run_code:0 ();
  gate_case "gate first yes run7" ~path:gate_path_missing
    ~state_dir:(j root "gstate2") ~interactive:true
    ~answers:[ Some "yes" ] ~run_code:7 ();
  gate_case "gate first no" ~path:gate_path_missing
    ~state_dir:(j root "gstate3") ~interactive:true
    ~answers:[ Some "n" ] ~run_code:0 ();
  gate_case "gate first eof" ~path:gate_path_missing
    ~state_dir:(j root "gstate4") ~interactive:true ~answers:[] ~run_code:0 ();
  gate_case "gate first noninteractive" ~path:gate_path_missing
    ~state_dir:(j root "gstate5") ~interactive:false
    ~answers:[ Some "y" ] ~run_code:0 ();
  (* second run on gstate1: required still missing -> prompt *)
  gate_case "gate later required yes" ~path:gate_path_missing
    ~state_dir:(j root "gstate1") ~interactive:true
    ~answers:[ Some "y" ] ~run_code:0 ();
  gate_case "gate later required noninteractive" ~path:gate_path_missing
    ~state_dir:(j root "gstate1") ~interactive:false
    ~answers:[ Some "y" ] ~run_code:0 ();
  (* optional-only missing *)
  let gate_path_opt = j root "gate_opt" in
  List.iter
    (fun t -> exec_file (j gate_path_opt t))
    [ "sqlite3"; "apt-get"; "sudo" ];
  gate_case "gate first optional-only yes" ~path:gate_path_opt
    ~state_dir:(j root "gstate6") ~interactive:true
    ~answers:[ Some "y" ] ~run_code:0 ();
  gate_case "gate later optional-only" ~path:gate_path_opt
    ~state_dir:(j root "gstate6") ~interactive:true
    ~answers:[ Some "y" ] ~run_code:0 ();
  gate_case "gate first all present" ~path:all_dir
    ~state_dir:(j root "gstate7") ~interactive:true
    ~answers:[ Some "y" ] ~run_code:0 ();
  gate_case "gate first no manager" ~path:(j root "mgr_none")
    ~state_dir:(j root "gstate8") ~interactive:true
    ~answers:[ Some "y" ] ~run_code:0 ();
  let gate_path_nosudo = j root "gate_nosudo" in
  List.iter (fun t -> exec_file (j gate_path_nosudo t)) [ "apt-get" ];
  gate_case "gate first apt nosudo euid1000" ~path:gate_path_nosudo
    ~state_dir:(j root "gstate9") ~interactive:true
    ~answers:[ Some "y" ] ~run_code:0 ();
  gate_case "gate first apt nosudo root" ~path:gate_path_nosudo
    ~state_dir:(j root "gstate10") ~interactive:true
    ~answers:[ Some "y" ] ~run_code:0 ~euid:0 ();
  let gate_path_brew = j root "gate_brew" in
  List.iter (fun t -> exec_file (j gate_path_brew t)) [ "brew" ];
  gate_case "gate first brew euid1000" ~path:gate_path_brew
    ~state_dir:(j root "gstate11") ~interactive:true
    ~answers:[ Some "y" ] ~run_code:0 ();
  (* gate getenv call count on first run (missing_all +
     first_run message + written message + check) *)
  log := [];
  let _ =
    Deps.gate ~path:(Some gate_path_missing)
      ~getenv:(Some (logging_getenv []))
      ~state_dir:(j root "gstate12") ~interactive:false
      ~read_line:(fun () -> None) ~write:(fun _ -> ())
      ~run_command:(fun _ -> 0) ~euid:0 ()
  in
  pi "gate first getenv calls" (List.length !log);
  log := [];
  let _ =
    Deps.gate ~path:(Some gate_path_missing)
      ~getenv:(Some (logging_getenv []))
      ~state_dir:(j root "gstate12") ~interactive:false
      ~read_line:(fun () -> None) ~write:(fun _ -> ())
      ~run_command:(fun _ -> 0) ~euid:0 ()
  in
  pi "gate later getenv calls" (List.length !log);

  (* rg override wins over downloaded; check hint ignores bin *)
  po "rg override wins over downloaded"
    (Deps.find_tool ~path:(Some "") ~bin:(Some bin2) ~getenv:(rg_env rgov) "rg");
  check "check hint ignores bin manager" ~path:(Some (j root "mgr_none"))
    ~bin:(Some (j root "mgr_all")) ();
  log := [];
  ignore (Deps.check ~path:(Some "") ~getenv:(Some (logging_getenv [])) ());
  pi "check getenv calls required-missing" (List.length !log);
  (* gate: install actually fixes tools -> final check passes *)
  let gate_fix_path = j root "gate_fix" in
  List.iter (fun t -> exec_file (j gate_fix_path t)) [ "apt-get"; "sudo" ];
  let fix_writes = ref [] in
  let fix_result =
    Deps.gate ~path:(Some gate_fix_path) ~state_dir:(j root "gstate_fix")
      ~interactive:true ~read_line:(fun () -> Some "y")
      ~write:(fun s -> fix_writes := !fix_writes @ [ s ])
      ~run_command:(fun _argv ->
        List.iter
          (fun t -> exec_file (j gate_fix_path t))
          [ "sqlite3"; "curl"; "zstd"; "gzip"; "ffmpeg"; "git"; "openssl"; "rg" ];
        0)
      ~euid:1000 ()
  in
  p "gate install fixes"
    (Printf.sprintf "exit=%s msg=%S"
       (match fix_result.exit_code with
        | None -> "None"
        | Some c -> "Some " ^ string_of_int c)
       fix_result.message);
  List.iteri (fun i w -> ps (Printf.sprintf "gate install fixes write%d" i) w) !fix_writes;

  (* exceptions *)
  (match
     Deps.find_tool ~path:(Some path12)
       ~getenv:(Some (fun _ -> failwith "boom")) "curl"
   with
   | r -> po "find_tool getenv raise" r
   | exception e -> ps "find_tool getenv raise" (Printexc.to_string e));
  (match Deps.find_tool ~path:(Some path12) "a\x00b" with
   | r -> po "find_tool null name" r
   | exception e -> ps "find_tool null name" (Printexc.to_string e));
  (match
     Deps.find_tool ~path:(Some "")
       ~getenv:(Some (getenv_of [ ("OPENCODE_FFMPEG_PATH", "/tmp/\x00x") ]))
       "ffmpeg"
   with
   | r -> po "find_tool null override" r
   | exception e -> ps "find_tool null override" (Printexc.to_string e));
  (match Deps.downloaded_rg "/tmp/\x00bin" with
   | r -> po "downloaded_rg null bin" r
   | exception e -> ps "downloaded_rg null bin" (Printexc.to_string e));
  (match
     Deps.gate ~path:(Some gate_path_missing)
       ~state_dir:(j root "gstate13") ~interactive:true
       ~read_line:(fun () -> failwith "boom-read")
       ~write:(fun _ -> ()) ~run_command:(fun _ -> 0) ~euid:0 ()
   with
   | _ -> p "gate read raise" "no-raise"
   | exception e -> ps "gate read raise" (Printexc.to_string e));
  pb "gate read raise marker" (Sys.file_exists (Deps.marker_path (j root "gstate13")));
  (match
     Deps.gate ~path:(Some gate_path_missing)
       ~state_dir:(j root "gstate14") ~interactive:true
       ~read_line:(fun () -> Some "y") ~write:(fun _ -> ())
       ~run_command:(fun _ -> failwith "boom-run") ~euid:0 ()
   with
   | _ -> p "gate run raise" "no-raise"
   | exception e -> ps "gate run raise" (Printexc.to_string e));
  let write_calls = ref 0 in
  (match
     Deps.gate ~path:(Some gate_path_missing)
       ~state_dir:(j root "gstate15") ~interactive:false
       ~read_line:(fun () -> None)
       ~write:(fun _ ->
         incr write_calls;
         failwith "boom-write")
       ~run_command:(fun _ -> 0) ~euid:0 ()
   with
   | _ -> p "gate write raise" "no-raise"
   | exception e -> ps "gate write raise" (Printexc.to_string e));
  pi "gate write raise calls" !write_calls;
  pb "gate write raise marker" (Sys.file_exists (Deps.marker_path (j root "gstate15")));
  (match
     Deps.gate ~path:(Some gate_path_missing)
       ~getenv:(Some (fun _ -> failwith "boom-gate-getenv"))
       ~state_dir:(j root "gstate16") ~interactive:true
       ~read_line:(fun () -> Some "y") ~write:(fun _ -> ())
       ~run_command:(fun _ -> 0) ~euid:0 ()
   with
   | _ -> p "gate getenv raise" "no-raise"
   | exception e -> ps "gate getenv raise" (Printexc.to_string e));
  pb "gate getenv raise marker"
    (Sys.file_exists (Deps.marker_path (j root "gstate16")));
  Printf.printf "probe done\n"
