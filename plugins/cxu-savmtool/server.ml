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
  if not (Sys.file_exists binary) then
    Error
      ("cxu-savm engine executable not found at " ^ binary
     ^ " (reinstall the cxu-savmtool plugin package)")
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
      let ic = Unix.in_channel_of_descr stdout_read in
      let buf = Buffer.create 4096 in
      (try
         while true do
           Buffer.add_channel buf ic 4096
         done
       with End_of_file -> ());
      close_in ic;
      ignore (Unix.waitpid [] pid);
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
              Error (Savm_config.block_message category tool_name));
  }

let () =
  serve_server
    {
      (default_server ~id:"cxu-savmtool") with
      hooks = [ execute_before_hook ];
      tools = (if enabled_at_load then [ sa_vm_run_tool ] else []);
    }
