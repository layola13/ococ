(* WASM mode startup surface (branch xiaohuoche-wasm).

   Contract (komodo 68187 + bear 68194, 2026-12-19):
   - Opt-in only: without --wasm / --target the normal CLI path is
     untouched, byte for byte.
   - The CLI only parses: --wasm maps to a target enum, and
     input/output/opt/emit-wat are collected into an options
     record handed to the backend.
   - The backend is a pure function
     compile : options -> program -> result; it does not read
     argv, write files, or print.  Artifacts and diagnostics
     (span + error code) are presented by the caller.
   - No fake capability: until the host environment, memory
     model, and entry contract are ruled on (docs/WASM-MODE.md),
     the backend reports an explicit unsupported diagnostic and
     produces no artifact.  It never falls back to ASM or an
     interpreter and never emits a partial .wasm. *)

type target = Asm | Wasm

type options = {
  target : target;
  input : string option;
  output : string option;
  opt : int;
  emit_wat : bool;
}

type diagnostic = {
  code : string;
  message : string;
  span : (int * int) option;
}

type compile_result = {
  bytes : string option;
  wat : string option;
  diagnostics : diagnostic list;
}

(* Identity of the base this branch was cut from, reported in the
   machine-readable mode report.  The 0.1.24/0.1.48 version locks
   are a different line and are not comparable to this base. *)
let release_version = "0.1.66"
let base_commit = "ca46ff6948b317c630f395f0dfc997a25db94d12"

let target_name = function Asm -> "asm" | Wasm -> "wasm"

let default_options =
  { target = Wasm; input = None; output = None; opt = 0; emit_wat = false }

let diag code message = { code; message; span = None }

(* Pure backend stub: explicit unsupported, no artifact.  The
   [program] argument is the already-parsed / type-checked input
   once a frontend exists; today the caller passes the input name
   only as a placeholder and no codegen runs. *)
let compile (options : options) (_program : string) : compile_result =
  {
    bytes = None;
    wat = None;
    diagnostics =
      [
        diag "WASM_UNSUPPORTED"
          (Printf.sprintf
             "wasm backend not implemented yet (target=%s): host \
              environment, memory model, and entry contract are \
              pending ruling in docs/WASM-MODE.md; no artifact \
              produced"
             (target_name options.target));
      ];
  }

(* --- argument parsing ------------------------------------------- *)

let starts_with s prefix =
  let n = String.length prefix in
  String.length s >= n && String.sub s 0 n = prefix

let split_eq s =
  match String.index_opt s '=' with
  | None -> (s, None)
  | Some i ->
      ( String.sub s 0 i,
        Some (String.sub s (i + 1) (String.length s - i - 1)) )

(* True when the startup args opt in to wasm/target handling.
   Tokens after [--] are positionals, never flags. *)
let opted_in args =
  let rec go = function
    | [] | "--" :: _ -> false
    | arg :: rest ->
        let name, _ = split_eq arg in
        name = "--wasm" || name = "--target" || go rest
  in
  go args

let has_help_or_version args =
  List.exists
    (fun arg ->
      List.mem arg [ "--help"; "-h"; "--h"; "--version"; "-v"; "--v" ])
    args

(* Parse wasm-mode args into options.  Error diagnostics carry a
   stable code so callers/tests can match on them. *)
