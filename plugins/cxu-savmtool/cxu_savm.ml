(* cxu-savm: standalone SA-VM execution engine executable.
   The cxu server part spawns it on demand per sa_vm_run
   call, so tree-sitter grammars never load into the plugin
   server process and the OFF state costs nothing (no tool
   registered, no engine resident).

   Protocol: argv = [exec <workspace>]; stdin is one JSON
   tool input; stdout is one JSON line: the result object.
   Failures use the same envelope as success (ok=false,
   kind=sa_error, exitCode=1, action, stdout/stderr,
   output, truncated) plus "error", which the server part
   converts to a tool error. Also: status|on|off. *)
let read_stdin () =
  let buf = Buffer.create 4096 in
  (try
     while true do
       Buffer.add_channel buf stdin 4096
     done
   with End_of_file -> ());
  Buffer.contents buf

let () =
  match Array.to_list Sys.argv with
  | _ :: "exec" :: workspace :: _ -> (
      let cfg = Savm_config.load_config () in
      if not cfg.enabled then begin
        print_endline
          (Json.to_string
             (Savm_common.error_result_json ~action:""
                "cxu-savmtool is off; enable with /cxu-savmtool on \
                 (then reload the plugin)"));
        exit 0
      end;
      match Json.parse (read_stdin ()) with
      | Error _ ->
          print_endline
            (Json.to_string
               (Savm_common.error_result_json ~action:""
                  "cxu-savm: bad JSON input"))
      | Ok input -> (
          match
            (try Savm_common.execute cfg ~workspace input
             with exn ->
               Error ("cxu-savm internal error: " ^ Printexc.to_string exn))
          with
          | Ok result -> print_endline (Json.to_string result)
          | Error message ->
              print_endline
                (Json.to_string
                   (Savm_common.error_result_json
                      ~action:
                        (Savm_common.canonical_action
                           (Savm_common.sniff_action input))
                      message))))
  | _ :: "status" :: _ ->
      List.iter print_endline
        (Savm_config.status_lines (Savm_config.load_config ()))
  | _ :: ("on" | "off" as state) :: _ -> (
      let cfg = Savm_config.load_config () in
      match
        Savm_config.save_config { cfg with enabled = state = "on" }
      with
      | Ok () -> print_endline ("cxu-savmtool: " ^ state)
      | Error message ->
          prerr_endline message;
          exit 1)
  | _ ->
      prerr_endline "usage: cxu-savm exec <workspace> | status | on | off";
      exit 2
