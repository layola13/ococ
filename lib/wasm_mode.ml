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
   - No fake capability: subsection 2 lands a minimal real
     codegen for a documented hello-level subset (print_endline /
     print_string of string literals, optional trailing exit),
     following the proposed contract in docs/WASM-MODE.md (bare
     [env] imports, one exported linear memory, [_start]
     returning the exit code) pending Muse's ruling on the three
     contract items.  Anything outside the subset gets an
     explicit unsupported diagnostic with a span and produces no
     artifact.  It never falls back to ASM or an interpreter and
     never emits a partial .wasm. *)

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

(* --- minimal hello subset: parser ------------------------------- *)

type stmt = Print of string | Exit of int

exception Unsupported of diagnostic

let unsupported lo hi message =
  raise
    (Unsupported { code = "WASM_UNSUPPORTED"; message; span = Some (lo, hi) })

(* Parse the documented subset (docs/WASM-MODE.md):
     stmt := [let () =] (print_endline | print_string) "..."
           | [let () =] exit <int>          (must be last)
   Statements are separated by whitespace / [;;]; [(* *)] comments
   are skipped.  Anything else is explicit unsupported. *)
let parse_program (src : string) : stmt list =
  let n = String.length src in
  let pos = ref 0 in
  let peek () = if !pos < n then Some src.[!pos] else None in
  let is_space c = c = ' ' || c = '\t' || c = '\n' || c = '\r' in
  let rec skip_trivia () =
    match peek () with
    | Some c when is_space c ->
        incr pos;
        skip_trivia ()
    | Some '(' when !pos + 1 < n && src.[!pos + 1] = '*' ->
        let lo = !pos in
        pos := !pos + 2;
        let depth = ref 1 in
        while !depth > 0 && !pos < n do
          if !pos + 1 < n && src.[!pos] = '(' && src.[!pos + 1] = '*' then (
            incr depth;
            pos := !pos + 2)
          else if !pos + 1 < n && src.[!pos] = '*' && src.[!pos + 1] = ')'
          then (
            decr depth;
            pos := !pos + 2)
          else incr pos
        done;
        if !depth > 0 then unsupported lo n "unterminated comment";
        skip_trivia ()
    | Some ';' when !pos + 1 < n && src.[!pos + 1] = ';' ->
        pos := !pos + 2;
        skip_trivia ()
    | _ -> ()
  in
  let word () =
    skip_trivia ();
    let lo = !pos in
    while
      !pos < n
      &&
      let c = src.[!pos] in
      (c >= 'a' && c <= 'z')
      || (c >= 'A' && c <= 'Z')
      || (c >= '0' && c <= '9')
      || c = '_' || c = '\''
    do
      incr pos
    done;
    (lo, String.sub src lo (!pos - lo))
  in
  let expect lo token =
    skip_trivia ();
    let m = String.length token in
    if !pos + m <= n && String.sub src !pos m = token then pos := !pos + m
    else
      unsupported lo (min n (!pos + m))
        (Printf.sprintf "expected %S in wasm subset" token)
  in
  let string_literal () =
    skip_trivia ();
    let lo = !pos in
    (match peek () with
     | Some '"' -> incr pos
     | _ -> unsupported lo (min n (lo + 1)) "expected a string literal");
    let buf = Buffer.create 32 in
    let rec go () =
      if !pos >= n then unsupported lo n "unterminated string literal";
      match src.[!pos] with
      | '"' -> incr pos
      | '\\' ->
          incr pos;
          if !pos >= n then unsupported lo n "unterminated string literal";
          (match src.[!pos] with
           | 'n' -> Buffer.add_char buf '\n'
           | 't' -> Buffer.add_char buf '\t'
           | 'r' -> Buffer.add_char buf '\r'
           | '\\' -> Buffer.add_char buf '\\'
           | '"' -> Buffer.add_char buf '"'
           | '\'' -> Buffer.add_char buf '\''
           | 'x' ->
               if !pos + 2 >= n then
                 unsupported lo n "bad \\x escape in string literal";
               let hex =
                 int_of_string_opt ("0x" ^ String.sub src (!pos + 1) 2)
               in
               (match hex with
                | Some v -> Buffer.add_char buf (Char.chr v)
                | None -> unsupported lo n "bad \\x escape in string literal");
               pos := !pos + 2
           | c when c >= '0' && c <= '9' ->
               if !pos + 2 >= n then
                 unsupported lo n "bad decimal escape in string literal";
               let dec = int_of_string_opt (String.sub src !pos 3) in
               (match dec with
                | Some v when v <= 255 -> Buffer.add_char buf (Char.chr v)
                | _ ->
                    unsupported lo n "bad decimal escape in string literal");
               pos := !pos + 2
           | c ->
               unsupported lo (!pos + 1)
                 (Printf.sprintf "unsupported escape \\%c in string literal" c));
          incr pos;
          go ()
      | c ->
          Buffer.add_char buf c;
          incr pos;
          go ()
    in
    go ();
    Buffer.contents buf
  in
  let stmt () =
    skip_trivia ();
    let lo = !pos in
    let _, w = word () in
    let head =
      if w = "let" then (
        expect lo "()";
        expect lo "=";
        snd (word ()))
      else w
    in
    match head with
    | "print_endline" -> Print (string_literal () ^ "\n")
    | "print_string" -> Print (string_literal ())
    | "exit" ->
        skip_trivia ();
        let ilo = !pos in
        if peek () = Some '-' then incr pos;
        while !pos < n && src.[!pos] >= '0' && src.[!pos] <= '9' do
          incr pos
        done;
        (match int_of_string_opt (String.sub src ilo (!pos - ilo)) with
         | Some v -> Exit v
         | None -> unsupported lo !pos "exit needs an integer literal")
    | "" ->
        unsupported lo (min n (lo + 1))
          "unsupported construct in wasm subset (expected print_endline, \
           print_string, or exit)"
    | other ->
        unsupported lo !pos
          (Printf.sprintf
             "unsupported construct %S in wasm subset (expected \
              print_endline, print_string, or exit)"
             other)
  in
  let rec collect acc =
    skip_trivia ();
    if !pos >= n then List.rev acc
    else
      let s = stmt () in
      (match s with
       | Exit _ ->
           skip_trivia ();
           if !pos < n then
             unsupported !pos n "statements after exit are unsupported"
       | Print _ -> ());
      collect (s :: acc)
  in
  match collect [] with
  | [] -> unsupported 0 n "empty program: nothing to compile in wasm subset"
  | stmts -> stmts

