(* par715: dialogs/connect/model rescan vs opencode v2.6.6
   (source read as text only via git show v2.6.6:<path>, never
   compiled or run: cli-rs dialogs/{model,free_models,variant,
   go_upsell}.rs, dialogs/integration/{mod,form}.rs, ui/src/
   select.rs, cli/src/commands/auth.rs; par703/par707/par711
   checked first, so the login URL detection, Go upsell store
   spelling and models-command rows are not repeated).

   Gap fixed (auth login, command method): the pending status
   message's completed lines were trimmed with OCaml String.trim
   (ASCII space/tab/newline/CR/FF only). auth.rs
   completed_lines trims with Rust str::trim -- Unicode
   White_Space, so NBSP, em/ideographic space, NEL and VT at a
   line's edges go too, while U+FEFF (not White_Space) stays.
   And when a replaced status text puts the printed byte offset
   inside a multibyte character, message.get(printed..end) is
   None and nothing prints (the offset still advances); the
   replica sliced there and emitted the character's tail bytes. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par715: " ^ name)

(* Run one command-method login whose pending statuses carry
   [messages] in order, then complete; collect the Log_message
   lines it printed. *)
let printed_lines messages =
  let statuses =
    ref
      (List.map
         (fun message -> Auth_login.Command_pending (Some message))
         messages
      @ [ Auth_login.Command_complete ])
  in
  let lines = ref [] in
  let integration =
    {
      Auth_login.id = "svc715";
      name = "Svc715";
      metadata_source = None;
      experimental_status = None;
      methods =
        [
          Auth_login.Command_method
            { id = "cmd"; label = "Cmd"; command = [ "true" ] };
        ];
      connections = [];
    }
  in
  let client =
    {
      Auth_login.load_integrations = (fun () -> Ok [ integration ]);
      wellknown_add = (fun _ -> Ok ());
      connect_key = (fun ~integration_id:_ ~key:_ ~answer:_ -> Ok ());
      connect_external =
        (fun ~integration_id:_ ~method_id:_ ~answer:_ -> Ok ());
      oauth_connect =
        (fun ~integration_id:_ ~method_id:_ ~answer:_ ~label:_ ->
          Error "not implemented");
      oauth_status =
        (fun ~integration_id:_ ~attempt_id:_ -> Ok Auth_login.Complete);
      oauth_complete =
        (fun ~integration_id:_ ~attempt_id:_ ~code:_ -> Ok ());
      oauth_cancel = (fun ~integration_id:_ ~attempt_id:_ -> ());
      command_connect =
        (fun ~integration_id:_ ~method_id:_ ->
          Ok
            {
              Auth_login.command_attempt_id = "con_715";
              command_created_ms = 0;
              command_expires_ms = 0;
            });
      command_status =
        (fun ~integration_id:_ ~attempt_id:_ ->
          match !statuses with
          | status :: rest ->
              statuses := rest;
              Ok status
          | [] -> Ok Auth_login.Command_complete);
      command_cancel = (fun ~integration_id:_ ~attempt_id:_ -> ());
      select_integration = (fun _ -> Error "no picker");
      select_method = (fun _ -> Error "no picker");
      prompt_secret = (fun _ -> Ok "key-715");
      prompt_code = (fun _ -> Ok "code-715");
      prompt_field = (fun _ -> Error "no field prompt");
      sleep_ms = (fun _ -> ());
      emit =
        (function
        | Auth_login.Log_message line -> lines := line :: !lines
        | _ -> ());
    }
  in
  (match
     Auth_login.login client
       {
         Auth_login.target = Some "svc715";
         method_target = None;
         answers = [];
         interactive = true;
       }
   with
  | Ok () -> ()
  | Error message -> failwith ("par715: login failed: " ^ message));
  List.rev !lines

let () =
  (* Rust trim: NBSP, em space, ideographic space, NEL and VT
     around a completed line all go *)
  check "unicode whitespace trimmed"
    (printed_lines
       [
         "\u{00A0}\u{2003}hello\u{0085}\n";
         "\u{00A0}\u{2003}hello\u{0085}\n\u{3000}\x0bworld\u{00A0}\n";
       ]
     = [ "hello"; "world" ]);
  (* U+FEFF is not Rust White_Space: it stays *)
  check "feff stays"
    (printed_lines [ "\u{FEFF}hi\u{FEFF}\n" ]
     = [ "\u{FEFF}hi\u{FEFF}" ]);
  (* a whitespace-only completed line prints nothing, and the
     offset still advances past it *)
  check "blank line advances"
    (printed_lines [ "\u{00A0}\nnext\n" ] = [ "next" ]);
  (* partial lines wait; each completed line prints once *)
  check "completed lines once"
    (printed_lines [ "one\ntw"; "one\ntwo\nthr"; "one\ntwo\nthree\n" ]
     = [ "one"; "two"; "three" ]);
  (* the printed offset inside a character of a replaced status
     text: nothing prints for those lines, the offset advances,
     and the next completed line prints whole *)
  check "offset inside character"
    (printed_lines [ "x\n"; "a\u{00E9}\nb\n"; "a\u{00E9}\nb\nc\n" ]
     = [ "x"; "c" ]);
  (* a status text that shrank below the printed offset prints
     nothing and does not rewind *)
  check "shrunk status"
    (printed_lines [ "one\ntwo\n"; "one\n"; "one\ntwo\nthree\n" ]
     = [ "one\ntwo"; "three" ])