let parse (args : string list) : (options, diagnostic) result =
  let rec go options seen_wasm = function
    | [] -> Ok options
    | "--" :: rest -> (
        match rest with
        | [] -> Ok options
        | [ input ] -> set_input options input
        | _ ->
            Error
              (diag "WASM_BAD_ARGS"
                 "wasm mode takes at most one input file"))
    | "--wasm" :: rest -> go { options with target = Wasm } true rest
    | "--emit-wat" :: rest ->
        go { options with emit_wat = true } seen_wasm rest
    | ("-o" | "--output") :: value :: rest ->
        go { options with output = Some value } seen_wasm rest
    | ("-o" | "--output") :: [] ->
        Error (diag "WASM_BAD_ARGS" "missing value for -o/--output")
    | "--target" :: value :: rest -> set_target options seen_wasm value rest
    | "--target" :: [] ->
        Error (diag "WASM_BAD_ARGS" "missing value for --target")
    | "--opt" :: value :: rest -> set_opt options seen_wasm value rest
    | "--opt" :: [] ->
        Error (diag "WASM_BAD_ARGS" "missing value for --opt")
    | arg :: rest when starts_with arg "--target=" ->
        let _, value = split_eq arg in
        set_target options seen_wasm (Option.value value ~default:"") rest
    | arg :: rest when starts_with arg "--output=" ->
        let _, value = split_eq arg in
        go
          { options with output = Some (Option.value value ~default:"") }
          seen_wasm rest
    | arg :: rest when starts_with arg "--opt=" ->
        let _, value = split_eq arg in
        set_opt options seen_wasm (Option.value value ~default:"") rest
    | arg :: _ when starts_with arg "-" && arg <> "-" ->
        Error
          (diag "WASM_BAD_ARGS"
             (Printf.sprintf "unrecognized flag in wasm mode: %s" arg))
    | input :: rest -> (
        match set_input options input with
        | Ok options -> go options seen_wasm rest
        | Error _ as e -> e)
  and set_input options input =
    match options.input with
    | None -> Ok { options with input = Some input }
    | Some _ ->
        Error
          (diag "WASM_BAD_ARGS" "wasm mode takes at most one input file")
  and set_target options seen_wasm value rest =
    match value with
    | "wasm" -> go { options with target = Wasm } seen_wasm rest
    | "asm" ->
        if seen_wasm then
          Error
            (diag "WASM_BAD_ARGS"
               "--wasm conflicts with --target=asm")
        else go { options with target = Asm } seen_wasm rest
    | other ->
        Error
          (diag "WASM_BAD_ARGS"
             (Printf.sprintf
                "invalid --target value %S (expected asm or wasm)" other))
  and set_opt options seen_wasm value rest =
    match int_of_string_opt value with
    | Some n when n >= 0 -> go { options with opt = n } seen_wasm rest
    | _ ->
        Error
          (diag "WASM_BAD_ARGS"
             (Printf.sprintf
                "invalid --opt value %S (expected a non-negative integer)"
                value))
  in
  match go default_options false args with
  | Error _ as e -> e
  | Ok options ->
      if options.input = None && options.output <> None then
        Error
          (diag "WASM_BAD_ARGS" "-o/--output requires an input file")
      else if options.input = None && options.emit_wat then
        Error (diag "WASM_BAD_ARGS" "--emit-wat requires an input file")
      else Ok options

(* --- machine-readable report ------------------------------------ *)

let json_escape s =
  let buf = Buffer.create (String.length s + 8) in
  String.iter
    (fun c ->
      match c with
      | '"' -> Buffer.add_string buf "\\\""
      | '\\' -> Buffer.add_string buf "\\\\"
      | '\n' -> Buffer.add_string buf "\\n"
      | '\r' -> Buffer.add_string buf "\\r"
      | '\t' -> Buffer.add_string buf "\\t"
      | c when Char.code c < 0x20 ->
          Buffer.add_string buf (Printf.sprintf "\\u%04x" (Char.code c))
      | c -> Buffer.add_char buf c)
    s;
  Buffer.contents buf

let json_string s = "\"" ^ json_escape s ^ "\""

let json_opt_string = function
  | None -> "null"
  | Some s -> json_string s

let diagnostic_json d =
  let span =
    match d.span with
    | None -> "null"
    | Some (lo, hi) -> Printf.sprintf "[%d,%d]" lo hi
  in
  Printf.sprintf "{\"code\":%s,\"message\":%s,\"span\":%s}"
    (json_string d.code) (json_string d.message) span

let report_json ~status (options : options) diagnostics =
  Printf.sprintf
    "{\"mode\":\"wasm\",\"target\":%s,\"status\":%s,\"version\":%s,\
     \"commit\":%s,\"backend\":\"none\",\"input\":%s,\"output\":%s,\
     \"opt\":%d,\"emit_wat\":%b,\"diagnostics\":[%s]}"
    (json_string (target_name options.target))
    (json_string status) (json_string release_version)
    (json_string base_commit)
    (json_opt_string options.input)
    (json_opt_string options.output) options.opt options.emit_wat
    (String.concat "," (List.map diagnostic_json diagnostics))

(* Startup entry: [Some code] when wasm mode handled the args,
   [None] to fall through to the normal CLI unchanged.  Help and
   version keep their existing precedence and rendering. *)
let maybe_run (argv : string array) : int option =
  let args =
    match Array.to_list argv with _ :: rest -> rest | [] -> []
  in
  if (not (opted_in args)) || has_help_or_version args then None
  else
    Some
      (match parse args with
       | Error d ->
           print_endline (report_json ~status:"error" default_options [ d ]);
           1
       | Ok options -> (
           match options.input with
           | None ->
               (* Mode report only: honest status, no artifact. *)
               print_endline
                 (report_json ~status:"not_implemented" options
                    [
                      diag "WASM_UNSUPPORTED"
                        "wasm backend not implemented yet; see \
                         docs/WASM-MODE.md";
                    ]);
               0
           | Some input ->
               let result = compile options input in
               print_endline
                 (report_json ~status:"unsupported" options
                    result.diagnostics);
               1))