(* --- minimal codegen -------------------------------------------- *)

let data_base = 1024

let leb_u buf v =
  let rec go v =
    let byte = v land 0x7f in
    let rest = v lsr 7 in
    if rest = 0 then Buffer.add_char buf (Char.chr byte)
    else (
      Buffer.add_char buf (Char.chr (byte lor 0x80));
      go rest)
  in
  go v

let leb_s buf v =
  let rec go v =
    let byte = v land 0x7f in
    let rest = v asr 7 in
    if (rest = 0 && byte land 0x40 = 0) || (rest = -1 && byte land 0x40 <> 0)
    then Buffer.add_char buf (Char.chr byte)
    else (
      Buffer.add_char buf (Char.chr (byte lor 0x80));
      go rest)
  in
  go v

let section buf id body =
  Buffer.add_char buf (Char.chr id);
  leb_u buf (Buffer.length body);
  Buffer.add_buffer buf body

let wasm_name buf s =
  leb_u buf (String.length s);
  Buffer.add_string buf s

(* Layout per proposed contract: import env.print (i32 ptr, i32
   len) -> (), exported memory (1 page), exported _start () -> i32
   returning the exit code, print payloads in one active data
   segment at [data_base]. *)
let emit (stmts : stmt list) : string * string =
  let payload = Buffer.create 64 in
  let prints = ref [] in
  let exit_code = ref 0 in
  List.iter
    (function
      | Print s ->
          prints := (data_base + Buffer.length payload, String.length s) :: !prints;
          Buffer.add_string payload s
      | Exit v -> exit_code := v)
    stmts;
  let prints = List.rev !prints in
  let buf = Buffer.create 256 in
  Buffer.add_string buf "\x00asm\x01\x00\x00\x00";
  (* type: (i32,i32)->() ; ()->i32 *)
  let body = Buffer.create 16 in
  leb_u body 2;
  Buffer.add_string body "\x60\x02\x7f\x7f\x00";
  Buffer.add_string body "\x60\x00\x01\x7f";
  section buf 1 body;
  (* import env.print : type 0 *)
  let body = Buffer.create 16 in
  leb_u body 1;
  wasm_name body "env";
  wasm_name body "print";
  Buffer.add_string body "\x00";
  leb_u body 0;
  section buf 2 body;
  (* function _start : type 1 *)
  let body = Buffer.create 4 in
  leb_u body 1;
  leb_u body 1;
  section buf 3 body;
  (* memory 1 page *)
  let body = Buffer.create 4 in
  leb_u body 1;
  Buffer.add_string body "\x00\x01";
  section buf 5 body;
  (* exports: memory, _start (func 1) *)
  let body = Buffer.create 24 in
  leb_u body 2;
  wasm_name body "memory";
  Buffer.add_string body "\x02\x00";
  wasm_name body "_start";
  Buffer.add_string body "\x00\x01";
  section buf 7 body;
  (* code *)
  let fn = Buffer.create 64 in
  Buffer.add_char fn '\x00';
  (* no locals *)
  List.iter
    (fun (ptr, len) ->
      Buffer.add_char fn '\x41';
      leb_s fn ptr;
      Buffer.add_char fn '\x41';
      leb_s fn len;
      Buffer.add_string fn "\x10\x00")
    prints;
  Buffer.add_char fn '\x41';
  leb_s fn !exit_code;
  Buffer.add_char fn '\x0b';
  let body = Buffer.create 80 in
  leb_u body 1;
  leb_u body (Buffer.length fn);
  Buffer.add_buffer body fn;
  section buf 10 body;
  (* data *)
  if Buffer.length payload > 0 then (
    let body = Buffer.create (Buffer.length payload + 16) in
    leb_u body 1;
    Buffer.add_string body "\x00\x41";
    leb_s body data_base;
    Buffer.add_char body '\x0b';
    leb_u body (Buffer.length payload);
    Buffer.add_buffer body payload;
    section buf 11 body);
  let wat_escape s =
    let b = Buffer.create (String.length s) in
    String.iter
      (fun c ->
        let code = Char.code c in
        if code >= 0x20 && code < 0x7f && c <> '"' && c <> '\\' then
          Buffer.add_char b c
        else Buffer.add_string b (Printf.sprintf "\\%02x" code))
      s;
    Buffer.contents b
  in
  let wat = Buffer.create 256 in
  Buffer.add_string wat
    "(module\n  (import \"env\" \"print\" (func $print (param i32 i32)))\n  \
     (memory (export \"memory\") 1)\n  (func (export \"_start\") (result \
     i32)\n";
  List.iter
    (fun (ptr, len) ->
      Buffer.add_string wat
        (Printf.sprintf "    i32.const %d\n    i32.const %d\n    call $print\n"
           ptr len))
    prints;
  Buffer.add_string wat
    (Printf.sprintf "    i32.const %d)\n" !exit_code);
  if Buffer.length payload > 0 then
    Buffer.add_string wat
      (Printf.sprintf "  (data (i32.const %d) \"%s\")\n" data_base
         (wat_escape (Buffer.contents payload)));
  Buffer.add_string wat ")\n";
  (Buffer.contents buf, Buffer.contents wat)

