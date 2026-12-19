(* --js global flag (user order 2026-12-19): opt-in JS backend on
   the OCaml -> SA -> JS pipeline. Default off: JS codemode
   programs keep the migration error byte-identical. With --js
   the backend is not wired yet (pending bear interface
   alignment), so JS programs fail loud with the pending
   diagnostic -- never run, never silently fall back, no
   Bun/Node host. OCaml codemode is unaffected either way. *)
open Ocaml_opencode_lib

let contains haystack needle =
  let rec go i =
    i + String.length needle <= String.length haystack
    && (String.sub haystack i (String.length needle) = needle || go (i + 1))
  in
  needle = "" || go 0

let entries =
  [
    {
      Codemode_exec.path = "read";
      description = "read";
      signature = "";
      freeform = false;
      parameters = [];
      namespace_description = [];
      input_schema = None;
      output_schema = None;
      pinned = false;
    };
  ]

let handler : Codemode_exec.handler =
  {
    call_tool = (fun _ _ -> Ok (Message.Object [ ("value", Message.Int 1) ]));
    agents = None;
  }

let host = Codemode_exec.spawn ~entries ~handler ()

let failure_message = function
  | Codemode_exec.Failure { error; _ } -> error.message
  | Codemode_exec.Success _ -> failwith "expected failure, got success"

let () =
  let js_code = "return 1 + 2" in
  (* default off: migration error, unchanged *)
  Codemode_exec.set_js_backend_enabled false;
  assert (not (Codemode_exec.js_backend_is_enabled ()));
  let message =
    failure_message (Codemode_exec.execute host ~session_id:"ses_js" js_code)
  in
  assert (contains message "JS/TS codemode program is not supported");
  (match Codemode_exec.compile host js_code with
  | Error d ->
      assert (contains d.message "JS/TS codemode program is not supported")
  | Ok () -> assert false);
  (* --js on: loud pending diagnostic, not the migration error,
     not a success *)
  Codemode_exec.set_js_backend_enabled true;
  assert (Codemode_exec.js_backend_is_enabled ());
  let message =
    failure_message (Codemode_exec.execute host ~session_id:"ses_js" js_code)
  in
  assert (contains message "--js JS backend (OCaml -> SA -> JS pipeline)");
  assert (contains message "not wired yet");
  assert (contains message "was not run");
  assert (not (contains message "Migrate the program to OCaml"));
  (match Codemode_exec.compile host js_code with
  | Error d -> assert (contains d.message "not wired yet")
  | Ok () -> assert false);
  let program =
    Codemode_exec.make_program ~entries ~handler ~session_id:"ses_js" js_code
  in
  (match Codemode_exec.run_program program with
  | Ok (Codemode_exec.Completed outcome) ->
      assert (contains (failure_message outcome) "not wired yet")
  | _ -> assert false);
  (* OCaml codemode unaffected with --js on *)
  (match
     Codemode_exec.execute host ~session_id:"ses_js" "return 40 + 2"
   with
  | Codemode_exec.Success { value; _ } -> assert (value = Message.Int 42)
  | Codemode_exec.Failure { error; _ } ->
      (* "return 40 + 2" may classify as JS; only assert success
         when it parsed as OCaml. *)
      assert (contains error.message "not wired yet"));
  (match
     Codemode_exec.execute host ~session_id:"ses_js"
       "let a = tools.read { value = 21 } in return a.value"
   with
  | Codemode_exec.Success { value; _ } -> assert (value = Message.Int 1)
  | Codemode_exec.Failure { error; _ } ->
      failwith ("ocaml codemode broke under --js: " ^ error.message));
  (* back off: migration error again *)
  Codemode_exec.set_js_backend_enabled false;
  let message =
    failure_message (Codemode_exec.execute host ~session_id:"ses_js" js_code)
  in
  assert (contains message "JS/TS codemode program is not supported");
  print_endline "test_js_flag ok"
