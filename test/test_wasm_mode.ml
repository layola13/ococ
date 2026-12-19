(* wasm_mode: --wasm startup surface (branch xiaohuoche-wasm).
   Opt-in parsing into options, machine-readable mode report with
   version/commit, illegal combinations, and an honest unsupported
   backend (no artifact, no fake stub).  No-argument / normal CLI
   behavior is covered by the existing cli tests and by the
   verbatim help regression in the branch report. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("wasm_mode: " ^ name)

let contains haystack needle =
  let hl = String.length haystack and nl = String.length needle in
  let rec go i =
    i + nl <= hl && (String.sub haystack i nl = needle || go (i + 1))
  in
  nl = 0 || go 0

let parse_ok args =
  match Wasm_mode.parse args with
  | Ok options -> options
  | Error d -> failwith ("wasm_mode parse: " ^ d.code ^ " " ^ d.message)

let parse_err_code args =
  match Wasm_mode.parse args with
  | Ok _ -> failwith "wasm_mode parse: expected error"
  | Error d -> d.code

let () =
  (* opt-in detection: plain args and post-[--] tokens do not opt in *)
  check "no opt-in plain" (not (Wasm_mode.opted_in [ "run"; "hi" ]));
  check "no opt-in after --"
    (not (Wasm_mode.opted_in [ "--"; "--wasm" ]));
  check "opt-in --wasm" (Wasm_mode.opted_in [ "--wasm" ]);
  check "opt-in --target" (Wasm_mode.opted_in [ "--target=wasm" ]);
  (* parsing into options *)
  let o = parse_ok [ "--wasm" ] in
  check "target wasm" (o.Wasm_mode.target = Wasm_mode.Wasm);
  check "no input" (o.input = None);
  let o =
    parse_ok
      [ "--wasm"; "in.ml"; "-o"; "out.wasm"; "--opt=2"; "--emit-wat" ]
  in
  check "input" (o.input = Some "in.ml");
  check "output" (o.output = Some "out.wasm");
  check "opt" (o.opt = 2);
  check "emit_wat" o.emit_wat;
  let o = parse_ok [ "--target"; "asm"; "in.ml" ] in
  check "target asm" (o.target = Wasm_mode.Asm);
  (* illegal combinations *)
  check "conflict wasm/asm"
    (parse_err_code [ "--wasm"; "--target=asm" ] = "WASM_BAD_ARGS");
  check "bad target"
    (parse_err_code [ "--target=riscv" ] = "WASM_BAD_ARGS");
  check "unknown flag"
    (parse_err_code [ "--wasm"; "--bogus" ] = "WASM_BAD_ARGS");
  check "missing -o value"
    (parse_err_code [ "--wasm"; "in.ml"; "-o" ] = "WASM_BAD_ARGS");
  check "output without input"
    (parse_err_code [ "--wasm"; "-o"; "out.wasm" ] = "WASM_BAD_ARGS");
  check "emit-wat without input"
    (parse_err_code [ "--wasm"; "--emit-wat" ] = "WASM_BAD_ARGS");
  check "two inputs"
    (parse_err_code [ "--wasm"; "a.ml"; "b.ml" ] = "WASM_BAD_ARGS");
  check "bad opt"
    (parse_err_code [ "--wasm"; "--opt=-1" ] = "WASM_BAD_ARGS");
  (* backend: explicit unsupported, no artifact *)
  let result = Wasm_mode.compile (parse_ok [ "--wasm"; "in.ml" ]) "in.ml" in
  check "no bytes" (result.bytes = None);
  check "no wat" (result.wat = None);
  check "unsupported diag"
    (match result.diagnostics with
     | [ d ] -> d.code = "WASM_UNSUPPORTED"
     | _ -> false);
  (* machine-readable report carries version + commit *)
  let json =
    Wasm_mode.report_json ~status:"not_implemented"
      (parse_ok [ "--wasm" ]) []
  in
  check "report mode" (contains json "\"mode\":\"wasm\"");
  check "report version"
    (contains json ("\"version\":\"" ^ Wasm_mode.release_version ^ "\""));
  check "report commit"
    (contains json ("\"commit\":\"" ^ Wasm_mode.base_commit ^ "\""));
  check "report backend none" (contains json "\"backend\":\"none\"");
  (* startup entry: fall-through without opt-in / with help *)
  check "fall-through plain"
    (Wasm_mode.maybe_run [| "opencode"; "--version" |] = None);
  check "fall-through help"
    (Wasm_mode.maybe_run [| "opencode"; "--wasm"; "--help" |] = None);
  check "mode report exit 0"
    (Wasm_mode.maybe_run [| "opencode"; "--wasm" |] = Some 0);
  check "compile attempt exit 1"
    (Wasm_mode.maybe_run [| "opencode"; "--wasm"; "in.ml" |] = Some 1);
  print_endline "wasm_mode ok"