let backend_name = "minimal-hello"

(* Pure backend: [program] is the input source text; the caller
   owns file IO and artifact presentation. *)
let compile (options : options) (program : string) : compile_result =
  if options.target <> Wasm then
    {
      bytes = None;
      wat = None;
      diagnostics =
        [
          diag "WASM_UNSUPPORTED"
            "--target=asm is not handled by wasm mode; no artifact produced";
        ];
    }
  else
    try
      let bytes, wat = emit (parse_program program) in
      { bytes = Some bytes; wat = Some wat; diagnostics = [] }
    with Unsupported d -> { bytes = None; wat = None; diagnostics = [ d ] }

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

let report_json ~status ?(backend = backend_name) (options : options)
    diagnostics =
  Printf.sprintf
    "{\"mode\":\"wasm\",\"target\":%s,\"status\":%s,\"version\":%s,\
     \"commit\":%s,\"backend\":%s,\"input\":%s,\"output\":%s,\
     \"opt\":%d,\"emit_wat\":%b,\"diagnostics\":[%s]}"
    (json_string (target_name options.target))
    (json_string status) (json_string release_version)
    (json_string base_commit) (json_string backend)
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
                 (report_json ~status:"ready" options
                    [
                      diag "WASM_SUBSET"
                        "minimal hello subset backend (print_endline / \
                         print_string / exit) per proposed contract in \
                         docs/WASM-MODE.md, pending ruling; anything \
                         outside the subset is explicit unsupported";
                    ]);
               0
           | Some input -> (
               (* Caller owns IO: read source, write artifacts only
                  on success; unsupported creates no file. *)
               let read_all path =
                 let ic = open_in_bin path in
                 let len = in_channel_length ic in
                 let s = really_input_string ic len in
                 close_in ic;
                 s
               in
               let write_all path data =
                 let oc = open_out_bin path in
                 output_string oc data;
                 close_out oc
               in
               match
                 (try Ok (read_all input)
                  with Sys_error msg -> Error msg)
               with
               | Error msg ->
                   print_endline
                     (report_json ~status:"error" options
                        [ diag "WASM_INPUT_ERROR" msg ]);
                   1
               | Ok source -> (
                   let result = compile options source in
                   match result.bytes with
                   | None ->
                       print_endline
                         (report_json ~status:"unsupported" options
                            result.diagnostics);
                       1
                   | Some bytes ->
                       let output =
                         match options.output with
                         | Some o -> o
                         | None ->
                             (try Filename.remove_extension input
                              with Invalid_argument _ -> input)
                             ^ ".wasm"
                       in
                       (try
                          write_all output bytes;
                          if options.emit_wat then
                            write_all
                              ((try Filename.remove_extension output
                                with Invalid_argument _ -> output)
                               ^ ".wat")
                              (Option.value result.wat ~default:"");
                          print_endline
                            (report_json ~status:"ok"
                               { options with output = Some output } []);
                          0
                        with Sys_error msg ->
                          print_endline
                            (report_json ~status:"error" options
                               [ diag "WASM_OUTPUT_ERROR" msg ]);
                          1)))))
