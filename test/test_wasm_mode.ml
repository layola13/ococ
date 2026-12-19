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
  (* backend: minimal hello subset emits real wasm bytes *)
  let hello =
    Wasm_mode.compile (parse_ok [ "--wasm"; "hello.ml" ])
      "let () = print_endline \"hello\"\n"
  in
  let hello_bytes =
    match hello.bytes with
    | Some b -> b
    | None -> failwith "wasm_mode hello: no bytes"
  in
  check "hello magic"
    (String.length hello_bytes > 8
    && String.sub hello_bytes 0 8 = "\x00asm\x01\x00\x00\x00");
  check "hello imports env.print"
    (contains hello_bytes "env" && contains hello_bytes "print");
  check "hello exports _start" (contains hello_bytes "_start");
  check "hello payload" (contains hello_bytes "hello\n");
  check "hello no diagnostics" (hello.diagnostics = []);
  check "hello wat"
    (match hello.wat with
     | Some w -> contains w "(import \"env\" \"print\"" && contains w "_start"
     | None -> false);
  (* structural validation: section ids ascending, lengths exact *)
  let validate_structure bytes =
    let n = String.length bytes in
    let leb i =
      let rec go i shift acc =
        let byte = Char.code bytes.[i] in
        let acc = acc lor ((byte land 0x7f) lsl shift) in
        if byte land 0x80 = 0 then (acc, i + 1) else go (i + 1) (shift + 7) acc
      in
      go i 0 0
    in
    let rec sections i last_id =
      if i = n then true
      else if i > n then false
      else
        let id = Char.code bytes.[i] in
        let len, j = leb (i + 1) in
        id > last_id && j + len <= n && sections (j + len) id
    in
    n > 8 && sections 8 0
  in
  check "hello structure" (validate_structure hello_bytes);
  (* exit code + multiple prints *)
  let multi =
    Wasm_mode.compile (parse_ok [ "--wasm"; "m.ml" ])
      "(* c *) print_string \"a\";; let () = print_endline \"b\"\n\
       let () = exit 7\n"
  in
  check "multi bytes"
    (match multi.bytes with
     | Some b -> validate_structure b && contains b "ab\n"
     | None -> false);
  (* host acceptance: node validates + runs hello when available *)
  (match Sys.command "command -v node >/dev/null 2>&1" with
   | 0 ->
       let dir = Filename.temp_file "wasm_mode" "" in
       Sys.remove dir;
       Unix.mkdir dir 0o755;
       let wasm_path = Filename.concat dir "hello.wasm" in
       let oc = open_out_bin wasm_path in
       output_string oc
         (match multi.bytes with Some b -> b | None -> assert false);
       close_out oc;
       let host_path = Filename.concat dir "host.js" in
       let oc = open_out host_path in
       output_string oc
         "const fs=require('fs');const bytes=fs.readFileSync(process.argv[2]);\
          if(!WebAssembly.validate(bytes)){console.error('invalid');\
          process.exit(2)}\
          let mem;const env={print:(p,l)=>{process.stdout.write(\
          Buffer.from(mem.buffer,p,l))}};\
          WebAssembly.instantiate(bytes,{env}).then(({instance})=>{\
          mem=instance.exports.memory;\
          const code=instance.exports._start();\
          console.log('EXIT:'+code)}).catch(e=>{console.error(e);\
          process.exit(3)});\n";
       close_out oc;
       let out_path = Filename.concat dir "out.txt" in
       let rc =
         Sys.command
           (Printf.sprintf "node %s %s > %s 2>&1"
              (Filename.quote host_path) (Filename.quote wasm_path)
              (Filename.quote out_path))
       in
       let ic = open_in out_path in
       let out = really_input_string ic (in_channel_length ic) in
       close_in ic;
       check "node host rc" (rc = 0);
       check "node host output" (out = "ab\nEXIT:7\n")
   | _ -> print_endline "wasm_mode: node absent, host check skipped");
  (* outside the subset: explicit unsupported, span, no artifact *)
  let result =
    Wasm_mode.compile (parse_ok [ "--wasm"; "in.ml" ])
      "let x = 1 + 2\n"
  in
  check "no bytes" (result.bytes = None);
  check "no wat" (result.wat = None);
  check "unsupported diag"
    (match result.diagnostics with
     | [ d ] -> d.code = "WASM_UNSUPPORTED" && d.span <> None
     | _ -> false);
  let after_exit =
    Wasm_mode.compile (parse_ok [ "--wasm"; "in.ml" ])
      "exit 0\nprint_endline \"x\"\n"
  in
  check "after exit unsupported" (after_exit.bytes = None);
  let asm_target =
    Wasm_mode.compile (parse_ok [ "--target=asm"; "in.ml" ])
      "print_endline \"x\"\n"
  in
  check "asm target unsupported" (asm_target.bytes = None);
  (* machine-readable report carries version + commit *)
  let json =
    Wasm_mode.report_json ~status:"ready" (parse_ok [ "--wasm" ]) []
  in
  check "report mode" (contains json "\"mode\":\"wasm\"");
  check "report version"
    (contains json ("\"version\":\"" ^ Wasm_mode.release_version ^ "\""));
  check "report commit"
    (contains json ("\"commit\":\"" ^ Wasm_mode.base_commit ^ "\""));
  check "report backend"
    (contains json ("\"backend\":\"" ^ Wasm_mode.backend_name ^ "\""));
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
