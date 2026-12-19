(* --js global flag (user order 2026-12-19): opt-in JS backend on
   the OCaml -> SA -> JS pipeline, compile-time target selection
   (muse ruling DM 68366). Default off: JS codemode programs
   keep the migration error byte-identical. With --js a JS
   program reaching the native execution layer fails loud with
   the compile-time-target diagnostic -- never run, never
   silently fall back, no Bun/Node host. The native binary's
   --js only forward-launches the already-built JS artifact:
   flag stripping and artifact candidates are pinned below.
   OCaml codemode is unaffected either way. *)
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
  assert (contains message "compile-time target");
  assert (contains message "was not run");
  assert (not (contains message "Migrate the program to OCaml"));
  (match Codemode_exec.compile host js_code with
  | Error d -> assert (contains d.message "compile-time target")
  | Ok () -> assert false);
  let program =
    Codemode_exec.make_program ~entries ~handler ~session_id:"ses_js" js_code
  in
  (match Codemode_exec.run_program program with
  | Ok (Codemode_exec.Completed outcome) ->
      assert (contains (failure_message outcome) "compile-time target")
  | _ -> assert false);
  (* OCaml codemode unaffected with --js on *)
  (match
     Codemode_exec.execute host ~session_id:"ses_js" "return 40 + 2"
   with
  | Codemode_exec.Success { value; _ } -> assert (value = Message.Int 42)
  | Codemode_exec.Failure { error; _ } ->
      (* "return 40 + 2" may classify as JS; only assert success
         when it parsed as OCaml. *)
      assert (contains error.message "compile-time target"));
  (match
     Codemode_exec.execute host ~session_id:"ses_js"
       "let a = tools.read { value = 21 } in return a.value"
   with
  | Codemode_exec.Success { value; _ } -> assert (value = Message.Int 1)
  | Codemode_exec.Failure { error; _ } ->
      failwith ("ocaml codemode broke under --js: " ^ error.message));
  (* forward-launch wiring: --js tokens stripped before [--],
     everything after [--] untouched *)
  assert (Cli.strip_js_flags [ "--js"; "run"; "hi" ] = [ "run"; "hi" ]);
  assert (
    Cli.strip_js_flags [ "run"; "--js=true"; "--"; "--js" ]
    = [ "run"; "--"; "--js" ]);
  assert (Cli.strip_js_flags [ "--no-js"; "--version" ] = [ "--version" ]);
  assert (Cli.js_flag_scan [ "--js" ]);
  assert (not (Cli.js_flag_scan [ "--js"; "--no-js" ]));
  assert (not (Cli.js_flag_scan [ "--"; "--js" ]));
  assert (Cli.js_flag_scan [ "--js=false"; "--js" ]);
  (* artifact candidates: env wins, else siblings of the exe *)
  Unix.putenv "OPENCODE_JS_ARTIFACT" "/tmp/ococ-js-test/opencode.mjs";
  assert (
    Cli.js_artifact_candidates () = [ "/tmp/ococ-js-test/opencode.mjs" ]);
  Unix.putenv "OPENCODE_JS_ARTIFACT" "";
  let siblings = Cli.js_artifact_candidates () in
  assert (List.length siblings = 3);
  assert (
    List.exists
      (fun path -> Filename.basename path = "opencode.mjs")
      siblings);
  (* help states the forwarding semantics *)
  assert (contains Cli.root_help "--js");
  assert (contains Cli.root_help "already-built JS artifact");
  (* back off: migration error again *)
  Codemode_exec.set_js_backend_enabled false;
  let message =
    failure_message (Codemode_exec.execute host ~session_id:"ses_js" js_code)
  in
  assert (contains message "JS/TS codemode program is not supported");
  print_endline "test_js_flag ok"
