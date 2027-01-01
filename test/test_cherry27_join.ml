open Ocaml_opencode_lib

(* 2.7 cherry-pick #1 (upstream PR #75744): subagent_join graduated.
   - The flag is always on: release channel default, and leftover
     experimental.subagent_join:false / OPENCODE_FLAGS=-subagent_join
     opt-outs no longer apply.
   - A subagent's report is held while its non-persistent background
     work is unacknowledged (blocking_unacknowledged); persistent
     shells never block the report.
   - shell persistent:true runs in the background with no timeout,
     the process keeps its cwd/env across later calls, and cancelling
     it kills the whole process group (no orphans). *)

let allow _ = Ok ()

let input command =
  { Tool_bash.command; workdir = None; timeout = None; background = None }

let join_enabled ~getenv entries =
  (List.assoc "subagent_join"
     (Server_seed.resolve_flags ~getenv ~channel:"latest" entries))
    .Server_seed.enabled

let alive pid =
  try
    Unix.kill pid 0;
    true
  with Unix.Unix_error _ -> false

let wait_until ?(seconds = 5.0) predicate =
  let deadline = Unix.gettimeofday () +. seconds in
  let rec loop () =
    if predicate () then true
    else if Unix.gettimeofday () >= deadline then false
    else begin
      Unix.sleepf 0.05;
      loop ()
    end
  in
  loop ()

let () =
  (* --- graduated flag: always on in release, opt-outs ignored --- *)
  assert (join_enabled ~getenv:(fun _ -> None) []);
  assert (
    join_enabled
      ~getenv:(function
        | "OPENCODE_FLAGS" -> Some "-subagent_join"
        | _ -> None)
      []);
  let opt_out_entries =
    [
      Config_load.Document
        {
          path = None;
          info =
            {
              Config.empty with
              extra =
                [
                  ( "experimental",
                    Json.Object [ ("subagent_join", Json.Bool false) ] );
                ];
            };
        };
    ]
  in
  assert (join_enabled ~getenv:(fun _ -> None) opt_out_entries);

  (* --- blocking set: non-persistent unacknowledged work blocks,
         persistent shells and claimed/quiet work do not --- *)
  Background_jobs.clear ();
  let session_id = "ses_cherry27" in
  let ordinary =
    Background_jobs.register ~session_id ~kind:Background_jobs.Shell
      ~id:"sh_ordinary" ~command:"sleep 9" ()
  in
  assert (Background_jobs.blocking_unacknowledged session_id <> []);
  let persistent_job =
    Background_jobs.register ~session_id ~kind:Background_jobs.Shell
      ~id:"sh_persistent" ~command:"server" ~persistent:true ()
  in
  assert (
    List.map
      (fun (job : Background_jobs.job) -> job.id)
      (Background_jobs.blocking_unacknowledged session_id)
    = [ "sh_ordinary" ]);
  Background_jobs.settle ordinary Background_jobs.Completed "done";
  (* settled but unacknowledged still blocks: its notice has not
     been delivered to the child yet *)
  assert (Background_jobs.blocking_unacknowledged session_id <> []);
  Background_jobs.claim ordinary;
  assert (Background_jobs.blocking_unacknowledged session_id = []);
  ignore persistent_job;
  Background_jobs.clear ();

  (* --- persistent shell: no timeout, keeps cwd/env/process across
         later calls, cancel leaves no orphan --- *)
  let dir = Filename.temp_file "cherry27" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o700;
  let marker = Filename.concat dir "marker.txt" in
  let session_id = "ses_cherry27_shell" in
  let join = join_enabled ~getenv:(fun _ -> None) [] in
  let output =
    match
      Tool_bash.execute ~authorize:allow ~cwd:dir ~session_id
        ~persistent:true ~subagent_join:join
        ~extra_env:[ ("CHERRY27_MARK", "kept") ]
        {
          (input
             (Printf.sprintf
                "sleep 0.4; printf '%%s %%s' \"$PWD\" \"$CHERRY27_MARK\" > %s; \
                 sleep 30"
                (Filename.quote marker)))
          with
          timeout = Some 1
        }
    with
    | Ok output -> output
    | Error message -> failwith message
  in
  assert (output.status = Tool_bash.Running);
  let pid = Option.get output.pid in
  let shell_id = Option.get output.shell_id in
  (match Background_jobs.find session_id shell_id with
   | Some job -> assert job.Background_jobs.persistent
   | None -> assert false);
  (* persistent work does not block a subagent report *)
  assert (Background_jobs.blocking_unacknowledged session_id = []);
  (* a later, unrelated call runs while the process keeps its
     cwd/env; the marker lands after the 1ms timeout would have
     fired for a non-persistent shell *)
  (match
     Tool_bash.execute ~authorize:allow ~cwd:"/" (input "printf later")
   with
   | Ok later -> assert (later.output = "later")
   | Error message -> failwith message);
  assert (alive pid);
  assert (wait_until (fun () -> Sys.file_exists marker));
  let channel = open_in marker in
  let content = input_line channel in
  close_in channel;
  assert (content = dir ^ " kept");
  assert (alive pid);
  (* cancel kills the group: shell and its sleep child both die *)
  (match Background_jobs.cancel session_id shell_id with
   | Background_jobs.Cancelled_now -> ()
   | _ -> assert false);
  (* the watch/poll path reaps the shell; the whole group is gone *)
  assert (
    wait_until (fun () ->
        ignore (Background_jobs.find session_id shell_id);
        (not (alive pid))
        &&
        try
          Unix.kill (-pid) 0;
          false
        with Unix.Unix_error _ -> true));
  Background_jobs.clear ();
  Sys.remove marker;
  Unix.rmdir dir;
  print_endline "cherry27 join ok"
