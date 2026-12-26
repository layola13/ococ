(* cxu server part: panel slash commands are registered
   once, by the TUI part. The server part owns the thin
   cxu-savmtool registration: the sa_vm_run tool (spawning
   the separate cxu-savm engine executable on demand) plus
   the tool execute.before category-replacement hook.
   Engine + tree-sitter grammars live in cxu-savm, never in
   this process.

   Free-model prompt-shape / zero-impact constraint: while
   savmtool is OFF the model tool surface must be identical
   to a cxu without savmtool, so sa_vm_run is registered
   ONLY when the config was enabled at plugin load, and
   nothing savm-related is loaded or resident. Turning ON
   applies after plugin reload/restart (the TUI toast says
   so); turning OFF applies immediately because the hook
   re-reads the config (mtime-cached) per call and passes
   everything while disabled. The hook is not model-visible
   and never touches system prompt or tool descriptions. *)
open Plugin_sdk

let enabled_at_load = (Savm_config.load_config ()).enabled

let savm_binary () =
  match Sys.getenv_opt "CXU_SAVM_BIN" with
  | Some path when path <> "" -> path
  | _ ->
      Filename.concat
        (Filename.dirname Sys.executable_name)
        "cxu-savm"

let run_engine ~workspace input =
  let binary = savm_binary () in
  if not (Savm_config.engine_usable binary) then
    Error
      ("cxu-savm engine executable missing or not executable at "
     ^ binary ^ " (reinstall the cxu-savmtool plugin package)")
  else
    try
      let stdin_read, stdin_write = Unix.pipe () in
      let stdout_read, stdout_write = Unix.pipe () in
      (* cloexec on the parent ends: otherwise the child
         inherits stdin_write and its stdin never sees EOF *)
      Unix.set_close_on_exec stdin_write;
      Unix.set_close_on_exec stdout_read;
      let pid =
        Unix.create_process binary
          [| binary; "exec"; workspace |]
          stdin_read stdout_write Unix.stderr
      in
      Unix.close stdin_read;
      Unix.close stdout_write;
      let oc = Unix.out_channel_of_descr stdin_write in
      output_string oc (Json.to_string input);
      close_out oc;
      (* drain stdout with a hard deadline: a hung engine
         must not hang the tool call forever *)
      let cfg = Savm_config.load_config_cached () in
      let deadline =
        Unix.gettimeofday ()
        +. float_of_int (max 120000 (cfg.timeout_ms * 4)) /. 1000.0
      in
      Unix.set_nonblock stdout_read;
      let buf = Buffer.create 4096 in
      let chunk = Bytes.create 8192 in
      let timed_out = ref false in
      let rec drain () =
        match
          try Unix.select [ stdout_read ] [] [] 0.2
          with Unix.Unix_error (Unix.EINTR, _, _) -> ([], [], [])
        with
        | [], _, _ ->
            if Unix.gettimeofday () > deadline then begin
              timed_out := true;
              (try Unix.kill pid Sys.sigkill with _ -> ())
            end
            else drain ()
        | _ :: _, _, _ -> (
            match Unix.read stdout_read chunk 0 8192 with
            | 0 -> ()
            | got ->
                Buffer.add_subbytes buf chunk 0 got;
                if Buffer.length buf > 16 * 1024 * 1024 then begin
                  timed_out := true;
                  (try Unix.kill pid Sys.sigkill with _ -> ())
                end
                else drain ()
            | exception Unix.Unix_error (Unix.EAGAIN, _, _) -> drain ())
      in
      drain ();
      Unix.close stdout_read;
      let _, status = Unix.waitpid [] pid in
      if !timed_out then
        Error "cxu-savm engine timed out and was killed"
      else if status <> Unix.WEXITED 0 then
        Error
          (Printf.sprintf "cxu-savm engine exited abnormally (%s)"
             (match status with
              | Unix.WEXITED code -> "exit " ^ string_of_int code
              | Unix.WSIGNALED signal ->
                  "signal " ^ string_of_int signal
              | Unix.WSTOPPED signal ->
                  "stopped " ^ string_of_int signal))
      else
      match Json.parse (Buffer.contents buf) with
      | Ok (Json.Object fields as json) -> (
          match List.assoc_opt "error" fields with
          | Some (Json.String message) -> Error message
          | _ -> Ok json)
      | _ -> Error "cxu-savm engine returned invalid output"
    with exn ->
      Error ("cxu-savm engine spawn failed: " ^ Printexc.to_string exn)

let sa_vm_run_tool =
  {
    name = "sa_vm_run";
    description = Savm_config.tool_description;
    input = Some Savm_config.tool_input_schema;
    (* direct tool: replaceExec blocks the execute catalog, so
       sa_vm_run must sit in the model tool surface itself *)
    codemode = Some false;
    permission = None;
    run =
      (fun ~input ~context ->
        let cfg = Savm_config.load_config_cached () in
        if not cfg.enabled then
          Error
            "cxu-savmtool is off; enable with /cxu-savmtool on \
             (then reload the plugin)"
        else
          let workspace =
            match Json.find "directory" context with
            | Some (Json.String dir) when dir <> "" -> dir
            | _ -> Sys.getcwd ()
          in
          run_engine ~workspace input);
  }

let execute_before_hook =
  {
    domain = "tool";
    name = "execute.before";
    provider_id = None;
    run =
      (fun event ->
        (* only block when sa_vm_run is actually registered
           (enabled at load): blocking native tools while
           the replacement tool is absent would strand the
           model *)
        if not enabled_at_load then Ok event
        else if not (Savm_config.engine_usable (savm_binary ())) then
          (* never strand the model: without a usable engine
             (missing, a directory, or not executable),
             native tools stay open *)
          Ok event
        else
          let cfg = Savm_config.load_config_cached () in
          let tool_name =
            match Json.find "tool" event with
            | Some (Json.String name) -> name
            | _ -> ""
          in
          match Savm_config.blocked_category cfg tool_name with
          | None -> Ok event
          | Some category ->
              Error (Savm_config.block_message cfg category tool_name));
  }

let () =
  serve_server
    {
      (default_server ~id:"cxu-savmtool") with
      needs_state = false;
      hooks = [ execute_before_hook ];
      tools = (if enabled_at_load then [ sa_vm_run_tool ] else []);
    }
