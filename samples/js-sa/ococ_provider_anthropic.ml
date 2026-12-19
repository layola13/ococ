(* ococ real-module subset: lib/provider_anthropic.ml (1933 lines)
   embedded verbatim as module Provider_anthropic below, with its
   dependency closure (global_paths, json, message, mime, provider_error, stream, turn, which_util, effort_updates, ai_core, ai_tool_stream, ai_freeform, provider_openai;
   12621 source lines total, the largest ococ subset yet)
   embedded verbatim ahead of it in ocamldep order, plus a driver
   exercising request lowering (system/tools/tool_choice/thinking/
   cache markers), required betas, thinking-budget fitting, finish
   reason and usage mapping, and the SSE event state machine over a
   canned stream (thinking + text + tool_use + overloaded error).
   Module bodies are unmodified. models_catalog's closure pulls
   service/http_engine/aisdk_native and far more; api_with's closure
   is 20223 lines across 27 modules. Full-program build-js still
   stops at the frontend: ocaml_uname_field has no primitive row
   in komodo main 10142b1 (0.1.37), komodo claimed the row queued
   after slimcall (group 68631). *)

module Global_paths = struct
(* Global paths mirror opencode packages/util/src/global.ts and
   global-roots.ts, and the [debug paths] output order. *)

type t = {
  home : string;
  data : string;
  cache : string;
  config : string;
  state : string;
  tmp : string;
  bin : string;
  log : string;
  repos : string;
  db : string;
}

let join dir name =
  if dir = "" then name
  else if dir.[String.length dir - 1] = '/' then dir ^ name
  else dir ^ "/" ^ name

let join_all dir parts = List.fold_left join dir parts

(* JavaScript [process.env.X || fallback]: empty string falls back. *)
let env_or env name fallback =
  match env name with Some value when value <> "" -> value | _ -> fallback

(* Node path.resolve(data, filename): an absolute filename wins,
   a relative one resolves against [data], and a relative [data]
   resolves against the cwd; "." and ".." segments collapse.
   OPENCODE_DB uses [??] in the original, so an empty value is
   kept and resolves to the data directory itself. *)
let resolve_path base name =
  let path =
    if String.length name > 0 && name.[0] = '/' then name
    else if String.length base > 0 && base.[0] = '/' then join base name
    else join (join (Sys.getcwd ()) base) name
  in
  let parts = String.split_on_char '/' path in
  let rec go acc = function
    | [] -> List.rev acc
    | "" :: rest | "." :: rest -> go acc rest
    | ".." :: rest -> (
        match acc with _ :: tail -> go tail rest | [] -> go [] rest)
    | part :: rest -> go (part :: acc) rest
  in
  "/" ^ String.concat "/" (go [] parts)

let database_path env data =
  let filename =
    match env "OPENCODE_DB" with Some value -> value | None -> "opencode.db"
  in
  if filename = ":memory:" then filename else resolve_path data filename

(* os.homedir(): $HOME when set and non-empty, else the passwd
   entry for the current uid. *)
let os_home env =
  match env "HOME" with
  | Some value when value <> "" -> value
  | _ -> (
      try (Unix.getpwuid (Unix.getuid ())).Unix.pw_dir
      with Not_found | Unix.Unix_error _ -> "")

let mkdir_p dir =
  let rec go path =
    if path = "" || path = "/" || path = "." then ()
    else if Sys.file_exists path then ()
    else begin
      go (Filename.dirname path);
      try Unix.mkdir path 0o755 with Unix.Unix_error _ -> ()
    end
  in
  go dir

(* Global.acquire in the original creates every global directory
   before any command runs (even --help/--version). *)
let ensure_directories paths =
  List.iter mkdir_p
    [ paths.data; paths.config; paths.state; paths.log; paths.bin;
      paths.repos; paths.tmp ]

let of_env env =
  let os_home = os_home env in
  (* OPENCODE_TEST_HOME only overrides the reported home
     (global.ts Path.home); the XDG roots still resolve from
     os.homedir(). *)
  let home =
    match env "OPENCODE_TEST_HOME" with Some value -> value | None -> os_home
  in
  let root_home = os_home in
  let data =
    join (env_or env "XDG_DATA_HOME" (join_all root_home [ ".local"; "share" ]))
      "opencode"
  in
  let cache =
    join (env_or env "XDG_CACHE_HOME" (join root_home ".cache")) "opencode"
  in
  let config_root =
    join (env_or env "XDG_CONFIG_HOME" (join root_home ".config")) "opencode"
  in
  (* cli/index.ts passes OPENCODE_CONFIG_DIR only when truthy,
     so an empty value falls back to the XDG config root. *)
  let config =
    match env "OPENCODE_CONFIG_DIR" with
    | Some value when value <> "" -> value
    | _ -> config_root
  in
  let state =
    join (env_or env "XDG_STATE_HOME" (join_all root_home [ ".local"; "state" ]))
      "opencode"
  in
  let tmp = join (env_or env "TMPDIR" "/tmp") "opencode" in
  {
    home;
    data;
    cache;
    config;
    state;
    tmp;
    bin = join cache "bin";
    log = join data "log";
    repos = join data "repos";
    db = database_path env data;
  }

let current () = of_env Sys.getenv_opt

(* Same order as [opencode debug paths]. *)
let entries paths =
  [
    ("home", paths.home);
    ("data", paths.data);
    ("cache", paths.cache);
    ("config", paths.config);
    ("state", paths.state);
    ("tmp", paths.tmp);
    ("bin", paths.bin);
    ("log", paths.log);
    ("repos", paths.repos);
    ("db", paths.db);
  ]

let names =
  [ "db"; "home"; "data"; "config"; "cache"; "state"; "tmp"; "bin"; "log";
    "repos" ]

let get paths name = List.assoc_opt name (entries paths)

(* global.ts acquire: data/config/state/log/bin/repos/tmp are
   created recursively on every CLI start (even --help). *)
let ensure_dirs paths =
  let rec mkdir_p dir =
    if dir <> "" && dir <> "." && dir <> "/" then begin
      if not (Sys.file_exists dir) then begin
        mkdir_p (Filename.dirname dir);
        try Unix.mkdir dir 0o755
        with Unix.Unix_error (Unix.EEXIST, _, _) -> ()
      end
    end
  in
  List.iter
    (fun dir -> try mkdir_p dir with _ -> ())
    [ paths.data; paths.config; paths.state; paths.log; paths.bin;
      paths.repos; paths.tmp ]

end

module Json = struct
(* JSON / JSONC values, mirroring how opencode parses configuration:
   core/src/config.ts uses jsonc-parser with allowTrailingComma, so
   comments and trailing commas are accepted in opencode.json and
   opencode.jsonc alike. Numbers keep their source text so printing
   round-trips exactly. *)

type t =
  | Null
  | Bool of bool
  | Number of string
  | String of string
  | Array of t list
  | Object of (string * t) list

type error = { message : string; offset : int; line : int; column : int }

let error_to_string e =
  Printf.sprintf "%s at line %d column %d" e.message e.line e.column

(* Bun JSON.parse SyntaxError wording (the original runtime):
   "SyntaxError: JSON Parse error: <detail>". Detail classes
   verified against Bun 1.4.4 for the common malformations. *)
let syntax_error_string text (e : error) =
  let trimmed = String.trim text in
  let detail =
    if trimmed = "" then "Unexpected EOF"
    else if
      (* unterminated string: odd unescaped quotes *)
      let quotes = ref 0 in
      String.iteri
        (fun i c ->
          if c = '"' && (i = 0 || text.[i - 1] <> '\\') then incr quotes)
        text;
      !quotes mod 2 = 1
    then "Unterminated string"
    else if e.offset >= String.length text then "Unexpected EOF"
    else
      let c = text.[e.offset] in
      match c with
      | '}' | ']' | ':' | ',' ->
          if
            c = '}' && e.offset > 0
            && (let j = ref (e.offset - 1) in
                while !j >= 0 && (text.[!j] = ' ' || text.[!j] = '\n'
                                  || text.[!j] = '\t' || text.[!j] = '\r')
                do decr j done;
                !j >= 0 && text.[!j] = ',')
          then "Property name must be a string literal"
          else Printf.sprintf "Unexpected token '%c'" c
      | _ ->
          if
            trimmed.[0] = '{'
            && not (String.contains trimmed ':')
          then "Expected '}'"
          else if
            (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
          then
            let j = ref e.offset in
            while
              !j < String.length text
              && ((text.[!j] >= 'a' && text.[!j] <= 'z')
                  || (text.[!j] >= 'A' && text.[!j] <= 'Z'))
            do incr j done;
            Printf.sprintf "Unexpected identifier %S"
              (String.sub text e.offset (!j - e.offset))
          else Printf.sprintf "Unexpected token '%c'" c
  in
  "SyntaxError: JSON Parse error: " ^ detail

let find key = function
  | Object fields ->
      List.find_map
        (fun (k, v) -> if String.equal k key then Some v else None)
        fields
  | _ -> None

let as_string = function String s -> Some s | _ -> None
let as_bool = function Bool b -> Some b | _ -> None
let as_array = function Array items -> Some items | _ -> None
let as_object = function Object fields -> Some fields | _ -> None

let as_float = function
  | Number raw -> float_of_string_opt raw
  | _ -> None

let as_int value =
  match as_float value with
  | Some f when Float.is_integer f && abs_float f < 9.007199254740992e15 ->
      Some (int_of_float f)
  | _ -> None

let rec equal a b =
  match (a, b) with
  | Null, Null -> true
  | Bool x, Bool y -> x = y
  | Number x, Number y -> (
      match (float_of_string_opt x, float_of_string_opt y) with
      | Some fx, Some fy -> fx = fy
      | _ -> x = y)
  | String x, String y -> x = y
  | Array xs, Array ys ->
      List.length xs = List.length ys && List.for_all2 equal xs ys
  | Object xs, Object ys ->
      List.length xs = List.length ys
      && List.for_all
           (fun (key, value) ->
             match find key (Object ys) with
             | Some other -> equal value other
             | None -> false)
           xs
  | _ -> false

(* --- printing --- *)

let escape_into buf s =
  Buffer.add_char buf '"';
  String.iter
    (fun c ->
      match c with
      | '"' -> Buffer.add_string buf "\\\""
      | '\\' -> Buffer.add_string buf "\\\\"
      | '\n' -> Buffer.add_string buf "\\n"
      | '\r' -> Buffer.add_string buf "\\r"
      | '\t' -> Buffer.add_string buf "\\t"
      | '\b' -> Buffer.add_string buf "\\b"
      | '\012' -> Buffer.add_string buf "\\f"
      | c when Char.code c < 0x20 ->
          Buffer.add_string buf (Printf.sprintf "\\u%04x" (Char.code c))
      | c -> Buffer.add_char buf c)
    s;
  Buffer.add_char buf '"'

let to_string value =
  let buf = Buffer.create 256 in
  let rec go = function
    | Null -> Buffer.add_string buf "null"
    | Bool true -> Buffer.add_string buf "true"
    | Bool false -> Buffer.add_string buf "false"
    | Number raw -> Buffer.add_string buf raw
    | String s -> escape_into buf s
    | Array items ->
        Buffer.add_char buf '[';
        List.iteri
          (fun i item ->
            if i > 0 then Buffer.add_char buf ',';
            go item)
          items;
        Buffer.add_char buf ']'
    | Object fields ->
        Buffer.add_char buf '{';
        List.iteri
          (fun i (key, item) ->
            if i > 0 then Buffer.add_char buf ',';
            escape_into buf key;
            Buffer.add_char buf ':';
            go item)
          fields;
        Buffer.add_char buf '}'
  in
  go value;
  Buffer.contents buf

let to_string_pretty value =
  let buf = Buffer.create 256 in
  let rec go indent = function
    | Array [] -> Buffer.add_string buf "[]"
    | Object [] -> Buffer.add_string buf "{}"
    | Array items ->
        Buffer.add_string buf "[\n";
        List.iteri
          (fun i item ->
            Buffer.add_string buf (String.make (indent + 2) ' ');
            go (indent + 2) item;
            if i < List.length items - 1 then Buffer.add_char buf ',';
            Buffer.add_char buf '\n')
          items;
        Buffer.add_string buf (String.make indent ' ');
        Buffer.add_char buf ']'
    | Object fields ->
        Buffer.add_string buf "{\n";
        List.iteri
          (fun i (key, item) ->
            Buffer.add_string buf (String.make (indent + 2) ' ');
            escape_into buf key;
            Buffer.add_string buf ": ";
            go (indent + 2) item;
            if i < List.length fields - 1 then Buffer.add_char buf ',';
            Buffer.add_char buf '\n')
          fields;
        Buffer.add_string buf (String.make indent ' ');
        Buffer.add_char buf '}'
    | scalar -> Buffer.add_string buf (to_string scalar)
  in
  go 0 value;
  Buffer.contents buf

(* --- parsing (JSONC: comments and trailing commas allowed) --- *)

exception Parse_error of error

let parse input =
  let len = String.length input in
  let pos = ref 0 in
  let fail_at offset message =
    let line = ref 1 and line_start = ref 0 in
    for i = 0 to min offset len - 1 do
      if input.[i] = '\n' then begin
        incr line;
        line_start := i + 1
      end
    done;
    raise
      (Parse_error
         { message; offset; line = !line; column = offset - !line_start + 1 })
  in
  let fail message = fail_at !pos message in
  (* Allocation-free peek: [Some c] per character allocated a
     block on every step of the catalog decode. *)
  let at_end () = !pos >= len in
  let peek_is c = !pos < len && input.[!pos] = c in
  let rec skip_space_and_comments () =
    (* A leading UTF-8 BOM is accepted by jsonc-parser/Bun. *)
    if
      !pos = 0 && len >= 3 && input.[0] = '\xef' && input.[1] = '\xbb'
      && input.[2] = '\xbf'
    then begin
      pos := 3;
      skip_space_and_comments ()
    end
    else if peek_is ' ' || peek_is '\t' || peek_is '\n' || peek_is '\r'
    then begin
      incr pos;
      skip_space_and_comments ()
    end
    else if peek_is '/' && !pos + 1 < len && input.[!pos + 1] = '/' then begin
      while !pos < len && input.[!pos] <> '\n' do
        incr pos
      done;
      skip_space_and_comments ()
    end
    else if peek_is '/' && !pos + 1 < len && input.[!pos + 1] = '*' then begin
      let start = !pos in
      pos := !pos + 2;
      let rec scan () =
        if !pos + 1 >= len then fail_at start "Unterminated comment"
        else if input.[!pos] = '*' && input.[!pos + 1] = '/' then
          pos := !pos + 2
        else begin
          incr pos;
          scan ()
        end
      in
      scan ();
      skip_space_and_comments ()
    end
  in
  let expect_char c =
    if peek_is c then incr pos
    else fail (Printf.sprintf "Expected '%c'" c)
  in
  let utf8_encode buf code =
    if code < 0x80 then Buffer.add_char buf (Char.chr code)
    else if code < 0x800 then begin
      Buffer.add_char buf (Char.chr (0xC0 lor (code lsr 6)));
      Buffer.add_char buf (Char.chr (0x80 lor (code land 0x3F)))
    end
    else if code < 0x10000 then begin
      Buffer.add_char buf (Char.chr (0xE0 lor (code lsr 12)));
      Buffer.add_char buf (Char.chr (0x80 lor ((code lsr 6) land 0x3F)));
      Buffer.add_char buf (Char.chr (0x80 lor (code land 0x3F)))
    end
    else begin
      Buffer.add_char buf (Char.chr (0xF0 lor (code lsr 18)));
      Buffer.add_char buf (Char.chr (0x80 lor ((code lsr 12) land 0x3F)));
      Buffer.add_char buf (Char.chr (0x80 lor ((code lsr 6) land 0x3F)));
      Buffer.add_char buf (Char.chr (0x80 lor (code land 0x3F)))
    end
  in
  let parse_hex4 () =
    if !pos + 4 > len then fail "Invalid unicode escape";
    let value = ref 0 in
    for i = 0 to 3 do
      let c = input.[!pos + i] in
      let digit =
        match c with
        | '0' .. '9' -> Char.code c - Char.code '0'
        | 'a' .. 'f' -> Char.code c - Char.code 'a' + 10
        | 'A' .. 'F' -> Char.code c - Char.code 'A' + 10
        | _ -> fail "Invalid unicode escape"
      in
      value := (!value * 16) + digit
    done;
    pos := !pos + 4;
    !value
  in
  let parse_string () =
    expect_char '"';
    let buf = Buffer.create 64 in
    let rec loop () =
      (* Copy the plain run in one substring instead of a
         peek/alloc/add_char per character. *)
      let start = !pos in
      while
        !pos < len
        &&
        let c = input.[!pos] in
        c <> '"' && c <> '\\' && Char.code c >= 0x20
      do
        incr pos
      done;
      if !pos > start then
        Buffer.add_substring buf input start (!pos - start);
      if at_end () then fail "Unterminated string"
      else
        match input.[!pos] with
        | '"' ->
            incr pos;
            Buffer.contents buf
        | '\\' -> (
            incr pos;
            if at_end () then fail "Unterminated string"
            else
              let esc = input.[!pos] in
              incr pos;
              (match esc with
               | '"' -> Buffer.add_char buf '"'
               | '\\' -> Buffer.add_char buf '\\'
               | '/' -> Buffer.add_char buf '/'
               | 'b' -> Buffer.add_char buf '\b'
               | 'f' -> Buffer.add_char buf '\012'
               | 'n' -> Buffer.add_char buf '\n'
               | 'r' -> Buffer.add_char buf '\r'
               | 't' -> Buffer.add_char buf '\t'
               | 'u' ->
                   let code = parse_hex4 () in
                   if code >= 0xD800 && code <= 0xDBFF then begin
                     if
                       !pos + 1 < len
                       && input.[!pos] = '\\'
                       && input.[!pos + 1] = 'u'
                     then begin
                       pos := !pos + 2;
                       let low = parse_hex4 () in
                       if low >= 0xDC00 && low <= 0xDFFF then
                         utf8_encode buf
                           (0x10000 + ((code - 0xD800) lsl 10) + (low - 0xDC00))
                       else utf8_encode buf 0xFFFD
                     end
                     else utf8_encode buf 0xFFFD
                   end
                   else if code >= 0xDC00 && code <= 0xDFFF then
                     utf8_encode buf 0xFFFD
                   else utf8_encode buf code
               | _ -> fail "Invalid escape sequence");
              loop ())
        | _ -> fail "Control character in string"
    in
    loop ()
  in
  let parse_number () =
    let start = !pos in
    let digit_at i = i < len && input.[i] >= '0' && input.[i] <= '9' in
    if peek_is '-' then incr pos;
    (if at_end () then fail_at start "Invalid number"
     else
       match input.[!pos] with
       | '0' -> incr pos
       | '1' .. '9' ->
         while digit_at !pos do
           incr pos
         done
     | _ -> fail_at start "Invalid number");
    if peek_is '.' then begin
      incr pos;
      if not (digit_at !pos) then fail "Invalid number";
      while digit_at !pos do
        incr pos
      done
    end;
    (match if at_end () then '\000' else input.[!pos] with
     | 'e' | 'E' ->
         incr pos;
         (if peek_is '+' || peek_is '-' then incr pos);
         if not (digit_at !pos) then fail "Invalid number";
         while digit_at !pos do
           incr pos
         done
     | _ -> ());
    Number (String.sub input start (!pos - start))
  in
  let parse_literal word value =
    let start = !pos in
    if !pos + String.length word <= len
       && String.sub input !pos (String.length word) = word
    then begin
      pos := !pos + String.length word;
      value
    end
    else fail_at start ("Expected " ^ word)
  in
  (* JS object semantics: a duplicate key keeps its first
     position and takes the last value. *)
  let dedup_fields fields =
    let count = List.length fields in
    if count < 2 then fields
    else if count <= 32 then begin
      let rec has_dup = function
        | [] -> false
        | (key, _) :: rest ->
            List.exists (fun (k, _) -> String.equal k key) rest || has_dup rest
      in
      if not (has_dup fields) then fields
      else
        List.fold_left
          (fun acc (key, value) ->
            if List.exists (fun (k, _) -> String.equal k key) acc then
              List.map
                (fun (k, v) -> if String.equal k key then (k, value) else (k, v))
                acc
            else acc @ [ (key, value) ])
          [] fields
    end
    else begin
      let seen = Hashtbl.create 64 in
      let order = ref [] in
      List.iter
        (fun (key, value) ->
          if not (Hashtbl.mem seen key) then order := key :: !order;
          Hashtbl.replace seen key value)
        fields;
      List.rev_map (fun key -> (key, Hashtbl.find seen key)) !order
    end
  in
  (* Cooperative yield on large inputs: the catalog decode runs
     on a background thread, but OCaml systhreads share one
     runtime lock, so an 800ms multi-MB parse starves the TUI
     draw/input thread for its whole duration (draw measured at
     100-200ms/frame during startup catalog decode). Yielding
     every few thousand values lets frames interleave; small
     inputs never yield. *)
  let values = ref 0 in
  (* Depth cap (audit V3): unbounded nesting overflowed the
     stack (segfault) on hostile config/provider JSON. *)
  let max_depth = 512 in
  let rec parse_value depth =
    if depth > max_depth then fail "Maximum JSON nesting depth exceeded";
    if len > 262_144 then begin
      incr values;
      if !values land 0xFFF = 0 then Thread.yield ()
    end;
    skip_space_and_comments ();
    if at_end () then fail "Unexpected end of input"
    else
      match input.[!pos] with
      | '{' -> parse_object depth
      | '[' -> parse_array depth
      | '"' -> String (parse_string ())
      | 't' -> parse_literal "true" (Bool true)
      | 'f' -> parse_literal "false" (Bool false)
      | 'n' -> parse_literal "null" Null
      | '-' | '0' .. '9' -> parse_number ()
      | c -> fail (Printf.sprintf "Unexpected character '%c'" c)
  and parse_array depth =
    expect_char '[';
    skip_space_and_comments ();
    if peek_is ']' then begin
      incr pos;
      Array []
    end
    else
      let rec items acc =
        let value = parse_value (depth + 1) in
        skip_space_and_comments ();
        if at_end () then fail "Expected ',' or ']'"
        else
          match input.[!pos] with
          | ',' ->
              incr pos;
              skip_space_and_comments ();
              if peek_is ']' then begin
                incr pos;
                Array (List.rev (value :: acc))
              end
              else items (value :: acc)
          | ']' ->
              incr pos;
              Array (List.rev (value :: acc))
          | _ -> fail "Expected ',' or ']'"
      in
      items []
  and parse_object depth =
    expect_char '{';
    skip_space_and_comments ();
    if peek_is '}' then begin
      incr pos;
      Object []
    end
    else
      let rec fields acc =
        skip_space_and_comments ();
        let key =
          if peek_is '"' then parse_string ()
          else fail "Expected string key"
        in
        skip_space_and_comments ();
        expect_char ':';
        let value = parse_value (depth + 1) in
        skip_space_and_comments ();
        if at_end () then fail "Expected ',' or '}'"
        else
          match input.[!pos] with
          | ',' ->
              incr pos;
              skip_space_and_comments ();
              if peek_is '}' then begin
                incr pos;
                Object (dedup_fields (List.rev ((key, value) :: acc)))
              end
              else fields ((key, value) :: acc)
          | '}' ->
              incr pos;
              Object (dedup_fields (List.rev ((key, value) :: acc)))
          | _ -> fail "Expected ',' or '}'"
      in
      fields []
  in
  try
    let value = parse_value 0 in
    skip_space_and_comments ();
    if !pos <> len then fail "Unexpected trailing content";
    Ok value
  with Parse_error error -> Error error

let parse_exn input =
  match parse input with
  | Ok value -> value
  | Error error -> failwith (error_to_string error)

end

module Message = struct
(* Session message model aligned with opencode packages/schema:
   session-message.ts (Session.Message.Info), session-id.ts,
   identifier.ts, model.ts (Model.Ref), tool.ts (Tool.Content),
   token-usage.ts, session-error.ts.

   Current opencode has no separate "part" records in the current
   contract: an assistant message carries [content], an array of
   AssistantContent tagged [text] / [reasoning] / [tool]. The old
   message.part.* surface is V1-only. Field names below follow the
   original JSON naming (providerID, credentialID, rawFinish, ...).
   Times are DateTimeUtcFromMillis: milliseconds since epoch. *)

module Identifier = struct
  (* identifier.ts: 26 chars, 12 hex chars of time/counter then
     14 base62 random chars. ascending for msg_, descending for ses_. *)
  let chars =
    "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"

  let last_timestamp = ref 0L
  let counter = ref 0

  let create ~descending =
    let timestamp =
      Int64.of_float (Unix.gettimeofday () *. 1000.)
    in
    if timestamp <> !last_timestamp then begin
      last_timestamp := timestamp;
      counter := 0
    end;
    incr counter;
    let current =
      Int64.add (Int64.shift_left timestamp 12) (Int64.of_int !counter)
    in
    let value = if descending then Int64.lognot current else current in
    let time =
      String.init 12 (fun i ->
          let byte_index = i / 2 in
          let byte =
            Int64.to_int
              (Int64.logand
                 (Int64.shift_right_logical value (40 - (8 * byte_index)))
                 0xffL)
          in
          let nibble = if i mod 2 = 0 then byte lsr 4 else byte land 0xf in
          "0123456789abcdef".[nibble])
    in
    let random =
      String.init 14 (fun _ -> chars.[Random.int 62])
    in
    time ^ random

  let ascending () = create ~descending:false
  let descending () = create ~descending:true
end

let () = Random.self_init ()

(* Session.Message.ID: "msg_" ^ ascending() *)
let create_id () = "msg_" ^ Identifier.ascending ()

(* Session.ID: "ses_" ^ descending() *)
let create_session_id () = "ses_" ^ Identifier.descending ()

type json =
  | Null
  | Bool of bool
  | Int of int
  | Float of float
  | String of string
  | Array of json list
  | Object of (string * json) list

(* Model.Ref *)
type model_ref = { id : string; providerID : string; variant : string option }

let parse_model_ref input =
  match String.index_opt input '/' with
  | None | Some 0 -> invalid_arg ("Invalid model reference: " ^ input)
  | Some provider_end ->
      let providerID = String.sub input 0 provider_end in
      let rest =
        String.sub input (provider_end + 1)
          (String.length input - provider_end - 1)
      in
      let id, variant =
        match String.index_opt rest '#' with
        | None -> (rest, None)
        | Some i ->
            ( String.sub rest 0 i,
              Some (String.sub rest (i + 1) (String.length rest - i - 1)) )
      in
      if
        id = "" || String.contains providerID '#'
        || (match variant with
            | Some v -> v = "" || String.contains v '#'
            | None -> false)
      then invalid_arg ("Invalid model reference: " ^ input);
      { id; providerID; variant }

let model_ref_to_string ref =
  ref.providerID ^ "/" ^ ref.id
  ^ (match ref.variant with None -> "" | Some v -> "#" ^ v)

(* SessionError.Error *)
type error = {
  type_ : string;
  message : string;
  status : int option;
  retryAfterMs : int option;
}

(* to-session-error.ts classification for errors that reach a
   surface as a bare message string: the free-usage refusal
   (429 FreeUsageLimitError, wording from runner_provider) is
   provider.free-limit, which drives the FreeLimitNotice and
   the Go upsell; everything else stays unknown. *)
let error_of_message message =
  let contains needle =
    let n = String.length message and m = String.length needle in
    let rec go i =
      i + m <= n && (String.sub message i m = needle || go (i + 1))
    in
    go 0
  in
  let type_ =
    if
      contains "FreeUsageLimitError"
      || contains "Free usage limit reached"
    then "provider.free-limit"
    else "unknown"
  in
  { type_; message; status = None; retryAfterMs = None }

(* to-session-error.ts legacyNames: a provider failure kind
   (rate-limit, quota, auth, ...) becomes its session error type
   (provider.rate-limit, ...) at every surface that records or
   reports it; already-normalized types pass through. *)
let normalize_error (error : error) : error =
  let starts prefix =
    String.length error.type_ >= String.length prefix
    && String.sub error.type_ 0 (String.length prefix) = prefix
  in
  if
    starts "provider." || starts "compaction." || starts "tool."
    || List.mem error.type_ [ "unknown"; "aborted"; "output-limit" ]
  then error
  else
    let type_ =
      match error.type_ with
      | "rate-limit" -> "provider.rate-limit"
      | "quota" -> "provider.quota"
      | "context-overflow" | "payload-too-large" | "media-limit"
      | "invalid-reasoning" | "invalid-request" ->
          "provider.invalid-request"
      | "auth" -> "provider.auth"
      | "content-policy" | "content-filter" -> "provider.content-filter"
      | "internal" -> "provider.internal"
      | "unknown-provider" -> "provider.unknown"
      | "invalid-output" | "incomplete-stream" ->
          "provider.invalid-output"
      | "timeout" | "network" -> "provider.transport"
      | "unsupported" -> "provider.unsupported-operation"
      | "provider-configuration" -> "unknown"
      | other -> "provider." ^ other
    in
    { error with type_ }

(* TokenUsage.Info *)
type tokens = {
  input : float;
  output : float;
  reasoning : float;
  cache_read : float;
  cache_write : float;
}

(* Tool.Content *)
type tool_content =
  | ToolText of { text : string }
  | ToolFile of { uri : string; mime : string; name : string option }

(* Session.Message.ToolState, tagged by status *)
type tool_state =
  | Streaming of { input : string }
  | Running of {
      input : (string * json) list;
      metadata : (string * json) list;
      data : json option;
    }
  | Completed of {
      input : (string * json) list;
      content : tool_content list;
      metadata : (string * json) list option;
    }
  | Error of {
      input : (string * json) list;
      error : error;
      content : tool_content list option;
      metadata : (string * json) list option;
    }

let tool_state_status = function
  | Streaming _ -> "streaming"
  | Running _ -> "running"
  | Completed _ -> "completed"
  | Error _ -> "error"

(* Session.Message.AssistantContent, tagged by type.
   This is the current-contract equivalent of message parts. *)
type assistant_content =
  | Text of { text : string; native : (string * json) list option }
  | Reasoning of {
      text : string;
      native : (string * json) list option;
      time_created : int64 option;
      time_completed : int64 option;
    }
  (* Canonical compaction part (ai schema/messages.ts): an
     encrypted checkpoint (Responses) or a summary text
     (Anthropic), replayed only to its originating provider/API.
     It appears in native compaction windows, not in ordinary
     session replies. *)
  | Compaction_part of {
      provider : string;
      id : string option;
      encrypted : string option;
      text : string option;
    }
  | Tool of {
      id : string;
      name : string;
      executed : bool option;
      native : (string * json) list option;
      state : tool_state;
      time_created : int64;
      time_ran : int64 option;
      time_completed : int64 option;
    }

let assistant_content_type = function
  | Text _ -> "text"
  | Reasoning _ -> "reasoning"
  | Compaction_part _ -> "compaction"
  | Tool _ -> "tool"

type base = {
  id : string;
  metadata : (string * json) list option;
  time_created : int64;
}

let now_ms () = Int64.of_float (Unix.gettimeofday () *. 1000.)

let base ?id ?metadata ?time_created () =
  {
    id = Option.value id ~default:(create_id ());
    metadata;
    time_created = Option.value time_created ~default:(now_ms ());
  }

(* publish-stream-event.ts failUnsettledTools: a tool call left
   streaming/running when the step settles (interrupt, provider
   failure) fails with the aborted error, so history always
   carries a tool output for every call -- otherwise the next
   request is rejected ("No tool output found for function
   call ..."). *)
let tools_interrupted_error : error =
  {
    type_ = "aborted";
    message = "Tool execution interrupted";
    status = None;
    retryAfterMs = None;
  }

let fail_unsettled_tools content =
  List.map
    (function
      | Tool ({ state = Streaming _; _ } as tool) ->
          Tool
            {
              tool with
              state =
                Error
                  {
                    input = [];
                    error = tools_interrupted_error;
                    content = None;
                    metadata = None;
                  };
              time_completed = Some (now_ms ());
            }
      | Tool ({ state = Running { input; metadata; _ }; _ } as tool) ->
          Tool
            {
              tool with
              state =
                Error
                  {
                    input;
                    error = tools_interrupted_error;
                    content = None;
                    metadata =
                      (if metadata = [] then None else Some metadata);
                  };
              time_completed = Some (now_ms ());
            }
      | other -> other)
    content

(* Location.Ref (schema/src/location.ts) *)
type location_ref = { directory : string; workspaceID : string option }

(* Shell.Output (schema/src/shell.ts) *)
type shell_output = {
  output : string;
  cursor : int;
  size : int;
  truncated : bool;
}

(* Session.Message.Info variants (session-message.ts). *)
type compaction_status =
  | Compaction_running of { summary : string }
  | Compaction_completed of {
      model : model_ref option;
      credentialID : string option;
      native_messages : json list option;
      (* Native record keys other than [messages], preserved so an
         export/import round trip keeps the whole native record. *)
      native_extra : (string * json) list;
      summary : string;
      cost : float option;
      tokens : tokens option;
    }
  | Compaction_failed of {
      error : error;
      cost : float option;
      tokens : tokens option;
    }
(* Session.Message.Assistant snapshot / retry (session-message.ts) *)
type assistant_snapshot = {
  start : string option;
  end_ : string option;
  files : string list option;
}

type assistant_retry = { attempt : int; at : int64; error : error }

type t =
  | User of {
      base : base;
      text : string;
      files : json list option;
      agents : json list option;
      skills : json list option;
    }
  | Assistant of {
      base : base;
      agent : string;
      model : model_ref;
      credentialID : string option;
      content : assistant_content list;
      snapshot : assistant_snapshot option;
      finish : string option;
      rawFinish : string option;
      native : (string * json) list option;
      cost : float option;
      tokens : tokens option;
      error : error option;
      retry : assistant_retry option;
      time_first_token : int64 option;
      time_streamed : int64 option;
      time_completed : int64 option;
    }
  | System of { base : base; text : string; description : string option }
  | Synthetic of { base : base; text : string; description : string option }
  | AgentSelected of {
      base : base;
      agent : string;
      previous : string option;
    }
  | ModelSelected of {
      base : base;
      model : model_ref;
      previous : model_ref option;
    }
  | Idle of { base : base; outcome : string; error : error option }
  | Compaction of {
      base : base;
      reason : string; (* auto | manual *)
      status : compaction_status;
    }
  | LocationSwitched of {
      base : base;
      location : location_ref;
      projectID : string option;
      subpath : string option;
      previous :
        (location_ref * string option * string option) option;
        (* previous location, projectID, subpath *)
    }
  | Skill of { base : base; skill : string; name : string; text : string }
  | Shell of {
      base : base;
      shellID : string;
      command : string;
      status : string; (* running | exited | timeout | killed *)
      exit : float option;
      output : shell_output option;
      time_completed : int64 option;
    }

let type_name = function
  | User _ -> "user"
  | Assistant _ -> "assistant"
  | System _ -> "system"
  | Synthetic _ -> "synthetic"
  | AgentSelected _ -> "agent-switched"
  | ModelSelected _ -> "model-switched"
  | Idle _ -> "idle"
  | Compaction _ -> "compaction"
  | LocationSwitched _ -> "location-switched"
  | Skill _ -> "skill"
  | Shell _ -> "shell"

let base_of = function
  | User m -> m.base
  | Assistant m -> m.base
  | System m -> m.base
  | Synthetic m -> m.base
  | AgentSelected m -> m.base
  | ModelSelected m -> m.base
  | Idle m -> m.base
  | Compaction m -> m.base
  | LocationSwitched m -> m.base
  | Skill m -> m.base
  | Shell m -> m.base

let id message = (base_of message).id

let time_created message = (base_of message).time_created

let user ?id ?metadata ?files ?agents ?skills ?time_created text =
  User { base = base ?id ?metadata ?time_created (); text; files; agents; skills }

let model_selected ?previous model =
  ModelSelected { base = base (); model; previous }

let system ?metadata ?description text =
  System { base = base ?metadata (); text; description }

let synthetic ?metadata ?description text =
  Synthetic { base = base ?metadata (); text; description }

let assistant ?id ?metadata ?credentialID ?snapshot ?finish ?rawFinish
    ?native ?cost ?tokens ?error ?retry ?time_created ?time_first_token
    ?time_streamed ?time_completed ~agent ~model content =
  Assistant
    {
      base = base ?id ?metadata ?time_created ();
      agent;
      model;
      credentialID;
      content;
      snapshot;
      finish;
      rawFinish;
      native;
      cost;
      tokens;
      error;
      retry;
      time_first_token;
      time_streamed;
      time_completed;
    }

let assistant_text ?metadata ?credentialID ?finish ?cost ?tokens
    ?time_completed ~agent ~model text =
  assistant ?metadata ?credentialID ?finish ?cost ?tokens ?time_completed
    ~agent ~model [ Text { text; native = None } ]

let idle ?metadata ?error outcome =
  Idle { base = base ?metadata (); outcome; error }

let location_switched ?metadata ?projectID ?subpath ?previous location =
  LocationSwitched
    { base = base ?metadata (); location; projectID; subpath; previous }

let skill ?metadata ~skill ~name text =
  Skill { base = base ?metadata (); skill; name; text }

let shell ?id ?metadata ?exit ?output ?time_completed ?time_created ~shellID
    ~command ~status () =
  Shell
    {
      base = base ?id ?metadata ?time_created ();
      shellID;
      command;
      status;
      exit;
      output;
      time_completed;
    }

(* Display/search text: user/system/synthetic text, or the assistant
   text content joined in order. Reasoning and tool content excluded,
   matching the original search index reading assistant text. *)
let text_of = function
  | User m -> m.text
  | System m -> m.text
  | Synthetic m -> m.text
  | Assistant m ->
      m.content
      |> List.filter_map (function
           | Text t -> Some t.text
           | Reasoning _ | Compaction_part _ | Tool _ -> None)
      |> String.concat ""
  | Skill m -> m.text
  | AgentSelected _ | ModelSelected _ | Idle _ | Compaction _
  | LocationSwitched _ | Shell _ ->
      ""

(* to-llm-message.ts user-role text for the notice variants:
   location-switched, skill, and shell (background shell results
   enter context through their completion inbox item instead). *)
let llm_user_text = function
  | LocationSwitched { location; _ } ->
      Some
        ("The working directory has been changed to " ^ location.directory
       ^ ".")
  | Skill { text; _ } -> Some text
  | Shell { base; command; output; _ } ->
      let background =
        match base.metadata with
        | Some fields ->
            List.assoc_opt "background" fields = Some (Bool true)
        | None -> false
      in
      if background then None
      else
        Some
          ("The following shell command was executed by the user:\n\n\
            Command:\n" ^ command ^ "\n\nOutput:\n"
          ^ (match output with Some o -> o.output | None -> ""))
  | User _ | Assistant _ | System _ | Synthetic _ | AgentSelected _
  | ModelSelected _ | Idle _ | Compaction _ ->
      None

(* session/title.ts truncate: at most 100 UTF-16 code units, else
   head(value, 97) ^ "..." where head counts UTF-16 units and never
   splits a code point (util/text-boundary.ts). *)
let truncate_title value =
  let units = ref 0 in
  let cut = ref None in
  let i = ref 0 in
  let n = String.length value in
  while !i < n do
    let byte = Char.code value.[!i] in
    let len, width =
      if byte < 0x80 then (1, 1)
      else if byte < 0xe0 then (2, 1)
      else if byte < 0xf0 then (3, 1)
      else (4, 2)
    in
    if !units + width > 97 && !cut = None then cut := Some !i;
    units := !units + width;
    i := !i + min len (n - !i)
  done;
  if !units <= 100 then value
  else
    match !cut with
    | Some index -> String.sub value 0 index ^ "..."
    | None -> value ^ "..."

end

module Mime = struct
(* Mime detection aligned with opencode packages/core/src/mime.ts,
   sharing the container sniffer from
   packages/ai/src/utils/media-type.ts (Media.detectMediaType) so
   attachments, reads and stored blobs agree. *)

let starts_with bytes prefix =
  let len = String.length bytes in
  let rec go i =
    i >= List.length prefix
    || (i < len && Char.code bytes.[i] = List.nth prefix i && go (i + 1))
  in
  go 0

let ascii bytes start stop =
  let len = String.length bytes in
  let stop = min stop len in
  if start >= stop then "" else String.sub bytes start (stop - start)

let contains_sub haystack needle =
  let hlen = String.length haystack and nlen = String.length needle in
  let rec go i =
    i + nlen <= hlen && (String.sub haystack i nlen = needle || go (i + 1))
  in
  nlen = 0 || go 0

(* ai/src/utils/media-type.ts detectMediaType *)
let detect_media_type bytes =
  let len = String.length bytes in
  if starts_with bytes [ 0x89; 0x50; 0x4e; 0x47; 0x0d; 0x0a; 0x1a; 0x0a ]
  then Some "image/png"
  else if starts_with bytes [ 0xff; 0xd8; 0xff ] then Some "image/jpeg"
  else if starts_with bytes [ 0x47; 0x49; 0x46; 0x38 ] then Some "image/gif"
  else if len >= 12 && ascii bytes 0 4 = "RIFF" then
    match ascii bytes 8 12 with
    | "WEBP" -> Some "image/webp"
    | "WAVE" -> Some "audio/wav"
    | "AVI " -> Some "video/x-msvideo"
    | _ -> None
  else if
    len >= 12 && ascii bytes 0 4 = "FORM"
    && (ascii bytes 8 12 = "AIFF" || ascii bytes 8 12 = "AIFC")
  then Some "audio/aiff"
  else if starts_with bytes [ 0x25; 0x50; 0x44; 0x46 ] then
    Some "application/pdf"
  else if len >= 12 && ascii bytes 4 8 = "ftyp" then begin
    (* AVIF, HEIC, QuickTime and M4A share MP4's container; the major
       brand tells them apart, and generic HEIF brands list
       avif/avis among the compatible brands that follow the minor
       version. *)
    let brand = ascii bytes 8 12 in
    let box_size =
      (Char.code bytes.[0] lsl 24)
      lor (Char.code bytes.[1] lsl 16)
      lor (Char.code bytes.[2] lsl 8)
      lor Char.code bytes.[3]
    in
    let box_end = min box_size len in
    let compatible =
      let count = (box_end - 16) / 4 in
      List.init (max 0 count) (fun index ->
          ascii bytes (16 + (index * 4)) (20 + (index * 4)))
    in
    let generic = brand = "mif1" || brand = "msf1" in
    if
      brand = "avif" || brand = "avis"
      || (generic && (List.mem "avif" compatible || List.mem "avis" compatible))
    then Some "image/avif"
    else if generic || List.mem brand [ "heic"; "heix"; "hevc"; "hevx" ] then
      Some "image/heic"
    else if brand = "qt  " then Some "video/quicktime"
    else if brand = "M4A " then Some "audio/mp4"
    else Some "video/mp4"
  end
  else if starts_with bytes [ 0x1a; 0x45; 0xdf; 0xa3 ] then
    (* EBML header; its DocType element (ID 0x4282) names WebM or
       Matroska within the first few dozen bytes. *)
    Some
      (if contains_sub (ascii bytes 4 64) "\x42\x82\x88matroska" then
         "video/x-matroska"
       else "video/webm")
  else if
    starts_with bytes [ 0x49; 0x44; 0x33 ]
    && len >= 4
    && Char.code bytes.[3] >= 2
    && Char.code bytes.[3] <= 4
  then Some "audio/mpeg"
  else if len >= 3 && Char.code bytes.[0] = 0xff then begin
    let b1 = Char.code bytes.[1] and b2 = Char.code bytes.[2] in
    (* AAC ADTS: a 12-bit sync and layer bits 00. *)
    if b1 land 0xf6 = 0xf0 then Some "audio/aac"
    else
      (* MPEG audio Layer II or III frame: an 11-bit sync, a defined
         version and a valid bitrate and sample rate. Layer I is
         left out because its header matches a UTF-16LE byte order
         mark. *)
      let layer = (b1 lsr 1) land 0x03 in
      if
        b1 land 0xe0 = 0xe0
        && (b1 lsr 3) land 0x03 <> 1
        && (layer = 1 || layer = 2)
        && b2 lsr 4 <> 0x0f
        && (b2 lsr 2) land 0x03 <> 0x03
      then Some "audio/mpeg"
      else None
  end
  else if starts_with bytes [ 0x4f; 0x67; 0x67; 0x53; 0x00 ] then
    (* An Ogg page; a Theora identification header in the first
       packet marks video. *)
    Some (if ascii bytes 28 35 = "\x80theora" then "video/ogg" else "audio/ogg")
  else if starts_with bytes [ 0x66; 0x4c; 0x61; 0x43 ] then Some "audio/flac"
  else None

let extensions =
  [
    ("png", "image/png");
    ("jpg", "image/jpeg");
    ("jpeg", "image/jpeg");
    ("gif", "image/gif");
    ("webp", "image/webp");
    ("avif", "image/avif");
    ("heic", "image/heic");
    ("heif", "image/heif");
    ("pdf", "application/pdf");
    ("mp4", "video/mp4");
    ("mov", "video/quicktime");
    ("webm", "video/webm");
    ("mkv", "video/x-matroska");
    ("avi", "video/x-msvideo");
    ("mp3", "audio/mpeg");
    ("m4a", "audio/mp4");
    ("wav", "audio/wav");
    ("ogg", "audio/ogg");
    ("flac", "audio/flac");
    ("aac", "audio/aac");
    ("aif", "audio/aiff");
    ("aiff", "audio/aiff");
    ("txt", "text/plain");
    ("md", "text/markdown");
    ("csv", "text/csv");
  ]

let extension_media_type path =
  let dot =
    let rec go i =
      if i < 0 then -1 else if path.[i] = '.' then i else go (i - 1)
    in
    go (String.length path - 1)
  in
  let ext =
    String.lowercase_ascii
      (String.sub path (dot + 1) (String.length path - dot - 1))
  in
  List.assoc_opt ext extensions

(* Media type of a file's contents: sniffed magic bytes, then the
   path's extension. *)
let file_media_type bytes path =
  match detect_media_type bytes with
  | Some _ as found -> found
  | None -> extension_media_type path

let extension_aliases =
  [
    ("audio/mp3", "mp3");
    ("audio/m4a", "m4a");
    ("audio/x-m4a", "m4a");
    ("audio/webm", "webm");
    ("audio/wave", "wav");
    ("audio/x-wav", "wav");
    ("audio/x-flac", "flac");
  ]

(* The bare type, lowercased and without parameters:
   [Application/PDF; name=a.pdf] is [application/pdf]. *)
let essence mime =
  let bare =
    match String.index_opt mime ';' with
    | Some index -> String.sub mime 0 index
    | None -> mime
  in
  let trim s =
    let len = String.length s in
    let start = ref 0 and stop = ref len in
    while
      !start < len
      && (s.[!start] = ' ' || s.[!start] = '\t' || s.[!start] = '\n'
         || s.[!start] = '\r')
    do
      incr start
    done;
    while
      !stop > !start
      && (s.[!stop - 1] = ' ' || s.[!stop - 1] = '\t' || s.[!stop - 1] = '\n'
         || s.[!stop - 1] = '\r')
    do
      decr stop
    done;
    String.sub s !start (!stop - !start)
  in
  String.lowercase_ascii (trim bare)

let media_type_extension media_type =
  let type_ = essence media_type in
  match List.assoc_opt type_ extension_aliases with
  | Some _ as found -> found
  | None ->
      Option.map fst
        (List.find_opt (fun (_, known) -> known = type_) extensions)

(* core/src/mime.ts isText: a sample may end inside a UTF-8
   character (streaming decode), NUL bytes are binary, and more
   than 30% control bytes is binary. *)
let is_text bytes =
  let len = String.length bytes in
  if len = 0 then true
  else if String.contains bytes '\000' then false
  else
    let valid_utf8_prefix =
      let rec go i =
        if i >= len then true
        else
          let c = Char.code bytes.[i] in
          if c < 0x80 then go (i + 1)
          else
            let extra, min_code =
              if c >= 0xc2 && c <= 0xdf then (1, 0x80)
              else if c >= 0xe0 && c <= 0xef then (2, 0x800)
              else if c >= 0xf0 && c <= 0xf4 then (3, 0x10000)
              else (-1, 0)
            in
            if extra < 0 then false
            else if i + extra >= len then
              (* Truncated at the sample end: the continuation bytes
                 present must still be continuation bytes. *)
              let rec cont j =
                j >= len
                || (Char.code bytes.[j] land 0xc0 = 0x80 && cont (j + 1))
              in
              cont (i + 1)
            else
              let rec cont j code =
                if j > extra then
                  code >= min_code && code <= 0x10ffff
                  && not (code >= 0xd800 && code <= 0xdfff)
                  && go (i + extra + 1)
                else
                  let byte = Char.code bytes.[i + j] in
                  byte land 0xc0 = 0x80
                  && cont (j + 1) ((code lsl 6) lor (byte land 0x3f))
              in
              let lead_mask = if extra = 1 then 0x1f else if extra = 2 then 0x0f else 0x07 in
              cont 1 (c land lead_mask)
      in
      go 0
    in
    if not valid_utf8_prefix then false
    else
      let controls = ref 0 in
      String.iter
        (fun c ->
          let code = Char.code c in
          if code < 9 || (code > 13 && code < 32) then incr controls)
        bytes;
      float_of_int !controls /. float_of_int len <= 0.3

let detect_media bytes =
  let len = String.length bytes in
  if starts_with bytes [ 0x89; 0x50; 0x4e; 0x47; 0x0d; 0x0a; 0x1a; 0x0a ]
  then Some "image/png"
  else if starts_with bytes [ 0xff; 0xd8; 0xff ] then Some "image/jpeg"
  else
    let signature = ascii bytes 0 6 in
    if signature = "GIF87a" || signature = "GIF89a" then Some "image/gif"
    else if
      len >= 18
      && starts_with bytes [ 0x42; 0x4d ]
      &&
      let get_u32_le offset =
        Char.code bytes.[offset]
        lor (Char.code bytes.[offset + 1] lsl 8)
        lor (Char.code bytes.[offset + 2] lsl 16)
        lor (Char.code bytes.[offset + 3] lsl 24)
      in
      let pixels = get_u32_le 10 and dib = get_u32_le 14 in
      (* Pixels follow the 14-byte file header and a Windows or OS/2
         DIB header, possibly beyond this sample. *)
      List.mem dib [ 12; 16; 40; 52; 56; 64; 108; 124 ] && pixels >= 14 + dib
    then Some "image/bmp"
    else if starts_with bytes [ 0x25; 0x50; 0x44; 0x46; 0x2d ] then
      Some "application/pdf"
    else if
      starts_with bytes [ 0x52; 0x49; 0x46; 0x46 ]
      && ascii bytes 8 12 = "WEBP"
    then Some "image/webp"
    else
      (* Audio, video and ISO-BMFF images share the model layer's
         sniffer so attachments, reads and stored blobs agree. *)
      match detect_media_type bytes with
      | Some container
        when (String.length container >= 6
              && (String.sub container 0 6 = "audio/"
                  || String.sub container 0 6 = "video/"))
             || container = "image/avif" || container = "image/heic" ->
          Some container
      | _ ->
          (* A PDF header within the first kilobyte, preceded only by
             text, in an otherwise binary sample. *)
          let head = ascii bytes 0 1024 in
          let pdf_at =
            let rec search i =
              if i + 9 > String.length head then None
              else if
                String.sub head i 5 = "%PDF-"
                && head.[i + 5] >= '0' && head.[i + 5] <= '9'
                && head.[i + 6] = '.'
                && head.[i + 7] >= '0' && head.[i + 7] <= '9'
              then
                let rec skip_ws j =
                  if
                    j < String.length head
                    && (head.[j] = ' ' || head.[j] = '\t' || head.[j] = '\n'
                       || head.[j] = '\r' || head.[j] = '\x0b'
                       || head.[j] = '\x0c')
                  then skip_ws (j + 1)
                  else j
                in
                let j = skip_ws (i + 8) in
                if
                  j + 4 < String.length head
                  && head.[j] = '%'
                  && Char.code head.[j + 1] >= 0x80
                  && Char.code head.[j + 2] >= 0x80
                  && Char.code head.[j + 3] >= 0x80
                  && Char.code head.[j + 4] >= 0x80
                then Some i
                else search (i + 1)
              else search (i + 1)
            in
            search 0
          in
          (match pdf_at with
           | Some pdf
             when pdf > 0
                  && is_text (String.sub bytes 0 pdf)
                  && not (is_text bytes) ->
               Some "application/pdf"
           | _ -> None)

let detect bytes =
  match detect_media bytes with
  | Some mime -> mime
  | None -> if is_text bytes then "text/plain" else "application/octet-stream"

let valid_base64 value =
  let len = String.length value in
  len > 0
  && len mod 4 <> 1
  &&
  let rec go i =
    if i >= len then true
    else
      let c = value.[i] in
      if
        (c >= 'A' && c <= 'Z')
        || (c >= 'a' && c <= 'z')
        || (c >= '0' && c <= '9')
        || c = '+' || c = '/'
      then go (i + 1)
      else if c = '=' then
        (* Only trailing padding, at most two. *)
        len - i <= 2
        && (let rec rest j = j >= len || (value.[j] = '=' && rest (j + 1)) in
            rest i)
      else false
  in
  go 0 && (value.[len - 1] <> '=' || len mod 4 = 0)

let is_space c =
  c = ' ' || c = '\t' || c = '\n' || c = '\r' || c = '\x0b' || c = '\x0c'

(* Validates non-empty standard base64 (ignoring ASCII whitespace)
   without copying clean inputs. *)
let is_valid_base64 value =
  if value = "" then false
  else if not (String.exists is_space value) then valid_base64 value
  else
    let buf = Buffer.create (String.length value) in
    String.iter (fun c -> if not (is_space c) then Buffer.add_char buf c) value;
    valid_base64 (Buffer.contents buf)

let base64_decode value =
  let value_of = function
    | 'A' .. 'Z' as c -> Char.code c - Char.code 'A'
    | 'a' .. 'z' as c -> Char.code c - Char.code 'a' + 26
    | '0' .. '9' as c -> Char.code c - Char.code '0' + 52
    | '+' -> 62
    | '/' -> 63
    | _ -> 0
  in
  let buf = Buffer.create (String.length value * 3 / 4) in
  let len = String.length value in
  let rec go i =
    if i + 4 <= len then begin
      let a = value_of value.[i]
      and b = value_of value.[i + 1]
      and c = value_of value.[i + 2]
      and d = value_of value.[i + 3] in
      Buffer.add_char buf (Char.chr ((a lsl 2) lor (b lsr 4)));
      if value.[i + 2] <> '=' then
        Buffer.add_char buf (Char.chr (((b land 15) lsl 4) lor (c lsr 2)));
      if value.[i + 3] <> '=' then
        Buffer.add_char buf (Char.chr (((c land 3) lsl 6) lor d));
      go (i + 4)
    end
  in
  go 0;
  Buffer.contents buf

(* Sniffs media magic bytes from the leading 48 decoded bytes of a
   base64 string. *)
let detect_media_from_base64 value =
  let slice s start stop =
    let len = String.length s in
    let stop = min stop len in
    if start >= stop then "" else String.sub s start (stop - start)
  in
  let sample =
    if String.exists is_space (slice value 0 96) then
      let buf = Buffer.create 256 in
      String.iter
        (fun c -> if not (is_space c) then Buffer.add_char buf c)
        (slice value 0 256);
      Buffer.contents buf
    else value
  in
  let head = slice sample 0 64 in
  if String.length head < 4 then None
  else
    detect_media
      (base64_decode
         (String.sub head 0 (String.length head - (String.length head mod 4))))

(* Audio and video formats Gemini, the main model family that
   accepts them, documents. Other containers stay binary files,
   since a stored attachment the provider rejects would fail every
   later request. *)
let audio_video =
  [
    "audio/wav";
    "audio/mpeg";
    "audio/aiff";
    "audio/aac";
    "audio/ogg";
    "audio/flac";
    "audio/mp4";
    "video/mp4";
    "video/mpeg";
    "video/quicktime";
    "video/x-msvideo";
    "video/x-flv";
    "video/webm";
    "video/x-ms-wmv";
    "video/3gpp";
  ]

let is_textual mime =
  mime = ""
  || (String.length mime >= 5 && String.sub mime 0 5 = "text/")
  || mime = "application/json"
  || (String.length mime >= 5
      && String.sub mime (String.length mime - 5) 5 = "+json")
  || mime = "application/xml"
  || (String.length mime >= 4
      && String.sub mime (String.length mime - 4) 4 = "+xml")
  || mime = "application/javascript"
  || mime = "application/x-javascript"

end

module Provider_error = struct
(* provider-error.ts + utils/provider-codes.ts + the AIError reason
   retryability of schema/errors.ts, ported 1:1 (read as text only).
   The pattern tables are the original's, verbatim; a small backtracking
   regex engine below evaluates them case-insensitively over bytes
   (the one non-ASCII alternative, Prompt 超长, matches as UTF-8 bytes,
   as in JS without the u flag matching code units of the same text). *)

(* --- mini regex: literals, ., classes, \d \s \w \b \W, groups,
   (?: ), (?= ) (?! ) (?<= ) (?<! ), alternation, * + ? {n} {n,}
   {n,m}, anchors ^ $. Greedy with backtracking, JS search semantics. --- *)

type re =
  | Empty
  | Char of char
  | Any
  | Class of bool * (char -> bool)
  | Seq of re list
  | Alt of re list
  | Rep of re * int * int option
  | Group of re
  | Capture of re
  | Start
  | End
  | Word_boundary
  | Lookahead of bool * re
  | Lookbehind of bool * re

let is_digit c = c >= '0' && c <= '9'
let is_word c = is_digit c || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c = '_'
let is_space c = c = ' ' || c = '\t' || c = '\n' || c = '\r' || c = '\x0c' || c = '\x0b'

let lower c = Char.lowercase_ascii c

let parse_re src =
  let n = String.length src in
  let i = ref 0 in
  let peek () = if !i < n then Some src.[!i] else None in
  let bump () = incr i in
  let rec alt () =
    let first = seq () in
    match peek () with
    | Some '|' ->
        bump ();
        Alt (first :: alt_list ())
    | _ -> first
  and alt_list () =
    let item = seq () in
    match peek () with
    | Some '|' ->
        bump ();
        item :: alt_list ()
    | _ -> [ item ]
  and seq () =
    let rec go acc =
      match peek () with
      | None | Some '|' | Some ')' -> Seq (List.rev acc)
      | _ -> go (quantified () :: acc)
    in
    go []
  and quantified () =
    let atom = atom () in
    match peek () with
    | Some '*' ->
        bump ();
        maybe_lazy ();
        Rep (atom, 0, None)
    | Some '+' ->
        bump ();
        maybe_lazy ();
        Rep (atom, 1, None)
    | Some '?' ->
        bump ();
        maybe_lazy ();
        Rep (atom, 0, Some 1)
    | Some '{' -> (
        let save = !i in
        bump ();
        let num () =
          let s = ref "" in
          while match peek () with Some c -> is_digit c | None -> false do
            s := !s ^ String.make 1 src.[!i];
            bump ()
          done;
          if !s = "" then None else Some (int_of_string !s)
        in
        match num () with
        | None ->
            i := save;
            atom
        | Some lo -> (
            match peek () with
            | Some '}' ->
                bump ();
                maybe_lazy ();
                Rep (atom, lo, Some lo)
            | Some ',' -> (
                bump ();
                match peek () with
                | Some '}' ->
                    bump ();
                    maybe_lazy ();
                    Rep (atom, lo, None)
                | _ -> (
                    match num () with
                    | Some hi when peek () = Some '}' ->
                        bump ();
                        maybe_lazy ();
                        Rep (atom, lo, Some hi)
                    | _ ->
                        i := save;
                        atom))
            | _ ->
                i := save;
                atom))
    | _ -> atom
  and maybe_lazy () = if peek () = Some '?' then bump ()
  and atom () =
    match peek () with
    | None -> Empty
    | Some '(' ->
        bump ();
        if !i + 1 < n && src.[!i] = '?' then (
          bump ();
          match src.[!i] with
          | ':' ->
              bump ();
              let inner = alt () in
              expect ')';
              Group inner
          | '=' ->
              bump ();
              let inner = alt () in
              expect ')';
              Lookahead (true, inner)
          | '!' ->
              bump ();
              let inner = alt () in
              expect ')';
              Lookahead (false, inner)
          | '<' ->
              bump ();
              let positive = src.[!i] = '=' in
              bump ();
              let inner = alt () in
              expect ')';
              Lookbehind (positive, inner)
          | _ -> failwith ("unsupported group in pattern: " ^ src))
        else
          let inner = alt () in
          expect ')';
          Capture inner
    | Some '[' -> class_ ()
    | Some '.' ->
        bump ();
        Any
    | Some '^' ->
        bump ();
        Start
    | Some '$' ->
        bump ();
        End
    | Some '\\' ->
        bump ();
        escape ()
    | Some c ->
        bump ();
        Char (lower c)
  and expect c =
    if peek () = Some c then bump () else failwith ("bad pattern: " ^ src)
  and escape () =
    match peek () with
    | None -> Char '\\'
    | Some c ->
        bump ();
        (match c with
         | 'd' -> Class (false, is_digit)
         | 'D' -> Class (true, is_digit)
         | 's' -> Class (false, is_space)
         | 'S' -> Class (true, is_space)
         | 'w' -> Class (false, is_word)
         | 'W' -> Class (true, is_word)
         | 'b' -> Word_boundary
         | 'n' -> Char '\n'
         | 'r' -> Char '\r'
         | 't' -> Char '\t'
         | _ -> Char (lower c))
  and class_ () =
    bump ();
    let negated = if peek () = Some '^' then (bump (); true) else false in
    let preds = ref [] in
    let first = ref true in
    let read_char () =
      match peek () with
      | Some '\\' ->
          bump ();
          (match peek () with
           | Some ('d' | 's' | 'w' | 'D' | 'S' | 'W' as c) ->
               bump ();
               let base =
                 match Char.lowercase_ascii c with
                 | 'd' -> is_digit
                 | 's' -> is_space
                 | _ -> is_word
               in
               let p = if c >= 'A' && c <= 'Z' then fun ch -> not (base ch) else base in
               preds := p :: !preds;
               None
           | Some c ->
               bump ();
               Some
                 (match c with
                  | 'n' -> '\n'
                  | 'r' -> '\r'
                  | 't' -> '\t'
                  | 'b' -> '\x08'
                  | 'f' -> '\x0c'
                  | 'v' -> '\x0b'
                  | '0' -> '\x00'
                  | _ -> lower c)
           | None -> None)
      | Some c ->
          bump ();
          Some (lower c)
      | None -> None
    in
    while (match peek () with Some ']' -> !first | None -> false | _ -> true) do
      first := false;
      match read_char () with
      | None -> ()
      | Some lo ->
          if peek () = Some '-' && !i + 1 < n && src.[!i + 1] <> ']' then (
            bump ();
            match read_char () with
            | Some hi -> preds := (fun ch -> let c = lower ch in c >= lo && c <= hi) :: !preds
            | None -> preds := (fun ch -> lower ch = lo || ch = '-') :: !preds)
          else preds := (fun ch -> lower ch = lo) :: !preds
    done;
    expect ']';
    let ps = !preds in
    Class (negated, fun ch -> List.exists (fun p -> p ch) ps)
  in
  alt ()

(* Match [re] at exactly [pos]; call [k] with each end position until it
   returns Some. Captures record (start, end) in [caps]. *)
let rec match_at re s pos caps k =
  let n = String.length s in
  match re with
  | Empty -> k pos caps
  | Char c -> if pos < n && lower s.[pos] = c then k (pos + 1) caps else None
  | Any -> if pos < n && s.[pos] <> '\n' && s.[pos] <> '\r' then k (pos + 1) caps else None
  | Class (negated, p) ->
      if pos < n && (p s.[pos] <> negated) then k (pos + 1) caps else None
  | Seq items -> match_seq items s pos caps k
  | Alt options ->
      let rec go = function
        | [] -> None
        | option :: rest -> (
            match match_at option s pos caps k with
            | Some _ as hit -> hit
            | None -> go rest)
      in
      go options
  | Rep (inner, lo, hi) ->
      let rec rep count pos caps =
        let more =
          match hi with Some h when count >= h -> None | _ ->
            match_at inner s pos caps (fun pos' caps' ->
                if pos' = pos then None else rep (count + 1) pos' caps')
        in
        match more with
        | Some _ as hit -> hit
        | None -> if count >= lo then k pos caps else None
      in
      rep 0 pos caps
  | Group inner -> match_at inner s pos caps k
  | Capture inner ->
      match_at inner s pos caps (fun pos' caps' -> k pos' ((pos, pos') :: caps'))
  | Start -> if pos = 0 then k pos caps else None
  | End -> if pos = n || (pos = n - 1 && s.[pos] = '\n') then k pos caps else None
  | Word_boundary ->
      let before = pos > 0 && is_word s.[pos - 1] in
      let after = pos < n && is_word s.[pos] in
      if before <> after then k pos caps else None
  | Lookahead (positive, inner) ->
      let hit = match_at inner s pos caps (fun _ caps' -> Some caps') in
      if (hit <> None) = positive then k pos caps else None
  | Lookbehind (positive, inner) ->
      let rec try_from start =
        if start > pos then false
        else
          match match_at inner s start caps (fun pos' caps' -> if pos' = pos then Some caps' else None) with
          | Some _ -> true
          | None -> try_from (start + 1)
      in
      if try_from 0 = positive then k pos caps else None

and match_seq items s pos caps k =
  match items with
  | [] -> k pos caps
  | item :: rest -> match_at item s pos caps (fun pos' caps' -> match_seq rest s pos' caps' k)

let re_test pattern s =
  let re = parse_re pattern in
  let n = String.length s in
  let rec go pos =
    if pos > n then false
    else
      match match_at re s pos [] (fun _ caps -> Some caps) with
      | Some _ -> true
      | None -> go (pos + 1)
  in
  go 0

(* First match's capture groups (JS RegExp.exec slice(1) equivalent). *)
let re_exec_captures pattern s =
  let re = parse_re pattern in
  let n = String.length s in
  let rec go pos =
    if pos > n then None
    else
      match match_at re s pos [] (fun _ caps -> Some caps) with
      | Some caps ->
          Some
            (List.rev_map
               (fun (a, b) -> String.sub s a (b - a))
               caps)
      | None -> go (pos + 1)
  in
  go 0

(* --- provider-codes.ts --- *)

let aws_error_type = function
  | Some value ->
      let no_suffix =
        match String.index_opt value ':' with
        | Some idx -> String.sub value 0 idx
        | None -> value
      in
      let name =
        match String.index_opt no_suffix '#' with
        | Some idx -> String.sub no_suffix (idx + 1) (String.length no_suffix - idx - 1)
        | None -> no_suffix
      in
      [ name ]
  | None -> []

let json_of_string s = try Some (Json.parse_exn s) with _ -> None

let record_field json key =
  match json with Json.Object _ -> Json.find key json | _ -> None

let string_field json key =
  match record_field json key with Some (Json.String s) -> Some s | _ -> None

(* root record: the value itself, or a one-element [{error: {...}}] wrap *)
let error_root = function
  | Json.Object _ as root -> Some root
  | Json.Array [ Json.Object _ as item ] -> (
      match Json.find "error" item with
      | Some (Json.Object _) -> Some item
      | _ -> None)
  | _ -> None

let provider_codes value =
  let decoded =
    match value with
    | Some (Json.String s) -> json_of_string s
    | other -> other
  in
  match Option.bind decoded error_root with
  | None -> []
  | Some root ->
      let error = match Json.find "error" root with Some (Json.Object _ as e) -> Some e | _ -> None in
      let sub parent key =
        match parent with
        | Some p -> (match Json.find key p with Some (Json.Object _ as v) -> Some v | _ -> None)
        | None -> None
      in
      let inner = sub error "innererror" in
      let metadata = sub error "metadata" in
      let response = sub (Some root) "response" in
      let response_error = sub response "error" in
      let exception_ = sub (Some root) "exception" in
      let field parent key = Option.bind parent (fun p -> string_field p key) in
      let details =
        match Option.bind error (fun e -> Json.find "details" e) with
        | Some (Json.Array items) ->
            List.filter_map (fun item -> string_field item "reason") items
        | _ -> []
      in
      List.filter_map
        (fun x -> x)
        [
          string_field root "code";
        ]
      @ aws_error_type (string_field root "__type")
      @ aws_error_type (string_field root "code")
      @ List.filter_map
          (fun x -> x)
          [
            string_field root "error_type";
            field error "code";
            field error "type";
            field error "status";
            field error "error_type";
          ]
      @ details
      @ List.filter_map
          (fun x -> x)
          [
            field inner "code";
            field metadata "error_type";
            field response_error "code";
            field response "error_type";
            field exception_ "type";
          ]

type http_context = { url : string; status : int; headers : (string * string) list }

let reported_code body http =
  let from_body =
    match body with None -> [] | Some b -> provider_codes (Some (Json.String b))
  in
  let from_header =
    match http with
    | Some h -> aws_error_type (List.assoc_opt "x-amzn-errortype" h.headers)
    | None -> []
  in
  match from_body @ from_header with code :: _ -> Some code | [] -> None

(* --- provider-error.ts pattern tables (verbatim) --- *)

let overflow_patterns =
  [
    {|prompt is too long|};
    {|input is too long for (?:the )?(?:requested|selected) model|};
    {|too large for the model'?s configured input limit|};
    {|input tokens exceeds? the model'?s? context limit|};
    {|exceeded this model context window limit|};
    {|exceeds the context window|};
    {|exceeds (?:the )?(?:model'?s )?maximum context length(?: of [\d,]+ tokens?|\s*\([\d,]+\))|};
    {|input token count.*exceeds the maximum|};
    {|number of input tokens exceeds maximum length|};
    {|tokens in request more than max tokens allowed|};
    {|maximum prompt length is \d+|};
    {|reduce the length of the messages|};
    {|requested input length \d+ exceeds maximum input length|};
    {|maximum context length is \d+ tokens|};
    {|exceeds (?:the )?maximum allowed input length of [\d,]+ tokens?|};
    {|input(?: \(\d+ tokens\))? is longer than the model'?s context length|};
    {|exceeds the limit of \d+|};
    {|exceeds the available context size|};
    {|greater than the context length|};
    {|`inputs` tokens \+ `max_new_tokens` must be <= \d+|};
    {|context window exceeds limit|};
    {|context window exceeded|};
    {|exceeded model token limit|};
    {|context[_ ]length[_ ]exceeded|};
    {|context length is only \d+ tokens|};
    {|input length.*exceeds.*context length|};
    "prompt (?:too long|exceeds max length|\xe8\xb6\x85\xe9\x95\xbf)";
    {|too large for model with \d+ maximum context length|};
    {|prompt has [\d,]+ tokens?, but the configured context size is [\d,]+ tokens?|};
    {|model_context_window_exceeded|};
    {|range of input length should be|};
    {|too many tokens|};
    {|token limit exceeded|};
  ]

let payload_patterns =
  [
    {|request entity too large|};
    {|payload too large|};
    {|request too large|};
    {|\bdecoded body exceeds \d+ bytes\b|};
    {|\brequest bodies must be at most \d+(?:\.\d+)?\s*(?:b|bytes|kb|kib|mb|mib|gb|gib)\b|};
    {|\bmessage size \(\d+ bytes\) exceeds [\d.]+\s*mb limit\b|};
    {|\brequest body(?: is)? too large\b|};
    {|\brequest size exceeds the limit of\b|};
    {|\bexceeds the body size limit\b|};
    {|\brequest exceeds the maximum (?:size|number of bytes)\b|};
    {|\buse a smaller request size\b|};
  ]

let media_limit_codes = [ "too_many_images"; "too_many_videos"; "too_many_pdfs"; "too_many_audios" ]

let media_limit_patterns =
  [
    {|\btoo many (?:images?|pdfs?|videos?|audios?|media files?)\b(?!\s*(?:pages?|tokens?|pixels?|px|bytes?))|};
    {|\btoo much media\b|};
    {|\b(?:image|pdf|video|audio) count exceeds (?:the )?(?:max(?:imum)?|limit)\b|};
    {|\brequest contains \d+ (?:images?|pdfs?|videos?|audios?),?\s*exceeding (?:the )?(?:max(?:imum)?|limit)\b|};
    {|\b(?:total )?number of (?:the )?(?:input )?(?:images?|pdfs?|videos?|audios?)\b(?!\s*(?:pages?|tokens?|pixels?|px|bytes?)).{0,20}\bexceeds?\b.{0,25}\b(?:max(?:imum)?|limit)\b|};
    {|\bexceed(?:s|ed|ing) (?:the )?max(?:imum)? (?:allowed )?(?:number|count) of (?:images?|pdfs?|videos?|audios?)\b(?!\s*(?:pages?|tokens?|pixels?|px|bytes?))|};
    {|\bat most \d+ (?:new )?(?:image|pdf|video|audio)(?:s|\(s\))?\b(?!\s*(?:pixels?|px|mb|mib|kb|kib|gb|gib|bytes?|pages?|tokens?))|};
    {|\b(?:images?|pdfs?|videos?|audios?) exceed(?:s|ed)? the api limit\b|};
    {|\ba request may include (?:one|\d+) (?:images?|pdfs?|videos?|audios?)\b|};
  ]

let overflow_exclusions =
  [
    {|^(throttling error|service unavailable):|};
    {|rate limit|};
    {|too many requests|};
    {|\brequest size exceeds the limit of\b|};
    {|\brequest bodies must be at most\b|};
    {|max[_ ]tokens must be less than|};
    {|too many tokens(?: per day)?, please wait|};
  ]

let is_context_overflow_message message =
  (not (List.exists (fun p -> re_test p message) overflow_exclusions))
  && (List.exists (fun p -> re_test p message) overflow_patterns
     || re_test {|^4(?:00|13)\s*(status code)?\s*\(no body\)|} message)

let is_payload_too_large message = List.exists (fun p -> re_test p message) payload_patterns
let is_media_limit message = List.exists (fun p -> re_test p message) media_limit_patterns

let quota_codes =
  [
    "insufficient_quota";
    "usage_not_included";
    "billing_error";
    "gousagelimiterror";
    "budgetlimiterror";
    "freeusagelimiterror";
    "freelimitgoactiveerror";
    "creditlimitexceeded";
  ]

let auth_codes = [ "authentication_error"; "permission_error"; "permission_denied"; "api_key_invalid" ]

let server_codes =
  [
    "api_error";
    "internal_error";
    "internalserverexception";
    "modelstreamerrorexception";
    "overloaded_error";
    "server_error";
    "server_is_overloaded";
    "slow_down";
    "serviceunavailableexception";
  ]

let invalid_request_codes =
  [ "model_not_found"; "invalid_prompt"; "invalid_request"; "invalid_request_error"; "validationexception" ]

let content_policy_codes =
  [
    "content_filter";
    "content_moderation";
    "responsibleaipolicyviolation";
    "content_policy_violation";
    "image_content_policy_violation";
    "cyber_policy";
    "refusal";
    "datainspectionfailed";
    "moderation_blocked";
    "imagine:content-moderated";
    "safety";
    "prohibited_content";
    "blocklist";
    "image_safety";
    "content_blocked";
    "sensitive_words_detected";
  ]

let gateway_code_label = {|^[^:\n]+: \[([A-Za-z0-9_.-]+)\]|}
let auth_text = {|incorrect api key provided|}
let rate_limit_text = {|rate increased too quickly|rate[-_\s]?limit|too[_\s]?many[_\s]?requests|}

let quota_text =
  {|insufficient[-_\s]?(?:quota|balance)|(?<!token_)quota[-_\s]?exceeded|budget exceeded|usage limit|(?<!rate[-_\s]?)limit exhausted|package has expired|plan does not yet include|}

let content_policy_text =
  {|violating our usage policy|blocked by content filtering policy|content[-_\s]?policy|rejected (?:as a result of our|by the) safety system|detected potentially unsafe or sensitive content|rejected in accordance with our terms of use|contains sensitive content|}

let thinking_signature_text = {|invalid \W?signature\W? in \W?thinking\W? block|}

let server_error_text =
  {|\b(?:try again|(?:please |you can )?retry (?:the |this |your )?request|try (?:the |this |your )?request again|(?:currently |temporarily )?at capacity|overloaded|temporarily unavailable|service[-_\s]?unavailable|(?:server|internal)[-_\s]?error|server (?:is )?busy|provider returned (?:an )?error|resource[-_\s]?exhausted|upstream (?:connect|connection|request)|request buffer limit while retrying upstream)\b|}

(* providerErrorMessage: common error body layouts in priority order;
   a message must contain a non-space character. *)
let provider_error_message body =
  let non_blank = function
    | Some (Json.String s) when re_test {|\S|} s -> Some s
    | _ -> None
  in
  match json_of_string body with
  | None -> None
  | Some json ->
      let nested_error_message root =
        match Json.find "error" root with
        | Some (Json.Object _ as e) -> non_blank (Json.find "message" e)
        | _ -> None
      in
      let candidates =
        [
          (match json with Json.Object _ -> nested_error_message json | _ -> None);
          (match json with
           | Json.Array [ Json.Object _ as item ] -> nested_error_message item
           | _ -> None);
          (match json with Json.Object _ -> non_blank (Json.find "error" json) | _ -> None);
          (match json with Json.Object _ -> non_blank (Json.find "message" json) | _ -> None);
          (match json with Json.Object _ -> non_blank (Json.find "Message" json) | _ -> None);
          (match json with Json.Object _ -> non_blank (Json.find "detail" json) | _ -> None);
          (match json with
           | Json.Object _ -> (
               match Json.find "errors" json with
               | Some (Json.Array (Json.Object _ as first :: _)) ->
                   non_blank (Json.find "message" first)
               | _ -> None)
           | _ -> None);
        ]
      in
      List.find_map (fun x -> x) candidates

(* --- AIError reason (schema/errors.ts) --- *)

type reason = {
  tag : string;
  message : string;
  body : string option;
  http : http_context option;
  cause : string option;
  code : string option;
  retry_after_ms : int option;
  problem : string option;
  operation : string option;
  scope : string option;
  timeout_ms : int option;
  transport : string option;
  delivery : string option;
  provider : string option;
  route : string option;
  state : string option;
  job_id : string option;
  parameter : string option;
}

let make_reason tag message =
  {
    tag;
    message;
    body = None;
    http = None;
    cause = None;
    code = None;
    retry_after_ms = None;
    problem = None;
    operation = None;
    scope = None;
    timeout_ms = None;
    transport = None;
    delivery = None;
    provider = None;
    route = None;
    state = None;
    job_id = None;
    parameter = None;
  }

let retry_hint http =
  match http with
  | None -> None
  | Some h when h.status < 400 -> None
  | Some h -> (
      match List.assoc_opt "x-should-retry" h.headers with
      | Some "true" -> Some true
      | Some "false" -> Some false
      | _ -> None)

let contains_sub haystack needle =
  let lh = String.length haystack and ln = String.length needle in
  let rec go i = i + ln <= lh && (String.sub haystack i ln = needle || go (i + 1)) in
  ln = 0 || go 0

let is_retryable reason =
  match reason.tag with
  | "ProviderConfiguration" -> false
  | "QuotaExceeded" ->
      if Option.map (fun b -> contains_sub b "FreeLimitGoActiveError") reason.body = Some true then
        false
      else Option.value (retry_hint reason.http) ~default:false
  | "RateLimit" | "Provider" -> Option.value (retry_hint reason.http) ~default:true
  | "Timeout" -> Option.value (retry_hint reason.http) ~default:(reason.scope <> Some "poll")
  | "Network" ->
      Option.value (retry_hint reason.http)
        ~default:(reason.delivery <> Some "rejected"
                 && (reason.delivery <> Some "accepted" || reason.operation = Some "read"))
  | _ -> Option.value (retry_hint reason.http) ~default:false

let is_context_overflow reason = reason.tag = "ContextOverflow"

(* withContext: replace body/http; provider-reported reasons read their
   code from them when they have none (Network keeps its own code). *)
let with_context reason ?body ?http () =
  let next =
    {
      reason with
      body = (match body with Some _ -> body | None -> reason.body);
      http = (match http with Some _ -> http | None -> reason.http);
    }
  in
  let provider_reported =
    List.mem reason.tag
      [
        "RateLimit";
        "QuotaExceeded";
        "ContextOverflow";
        "PayloadTooLarge";
        "MediaLimit";
        "InvalidReasoning";
        "InvalidRequest";
        "Authentication";
        "ContentFilter";
        "Provider";
        "InvalidOutput";
      ]
  in
  if provider_reported && next.code = None then
    match reported_code next.body next.http with
    | Some code -> { next with code = Some code }
    | None -> next
  else next

let configuration_error provider message =
  { (make_reason "ProviderConfiguration" message) with provider = Some provider }

(* --- classifyProviderFailure --- *)

let classify_provider_failure ~message ?status ?raw_body ?data ?http ?retry_after_ms ?cause () =
  let details tag =
    {
      (make_reason tag message) with
      body = raw_body;
      http;
      cause;
      code = reported_code raw_body http;
    }
  in
  let body = Option.value raw_body ~default:"" in
  let codes =
    provider_codes data
    @ provider_codes (Some (Json.String body))
    @ provider_codes (Some (Json.String message))
    @ (match re_exec_captures gateway_code_label message with Some caps -> caps | None -> [])
    @ aws_error_type
        (Option.bind http (fun h -> List.assoc_opt "x-amzn-errortype" h.headers))
    |> List.map String.lowercase_ascii
  in
  let has code = List.mem code codes in
  let any_in set = List.exists (fun code -> List.mem code set) codes in
  let text =
    [ message; body ] |> List.filter (fun v -> v <> "") |> String.concat "\n"
  in
  let client_scoped =
    match status with None -> true | Some s -> s >= 400 && s < 500
  in
  let media_status =
    match status with None | Some 400 | Some 413 | Some 422 -> true | _ -> false
  in
  if
    media_status && not (has "throttlingexception")
    && (any_in media_limit_codes || is_media_limit text)
  then details "MediaLimit"
  else if
    status <> Some 429 && not (has "throttlingexception")
    && (has "request_too_large" || has "user_request_timeout" || is_payload_too_large text)
  then details "PayloadTooLarge"
  else if
    client_scoped
    && (has "context_length_exceeded" || has "model_context_window_exceeded"
       || (status <> Some 429 && not (has "throttlingexception")
          && is_context_overflow_message text))
  then details "ContextOverflow"
  else if status = Some 413 then details "PayloadTooLarge"
  else if client_scoped && status <> Some 429 && re_test thinking_signature_text message then
    details "InvalidReasoning"
  else if any_in content_policy_codes || (client_scoped && re_test content_policy_text message)
  then details "ContentFilter"
  else if
    status = Some 402 || any_in quota_codes
    || (status = Some 429 && re_test quota_text text)
  then { (details "QuotaExceeded") with retry_after_ms }
  else if
    status = Some 401 || status = Some 403 || any_in auth_codes
    || (status = Some 400 && re_test auth_text text)
  then details "Authentication"
  else if
    status = Some 429
    || List.exists
         (fun code ->
           contains_sub code "rate_limit" || code = "too_many_requests"
           || code = "throttlingexception")
         codes
    || re_test rate_limit_text text
  then { (details "RateLimit") with retry_after_ms }
  else if
    status = Some 408 || status = Some 409
    || (match status with Some s -> s >= 500 | None -> false)
    || ((match status with None -> true | Some s -> s < 400)
       && ((not (any_in invalid_request_codes)) && re_test server_error_text text
          || List.exists
               (fun code ->
                 List.mem code server_codes || contains_sub code "exhausted"
                 || contains_sub code "unavailable")
               codes))
  then { (details "Provider") with problem = Some "internal"; retry_after_ms }
  else if any_in invalid_request_codes then details "InvalidRequest"
  else if match status with Some s -> s >= 400 && s < 500 | None -> false then
    details "InvalidRequest"
  else { (details "Provider") with problem = Some "unknown" }

(* The replica's flat problem string for a classified reason. *)
let problem_of_reason reason =
  match reason.tag with
  | "ContextOverflow" -> "context-overflow"
  | "PayloadTooLarge" -> "payload-too-large"
  | "MediaLimit" -> "media-limit"
  | "InvalidReasoning" -> "invalid-reasoning"
  | "InvalidRequest" -> "invalid-request"
  | "Authentication" -> "auth"
  | "ContentFilter" -> "content-policy"
  | "QuotaExceeded" -> "quota"
  | "RateLimit" -> "rate-limit"
  | "Provider" -> Option.value reason.problem ~default:"unknown"
  | "InvalidOutput" -> "invalid-output"
  | "Unsupported" -> "unsupported"
  | "ProviderConfiguration" -> "configuration"
  | _ -> "unknown"

end

module Stream = struct
(* SSE framing aligned with opencode packages/ai/src/route/framing.ts
   (Framing.sse / sseWithDone / sseEvents over Effect's
   effect/encoding/Sse makeParser, i.e. the WHATWG event-stream
   parsing algorithm) plus the route/client.ts takeUntil terminal
   stop. UTF-8 text in, [data:] payload of each non-empty event out.
   Empty events, [data: null] proxy flushes and [data: : keepalive]
   are dropped. [[DONE]] is dropped by default, retained with
   [include_done], and retained for named events other than
   [message] when an event filter is set. Retry control events are
   ignored.

   Line splitting recognizes CR, LF and CRLF; a CR at the very end
   of a chunk is held back because the next chunk may start with
   the LF half of a CRLF. At EOF an incomplete event (no final
   blank line) is discarded, never flushed: the original framing
   only feeds the decoder and never ends it, so a trailing event
   without its blank line is not dispatched.

   Terminal stop: after an emitted payload satisfies the parser's
   terminal predicate, the parser is [stopped] and emits nothing
   further, including frames later in the same chunk. Callers that
   know their protocol pass [~terminal] (the original predicates
   live in the protocol modules; route/client.ts applies them with
   Stream.takeUntil). Without one, [default_terminal] sniffs the
   payload for the terminal shapes of the protocols that define
   one, so the whole-body [parse_sse] helpers built on [parse_all]
   truncate after the terminal frame exactly like the live
   takeUntil pipeline. That sniffing is a layering deviation from
   the original (framing there is protocol-blind); the predicates
   themselves are copied 1:1.

   Deviation for RSS (the original has no cap): a single line, and
   the accumulated [data:] bytes of one event, are capped at
   [max_line_bytes]; exceeding either raises [Framing_error]
   instead of buffering without bound. *)
(* Minimal JSON decoder producing Message.json, for decoding one SSE
   data payload into a stream event. Numbers keep int when integral. *)
module Json = struct
  exception Error of string

  let parse input =
    let pos = ref 0 in
    let len = String.length input in
    let peek () = if !pos < len then Some input.[!pos] else None in
    let bump () = incr pos in
    let skip_ws () =
      while
        !pos < len
        && (input.[!pos] = ' ' || input.[!pos] = '\t'
            || input.[!pos] = '\n' || input.[!pos] = '\r')
      do
        bump ()
      done
    in
    let expect c =
      skip_ws ();
      match peek () with
      | Some x when x = c -> bump ()
      | _ -> raise (Error (Printf.sprintf "expected %c" c))
    in
    let rec value () : Message.json =
      skip_ws ();
      match peek () with
      | Some '{' ->
          bump ();
          skip_ws ();
          if peek () = Some '}' then begin
            bump ();
            Message.Object []
          end
          else begin
            let rec members acc =
              let key =
                match value () with
                | Message.String s -> s
                | _ -> raise (Error "object key must be a string")
              in
              expect ':';
              let v = value () in
              skip_ws ();
              match peek () with
              | Some ',' ->
                  bump ();
                  members ((key, v) :: acc)
              | Some '}' ->
                  bump ();
                  Message.Object (List.rev ((key, v) :: acc))
              | _ -> raise (Error "expected , or } in object")
            in
            members []
          end
      | Some '[' ->
          bump ();
          skip_ws ();
          if peek () = Some ']' then begin
            bump ();
            Message.Array []
          end
          else begin
            let rec items acc =
              let v = value () in
              skip_ws ();
              match peek () with
              | Some ',' ->
                  bump ();
                  items (v :: acc)
              | Some ']' ->
                  bump ();
                  Message.Array (List.rev (v :: acc))
              | _ -> raise (Error "expected , or ] in array")
            in
            items []
          end
      | Some '"' -> Message.String (string ())
      | Some 't' -> literal "true" (Message.Bool true)
      | Some 'f' -> literal "false" (Message.Bool false)
      | Some 'n' -> literal "null" Message.Null
      | Some ('-' | '0' .. '9') -> number ()
      | _ -> raise (Error "unexpected character")
    and literal word result =
      let n = String.length word in
      if !pos + n <= len && String.sub input !pos n = word then begin
        pos := !pos + n;
        result
      end
      else raise (Error ("expected " ^ word))
    and string () =
      bump ();
      let buf = Buffer.create 32 in
      let rec go () =
        match peek () with
        | None -> raise (Error "unterminated string")
        | Some '"' ->
            bump ();
            Buffer.contents buf
        | Some '\\' ->
            bump ();
            (match peek () with
             | Some '"' -> Buffer.add_char buf '"'
             | Some '\\' -> Buffer.add_char buf '\\'
             | Some '/' -> Buffer.add_char buf '/'
             | Some 'b' -> Buffer.add_char buf '\b'
             | Some 'f' -> Buffer.add_char buf '\012'
             | Some 'n' -> Buffer.add_char buf '\n'
             | Some 'r' -> Buffer.add_char buf '\r'
             | Some 't' -> Buffer.add_char buf '\t'
             | Some 'u' ->
                 if !pos + 4 < len then begin
                   let hex = String.sub input (!pos + 1) 4 in
                   let code = int_of_string ("0x" ^ hex) in
                   pos := !pos + 4;
                   (* Surrogate pairs combine into one code point;
                      a lone surrogate is U+FFFD. Encoding each
                      half as 3-byte CESU is malformed UTF-8 and
                      crashed the TUI renderer. *)
                   let code =
                     if code >= 0xd800 && code <= 0xdbff then
                       if
                         !pos + 6 < len
                         && input.[!pos + 1] = '\\'
                         && input.[!pos + 2] = 'u'
                       then begin
                         let low =
                           int_of_string
                             ("0x" ^ String.sub input (!pos + 3) 4)
                         in
                         if low >= 0xdc00 && low <= 0xdfff then begin
                           pos := !pos + 6;
                           0x10000 + ((code - 0xd800) lsl 10)
                           + (low - 0xdc00)
                         end
                         else 0xfffd
                       end
                       else 0xfffd
                     else if code >= 0xdc00 && code <= 0xdfff then 0xfffd
                     else code
                   in
                   if code < 0x80 then Buffer.add_char buf (Char.chr code)
                   else if code < 0x800 then begin
                     Buffer.add_char buf
                       (Char.chr (0xc0 lor (code lsr 6)));
                     Buffer.add_char buf
                       (Char.chr (0x80 lor (code land 0x3f)))
                   end
                   else if code < 0x10000 then begin
                     Buffer.add_char buf
                       (Char.chr (0xe0 lor (code lsr 12)));
                     Buffer.add_char buf
                       (Char.chr (0x80 lor ((code lsr 6) land 0x3f)));
                     Buffer.add_char buf
                       (Char.chr (0x80 lor (code land 0x3f)))
                   end
                   else begin
                     Buffer.add_char buf
                       (Char.chr (0xf0 lor (code lsr 18)));
                     Buffer.add_char buf
                       (Char.chr (0x80 lor ((code lsr 12) land 0x3f)));
                     Buffer.add_char buf
                       (Char.chr (0x80 lor ((code lsr 6) land 0x3f)));
                     Buffer.add_char buf
                       (Char.chr (0x80 lor (code land 0x3f)))
                   end
                 end
                 else raise (Error "bad unicode escape")
             | _ -> raise (Error "bad escape"));
            bump ();
            go ()
        | Some c ->
            Buffer.add_char buf c;
            bump ();
            go ()
      in
      go ()
    and number () =
      let start = !pos in
      while
        !pos < len
        &&
        (match input.[!pos] with
         | '0' .. '9' | '-' | '+' | '.' | 'e' | 'E' -> true
         | _ -> false)
      do
        bump ()
      done;
      let text = String.sub input start (!pos - start) in
      match int_of_string_opt text with
      | Some i -> Message.Int i
      | None -> (
          match float_of_string_opt text with
          | Some f -> Message.Float f
          | None -> raise (Error ("bad number " ^ text)))
    in
    let result = value () in
    skip_ws ();
    if !pos <> len then raise (Error "trailing characters");
    result

  (* int_of_string on a bad \u escape raises Failure, Char.chr /
   String.sub bounds raise Invalid_argument: a malformed payload
   is a parse failure, never an escaping exception (terminal
   predicates and error-body sniffing call this on raw frames). *)
  let parse_opt input =
    try Some (parse input)
    with Error _ | Failure _ | Invalid_argument _ -> None
end

(* --- terminal predicates (protocol stream.terminal in the
   original; payloads here are still raw [data:] strings, so the
   JSON ones decode the payload the way route/client.ts decodes
   the frame before takeUntil tests it) --- *)

let done_terminal payload = payload = "[DONE]"

(* Cheap pre-filter so the JSON decode only runs on payloads that
   mention a terminal literal at all; most delta frames do not.
   One scan: every candidate literal starts with a quote. *)
let mentions_quoted payload literals =
  let n = String.length payload in
  let matches_at i literal =
    let m = String.length literal in
    i + m <= n
    &&
    let rec go j = j = m || (payload.[i + j] = literal.[j] && go (j + 1)) in
    go 0
  in
  let rec scan i =
    match String.index_from_opt payload i '"' with
    | None -> false
    | Some i -> List.exists (matches_at i) literals || scan (i + 1)
  in
  scan 0

let json_string_field name json =
  match json with
  | Message.Object fields -> (
      match List.assoc_opt name fields with
      | Some (Message.String value) -> Some value
      | _ -> None)
  | _ -> None

(* open-responses.ts TERMINAL_TYPES; meta-responses and the
   responses checkpoint/hosted-tools routes reuse it. *)
let responses_terminal_types =
  [ "error"; "response.completed"; "response.incomplete"; "response.failed" ]

let responses_terminal payload =
  mentions_quoted payload
    [
      "\"error\"";
      "\"response.completed\"";
      "\"response.incomplete\"";
      "\"response.failed\"";
    ]
  &&
  match Json.parse_opt payload with
  | Some json -> (
      match json_string_field "type" json with
      | Some type_ -> List.mem type_ responses_terminal_types
      | None -> false)
  | None -> false

(* cohere-chat.ts: terminal is the message-end event. *)
let cohere_terminal payload =
  mentions_quoted payload [ "\"message-end\"" ]
  &&
  match Json.parse_opt payload with
  | Some json -> json_string_field "type" json = Some "message-end"
  | None -> false

(* google-interactions.ts: interaction.completed is terminal
   unless the interaction asks for a continuation hop, in which
   case the transport resends and later frames still count. *)
let google_interactions_terminal payload =
  mentions_quoted payload [ "\"interaction.completed\"" ]
  &&
  match Json.parse_opt payload with
  | Some json ->
      json_string_field "event_type" json = Some "interaction.completed"
      &&
      let status =
        match json with
        | Message.Object fields -> (
            match List.assoc_opt "interaction" fields with
            | Some interaction -> json_string_field "status" interaction
            | None -> None)
        | _ -> None
      in
      status <> Some "requires_continuation"
  | None -> false

(* openai-chat.ts / venice-chat.ts / mistral-chat.ts terminate on
   the [DONE] sentinel (retained by sseWithDone framing). The
   union below is what an unconfigured parser applies; see the
   layering note at the top of the file. *)
let default_terminal payload =
  done_terminal payload
  || (mentions_quoted payload
        [
          "\"error\"";
          "\"response.completed\"";
          "\"response.incomplete\"";
          "\"response.failed\"";
          "\"message-end\"";
          "\"interaction.completed\"";
        ]
      &&
      match Json.parse_opt payload with
      | Some json ->
          (match json_string_field "type" json with
           | Some type_ ->
               List.mem type_ responses_terminal_types
               || type_ = "message-end"
           | None -> false)
          || (json_string_field "event_type" json
              = Some "interaction.completed"
              &&
              let status =
                match json with
                | Message.Object fields -> (
                    match List.assoc_opt "interaction" fields with
                    | Some interaction ->
                        json_string_field "status" interaction
                    | None -> None)
                | _ -> None
              in
              status <> Some "requires_continuation")
      | None -> false)

(* Protocols with no terminal predicate in the original
   (anthropic-messages, gemini): pass this to disable the default
   sniffing and consume until EOF like the original. *)
let never_terminal _payload = false

(* --- SSE parser --- *)

exception Framing_error of string

(* Deviation (RSS): see the header note. 64MiB is far above any
   legitimate single SSE line (a response.completed snapshot with
   large tool output included) and far below the 1G RSS ceiling. *)
let max_line_bytes = 64 * 1024 * 1024

type parser = {
  include_done : bool;
  events : string list option;
  terminal : (string -> bool) option;
  (* Unprocessed bytes live in [buf] from [offset]; [scan] is where
     the terminator search resumes, so a partial line fed byte by
     byte is scanned once overall, not once per chunk. Consumed
     prefix is dropped by compaction in [feed], keeping the whole
     framing linear instead of the old string-concat O(n^2). *)
  buf : Buffer.t;
  mutable offset : int;
  mutable scan : int;
  mutable data_lines : string list;
  mutable data_bytes : int;
  mutable event_name : string;
  mutable stopped : bool;
  (* A leading UTF-8 BOM is stripped by the original's
     Stream.decodeText (TextDecoder); it may split across chunks,
     so undecided prefix bytes are held in [held]. *)
  mutable bom_checked : bool;
  mutable held : string;
}

let create ?(include_done = false) ?events ?terminal () =
  {
    include_done;
    events;
    terminal;
    buf = Buffer.create 4096;
    offset = 0;
    scan = 0;
    data_lines = [];
    data_bytes = 0;
    event_name = "message";
    stopped = false;
    bom_checked = false;
    held = "";
  }

(* True once a terminal payload has been emitted; the caller
   should stop pulling the upstream (takeUntil). *)
let stopped parser = parser.stopped

let dispatch parser out =
  let lines = parser.data_lines in
  let name = parser.event_name in
  parser.data_lines <- [];
  parser.data_bytes <- 0;
  parser.event_name <- "message";
  (* WHATWG dispatch: an empty data buffer dispatches nothing
     (but still resets the event type buffer, above). *)
  if lines <> [] then begin
    let data = String.concat "\n" (List.rev lines) in
    let name_ok =
      match parser.events with
      | None -> true
      | Some names -> List.mem name names
    in
    if
      name_ok && data <> "" && data <> "null" && data <> ": keepalive"
      && (data <> "[DONE]" || parser.include_done
          || (parser.events <> None && name <> "message"))
    then begin
      out := data :: !out;
      let terminal =
        match parser.terminal with
        | Some predicate -> predicate data
        | None -> default_terminal data
      in
      if terminal then parser.stopped <- true
    end
  end

let add_data parser value =
  parser.data_bytes <- parser.data_bytes + String.length value + 1;
  if parser.data_bytes > max_line_bytes then
    raise
      (Framing_error
         (Printf.sprintf "SSE event exceeds %d bytes" max_line_bytes));
  parser.data_lines <- value :: parser.data_lines

let handle_line parser out line =
  if line = "" then dispatch parser out
  else if line.[0] = ':' then () (* comment / keepalive *)
  else
    match String.index_opt line ':' with
    | None ->
        (* Field name only, empty value (WHATWG). *)
        if line = "data" then add_data parser ""
        else if line = "event" then parser.event_name <- ""
    | Some i ->
        let field = String.sub line 0 i in
        let value =
          let rest = String.sub line (i + 1) (String.length line - i - 1) in
          if String.length rest > 0 && rest.[0] = ' ' then
            String.sub rest 1 (String.length rest - 1)
          else rest
        in
        (match field with
         | "data" -> add_data parser value
         | "event" -> parser.event_name <- value
         | _ -> ())

let bom = "\xef\xbb\xbf"

let strip_bom parser chunk =
  if parser.bom_checked then chunk
  else begin
    let text = parser.held ^ chunk in
    parser.held <- "";
    let n = String.length text in
    if n < 3 && String.sub bom 0 n = text then begin
      (* Possible BOM prefix; wait for the rest before deciding. *)
      parser.held <- text;
      ""
    end
    else begin
      parser.bom_checked <- true;
      if n >= 3 && String.sub text 0 3 = bom then
        String.sub text 3 (n - 3)
      else text
    end
  end

(* Feed one chunk of the response body; returns completed [data:]
   payloads in order. Chunks may split anywhere, including inside
   a line, between CR and LF, or between the two newlines that
   end an event. Once [stopped], later chunks are discarded
   without buffering. Raises [Framing_error] past the size cap. *)
let feed parser chunk =
  if parser.stopped then []
  else
    let chunk = strip_bom parser chunk in
    if chunk = "" then []
    else begin
      Buffer.add_string parser.buf chunk;
      let out = ref [] in
      let length = Buffer.length parser.buf in
      let check_line line_length =
        if line_length > max_line_bytes then
          raise
            (Framing_error
               (Printf.sprintf "SSE line exceeds %d bytes" max_line_bytes))
      in
      (* Terminator search runs over a copy of the unscanned tail
         (the new chunk, plus a held CR) so it can use the C-speed
         String.index_from_opt instead of per-byte Buffer.nth;
         positions in [tail] are buffer positions minus [base].
         The partial line before [base] was already scanned by
         earlier feeds and is never rescanned. *)
      let base = parser.scan in
      let tail = Buffer.sub parser.buf base (length - base) in
      let tail_length = String.length tail in
      (* Cached next CR/LF positions, refreshed only once [pos]
         passes them, so each search scans the tail once overall
         instead of once per line. *)
      let next_cr = ref (String.index_from_opt tail 0 '\r') in
      let next_lf = ref (String.index_from_opt tail 0 '\n') in
      let rec loop pos =
        if parser.stopped then begin
          (* Terminal frame reached: ignore the rest of this chunk
             and drop the buffered remainder. *)
          Buffer.clear parser.buf;
          parser.offset <- 0;
          parser.scan <- 0
        end
        else begin
          (match !next_cr with
           | Some i when i < pos ->
               next_cr := String.index_from_opt tail pos '\r'
           | _ -> ());
          (match !next_lf with
           | Some i when i < pos ->
               next_lf := String.index_from_opt tail pos '\n'
           | _ -> ());
          let terminator =
            match (!next_cr, !next_lf) with
            | None, None -> None
            | Some i, None -> Some i
            | None, Some i -> Some i
            | Some i, Some j -> Some (min i j)
          in
          match terminator with
          | Some i when tail.[i] = '\r' && i + 1 = tail_length ->
              (* Held trailing CR: the next chunk may start with
                 the LF half of a CRLF. Resume at the CR. *)
              parser.scan <- base + i;
              check_line (base + i - parser.offset)
          | Some i ->
              let terminator_length =
                if tail.[i] = '\r' && tail.[i + 1] = '\n' then 2 else 1
              in
              let line_end = base + i in
              check_line (line_end - parser.offset);
              let line =
                Buffer.sub parser.buf parser.offset
                  (line_end - parser.offset)
              in
              parser.offset <- line_end + terminator_length;
              parser.scan <- parser.offset;
              handle_line parser out line;
              loop (i + terminator_length)
          | None ->
              (* Partial line: resume the search at the next chunk. *)
              parser.scan <- length;
              check_line (length - parser.offset)
        end
      in
      loop 0;
      (* Compaction: drop the consumed prefix once it is at least
         half the buffer, so total copying stays linear. *)
      let remaining = Buffer.length parser.buf - parser.offset in
      if remaining = 0 then begin
        Buffer.clear parser.buf;
        parser.offset <- 0;
        parser.scan <- 0
      end
      else if parser.offset >= 65536 && parser.offset >= remaining then begin
        let rest = Buffer.sub parser.buf parser.offset remaining in
        Buffer.clear parser.buf;
        Buffer.add_string parser.buf rest;
        parser.scan <- parser.scan - parser.offset;
        parser.offset <- 0
      end;
      List.rev !out
    end

(* End of body: WHATWG discards any pending data. An event whose
   final blank line never arrived (or whose last line ends in a
   held CR) is not dispatched, matching the original framing,
   which feeds the decoder and never flushes it. Always returns
   []; the parser is left clean rather than poisoned, so the
   [feed parser body @ finish parser] idiom stays correct under
   either evaluation order. *)
let finish parser =
  parser.held <- "";
  parser.bom_checked <- false;
  Buffer.clear parser.buf;
  parser.offset <- 0;
  parser.scan <- 0;
  parser.data_lines <- [];
  parser.data_bytes <- 0;
  parser.event_name <- "message";
  []

let parse_all ?include_done ?events ?terminal body =
  let parser = create ?include_done ?events ?terminal () in
  let payloads = feed parser body in
  ignore (finish parser);
  payloads

(* Whole-body callers settle a framing failure as their
   invalid-output error instead of letting Framing_error escape
   the result channel (the streaming send_sse path already does). *)
let parse_all_result ?include_done ?events ?terminal body =
  try Ok (parse_all ?include_done ?events ?terminal body)
  with Framing_error message -> Error message

end

module Turn = struct
(* One streaming turn: provider-neutral stream events folded into
   assistant content. Event names and fields align with opencode
   packages/ai/src/schema/events.ts (StreamEvent), finish reasons with
   packages/schema/src/llm.ts, usage with AI.Usage, and the fold with
   ResponseFold in events.ts plus core session runner semantics
   (publish-stream-event.ts) and SessionUsage.tokens. *)

type finish_reason =
  | Stop
  | Length
  | Tool_calls
  | Content_filter
  | Error
  | Unknown

let finish_reason_to_string = function
  | Stop -> "stop"
  | Length -> "length"
  | Tool_calls -> "tool-calls"
  | Content_filter -> "content-filter"
  | Error -> "error"
  | Unknown -> "unknown"

let finish_reason_of_string = function
  | "stop" -> Stop
  | "length" -> Length
  | "tool-calls" -> Tool_calls
  | "content-filter" -> Content_filter
  | "error" -> Error
  | _ -> Unknown

type finish_details = {
  reason : finish_reason;
  detail : string option;
  raw : string option;
}

(* AI.Usage, provider-reported fields only. *)
type usage = {
  contextTokens : float option;
  inputTokens : float option;
  outputTokens : float option;
  nonCachedInputTokens : float option;
  cacheReadInputTokens : float option;
  cacheWriteInputTokens : float option;
  reasoningTokens : float option;
  totalTokens : float option;
  cost_usd : float option;
  cost_source : string option;
}

(* reportedBilling: a finite non-negative usage.cost is the
   provider-reported charge; otherwise Copilot's
   copilot_usage.total_nano_aiu / 1e11. *)
let reported_billing ~cost ~copilot_nano_aiu =
  match cost with
  | Some cost when Float.is_finite cost && cost >= 0. ->
      (Some cost, Some "provider")
  | _ -> (
      match copilot_nano_aiu with
      | Some nano when Float.is_finite nano && nano >= 0. ->
          (Some (nano /. 1e11), Some "provider")
      | _ -> (None, None))

let empty_usage =
  {
    contextTokens = None;
    inputTokens = None;
    outputTokens = None;
    nonCachedInputTokens = None;
    cacheReadInputTokens = None;
    cacheWriteInputTokens = None;
    reasoningTokens = None;
    totalTokens = None;
    cost_usd = None;
    cost_source = None;
  }

type native = (string * Message.json) list option

(* CompactionPart (ai schema/messages.ts): exactly one typed
   representation — encrypted checkpoint or summary text (null
   summary means the provider failed to produce one). *)
type compaction_representation =
  | Encrypted of string
  | Summary of string option

type event =
  | Step_start of { index : int }
  | Text_start of { id : string; native : native }
  | Text_delta of { id : string; text : string; native : native }
  | Text_end of { id : string; text : string option; native : native }
  | Reasoning_start of { id : string; native : native }
  | Reasoning_delta of { id : string; text : string; native : native }
  | Reasoning_end of { id : string; text : string option; native : native }
  | Tool_input_start of {
      id : string;
      name : string;
      namespace : string option;
      providerExecuted : bool option;
      native : native;
    }
  | Tool_input_delta of {
      id : string;
      name : string;
      namespace : string option;
      text : string;
    }
  | Tool_input_end of {
      id : string;
      name : string;
      namespace : string option;
      native : native;
    }
  | Tool_input_error of {
      id : string;
      name : string;
      namespace : string option;
      raw : string;
    }
  | Tool_call of {
      id : string;
      name : string;
      namespace : string option;
      input : Message.json;
      providerExecuted : bool option;
      native : native;
    }
  | Tool_result of {
      id : string;
      name : string;
      namespace : string option;
      result : Message.json;
      providerExecuted : bool option;
      native : native;
      (* session.tool.success/failed metadata (files/toolCalls/...);
         provider-executed results carry none. *)
      metadata : (string * Message.json) list option;
    }
  (* session.tool.progress: a running call's metadata replaces the
     last (codemode execute publishes toolCalls/files as it runs). *)
  | Tool_progress of {
      id : string;
      metadata : (string * Message.json) list;
    }
  | Step_finish of {
      index : int;
      finish : finish_details;
      usage : usage option;
      native : native;
    }
  | Finish of {
      finish : finish_details;
      usage : usage option;
      native : native;
    }
  | Compaction of {
      provider : string;
      id : string option;
      representation : compaction_representation;
    }
  | Raw of Message.json

(* route/client.ts rawFrame: JSON text frames are parsed; non-JSON
   sentinels such as [DONE] stay strings. includeRaw emits the raw
   frame before the events parsed from it. *)
let raw_of_payload payload =
  match Stream.Json.parse_opt payload with
  | Some json -> Raw json
  | None -> Raw (Message.String payload)

let with_raw include_raw payload = function
  | Ok events when include_raw -> Ok (raw_of_payload payload :: events)
  | result -> result

let event_type = function
  | Step_start _ -> "step-start"
  | Text_start _ -> "text-start"
  | Text_delta _ -> "text-delta"
  | Text_end _ -> "text-end"
  | Reasoning_start _ -> "reasoning-start"
  | Reasoning_delta _ -> "reasoning-delta"
  | Reasoning_end _ -> "reasoning-end"
  | Tool_input_start _ -> "tool-input-start"
  | Tool_input_delta _ -> "tool-input-delta"
  | Tool_input_end _ -> "tool-input-end"
  | Tool_input_error _ -> "tool-input-error"
  | Tool_call _ -> "tool-call"
  | Tool_result _ -> "tool-result"
  | Tool_progress _ -> "tool-progress"
  | Step_finish _ -> "step-finish"
  | Finish _ -> "finish"
  | Compaction _ -> "compaction"
  | Raw _ -> "raw"

(* --- decode one JSON payload into an event --- *)

let field name = function
  | Message.Object fields -> List.assoc_opt name fields
  | _ -> None

let string_field name json =
  match field name json with Some (Message.String s) -> Some s | _ -> None

let float_field name json =
  match field name json with
  | Some (Message.Int i) -> Some (float_of_int i)
  | Some (Message.Float f) -> Some f
  | _ -> None

let int_field name json =
  match field name json with
  | Some (Message.Int i) -> Some i
  | Some (Message.Float f) -> Some (int_of_float f)
  | _ -> None

let bool_field name json =
  match field name json with Some (Message.Bool b) -> Some b | _ -> None

let native_field json =
  match field "native" json with
  | Some (Message.Object fields) -> Some fields
  | _ -> None

let usage_of_json json =
  let cost = field "cost" json in
  {
    contextTokens = float_field "contextTokens" json;
    inputTokens = float_field "inputTokens" json;
    outputTokens = float_field "outputTokens" json;
    nonCachedInputTokens = float_field "nonCachedInputTokens" json;
    cacheReadInputTokens = float_field "cacheReadInputTokens" json;
    cacheWriteInputTokens = float_field "cacheWriteInputTokens" json;
    reasoningTokens = float_field "reasoningTokens" json;
    totalTokens = float_field "totalTokens" json;
    cost_usd =
      (match cost with Some c -> float_field "usd" c | None -> None);
    cost_source =
      (match cost with Some c -> string_field "source" c | None -> None);
  }

let finish_of_json json =
  {
    reason =
      finish_reason_of_string
        (Option.value (string_field "reason" json) ~default:"unknown");
    detail = string_field "detail" json;
    raw = string_field "raw" json;
  }

let decode json =
  let id () = Option.value (string_field "id" json) ~default:"" in
  let name () = Option.value (string_field "name" json) ~default:"" in
  let text () = Option.value (string_field "text" json) ~default:"" in
  match string_field "type" json with
  | Some "step-start" ->
      Some (Step_start { index = Option.value (int_field "index" json) ~default:0 })
  | Some "text-start" -> Some (Text_start { id = id (); native = native_field json })
  | Some "text-delta" ->
      Some (Text_delta { id = id (); text = text (); native = native_field json })
  | Some "text-end" ->
      Some
        (Text_end
           { id = id (); text = string_field "text" json; native = native_field json })
  | Some "reasoning-start" ->
      Some (Reasoning_start { id = id (); native = native_field json })
  | Some "reasoning-delta" ->
      Some
        (Reasoning_delta { id = id (); text = text (); native = native_field json })
  | Some "reasoning-end" ->
      Some
        (Reasoning_end
           { id = id (); text = string_field "text" json; native = native_field json })
  | Some "tool-input-start" ->
      Some
        (Tool_input_start
           {
             id = id ();
             name = name ();
             namespace = string_field "namespace" json;
             providerExecuted = bool_field "providerExecuted" json;
             native = native_field json;
           })
  | Some "tool-input-delta" ->
      Some
        (Tool_input_delta
           {
             id = id ();
             name = name ();
             namespace = string_field "namespace" json;
             text = text ();
           })
  | Some "tool-input-end" ->
      Some
        (Tool_input_end
           {
             id = id ();
             name = name ();
             namespace = string_field "namespace" json;
             native = native_field json;
           })
  | Some "tool-input-error" ->
      Some
        (Tool_input_error
           {
             id = id ();
             name = name ();
             namespace = string_field "namespace" json;
             raw = Option.value (string_field "raw" json) ~default:"";
           })
  | Some "tool-call" ->
      Some
        (Tool_call
           {
             id = id ();
             name = name ();
             namespace = string_field "namespace" json;
             input = Option.value (field "input" json) ~default:Message.Null;
             providerExecuted = bool_field "providerExecuted" json;
             native = native_field json;
           })
  | Some "tool-result" ->
      Some
        (Tool_result
           {
             id = id ();
             name = name ();
             namespace = string_field "namespace" json;
             result = Option.value (field "result" json) ~default:Message.Null;
             providerExecuted = bool_field "providerExecuted" json;
             native = native_field json;
             metadata =
               (match field "metadata" json with
                | Some (Message.Object fields) -> Some fields
                | _ -> None);
           })
  | Some "tool-progress" ->
      Some
        (Tool_progress
           {
             id = id ();
             metadata =
               (match field "metadata" json with
                | Some (Message.Object fields) -> fields
                | _ -> []);
           })
  | Some "step-finish" ->
      Some
        (Step_finish
           {
             index = Option.value (int_field "index" json) ~default:0;
             finish = finish_of_json json;
             usage =
               Option.map usage_of_json (field "usage" json);
             native = native_field json;
           })
  | Some "finish" ->
      Some
        (Finish
           {
             finish = finish_of_json json;
             usage = Option.map usage_of_json (field "usage" json);
             native = native_field json;
           })
  | Some "compaction" -> (
      match string_field "provider" json with
      | None -> None
      | Some provider -> (
          let id = string_field "id" json in
          match (field "encrypted" json, field "text" json) with
          | Some (Message.String encrypted), None ->
              Some
                (Compaction
                   { provider; id; representation = Encrypted encrypted })
          | None, Some (Message.String text) ->
              Some
                (Compaction
                   {
                     provider;
                     id;
                     representation = Summary (Some text);
                   })
          | None, Some Message.Null ->
              Some
                (Compaction
                   { provider; id; representation = Summary None })
          | _ -> None))
  | Some "raw" ->
      Some (Raw (Option.value (field "data" json) ~default:Message.Null))
  | _ -> None

(* --- fold events into assistant content (ResponseFold) --- *)

type slot_kind = Text_slot | Reasoning_slot

type slot = {
  kind : slot_kind;
  mutable chunks : string list;
  mutable final : string option;
  mutable native : native;
  mutable time_created : int64 option;
  mutable time_completed : int64 option;
}

type entry =
  | Slot of slot
  | Content of Message.assistant_content

type state = {
  mutable entries : entry list;
  text_slots : (string, slot) Hashtbl.t;
  reasoning_slots : (string, slot) Hashtbl.t;
  tools : (string, int) Hashtbl.t;
  mutable invalid : (string * string * string) list;
  mutable output : bool;
  mutable usage : usage option;
  mutable terminal : finish_details option;
  mutable time_first_token : int64 option;
  mutable time_streamed : int64 option;
  mutable tool_input_text : (string, Buffer.t) Hashtbl.t;
}

let empty () =
  {
    entries = [];
    text_slots = Hashtbl.create 4;
    reasoning_slots = Hashtbl.create 4;
    tools = Hashtbl.create 4;
    invalid = [];
    output = false;
    usage = None;
    terminal = None;
    time_first_token = None;
    time_streamed = None;
    tool_input_text = Hashtbl.create 4;
  }

let ensure_slot state kind id native =
  let table =
    match kind with
    | Text_slot -> state.text_slots
    | Reasoning_slot -> state.reasoning_slots
  in
  match Hashtbl.find_opt table id with
  | Some slot -> slot
  | None ->
      let slot =
        {
          kind;
          chunks = [];
          final = Some "";
          native;
          time_created = Some (Message.now_ms ());
          time_completed = None;
        }
      in
      state.entries <- state.entries @ [ Slot slot ];
      Hashtbl.replace table id slot;
      slot

let reduce_delta state kind id text native =
  let slot = ensure_slot state kind id native in
  if text <> "" then begin
    (match slot.final with
     | Some existing when existing <> "" ->
         slot.chunks <- slot.chunks @ [ existing ];
         slot.final <- None
     | Some _ -> slot.final <- None
     | None -> ());
    slot.chunks <- slot.chunks @ [ text ]
  end;
  if native <> None then slot.native <- native

let reduce_end state kind id text native =
  let table =
    match kind with
    | Text_slot -> state.text_slots
    | Reasoning_slot -> state.reasoning_slots
  in
  let slot =
    match text with
    | Some _ -> Some (ensure_slot state kind id native)
    | None -> Hashtbl.find_opt table id
  in
  match slot with
  | None -> ()
  | Some slot ->
      (match text with
       | Some final ->
           slot.chunks <- [];
           slot.final <- Some final
       | None -> ());
      if native <> None then slot.native <- native;
      slot.time_completed <- Some (Message.now_ms ())

let slot_text slot =
  match slot.final with
  | Some text -> text
  | None -> String.concat "" slot.chunks

let input_record = function
  | Message.Object fields -> fields
  | _ -> []

let upsert_tool state id content =
  match Hashtbl.find_opt state.tools id with
  | Some index ->
      state.entries <-
        List.mapi
          (fun i entry -> if i = index then Content content else entry)
          state.entries
  | None ->
      Hashtbl.replace state.tools id (List.length state.entries);
      state.entries <- state.entries @ [ Content content ]

let tool_content ~id ~name ~executed ~native ~state =
  Message.Tool
    {
      id;
      name;
      executed;
      native;
      state;
      time_created = Message.now_ms ();
      time_ran = None;
      time_completed = None;
    }

let json_text value =
  let rec convert = function
    | Message.Null -> Json.Null
    | Message.Bool value -> Json.Bool value
    | Message.Int value -> Json.Number (string_of_int value)
    | Message.Float value -> Json.Number (Printf.sprintf "%g" value)
    | Message.String value -> Json.String value
    | Message.Array values -> Json.Array (List.map convert values)
    | Message.Object fields ->
        Json.Object (List.map (fun (k, v) -> (k, convert v)) fields)
  in
  Json.to_string (convert value)

(* A new provider step after a terminal finish starts a fresh
   assistant message (runner/llm.ts: each step settles its own
   message; the caller persists the previous step). Content,
   usage and finish reset so the fold holds only the current
   step; a Step_start inside one response (no finish yet) is
   a no-op. *)
let reset_step state =
  state.entries <- [];
  Hashtbl.clear state.text_slots;
  Hashtbl.clear state.reasoning_slots;
  Hashtbl.clear state.tools;
  Hashtbl.clear state.tool_input_text;
  state.invalid <- [];
  state.output <- false;
  state.usage <- None;
  state.terminal <- None;
  state.time_first_token <- None;
  state.time_streamed <- None

let reduce state event =
  (match event with
   | Text_delta { text; _ } | Reasoning_delta { text; _ }
   | Tool_input_delta { text; _ }
     when text <> "" && state.time_first_token = None ->
       state.time_first_token <- Some (Message.now_ms ())
   | Step_finish _ | Finish _ ->
       state.time_streamed <- Some (Message.now_ms ())
   | _ -> ());
  (match event with
   | Raw _ -> ()
   | Step_start _ ->
       if state.terminal <> None then reset_step state
   | _ -> state.output <- true);
  (match event with
   | Raw _ | Step_start _ -> ()
   | Text_start { id; native } ->
       ignore (ensure_slot state Text_slot id native)
   | Text_delta { id; text; native } ->
       reduce_delta state Text_slot id text native
   | Text_end { id; text; native } ->
       reduce_end state Text_slot id text native
   | Reasoning_start { id; native } ->
       ignore (ensure_slot state Reasoning_slot id native)
   | Reasoning_delta { id; text; native } ->
       reduce_delta state Reasoning_slot id text native
   | Reasoning_end { id; text; native } ->
       reduce_end state Reasoning_slot id text native
   | Tool_input_start { id; name; providerExecuted; native; _ } ->
       Hashtbl.replace state.tool_input_text id (Buffer.create 64);
       upsert_tool state id
         (tool_content ~id ~name ~executed:providerExecuted ~native
            ~state:(Message.Streaming { input = "" }))
   | Tool_input_delta { id; name; text; _ } ->
       let buffer =
         match Hashtbl.find_opt state.tool_input_text id with
         | Some buffer -> buffer
         | None ->
             let buffer = Buffer.create 64 in
             Hashtbl.replace state.tool_input_text id buffer;
             buffer
       in
       Buffer.add_string buffer text;
       upsert_tool state id
         (tool_content ~id ~name ~executed:None ~native:None
            ~state:(Message.Streaming { input = Buffer.contents buffer }))
   | Tool_input_end _ -> ()
   | Tool_input_error { id; name; raw; _ } ->
       state.invalid <- state.invalid @ [ (id, name, raw) ]
   | Tool_call { id; name; input; providerExecuted; native; _ } ->
       upsert_tool state id
         (tool_content ~id ~name ~executed:providerExecuted ~native
            ~state:
              (Message.Running
                 { input = input_record input; metadata = []; data = None }))
   | Tool_result { id; name; result; providerExecuted; native; metadata; _ } ->
       (* publish-stream-event.ts: the result replaces the running
          call's state, keeping its input; a JSON result is stored
          as JSON text under the $opencodeJsonResult native marker
          so hosted items replay verbatim. *)
       let prior_input, prior_native =
         match Hashtbl.find_opt state.tools id with
         | Some index -> (
             match List.nth_opt state.entries index with
             | Some
                 (Content
                    (Message.Tool
                       { state = Message.Running { input; _ }; native; _ })) ->
                 (input, native)
             | _ -> ([], None))
         | None -> ([], None)
       in
       let native =
         match native with Some _ -> native | None -> prior_native
       in
       let error_state message content =
         Message.Error
           {
             input = prior_input;
             error =
               {
                 Message.type_ = "tool.execution";
                 message;
                 status = None;
                 retryAfterMs = None;
               };
             content;
             metadata = None;
           }
       in
       let completed content =
         Message.Completed
           { input = prior_input; content; metadata }
       in
       let native, tool_state =
         match result with
         | Message.Object fields
           when List.assoc_opt "type" fields
                = Some (Message.String "error") ->
             let message =
               match List.assoc_opt "value" fields with
               | Some (Message.String s) -> s
               | Some value -> json_text value
               | None -> ""
             in
             (native, error_state message None)
         | Message.Object fields
           when List.assoc_opt "type" fields
                = Some (Message.String "json") ->
             let value =
               Option.value (List.assoc_opt "value" fields)
                 ~default:Message.Null
             in
             let native =
               Some
                 (("$opencodeJsonResult", Message.Bool true)
                 :: Option.value native ~default:[])
             in
             ( native,
               completed
                 [
                   Message.ToolText
                     { text = json_text value };
                 ] )
         | Message.Object fields
           when List.assoc_opt "type" fields
                = Some (Message.String "content") ->
             let items =
               match List.assoc_opt "value" fields with
               | Some (Message.Array items) -> items
               | _ -> []
             in
             let content =
               List.filter_map
                 (function
                   | Message.Object item -> (
                       match List.assoc_opt "type" item with
                       | Some (Message.String "text") -> (
                           match List.assoc_opt "text" item with
                           | Some (Message.String text) ->
                               Some (Message.ToolText { text })
                           | _ -> None)
                       | Some (Message.String "file") -> (
                           match
                             ( List.assoc_opt "uri" item,
                               List.assoc_opt "mime" item )
                           with
                           | Some (Message.String uri), Some (Message.String mime) ->
                               Some
                                 (Message.ToolFile
                                    { uri; mime; name = None })
                           | _ -> None)
                       | _ -> None)
                   | _ -> None)
                 items
             in
             (native, completed content)
         | Message.String text ->
             (native, completed [ Message.ToolText { text } ])
         | _ -> (native, completed [])
       in
       upsert_tool state id
         (tool_content ~id ~name ~executed:providerExecuted ~native
            ~state:tool_state)
   | Tool_progress { id; metadata } -> (
       (* publish-stream-event progress: only a called, unsettled
          tool takes progress; its running state metadata is
          replaced wholesale. *)
       match Hashtbl.find_opt state.tools id with
       | Some index -> (
           match List.nth_opt state.entries index with
           | Some
               (Content
                  (Message.Tool
                     ({ state = Message.Running running; _ } as tool))) ->
               state.entries <-
                 List.mapi
                   (fun i entry ->
                     if i = index then
                       Content
                         (Message.Tool
                            {
                              tool with
                              state =
                                Message.Running { running with metadata };
                            })
                     else entry)
                   state.entries
           | _ -> ())
       | None -> ())
   | Compaction _ -> ()
   | Step_finish { finish; usage; _ } ->
       if usage <> None then state.usage <- usage;
       state.terminal <- Some finish
   | Finish { finish; usage; _ } ->
       if usage <> None then state.usage <- usage;
       state.terminal <- Some finish);
  state

let content state =
  List.map
    (function
      | Slot slot -> (
          match slot.kind with
          | Text_slot ->
              Message.Text { text = slot_text slot; native = slot.native }
          | Reasoning_slot ->
              Message.Reasoning
                {
                  text = slot_text slot;
                  native = slot.native;
                  time_created = slot.time_created;
                  time_completed = slot.time_completed;
                })
      | Content content -> content)
    state.entries

let text state =
  content state
  |> List.filter_map (function
       | Message.Text t -> Some t.text
       | _ -> None)
  |> String.concat ""

(* SessionUsage.tokens: non-cached input, visible output
   (output minus reasoning, clamped), reasoning, cache read/write;
   missing or non-finite values become 0, negatives clamp to 0. *)
let tokens_of_usage usage =
  let safe = function
    | Some value when Float.is_finite value -> max 0. value
    | _ -> 0.
  in
  let visible_output =
    match usage with
    | None -> 0.
    | Some u ->
        max 0.
          (Option.value u.outputTokens ~default:0.
           -. Option.value u.reasoningTokens ~default:0.)
  in
  {
    Message.input =
      safe (Option.bind usage (fun u -> u.nonCachedInputTokens));
    output = safe (Some visible_output);
    reasoning = safe (Option.bind usage (fun u -> u.reasoningTokens));
    cache_read =
      safe (Option.bind usage (fun u -> u.cacheReadInputTokens));
    cache_write =
      safe (Option.bind usage (fun u -> u.cacheWriteInputTokens));
  }

type result = {
  content : Message.assistant_content list;
  usage : usage option;
  tokens : Message.tokens;
  finish : finish_details;
  invalid : (string * string * string) list;
  time_first_token : int64 option;
  time_streamed : int64 option;
}

(* ResponseFold.complete / loop collect: only after terminal finish.
   The loop error text is from packages/ai/src/loop.ts. *)
let complete state =
  match state.terminal with
  | None -> Stdlib.Error "The stream ended without a finish event."
  | Some finish ->
      Ok
        {
          content = content state;
          usage = state.usage;
          tokens = tokens_of_usage state.usage;
          finish;
          invalid = state.invalid;
          time_first_token = state.time_first_token;
          time_streamed =
            (match state.time_streamed with
             | Some _ as streamed -> streamed
             | None -> Some (Message.now_ms ()));
        }

let partial_text state = if state.output then Some (text state) else None

let fold events = List.fold_left reduce (empty ()) events

(* Decode an SSE body of provider-neutral event JSON payloads and fold
   it into one turn result. Unknown event types are tolerated and
   ignored, matching the original forward-compatibility rule. *)
let of_sse ?include_done body =
  let payloads = Stream.parse_all ?include_done body in
  let events =
    List.filter_map
      (fun payload ->
        match Stream.Json.parse_opt payload with
        | Some json -> decode json
        | None -> None)
      payloads
  in
  complete (fold events)

end

module Which_util = struct
(* util/which.ts (read as plain text): PATH search with the global
   bin directory appended, Windows Path/PathExt casing fallbacks and
   PATHEXT extensions. The Microsoft Store app-execution-alias
   fallback is Windows-only; on this platform [is_app_execution_alias]
   is always false, exactly as the original's platform check. *)

let is_executable path =
  try
    let stat = Unix.stat path in
    stat.Unix.st_kind = Unix.S_REG
    &&
    (Unix.access path [ Unix.X_OK ];
     true)
  with Unix.Unix_error _ -> false

let is_app_execution_alias _file = false

let which ?env ?bin cmd =
  let getenv name =
    match env with
    | Some env -> List.assoc_opt name env
    | None -> Sys.getenv_opt name
  in
  let base =
    match getenv "PATH" with
    | Some path -> path
    | None -> (
        match getenv "Path" with
        | Some path -> path
        | None -> (
            match Sys.getenv_opt "PATH" with
            | Some path -> path
            | None -> Option.value (Sys.getenv_opt "Path") ~default:""))
  in
  let search =
    match bin with
    | Some bin when base <> "" && bin <> "" -> base ^ ":" ^ bin
    | Some bin when base = "" -> bin
    | _ -> base
  in
  if String.contains cmd '/' then
    if is_executable cmd then Some cmd else None
  else
    String.split_on_char ':' search
    |> List.find_map (fun directory ->
           let directory = if directory = "" then "." else directory in
           let candidate = Filename.concat directory cmd in
           if is_executable candidate then Some candidate else None)

end

module Effort_updates = struct
(* Effort updates, aligned with opencode packages/ai/src/effort-updates.ts
   plus the supportsEffortUpdates predicates and marker lowering in
   protocols/anthropic-messages.ts, protocols/openai-responses.ts,
   protocols/open-responses.ts, providers/amazon-bedrock.ts (Mantle),
   cache-policy.ts (tail breakpoint walks past markers) and
   tool-history.ts (system updates held until pending tool calls are
   answered). Changing the top-level reasoning effort invalidates the
   provider prompt cache; protocols with a native per-message update
   keep it frozen and lower Message.effort(...) markers instead, other
   routes strip them. *)

type message =
  | User of string
  | Assistant of string
  | Assistant_tool_call of { id : string; name : string }
  | Tool_result of { id : string; name : string; result : Message.json }
  | System of string
  | Effort of { effort : string option; previous : string option }

type protocol =
  | Anthropic_messages
  | Mantle_messages (* Bedrock Mantle Anthropic Messages *)
  | Wrapped_messages (* Alibaba/Meta/ZAI messages: Anthropic format, opt-in *)
  | Openai_responses
  | Open_responses (* opt-in only *)
  | Other (* e.g. Gemini: markers compile away *)

type request = {
  model_id : string;
  provider : string;
  api_name : string;
  protocol : protocol;
  updates_override : bool option;
  thinking : string option; (* native.thinking.type *)
  native_effort : string option;
    (* anthropic: native.effort / output_config.effort;
       responses: native.reasoningEffort *)
  format : Message.json option; (* anthropic output_config.format *)
  context_management : Message.json option;
  reasoning_mode : string option; (* native.reasoningMode *)
  body_reasoning_mode : string option; (* http.body.reasoning.mode *)
  persistent_reasoning : bool;
  cache_auto : bool;
  messages : message list;
}

let make_request ?(provider = "") ?(api_name = "") ?updates_override ?thinking
    ?native_effort ?format ?context_management ?reasoning_mode
    ?body_reasoning_mode ?(persistent_reasoning = false) ?(cache_auto = false)
    ~model_id ~protocol messages =
  {
    model_id;
    provider;
    api_name;
    protocol;
    updates_override;
    thinking;
    native_effort;
    format;
    context_management;
    reasoning_mode;
    body_reasoning_mode;
    persistent_reasoning;
    cache_auto;
    messages;
  }

let effort_update = function
  | Effort { effort; previous } -> Some (effort, previous)
  | _ -> None

let strip_effort_updates request =
  let messages =
    List.filter (fun m -> effort_update m = None) request.messages
  in
  if List.length messages = List.length request.messages then request
  else { request with messages }

(* claudeVersion (protocols/utils/claude-model.ts): accept gateway
   namespaces and Vertex suffixes without treating a snapshot date as a
   minor version. Regex: (?:^|[./])claude-([a-z]+)-(\d+)(?:[.-](\d{1,2}))?(?:$|[-:@])
   on the lowercased id. *)
let claude_version id =
  let id = String.lowercase_ascii id in
  let n = String.length id in
  let is_digit c = c >= '0' && c <= '9' in
  let is_alpha c = c >= 'a' && c <= 'z' in
  let starts_at i prefix =
    let m = String.length prefix in
    i + m <= n && String.sub id i m = prefix
  in
  let rec scan i =
    if i >= n then None
    else if
      (i = 0 || id.[i - 1] = '.' || id.[i - 1] = '/')
      && starts_at i "claude-"
    then (
      let j = ref (i + 7) in
      while !j < n && is_alpha id.[!j] do
        incr j
      done;
      if !j = i + 7 || !j >= n || id.[!j] <> '-' then scan (i + 1)
      else
        let family = String.sub id (i + 7) (!j - i - 7) in
        let k = ref (!j + 1) in
        while !k < n && is_digit id.[!k] do
          incr k
        done;
        if !k = !j + 1 then scan (i + 1)
        else
          let major =
            int_of_string (String.sub id (!j + 1) (!k - !j - 1))
          in
          (* optional minor: [.-](\d{1,2}) followed by ($|[-:@]); the
             regex backtracks to no-minor when that fails *)
          let minor, after =
            if !k < n && (id.[!k] = '.' || id.[!k] = '-') then
              let m = ref (!k + 1) in
              while !m < n && is_digit id.[!m] && !m - !k <= 2 do
                incr m
              done;
              if !m > !k + 1 && (!m >= n || id.[!m] = '-' || id.[!m] = ':' || id.[!m] = '@')
              then
                ( int_of_string (String.sub id (!k + 1) (!m - !k - 1)),
                  !m )
              else (0, !k)
            else (0, !k)
          in
          if after >= n || id.[after] = '-' || id.[after] = ':' || id.[after] = '@'
          then Some (family, major, minor)
          else scan (i + 1))
    else scan (i + 1)
  in
  scan 0

let is_thinking_off = function
  | Some ("disabled" | "between_tools") -> true
  | _ -> false

(* Per-turn effort started with Claude Opus 5 and every Claude 5.1
   model; later versions of any family inherit it. *)
let supports_anthropic request =
  if is_thinking_off request.thinking then false
  else
    match request.updates_override with
    | Some override -> override
    | None -> (
        match claude_version request.model_id with
        | None -> false
        | Some (family, major, minor) ->
            if family = "opus" && major >= 5 then true
            else major > 5 || (major = 5 && minor >= 1))

(* Mantle rejects mid-conversation output_config on Opus 5.0; support
   starts at 5.1+. *)
let supports_mantle request =
  if not (supports_anthropic request) then false
  else if request.updates_override <> None then true
  else
    match claude_version request.model_id with
    | None -> false
    | Some (_, major, minor) -> major > 5 || (major = 5 && minor >= 1)

(* GPT-6 and later default to configuration_update support, except in
   reasoning.mode "pro", with automatic context management, or with
   persistent reasoning (which sends no effort at all). *)
let supports_openai_responses request =
  if request.context_management <> None then false
  else if request.persistent_reasoning then false
  else if request.reasoning_mode = Some "pro" then false
  else if request.body_reasoning_mode = Some "pro" then false
  else
    match request.updates_override with
    | Some override -> override
    | None ->
        (* /(?:^|\/)gpt-(\d+)(?:\.\d+)?(?:-|$)/i *)
        let id = String.lowercase_ascii request.model_id in
        let n = String.length id in
        let is_digit c = c >= '0' && c <= '9' in
        let rec scan i =
          if i + 4 > n then false
          else if
            (i = 0 || id.[i - 1] = '/') && String.sub id i 4 = "gpt-"
          then
            let k = ref (i + 4) in
            while !k < n && is_digit id.[!k] do
              incr k
            done;
            if !k = i + 4 then scan (i + 1)
            else
              let major =
                int_of_string (String.sub id (i + 4) (!k - i - 4))
              in
              let after =
                if !k < n && id.[!k] = '.' then
                  let m = ref (!k + 1) in
                  while !m < n && is_digit id.[!m] do
                    incr m
                  done;
                  if !m > !k + 1 then !m else !k
                else !k
              in
              if after >= n || id.[after] = '-' then major >= 6
              else scan (i + 1)
          else scan (i + 1)
        in
        scan 0

let supports request =
  match request.protocol with
  | Anthropic_messages -> supports_anthropic request
  | Mantle_messages -> supports_mantle request
  | Wrapped_messages | Open_responses ->
      (* Not every server accepts the update, so only models that opt
         in get it. *)
      request.updates_override = Some true
  | Openai_responses -> supports_openai_responses request
  | Other -> false

let apply_effort_updates request =
  if supports request then request else strip_effort_updates request

(* Reverted or forked history can leave the last marker disagreeing
   with the requested effort. *)
let resolve_effort_updates request current =
  let updates =
    List.filter_map effort_update request.messages
  in
  match updates with
  | [] -> (request, current)
  | first :: _ ->
      let last_effort, _ = List.nth updates (List.length updates - 1) in
      if last_effort <> current then (strip_effort_updates request, current)
      else (request, snd first)

(* normalizeToolHistory (tool-history.ts): system updates cannot sit
   between a tool call and its results, so they wait until every
   pending call is answered. *)
let normalize_tool_history messages =
  let pending = ref [] in
  let held = ref [] in
  let out = ref [] in
  let release () =
    if !pending = [] then (
      out := !out @ !held;
      held := [])
  in
  List.iter
    (fun message ->
      match message with
      | Tool_result { id; _ } ->
          pending := List.filter (fun p -> p <> id) !pending;
          out := !out @ [ message ];
          release ()
      | System _ | Effort _ when !pending <> [] -> held := !held @ [ message ]
      | Assistant_tool_call { id; _ } ->
          out := !out @ [ message ];
          pending := id :: !pending
      | _ -> out := !out @ [ message ])
    messages;
  out := !out @ !held;
  !out

let rec json_to_string = function
  | Message.Null -> "null"
  | Message.Bool b -> if b then "true" else "false"
  | Message.Int i -> string_of_int i
  | Message.Float f -> Printf.sprintf "%g" f
  | Message.String s -> Printf.sprintf "%S" s
  | Message.Array items ->
      "[" ^ String.concat "," (List.map json_to_string items) ^ "]"
  | Message.Object fields ->
      "{"
      ^ String.concat ","
          (List.map
             (fun (k, v) -> Printf.sprintf "%S:%s" k (json_to_string v))
             fields)
      ^ "}"

let obj fields = Message.Object fields
let str s = Message.String s

(* ---- Anthropic Messages lowering (marker-relevant slice) ---- *)

let anthropic_default_effort = "high"

let supports_native_system_updates request =
  match claude_version request.model_id with
  | None -> false
  | Some (family, major, minor) ->
      if family = "opus" && major = 4 then minor >= 8 else major >= 5

(* Returns (messages json, output_config json option). Cache policy:
   the tail breakpoint walks back past a trailing effort marker and
   marks the latest user text block ephemeral. *)
let compile_anthropic request =
  let request = apply_effort_updates request in
  let messages = normalize_tool_history request.messages in
  let request = { request with messages } in
  let resolved, frozen =
    resolve_effort_updates request request.native_effort
  in
  let hold = supports_native_system_updates resolved in
  let out = ref [] in
  let held = ref [] in
  let text_block ?cache text =
    obj
      ([ ("type", str "text"); ("text", str text) ]
      @
      match cache with
      | Some marker -> [ ("cache_control", marker) ]
      | None -> [])
  in
  let accepts_native () =
    match
      List.find_opt
        (fun m ->
          match m with
          | Message.Object fields ->
              List.assoc_opt "role" fields <> Some (str "system")
          | _ -> false)
        (List.rev !out)
    with
    | Some (Message.Object fields) ->
        List.assoc_opt "role" fields = Some (str "user")
    | _ -> false
  in
  let release_held () =
    let native = accepts_native () in
    List.iter
      (fun text ->
        if native then
          out :=
            !out
            @ [
                obj
                  [
                    ("role", str "system");
                    ( "content",
                      Message.Array
                        [
                          obj
                            [
                              ("type", str "text");
                              ("text", str text);
                              ("cache_control", Message.Null);
                            ];
                        ] );
                  ];
              ]
        else
          (* appendToUserTurn with the wrapped system update *)
          let block = text_block text in
          match List.rev !out with
          | Message.Object fields :: rest
            when List.assoc_opt "role" fields = Some (str "user") ->
              let content =
                match List.assoc_opt "content" fields with
                | Some (Message.Array blocks) -> blocks @ [ block ]
                | _ -> [ block ]
              in
              out :=
                List.rev rest
                @ [
                    obj
                      [
                        ("role", str "user");
                        ("content", Message.Array content);
                      ];
                  ]
          | _ ->
              out :=
                !out
                @ [
                    obj
                      [
                        ("role", str "user");
                        ("content", Message.Array [ block ]);
                      ];
                  ])
      !held;
    held := []
  in
  (* tail cache mark: latest non-marker message when it is a user turn *)
  let tail_index =
    if not resolved.cache_auto then None
    else
      let rec go i = function
        | [] -> None
        | Effort _ :: rest -> go (i + 1) rest
        | _ -> Some i
      in
      go 0 (List.rev resolved.messages)
      |> Option.map (fun from_end ->
             List.length resolved.messages - 1 - from_end)
  in
  List.iteri
    (fun index message ->
      match message with
      | Effort { effort; _ } ->
          out :=
            !out
            @ [
                obj
                  [
                    ("role", str "system");
                    ("content", Message.Array []);
                    ( "output_config",
                      obj
                        [
                          ( "effort",
                            str
                              (Option.value effort
                                 ~default:anthropic_default_effort) );
                        ] );
                  ];
              ]
      | System text ->
          if hold then held := !held @ [ text ]
          else (
            held := !held @ [ text ];
            release_held ())
      | User text ->
          let cache =
            if tail_index = Some index then
              Some (obj [ ("type", str "ephemeral") ])
            else None
          in
          out :=
            !out
            @ [
                obj
                  [
                    ("role", str "user");
                    ("content", Message.Array [ text_block ?cache text ]);
                  ];
              ]
      | Assistant text ->
          release_held ();
          out :=
            !out
            @ [
                obj
                  [
                    ("role", str "assistant");
                    ("content", Message.Array [ text_block text ]);
                  ];
              ]
      | Assistant_tool_call { id; name } ->
          release_held ();
          out :=
            !out
            @ [
                obj
                  [
                    ("role", str "assistant");
                    ( "content",
                      Message.Array
                        [
                          obj
                            [
                              ("type", str "tool_use");
                              ("id", str id);
                              ("name", str name);
                              ("input", obj []);
                            ];
                        ] );
                  ];
              ]
      | Tool_result { id; result; _ } ->
          let content =
            match result with
            | Message.String s -> s
            | other -> json_to_string other
          in
          let block =
            obj
              [
                ("type", str "tool_result");
                ("tool_use_id", str id);
                ("content", str content);
              ]
          in
          (match List.rev !out with
          | Message.Object fields :: rest
            when List.assoc_opt "role" fields = Some (str "user")
                 && (match List.assoc_opt "content" fields with
                    | Some (Message.Array blocks) ->
                        List.for_all
                          (function
                            | Message.Object b ->
                                List.assoc_opt "type" b
                                = Some (str "tool_result")
                            | _ -> false)
                          blocks
                    | _ -> false) ->
              let blocks =
                match List.assoc_opt "content" fields with
                | Some (Message.Array blocks) -> blocks @ [ block ]
                | _ -> [ block ]
              in
              out :=
                List.rev rest
                @ [
                    obj
                      [
                        ("role", str "user");
                        ("content", Message.Array blocks);
                      ];
                  ]
          | _ ->
              out :=
                !out
                @ [
                    obj
                      [
                        ("role", str "user");
                        ("content", Message.Array [ block ]);
                      ];
                  ]))
    resolved.messages;
  release_held ();
  let output_config =
    match (frozen, resolved.format) with
    | None, None -> None
    | _ ->
        Some
          (obj
             ((match frozen with
               | Some effort -> [ ("effort", str effort) ]
               | None -> [])
             @
             match resolved.format with
             | Some format -> [ ("format", format) ]
             | None -> []))
  in
  (Message.Array !out, output_config)

(* requiredBetaHeaders: always interleaved thinking; the
   mid-conversation output config beta only when markers are sent. *)
let anthropic_betas messages_json existing =
  let betas = ref [ "interleaved-thinking-2025-05-14" ] in
  (match messages_json with
  | Message.Array messages ->
      if
        List.exists
          (function
            | Message.Object fields ->
                List.assoc_opt "role" fields = Some (str "system")
                && List.mem_assoc "output_config" fields
            | _ -> false)
          messages
      then betas := !betas @ [ "mid-conversation-output-config-2026-07-01" ]
  | _ -> ());
  let existing =
    match existing with
    | None -> []
    | Some header ->
        String.split_on_char ',' header
        |> List.map String.trim
        |> List.filter (fun s -> s <> "")
  in
  let seen = ref [] in
  List.filter
    (fun beta ->
      if List.mem beta !seen then false
      else (
        seen := beta :: !seen;
        true))
    (existing @ !betas)

(* ---- Responses lowering (marker-relevant slice) ---- *)

let responses_default_effort = "medium"

(* Returns (input json, reasoning json option). Consecutive updates
   coalesce so the newest wins. *)
let compile_responses request =
  let request = apply_effort_updates request in
  let messages = normalize_tool_history request.messages in
  let request = { request with messages } in
  let resolved, frozen =
    resolve_effort_updates request request.native_effort
  in
  let input = ref [] in
  List.iter
    (fun message ->
      match message with
      | Effort { effort; _ } ->
          (match List.rev !input with
          | Message.Object fields :: rest
            when List.assoc_opt "type" fields
                 = Some (str "configuration_update") ->
              input := List.rev rest
          | _ -> ());
          input :=
            !input
            @ [
                obj
                  [
                    ("type", str "configuration_update");
                    ( "reasoning",
                      obj
                        [
                          ( "effort",
                            str
                              (Option.value effort
                                 ~default:responses_default_effort) );
                        ] );
                  ];
              ]
      | User text ->
          input :=
            !input
            @ [
                obj
                  [
                    ("type", str "message");
                    ("role", str "user");
                    ( "content",
                      Message.Array
                        [
                          obj
                            [
                              ("type", str "input_text");
                              ("text", str text);
                            ];
                        ] );
                  ];
              ]
      | Assistant text ->
          input :=
            !input
            @ [
                obj
                  [
                    ("type", str "message");
                    ("role", str "assistant");
                    ( "content",
                      Message.Array
                        [
                          obj
                            [
                              ("type", str "output_text");
                              ("text", str text);
                            ];
                        ] );
                  ];
              ]
      | System text ->
          input :=
            !input
            @ [
                obj
                  [
                    ("type", str "message");
                    ("role", str "developer");
                    ("content", str text);
                  ];
              ]
      | Assistant_tool_call { id; name } ->
          input :=
            !input
            @ [
                obj
                  [
                    ("type", str "function_call");
                    ("call_id", str id);
                    ("name", str name);
                    ("arguments", str "{}");
                  ];
              ]
      | Tool_result { id; result; _ } ->
          input :=
            !input
            @ [
                obj
                  [
                    ("type", str "function_call_output");
                    ("call_id", str id);
                    ( "output",
                      str
                        (match result with
                        | Message.String s -> s
                        | other -> json_to_string other) );
                  ];
              ])
    resolved.messages;
  let reasoning =
    match (frozen, resolved.reasoning_mode) with
    | None, None -> None
    | _ ->
        Some
          (obj
             ((match frozen with
               | Some effort -> [ ("effort", str effort) ]
               | None -> [])
             @
             match resolved.reasoning_mode with
             | Some mode -> [ ("mode", str mode) ]
             | None -> []))
  in
  (Message.Array !input, reasoning)

(* Compaction bodies: the trigger checkpoint keeps configuration
   updates and appends compaction_trigger; the endpoint body drops
   markers (responses-compaction.ts stripEffortUpdates). *)
let compact_trigger_input request =
  let input, reasoning = compile_responses request in
  match input with
  | Message.Array items ->
      ( Message.Array (items @ [ obj [ ("type", str "compaction_trigger") ] ]),
        reasoning )
  | _ -> (input, reasoning)

let compact_endpoint_input request =
  compile_responses (strip_effort_updates request)

(* Wrapped APIs built on the Anthropic Messages / Open Responses
   formats inherit effort update support as opt-in. *)
let wrapped_apis =
  [
    ("alibaba", "messages");
    ("alibaba", "responses");
    ("meta", "messages");
    ("meta", "responses");
    ("openrouter", "responses");
    ("xai", "responses");
    ("zai-coding-plan", "messages");
    ("zai-coding-plan", "responses");
  ]

let wrapped_protocol api_name =
  if api_name = "messages" then Wrapped_messages else Open_responses

end

module Ai_core = struct
(* Pure core decisions from opencode packages/ai (read as text only):
   src/cost.ts, src/protocols/utils/partial-json.ts,
   src/utils/sanitize.ts, src/tool-history.ts, src/route/endpoint.ts,
   src/schema/{events,tools}.ts and ResponseFold in src/schema.
   Provider protocol lowering lives in provider_*.ml; this module is
   the provider-neutral layer those adapters share. *)

(* --- Usage token helpers (schema/events.ts, protocols/shared.ts) --- *)

let subtract_tokens total part =
  match total with
  | None -> None
  | Some total -> Some (max 0. (total -. Option.value part ~default:0.))

let sum_tokens values =
  match List.filter_map Fun.id values with
  | [] -> None
  | present -> Some (List.fold_left ( +. ) 0. present)

let visible_output_tokens (usage : Turn.usage) =
  max 0.
    (Option.value usage.outputTokens ~default:0.
    -. Option.value usage.reasoningTokens ~default:0.)

(* --- ToolResultValue (schema/tools.ts, utils/tool-result.ts) --- *)

let tool_result_value ?result_type value =
  let kind =
    match result_type with
    | Some kind -> kind
    | None -> ( match value with Json.String _ -> "text" | _ -> "json")
  in
  Json.Object [ ("type", Json.String kind); ("value", value) ]

let is_tool_result_value = function
  | Json.Object fields -> (
      match (List.assoc_opt "type" fields, List.assoc_opt "value" fields) with
      | Some (Json.String "json"), Some _ -> true
      | Some (Json.String ("text" | "error")), Some (Json.String _) -> true
      | Some (Json.String "content"), Some (Json.Array items) ->
          List.for_all
            (function
              | Json.Object part -> (
                  match List.assoc_opt "type" part with
                  | Some (Json.String "text") ->
                      (match List.assoc_opt "text" part with
                       | Some (Json.String _) -> true
                       | _ -> false)
                  | Some (Json.String "file") ->
                      (match
                         ( List.assoc_opt "uri" part,
                           List.assoc_opt "mime" part )
                       with
                       | Some (Json.String _), Some (Json.String _) -> true
                       | _ -> false)
                  | _ -> false)
              | _ -> false)
            items
      | _ -> false)
  | _ -> false

(* --- sanitizeSurrogates (utils/sanitize.ts) ---
   JS strings are UTF-16; OCaml strings here are UTF-8 bytes, with a
   lone surrogate arriving as its CESU-8 encoding (ED A0..ED BF ..).
   A valid surrogate pair collapses to the astral character, a lone
   surrogate becomes U+FFFD, everything else is byte-identical. *)

let add_utf8 buf cp =
  if cp < 0x80 then Buffer.add_char buf (Char.chr cp)
  else if cp < 0x800 then begin
    Buffer.add_char buf (Char.chr (0xc0 lor (cp lsr 6)));
    Buffer.add_char buf (Char.chr (0x80 lor (cp land 0x3f)))
  end
  else if cp < 0x10000 then begin
    Buffer.add_char buf (Char.chr (0xe0 lor (cp lsr 12)));
    Buffer.add_char buf (Char.chr (0x80 lor ((cp lsr 6) land 0x3f)));
    Buffer.add_char buf (Char.chr (0x80 lor (cp land 0x3f)))
  end
  else begin
    Buffer.add_char buf (Char.chr (0xf0 lor (cp lsr 18)));
    Buffer.add_char buf (Char.chr (0x80 lor ((cp lsr 12) land 0x3f)));
    Buffer.add_char buf (Char.chr (0x80 lor ((cp lsr 6) land 0x3f)));
    Buffer.add_char buf (Char.chr (0x80 lor (cp land 0x3f)))
  end

let sanitize_surrogates s =
  let len = String.length s in
  let buf = Buffer.create len in
  let decode i =
    let b0 = Char.code s.[i] in
    if b0 < 0x80 then Some (b0, 1)
    else if b0 land 0xe0 = 0xc0 && i + 1 < len then
      Some (((b0 land 0x1f) lsl 6) lor (Char.code s.[i + 1] land 0x3f), 2)
    else if b0 land 0xf0 = 0xe0 && i + 2 < len then
      Some
        ( ((b0 land 0x0f) lsl 12)
          lor ((Char.code s.[i + 1] land 0x3f) lsl 6)
          lor (Char.code s.[i + 2] land 0x3f),
          3 )
    else if b0 land 0xf8 = 0xf0 && i + 3 < len then
      Some
        ( ((b0 land 0x07) lsl 18)
          lor ((Char.code s.[i + 1] land 0x3f) lsl 12)
          lor ((Char.code s.[i + 2] land 0x3f) lsl 6)
          lor (Char.code s.[i + 3] land 0x3f),
          4 )
    else None
  in
  let rec go i =
    if i < len then
      match decode i with
      | None ->
          Buffer.add_char buf s.[i];
          go (i + 1)
      | Some (cp, width) ->
          if cp >= 0xd800 && cp <= 0xdbff then
            match if i + width < len then decode (i + width) else None with
            | Some (lo, width2) when lo >= 0xdc00 && lo <= 0xdfff ->
                add_utf8 buf
                  (0x10000 + ((cp - 0xd800) lsl 10) + (lo - 0xdc00));
                go (i + width + width2)
            | _ ->
                add_utf8 buf 0xfffd;
                go (i + width)
          else if cp >= 0xdc00 && cp <= 0xdfff then begin
            add_utf8 buf 0xfffd;
            go (i + width)
          end
          else begin
            Buffer.add_substring buf s i width;
            go (i + width)
          end
  in
  go 0;
  Buffer.contents buf

(* Unchanged nested values are shared, as in sanitize.ts: a clean
   subtree comes back physically identical. *)
let rec sanitize_json json =
  match json with
  | Json.String s ->
      let sanitized = sanitize_surrogates s in
      if sanitized = s then json else Json.String sanitized
  | Json.Array items ->
      let sanitized = List.map sanitize_json items in
      if List.for_all2 ( == ) sanitized items then json
      else Json.Array sanitized
  | Json.Object fields ->
      let sanitized =
        List.map
          (fun (key, value) -> (sanitize_surrogates key, sanitize_json value))
          fields
      in
      if
        List.for_all2
          (fun (k1, v1) (k2, v2) -> k1 = k2 && v1 == v2)
          sanitized fields
      then json
      else Json.Object sanitized
  | scalar -> scalar

(* --- partial JSON (protocols/utils/partial-json.ts) --- *)

module Allow = struct
  let str = 0b000000001
  let num = 0b000000010
  let arr = 0b000000100
  let obj = 0b000001000
  let null = 0b000010000
  let bool = 0b000100000
  let nan = 0b001000000
  let infinity = 0b010000000
  let neg_infinity = 0b100000000
  let inf = infinity lor neg_infinity
  let special = null lor bool lor inf lor nan
  let atom = str lor num lor special
  let collection = arr lor obj
  let all = atom lor collection
end

exception Partial_json of string
exception Malformed_json of string

let repair_json input =
  let buf = Buffer.create (String.length input + 8) in
  let len = String.length input in
  let quoted = ref false in
  let i = ref 0 in
  while !i < len do
    let c = input.[!i] in
    if not !quoted then begin
      Buffer.add_char buf c;
      if c = '"' then quoted := true;
      incr i
    end
    else if c = '"' then begin
      Buffer.add_char buf c;
      quoted := false;
      incr i
    end
    else if c = '\\' then begin
      let next = if !i + 1 < len then Some input.[!i + 1] else None in
      match next with
      | Some 'u'
        when !i + 5 < len
             && (let hex = String.sub input (!i + 2) 4 in
                 String.for_all
                   (fun h ->
                     (h >= '0' && h <= '9')
                     || (h >= 'a' && h <= 'f')
                     || (h >= 'A' && h <= 'F'))
                   hex) ->
          Buffer.add_substring buf input !i 6;
          i := !i + 6
      | Some n when String.contains "\"\\/bfnrtu" n ->
          Buffer.add_char buf '\\';
          Buffer.add_char buf n;
          i := !i + 2
      | _ ->
          Buffer.add_string buf "\\\\";
          incr i
    end
    else begin
      let code = Char.code c in
      if code <= 0x1f then
        Buffer.add_string buf (Printf.sprintf "\\u%04x" code)
      else Buffer.add_char buf c;
      incr i
    end
  done;
  Buffer.contents buf

let parse_partial ?(allow = Allow.all) json_string =
  let input =
    let s = json_string in
    let a = ref 0 and b = ref (String.length s) in
    while !a < !b && String.contains " \t\n\r" s.[!a] do incr a done;
    while !b > !a && String.contains " \t\n\r" s.[!b - 1] do decr b done;
    String.sub s !a (!b - !a)
  in
  if input = "" then raise (Failure (json_string ^ " is empty"));
  let try_complete s =
    Result.to_option (Json.parse s)
  in
  match try_complete input with
  | Some value -> value
  | None -> (
      let repaired = repair_json input in
      let repaired_value =
        if repaired <> input then try_complete repaired else None
      in
      match repaired_value with
      | Some value -> value
      | None ->
          let parse_fallback s =
            let length = String.length s in
            let index = ref 0 in
            let partial msg =
              raise
                (Partial_json
                   (Printf.sprintf "%s at position %d" msg !index))
            in
            let malformed msg =
              raise
                (Malformed_json
                   (Printf.sprintf "%s at position %d" msg !index))
            in
            let skip_blank () =
              while !index < length && String.contains " \n\r\t" s.[!index] do
                incr index
              done
            in
            let starts_with_at prefix =
              let plen = String.length prefix in
              !index + plen <= length
              && String.sub s !index plen = prefix
            in
            let rest_is_prefix_of word =
              let rest = String.sub s !index (length - !index) in
              String.length rest < String.length word
              && String.sub word 0 (String.length rest) = rest
            in
            let rec parse_any () =
              skip_blank ();
              if !index >= length then partial "Unexpected end of input";
              match s.[!index] with
              | '"' -> Json.String (parse_str ())
              | '{' -> parse_obj ()
              | '[' -> parse_arr ()
              | _ ->
                  if starts_with_at "null"
                     || (allow land Allow.null <> 0 && rest_is_prefix_of "null")
                  then begin
                    index := !index + 4;
                    Json.Null
                  end
                  else if starts_with_at "true"
                          || (allow land Allow.bool <> 0
                              && rest_is_prefix_of "true")
                  then begin
                    index := !index + 4;
                    Json.Bool true
                  end
                  else if starts_with_at "false"
                          || (allow land Allow.bool <> 0
                              && rest_is_prefix_of "false")
                  then begin
                    index := !index + 5;
                    Json.Bool false
                  end
                  else if starts_with_at "Infinity"
                          || (allow land Allow.infinity <> 0
                              && rest_is_prefix_of "Infinity")
                  then begin
                    index := !index + 8;
                    Json.Number "Infinity"
                  end
                  else if starts_with_at "-Infinity"
                          || (allow land Allow.neg_infinity <> 0
                              && length - !index > 1
                              && rest_is_prefix_of "-Infinity")
                  then begin
                    index := !index + 9;
                    Json.Number "-Infinity"
                  end
                  else if starts_with_at "NaN"
                          || (allow land Allow.nan <> 0
                              && rest_is_prefix_of "NaN")
                  then begin
                    index := !index + 3;
                    Json.Number "NaN"
                  end
                  else parse_num ()
            and parse_str () =
              let start = !index in
              let escape = ref false in
              incr index;
              while
                !index < length
                && (s.[!index] <> '"'
                   || (!escape && s.[!index - 1] = '\\'))
              do
                escape := if s.[!index] = '\\' then not !escape else false;
                incr index
              done;
              let decode text =
                match try_complete text with
                | Some (Json.String value) -> value
                | _ -> malformed "invalid string"
              in
              if !index < length && s.[!index] = '"' then begin
                let text =
                  String.sub s start
                    (!index + 1 - start - if !escape then 1 else 0)
                in
                incr index;
                decode text
              end
              else if allow land Allow.str <> 0 then
                let upto = !index - if !escape then 1 else 0 in
                try decode (String.sub s start (upto - start) ^ "\"")
                with Malformed_json _ ->
                  let last =
                    match String.rindex_opt s '\\' with
                    | Some i -> i
                    | None -> start
                  in
                  decode (String.sub s start (last - start) ^ "\"")
              else partial "Unterminated string literal"
            and parse_obj () =
              incr index;
              skip_blank ();
              let fields = ref [] in
              let rec loop () =
                if !index < length && s.[!index] = '}' then begin
                  incr index;
                  Json.Object (List.rev !fields)
                end
                else begin
                  skip_blank ();
                  if !index >= length && allow land Allow.obj <> 0 then
                    Json.Object (List.rev !fields)
                  else begin
                    let key = parse_str () in
                    skip_blank ();
                    incr index;
                    let value =
                      try parse_any ()
                      with Partial_json _ | Malformed_json _ as e ->
                        if allow land Allow.obj <> 0 then
                          raise (Partial_json "object-tail")
                        else raise e
                    in
                    fields :=
                      (key, value)
                      :: List.remove_assoc key !fields;
                    skip_blank ();
                    if !index < length && s.[!index] = ',' then incr index;
                    loop ()
                  end
                end
              in
              try loop ()
              with Partial_json _ | Malformed_json _ as e ->
                if allow land Allow.obj <> 0 then
                  Json.Object (List.rev !fields)
                else
                  match e with
                  | Partial_json _ ->
                      partial "Expected '}' at end of object"
                  | _ -> raise e
            and parse_arr () =
              incr index;
              let items = ref [] in
              let rec loop () =
                if !index < length && s.[!index] = ']' then begin
                  incr index;
                  Json.Array (List.rev !items)
                end
                else begin
                  let value = parse_any () in
                  items := value :: !items;
                  skip_blank ();
                  if !index < length && s.[!index] = ',' then incr index;
                  loop ()
                end
              in
              try loop ()
              with Partial_json _ | Malformed_json _ as e ->
                if allow land Allow.arr <> 0 then
                  Json.Array (List.rev !items)
                else
                  match e with
                  | Partial_json _ ->
                      partial "Expected ']' at end of array"
                  | _ -> raise e
            and parse_num () =
              if !index = 0 then begin
                if s = "-" then malformed "Not sure what '-' is";
                match try_complete s with
                | Some value -> value
                | None ->
                    if allow land Allow.num <> 0 then
                      match String.rindex_opt s 'e' with
                      | Some e -> (
                          match try_complete (String.sub s 0 e) with
                          | Some value -> value
                          | None -> malformed "invalid number")
                      | None -> malformed "invalid number"
                    else malformed "invalid number"
              end
              else begin
                let start = !index in
                if s.[!index] = '-' then incr index;
                while
                  !index < length
                  && not (String.contains ",]}" s.[!index])
                do
                  incr index
                done;
                if !index = length && allow land Allow.num = 0 then
                  partial "Unterminated number literal";
                let text = String.sub s start (!index - start) in
                match try_complete text with
                | Some value -> value
                | None ->
                    if text = "-" then partial "Not sure what '-' is";
                    (match String.rindex_opt s 'e' with
                     | Some e when e > start -> (
                         match
                           try_complete (String.sub s start (e - start))
                         with
                         | Some value -> value
                         | None -> malformed "invalid number")
                     | _ -> malformed "invalid number")
              end
            in
            parse_any ()
          in
          try parse_fallback input
          with (Partial_json _ | Malformed_json _) as e ->
            if repaired <> input then parse_fallback repaired else raise e)

(* --- estimateCost (cost.ts) --- *)

type fact = Fact_string of string | Fact_number of float | Fact_bool of bool

type cost_usage = {
  input_tokens : float option;
  output_tokens : float option;
  non_cached_input_tokens : float option;
  cache_read_input_tokens : float option;
  cache_write_input_tokens : float option;
  reasoning_tokens : float option;
  web_searches : float option;
  input_characters : float option;
  (* (modality, side) -> meter object fields *)
  media : (string * string * (string * float) list) list;
}

let empty_cost_usage =
  {
    input_tokens = None;
    output_tokens = None;
    non_cached_input_tokens = None;
    cache_read_input_tokens = None;
    cache_write_input_tokens = None;
    reasoning_tokens = None;
    web_searches = None;
    input_characters = None;
    media = [];
  }

let json_field name = function
  | Json.Object fields -> List.assoc_opt name fields
  | _ -> None

let json_number = function
  | Some (Json.Number raw) -> float_of_string_opt raw
  | _ -> None

let rec merge_json base patch =
  match (base, patch) with
  | Json.Object left, Json.Object right ->
      let keys =
        List.map fst left
        @ List.filter_map
            (fun (key, _) ->
              if List.mem_assoc key left then None else Some key)
            right
      in
      Json.Object
        (List.map
           (fun key ->
             let before = List.assoc_opt key left in
             let after = List.assoc_opt key right in
             let value =
               match (key, before, after) with
               | "when", Some b, _ -> b
               | _, Some b, None -> b
               | _, None, Some a -> a
               | _, Some (Json.Object _ as b), Some (Json.Object _ as a) ->
                   merge_json b a
               | _, _, Some a -> a
               | _ -> Json.Null
             in
             (key, value))
           keys)
  | _, patch -> patch

let rec cost_matches when_json facts =
  let fields = match when_json with Json.Object f -> f | _ -> [] in
  let all = List.assoc_opt "all" fields in
  let any = List.assoc_opt "any" fields in
  let not_ = List.assoc_opt "not" fields in
  let conditions =
    List.filter
      (fun (key, _) -> not (List.mem key [ "all"; "any"; "not" ]))
      fields
  in
  let results = ref [] in
  (match all with
   | Some (Json.Array items) ->
       results := List.map (fun item -> cost_matches item facts) items @ !results
   | _ -> ());
  (match any with
   | Some (Json.Array items) ->
       let mapped = List.map (fun item -> cost_matches item facts) items in
       results :=
         (if List.mem None mapped then None
          else Some (List.mem (Some true) mapped))
         :: !results
   | _ -> ());
  (match not_ with
   | Some item ->
       results :=
         (match cost_matches item facts with
          | None -> None
          | Some value -> Some (not value))
         :: !results
   | None -> ());
  List.iter
    (fun (key, condition) ->
      match List.assoc_opt key facts with
      | None -> results := None :: !results
      | Some fact ->
          let holds =
            let order value =
              match (fact, value) with
              | Fact_number a, Json.Number raw ->
                  Option.map (fun b -> a -. b) (float_of_string_opt raw)
              | Fact_string a, Json.String b -> Some (compare a b |> float_of_int)
              | _ -> None
            in
            let equals = json_field "equals" condition in
            let in_ = json_field "in" condition in
            let fact_json =
              match fact with
              | Fact_string s -> Json.String s
              | Fact_number n -> Json.Number (string_of_float n)
              | Fact_bool b -> Json.Bool b
            in
            match (equals, in_) with
            | Some value, _ -> Json.equal fact_json value
            | _, Some (Json.Array values) ->
                List.exists (Json.equal fact_json) values
            | _ -> (
                let check name pred =
                  match json_field name condition with
                  | Some value -> (
                      match order value with
                      | Some diff -> pred diff
                      | None -> false)
                  | None -> false
                in
                check "gt" (fun d -> d > 0.)
                || check "gte" (fun d -> d >= 0.)
                || check "lt" (fun d -> d < 0.)
                || check "lte" (fun d -> d <= 0.))
          in
          results := Some holds :: !results)
    conditions;
  if List.mem None !results then None
  else Some (List.for_all (fun r -> r = Some true) !results)

let cost_override prices facts =
  match json_field "overrides" prices with
  | Some (Json.Array items) ->
      List.fold_left
        (fun merged item ->
          match json_field "when" item with
          | Some when_json when cost_matches when_json facts = Some true ->
              merge_json merged item
          | _ -> merged)
        prices items
  | _ -> prices

let cost_factor_at factor path =
  let rec go node = function
    | [] -> node
    | key :: rest -> (
        match node with
        | Some (Json.Number _) -> node
        | Some (Json.Object fields) -> go (List.assoc_opt key fields) rest
        | _ -> None)
  in
  match go (Some factor) path with
  | None -> 1.
  | Some (Json.Number raw) -> Option.value (float_of_string_opt raw) ~default:1.
  | Some (Json.Object ((_, Json.Number raw) :: _)) ->
      Option.value (float_of_string_opt raw) ~default:1.
  | Some _ -> 1.

let estimate_cost cost usage facts =
  let multipliers =
    match json_field "multipliers" cost with
    | Some (Json.Array rules) ->
        List.filter
          (fun rule ->
            match json_field "when" rule with
            | Some when_json -> cost_matches when_json facts = Some true
            | None -> false)
          rules
    | _ -> []
  in
  let factor path =
    List.fold_left
      (fun product rule ->
        product
        *. cost_factor_at
             (Option.value (json_field "factor" rule) ~default:Json.Null)
             path)
      1. multipliers
  in
  let quantity_of modality side unit =
    if modality = "text" then
      if unit = "character" && side = "input" then
        Option.value usage.input_characters ~default:0.
      else 0.
    else
      let meter =
        List.find_map
          (fun (m, s, fields) ->
            if m = modality && s = side then Some fields else None)
          usage.media
      in
      let field name =
        Option.bind meter (fun fields -> List.assoc_opt name fields)
        |> Option.value ~default:0.
      in
      match unit with
      | "token" -> field "tokens"
      | "image" -> field "images"
      | "megapixel" -> field "megapixels"
      | "second" -> field "seconds"
      | "minute" -> field "seconds" /. 60.
      | _ -> 0.
  in
  let price modality side priced_elsewhere =
    let source =
      Option.bind (json_field modality cost) (json_field side)
    in
    match source with
    | None -> (side, "token", 0., 0.)
    | Some source ->
        let unit =
          match json_field "unit" source with
          | Some (Json.String unit) -> unit
          | _ -> "token"
        in
        let prices = cost_override source facts in
        let per_unit =
          if unit = "token" || unit = "character" then 1_000_000. else 1.
        in
        let at amount value path =
          amount *. Option.value value ~default:0.
          *. factor (modality :: side :: path)
          /. per_unit
        in
        let base_price = json_number (json_field "price" prices) in
        if modality <> "text" || unit <> "token" then
          let quantity = quantity_of modality side unit in
          (side, unit, quantity, at quantity base_price [ "price" ])
        else if side = "output" then
          let reasoning = Option.value usage.reasoning_tokens ~default:0. in
          let visible =
            max 0.
              (Option.value usage.output_tokens ~default:0. -. reasoning
              -. priced_elsewhere)
          in
          let reasoning_price =
            json_number (json_field "reasoning" prices)
          in
          let usd =
            at visible base_price [ "price" ]
            +. at reasoning
                 (match reasoning_price with
                  | Some _ -> reasoning_price
                  | None -> base_price)
                 (if reasoning_price = None then [ "price" ]
                  else [ "reasoning" ])
          in
          (side, unit, visible +. reasoning, usd)
        else
          let cache = json_field "cache" prices in
          let cache_field name =
            Option.bind cache (json_field name)
          in
          let explicit_field name =
            Option.bind (cache_field "explicit") (json_field name)
          in
          let read = Option.value usage.cache_read_input_tokens ~default:0. in
          let write =
            Option.value usage.cache_write_input_tokens ~default:0.
          in
          let fresh =
            max 0.
              ((match usage.non_cached_input_tokens with
                | Some value -> value
                | None ->
                    Option.value usage.input_tokens ~default:0. -. read
                    -. write)
              -. priced_elsewhere)
          in
          let write_price_json =
            match cache_field "write" with
            | Some _ as value -> value
            | None -> explicit_field "write"
          in
          let ttl =
            match List.assoc_opt "cacheTTL" facts with
            | Some (Fact_string ttl) -> Some ttl
            | _ -> None
          in
          let matched_ttl =
            match (write_price_json, ttl) with
            | Some (Json.Object fields), Some ttl ->
                List.mem_assoc ttl fields
            | _ -> false
          in
          let write_price =
            match write_price_json with
            | Some (Json.Object fields) ->
                if matched_ttl then
                  json_number (List.assoc_opt (Option.get ttl) fields)
                else
                  (match fields with
                   | (_, first) :: _ -> json_number (Some first)
                   | [] -> None)
            | Some _ as value -> (
                match json_number value with
                | Some _ as number -> number
                | None -> base_price)
            | None -> base_price
          in
          let read_price =
            match json_number (cache_field "read") with
            | Some _ as value -> value
            | None -> (
                match json_number (explicit_field "read") with
                | Some _ as value -> value
                | None -> base_price)
          in
          let usd =
            at fresh base_price [ "price" ]
            +. at read read_price [ "cache"; "read" ]
            +. at write write_price
                 (if matched_ttl then [ "cache"; "write"; Option.get ttl ]
                  else [ "cache"; "write" ])
          in
          (side, unit, fresh +. read +. write, usd)
  in
  let media =
    List.concat_map
      (fun modality ->
        List.map (fun side -> price modality side 0.) [ "input"; "output" ])
      [ "image"; "audio"; "video" ]
  in
  let tokens side =
    List.fold_left
      (fun sum (item_side, unit, quantity, _) ->
        if item_side = side && unit = "token" then sum +. quantity else sum)
      0. media
  in
  let text =
    List.map (fun side -> price "text" side (tokens side)) [ "input"; "output" ]
  in
  let search_price =
    match json_field "webSearch" cost with
    | Some search ->
        json_number (json_field "price" (cost_override search facts))
    | None -> None
  in
  List.fold_left (fun sum (_, _, _, usd) -> sum +. usd) 0. (text @ media)
  +. (Option.value usage.web_searches ~default:0.
      *. Option.value search_price ~default:0.
      *. factor [ "webSearch"; "price" ]
      /. 1000.)

let cost_facts ~usage ~body ~date ~utc_days ~utc_hours ?cache_ttl () =
  let tier =
    match json_field "service_tier" body with
    | Some (Json.String tier) -> Some tier
    | _ -> (
        match json_field "speed" body with
        | Some (Json.String "fast") -> Some "fast"
        | _ -> None)
  in
  let context =
    match usage.Turn.contextTokens with
    | Some _ as value -> value
    | None -> usage.Turn.inputTokens
  in
  List.filter_map Fun.id
    [
      Option.map (fun n -> ("context", Fact_number n)) context;
      Option.map (fun s -> ("serviceTier", Fact_string s)) tier;
      Option.map (fun s -> ("cacheTTL", Fact_string s)) cache_ttl;
      Some ("batch", Fact_bool false);
      Some ("date", Fact_string date);
      Some ("utcDays", Fact_string utc_days);
      Some ("utcHours", Fact_string utc_hours);
    ]

(* --- Endpoint (route/endpoint.ts) --- *)

let trim_base_url value =
  let len = ref (String.length value) in
  while !len > 0 && value.[!len - 1] = '/' do
    decr len
  done;
  String.sub value 0 !len

let encode_uri_component value =
  let buf = Buffer.create (String.length value) in
  String.iter
    (fun c ->
      if
        (c >= 'A' && c <= 'Z')
        || (c >= 'a' && c <= 'z')
        || (c >= '0' && c <= '9')
        || String.contains "-_.!~*'()" c
      then Buffer.add_char buf c
      else Buffer.add_string buf (Printf.sprintf "%%%02X" (Char.code c)))
    value;
  Buffer.contents buf

let valid_url value =
  match String.index_opt value ':' with
  | Some colon when colon > 0 ->
      let scheme = String.sub value 0 colon in
      let rest =
        String.sub value (colon + 1) (String.length value - colon - 1)
      in
      String.for_all
        (fun c ->
          (c >= 'a' && c <= 'z')
          || (c >= 'A' && c <= 'Z')
          || (c >= '0' && c <= '9')
          || String.contains "+-." c)
        scheme
      && String.length rest > 2
      && String.sub rest 0 2 = "//"
      && (let host = String.sub rest 2 (String.length rest - 2) in
          host <> "" && host.[0] <> '/' && not (String.contains host ' '))
  | _ -> false

let apply_query url query =
  if query = [] then url
  else
    let base, existing =
      match String.index_opt url '?' with
      | Some i ->
          ( String.sub url 0 i,
            String.sub url (i + 1) (String.length url - i - 1)
            |> String.split_on_char '&'
            |> List.filter (fun part -> part <> "")
            |> List.map (fun part ->
                   match String.index_opt part '=' with
                   | Some eq ->
                       ( String.sub part 0 eq,
                         String.sub part (eq + 1)
                           (String.length part - eq - 1) )
                   | None -> (part, "")) )
      | None -> (url, [])
    in
    let params = ref existing in
    List.iter
      (fun (key, values) ->
        let encoded_key = encode_uri_component key in
        let first_index =
          let rec find i = function
            | [] -> None
            | (k, _) :: _ when k = encoded_key -> Some i
            | _ :: rest -> find (i + 1) rest
          in
          find 0 !params
        in
        let kept =
          List.filter (fun (k, _) -> k <> encoded_key) !params
        in
        let additions =
          List.map
            (fun value -> (encoded_key, encode_uri_component value))
            values
        in
        params :=
          match first_index with
          | None -> kept @ additions
          | Some index ->
              let rec insert i = function
                | [] -> additions
                | items when i = index -> additions @ items
                | item :: rest -> item :: insert (i + 1) rest
              in
              insert 0 kept)
      query;
    base ^ "?"
    ^ String.concat "&"
        (List.map (fun (k, v) -> k ^ "=" ^ v) !params)

let endpoint_render ?base_url ~path ?(query = []) () =
  let url = trim_base_url (Option.value base_url ~default:"") ^ path in
  if valid_url url then Ok (apply_query url query)
  else Error ("InvalidRequest: Invalid request URL: " ^ url)

(* --- tool history normalization (tool-history.ts) --- *)

type history_tool_result = {
  id : string;
  name : string;
  namespace : string option;
  provider_executed : bool;
  result : Json.t;
}

type history_part =
  | History_text of string
  | History_tool_call of {
      id : string;
      name : string;
      namespace : string option;
      provider_executed : bool;
    }
  | History_tool_result of history_tool_result
  | History_file of Json.t

type history_message = { role : string; content : history_part list }

let normalize_tool_history messages =
  let normalized = ref [] in
  let pending = ref [] in
  let held = ref [] in
  let release_held () =
    if !pending = [] then begin
      normalized := !normalized @ !held;
      held := []
    end
  in
  let append_missing () =
    if !pending <> [] then
      normalized :=
        !normalized
        @ [
            {
              role = "tool";
              content =
                List.map
                  (fun (id, name, namespace) ->
                    History_tool_result
                      {
                        id;
                        name;
                        namespace;
                        provider_executed = false;
                        result =
                          tool_result_value ~result_type:"error"
                            (Json.String "Tool result missing");
                      })
                  !pending;
            };
          ];
    pending := [];
    release_held ()
  in
  let normalize_result part =
    match part with
    | History_tool_result r when not r.provider_executed ->
        let call =
          List.find_opt (fun (id, _, _) -> id = r.id) !pending
        in
        (match call with
         | Some _ ->
             pending :=
               List.filter (fun (id, _, _) -> id <> r.id) !pending
         | None -> ());
        let named =
          match call with
          | Some (_, name, namespace)
            when r.name <> name || r.namespace <> namespace ->
              { r with name; namespace }
          | _ -> r
        in
        let result =
          match named.result with
          | Json.Object fields -> (
              match
                ( List.assoc_opt "type" fields,
                  List.assoc_opt "value" fields )
              with
              | Some (Json.String "text"), Some (Json.String "") ->
                  tool_result_value ~result_type:"text"
                    (Json.String "(no tool output)")
              | Some (Json.String "error"), Some (Json.String "") ->
                  tool_result_value ~result_type:"error"
                    (Json.String "(no tool output)")
              | Some (Json.String "json"), None ->
                  tool_result_value ~result_type:"text"
                    (Json.String "(no tool output)")
              | Some (Json.String "content"), Some (Json.Array items) ->
                  let kept =
                    List.filter
                      (function
                        | Json.Object part ->
                            not
                              (List.assoc_opt "type" part
                               = Some (Json.String "text")
                              && List.assoc_opt "text" part
                                 = Some (Json.String ""))
                        | _ -> true)
                      items
                  in
                  if kept = [] then
                    tool_result_value ~result_type:"text"
                      (Json.String "(no tool output)")
                  else if List.length kept = List.length items then
                    named.result
                  else
                    tool_result_value ~result_type:"content"
                      (Json.Array kept)
              | _ -> named.result)
          | _ -> named.result
        in
        History_tool_result { named with result }
    | part -> part
  in
  List.iter
    (fun message ->
      if message.role = "user" || message.role = "assistant" then
        append_missing ();
      if message.role = "tool" then begin
        let content = List.map normalize_result message.content in
        if content <> [] then
          normalized := !normalized @ [ { message with content } ];
        release_held ()
      end
      else if message.role = "system" && !pending <> [] then
        held := !held @ [ message ]
      else begin
        normalized := !normalized @ [ message ];
        if message.role = "assistant" then
          List.iter
            (function
              | History_tool_call call when not call.provider_executed ->
                  pending :=
                    List.filter (fun (id, _, _) -> id <> call.id) !pending
                    @ [ (call.id, call.name, call.namespace) ]
              | _ -> ())
            message.content
      end)
    messages;
  append_missing ();
  !normalized

(* --- ResponseFold (schema/events.ts) ---
   Distinct from Turn.fold, which is the core session fold and keeps
   streaming tool entries; the ai fold only appends a tool call once
   the completed tool-call event arrives. *)

type fold_tool_call = {
  id : string;
  name : string;
  namespace : string option;
  input : Message.json;
  provider_executed : bool option;
  native : Turn.native;
}

type fold_tool_result = {
  id : string;
  name : string;
  namespace : string option;
  result : Message.json;
  provider_executed : bool option;
  native : Turn.native;
}

type fold_content =
  | Fold_text of { text : string; native : Turn.native }
  | Fold_reasoning of { text : string; native : Turn.native }
  | Fold_tool_call of fold_tool_call
  | Fold_tool_result of fold_tool_result
  | Fold_compaction of {
      provider : string;
      id : string option;
      representation : Turn.compaction_representation;
    }

type fold_slot = {
  kind : [ `Text | `Reasoning ];
  mutable chunks : string list;
  mutable final : string option;
  mutable native : Turn.native;
}

type fold_entry = Fold_slot of fold_slot | Fold_content of fold_content

type fold_state = {
  mutable entries : fold_entry list;
  text_slots : (string, fold_slot) Hashtbl.t;
  reasoning_slots : (string, fold_slot) Hashtbl.t;
  mutable invalid : (string * string * string) list;
  mutable usage : Turn.usage option;
  mutable finish : Turn.finish_details option;
  mutable events : Turn.event list;
}

let fold_empty () =
  {
    entries = [];
    text_slots = Hashtbl.create 4;
    reasoning_slots = Hashtbl.create 4;
    invalid = [];
    usage = None;
    finish = None;
    events = [];
  }

let fold_ensure_slot state kind id native =
  let table =
    match kind with
    | `Text -> state.text_slots
    | `Reasoning -> state.reasoning_slots
  in
  match Hashtbl.find_opt table id with
  | Some slot -> slot
  | None ->
      let slot = { kind; chunks = []; final = Some ""; native } in
      state.entries <- state.entries @ [ Fold_slot slot ];
      Hashtbl.replace table id slot;
      slot

let fold_delta state kind id text native =
  let slot = fold_ensure_slot state kind id native in
  if text <> "" then begin
    (match slot.final with
     | Some existing when existing <> "" ->
         slot.chunks <- existing :: slot.chunks;
         slot.final <- None
     | Some _ -> slot.final <- None
     | None -> ());
    slot.chunks <- text :: slot.chunks
  end;
  if native <> None then slot.native <- native

let fold_end state kind id text native =
  let table =
    match kind with
    | `Text -> state.text_slots
    | `Reasoning -> state.reasoning_slots
  in
  let slot =
    match text with
    | Some _ -> Some (fold_ensure_slot state kind id native)
    | None -> Hashtbl.find_opt table id
  in
  match slot with
  | None -> ()
  | Some slot ->
      (match text with
       | Some final ->
           slot.chunks <- [];
           slot.final <- Some final
       | None -> ());
      if native <> None then slot.native <- native

let fold_slot_text slot =
  match slot.final with
  | Some text -> text
  | None -> String.concat "" (List.rev slot.chunks)

let fold_reduce state event =
  state.events <- event :: state.events;
  (match event with
   | Turn.Text_start { id; native } ->
       ignore (fold_ensure_slot state `Text id native)
   | Turn.Text_delta { id; text; native } ->
       fold_delta state `Text id text native
   | Turn.Text_end { id; text; native } ->
       fold_end state `Text id text native
   | Turn.Reasoning_start { id; native } ->
       ignore (fold_ensure_slot state `Reasoning id native)
   | Turn.Reasoning_delta { id; text; native } ->
       fold_delta state `Reasoning id text native
   | Turn.Reasoning_end { id; text; native } ->
       fold_end state `Reasoning id text native
   | Turn.Tool_input_error { id; name; raw; _ } ->
       state.invalid <- state.invalid @ [ (id, name, raw) ]
   | Turn.Tool_call { id; name; namespace; input; providerExecuted; native } ->
       state.entries <-
         state.entries
         @ [
             Fold_content
               (Fold_tool_call
                  {
                    id;
                    name;
                    namespace;
                    input;
                    provider_executed = providerExecuted;
                    native;
                  });
           ]
   | Turn.Tool_result { id; name; namespace; result; providerExecuted; native; _ }
     ->
       state.entries <-
         state.entries
         @ [
             Fold_content
               (Fold_tool_result
                  {
                    id;
                    name;
                    namespace;
                    result;
                    provider_executed = providerExecuted;
                    native;
                  });
           ]
   | Turn.Step_finish { usage; _ } ->
       if usage <> None then state.usage <- usage
   | Turn.Finish { finish; usage; _ } ->
       if usage <> None then state.usage <- usage;
       state.finish <- Some finish
   | Turn.Compaction { provider; id; representation } ->
       state.entries <-
         state.entries
         @ [ Fold_content (Fold_compaction { provider; id; representation }) ]
   | Turn.Step_start _ | Turn.Tool_input_start _ | Turn.Tool_input_delta _
   | Turn.Tool_input_end _ | Turn.Tool_progress _ | Turn.Raw _ ->
       ());
  state

let fold_content state =
  List.map
    (function
      | Fold_slot slot -> (
          match slot.kind with
          | `Text -> Fold_text { text = fold_slot_text slot; native = slot.native }
          | `Reasoning ->
              Fold_reasoning
                { text = fold_slot_text slot; native = slot.native })
      | Fold_content content -> content)
    state.entries

let fold_text state =
  fold_content state
  |> List.filter_map (function Fold_text t -> Some t.text | _ -> None)
  |> String.concat ""

let fold_reasoning state =
  fold_content state
  |> List.filter_map (function
       | Fold_reasoning r -> Some r.text
       | _ -> None)
  |> String.concat ""

let fold_tool_calls state =
  List.filter_map
    (function Fold_tool_call call -> Some call | _ -> None)
    (fold_content state)

type fold_response = {
  content : fold_content list;
  text : string;
  reasoning : string;
  finish : Turn.finish_details;
  usage : Turn.usage option;
  events : Turn.event list;
}

let fold_complete (state : fold_state) =
  match state.finish with
  | None -> None
  | Some finish ->
      Some
        {
          content = fold_content state;
          text = fold_text state;
          reasoning = fold_reasoning state;
          finish;
          usage = state.usage;
          events = List.rev state.events;
        }

let fold_partial state = fold_text state

(* --- Secret (secret.ts) + Auth (route/auth.ts) ---
   A credential that never prints itself; header composition with
   credential fallback. Env lookup is injected (ConfigProvider in
   the original); headers are (name, value) pairs, names compared
   case-insensitively like effect Headers. *)

module Secret = struct
  type t = string

  let make value = value
  let value secret = secret
  let to_string _ = "<redacted>"
  let to_json _ = Json.String "<redacted>"
  let is_placeholder secret = secret = "<redacted>"
end

module Auth = struct
  type missing = { source : string; message : string }

  type credential = { load : unit -> (Secret.t, missing) result }

  type definition = {
    apply :
      (string * string) list -> ((string * string) list, missing) result;
    with_key : (credential -> definition) option;
  }

  let missing source = { source; message = "Missing auth credential: " ^ source }

  let set_header headers name value =
    let lower = String.lowercase_ascii name in
    List.filter (fun (k, _) -> String.lowercase_ascii k <> lower) headers
    @ [ (lower, value) ]

  let remove_header headers name =
    let lower = String.lowercase_ascii name in
    List.filter (fun (k, _) -> String.lowercase_ascii k <> lower) headers

  let get_header headers name =
    List.assoc_opt (String.lowercase_ascii name)
      (List.map (fun (k, v) -> (String.lowercase_ascii k, v)) headers)

  let rec make_definition apply with_key =
    {
      apply;
      with_key;
    }

  and from_credential source render =
    make_definition
      (fun headers ->
        match source.load () with
        | Error e -> Error e
        | Ok secret ->
            Ok
              (List.fold_left
                 (fun hs (name, value) -> set_header hs name value)
                 headers (render (Secret.value secret))))
      None

  let credential_bearer cred =
    from_credential cred (fun secret -> [ ("authorization", "Bearer " ^ secret) ])

  let credential_header cred name =
    from_credential cred (fun secret -> [ (name, secret) ])

  let credential_or_else cred that =
    {
      load =
        (fun () ->
          match cred.load () with
          | Ok _ as ok -> ok
          | Error _ -> that.load ());
    }

  let secret_result key source =
    if Secret.value key = "" then Error (missing source)
    else if Secret.is_placeholder key then
      Error
        {
          source;
          message =
            "The API key is the \"<redacted>\" placeholder a printed key \
             leaves";
        }
    else Ok key

  let optional ?(source = "optional value") key =
    {
      load =
        (fun () ->
          match key with
          | None -> Error (missing source)
          | Some key -> secret_result key source);
    }

  let config ~env name =
    {
      load =
        (fun () ->
          match env name with
          | Some value when value <> "" -> Ok (Secret.make value)
          | _ -> Error { source = name; message = name ^ " is not set" });
    }

  let none = make_definition (fun headers -> Ok headers) None

  let remove name =
    make_definition (fun headers -> Ok (remove_header headers name)) None

  let custom apply = make_definition apply None

  let with_key definition override =
    make_definition definition.apply (Some override)

  let rec and_then definition that =
    let override =
      match that.with_key with
      | Some right_key ->
          Some (fun cred -> and_then (make_definition definition.apply None) (right_key cred))
      | None -> (
          match definition.with_key with
          | Some override -> Some (fun cred -> and_then (override cred) that)
          | None -> None)
    in
    make_definition
      (fun headers ->
        match definition.apply headers with
        | Error e -> Error e
        | Ok headers -> that.apply headers)
      override

  let or_else definition that =
    make_definition
      (fun headers ->
        match definition.apply headers with
        | Ok _ as ok -> ok
        | Error _ -> that.apply headers)
      (match definition.with_key with
       | Some _ as some -> some
       | None -> that.with_key)

  let bearer_of_credential = credential_bearer
  let bearer key = credential_bearer (optional ~source:"value" (Some key))
  let header name key = credential_header (optional ~source:"value" (Some key)) name

  type api_key = {
    env : string list;
    header : string;
    prefix : string;
    auth_token : bool option;
  }

  let api_key ?header ?prefix ?auth_token env =
    let header = Option.value header ~default:"authorization" in
    {
      env;
      header;
      prefix =
        (match prefix with
         | Some prefix -> prefix
         | None ->
             if String.lowercase_ascii header = "authorization" then "Bearer "
             else "");
      auth_token;
    }

  let api_key_credential ~env key names =
    List.fold_left
      (fun loaded name -> credential_or_else loaded (config ~env name))
      (optional ~source:"apiKey" key)
      names

  let from_api_key format cred =
    from_credential cred (fun secret ->
        [ (format.header, format.prefix ^ secret) ])

  (* key: None = caller gave no key, Some None = apiKey:false,
     Some (Some k) = explicit key. *)
  let from_authentication ~env format key =
    let render cred = from_api_key format cred in
    match key with
    | Some None -> with_key none render
    | Some (Some k) ->
        with_key (render (api_key_credential ~env (Some k) format.env)) render
    | None ->
        with_key (render (api_key_credential ~env None format.env)) render

  (* toAIError: Authentication reason carrying the message. *)
  let to_ai_error (e : missing) = ("Authentication", e.message)
end

(* --- Media (media.ts + utils/media-type.ts) --- *)

module Media = struct
  type source =
    | Bytes of { data : string; media_type : string }
    | Base64 of { data : string; media_type : string }
    | Url of { url : string; media_type : string option; expires_at : float option }
    | Ref of { provider : string; id : string; media_type : string option }

  type asset = { source : source; media_type : string }

  exception Invalid of string

  let invalid message = raise (Invalid message)

  let starts_with bytes prefix =
    let n = String.length prefix in
    String.length bytes >= n && String.sub bytes 0 n = prefix

  let ascii bytes start len =
    if String.length bytes >= start + len then Some (String.sub bytes start len)
    else None

  (* ai/src/utils/media-type.ts, shared with core Mime. *)
  let detect_media_type bytes = Mime.detect_media_type bytes

  let file_media_type bytes path = Mime.file_media_type bytes path

  let media_type_extension media_type = Mime.media_type_extension media_type

  let kind_of media_type =
    let lower = String.lowercase_ascii media_type in
    let has prefix = starts_with lower prefix in
    if has "image/" then "image"
    else if has "video/" then "video"
    else if has "audio/" then "audio"
    else if lower = "application/pdf" || has "text/" then "document"
    else "other"

  let octet_stream = "application/octet-stream"

  let of_source source =
    let declared =
      match source with
      | Bytes r -> Some r.media_type
      | Base64 r -> Some r.media_type
      | Url r -> r.media_type
      | Ref r -> r.media_type
    in
    let media_type =
      match declared with
      | Some t -> t
      | None -> (
          match source with
          | Bytes r ->
              Option.value (detect_media_type r.data) ~default:octet_stream
          | _ -> octet_stream)
    in
    { source; media_type }

  let bytes ?media_type data =
    of_source
      (Bytes
         {
           data;
           media_type =
             (match media_type with
              | Some t -> t
              | None ->
                  Option.value (detect_media_type data) ~default:octet_stream);
         })

  let base64 data media_type = of_source (Base64 { data; media_type })

  let url ?media_type ?expires_at value =
    of_source (Url { url = value; media_type; expires_at })

  let ref_ ?media_type provider id =
    of_source (Ref { provider; id; media_type })

  (* data:<mime>(;params)*;base64,<data>, scheme case-insensitive *)
  let parse_data_url value =
    let n = String.length value in
    if n < 5 || String.lowercase_ascii (String.sub value 0 5) <> "data:" then
      None
    else
      match String.index_opt value ',' with
      | None -> None
      | Some comma ->
          let header = String.sub value 5 (comma - 5) in
          let parts = String.split_on_char ';' header in
          (match parts with
           | mime :: params
             when mime <> ""
                  && List.exists
                       (fun p -> String.lowercase_ascii p = "base64")
                       params
                  && List.for_all (fun p -> p <> "") (mime :: params) ->
               Some
                 (base64
                    (String.sub value (comma + 1) (n - comma - 1))
                    mime)
           | _ -> None)

  let from_data_url value =
    match parse_data_url value with
    | Some asset -> asset
    | None -> invalid "Media data URLs must contain a MIME type and base64 data"

  let from_tool_file ~uri ~mime =
    match parse_data_url uri with
    | Some asset -> (
        match asset.source with
        | Base64 r -> base64 r.data mime
        | _ -> asset)
    | None ->
        let contains_scheme =
          let rec go i =
            i + 3 <= String.length uri
            && (String.sub uri i 3 = "://" || go (i + 1))
          in
          go 0
        in
        if contains_scheme then url ~media_type:mime uri else base64 uri mime

  let is_base64 value =
    let n = String.length value in
    let rec go i padding =
      if i >= n then true
      else
        let c = value.[i] in
        if c = '=' then padding < 2 && go (i + 1) (padding + 1)
        else if padding > 0 then
          (* only whitespace may follow padding *)
          (c = ' ' || c = '\t' || c = '\n' || c = '\r') && go (i + 1) padding
        else if
          (c >= 'A' && c <= 'Z')
          || (c >= 'a' && c <= 'z')
          || (c >= '0' && c <= '9')
          || c = '+' || c = '/' || c = '-' || c = '_'
          || c = ' ' || c = '\t' || c = '\n' || c = '\r'
        then go (i + 1) padding
        else false
    in
    go 0 0

  let base64_decode_head value =
    (* decode at most the first 64 chars, like sniffBase64 *)
    let head = String.sub value 0 (min 64 (String.length value)) in
    let value_of c =
      if c >= 'A' && c <= 'Z' then Char.code c - Char.code 'A'
      else if c >= 'a' && c <= 'z' then Char.code c - Char.code 'a' + 26
      else if c >= '0' && c <= '9' then Char.code c - Char.code '0' + 52
      else if c = '+' || c = '-' then 62
      else if c = '/' || c = '_' then 63
      else -1
    in
    let chars =
      List.filter_map
        (fun c ->
          if c = '=' || c = ' ' || c = '\t' || c = '\n' || c = '\r' then None
          else
            let v = value_of c in
            if v < 0 then None else Some v)
        (List.init (String.length head) (String.get head))
    in
    let buf = Buffer.create 48 in
    let rec go = function
      | a :: b :: c :: d :: rest ->
          let n = (a lsl 18) lor (b lsl 12) lor (c lsl 6) lor d in
          Buffer.add_char buf (Char.chr ((n lsr 16) land 0xff));
          Buffer.add_char buf (Char.chr ((n lsr 8) land 0xff));
          Buffer.add_char buf (Char.chr (n land 0xff));
          go rest
      | [ a; b; c ] ->
          let n = (a lsl 18) lor (b lsl 12) lor (c lsl 6) in
          Buffer.add_char buf (Char.chr ((n lsr 16) land 0xff));
          Buffer.add_char buf (Char.chr ((n lsr 8) land 0xff))
      | [ a; b ] ->
          let n = (a lsl 18) lor (b lsl 12) in
          Buffer.add_char buf (Char.chr ((n lsr 16) land 0xff))
      | _ -> ()
    in
    go chars;
    Buffer.contents buf

  let require_media_type detected =
    match detected with
    | Some t -> t
    | None ->
        invalid "Media data needs a mediaType because its type cannot be detected"

  type input = Asset of asset | Bytes_input of string | Url_input of string | String_input of string

  let make ?media_type input =
    match input with
    | Asset asset -> asset
    | Bytes_input data ->
        bytes
          ~media_type:
            (match media_type with
             | Some t -> t
             | None -> require_media_type (detect_media_type data))
          data
    | Url_input value -> (
        if String.length value >= 5
           && String.lowercase_ascii (String.sub value 0 5) = "data:"
        then
          match parse_data_url value with
          | Some asset -> (
              match (asset.source, media_type) with
              | Base64 r, Some t -> base64 r.data t
              | _ -> asset)
          | None ->
              invalid "Media data URLs must contain a MIME type and base64 data"
        else url ?media_type value)
    | String_input value ->
        if String.length value >= 5
           && String.lowercase_ascii (String.sub value 0 5) = "data:"
        then
          match parse_data_url value with
          | Some asset -> (
              match (asset.source, media_type) with
              | Base64 r, Some t -> base64 r.data t
              | _ -> asset)
          | None ->
              invalid "Media data URLs must contain a MIME type and base64 data"
        else if
          let lower = String.lowercase_ascii value in
          starts_with lower "http://" || starts_with lower "https://"
        then url ?media_type value
        else if not (is_base64 value) then
          invalid
            "Media strings must be base64, a data URL or an http(s) URL; \
             read files with ai.file"
        else
          base64 value
            (match media_type with
             | Some t -> t
             | None ->
                 require_media_type
                   (detect_media_type (base64_decode_head value)))

  let is_image_asset asset =
    kind_of asset.media_type = "image"
    ||
    match asset.source with
    | Url r -> r.media_type = None
    | Ref r -> r.media_type = None
    | _ -> false

  let image ?media_type input =
    let asset = make ?media_type input in
    if not (is_image_asset asset) then
      invalid (Printf.sprintf "expected an image, got %s" asset.media_type);
    asset

  let base64_encode data =
    let alphabet =
      "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    in
    let n = String.length data in
    let buf = Buffer.create ((n + 2) / 3 * 4) in
    let rec go i =
      if i < n then begin
        let a = Char.code data.[i] in
        let b = if i + 1 < n then Char.code data.[i + 1] else 0 in
        let c = if i + 2 < n then Char.code data.[i + 2] else 0 in
        Buffer.add_char buf alphabet.[a lsr 2];
        Buffer.add_char buf alphabet.[((a land 3) lsl 4) lor (b lsr 4)];
        Buffer.add_char buf
          (if i + 1 < n then alphabet.[((b land 15) lsl 2) lor (c lsr 6)]
           else '=');
        Buffer.add_char buf (if i + 2 < n then alphabet.[c land 63] else '=');
        go (i + 3)
      end
    in
    go 0;
    Buffer.contents buf

  let inline asset =
    match asset.source with
    | Bytes r ->
        let media_type = String.lowercase_ascii asset.media_type in
        let encoded = base64_encode r.data in
        Some
          ( media_type,
            encoded,
            Printf.sprintf "data:%s;base64,%s" media_type encoded )
    | Base64 r ->
        let media_type = String.lowercase_ascii asset.media_type in
        Some
          ( media_type,
            r.data,
            Printf.sprintf "data:%s;base64,%s" media_type r.data )
    | Url _ | Ref _ -> None

  (* media.test.ts: source round-trip through Media.from(asset.source)
     and AssetSchema encoding. Transient url download headers never
     enter the JSON form. *)
  let source_to_json = function
    | Bytes r ->
        Json.Object
          [
            ("type", Json.String "bytes");
            ("data", Json.String (base64_encode r.data));
            ("mediaType", Json.String r.media_type);
          ]
    | Base64 r ->
        Json.Object
          [
            ("type", Json.String "base64");
            ("data", Json.String r.data);
            ("mediaType", Json.String r.media_type);
          ]
    | Url r ->
        Json.Object
          ([
             ("type", Json.String "url");
             ("url", Json.String r.url);
           ]
          @ (match r.media_type with
             | Some t -> [ ("mediaType", Json.String t) ]
             | None -> [])
          @
          match r.expires_at with
          | Some e -> [ ("expiresAt", Json.Number (Printf.sprintf "%g" e)) ]
          | None -> [])
    | Ref r ->
        Json.Object
          ([
             ("type", Json.String "ref");
             ("provider", Json.String r.provider);
             ("id", Json.String r.id);
           ]
          @
          match r.media_type with
          | Some t -> [ ("mediaType", Json.String t) ]
          | None -> [])

  let source_of_json json =
    let str k =
      match Json.find k json with Some (Json.String s) -> Some s | _ -> None
    in
    match str "type" with
    | Some "base64" -> (
        match (str "data", str "mediaType") with
        | Some data, Some media_type -> Some (Base64 { data; media_type })
        | _ -> None)
    | Some "bytes" -> (
        match (str "data", str "mediaType") with
        | Some data, Some media_type ->
            Some (Bytes { data = Mime.base64_decode data; media_type })
        | _ -> None)
    | Some "url" -> (
        match str "url" with
        | Some url ->
            Some
              (Url
                 {
                   url = String.trim url;
                   media_type = str "mediaType";
                   expires_at =
                     Option.bind (Json.find "expiresAt" json) Json.as_float;
                 })
        | None -> None)
    | Some "ref" -> (
        match (str "provider", str "id") with
        | Some provider, Some id ->
            Some (Ref { provider; id; media_type = str "mediaType" })
        | _ -> None)
    | _ -> None

  let asset_to_json ?info asset =
    Json.Object
      ([ ("source", source_to_json asset.source) ]
      @ match info with Some info -> [ ("info", info) ] | None -> [])

  let kind asset = kind_of asset.media_type

  let expires_at asset =
    match asset.source with Url r -> r.expires_at | _ -> None

  (* Local file references are request errors (construction and
     decoding still succeed); read files with ai.file(path). *)
  let local_file_rejection asset =
    let is_file_uri value =
      let lower = String.lowercase_ascii (String.trim value) in
      starts_with lower "file:"
    in
    match asset.source with
    | Url r when is_file_uri r.url ->
        Some "local files cannot be sent by reference; read them with ai.file(path)"
    | Ref r when is_file_uri r.id ->
        Some "local files cannot be sent by reference; read them with ai.file(path)"
    | _ -> None
end

(* Canonical message content parts routed by this replica
   (schema/messages.ts TextPart / MediaPart). *)
module Content_part = struct
  type t =
    | Text of string
    | Media of {
        asset : Media.asset;
        filename : string option;
        (* MediaPart.native: per-provider metadata records
           (schema/messages.ts), e.g. {openai:{detail:"low"}}. *)
        native : Message.json option;
      }
end

(* --- Cache policy (cache-policy.ts) ---
   Pure placement over a provider-neutral request shape: tools
   (with namespaces), system parts, messages of typed parts.
   Manual hints are preserved and count against the breakpoint
   budget (cap 4 unless the model declares otherwise). *)

module Cache_policy = struct
  type hint = { ttl : string option }

  type messages_strategy =
    | Latest_user_message
    | Latest_assistant
    | Tail of int

  type policy =
    | Auto
    | None_policy
    | Object of {
        tools : bool option;
        system : bool option;
        messages : messages_strategy option option;
        ttl : string option;
      }

  type explicit =
    | No_explicit
    | Explicit_all
    | Explicit_targets of {
        targets : string list;
        max_breakpoints : int option;
      }

  type part = { kind : string; cache : hint option }
  type message = { role : string; content : part list; marker : bool }

  type tool_entry =
    | Tool of { name : string; cache : hint option }
    | Namespace of { name : string; tools : tool_entry list }

  type request = {
    tools : tool_entry list;
    system : part list;
    messages : message list;
    cache : policy option;
    explicit : explicit;
  }

  let qwen = Explicit_targets { targets = [ "system"; "messages" ]; max_breakpoints = None }

  let gateway_cache model_id =
    let id =
      if String.length model_id > 0 && model_id.[0] = '~' then
        String.sub model_id 1 (String.length model_id - 1)
      else model_id
    in
    let has prefix =
      String.length id >= String.length prefix
      && String.sub id 0 (String.length prefix) = prefix
    in
    if has "anthropic/" then Explicit_all
    else if has "qwen/" || has "alibaba/qwen" then qwen
    else No_explicit

  let request_ttl (request : request) =
    match request.cache with
    | Some (Object o) -> o.ttl
    | _ -> None

  type resolved = {
    r_tools : bool;
    r_system : bool;
    r_messages : messages_strategy option;
  }

  let auto = { r_tools = true; r_system = true; r_messages = Some (Tail 1) }
  let none_resolved = { r_tools = false; r_system = false; r_messages = None }

  let resolve policy =
    match policy with
    | Some None_policy -> none_resolved
    | Some (Object o) ->
        {
          r_tools = Option.value o.tools ~default:auto.r_tools;
          r_system = Option.value o.system ~default:auto.r_system;
          r_messages =
            (match o.messages with
             | Some m -> m
             | None -> auto.r_messages);
        }
    | Some Auto | None -> auto

  let select_policy explicit policy =
    match explicit with
    | No_explicit -> none_resolved
    | Explicit_all -> resolve policy
    | Explicit_targets { targets; _ } ->
        let placed = resolve policy in
        {
          r_tools = List.mem "tools" targets && placed.r_tools;
          r_system = List.mem "system" targets && placed.r_system;
          r_messages =
            (if List.mem "messages" targets then placed.r_messages else None);
        }

  let places_markers (request : request) =
    let policy = select_policy request.explicit request.cache in
    policy.r_tools || policy.r_system || policy.r_messages <> None

  let is_cacheable part = part.kind <> "compaction" && part.kind <> "effort"

  let rec count_tool_hints tools =
    List.fold_left
      (fun count -> function
        | Tool t -> count + if t.cache = None then 0 else 1
        | Namespace ns -> count + count_tool_hints ns.tools)
      0 tools

  let count_hints (request : request) =
    count_tool_hints request.tools
    + List.fold_left
        (fun c (p : part) -> c + if p.cache = None then 0 else 1)
        0 request.system
    + List.fold_left
        (fun c m ->
          c
          + List.fold_left
              (fun c (p : part) ->
                c + if is_cacheable p && p.cache <> None then 1 else 0)
              0 m.content)
        0 request.messages

  let rec mark_last_tool tools hint budget =
    match List.rev tools with
    | [] -> tools
    | Namespace ns :: rest ->
        let nested = mark_last_tool ns.tools hint budget in
        if nested = ns.tools then tools
        else List.rev (Namespace { ns with tools = nested } :: rest)
    | Tool t :: rest ->
        if t.cache <> None || !budget = 0 then tools
        else begin
          budget := !budget - 1;
          List.rev (Tool { t with cache = Some hint } :: rest)
        end

  let mark_system (system : part list) hint budget =
    let n = List.length system in
    List.mapi
      (fun i (part : part) ->
        if (i <> 0 && i <> n - 1) || part.cache <> None || !budget = 0 then part
        else begin
          budget := !budget - 1;
          { part with cache = Some hint }
        end)
      system

  let mark_message_at (messages : message list) index hint budget =
    if index < 0 || index >= List.length messages then messages
    else
      let target = List.nth messages index in
      if target.content = [] then messages
      else
        let last_index_where pred =
          List.fold_left
            (fun acc (i, p) -> if pred p then i else acc)
            (-1)
            (List.mapi (fun i p -> (i, p)) target.content)
        in
        let last_text = last_index_where (fun p -> p.kind = "text") in
        let mark_at =
          if last_text >= 0 then last_text else last_index_where is_cacheable
        in
        if mark_at < 0 then messages
        else
          let existing = List.nth target.content mark_at in
          if
            (not (is_cacheable existing)) || existing.cache <> None
            || !budget = 0
          then messages
          else begin
            budget := !budget - 1;
            List.mapi
              (fun i (m : message) ->
                if i <> index then m
                else
                  {
                    m with
                    content =
                      List.mapi
                        (fun j (p : part) ->
                          if j = mark_at then { p with cache = Some hint }
                          else p)
                        m.content;
                  })
              messages
          end

  let last_index_of_role (messages : message list) role =
    List.fold_left
      (fun acc (i, m) -> if m.role = role then i else acc)
      (-1)
      (List.mapi (fun i m -> (i, m)) messages)

  let mark_messages (messages : message list) strategy hint budget =
    if messages = [] then messages
    else
      match strategy with
      | Latest_user_message ->
          mark_message_at messages (last_index_of_role messages "user") hint
            budget
      | Latest_assistant ->
          mark_message_at messages
            (last_index_of_role messages "assistant")
            hint budget
      | Tail tail ->
          let n = List.length messages in
          let start = ref n and remaining = ref tail in
          while !remaining > 0 && !start > 0 do
            start := !start - 1;
            if not (List.nth messages !start).marker then
              remaining := !remaining - 1
          done;
          List.fold_left
            (fun msgs (i, m) ->
              if i >= !start && not m.marker then
                mark_message_at msgs i hint budget
              else msgs)
            messages
            (List.mapi (fun i m -> (i, m)) messages)

  let apply (request : request) =
    let policy = select_policy request.explicit request.cache in
    if (not policy.r_tools) && (not policy.r_system)
       && policy.r_messages = None
    then request
    else
      let hint = { ttl = request_ttl request } in
      let cap =
        match request.explicit with
        | Explicit_targets { max_breakpoints = Some cap; _ } -> cap
        | _ -> 4
      in
      let budget = ref (max 0 (cap - count_hints request)) in
      let tools =
        if policy.r_tools then mark_last_tool request.tools hint budget
        else request.tools
      in
      let system =
        if policy.r_system then mark_system request.system hint budget
        else request.system
      in
      let messages =
        match policy.r_messages with
        | Some strategy -> mark_messages request.messages strategy hint budget
        | None -> request.messages
      in
      { request with tools; system; messages }

  (* Manual CacheHint placements, addressed by tool / system-part /
     (message, part) index in the provider's simplified request.
     [apply] preserves them and counts them against the cap; the
     per-protocol lowering then spends its own 4-breakpoint budget
     in protocol order (utils/cache.ts). *)
  type manual = {
    tool_hints : (int * hint) list;
    system_hints : (int * hint) list;
    message_hints : ((int * int) * hint) list;
  }

  let empty_manual = { tool_hints = []; system_hints = []; message_hints = [] }

  let with_manual (request : request) manual =
    let hint_at index hints = List.assoc_opt index hints in
    let rec mark_tools index = function
      | [] -> []
      | Tool t :: rest ->
          Tool
            {
              t with
              cache =
                (match hint_at index manual.tool_hints with
                 | Some _ as hint -> hint
                 | None -> t.cache);
            }
          :: mark_tools (index + 1) rest
      | Namespace ns :: rest ->
          Namespace { ns with tools = mark_tools index ns.tools }
          :: mark_tools (index + List.length ns.tools) rest
    in
    {
      request with
      tools = mark_tools 0 request.tools;
      system =
        List.mapi
          (fun index (part : part) ->
            match hint_at index manual.system_hints with
            | Some hint -> { part with cache = Some hint }
            | None -> part)
          request.system;
      messages =
        List.mapi
          (fun message_index (message : message) ->
            {
              message with
              content =
                List.mapi
                  (fun part_index (part : part) ->
                    match
                      List.assoc_opt (message_index, part_index)
                        manual.message_hints
                    with
                    | Some hint -> { part with cache = Some hint }
                    | None -> part)
                  message.content;
            })
          request.messages;
    }

  let manual_of_applied (request : request) : manual =
    let rec tool_hints index = function
      | [] -> []
      | Tool t :: rest ->
          (match t.cache with
           | Some hint -> [ (index, hint) ]
           | None -> [])
          @ tool_hints (index + 1) rest
      | Namespace ns :: rest ->
          tool_hints index ns.tools
          @ tool_hints (index + List.length ns.tools) rest
    in
    {
      tool_hints = tool_hints 0 request.tools;
      system_hints =
        List.filter_map
          (fun (index, (part : part)) ->
            Option.map (fun hint -> (index, hint)) part.cache)
          (List.mapi (fun index part -> (index, part)) request.system);
      message_hints =
        List.concat_map
          (fun (message_index, (message : message)) ->
            List.filter_map
              (fun (part_index, (part : part)) ->
                Option.map
                  (fun hint -> ((message_index, part_index), hint))
                  part.cache)
              (List.mapi (fun index part -> (index, part)) message.content))
          (List.mapi (fun index message -> (index, message)) request.messages);
    }

  (* utils/cache.ts Breakpoints: shared counter, dropped past cap. *)
  type breakpoints = { mutable remaining : int; mutable dropped : int }

  let max_breakpoints = 4
  let new_breakpoints ?(cap = max_breakpoints) () = { remaining = cap; dropped = 0 }

  let take breakpoints =
    if breakpoints.remaining <= 0 then begin
      breakpoints.dropped <- breakpoints.dropped + 1;
      false
    end
    else begin
      breakpoints.remaining <- breakpoints.remaining - 1;
      true
    end

  (* cacheControl(): {type:"ephemeral", ttl?} once a breakpoint is
     spent; undefined for no hint or an exhausted budget. *)
  let cache_control breakpoints = function
    | None -> None
    | Some hint ->
        if not (take breakpoints) then None
        else
          Some
            (Message.Object
               ([ ("type", Message.String "ephemeral") ]
               @
               match hint.ttl with
               | Some ttl -> [ ("ttl", Message.String ttl) ]
               | None -> []))

  let places_markers_for explicit policy =
    let placed = select_policy explicit policy in
    placed.r_tools || placed.r_system || placed.r_messages <> None

  (* openAIRequestTTL: request-level lifetime for routes that place
     no inline markers (openai-chat lowerOptions). *)
  let openai_ttl_fields explicit policy =
    if places_markers_for explicit policy then []
    else
      match policy with
      | Some (Object { ttl = Some "24h"; _ }) ->
          [ ("prompt_cache_retention", Message.String "24h") ]
      | Some (Object { ttl = Some ttl; _ }) ->
          [
            ( "prompt_cache_options",
              Message.Object [ ("ttl", Message.String ttl) ] );
          ]
      | _ -> []
end

(* --- AIError.partial (schema/finish.ts PartialResponse,
   schema/errors.ts withPartial; error-partial.test.ts) --- *)

type partial_response = { text : string }

type ai_error = { reason_tag : string; message : string; partial : partial_response option }

let with_partial error partial =
  match partial with
  | None -> error
  | Some partial -> { error with partial = Some partial }

(* What arrived before a mid-stream failure: the folded text, or
   nothing when no output arrived (error stays identical). *)
let partial_of_fold state =
  let text = fold_text state in
  if text = "" then None else Some { text }

let partial_to_json partial =
  Json.Object [ ("text", Json.String partial.text) ]

let partial_of_json = function
  | Json.Object fields -> (
      match List.assoc_opt "text" fields with
      | Some (Json.String text) -> Some { text }
      | _ -> None)
  | _ -> None

(* --- Extraction (experimental/extraction.ts +
   experimental/cloudflare-run-extraction.ts) ---
   Clairic typed extraction: request body shaping and per-field
   answer decoding. Transport stays with the caller; errors carry
   the original AIError reason tags. *)

module Extraction = struct
  type error = { tag : string; message : string }

  let invalid_output message = Error { tag = "InvalidOutput"; message }
  let invalid_request message = Error { tag = "InvalidRequest"; message }

  let route_name = "Cloudflare Run"
  let provider = "cloudflare-workers-ai"

  let answer_types =
    [ "text"; "number"; "date"; "time"; "datetime"; "duration"; "list";
      "estimate"; "forecast" ]

  let is_answer_type type_ = List.mem type_ answer_types

  (* Empty field map is rejected before the network. *)
  let validate_fields fields =
    if fields = [] then
      invalid_request "Extraction fields must not be empty"
    else Ok ()

  (* Body: native/http merge under model/state/fields; each field's
     nullThreshold is renamed to null_threshold, rest verbatim. *)
  let body ~model_id ~input ~fields ?reference_date ?(native = [])
      ?(http_body = []) () =
    let merged =
      List.fold_left
        (fun acc (k, v) -> (k, v) :: List.remove_assoc k acc)
        native http_body
      |> List.rev
    in
    let field_json field =
      match field with
      | Json.Object entries -> (
          match List.assoc_opt "nullThreshold" entries with
          | None -> field
          | Some threshold ->
              Json.Object
                (List.remove_assoc "nullThreshold" entries
                @ [ ("null_threshold", threshold) ]))
      | other -> other
    in
    let base =
      List.filter
        (fun (k, _) ->
          not (List.mem k [ "model"; "state"; "fields"; "reference_date" ]))
        merged
    in
    Json.Object
      (base
      @ [
          ("model", Json.String model_id);
          ("state", Json.String input);
          ( "fields",
            Json.Object
              (List.map (fun (name, field) -> (name, field_json field)) fields)
          );
        ]
      @
      match reference_date with
      | None -> []
      | Some date -> [ ("reference_date", Json.String date) ])

  let endpoint_path model_id = "/" ^ model_id

  let is_number = function Json.Number _ -> true | _ -> false
  let is_string = function Json.String _ -> true | _ -> false
  let is_span = function
    | Json.Array [ Json.Number _; Json.Number _ ] -> true
    | _ -> false

  let number_or_date v = is_number v || is_string v

  (* Decode one typed answer: keep only schema fields, rename wire
     keys (p_null/p_below/p_above), validate value shapes. Extra
     wire fields (type, calendar, ...) are dropped, as Schema.Struct
     decoding does. *)
  let decode_answer type_ answer =
    let fields =
      match answer with Json.Object f -> f | _ -> []
    in
    let get k = List.assoc_opt k fields in
    let opt_number out_key wire_key acc =
      match get wire_key with
      | None -> Ok acc
      | Some (Json.Number _ as v) -> Ok (acc @ [ (out_key, v) ])
      | Some _ -> Error ()
    in
    let ( let* ) = Result.bind in
    let value_answer value_ok =
      match get "value" with
      | None -> Error ()
      | Some value ->
          if value <> Json.Null && not (value_ok value) then Error ()
          else
            let* acc = Ok [ ("value", value) ] in
            let* acc =
              match get "guess" with
              | None -> Ok acc
              | Some guess ->
                  if value_ok guess then Ok (acc @ [ ("guess", guess) ])
                  else Error ()
            in
            let* acc = opt_number "nullProbability" "p_null" acc in
            let* acc = opt_number "confidence" "confidence" acc in
            let* acc =
              match get "span" with
              | None -> Ok acc
              | Some span ->
                  if is_span span then Ok (acc @ [ ("span", span) ])
                  else Error ()
            in
            Ok (Json.Object acc)
    in
    let estimate fields =
      let get k = List.assoc_opt k fields in
      match (get "value", get "median", get "p10", get "p90") with
      | Some value, Some median, Some p10, Some p90
        when number_or_date value && number_or_date median
             && number_or_date p10 && number_or_date p90 ->
          let acc = [ ("value", value) ] in
          let acc =
            match get "mean" with
            | Some mean when number_or_date mean -> acc @ [ ("mean", mean) ]
            | Some _ -> acc
            | None -> acc
          in
          let acc = acc @ [ ("median", median); ("p10", p10); ("p90", p90) ] in
          let* acc =
            match get "p_below" with
            | None -> Ok acc
            | Some (Json.Number _ as v) ->
                Ok (acc @ [ ("belowProbability", v) ])
            | Some _ -> Error ()
          in
          let* acc =
            match get "p_above" with
            | None -> Ok acc
            | Some (Json.Number _ as v) ->
                Ok (acc @ [ ("aboveProbability", v) ])
            | Some _ -> Error ()
          in
          let* acc =
            match get "quantiles" with
            | None -> Ok acc
            | Some (Json.Array items as v)
              when List.for_all number_or_date items ->
                Ok (acc @ [ ("quantiles", v) ])
            | Some _ -> Error ()
          in
          Ok (Json.Object acc)
      | _ -> Error ()
    in
    match type_ with
    | "text" | "date" | "time" | "datetime" -> value_answer is_string
    | "number" | "duration" -> value_answer is_number
    | "list" -> (
        match get "value" with
        | Some Json.Null -> Ok (Json.Object [ ("value", Json.Null) ])
        | Some (Json.Array items as value)
          when List.for_all (fun v -> is_string v || is_number v) items ->
            let* acc = Ok [ ("value", value) ] in
            let* acc =
              match get "spans" with
              | None -> Ok acc
              | Some (Json.Array spans as v)
                when List.for_all is_span spans ->
                  Ok (acc @ [ ("spans", v) ])
              | Some _ -> Error ()
            in
            let* acc = opt_number "confidence" "confidence" acc in
            Ok (Json.Object acc)
        | _ -> Error ())
    | "estimate" -> estimate fields
    | "forecast" -> (
        match (get "value", get "steps") with
        | Some (Json.Array values as value), Some (Json.Array steps)
          when List.for_all number_or_date values ->
            let rec decode_steps acc = function
              | [] -> Ok (List.rev acc)
              | Json.Object step :: rest -> (
                  match estimate step with
                  | Ok decoded -> decode_steps (decoded :: acc) rest
                  | Error () -> Error ())
              | _ :: _ -> Error ()
            in
            let* steps = decode_steps [] steps in
            Ok
              (Json.Object
                 [ ("value", value); ("steps", Json.Array steps) ])
        | _ -> Error ())
    | _ -> Error ()

  type response = {
    answers : (string * Json.t) list;
    usage : Turn.usage option;
    usage_native : Json.t option;
    native : Json.t;
  }

  (* Decode the Cloudflare envelope result. Each requested field
     decodes as its type; unknown types pass through verbatim and
     extra answers are dropped. *)
  let decode_response ~fields envelope =
    let ( let* ) = Result.bind in
    let result =
      match Json.find "result" envelope with
      | Some (Json.Object _ as r) -> r
      | _ -> Json.Object []
    in
    let answers_json =
      match Json.find "answers" result with
      | Some (Json.Object a) -> a
      | _ -> []
    in
    let* answers =
      List.fold_left
        (fun acc (name, field) ->
          let* acc = acc in
          match List.assoc_opt name answers_json with
          | None ->
              invalid_output
                (Printf.sprintf "%s returned no answer for %s" route_name
                   name)
          | Some answer ->
              let type_ =
                match Json.find "type" field with
                | Some (Json.String t) -> t
                | _ -> ""
              in
              if not (is_answer_type type_) then Ok (acc @ [ (name, answer) ])
              else
                match decode_answer type_ answer with
                | Ok decoded -> Ok (acc @ [ (name, decoded) ])
                | Error () ->
                    invalid_output
                      (Printf.sprintf "%s returned an invalid answer for %s"
                         route_name name))
        (Ok []) fields
    in
    let usage_json = Json.find "usage" result in
    let usage =
      Option.map
        (fun usage ->
          let input = Json.find "input_tokens" usage |> Option.map Json.as_float |> Option.join in
          let output = Json.find "output_tokens" usage |> Option.map Json.as_float |> Option.join in
          {
            Turn.empty_usage with
            inputTokens = input;
            outputTokens = output;
            totalTokens = sum_tokens [ input; output ];
          })
        usage_json
    in
    let native =
      let model =
        match Json.find "model" result with
        | Some (Json.String m) -> m
        | _ -> ""
      in
      let entries = [ ("model", Json.String model) ] in
      let entries =
        match Json.find "truncated" result with
        | Some (Json.Bool _ as v) -> entries @ [ ("truncated", v) ]
        | _ -> entries
      in
      let entries =
        match Json.find "state_text" result with
        | Some (Json.String _ as v) -> entries @ [ ("stateText", v) ]
        | _ -> entries
      in
      Json.Object [ (provider, Json.Object entries) ]
    in
    Ok { answers; usage; usage_native = usage_json; native }
end

(* --- Compaction (schema/messages.ts CompactionPart,
   schema/events.ts CompactionResponse, route/client.ts canCompact) --- *)

module Compaction = struct
  type part = {
    provider : string;
    id : string option;
    representation : Turn.compaction_representation;
  }

  let make ~provider ?id representation = { provider; id; representation }

  let part_to_json part =
    let fields =
      [
        ("type", Message.String "compaction");
        ("provider", Message.String part.provider);
      ]
      @ (match part.id with
         | Some id -> [ ("id", Message.String id) ]
         | None -> [])
    in
    Message.Object
      (fields
      @
      match part.representation with
      | Turn.Encrypted encrypted -> [ ("encrypted", Message.String encrypted) ]
      | Turn.Summary text ->
          [
            ( "text",
              match text with
              | Some text -> Message.String text
              | None -> Message.Null );
          ])

  (* Exactly one typed representation: encrypted xor text. *)
  let part_of_json = function
    | Message.Object fields -> (
        let field name = List.assoc_opt name fields in
        match field "provider" with
        | Some (Message.String provider) -> (
            let id =
              match field "id" with
              | Some (Message.String id) -> Some id
              | _ -> None
            in
            match (field "encrypted", field "text") with
            | Some (Message.String encrypted), None ->
                Some { provider; id; representation = Turn.Encrypted encrypted }
            | None, Some (Message.String text) ->
                Some
                  { provider; id; representation = Turn.Summary (Some text) }
            | None, Some Message.Null ->
                Some { provider; id; representation = Turn.Summary None }
            | _ -> None)
        | _ -> None)
    | _ -> None

  let is_compaction json =
    match json with
    | Message.Object fields ->
        List.assoc_opt "type" fields = Some (Message.String "compaction")
        && part_of_json json <> None
    | _ -> false

  (* CompactionResponse: a replacement window, no messages alias. *)
  let response_to_json ~replacement ?usage () =
    Message.Object
      (("replacement", Message.Array replacement)
       ::
       (match usage with
        | Some usage -> [ ("usage", usage) ]
        | None -> []))

  let response_of_json = function
    | Message.Object fields -> (
        match List.assoc_opt "replacement" fields with
        | Some (Message.Array replacement) ->
            Some (replacement, List.assoc_opt "usage" fields)
        | _ -> None)
    | _ -> None

  (* canCompact: endpoint mechanism is the default; trigger needs
     the in-band trigger. Capability lives on the api object, not
     the route name (openai and xai both name theirs "responses"). *)
  type api_compact = { endpoint : bool; trigger : bool }

  let responses_api = { endpoint = true; trigger = true }
  let xai_responses_api = { endpoint = true; trigger = false }
  let no_compact_api = { endpoint = false; trigger = false }

  let can_compact ?mechanism api =
    match mechanism with
    | None | Some "endpoint" -> api.endpoint
    | Some "trigger" -> api.trigger
    | Some _ -> false

  type unsupported = {
    tag : string;
    operation : string;
    provider : string;
    route : string;
    message : string;
  }

  let unsupported_compaction ~provider ~route ?mechanism () =
    match mechanism with
    | Some mechanism when mechanism <> "endpoint" && mechanism <> "trigger" ->
        Error (Printf.sprintf "Unknown compaction mechanism: %s" mechanism)
    | _ ->
        let trigger = mechanism = Some "trigger" in
        Ok
          {
            tag = "Unsupported";
            operation = (if trigger then "compact.trigger" else "compact");
            provider;
            route;
            message =
              Printf.sprintf "%s/%s does not support %s compaction" provider
                route
                (if trigger then "trigger" else "explicit");
          }
end

(* --- RequestEncoding (schema/options.ts, protocols/shared.ts
   compressBodyAsync/buildJsonPost) --- *)

module Request_encoding = struct
  type t = Zstd | Gzip | None_encoding

  let of_string = function
    | "zstd" -> Some Zstd
    | "gzip" -> Some Gzip
    | "none" -> Some None_encoding
    | _ -> None

  let to_string = function
    | Zstd -> "zstd"
    | Gzip -> "gzip"
    | None_encoding -> "none"

  let fast_gzip_threshold = 2 * 1024 * 1024

  (* Resolve like the original resolves tools (PATH with the
     global bin appended); a missing compressor is a plain
     fallback, never a spawn. Child stderr goes to /dev/null:
     the original compresses in-process, so a gzip/zstd error
     line must not leak into the TUI frame. *)
  let run_capture program args input =
    match Which_util.which ~bin:(Global_paths.current ()).bin program with
    | None -> None
    | Some program -> (
        try
          let in_r, in_w = Unix.pipe ~cloexec:true () in
          let out_r, out_w = Unix.pipe ~cloexec:true () in
          (* Parent ends must not leak into the child: a leaked stdin
             write end keeps the compressor from ever seeing EOF. *)
          Unix.set_close_on_exec in_w;
          Unix.set_close_on_exec out_r;
          let devnull =
            Unix.openfile "/dev/null" [ Unix.O_WRONLY; Unix.O_CLOEXEC ] 0o600
          in
          let pid =
            Unix.create_process program (Array.of_list (program :: args)) in_r
              out_w devnull
          in
          Unix.close devnull;
      Unix.close in_r;
      Unix.close out_w;
      let writer =
        Thread.create
          (fun () ->
            (try
               let rec loop offset =
                 if offset < String.length input then
                   let n =
                     Unix.write_substring in_w input offset
                       (String.length input - offset)
                   in
                   loop (offset + n)
               in
               loop 0
             with Unix.Unix_error _ -> ());
            try Unix.close in_w with Unix.Unix_error _ -> ())
          ()
      in
      let buf = Buffer.create 4096 in
      let chunk = Bytes.create 8192 in
      let rec read_loop () =
        let n = Unix.read out_r chunk 0 (Bytes.length chunk) in
        if n > 0 then begin
          Buffer.add_subbytes buf chunk 0 n;
          read_loop ()
        end
      in
      read_loop ();
      Unix.close out_r;
      Thread.join writer;
          match Unix.waitpid [] pid with
          | _, Unix.WEXITED 0 -> Some (Buffer.contents buf)
          | _ -> None
        with Unix.Unix_error _ -> None)

  (* compressBodyAsync: unset/none sends plain JSON; a missing
     compressor or a compression failure also falls back to plain
     JSON instead of failing the request. *)
  let compress text = function
    | None | Some None_encoding -> None
    | Some Gzip ->
        let level =
          if String.length text > fast_gzip_threshold then [ "-1" ] else []
        in
        Option.map
          (fun body -> (Gzip, body))
          (run_capture "gzip" (level @ [ "-cn" ]) text)
    | Some Zstd ->
        Option.map
          (fun body -> (Zstd, body))
          (run_capture "zstd" [ "-q"; "-c" ] text)

  let decompress encoding body =
    match encoding with
    | Gzip -> run_capture "gzip" [ "-dc" ] body
    | Zstd -> run_capture "zstd" [ "-q"; "-dc" ] body
    | None_encoding -> Some body

  (* buildJsonPost header decision: content-type always JSON;
     content-encoding only when compression happened. *)
  let headers ?encoding body =
    match compress body encoding with
    | None -> ([ ("content-type", "application/json") ], body)
    | Some (encoding, compressed) ->
        ( [
            ("content-type", "application/json");
            ("content-encoding", to_string encoding);
          ],
          compressed )
end

(* --- route adapter pipeline (route/client.ts compileRequest +
   requireTerminalEvent, api.ts Api.http, route/protocol.ts
   Protocol.make): a model carries its API value, so routes are
   selected by that value, never by a global registry keyed on the
   API name; a duplicate name compiles with its own protocol. --- *)

module Route_adapter = struct
  type error = {
    tag : string;
    message : string;
    problem : string option;
    route : string option;
  }

  let incomplete_stream_error =
    {
      tag = "Provider";
      message = "The provider response ended unexpectedly.";
      problem = Some "incomplete-stream";
      route = None;
    }

  type tool = { name : string; description : string }

  (* Request messages as content parts; only text parts are named
     here, other parts pass through untouched for the protocol. *)
  type part = Text of string | Other of Json.t
  type message = { role : string; content : part list }

  type ('body, 'frame, 'state) protocol = {
    id : string;
    body_from : message list -> tool list -> 'body;
    body_json : 'body -> Json.t;
    frame : string -> 'frame list;
    initial : unit -> 'state;
    step : 'state -> 'frame -> 'state * Turn.event list;
  }

  type ('body, 'frame, 'state) api = {
    name : string;
    kind : string;
    protocol : ('body, 'frame, 'state) protocol;
    path : string;
    base_url : string option;
  }

  let http ~name ~kind ~protocol ~path =
    { name; kind; protocol; path; base_url = None }

  (* api.with: a copy naming its host; the original is unchanged. *)
  let with_base_url api base_url = { api with base_url = Some base_url }

  type ('body, 'frame, 'state) model = {
    id : string;
    provider : string;
    api : ('body, 'frame, 'state) api;
  }

  type ('body, 'frame, 'state) request = {
    model : ('body, 'frame, 'state) model;
    messages : message list;
    tools : tool list;
  }

  let request ~model ~prompt =
    {
      model;
      messages = [ { role = "user"; content = [ Text prompt ] } ];
      tools = [];
    }

  type 'body prepared = { api : string; body : 'body; url : string }

  (* compileRequest: the model's own API builds the body; a model
     with no base URL fails before any I/O. *)
  let compile request =
    match request.model.api.base_url with
    | None ->
        Error
          {
            tag = "InvalidRequest";
            message =
              Printf.sprintf "%s/%s needs a baseURL" request.model.provider
                request.model.api.name;
            problem = None;
            route = None;
          }
    | Some base_url ->
        Ok
          {
            api = request.model.api.name;
            body =
              request.model.api.protocol.body_from request.messages
                request.tools;
            url = base_url ^ request.model.api.path;
          }

  (* requireTerminalEvent: only a finish event is terminal; raw
     events may trail it, any other event after it is an error, and
     ending without one is the incomplete-stream error. *)
  let require_terminal ~route events =
    let rec go terminal = function
      | [] -> if terminal then Ok events else Error incomplete_stream_error
      | event :: rest ->
          let type_ = Turn.event_type event in
          if terminal && type_ <> "raw" then
            Error
              {
                tag = "InvalidOutput";
                message =
                  Printf.sprintf
                    "Provider emitted %s after the terminal event" type_;
                problem = None;
                route = Some route;
              }
          else go (terminal || type_ = "finish") rest
    in
    go false events

  (* The route pipeline: compile, send the JSON body, frame the
     response bytes, step the protocol state into normalized
     events, require the terminal event. *)
  let stream ~send request =
    match compile request with
    | Error error -> Error error
    | Ok prepared ->
        let response =
          send ~url:prepared.url
            ~body:
              (Json.to_string
                 (request.model.api.protocol.body_json prepared.body))
        in
        let _, events =
          List.fold_left
            (fun (state, events) frame ->
              let state, raised =
                request.model.api.protocol.step state frame
              in
              (state, events @ raised))
            (request.model.api.protocol.initial (), [])
            (request.model.api.protocol.frame response)
        in
        require_terminal ~route:prepared.api events

  (* generate is the same pipeline folded into a response. *)
  let generate ~send request =
    match stream ~send request with
    | Error error -> Error error
    | Ok events -> (
        match Turn.complete (Turn.fold events) with
        | Ok response -> Ok response
        | Error message ->
            Error
              {
                tag = "Provider";
                message;
                problem = Some "incomplete-stream";
                route = None;
              })
end

end

module Ai_tool_stream = struct
(* ToolStream (opencode packages/ai
   src/protocols/utils/tool-stream.ts, read as text only): the
   shared accumulation of streamed tool-call input deltas. A delta
   starts a tool when its key is new, appends text otherwise, and
   exposes the cumulative partial input (partial-JSON parsed, {}
   when unparseable). Finishing parses the final input strictly: a
   local call with incomplete/malformed input becomes a
   tool-input-error event, a provider-executed one fails. *)

type event =
  | Input_start of { id : string; name : string }
  | Input_delta of { id : string; name : string; text : string; input : Json.t }
  | Input_end of { id : string; name : string }
  | Input_error of { id : string; name : string; raw : string }
  | Call of {
      id : string;
      name : string;
      input : Json.t;
      provider_executed : bool;
    }

type entry = {
  id : string;
  name : string;
  text : string;
  provider_executed : bool;
}

(* Insertion-ordered, like the original record keyed by index/item. *)
type state = (string * entry) list

let empty : state = []

let event_to_json = function
  | Input_start { id; name } ->
      Json.Object
        [
          ("type", Json.String "tool-input-start");
          ("id", Json.String id);
          ("name", Json.String name);
        ]
  | Input_delta { id; name; text; input } ->
      Json.Object
        [
          ("type", Json.String "tool-input-delta");
          ("id", Json.String id);
          ("name", Json.String name);
          ("text", Json.String text);
          ("input", input);
        ]
  | Input_end { id; name } ->
      Json.Object
        [
          ("type", Json.String "tool-input-end");
          ("id", Json.String id);
          ("name", Json.String name);
        ]
  | Input_error { id; name; raw } ->
      Json.Object
        [
          ("type", Json.String "tool-input-error");
          ("id", Json.String id);
          ("name", Json.String name);
          ("raw", Json.String raw);
        ]
  | Call { id; name; input; provider_executed } ->
      Json.Object
        ([
           ("type", Json.String "tool-call");
           ("id", Json.String id);
           ("name", Json.String name);
           ("input", input);
         ]
        @
        if provider_executed then [ ("providerExecuted", Json.Bool true) ]
        else [])

let partial_input text =
  if String.trim text = "" then Json.Object []
  else
    try Ai_core.parse_partial text
    with _ -> Json.Object []

let replace state key entry =
  if List.mem_assoc key state then
    List.map (fun (k, e) -> if k = key then (k, entry) else (k, e)) state
  else state @ [ (key, entry) ]

(* start: register a tool under [key] with its initial input text. *)
let start state key ~id ~name ?(input = "") ?(provider_executed = false) () =
  replace state key { id; name; text = input; provider_executed }

type delta = { d_id : string option; d_name : string option; d_text : string }

(* appendOrStart: a new key starts the tool (input-start then
   input-delta); an existing key appends, keeping the accumulated
   identity when the delta carries empty id/name. A delta for a new
   key without identity is the caller's missing-tool error. *)
let append_or_start ~adapter:_ state key (delta : delta) ~missing =
  match List.assoc_opt key state with
  | Some entry ->
      let entry = { entry with text = entry.text ^ delta.d_text } in
      Ok
        ( replace state key entry,
          [
            Input_delta
              {
                id = entry.id;
                name = entry.name;
                text = delta.d_text;
                input = partial_input entry.text;
              };
          ] )
  | None -> (
      match (delta.d_id, delta.d_name) with
      | Some id, Some name when id <> "" && name <> "" ->
          let entry =
            { id; name; text = delta.d_text; provider_executed = false }
          in
          Ok
            ( replace state key entry,
              [
                Input_start { id; name };
                Input_delta
                  { id; name; text = delta.d_text; input = partial_input delta.d_text };
              ] )
      | _ -> Error missing)

(* appendExisting: the provider must have started the tool. *)
let append_existing ~adapter:_ state key text ~missing =
  match List.assoc_opt key state with
  | None -> Error missing
  | Some entry ->
      let entry = { entry with text = entry.text ^ text } in
      Ok
        ( replace state key entry,
          [
            Input_delta
              {
                id = entry.id;
                name = entry.name;
                text;
                input = partial_input entry.text;
              };
          ] )

let finish_entry entry final =
  let raw = Option.value final ~default:entry.text in
  let parsed =
    if String.trim raw = "" then Ok (Json.Object [])
    else Json.parse raw
  in
  match parsed with
  | Ok input ->
      Ok
        [
          Input_end { id = entry.id; name = entry.name };
          Call
            {
              id = entry.id;
              name = entry.name;
              input;
              provider_executed = entry.provider_executed;
            };
        ]
  | Error _ ->
      if entry.provider_executed then
        Error
          (Printf.sprintf "Invalid tool input for %s: %s" entry.name raw)
      else
        Ok
          [
            Input_end { id = entry.id; name = entry.name };
            Input_error { id = entry.id; name = entry.name; raw };
          ]

(* finish: one tool, removed from state. [final] overrides the
   accumulated text without losing it for the error raw. *)
let finish ~adapter:_ state key ?final () =
  match List.assoc_opt key state with
  | None -> Ok (state, [])
  | Some entry ->
      let state = List.filter (fun (k, _) -> k <> key) state in
      Result.map (fun events -> (state, events)) (finish_entry entry final)

(* finishAll: every tool in insertion order; one malformed local
   call does not drop valid parallel calls. *)
let finish_all ~adapter:_ state =
  let rec go acc = function
    | [] -> Ok ([], List.concat (List.rev acc))
    | (_, entry) :: rest -> (
        match finish_entry entry None with
        | Ok events -> go (events :: acc) rest
        | Error _ as error -> error)
  in
  go [] state

end

module Ai_freeform = struct
(* OpenAI freeform tools (opencode packages/ai
   src/protocols/openai-freeform.ts + schema/tools.ts freeformField,
   read as text only): freeform tools as OpenAI custom tools, shared
   by Responses and Chat Completions. Calls keep the normal
   { field: raw } input everywhere else; only the wire carries raw
   text. Other parameters ride a first line as a JSON object,
   // @options: {"timeout": 5000}, then the field's text. *)

type format =
  | Text of string option (* field *)
  | Lark of { grammar : string; field : string option }
  | Regex of { pattern : string; field : string option }

let format_type = function Text _ -> "text" | Lark _ -> "lark" | Regex _ -> "regex"

let format_field = function
  | Text field -> field
  | Lark { field; _ } -> field
  | Regex { field; _ } -> field

(* Freeform declaration as written by a plugin/MCP tool
   (schema/tools.ts Freeform): {type:"text"|"lark"|"regex",
   grammar?, pattern?, field?}. Unknown shapes declare nothing. *)
let format_of_json = function
  | Json.Object _ as json -> (
      let field =
        match Json.find "field" json with
        | Some (Json.String field) -> Some field
        | _ -> None
      in
      match Json.find "type" json with
      | Some (Json.String "text") -> Some (Text field)
      | Some (Json.String "lark") -> (
          match Json.find "grammar" json with
          | Some (Json.String grammar) -> Some (Lark { grammar; field })
          | _ -> None)
      | Some (Json.String "regex") -> (
          match Json.find "pattern" json with
          | Some (Json.String pattern) -> Some (Regex { pattern; field })
          | _ -> None)
      | _ -> None)
  | _ -> None

type tool = {
  name : string;
  description : string;
  input_schema : Json.t;
  freeform : format option;
  native : bool;
}

type option_field = { name : string; schema : Json.t; required : bool }

type options = {
  fields : option_field list;
  description : string;
  grammar : string option;
}

type custom = { field : string; format : format; options : options option }

let prefix = "// @options:"

let encode = Json.to_string

let properties schema =
  match Json.find "properties" schema with
  | Some (Json.Object fields) -> fields
  | _ -> []

let required_names schema =
  match Json.find "required" schema with
  | Some (Json.Array items) ->
      List.filter_map (function Json.String s -> Some s | _ -> None) items
  | _ -> []

(* ToolDefinition.freeformField: the parameter a freeform call
   fills, when it is a required string: the one the format's field
   names, otherwise the input schema's only property. *)
let freeform_field schema freeform =
  let props = properties schema in
  let named = Option.bind freeform format_field in
  if named = None && List.length props <> 1 then None
  else
    match
      List.find_opt
        (fun (name, _) -> Option.value named ~default:name = name)
        props
    with
    | Some (name, (Json.Object _ as property))
      when Json.find "type" property = Some (Json.String "string")
           && List.mem name (required_names schema) ->
        Some name
    | _ -> None

let schema_number schema key =
  match Json.find key schema with
  | Some (Json.Number raw) -> float_of_string_opt raw
  | _ -> None

let minimum schema =
  let plain = Option.value (schema_number schema "minimum") ~default:neg_infinity in
  let exclusive =
    match schema_number schema "exclusiveMinimum" with
    | Some value -> value +. 1.
    | None -> neg_infinity
  in
  max plain exclusive

let lark_string text = encode (Json.String text)

let value_rule schema =
  match Json.find "enum" schema with
  | Some (Json.Array []) -> None
  | Some (Json.Array items) ->
      Some
        ("("
        ^ String.concat " | " (List.map (fun item -> lark_string (encode item)) items)
        ^ ")")
  | _ -> (
      match Json.find "type" schema with
      | Some (Json.String "boolean") -> Some "(\"true\" | \"false\")"
      | Some (Json.String "number") ->
          Some "/-?(?:0|[1-9][0-9]*)(?:\\.[0-9]+)?(?:[eE][+-]?[0-9]+)?/"
      | Some (Json.String "string") ->
          Some "/\"(?:[^\"\\\\\\x00-\\x1f]|\\\\[\"\\\\\\/bfnrt]|\\\\u[0-9a-fA-F]{4})*\"/"
      | Some (Json.String "integer") ->
          let lowest = minimum schema in
          if lowest >= 1. then Some "/[1-9][0-9]*/"
          else if lowest >= 0. then Some "/0|[1-9][0-9]*/"
          else Some "/-?(?:0|[1-9][0-9]*)/"
      | _ -> None)

let sample schema =
  match Json.find "enum" schema with
  | Some (Json.Array (first :: _)) -> first
  | _ -> (
      match Json.find "type" schema with
      | Some (Json.String "boolean") -> Json.Bool true
      | Some (Json.String "string") -> Json.String "..."
      | _ ->
          let value = max 1. (minimum schema) in
          if Float.is_integer value then Json.Number (string_of_int (int_of_float value))
          else Json.Number (Printf.sprintf "%g" value))

let describe field fields =
  let required = List.filter (fun item -> item.required) fields in
  let example =
    if required <> [] then required
    else
      [
        (match
           List.find_opt
             (fun item -> Json.find "type" item.schema = Some (Json.String "boolean"))
             fields
         with
        | Some item -> item
        | None -> List.hd fields);
      ]
  in
  String.concat "\n"
    ([
       (if required = [] then
          Printf.sprintf
            "To set the parameters below, start with a `%s` line holding a JSON object of them, then write `%s` from the next line. Leave the line out to use the defaults."
            prefix field
        else
          Printf.sprintf
            "Start with a `%s` line holding a JSON object of the parameters below, then write `%s` from the next line."
            prefix field);
     ]
    @ List.map
        (fun item ->
          let kind =
            match Json.find "enum" item.schema with
            | Some (Json.Array values) ->
                "one of " ^ String.concat ", " (List.map encode values)
            | _ -> (
                match Json.find "type" item.schema with
                | Some (Json.String t) -> t
                | Some other -> encode other
                | None -> "undefined")
          in
          Printf.sprintf "- `%s` (%s%s)%s" item.name kind
            (if item.required then ", required" else "")
            (match Json.find "description" item.schema with
            | Some (Json.String text) -> ": " ^ text
            | _ -> ""))
        fields
    @ [
        "For example:";
        Printf.sprintf "%s {%s}" prefix
          (String.concat ", "
             (List.map
                (fun item ->
                  encode (Json.String item.name) ^ ": " ^ encode (sample item.schema))
                example));
        Printf.sprintf "<%s>" field;
      ])

let escape_regex char =
  if String.contains "\\^$.*+?()[]{}|/" char then "\\" ^ String.make 1 char
  else String.make 1 char

let escape_class char =
  if String.contains "\\]^-/" char then "\\" ^ String.make 1 char
  else String.make 1 char

(* A regex for text that does not start with [prefix]: it differs
   from the prefix at some character, or is a shorter prefix of it. *)
let not_starting_with text =
  let chars = List.init (String.length text) (String.get text) in
  let head count =
    String.concat "" (List.map escape_regex (List.filteri (fun i _ -> i < count) chars))
  in
  let differs =
    List.mapi (fun index char -> head index ^ "[^" ^ escape_class char ^ "]") chars
  in
  let shorter = List.mapi (fun index _ -> head (index + 1)) (List.tl chars) in
  String.concat "|" (("(?:"
                      ^ String.concat "|" differs
                      ^ ")[\\s\\S]*")
                     :: shorter)

let line_grammar fields rules format =
  let body = match format with Text _ -> "ff_body" | _ -> "fb_start" in
  let plain = match format with Text _ -> "ff_plain" | _ -> body in
  let any_required = List.exists (fun item -> item.required) fields in
  String.concat "\n"
    ([
       Printf.sprintf "start: ff_line %s%s" body
         (if any_required then "" else " | " ^ plain);
       Printf.sprintf "ff_line: %s \" \"* \"{\" \" \"* ff_pair (\" \"* \",\" \" \"* ff_pair)* \" \"* \"}\" \"\\n\""
         (lark_string prefix);
       "ff_pair: "
       ^ String.concat " | "
           (List.map2
              (fun item rule ->
                lark_string (encode (Json.String item.name))
                ^ " \" \"* \":\" \" \"* " ^ rule)
              fields rules);
     ]
    @
    match format with
    | Text _ ->
        [ "ff_body: /[\\s\\S]+/"; "ff_plain: /" ^ not_starting_with prefix ^ "/" ]
    | Regex { pattern; _ } ->
        (* pattern.replace(/\\?\//g, "\\/") *)
        let buf = Buffer.create (String.length pattern + 8) in
        let i = ref 0 in
        while !i < String.length pattern do
          if pattern.[!i] = '\\' && !i + 1 < String.length pattern && pattern.[!i + 1] = '/'
          then (
            Buffer.add_string buf "\\/";
            i := !i + 2)
          else if pattern.[!i] = '/' then (
            Buffer.add_string buf "\\/";
            incr i)
          else (
            Buffer.add_char buf pattern.[!i];
            incr i)
        done;
        [ "fb_start: /" ^ Buffer.contents buf ^ "/" ]
    | Lark { grammar; _ } ->
        (* rename the grammar's start rule to fb_start, first match *)
        let lines = String.split_on_char '\n' grammar in
        let renamed = ref false in
        let lines =
          List.map
            (fun line ->
              if !renamed then line
              else
                let n = String.length line in
                let i = ref 0 in
                while !i < n && (line.[!i] = ' ' || line.[!i] = '\t') do
                  incr i
                done;
                if
                  !i + 5 <= n
                  && String.sub line !i 5 = "start"
                  &&
                  let j = ref (!i + 5) in
                  while !j < n && (line.[!j] = ' ' || line.[!j] = '\t') do
                    incr j
                  done;
                  !j < n && line.[!j] = ':'
                then (
                  renamed := true;
                  String.sub line 0 !i ^ "fb_start"
                  ^ String.sub line (!i + 5) (n - !i - 5))
                else line)
            lines
        in
        [ String.concat "\n" lines ])

(* How a tool goes out: a custom tool when it declares freeform in
   a format the model accepts (none when unset), with its required
   string parameter. Other parameters need a grammar for their
   values, and a raw text body when the model can't take Lark;
   otherwise the tool stays a JSON tool. *)
let resolve (tool : tool) formats =
  match tool.freeform with
  | None -> None
  | Some format ->
      if tool.native then None
      else
        match freeform_field tool.input_schema tool.freeform with
        | None -> None
        | Some field ->
            if not (List.mem (format_type format) formats) then None
            else
              let lark = List.mem "lark" formats in
              let required = required_names tool.input_schema in
              let fields =
                properties tool.input_schema
                |> List.filter (fun (name, _) -> name <> field)
                |> List.map (fun (name, schema) ->
                       {
                         name;
                         schema =
                           (match schema with Json.Object _ -> schema | _ -> Json.Object []);
                         required = List.mem name required;
                       })
              in
              if fields = [] then Some { field; format; options = None }
              else
                let rules = List.filter_map (fun item -> value_rule item.schema) fields in
                if
                  List.length rules <> List.length fields
                  || ((not lark) && format_type format <> "text")
                then None
                else
                  Some
                    {
                      field;
                      format;
                      options =
                        Some
                          {
                            fields;
                            description = describe field fields;
                            grammar =
                              (if lark then Some (line_grammar fields rules format)
                               else None);
                          };
                    }

(* The grammar to send, or None for unconstrained text. *)
let grammar custom =
  match custom.options with
  | Some options ->
      Option.map (fun definition -> ("lark", definition)) options.grammar
  | None -> (
      match custom.format with
      | Text _ -> None
      | Regex { pattern; _ } -> Some ("regex", pattern)
      | Lark { grammar; _ } -> Some ("lark", grammar))

(* The custom tool's description, with how to write the line when
   the tool has other parameters. *)
let description (tool : tool) custom =
  match custom.options with
  | Some options -> tool.description ^ "\n\n" ^ options.description
  | None -> tool.description

let pick fields input =
  Json.Object
    (List.filter_map
       (fun item ->
         match Json.find item.name input with
         | Some value -> Some (item.name, value)
         | None -> None)
       fields)

let decode_line header =
  let text =
    String.sub header (String.length prefix)
      (String.length header - String.length prefix)
  in
  match Json.parse text with
  | Ok (Json.Object _ as value) -> Some value
  | _ -> None

(* Raw text replayed for a past call: its field after a line for
   the other parameters, or the whole input as JSON when the field
   is not a string. The saved header replays as is while it still
   says the same; otherwise a fresh line is written. *)
let to_raw custom input header =
  let value =
    match input with Json.Object _ -> Json.find custom.field input | _ -> None
  in
  match (value, input) with
  | Some (Json.String text), Json.Object _ ->
      let fields =
        match custom.options with Some options -> options.fields | None -> []
      in
      let options = encode (pick fields input) in
      if options = "{}" then text
      else
        let saved =
          match header with
          | Some (Json.String line) -> decode_line line
          | _ -> None
        in
        let same =
          match saved with
          | Some saved -> encode (pick fields saved) = options
          | None -> false
        in
        (match (same, header) with
        | true, Some (Json.String line) -> line
        | _ -> prefix ^ " " ^ options)
        ^ "\n" ^ text
  | _ -> encode (match input with Json.Null -> Json.Object [] | other -> other)

type parsed = { input : string; header : string option }

(* JSON arguments for a raw call, with its line as header. A call
   to an undeclared custom tool fills [input]. A line that isn't a
   JSON object stays raw text, which fails as malformed JSON. *)
let parse custom raw =
  let field = match custom with Some custom -> custom.field | None -> "input" in
  let has_options =
    match custom with Some { options = Some _; _ } -> true | _ -> false
  in
  let starts =
    String.length raw >= String.length prefix
    && String.sub raw 0 (String.length prefix) = prefix
  in
  match String.index_opt raw '\n' with
  | Some stop when has_options && starts ->
      let header = String.sub raw 0 stop in
      (match decode_line header with
      | None -> { input = raw; header = None }
      | Some (Json.Object entries) ->
          let body =
            String.sub raw (stop + 1) (String.length raw - stop - 1)
          in
          let entries =
            List.filter (fun (name, _) -> name <> field) entries
            @ [ (field, Json.String body) ]
          in
          { input = encode (Json.Object entries); header = Some header }
      | Some _ -> { input = raw; header = None })
  | _ ->
      { input = encode (Json.Object [ (field, Json.String raw) ]); header = None }

(* Streamed raw text is re-encoded as JSON-argument fragments, so
   the tool-input events match a JSON tool's. *)
let stream_delta raw =
  let encoded = encode (Json.String raw) in
  String.sub encoded 1 (String.length encoded - 2)

let stream_start custom raw =
  let field = match custom with Some custom -> custom.field | None -> "input" in
  "{" ^ encode (Json.String field) ^ ":\"" ^ stream_delta raw

let stream_end = "\"}"

(* Pending custom call, mirroring ToolStream.PendingTool. *)
type pending = {
  id : string;
  name : string;
  input : string;
  native : Json.t option;
}

let settle pending custom metadata_key raw =
  let parsed = parse custom raw in
  match parsed.header with
  | None -> { pending with input = parsed.input }
  | Some header ->
      let native =
        match pending.native with
        | Some (Json.Object entries) -> entries
        | _ -> []
      in
      let existing =
        match List.assoc_opt metadata_key native with
        | Some (Json.Object entries) -> entries
        | _ -> []
      in
      let merged =
        List.filter (fun (name, _) -> name <> "header") existing
        @ [ ("header", Json.String header) ]
      in
      {
        pending with
        input = parsed.input;
        native =
          Some
            (Json.Object
               (List.filter (fun (name, _) -> name <> metadata_key) native
               @ [ (metadata_key, Json.Object merged) ]));
      }

(* Close the JSON fragment of each open custom call, and set its
   input from the raw text. With a final raw input that the
   streamed fragments don't decode to, the final one sets the
   input and the streamed one stays unclosed. *)
let close state keys customs metadata_key final =
  List.fold_left
    (fun (state, events) key ->
      match List.assoc_opt key state with
      | None -> (state, events)
      | Some pending ->
          let definition = List.assoc_opt pending.name customs in
          let field =
            match definition with Some custom -> custom.field | None -> "input"
          in
          let streamed =
            match Json.parse (pending.input ^ stream_end) with
            | Ok value -> (
                match Json.find field value with
                | Some (Json.String text) -> Some text
                | _ -> None)
            | Error _ -> None
          in
          let replace entry =
            List.map (fun (k, e) -> if k = key then (k, entry) else (k, e)) state
          in
          (match final with
          | Some final when streamed <> Some final ->
              (replace (settle pending definition metadata_key final), events)
          | _ ->
              let appended = { pending with input = pending.input ^ stream_end } in
              let entry =
                match streamed with
                | Some text -> settle appended definition metadata_key text
                | None -> appended
              in
              ( replace entry,
                events
                @ [
                    Ai_tool_stream.Input_delta
                      {
                        id = pending.id;
                        name = pending.name;
                        text = stream_end;
                        input = Ai_tool_stream.partial_input entry.input;
                      };
                  ] )))
    (state, []) keys

(* Provider metadata marking a call that arrived as a custom tool call. *)
let metadata item_id custom =
  if custom then
    Json.Object [ ("itemId", Json.String item_id); ("custom", Json.Bool true) ]
  else Json.Object [ ("itemId", Json.String item_id) ]

(* Whether a replayed call keeps its item id: only when it goes
   out as the type it arrived as. *)
let keeps_item_id native key custom =
  let arrived =
    match native with
    | Some value -> (
        match Json.find key value with
        | Some entry -> Json.find "custom" entry = Some (Json.Bool true)
        | None -> false)
    | None -> false
  in
  arrived = custom

end

module Provider_openai = struct
(* OpenAI Chat protocol adapter, aligned with opencode
   packages/ai/src/protocols/openai-chat.ts (adapter id
   "openai-chat", DEFAULT_BASE_URL, PATH, request lowering, stream
   parser state machine, finish/usage mapping) and
   packages/ai/src/provider-error.ts classification. *)

let adapter = "openai-chat"
let default_base_url = "https://api.openai.com/v1"
let path = "/chat/completions"

(* ToolDefinition (ai schema/tools.ts): async marks a tool that may
   answer after the model moves on (running result first, final in a
   later message; honored only on async-capable Responses routes);
   native present makes it a provider-hosted tool whose wire
   declaration is native.<provider key>. *)
type tool = {
  name : string;
  description : string;
  input_schema : Message.json;
  async_ : bool option;
  native : Message.json option;
  (* ToolDefinition.freeform (ai schema/tools.ts): declared input
     format; goes out as a custom tool only when the model's
     capabilities.tools.freeform accepts the format. *)
  freeform : Ai_freeform.format option;
}

let make_tool ~name ~description ~input_schema ?async_ ?native ?freeform () =
  { name; description; input_schema; async_; native; freeform }

type tool_call = {
  id : string;
  name : string;
  input : Message.json;
  (* ToolCallPart.native: provider metadata (itemId/custom/header
     under the route metadata key) for replay. *)
  native : (string * Message.json) list option;
}


type part = Ai_core.Content_part.t

type message =
  | System of string
  (* Chronological system update (history System message):
     Chat wraps it as user text, Responses lowers developer,
     Anthropic native/wrapped. Leading request.system stays
     System. *)
  | System_update of string
  | User of string
  | User_content of part list
  | Assistant of {
      text : string;
      reasoning : string option;
      (* Per-part reasoning with native metadata for Responses
         encrypted/id replay; empty falls back to [reasoning]. *)
      reasoning_parts : (string * (string * Message.json) list option) list;
      tool_calls : tool_call list;
    }
  | Tool_result of { id : string; content : string }
  | Tool_result_content of { id : string; content : part list }
  (* Canonical assistant parts (text/media): Chat rejects media
     (unsupportedContent), Responses replays it as user input. *)
  | Assistant_content of part list
  (* Canonical compaction part replayed from a native window:
     encrypted checkpoints belong to Responses, summary text to
     Anthropic; every other protocol rejects it. *)
  | Assistant_compaction of {
      provider : string;
      id : string option;
      encrypted : string option;
      text : string option;
    }
  (* Effort-update marker (Message.effort): Responses lowers it to
     configuration_update; other protocols strip it before lowering
     (effort-updates.ts applyEffortUpdates). *)
  | Effort_update of string option

type tool_choice = Auto | None_choice | Required | Function of string

type request = {
  provider : string;
  base_url : string;
  model : string;
  messages : message list;
  tools : tool list;
  tool_choice : tool_choice option;
  max_tokens : int option;
  temperature : float option;
  top_p : float option;
  frequency_penalty : float option;
  presence_penalty : float option;
  seed : int option;
  stop : string list option;
  reasoning_effort : string option;
  stream_usage : bool;
  store : bool option;
  prompt_cache_key : string option;
  service_tier : string option;
  parallel_tool_calls : bool option;
  metadata : (string * string) list option;
  safety_identifier : string option;
  verbosity : string option;
  (* LLMRequest.cache + model capabilities.cache.explicit +
     manual CacheHints (cache-policy.ts). [cache_explicit = None]
     derives the route default: DigitalOcean explicit, OpenRouter
     gatewayCache(model), Alibaba Qwen targets, otherwise none.
     [cache_marker_writer] forces the inline marker writer on
     (Alibaba chat always passes cacheControl()) or off. *)
  cache : Ai_core.Cache_policy.policy option;
  cache_explicit : Ai_core.Cache_policy.explicit option;
  cache_manual : Ai_core.Cache_policy.manual;
  cache_marker_writer : bool option;
  (* capabilities.tools.freeform formats the model accepts
     (openai-freeform.ts tools(request)); empty: freeform tools
     go out as JSON tools. *)
  freeform_formats : string list;
  (* Groq (providers/groq.ts): parsed reasoning by default except
     the GPT-OSS family, include_reasoning/user typed options,
     reasoning replay under [reasoning], no strict on tools. *)
  groq : bool;
  reasoning_format : string option;
  include_reasoning : bool option;
  user : string option;
}

let default_request ~provider ~model messages =
  {
    provider;
    base_url = "";
    model;
    messages;
    tools = [];
    tool_choice = None;
    max_tokens = None;
    temperature = None;
    top_p = None;
    frequency_penalty = None;
    presence_penalty = None;
    seed = None;
    stop = None;
    reasoning_effort = None;
    stream_usage = true;
    store = None;
    prompt_cache_key = None;
    service_tier = None;
    parallel_tool_calls = None;
    metadata = None;
    safety_identifier = None;
    verbosity = None;
    cache = None;
    cache_explicit = None;
    cache_manual = Ai_core.Cache_policy.empty_manual;
    cache_marker_writer = None;
    freeform_formats = [];
    groq = false;
    reasoning_format = None;
    include_reasoning = None;
    user = None;
  }

(* --- JSON helpers over Message.json --- *)

let obj fields = Message.Object fields
let str s = Message.String s
let opt_field name value fields =
  match value with None -> fields | Some v -> fields @ [ (name, v) ]

let rec json_to_string = function
  | Message.Null -> "null"
  | Message.Bool b -> if b then "true" else "false"
  | Message.Int i -> string_of_int i
  | Message.Float f ->
      if Float.is_integer f then Printf.sprintf "%.1f" f
      else Printf.sprintf "%g" f
  | Message.String s -> Json.to_string (Json.String s)
  | Message.Array items ->
      "[" ^ String.concat "," (List.map json_to_string items) ^ "]"
  | Message.Object fields ->
      "{"
      ^ String.concat ","
          (List.map
             (fun (k, v) -> Json.to_string (Json.String k) ^ ":" ^ json_to_string v)
             fields)
      ^ "}"

let field name = function
  | Message.Object fields -> List.assoc_opt name fields
  | _ -> None

let string_field name json =
  match field name json with Some (Message.String s) -> Some s | _ -> None

let float_field name json =
  match field name json with
  | Some (Message.Int i) -> Some (float_of_int i)
  | Some (Message.Float f) -> Some f
  | _ -> None

let int_field name json =
  match field name json with
  | Some (Message.Int i) -> Some i
  | Some (Message.Float f) -> Some (int_of_float f)
  | _ -> None

(* Message.json <-> Json.t for Ai_freeform (same shape). *)
let rec json_of_message = function
  | Message.Null -> Json.Null
  | Message.Bool b -> Json.Bool b
  | Message.Int i -> Json.Number (string_of_int i)
  | Message.Float f -> Json.Number (Printf.sprintf "%g" f)
  | Message.String s -> Json.String s
  | Message.Array items -> Json.Array (List.map json_of_message items)
  | Message.Object fields ->
      Json.Object (List.map (fun (k, v) -> (k, json_of_message v)) fields)

let rec message_of_json = function
  | Json.Null -> Message.Null
  | Json.Bool b -> Message.Bool b
  | Json.Number n -> (
      match int_of_string_opt n with
      | Some i -> Message.Int i
      | None -> Message.Float (Option.value (float_of_string_opt n) ~default:0.))
  | Json.String s -> Message.String s
  | Json.Array items -> Message.Array (List.map message_of_json items)
  | Json.Object fields ->
      Message.Object (List.map (fun (k, v) -> (k, message_of_json v)) fields)

let native_header native =
  match native with
  | None -> None
  | Some entries ->
      List.find_map
        (fun (_, value) ->
          match field "header" value with
          | Some (Message.String _ as header) -> Some (json_of_message header)
          | _ -> None)
        entries

(* OpenAIFreeform.tools(request): custom tools in this request by
   name (openai-chat.ts fromRequest / parser initial). *)
let custom_tools tools formats =
  List.filter_map
    (fun (tool : tool) ->
      Option.map
        (fun custom -> (tool.name, custom))
        (Ai_freeform.resolve
           {
             Ai_freeform.name = tool.name;
             description = tool.description;
             input_schema = json_of_message tool.input_schema;
             freeform = tool.freeform;
             native = tool.native <> None;
           }
           formats))
    tools

(* --- request body (fromRequest) --- *)


(* lowerMedia (openai-chat.ts). Invalid media raises Failure with
   the original invalidRequest wording; the runner maps it to
   provider.invalid-request. *)
let audio_format media_type =
  let subtype =
    match String.split_on_char '/' media_type with
    | [ _; format ] -> format
    | _ -> media_type
  in
  let subtype =
    if String.length subtype >= 2 && String.sub subtype 0 2 = "x-" then
      String.sub subtype 2 (String.length subtype - 2)
    else subtype
  in
  match subtype with
  | "mpeg" -> "mp3"
  | "wave" | "vnd.wave" -> "wav"
  | other -> other

let lower_media_part (asset : Ai_core.Media.asset) filename =
  let media_type = Mime.essence asset.media_type in
  let starts prefix =
    String.length media_type >= String.length prefix
    && String.sub media_type 0 (String.length prefix) = prefix
  in
  if starts "audio/" then
    match Ai_core.Media.inline asset with
    | Some (_, data, _) ->
        obj
          [
            ("type", str "input_audio");
            ( "input_audio",
              obj
                [
                  ("data", str data);
                  ("format", str (audio_format media_type));
                ] );
          ]
    | None ->
        failwith
          "OpenAI Chat requires inline media (bytes or base64); url sources            must be materialized first"
  else if media_type = "application/pdf" then
    match Ai_core.Media.inline asset with
    | Some (_, _, data_url) ->
        obj
          [
            ("type", str "file");
            ( "file",
              obj
                [
                  ( "filename",
                    str (Option.value filename ~default:"document.pdf") );
                  ("file_data", str data_url);
                ] );
          ]
    | None ->
        failwith
          "OpenAI Chat requires inline media (bytes or base64); url sources            must be materialized first"
  else if starts "video/" then
    let url =
      match asset.source with
      | Ai_core.Media.Url { url; _ } -> url
      | _ -> (
          match Ai_core.Media.inline asset with
          | Some (_, _, data_url) -> data_url
          | None ->
              failwith
                "OpenAI Chat requires inline media (bytes or base64); ref                  sources must be materialized first")
    in
    obj
      [
        ("type", str "video_url");
        ("video_url", obj [ ("url", str url) ]);
      ]
  else if starts "image/" then
    let url =
      match asset.source with
      | Ai_core.Media.Url { url; _ } -> url
      | _ -> (
          match Ai_core.Media.inline asset with
          | Some (_, _, data_url) -> data_url
          | None ->
              failwith
                "OpenAI Chat requires inline media (bytes or base64); ref                  sources must be materialized first")
    in
    obj
      [
        ("type", str "image_url");
        ("image_url", obj [ ("url", str url) ]);
      ]
  else
    failwith ("OpenAI Chat does not support media type " ^ media_type)

(* lowerUser: all-text content collapses to one string unless a
   cache marker forces text parts. *)
let lower_user_content marker parts =
  let text_only =
    List.for_all (function Ai_core.Content_part.Text _ -> true | _ -> false) parts
  in
  if text_only && marker = None then
    str
      (String.concat ""
         (List.map
            (function Ai_core.Content_part.Text text -> text | _ -> "")
            parts))
  else
    let marked = ref false in
    Message.Array
      (List.map
         (function
           | Ai_core.Content_part.Text text ->
               let fields =
                 [ ("type", str "text"); ("text", str text) ]
               in
               let fields =
                 match marker with
                 | Some cache_control when not !marked ->
                     marked := true;
                     fields @ [ ("cache_control", cache_control) ]
                 | _ -> fields
               in
               obj fields
           | Ai_core.Content_part.Media { asset; filename; _ } ->
               lower_media_part asset filename)
         parts)

(* shared.ts wrapSystemUpdate: XML-escaped wrapper. *)
let wrap_system_update text =
  let escape =
    String.concat ""
      (List.map
         (function
           | '&' -> "&amp;"
           | '<' -> "&lt;"
           | '>' -> "&gt;"
           | c -> String.make 1 c)
         (List.of_seq (String.to_seq text)))
  in
  "<system-update>\n" ^ escape ^ "\n</system-update>"

let lower_message ?(custom = []) ?(groq = false) = function
  | System text -> obj [ ("role", str "system"); ("content", str text) ]
  | System_update text ->
      obj [ ("role", str "user"); ("content", str (wrap_system_update text)) ]
  | User text -> obj [ ("role", str "user"); ("content", str text) ]
  | Assistant { text; reasoning; tool_calls; _ } ->
      let fields =
        [
          ("role", str "assistant");
          ( "content",
            if text = "" && tool_calls <> [] then Message.Null else str text );
        ]
      in
      let fields =
        opt_field
          (if groq then "reasoning" else "reasoning_content")
          (Option.map str reasoning)
          fields
      in
      let fields =
        if tool_calls = [] then fields
        else
          fields
          @ [
              ( "tool_calls",
                Message.Array
                  (List.map
                     (fun call ->
                       (* lowerToolCall: a call replays as the type
                          its tool is declared with now; custom
                          calls carry raw text (the saved @options
                          header is not in this layer, so toRaw
                          writes a fresh line when needed). *)
                       match List.assoc_opt call.name custom with
                       | Some custom ->
                           obj
                             [
                               ("id", str call.id);
                               ("type", str "custom");
                               ( "custom",
                                 obj
                                   [
                                     ("name", str call.name);
                                     ( "input",
                                       str
                                         (Ai_freeform.to_raw custom
                                            (json_of_message call.input)
                                            (native_header call.native)) );
                                   ] );
                             ]
                       | None ->
                           obj
                             [
                               ("id", str call.id);
                               ("type", str "function");
                               ( "function",
                                 obj
                                   [
                                     ("name", str call.name);
                                     ( "arguments",
                                       str (json_to_string call.input) );
                                   ] );
                             ])
                     tool_calls) );
            ]
      in
      obj fields
  | User_content parts ->
      obj [ ("role", str "user"); ("content", lower_user_content None parts) ]
  | Assistant_content parts ->
      if
        List.exists
          (function Ai_core.Content_part.Media _ -> true | _ -> false)
          parts
      then
        failwith
          "OpenAI Chat assistant messages only support text, reasoning, \
           and tool-call content for now"
      else
        obj
          [
            ("role", str "assistant");
            ( "content",
              str
                (String.concat ""
                   (List.filter_map
                      (function
                        | Ai_core.Content_part.Text text -> Some text
                        | _ -> None)
                      parts)) );
          ]
  | Assistant_compaction _ ->
      failwith
        "OpenAI Chat assistant messages only support text, reasoning, \
         and tool-call content for now"
  | Effort_update _ ->
      failwith "OpenAI Chat does not support effort updates"
  | Tool_result { id; content } ->
      obj
        [
          ("role", str "tool");
          ("tool_call_id", str id);
          ("content", str content);
        ]
  | Tool_result_content { id; content } ->
      (* lowerToolMessages: text joined with newlines in the tool
         message; media hoists into a following user message
         (lower_messages_cached), so the singular lowering is the
         tool message alone. *)
      let texts =
        List.filter_map
          (function Ai_core.Content_part.Text text -> Some text | _ -> None)
          content
      in
      obj
        [
          ("role", str "tool");
          ("tool_call_id", str id);
          ("content", str (String.concat "\n" texts));
        ]

(* Chat cache breakpoints belong on text content parts: a marked
   message's content becomes [{type:"text", text, cache_control}]. *)
let text_content text marker =
  match marker with
  | None -> str text
  | Some cache_control ->
      Message.Array
        [
          obj
            [
              ("type", str "text");
              ("text", str text);
              ("cache_control", cache_control);
            ];
        ]

let lower_message_cached ?(custom = []) ?(groq = false) marker = function
  | System text -> obj [ ("role", str "system"); ("content", text_content text marker) ]
  | System_update text ->
      obj
        [
          ("role", str "user");
          ("content", text_content (wrap_system_update text) marker);
        ]
  | User text -> obj [ ("role", str "user"); ("content", text_content text marker) ]
  | Assistant { text; reasoning; tool_calls; _ } ->
      let fields =
        [
          ("role", str "assistant");
          ( "content",
            if text = "" && tool_calls <> [] && marker = None then Message.Null
            else text_content text marker );
        ]
      in
      let fields =
        opt_field (if groq then "reasoning" else "reasoning_content")
          (Option.map str reasoning) fields
      in
      let fields =
        if tool_calls = [] then fields
        else
          fields
          @ [
              ( "tool_calls",
                Message.Array
                  (List.map
                     (fun call ->
                       (* lowerToolCall: a call replays as the type
                          its tool is declared with now; custom
                          calls carry raw text (the saved @options
                          header is not in this layer, so toRaw
                          writes a fresh line when needed). *)
                       match List.assoc_opt call.name custom with
                       | Some custom ->
                           obj
                             [
                               ("id", str call.id);
                               ("type", str "custom");
                               ( "custom",
                                 obj
                                   [
                                     ("name", str call.name);
                                     ( "input",
                                       str
                                         (Ai_freeform.to_raw custom
                                            (json_of_message call.input)
                                            (native_header call.native)) );
                                   ] );
                             ]
                       | None ->
                           obj
                             [
                               ("id", str call.id);
                               ("type", str "function");
                               ( "function",
                                 obj
                                   [
                                     ("name", str call.name);
                                     ( "arguments",
                                       str (json_to_string call.input) );
                                   ] );
                             ])
                     tool_calls) );
            ]
      in
      obj fields
  | User_content parts ->
      obj
        [ ("role", str "user"); ("content", lower_user_content marker parts) ]
  | Assistant_content _ as message -> lower_message ~custom message
  | Assistant_compaction _ as message -> lower_message ~custom message
  | Effort_update _ as message -> lower_message ~custom message
  | Tool_result { id; content } ->
      obj
        [
          ("role", str "tool");
          ("tool_call_id", str id);
          ("content", text_content content marker);
        ]
  | Tool_result_content _ as message ->
      (* The cache marker belongs to the tool-result part; with
         hoisted media it stays on the tool message text. *)
      let base = lower_message ~custom message in
      (match (marker, base) with
       | Some _, Message.Object fields ->
           obj
             (List.map
                (fun (key, value) ->
                  if key = "content" then
                    match value with
                    | Message.String content ->
                        (key, text_content content marker)
                    | other -> (key, other)
                  else (key, value))
                fields)
       | _ -> base)

(* lowerMessages: a tool result with media emits the tool message
   then a user message carrying the media parts. *)
let lower_messages_cached ?(custom = []) ?(groq = false) marker = function
  | Tool_result_content { content; _ } as message ->
      let media =
        List.filter
          (function Ai_core.Content_part.Media _ -> true | _ -> false)
          content
      in
      lower_message_cached ~custom ~groq marker message
      :: (if media = [] then []
          else
            [
              obj
                [
                  ("role", str "user");
                  ("content", lower_user_content None media);
                ];
            ])
  | message -> [ lower_message_cached ~custom ~groq marker message ]

let has_tool_history messages =
  List.exists
    (function
      | Tool_result _ | Tool_result_content _ -> true
      | Assistant { tool_calls; _ } -> tool_calls <> []
      | _ -> false)
    messages

let contains_sub haystack needle =
  let lh = String.length haystack and ln = String.length needle in
  let rec go i = i + ln <= lh && (String.sub haystack i ln = needle || go (i + 1)) in
  ln = 0 || go 0

(* detectMaxTokensField / detectSupportsStore / detectSupportsStrictMode
   from openai-chat.ts: provider id or baseURL decides. *)
let max_tokens_field request =
  let p = String.lowercase_ascii request.provider in
  let url = String.lowercase_ascii request.base_url in
  let hit providers urls =
    List.mem p providers || List.exists (contains_sub url) urls
  in
  if
    hit
      [ "deepseek"; "moonshotai"; "togetherai"; "zai"; "zai-coding-plan";
        "zhipuai"; "zhipuai-coding-plan"; "nvidia"; "cerebras"; "chutes";
        "cloudflare-ai-gateway"; "cloudflare-workers-ai"; "cohere" ]
      [ "deepseek.com"; "api.moonshot.ai"; "api.together."; "api.z.ai";
        "api.cohere.ai";
        "open.bigmodel.cn"; "integrate.api.nvidia.com"; "cerebras.ai";
        "llm.chutes.ai"; "gateway.ai.cloudflare.com"; "api.cloudflare.com" ]
  then "max_tokens"
  else "max_completion_tokens"

let supports_store request =
  let p = String.lowercase_ascii request.provider in
  let url = String.lowercase_ascii request.base_url in
  p = "openai" || p = "azure"
  || List.exists (contains_sub url)
       [ "api.openai.com"; ".openai.azure.com"; ".cognitiveservices.azure.com";
         ".services.ai.azure.com" ]

let supports_strict_mode request =
  let p = String.lowercase_ascii request.provider in
  let url = String.lowercase_ascii request.base_url in
  not
    (List.mem p
       [ "moonshotai"; "moonshotai-cn"; "togetherai"; "together";
         "cloudflare-ai-gateway"; "nvidia"; "zai"; "zai-coding-plan"; "alibaba";
         "cohere" ]
    || List.exists (contains_sub url)
         [ "api.moonshot."; "api.together."; "gateway.ai.cloudflare.com";
           "integrate.api.nvidia.com"; "api.z.ai"; "maas.aliyuncs.com"; "dashscope.aliyuncs.com";
           "api.cohere.ai" ])

module Cache = Ai_core.Cache_policy

let explicit_of_request request =
  match request.cache_explicit with
  | Some explicit -> explicit
  | None ->
      let provider = String.lowercase_ascii request.provider in
      let url = String.lowercase_ascii request.base_url in
      if provider = "digitalocean" || contains_sub url "inference.do-ai.run"
      then Cache.Explicit_all
      else if provider = "openrouter" || contains_sub url "openrouter.ai"
      then Cache.gateway_cache request.model
      else if
        provider = "alibaba"
        && String.length request.model >= 4
        && String.lowercase_ascii (String.sub request.model 0 4) = "qwen"
      then Cache.qwen
      else Cache.No_explicit

(* Leading System messages are the request system parts; the rest
   are conversation messages (later System = wrapped update). *)
let split_system messages =
  let rec go index system = function
    | System text :: rest -> go (index + 1) (text :: system) rest
    | rest -> (List.rev system, index, rest)
  in
  go 0 [] messages

let abstract_part kind : Cache.part = { kind; cache = None }

let abstract_message = function
  | System _ -> { Cache.role = "system"; content = [ abstract_part "text" ]; marker = false }
  | System_update _ -> { Cache.role = "user"; content = [ abstract_part "text" ]; marker = false }
  | User _ -> { Cache.role = "user"; content = [ abstract_part "text" ]; marker = false }
  | User_content parts ->
      {
        Cache.role = "user";
        content =
          List.map
            (function
              | Ai_core.Content_part.Text _ -> abstract_part "text"
              | Ai_core.Content_part.Media _ -> abstract_part "media")
            parts;
        marker = false;
      }
  | Assistant { text; reasoning; tool_calls; _ } ->
      {
        Cache.role = "assistant";
        content =
          (match reasoning with
           | Some _ -> [ abstract_part "reasoning" ]
           | None -> [])
          @ (if text <> "" then [ abstract_part "text" ] else [])
          @ List.map (fun _ -> abstract_part "tool-call") tool_calls;
        marker = false;
      }
  | Assistant_content parts ->
      {
        Cache.role = "assistant";
        content =
          List.map
            (function
              | Ai_core.Content_part.Text _ -> abstract_part "text"
              | Ai_core.Content_part.Media _ -> abstract_part "media")
            parts;
        marker = false;
      }
  | Assistant_compaction _ ->
      { Cache.role = "assistant"; content = [ abstract_part "compaction" ]; marker = false }
  | Effort_update _ ->
      { Cache.role = "system"; content = [ abstract_part "effort" ]; marker = false }
  | Tool_result _ | Tool_result_content _ ->
      { Cache.role = "tool"; content = [ abstract_part "tool-result" ]; marker = false }

(* applyCachePolicy over the simplified request; returned manual
   hints are addressed by original message index. *)
let cache_placement request : Cache.manual =
  let system, offset, rest = split_system request.messages in
  let manual =
    {
      request.cache_manual with
      message_hints =
        List.filter_map
          (fun ((index, part), hint) ->
            if index >= offset then Some ((index - offset, part), hint)
            else None)
          request.cache_manual.message_hints;
    }
  in
  let applied =
    Cache.apply
      (Cache.with_manual
         {
           Cache.tools =
             List.map
               (fun (tool : tool) -> Cache.Tool { name = tool.name; cache = None })
               request.tools;
           system = List.map (fun _ -> abstract_part "text") system;
           messages = List.map abstract_message rest;
           cache = request.cache;
           explicit = explicit_of_request request;
         }
         manual)
  in
  let placed = Cache.manual_of_applied applied in
  {
    placed with
    message_hints =
      List.map
        (fun ((index, part), hint) -> ((index + offset, part), hint))
        placed.message_hints;
  }

(* Marker decisions in lowering order: system + messages first
   (lowerMessages), then tools (fromRequest object order), sharing
   one 4-breakpoint budget. Returns (message markers by original
   index, tool markers). A marker is only spent on parts the
   lowering writes cache_control for (text / tool-result). *)
let cache_markers request =
  let explicit = explicit_of_request request in
  let writer =
    match request.cache_marker_writer with
    | Some writer -> writer
    | None -> explicit <> Cache.No_explicit
  in
  if not writer then ([], List.map (fun _ -> None) request.tools)
  else
    let placed = cache_placement request in
    let breakpoints = Cache.new_breakpoints () in
    let system, offset, _ = split_system request.messages in
    let message_markers =
      List.mapi
        (fun index message ->
          let hint =
            if index < offset then List.assoc_opt index placed.system_hints
            else
              (* text part index within the abstract message *)
              let part_index =
                match message with
                | Assistant { text; reasoning; _ } ->
                    if text = "" then None
                    else Some (if reasoning = None then 0 else 1)
                | System _ | System_update _ | User _ | Tool_result _
                | Tool_result_content _ ->
                    Some 0
                | Assistant_compaction _ | Effort_update _ -> None
                | Assistant_content parts | User_content parts ->
                    let rec first_text index = function
                      | [] -> None
                      | Ai_core.Content_part.Text _ :: _ -> Some index
                      | _ :: rest -> first_text (index + 1) rest
                    in
                    first_text 0 parts
              in
              Option.bind part_index (fun part ->
                  List.assoc_opt (index, part) placed.message_hints)
          in
          ignore system;
          (index, Cache.cache_control breakpoints hint))
        request.messages
    in
    let tool_markers =
      List.mapi
        (fun index _ ->
          Cache.cache_control breakpoints (List.assoc_opt index placed.tool_hints))
        request.tools
    in
    (message_markers, tool_markers)

let body request =
  let custom = custom_tools request.tools request.freeform_formats in
  let message_markers, tool_markers = cache_markers request in
  let fields =
    [
      ("model", str request.model);
      ( "messages",
        Message.Array
          (let lowered =
             List.mapi
               (fun index message ->
                 ( message,
                   lower_messages_cached ~custom ~groq:request.groq
                     (Option.join (List.assoc_opt index message_markers))
                     message ))
               request.messages
           in
           (* openai-chat.ts lowerMessages: a system update merges
              into the previous user turn (string concat or array
              append); otherwise it stands as its own user turn. *)
           List.fold_left
             (fun acc (message, items) ->
               match (message, items, List.rev acc) with
               | System_update _, [ item ], previous :: rest
                 when string_field "role" previous = Some "user" -> (
                   let update_text =
                     match field "content" item with
                     | Some (Message.String text) -> Some text
                     | Some (Message.Array [ part ]) ->
                         string_field "text" part
                     | _ -> None
                   in
                   match (update_text, field "content" previous) with
                   | Some text, Some (Message.String content) ->
                       let has_marker =
                         match field "content" item with
                         | Some (Message.Array _) -> true
                         | _ -> false
                       in
                       let merged =
                         if has_marker then
                           obj
                             [
                               ("role", str "user");
                               ( "content",
                                 Message.Array
                                   [
                                     obj
                                       [
                                         ("type", str "text");
                                         ("text", str content);
                                       ];
                                     (match field "content" item with
                                      | Some (Message.Array [ part ]) ->
                                          part
                                      | _ ->
                                          obj
                                            [
                                              ("type", str "text");
                                              ("text", str text);
                                            ]);
                                   ] );
                             ]
                         else
                           obj
                             [
                               ("role", str "user");
                               ("content", str (content ^ "\n" ^ text));
                             ]
                       in
                       List.rev rest @ [ merged ]
                   | Some text, Some (Message.Array parts) ->
                       let part =
                         match field "content" item with
                         | Some (Message.Array [ part ]) -> part
                         | _ ->
                             obj
                               [ ("type", str "text"); ("text", str text) ]
                       in
                       List.rev rest
                       @ [
                           obj
                             [
                               ("role", str "user");
                               ("content", Message.Array (parts @ [ part ]));
                             ];
                         ]
                   | _ -> acc @ items)
               | _ -> acc @ items)
             [] lowered) );
    ]
  in
  let fields =
    if request.tools = [] then
      if has_tool_history request.messages then
        fields @ [ ("tools", Message.Array []) ]
      else fields
    else
      fields
      @ [
          ( "tools",
            Message.Array
              (List.mapi
                 (fun index (tool : tool) ->
                   (* lowerTool: custom when freeform resolves,
                      else the JSON function tool. *)
                   let lowered =
                     match List.assoc_opt tool.name custom with
                     | Some custom ->
                         [
                           ("type", str "custom");
                           ( "custom",
                             obj
                               [
                                 ("name", str tool.name);
                                 ( "description",
                                   str
                                     (Ai_freeform.description
                                        {
                                          Ai_freeform.name = tool.name;
                                          description = tool.description;
                                          input_schema =
                                            json_of_message tool.input_schema;
                                          freeform = tool.freeform;
                                          native = tool.native <> None;
                                        }
                                        custom) );
                                 ( "format",
                                   match Ai_freeform.grammar custom with
                                   | Some (syntax, definition) ->
                                       obj
                                         [
                                           ("type", str "grammar");
                                           ( "grammar",
                                             obj
                                               [
                                                 ("syntax", str syntax);
                                                 ( "definition",
                                                   str definition );
                                               ] );
                                         ]
                                   | None ->
                                       obj [ ("type", str "text") ] );
                               ] );
                         ]
                     | None ->
                         [
                           ("type", str "function");
                           ( "function",
                             obj
                               ([
                                  ("name", str tool.name);
                                  ("description", str tool.description);
                                  ("parameters", tool.input_schema);
                                ]
                               @
                               if supports_strict_mode request && not request.groq then
                                 [ ("strict", Message.Bool false) ]
                               else []) );
                         ]
                   in
                   obj
                     (lowered
                     @
                     match List.nth_opt tool_markers index with
                     | Some (Some marker) -> [ ("cache_control", marker) ]
                     | _ -> []))
                 request.tools) );
        ]
  in
  (* A forced name must be one of the request's tools
     (empty-tool-choice.test.ts); auto/none/required without
     active tools are omitted below. *)
  (match request.tool_choice with
   | Some (Function name)
     when not
            (List.exists (fun (tool : tool) -> tool.name = name) request.tools)
     ->
       failwith
         (Printf.sprintf
            "Tool choice names %S, which is not one of the request's tools"
            name)
   | _ -> ());
  let fields =
    match (request.tools, request.tool_choice) with
    | [], _ | _, None -> fields
    | _, Some choice ->
        let value =
          match choice with
          | Auto -> str "auto"
          | None_choice -> str "none"
          | Required -> str "required"
          | Function name ->
              (* lowerToolChoice: custom when the tool goes out
                 custom. *)
              if List.mem_assoc name custom then
                obj
                  [
                    ("type", str "custom");
                    ("custom", obj [ ("name", str name) ]);
                  ]
              else
                obj
                  [
                    ("type", str "function");
                    ("function", obj [ ("name", str name) ]);
                  ]
        in
        fields @ [ ("tool_choice", value) ]
  in
  let fields = fields @ [ ("stream", Message.Bool true) ] in
  let fields =
    if request.stream_usage then
      fields
      @ [ ("stream_options", obj [ ("include_usage", Message.Bool true) ]) ]
    else fields
  in
  let fields =
    opt_field (max_tokens_field request)
      (Option.map (fun i -> Message.Int i) request.max_tokens)
      fields
  in
  let float_opt name value fields =
    opt_field name (Option.map (fun f -> Message.Float f) value) fields
  in
  let fields = float_opt "temperature" request.temperature fields in
  let fields = float_opt "top_p" request.top_p fields in
  let fields = float_opt "frequency_penalty" request.frequency_penalty fields in
  let fields = float_opt "presence_penalty" request.presence_penalty fields in
  let fields =
    opt_field "seed" (Option.map (fun i -> Message.Int i) request.seed) fields
  in
  let fields =
    opt_field "stop"
      (Option.map
         (fun stops -> Message.Array (List.map str stops))
         request.stop)
      fields
  in
  let fields =
    opt_field "reasoning_effort" (Option.map str request.reasoning_effort) fields
  in
  (* lowerOptions: store explicit false only where supported;
     prompt_cache_key only when caller proved affinity support;
     parallel_tool_calls only with active tools. *)
  let fields =
    if supports_store request then
      fields @ [ ("store", Message.Bool (Option.value request.store ~default:false)) ]
    else fields
  in
  let fields =
    opt_field "prompt_cache_key" (Option.map str request.prompt_cache_key) fields
  in
  let fields =
    fields
    @ Cache.openai_ttl_fields (explicit_of_request request) request.cache
  in
  let fields =
    opt_field "verbosity" (Option.map str request.verbosity) fields
  in
  let fields =
    opt_field "service_tier" (Option.map str request.service_tier) fields
  in
  let fields =
    if request.tools = [] then fields
    else
      opt_field "parallel_tool_calls"
        (Option.map (fun b -> Message.Bool b) request.parallel_tool_calls)
        fields
  in
  let fields =
    if not request.groq then fields
    else
      let gpt_oss = contains_sub (String.lowercase_ascii request.model) "gpt-oss" in
      let format =
        match request.reasoning_format with
        | Some _ as value -> value
        | None ->
            if request.include_reasoning <> None || gpt_oss then None
            else Some "parsed"
      in
      fields
      |> opt_field "reasoning_format" (Option.map str format)
      |> opt_field "include_reasoning"
           (Option.map (fun b -> Message.Bool b) request.include_reasoning)
      |> opt_field "user" (Option.map str request.user)
  in
  let fields =
    opt_field "metadata"
      (Option.map
         (fun pairs -> obj (List.map (fun (k, v) -> (k, str v)) pairs))
         request.metadata)
      fields
  in
  let fields =
    opt_field "safety_identifier" (Option.map str request.safety_identifier)
      fields
  in
  obj fields

(* --- error classification (provider-error.ts, full port in
   Provider_error; this keeps the flat error shape) --- *)

type error = {
  message : string;
  problem : string;
  status : int option;
  code : string option;
  (* AIError.retryAfterMs: only QuotaExceeded / RateLimit /
     Provider-internal reasons carry it (provider-error.ts). *)
  retry_after_ms : int option;
  (* AIError.reason retention (error-retention.test.ts): the complete
     provider event/response body verbatim, the HTTP context it
     arrived on, and the decode cause for malformed frames. *)
  body : string option;
  http : Provider_error.http_context option;
  cause : string option;
}

(* framing.ts decoder failure on a whole SSE body: InvalidOutput,
   the same settlement send_sse gives the streaming path. *)
let framing_error message =
  {
    message;
    problem = "invalid-output";
    status = None;
    code = None;
    retry_after_ms = None;
    body = None;
    http = None;
    cause = None;
  }

let contains_ci haystack needle =
  let h = String.lowercase_ascii haystack in
  let n = String.lowercase_ascii needle in
  let lh = String.length h and ln = String.length n in
  let rec go i =
    if i + ln > lh then false
    else if String.sub h i ln = n then true
    else go (i + 1)
  in
  ln = 0 || go 0

(* classifyProviderFailure with the full executor context: the raw
   response body, http status/headers (x-amzn-errortype,
   x-should-retry) and the parsed retry-after all feed the
   decision, as in executor.ts. Callers that only have a streamed
   error frame pass it as [raw_body]. *)
let classify ~message ?status ?code ?raw_body ?url ?headers ?retry_after_ms
    ?cause () =
  (* provider-codes.ts: reportedCode comes from the raw body alone;
     a caller-supplied code is display fallback, never a
     classification signal. *)
  let data = None in
  let http =
    match (status, headers) with
    | Some status, Some headers ->
        Some
          {
            Provider_error.url = Option.value url ~default:"";
            status;
            headers =
              List.map
                (fun (k, v) -> (String.lowercase_ascii k, v))
                headers;
          }
    | _ -> None
  in
  let reason =
    Provider_error.classify_provider_failure ~message ?status ?raw_body ?data
      ?http ?retry_after_ms ()
  in
  {
    message;
    problem = Provider_error.problem_of_reason reason;
    status;
    code = (match reason.code with Some _ -> reason.code | None -> code);
    retry_after_ms = reason.retry_after_ms;
    body = raw_body;
    http;
    cause;
  }

(* Attach the HTTP context a streamed error frame arrived on
   (executor withContext): status/headers/url join the retained
   body; a status the frame itself reported wins. *)
let with_http (e : error) ~url ~status ~headers =
  {
    e with
    http =
      Some
        {
          Provider_error.url;
          status;
          headers =
            List.map (fun (k, v) -> (String.lowercase_ascii k, v)) headers;
        };
    status = (match e.status with Some _ -> e.status | None -> Some status);
  }

(* --- stream parser --- *)

type tool_state = {
  mutable id : string option;
  mutable name : string option;
  input : Buffer.t;
  mutable started : bool;
  (* A custom call: input holds the JSON fragment re-encoded
     from the raw stream; it closes at finish. *)
  mutable custom : bool;
}

type parser = {
  metadata_key : string;
  (* OpenAIFreeform.tools(request) for this stream. *)
  custom_tools : (string * Ai_freeform.custom) list;
  require_finish_reason : bool;
  include_raw : bool;
  mutable text_open : bool;
  mutable reasoning_open : bool;
  mutable reasoning_text_observed : bool;
  mutable refused : bool;
  tools : (int, tool_state) Hashtbl.t;
  mutable latest_tool_index : int option;
  mutable next_tool_index : int;
  mutable usage : Turn.usage option;
  mutable finish : Turn.finish_details option;
  mutable finished : bool;
}

let create_parser ?(metadata_key = "openai") ?(require_finish_reason = true)
    ?(include_raw = false) ?(custom_tools = []) () =
  {
    metadata_key;
    custom_tools;
    require_finish_reason;
    include_raw;
    text_open = false;
    reasoning_open = false;
    reasoning_text_observed = false;
    refused = false;
    tools = Hashtbl.create 4;
    latest_tool_index = None;
    next_tool_index = 0;
    usage = None;
    finish = None;
    finished = false;
  }

let map_finish_reason = function
  | "stop" | "end" -> Ok Turn.Stop
  | "length" | "model_context_window_exceeded" -> Ok Turn.Length
  | "content_filter" | "sensitive" -> Ok Turn.Content_filter
  | "function_call" | "tool_calls" -> Ok Turn.Tool_calls
  | "error" ->
      Error
        {
          message = "Provider reported an error (finish_reason: error)";
          problem = "unknown";
          status = None;
          code = None; retry_after_ms = None; body = None; http = None; cause = None;
        }
  | "network_error" ->
      Error
        {
          message =
            "Provider reported a network error (finish_reason: network_error)";
          problem = "internal";
          status = None;
          code = None; retry_after_ms = None; body = None; http = None; cause = None;
        }
  | _ -> Ok Turn.Unknown

let sum_tokens values =
  let present = List.filter_map (fun v -> v) values in
  match present with
  | [] -> None
  | _ -> Some (List.fold_left ( +. ) 0. present)

let map_usage usage_json =
  match usage_json with
  | None | Some Message.Null -> None
  | Some usage ->
      let input = float_field "prompt_tokens" usage in
      let completion = float_field "completion_tokens" usage in
      let details name = field name usage in
      let cached =
        match details "prompt_tokens_details" with
        | Some d -> (
            match float_field "cached_tokens" d with
            | Some _ as v -> v
            | None -> float_field "prompt_cache_hit_tokens" usage)
        | None -> float_field "prompt_cache_hit_tokens" usage
      in
      let cached =
        match cached with
        | Some _ -> cached
        | None -> (
            match float_field "cached_tokens" usage with
            | Some _ as v -> v
            | None -> float_field "cache_read_input_tokens" usage)
      in
      let cache_write =
        match details "prompt_tokens_details" with
        | Some d -> (
            match float_field "cache_write_tokens" d with
            | Some _ as v -> v
            | None -> float_field "cache_created_input_tokens" usage)
        | None -> float_field "cache_created_input_tokens" usage
      in
      let reasoning =
        match details "completion_tokens_details" with
        | Some d -> (
            match float_field "reasoning_tokens" d with
            | Some _ as v -> v
            | None -> float_field "reasoning_tokens" usage)
        | None -> float_field "reasoning_tokens" usage
      in
      let total = float_field "total_tokens" usage in
      let output =
        match (completion, reasoning, total) with
        | Some c, Some r, Some t
          when Some t = sum_tokens [ input; completion; reasoning ] ->
            Some (c +. r)
        | _ -> completion
      in
      let non_cached =
        match input with
        | None -> None
        | Some i ->
            Some
              (max 0.
                 (i
                  -. Option.value (sum_tokens [ cached; cache_write ])
                       ~default:0.))
      in
      let cost_usd, cost_source =
        Turn.reported_billing ~cost:(float_field "cost" usage)
          ~copilot_nano_aiu:
            (Option.bind (field "copilot_usage" usage)
               (float_field "total_nano_aiu"))
      in
      Some
        {
          Turn.empty_usage with
          inputTokens = input;
          outputTokens = output;
          nonCachedInputTokens = non_cached;
          cacheReadInputTokens = cached;
          cacheWriteInputTokens = cache_write;
          reasoningTokens = reasoning;
          totalTokens =
            (match total with
             | Some _ -> total
             | None -> sum_tokens [ input; output ]);
          cost_usd;
          cost_source;
        }

let reasoning_delta delta =
  let pick name =
    match string_field name delta with
    | Some text when text <> "" -> Some (name, text)
    | _ -> None
  in
  match pick "reasoning_content" with
  | Some _ as v -> v
  | None -> (
      match pick "reasoning" with
      | Some _ as v -> v
      | None -> pick "reasoning_text")

(* openai-chat.ts detailText: reasoning_details text/summary win
   over the scalar field; Kimi bare summary is hidden when scalar
   reasoning text was observed (it duplicates reasoning_content). *)
let reasoning_detail_text delta ~hide_summary =
  match field "reasoning_details" delta with
  | Some (Message.Array items) ->
      let texts =
        List.filter_map
          (fun item ->
            match string_field "type" item with
            | Some "reasoning.text" -> string_field "text" item
            | Some "reasoning.summary" -> string_field "summary" item
            | Some "summary" when not hide_summary ->
                string_field "summary" item
            | _ -> None)
          items
        |> List.filter (fun text -> text <> "")
      in
      if texts = [] then None else Some (String.concat "" texts)
  | _ -> None

let finish_tool_events parser tool =
  let id = Option.value tool.id ~default:"" in
  let name = Option.value tool.name ~default:"" in
  (* OpenAIFreeform.close: a custom call's JSON fragment closes
     (stream_end delta), then settle parses the raw text; the
     @options header lands in native metadata. A line that isn't
     a JSON object stays raw and fails as malformed input. *)
  let close_events, raw, native =
    if not tool.custom then ([], Buffer.contents tool.input, None)
    else
      let custom = List.assoc_opt name parser.custom_tools in
      let field =
        match custom with
        | Some custom -> custom.Ai_freeform.field
        | None -> "input"
      in
      let streamed =
        match Json.parse (Buffer.contents tool.input ^ Ai_freeform.stream_end) with
        | Ok value -> (
            match Json.find field value with
            | Some (Json.String text) -> Some text
            | _ -> None)
        | Error _ -> None
      in
      let parsed =
        Ai_freeform.parse custom (Option.value streamed ~default:"")
      in
      let native =
        Option.map
          (fun header ->
            [ (parser.metadata_key, obj [ ("header", str header) ]) ])
          parsed.Ai_freeform.header
      in
      ( [
          Turn.Tool_input_delta
            {
              id;
              name;
              namespace = None;
              text = Ai_freeform.stream_end;
            };
        ],
        parsed.Ai_freeform.input,
        native )
  in
  (* ToolStream.finish: strict final parse, malformed local input
     is a tool-input-error event. *)
  let state =
    Ai_tool_stream.start Ai_tool_stream.empty "0" ~id ~name ~input:raw ()
  in
  match Ai_tool_stream.finish ~adapter:"openai-chat" state "0" () with
  | Error _ ->
      close_events
      @ [
          Turn.Tool_input_end { id; name; namespace = None; native };
          Turn.Tool_input_error { id; name; namespace = None; raw };
        ]
  | Ok (_, events) ->
      close_events
      @ List.map
        (function
          | Ai_tool_stream.Input_end { id; name } ->
              Turn.Tool_input_end { id; name; namespace = None; native }
          | Ai_tool_stream.Input_error { id; name; raw } ->
              Turn.Tool_input_error { id; name; namespace = None; raw }
          | Ai_tool_stream.Call { id; name; input; provider_executed } ->
              Turn.Tool_call
                {
                  id;
                  name;
                  namespace = None;
                  input =
                    (let rec convert = function
                       | Json.Null -> Message.Null
                       | Json.Bool value -> Message.Bool value
                       | Json.Number text -> (
                           match int_of_string_opt text with
                           | Some value -> Message.Int value
                           | None -> (
                               match float_of_string_opt text with
                               | Some value -> Message.Float value
                               | None -> Message.String text))
                       | Json.String value -> Message.String value
                       | Json.Array values ->
                           Message.Array (List.map convert values)
                       | Json.Object fields ->
                           Message.Object
                             (List.map
                                (fun (k, v) -> (k, convert v))
                                fields)
                     in
                     convert input);
                  providerExecuted =
                    (if provider_executed then Some true else None);
                  native;
                }
          | Ai_tool_stream.Input_start { id; name } ->
              Turn.Tool_input_start
                {
                  id;
                  name;
                  namespace = None;
                  providerExecuted = None;
                  native = None;
                }
          | Ai_tool_stream.Input_delta { id; name; text; _ } ->
              Turn.Tool_input_delta { id; name; namespace = None; text })
        events

let sorted_tools parser =
  Hashtbl.fold (fun index tool acc -> (index, tool) :: acc) parser.tools []
  |> List.sort (fun (a, _) (b, _) -> compare a b)
  |> List.map snd

let finish_events parser =
  if parser.finish = None && parser.require_finish_reason then
    Error
      {
        message = "OpenAI Chat stream ended without finish_reason";
        problem = "incomplete-stream";
        status = None;
        code = None; retry_after_ms = None; body = None; http = None; cause = None;
      }
  else if
    (* openai-chat.ts: pending tools (missing id/name) are an error
       at finish, except length/content-filter truncation, which
       drops every tool call unconfirmed. *)
    (match parser.finish with
     | Some { Turn.reason = Turn.Length | Turn.Content_filter; _ } -> false
     | _ -> true)
    && List.exists
         (fun tool -> tool.id = None || tool.name = None)
         (sorted_tools parser)
  then
    Error
      {
        message = "OpenAI Chat tool call delta is missing id or name";
        problem = "invalid-output";
        status = None;
        code = None; retry_after_ms = None; body = None; http = None; cause = None;
      }
  else begin
    let events = ref [] in
    let push e = events := e :: !events in
    let incomplete_tools =
      match parser.finish with
      | Some { Turn.reason = Turn.Length | Turn.Content_filter; _ } -> true
      | _ -> false
    in
    let tools = if incomplete_tools then [] else sorted_tools parser in
    let has_tool_calls = tools <> [] in
    if parser.reasoning_open then begin
      push
        (Turn.Reasoning_end
           { id = "reasoning-0"; text = None; native = None });
      parser.reasoning_open <- false
    end;
    List.iter (fun tool -> List.iter push (finish_tool_events parser tool)) tools;
    Hashtbl.clear parser.tools;
    if parser.text_open then begin
      push (Turn.Text_end { id = "text-0"; text = None; native = None });
      parser.text_open <- false
    end;
    let finish =
      match parser.finish with
      | Some f ->
          if f.reason = Turn.Stop && has_tool_calls then
            { f with reason = Turn.Tool_calls }
          else f
      | None ->
          {
            Turn.reason =
              (if has_tool_calls then Turn.Tool_calls else Turn.Stop);
            detail = None;
            raw = None;
          }
    in
    let finish =
      if parser.refused && finish.reason = Turn.Stop then
        { finish with reason = Turn.Content_filter; raw = Some "refusal" }
      else finish
    in
    push
      (Turn.Finish { finish; usage = parser.usage; native = None });
    parser.finished <- true;
    Ok (List.rev !events)
  end

let step_inner parser payload =
  if payload = "[DONE]" then finish_events parser
  else
    match Stream.Json.parse_opt payload with
    | None ->
        Error
          {
            message = "Invalid openai-chat stream event";
            problem = "unknown";
            status = None;
            code = None; retry_after_ms = None; body = None; http = None; cause = None;
          }
    | Some json -> (
        match field "error" json with
        | Some (Message.Object _ as error_json) ->
            let message =
              Option.value (string_field "message" error_json) ~default:""
            in
            let code, status =
              match field "code" error_json with
              | Some (Message.String c) -> (Some c, None)
              | Some (Message.Int i) -> (None, Some i)
              | Some (Message.Float f) -> (None, Some (int_of_float f))
              | _ -> (None, None)
            in
            Error (classify ~message ?status ?code ~raw_body:payload ())
        | Some Message.Null | None -> (
            let choice =
              match field "choices" json with
              | Some (Message.Array (first :: _)) -> Some first
              | _ -> None
            in
            let usage =
              match map_usage (field "usage" json) with
              | Some _ as u -> u
              | None -> (
                  match choice with
                  | Some c -> map_usage (field "usage" c)
                  | None -> None)
            in
            (match usage with
             | Some _ -> parser.usage <- usage
             | None -> ());
            let had_finish = parser.finish <> None in
            let raw_finish =
              Option.bind choice (fun c -> string_field "finish_reason" c)
            in
            let finish_result =
              match raw_finish with
              | None -> Ok ()
              | Some raw -> (
                  match map_finish_reason raw with
                  | Error e -> Error e
                  | Ok reason ->
                      if parser.finish = None then
                        parser.finish <-
                          Some
                            {
                              Turn.reason;
                              detail = None;
                              raw =
                                Some
                                  (Option.value
                                     (Option.bind choice (fun c ->
                                          string_field "native_finish_reason" c))
                                     ~default:raw);
                            };
                      Ok ())
            in
            match finish_result with
            | Error e -> Error e
            | Ok () ->
                let events = ref [] in
                let push e = events := e :: !events in
                let delta =
                  Option.bind choice (fun c -> field "delta" c)
                  |> Option.value ~default:(Message.Object [])
                in
                (match
                   let scalar = reasoning_delta delta in
                   let observed =
                     parser.reasoning_text_observed || scalar <> None
                   in
                   parser.reasoning_text_observed <- observed;
                   match
                     reasoning_detail_text delta ~hide_summary:observed
                   with
                   | Some _ as detail -> detail
                   | None -> Option.map snd scalar
                 with
                 | Some text ->
                     if not parser.reasoning_open then begin
                       push
                         (Turn.Reasoning_start
                            { id = "reasoning-0"; native = None });
                       parser.reasoning_open <- true
                     end;
                     push
                       (Turn.Reasoning_delta
                          { id = "reasoning-0"; text; native = None })
                 | None -> ());
                (match string_field "content" delta with
                 | Some text when text <> "" ->
                     if not parser.text_open then begin
                       push
                         (Turn.Text_start { id = "text-0"; native = None });
                       parser.text_open <- true
                     end;
                     push
                       (Turn.Text_delta
                          { id = "text-0"; text; native = None })
                 | _ -> ());
                (match string_field "refusal" delta with
                 | Some text when text <> "" ->
                     if not parser.text_open then begin
                       push
                         (Turn.Text_start { id = "text-0"; native = None });
                       parser.text_open <- true
                     end;
                     push
                       (Turn.Text_delta
                          { id = "text-0"; text; native = None });
                     parser.refused <- true
                 | _ -> ());
                let tool_deltas =
                  match field "tool_calls" delta with
                  | Some (Message.Array items) -> items
                  | _ -> []
                in
                if
                  had_finish
                  && List.exists
                       (fun tool_json ->
                         (match string_field "id" tool_json with
                          | Some id -> id <> ""
                          | None -> false)
                         || (match
                               Option.bind (field "function" tool_json)
                                 (string_field "name")
                             with
                             | Some name -> name <> ""
                             | None -> false)
                         || (match
                               Option.bind (field "function" tool_json)
                                 (string_field "arguments")
                             with
                             | Some args -> args <> ""
                             | None -> false)
                         || (match
                               Option.bind (field "custom" tool_json)
                                 (string_field "input")
                             with
                             | Some input -> input <> ""
                             | None -> false))
                       tool_deltas
                then
                  Error
                    {
                      message =
                        "OpenAI Chat received content after the finish reason";
                      problem = "invalid-output";
                      status = None;
                      code = None;
                      retry_after_ms = None;
                      body = Some payload;
                      http = None;
                      cause = None;
                    }
                else begin
                List.iteri
                  (fun position tool_json ->
                    let index =
                      match int_field "index" tool_json with
                      | Some i -> i
                      | None ->
                          (* toolIndexByID: durable identity first,
                             then batch position / latest; a new id
                             landing on a different call's slot opens
                             a fresh index. *)
                          let incoming_id =
                            match string_field "id" tool_json with
                            | Some id when id <> "" -> Some id
                            | _ -> None
                          in
                          let matched =
                            Option.bind incoming_id (fun id ->
                                Hashtbl.fold
                                  (fun idx tool acc ->
                                    match acc with
                                    | Some _ -> acc
                                    | None ->
                                        if tool.id = Some id then Some idx
                                        else None)
                                  parser.tools None)
                          in
                          (match matched with
                           | Some idx -> idx
                           | None ->
                               let fallback =
                                 if List.length tool_deltas > 1 then position
                                 else
                                   Option.value parser.latest_tool_index
                                     ~default:position
                               in
                               (match
                                  ( incoming_id,
                                    Hashtbl.find_opt parser.tools fallback )
                                with
                                | Some id, Some existing
                                  when existing.id <> None
                                       && existing.id <> Some id ->
                                    parser.next_tool_index
                                | _ -> fallback))
                    in
                    parser.latest_tool_index <- Some index;
                    parser.next_tool_index <-
                      max parser.next_tool_index (index + 1);
                    let tool =
                      match Hashtbl.find_opt parser.tools index with
                      | Some t -> t
                      | None ->
                          let t =
                            {
                              id = None;
                              name = None;
                              input = Buffer.create 64;
                              started = false;
                              custom = false;
                            }
                          in
                          Hashtbl.replace parser.tools index t;
                          t
                    in
                    (match string_field "id" tool_json with
                     | Some id when id <> "" ->
                         if tool.id = None then tool.id <- Some id
                     | _ -> ());
                    let function_json =
                      Option.value (field "function" tool_json)
                        ~default:(Message.Object [])
                    in
                    let custom_json = field "custom" tool_json in
                    (match
                       (match string_field "name" function_json with
                        | Some _ as name -> name
                        | None ->
                            Option.bind custom_json (string_field "name"))
                     with
                     | Some name when name <> "" ->
                         if tool.name = None then tool.name <- Some name
                     | _ -> ());
                    (* Custom calls stream raw text; re-encode it
                       as JSON arguments for the call's field
                       (streamStart on opening, streamDelta
                       after). *)
                    let fragment =
                      match custom_json with
                      | Some custom_json ->
                          let raw =
                            Option.value
                              (string_field "input" custom_json)
                              ~default:""
                          in
                          if tool.custom then Ai_freeform.stream_delta raw
                          else begin
                            tool.custom <- true;
                            Ai_freeform.stream_start
                              (Option.bind tool.name (fun name ->
                                   List.assoc_opt name parser.custom_tools))
                              raw
                          end
                      | None ->
                          Option.value
                            (string_field "arguments" function_json)
                            ~default:""
                    in
                    (match (tool.id, tool.name) with
                     | Some id, Some name ->
                         if not tool.started then begin
                           tool.started <- true;
                           push
                             (Turn.Tool_input_start
                                {
                                  id;
                                  name;
                                  namespace = None;
                                  providerExecuted = None;
                                  native = None;
                                })
                         end;
                         if fragment <> "" then begin
                           Buffer.add_string tool.input fragment;
                           push
                             (Turn.Tool_input_delta
                                {
                                  id;
                                  name;
                                  namespace = None;
                                  text = fragment;
                                })
                         end
                     | _ -> Buffer.add_string tool.input fragment))
                  tool_deltas;
                Ok (List.rev !events)
                end)
        | Some _ ->
            Error
              {
                message = "Invalid openai-chat stream event";
                problem = "invalid-output";
                status = None;
                code = None; retry_after_ms = None; body = Some payload; http = None; cause = None;
              })

(* Parse a whole SSE body (framing.sseWithDone) into neutral events. *)
let step parser payload =
  Turn.with_raw parser.include_raw payload (step_inner parser payload)

let parse_sse ?metadata_key ?require_finish_reason ?include_raw
    ?custom_tools body =
  try (
  let parser =
    create_parser ?metadata_key ?require_finish_reason ?include_raw
      ?custom_tools ()
  in
  let payloads = Stream.parse_all ~include_done:true body in
  let rec go acc = function
    | [] ->
        if parser.finished then Ok (List.rev acc)
        else
          (match finish_events parser with
           | Ok events -> Ok (List.rev acc @ events)
           | Error e -> Error e)
    | payload :: rest -> (
        match step parser payload with
        | Ok events -> go (List.rev_append events acc) rest
        | Error e -> Error e)
  in
  go [] payloads
  ) with Stream.Framing_error message -> Error (framing_error message)

end

module Provider_anthropic = struct
(* Anthropic Messages protocol adapter, aligned with opencode
   packages/ai/src/protocols/anthropic-messages.ts (adapter id
   "anthropic-messages", DEFAULT_BASE_URL, PATH, DEFAULT_MAX_TOKENS,
   request lowering, SSE event state machine, finish/usage mapping,
   anthropic-version and interleaved-thinking beta headers). *)

let adapter = "anthropic-messages"
let default_base_url = "https://api.anthropic.com/v1"
let path = "/messages"
let default_max_tokens = 32_000
let min_thinking_budget = 1_024

let headers =
  [
    ("anthropic-version", "2023-06-01");
    ("anthropic-beta", "interleaved-thinking-2025-05-14");
  ]

type tool = Provider_openai.tool

type part = Ai_core.Content_part.t

type message =
  | System_update of string
  | Tools_update of {
      add : tool list;
      remove : string list;
      text : string option;
    }
  | User of string
  | User_content of part list
  | Assistant of {
      text : string;
      thinking : string option;
      signature : string option;
      tool_calls : Provider_openai.tool_call list;
    }
  | Tool_result of { id : string; content : string; is_error : bool }
  | Tool_result_content of {
      id : string;
      content : part list;
      is_error : bool;
    }
  | Assistant_content of part list
  (* Hosted server tools (anthropic-messages.ts lowerServerToolCall/
     lowerServerToolResult): provider-executed call + typed result
     blocks stay inside the assistant message, payload round-trips
     verbatim from native[metadataKey].result. *)
  | Assistant_hosted of {
      calls : Provider_openai.tool_call list;
      results : (string * string * Message.json) list;
      (* id, name, payload *)
    }
  | Assistant_compaction of {
      provider : string;
      text : string option;
    }
  | Effort_update of string option

type tool_choice = Auto | Any | None_choice | Tool of string

type thinking =
  | Adaptive
  | Enabled of int (* budget_tokens *)
  | Disabled

type request = {
  provider : string;
  model : string;
  system : string list;
  messages : message list;
  tools : tool list;
  tool_choice : tool_choice option;
  max_tokens : int option;
  temperature : float option;
  top_p : float option;
  top_k : int option;
  stop_sequences : string list option;
  thinking : thinking option;
  (* native.thinking verbatim (between_tools / block_binding /
     display); wins over [thinking] when present. *)
  native_thinking : Message.json option;
  (* capabilities.reasoning.blockBinding override; None detects
     from the model id (Claude >= 5.1). *)
  block_binding_capability : bool option;
  (* native.contextManagement verbatim -> context_management. *)
  native_context_management : Message.json option;
  metadata : Message.json option;
  service_tier : string option;
  output_effort : string option;
  (* native options passthrough (anthropic-messages.ts Options):
     speed/container/inference_geo/cache_control/output format. *)
  speed : string option;
  container : Message.json option;
  inference_geo : string option;
  cache_control : Message.json option;
  output_format : Message.json option;
  (* capabilities.systemUpdates override; None detects from
     model id (Opus 4.8+ / Claude 5+). *)
  system_updates : bool option;
  tool_updates : string list;
  cache_auto : bool;
  (* LLMRequest.cache / explicit / manual CacheHints; explicit
     defaults to the protocol capability (explicit: true), so
     gateway routes pass gatewayCache(model) here. *)
  cache : Ai_core.Cache_policy.policy option;
  cache_explicit : Ai_core.Cache_policy.explicit option;
  cache_manual : Ai_core.Cache_policy.manual;
}

let default_request ?(provider = "anthropic") ~model messages =
  {
    provider;
    model;
    system = [];
    messages;
    tools = [];
    tool_choice = None;
    max_tokens = None;
    temperature = None;
    top_p = None;
    top_k = None;
    stop_sequences = None;
    thinking = None;
    native_thinking = None;
    block_binding_capability = None;
    native_context_management = None;
    metadata = None;
    service_tier = None;
    output_effort = None;
    speed = None;
    container = None;
    inference_geo = None;
    cache_control = None;
    output_format = None;
    system_updates = None;
    tool_updates = [];
    cache_auto = true;
    cache = None;
    cache_explicit = None;
    cache_manual = Ai_core.Cache_policy.empty_manual;
  }

let obj = Provider_openai.obj
let opt_field = Provider_openai.opt_field
let str = Provider_openai.str
let field = Provider_openai.field
let string_field = Provider_openai.string_field
let float_field = Provider_openai.float_field
let int_field = Provider_openai.int_field

let text_block text = obj [ ("type", str "text"); ("text", str text) ]


(* lowerMedia (anthropic-messages.ts). *)
let lower_media_part (asset : Ai_core.Media.asset) filename =
  let media_type = Mime.essence asset.media_type in
  let starts prefix =
    String.length media_type >= String.length prefix
    && String.sub media_type 0 (String.length prefix) = prefix
  in
  let source () =
    match asset.source with
    | Ai_core.Media.Url { url; _ } ->
        obj [ ("type", str "url"); ("url", str url) ]
    | Ai_core.Media.Ref { id; _ } ->
        obj [ ("type", str "file"); ("file_id", str id) ]
    | _ -> (
        match Ai_core.Media.inline asset with
        | Some (inline_type, data, _) ->
            obj
              [
                ("type", str "base64");
                ("media_type", str inline_type);
                ("data", str data);
              ]
        | None ->
            failwith
              "Anthropic Messages requires inline media (bytes or base64);                ref sources must be materialized first")
  in
  if starts "video/" then
    obj [ ("type", str "video"); ("source", source ()) ]
  else if starts "image/" then
    obj [ ("type", str "image"); ("source", source ()) ]
  else if media_type = "application/pdf" || media_type = "text/plain" then
    let document_source =
      if media_type = "text/plain" then
        match Ai_core.Media.inline asset with
        | Some (_, data, _) ->
            obj
              [
                ("type", str "text");
                ("media_type", str "text/plain");
                ("data", str (Mime.base64_decode data));
              ]
        | None ->
            failwith
              "Anthropic Messages requires inline media (bytes or base64);                url sources must be materialized first"
      else source ()
    in
    obj
      ([ ("type", str "document"); ("source", document_source) ]
      @
      match filename with
      | Some filename -> [ ("title", str filename) ]
      | None -> [])
  else
    failwith ("Anthropic Messages does not support media type " ^ media_type)

let lower_content_block = function
  | Ai_core.Content_part.Text text -> text_block text
  | Ai_core.Content_part.Media { asset; filename; _ } ->
      lower_media_part asset filename

let with_marker marker block =
  match (marker, block) with
  | Some marker, Message.Object fields ->
      Message.Object (fields @ [ ("cache_control", marker) ])
  | _ -> block

(* scrubToolCallID: Anthropic tool ids allow [a-zA-Z0-9_-] only. *)
let scrub_tool_call_id id =
  String.map
    (fun c ->
      if
        (c >= 'a' && c <= 'z')
        || (c >= 'A' && c <= 'Z')
        || (c >= '0' && c <= '9')
        || c = '_' || c = '-'
      then c
      else '_')
    id

let lower_message ?(provider = "anthropic") = function
  | System_update text ->
      obj
        [
          ("role", str "system");
          ( "content",
            Message.Array
              [
                obj
                  [
                    ("type", str "text");
                    ("text", str text);
                    ("cache_control", Message.Null);
                  ];
              ] );
        ]
  | Tools_update { add; remove; text } ->
      obj
        [
          ("role", str "system");
          ( "content",
            Message.Array
              (List.map
                 (fun (tool : tool) ->
                   obj
                     [
                       ("type", str "tool_addition");
                       ( "tool",
                         obj
                           [
                             ("type", str "tool_definition");
                             ( "definition",
                               obj
                                 [
                                   ("name", str tool.name);
                                   ("description", str tool.description);
                                   ("input_schema", tool.input_schema);
                                 ] );
                           ] );
                     ])
                 add
              @ List.map
                  (fun name ->
                    obj
                      [
                        ("type", str "tool_removal");
                        ( "tool",
                          obj
                            [
                              ("type", str "tool_reference");
                              ("name", str name);
                            ] );
                      ])
                  remove
              @ (match text with
                 | Some text ->
                     [
                       obj
                         [
                           ("type", str "text");
                           ("text", str text);
                           ("cache_control", Message.Null);
                         ];
                     ]
                 | None -> [])) );
        ]
  | User text ->
      obj
        [
          ("role", str "user");
          ("content", Message.Array [ text_block text ]);
        ]
  | Assistant { text; thinking; signature; tool_calls } ->
      let blocks = ref [] in
      (match thinking with
       | Some thinking_text ->
           blocks :=
             obj
               [
                 ("type", str "thinking");
                 ("thinking", str thinking_text);
                 ("signature", str (Option.value signature ~default:""));
               ]
             :: !blocks
       | None -> ());
      if text <> "" then blocks := text_block text :: !blocks;
      List.iter
        (fun (call : Provider_openai.tool_call) ->
          blocks :=
            obj
              [
                ("type", str "tool_use");
                ("id", str (scrub_tool_call_id call.id));
                ("name", str call.name);
                ("input", call.input);
              ]
            :: !blocks)
        tool_calls;
      obj
        [
          ("role", str "assistant");
          ("content", Message.Array (List.rev !blocks));
        ]
  | User_content parts ->
      obj
        [
          ("role", str "user");
          ("content", Message.Array (List.map lower_content_block parts));
        ]
  | Assistant_content parts ->
      if
        List.exists
          (function Ai_core.Content_part.Media _ -> true | _ -> false)
          parts
      then
        failwith
          "Anthropic Messages assistant messages only support text, \
           reasoning, and tool-call content for now"
      else
        obj
          [
            ("role", str "assistant");
            ( "content",
              Message.Array
                (List.filter_map
                   (function
                     | Ai_core.Content_part.Text text
                       when String.trim text <> "" ->
                         Some (text_block text)
                     | _ -> None)
                   parts) );
          ]
  | Assistant_hosted { calls; results } ->
      let result_type name =
        match name with
        | "web_search" -> "web_search_tool_result"
        | "code_execution" -> "code_execution_tool_result"
        | "web_fetch" -> "web_fetch_tool_result"
        | other ->
            failwith
              (Printf.sprintf
                 "Anthropic Messages does not know how to round-trip \
                  server tool result for %s"
                 other)
      in
      obj
        [
          ("role", str "assistant");
          ( "content",
            Message.Array
              (List.map
                 (fun (call : Provider_openai.tool_call) ->
                   obj
                     [
                       ("type", str "server_tool_use");
                       ("id", str (scrub_tool_call_id call.id));
                       ("name", str call.name);
                       ("input", call.input);
                     ])
                 calls
              @ List.map
                  (fun (id, name, payload) ->
                    obj
                      [
                        ("type", str (result_type name));
                        ("tool_use_id", str (scrub_tool_call_id id));
                        ("content", payload);
                      ])
                  results) );
        ]
  | Assistant_compaction { provider = part_provider; text } ->
      (* anthropic-messages.ts: a compaction block replays only
         to its originating provider and API, with its text. *)
      (match text with
       | Some text when part_provider = provider ->
           obj
             [ ("role", str "assistant");
               ( "content",
                 Message.Array
                   [ obj
                       [ ("type", str "compaction");
                         ("content", str text) ] ] ) ]
       | _ ->
           failwith
             "Compaction state must be replayed to its originating \
              provider and API")
  | Effort_update effort ->
      (* anthropic-messages.ts effort marker: native system message
         with empty content and output_config; unset effort is the
         default "high". *)
      obj
        [
          ("role", str "system");
          ("content", Message.Array []);
          ( "output_config",
            obj
              [
                ( "effort",
                  str (Option.value effort ~default:"high") );
              ] );
        ]
  | Tool_result { id; content; is_error } ->
      let block =
        [
          ("type", str "tool_result");
          ("tool_use_id", str (scrub_tool_call_id id));
          ("content", str content);
        ]
      in
      let block =
        if is_error then block @ [ ("is_error", Message.Bool true) ]
        else block
      in
      obj
        [
          ("role", str "user");
          ("content", Message.Array [ obj block ]);
        ]
  | Tool_result_content { id; content; is_error } ->
      let block =
        [
          ("type", str "tool_result");
          ("tool_use_id", str (scrub_tool_call_id id));
          ( "content",
            Message.Array (List.map lower_content_block content) );
        ]
      in
      let block =
        if is_error then block @ [ ("is_error", Message.Bool true) ]
        else block
      in
      obj
        [
          ("role", str "user");
          ("content", Message.Array [ obj block ]);
        ]

(* Marker lookup by abstract part index: reasoning parts never
   carry cache_control in the lowering, text/tool-call/tool-result
   do (anthropic-messages.ts lowerMessages). *)
let lower_message_cached ?provider marker_of = function
  | (System_update _ | Tools_update _) as message ->
      lower_message ?provider message
  | User text ->
      let block = text_block text in
      let block =
        match marker_of 0 with
        | Some marker ->
            (match block with
             | Message.Object fields ->
                 Message.Object (fields @ [ ("cache_control", marker) ])
             | other -> other)
        | None -> block
      in
      obj [ ("role", str "user"); ("content", Message.Array [ block ]) ]
  | User_content parts ->
      obj
        [
          ("role", str "user");
          ( "content",
            Message.Array
              (List.mapi
                 (fun index part ->
                   with_marker (marker_of index) (lower_content_block part))
                 parts) );
        ]
  | Assistant_content _ as message -> lower_message ?provider message
  | Assistant_hosted _ as message -> lower_message ?provider message
  | Assistant_compaction _ as message -> lower_message ?provider message
  | Effort_update _ as message -> lower_message ?provider message
  | Assistant { text; thinking; signature; tool_calls } ->
      let blocks = ref [] in
      let part = ref 0 in
      (match thinking with
       | Some thinking_text ->
           blocks :=
             obj
               [
                 ("type", str "thinking");
                 ("thinking", str thinking_text);
                 ("signature", str (Option.value signature ~default:""));
               ]
             :: !blocks;
           incr part
       | None -> ());
      if text <> "" then begin
        let block = text_block text in
        let block =
          match marker_of !part with
          | Some marker ->
              (match block with
               | Message.Object fields ->
                   Message.Object (fields @ [ ("cache_control", marker) ])
               | other -> other)
          | None -> block
        in
        blocks := block :: !blocks;
        incr part
      end;
      List.iter
        (fun (call : Provider_openai.tool_call) ->
          let fields =
            [
              ("type", str "tool_use");
              ("id", str (scrub_tool_call_id call.id));
              ("name", str call.name);
              ("input", call.input);
            ]
          in
          let fields =
            match marker_of !part with
            | Some marker -> fields @ [ ("cache_control", marker) ]
            | None -> fields
          in
          blocks := obj fields :: !blocks;
          incr part)
        tool_calls;
      obj
        [
          ("role", str "assistant");
          ("content", Message.Array (List.rev !blocks));
        ]
  | Tool_result { id; content; is_error } ->
      let block =
        [
          ("type", str "tool_result");
          ("tool_use_id", str (scrub_tool_call_id id));
          ("content", str content);
        ]
      in
      let block =
        if is_error then block @ [ ("is_error", Message.Bool true) ] else block
      in
      let block =
        match marker_of 0 with
        | Some marker -> block @ [ ("cache_control", marker) ]
        | None -> block
      in
      obj
        [
          ("role", str "user");
          ("content", Message.Array [ obj block ]);
        ]
  | Tool_result_content { id; content; is_error } ->
      let block =
        [
          ("type", str "tool_result");
          ("tool_use_id", str (scrub_tool_call_id id));
          ( "content",
            Message.Array (List.map lower_content_block content) );
        ]
      in
      let block =
        if is_error then block @ [ ("is_error", Message.Bool true) ]
        else block
      in
      let block =
        match marker_of 0 with
        | Some marker -> block @ [ ("cache_control", marker) ]
        | None -> block
      in
      obj
        [
          ("role", str "user");
          ("content", Message.Array [ obj block ]);
        ]

let fit_thinking_budget budget max_tokens =
  (* ProviderShared.fitThinkingBudget with MIN_THINKING_BUDGET:
     budget at or below half the output limit passes through
     unchanged (including 0/-1/small values); above it, cap at
     max(minimum, floor(max_tokens / 2)). *)
  if float_of_int budget <= float_of_int max_tokens /. 2. then budget
  else max min_thinking_budget (max_tokens / 2)

module Cache = Ai_core.Cache_policy

let explicit_of_request request =
  Option.value request.cache_explicit ~default:Cache.Explicit_all

let policy_of_request request =
  match request.cache with
  | Some _ as policy -> policy
  | None -> if request.cache_auto then None else Some Cache.None_policy

let abstract_part kind : Cache.part = { kind; cache = None }

let abstract_message = function
  | User _ ->
      { Cache.role = "user"; content = [ abstract_part "text" ]; marker = false }
  | User_content parts ->
      {
        Cache.role = "user";
        content =
          List.map
            (function
              | Ai_core.Content_part.Text _ -> abstract_part "text"
              | Ai_core.Content_part.Media _ -> abstract_part "media")
            parts;
        marker = false;
      }
  | Assistant { text; thinking; tool_calls; _ } ->
      {
        Cache.role = "assistant";
        content =
          (match thinking with
           | Some _ -> [ abstract_part "reasoning" ]
           | None -> [])
          @ (if text <> "" then [ abstract_part "text" ] else [])
          @ List.map (fun _ -> abstract_part "tool-call") tool_calls;
        marker = false;
      }
  | Assistant_content parts ->
      {
        Cache.role = "assistant";
        content =
          List.map
            (function
              | Ai_core.Content_part.Text _ -> abstract_part "text"
              | Ai_core.Content_part.Media _ -> abstract_part "media")
            parts;
        marker = false;
      }
  | Assistant_hosted { calls; results } ->
      {
        Cache.role = "assistant";
        content =
          List.map (fun _ -> abstract_part "tool-call") calls
          @ List.map (fun _ -> abstract_part "tool-result") results;
        marker = false;
      }
  | Assistant_compaction _ ->
      { Cache.role = "assistant";
        content = [ abstract_part "compaction" ];
        marker = false }
  | Effort_update _ ->
      { Cache.role = "system"; content = []; marker = true }
  | System_update _ | Tools_update _ ->
      { Cache.role = "system"; content = [ abstract_part "text" ]; marker = false }
  | Tool_result _ | Tool_result_content _ ->
      {
        Cache.role = "tool";
        content = [ abstract_part "tool-result" ];
        marker = false;
      }

(* applyCachePolicy; system indices address the non-empty system
   parts, message indices the request messages. *)
let cache_placement request : Cache.manual =
  let system_parts = List.filter (fun s -> s <> "") request.system in
  Cache.manual_of_applied
    (Cache.apply
       (Cache.with_manual
          {
            Cache.tools =
              List.map
                (fun (tool : tool) ->
                  Cache.Tool { name = tool.name; cache = None })
                request.tools;
            system = List.map (fun _ -> abstract_part "text") system_parts;
            messages = List.map abstract_message request.messages;
            cache = policy_of_request request;
            explicit = explicit_of_request request;
          }
          request.cache_manual))

(* Spend the 4-breakpoint budget in invalidation order
   tools -> system -> messages (fromRequest). *)
let cache_markers request =
  let placed = cache_placement request in
  let breakpoints = Cache.new_breakpoints () in
  let tool_markers =
    List.mapi
      (fun index _ ->
        Cache.cache_control breakpoints (List.assoc_opt index placed.tool_hints))
      request.tools
  in
  let system_parts = List.filter (fun s -> s <> "") request.system in
  let system_markers =
    List.mapi
      (fun index _ ->
        Cache.cache_control breakpoints (List.assoc_opt index placed.system_hints))
      system_parts
  in
  let message_markers =
    List.mapi
      (fun message_index message ->
        let kinds =
          (abstract_message message).Cache.content
          |> List.map (fun (part : Cache.part) -> part.kind)
        in
        List.mapi
          (fun part_index kind ->
            if kind = "reasoning" then None
            else
              Cache.cache_control breakpoints
                (List.assoc_opt (message_index, part_index) placed.message_hints))
          kinds)
      request.messages
  in
  (tool_markers, system_markers, message_markers)

(* claude-model.ts supportsThinkingBlockBinding:
   capabilities.reasoning.blockBinding ?? claudeAtLeast(id, 5, 1)
   (snapshot dates are not minor versions). *)
let supports_thinking_block_binding ?capability model =
  match capability with
  | Some value -> value
  | None -> (
      match Effort_updates.claude_version model with
      | Some (_, major, minor) -> major > 5 || (major = 5 && minor >= 1)
      | None -> false)

let thinking_binding_beta = "thinking-binding-controls-2026-08-01"

(* applyThinkingBindingDefault + fitThinking (anthropic-messages.ts):
   explicit native thinking is preserved, gaining the drop_block
   default binding on supported models unless thinking is off
   (disabled / between_tools). *)
let thinking_json request max_tokens =
  let base =
    match request.native_thinking with
    | Some _ as native -> native
    | None -> (
        match request.thinking with
        | None -> None
        | Some Adaptive -> Some (obj [ ("type", str "adaptive") ])
        | Some Disabled -> Some (obj [ ("type", str "disabled") ])
        | Some (Enabled budget) ->
            Some
              (obj
                 [
                   ("type", str "enabled");
                   ( "budget_tokens",
                     Message.Int (fit_thinking_budget budget max_tokens) );
                 ]))
  in
  let base =
    match base with
    | Some (Message.Object fields)
      when string_field "type" (Message.Object fields) = Some "enabled" -> (
        match int_field "budget_tokens" (Message.Object fields) with
        | Some budget ->
            Some
              (obj
                 (List.map
                    (fun (name, value) ->
                      if name = "budget_tokens" then
                        (name, Message.Int (fit_thinking_budget budget max_tokens))
                      else (name, value))
                    fields))
        | None -> base)
    | other -> other
  in
  let is_off =
    match base with
    | Some json ->
        List.mem (string_field "type" json) [ Some "disabled"; Some "between_tools" ]
    | None -> false
  in
  if
    is_off
    || not
         (supports_thinking_block_binding
            ?capability:request.block_binding_capability request.model)
  then base
  else
    let fields =
      match base with
      | Some (Message.Object fields) -> fields
      | _ -> [ ("type", str "adaptive") ]
    in
    let binding =
      match List.assoc_opt "block_binding" fields with
      | Some (Message.Object existing) ->
          obj
            (List.filter
               (fun (name, _) -> name <> "prefix_mismatch_behavior")
               existing
            @ [
                ( "prefix_mismatch_behavior",
                  Option.value
                    (List.assoc_opt "prefix_mismatch_behavior" existing)
                    ~default:(str "drop_block") );
              ])
      | _ ->
          obj [ ("prefix_mismatch_behavior", str "drop_block") ]
    in
    Some
      (obj
         (List.filter (fun (name, _) -> name <> "block_binding") fields
         @ [ ("block_binding", binding) ]))

(* requiredBetaHeaders (anthropic-messages.ts): interleaved always;
   compact when context_management edits or a compaction block is
   replayed; mid-conversation output config; inline tools; speed;
   thinking binding. Existing caller betas stay first, deduped. *)
let required_betas ?existing body =
  let betas = ref [ "interleaved-thinking-2025-05-14" ] in
  let messages =
    match field "messages" body with
    | Some (Message.Array messages) -> messages
    | _ -> []
  in
  let has_block type_ =
    List.exists
      (function
        | Message.Object fields -> (
            match List.assoc_opt "content" fields with
            | Some (Message.Array blocks) ->
                List.exists
                  (function
                    | Message.Object block ->
                        string_field "type" (Message.Object block) = Some type_
                    | _ -> false)
                  blocks
            | _ -> false)
        | _ -> false)
      messages
  in
  let requests_compaction =
    match field "context_management" body with
    | Some management -> (
        match field "edits" management with
        | Some (Message.Array (_ :: _)) -> true
        | _ -> false)
    | None -> false
  in
  if requests_compaction || has_block "compaction" then
    betas := !betas @ [ "compact-2026-01-12" ];
  if
    List.exists
      (function
        | Message.Object fields ->
            List.assoc_opt "role" fields = Some (str "system")
            && List.mem_assoc "output_config" fields
        | _ -> false)
      messages
  then betas := !betas @ [ "mid-conversation-output-config-2026-07-01" ];
  if
    List.exists
      (function
        | Message.Object fields ->
            List.assoc_opt "role" fields = Some (str "system")
            && (match List.assoc_opt "content" fields with
                | Some (Message.Array blocks) ->
                    List.exists
                      (function
                        | Message.Object block ->
                            List.mem
                              (string_field "type" (Message.Object block))
                              [ Some "tool_addition"; Some "tool_removal" ]
                        | _ -> false)
                      blocks
                | _ -> false)
        | _ -> false)
      messages
  then
    betas := !betas @ [ "inline-tools-2026-09-15" ];
  if field "speed" body <> None then
    betas := !betas @ [ "fast-mode-2026-02-01" ];
  (match field "thinking" body with
  | Some thinking
    when not
           (List.mem (string_field "type" thinking)
              [ Some "disabled"; Some "between_tools" ])
         && field "block_binding" thinking <> None ->
      betas := !betas @ [ thinking_binding_beta ]
  | _ -> ());
  let existing =
    match existing with
    | None -> []
    | Some header ->
        String.split_on_char ',' header
        |> List.map String.trim
        |> List.filter (fun s -> s <> "")
  in
  let seen = ref [] in
  List.filter
    (fun beta ->
      if List.mem beta !seen then false
      else (
        seen := beta :: !seen;
        true))
    (existing @ !betas)
  |> String.concat ","

let body request =
  let max_tokens = Option.value request.max_tokens ~default:default_max_tokens in
  let tool_markers, system_markers, message_markers = cache_markers request in
  let fields = [ ("model", str request.model) ] in
  let system_parts = List.filter (fun s -> s <> "") request.system in
  let fields =
    if system_parts = [] then fields
    else
      fields
      @ [
          ( "system",
            Message.Array
              (List.mapi
                 (fun i text ->
                   let block = text_block text in
                   match List.nth_opt system_markers i with
                   | Some (Some marker) -> (
                       match block with
                       | Message.Object fields ->
                           Message.Object
                             (fields @ [ ("cache_control", marker) ])
                       | other -> other)
                   | _ -> block)
                 system_parts) );
        ]
  in
  (* anthropic-messages.ts lowerMessages: system/tool updates
     are held until they can release natively (supported model
     and last non-system turn is user/tool-result or a paused
     server-tool assistant) before the next assistant or at the
     end; otherwise they append wrapped to the user turn. *)
  let supports_native =
    match request.system_updates with
    | Some value -> value
    | None -> (
        let model = String.lowercase_ascii request.model in
        let contains needle =
          let lh = String.length model and ln = String.length needle in
          let rec go i =
            i + ln <= lh && (String.sub model i ln = needle || go (i + 1))
          in
          go 0
        in
        contains "claude-opus-4-8" || contains "claude-opus-4.8"
        || contains "claude-5" || contains "-5-" || contains "opus-5"
        || contains "sonnet-5" || contains "haiku-5" || contains "fable-5")
  in
  let messages =
    let out = ref [] in
    let held = ref [] in
    let accepts_native () =
      match
        List.find_opt
          (function
            | Message.Object fields ->
                List.assoc_opt "role" fields <> Some (str "system")
            | _ -> false)
          (List.rev !out)
      with
      | Some (Message.Object fields) ->
          List.assoc_opt "role" fields = Some (str "user")
          || (List.assoc_opt "role" fields = Some (str "assistant")
              &&
              match List.assoc_opt "content" fields with
              | Some (Message.Array blocks) -> (
                  match List.rev blocks with
                  | Message.Object last :: _ ->
                      string_field "type" (Message.Object last)
                      = Some "server_tool_use"
                  | _ -> false)
              | _ -> false)
      | _ -> false
    in
    let append_wrapped text =
      let block = text_block (Provider_openai.wrap_system_update text) in
      match List.rev !out with
      | Message.Object fields :: rest
        when List.assoc_opt "role" fields = Some (str "user") ->
          let content =
            match List.assoc_opt "content" fields with
            | Some (Message.Array blocks) -> blocks @ [ block ]
            | _ -> [ block ]
          in
          out :=
            List.rev rest
            @ [
                obj
                  [
                    ("role", str "user");
                    ("content", Message.Array content);
                  ];
              ]
      | _ ->
          out :=
            !out
            @ [
                obj
                  [
                    ("role", str "user");
                    ("content", Message.Array [ block ]);
                  ];
              ]
    in
    let release_held () =
      let pending = List.rev !held in
      held := [];
      List.iter
        (fun message ->
          match message with
          | System_update text ->
              if supports_native && accepts_native () then
                out := !out @ [ lower_message ~provider:request.provider message ]
              else append_wrapped text
          | Tools_update { text; _ } ->
              if supports_native && accepts_native () then
                out := !out @ [ lower_message ~provider:request.provider message ]
              else
                Option.iter append_wrapped text
          | _ -> ())
        pending
    in
    List.iteri
      (fun index message ->
        match message with
        | System_update _ | Tools_update _ -> held := message :: !held
        | Assistant _ | Assistant_content _ | Assistant_hosted _
        | Assistant_compaction _ ->
            release_held ();
            out :=
              !out
              @ [
                  lower_message_cached ~provider:request.provider
                    (fun part ->
                      match List.nth_opt message_markers index with
                      | Some markers ->
                          Option.join (List.nth_opt markers part)
                      | None -> None)
                    message;
                ]
        | _ ->
            out :=
              !out
              @ [
                  lower_message_cached ~provider:request.provider
                    (fun part ->
                      match List.nth_opt message_markers index with
                      | Some markers ->
                          Option.join (List.nth_opt markers part)
                      | None -> None)
                    message;
                ])
      request.messages;
    release_held ();
    !out
  in
  let fields = fields @ [ ("messages", Message.Array messages) ] in
  let fields =
    if request.tools = [] then fields
    else
      fields
      @ [
          ( "tools",
            Message.Array
              (List.mapi
                 (fun i (tool : tool) ->
                   let fields =
                     [
                       ("name", str tool.name);
                       ("description", str tool.description);
                       ("input_schema", tool.input_schema);
                     ]
                   in
                   let fields =
                     match List.nth_opt tool_markers i with
                     | Some (Some marker) ->
                         fields @ [ ("cache_control", marker) ]
                     | _ -> fields
                   in
                   obj fields)
                 request.tools) );
        ]
  in
  let adds_tools =
    List.exists
      (function Tools_update { add = _ :: _; _ } -> true | _ -> false)
      request.messages
  in
  let fields =
    match (request.tools, request.tool_choice) with
    | [], _ when not adds_tools -> fields
    | _, None -> fields
    | _, Some choice ->
        let value =
          match choice with
          | Auto -> obj [ ("type", str "auto") ]
          | Any -> obj [ ("type", str "any") ]
          | None_choice -> obj [ ("type", str "none") ]
          | Tool name -> obj [ ("type", str "tool"); ("name", str name) ]
        in
        fields @ [ ("tool_choice", value) ]
  in
  let fields =
    fields
    @ [
        ("stream", Message.Bool true);
        ("max_tokens", Message.Int max_tokens);
      ]
  in
  let opt name value fields =
    Provider_openai.opt_field name value fields
  in
  let fields =
    opt "temperature"
      (Option.map (fun f -> Message.Float f) request.temperature)
      fields
  in
  let fields =
    opt "top_p" (Option.map (fun f -> Message.Float f) request.top_p) fields
  in
  let fields =
    opt "top_k" (Option.map (fun i -> Message.Int i) request.top_k) fields
  in
  let fields =
    opt "stop_sequences"
      (Option.map
         (fun stops -> Message.Array (List.map str stops))
         request.stop_sequences)
      fields
  in
  let fields =
    match thinking_json request max_tokens with
    | None -> fields
    | Some thinking -> fields @ [ ("thinking", thinking) ]
  in
  let fields =
    opt "context_management"
      (Option.map
         (fun management ->
           (* ContextManagement schema: compact_20260112 edits,
              trigger >= 50000, pauseAfterCompaction renames,
              unknown fields drop. *)
           let edits =
             match field "edits" management with
             | Some (Message.Array edits) ->
                 List.map
                   (fun edit ->
                     if string_field "type" edit <> Some "compact_20260112"
                     then
                       failwith
                         "Anthropic contextManagement edit type must be \
                          compact_20260112";
                     (match field "trigger" edit with
                      | Some trigger ->
                          if string_field "type" trigger
                             <> Some "input_tokens"
                          then
                            failwith
                              "Anthropic contextManagement trigger type \
                               must be input_tokens";
                          (match int_field "value" trigger with
                           | Some value when value >= 50_000 -> ()
                           | _ ->
                               failwith
                                 "Anthropic contextManagement trigger \
                                  value must be at least 50000")
                      | None -> ());
                     obj
                       ([ ("type", str "compact_20260112") ]
                       @ opt_field "trigger" (field "trigger" edit) []
                       @ opt_field "pause_after_compaction"
                           (match field "pauseAfterCompaction" edit with
                            | Some _ as value -> value
                            | None -> field "pause_after_compaction" edit)
                           []
                       @ opt_field "instructions"
                           (field "instructions" edit) []))
                   edits
             | _ ->
                 failwith "Anthropic contextManagement requires edits"
           in
           obj [ ("edits", Message.Array edits) ])
         request.native_context_management)
      fields
  in
  let fields =
    opt "output_config"
      (if request.output_effort = None && request.output_format = None
       then None
       else
         Some
           (obj
              (opt_field "effort"
                 (Option.map str request.output_effort) []
              @ opt_field "format" request.output_format [])))
      fields
  in
  let fields = opt "cache_control" request.cache_control fields in
  let fields = opt "container" request.container fields in
  let fields =
    opt "inference_geo" (Option.map str request.inference_geo) fields
  in
  let fields = opt "metadata" request.metadata fields in
  let fields =
    opt "service_tier" (Option.map str request.service_tier) fields
  in
  let fields = opt "speed" (Option.map str request.speed) fields in
  obj fields

(* --- finish / usage mapping --- *)

let map_finish_reason = function
  | Some ("end_turn" | "stop_sequence" | "pause_turn") -> Turn.Stop
  | Some ("max_tokens" | "model_context_window_exceeded") -> Turn.Length
  | Some "tool_use" -> Turn.Tool_calls
  | Some "refusal" -> Turn.Content_filter
  | _ -> Turn.Unknown

let sum_tokens = Provider_openai.sum_tokens

let map_usage usage_json =
  match usage_json with
  | None -> None
  | Some usage ->
      let iterations =
        match field "iterations" usage with
        | Some (Message.Array (_ :: _ as items)) -> items
        | _ -> [ usage ]
      in
      let sum name =
        sum_tokens (List.map (float_field name) iterations)
      in
      let non_cached = sum "input_tokens" in
      let cache_read = sum "cache_read_input_tokens" in
      let cache_write = sum "cache_creation_input_tokens" in
      let input = sum_tokens [ non_cached; cache_read; cache_write ] in
      let output = sum "output_tokens" in
      let reasoning =
        sum_tokens
          (List.map
             (fun item ->
               match field "output_tokens_details" item with
               | Some details -> float_field "thinking_tokens" details
               | None -> None)
             iterations)
      in
      let cost_usd, cost_source =
        Turn.reported_billing ~cost:(float_field "cost" usage)
          ~copilot_nano_aiu:
            (Option.bind (field "copilot_usage" usage)
               (float_field "total_nano_aiu"))
      in
      let context_tokens =
        match
          List.find_opt
            (fun item ->
              List.mem (string_field "type" item)
                [ Some "message"; Some "fallback_message" ])
            (List.rev iterations)
        with
        | Some item ->
            sum_tokens
              [
                float_field "input_tokens" item;
                float_field "cache_read_input_tokens" item;
                float_field "cache_creation_input_tokens" item;
              ]
        | None -> None
      in
      Some
        ({
           contextTokens = context_tokens;
          inputTokens = input;
          outputTokens = output;
          nonCachedInputTokens = non_cached;
          cacheReadInputTokens = cache_read;
          cacheWriteInputTokens = cache_write;
          reasoningTokens = reasoning;
          totalTokens = sum_tokens [ input; output ];
           cost_usd;
           cost_source;
         }
          : Turn.usage)

let merge_usage (left : Turn.usage option) (right : Turn.usage option) =
  match (left, right) with
  | None, r -> r
  | l, None -> l
  | Some l, Some r ->
      let pick a b = match b with Some _ -> b | None -> a in
      let non_cached = pick l.nonCachedInputTokens r.nonCachedInputTokens in
      let cache_read = pick l.cacheReadInputTokens r.cacheReadInputTokens in
      let cache_write =
        pick l.cacheWriteInputTokens r.cacheWriteInputTokens
      in
      let input = sum_tokens [ non_cached; cache_read; cache_write ] in
      let output = pick l.outputTokens r.outputTokens in
      Some
        ({
           inputTokens = input;
           outputTokens = output;
           contextTokens = pick l.contextTokens r.contextTokens;
          nonCachedInputTokens = non_cached;
          cacheReadInputTokens = cache_read;
          cacheWriteInputTokens = cache_write;
          reasoningTokens = pick l.reasoningTokens r.reasoningTokens;
          totalTokens = sum_tokens [ input; output ];
          cost_usd = pick l.cost_usd r.cost_usd;
           cost_source = pick l.cost_source r.cost_source;
         }
          : Turn.usage)

(* --- stream parser --- *)

type block_kind =
  | Text_block
  | Thinking_block
  | Tool_block
  | Compaction_block
  | Other_block

type tool_state = {
  id : string;
  name : string;
  provider_executed : bool;
  input : Buffer.t;
}

type parser = {
  metadata_key : string;
  include_raw : bool;
  compactions : (int, string option) Hashtbl.t;
  blocks : (int, block_kind) Hashtbl.t;
  tools : (int, tool_state) Hashtbl.t;
  signatures : (int, string * bool) Hashtbl.t;
  mutable usage : Turn.usage option;
  mutable pending_finish : Turn.finish_details option;
  mutable finished : bool;
}

let create_parser ?(metadata_key = "anthropic") ?(include_raw = false) () =
  {
    metadata_key;
    include_raw;
    compactions = Hashtbl.create 4;
    blocks = Hashtbl.create 4;
    tools = Hashtbl.create 4;
    signatures = Hashtbl.create 4;
    usage = None;
    pending_finish = None;
    finished = false;
  }

let native_signature parser signature =
  Some
    [
      ( parser.metadata_key,
        obj [ ("signature", str signature) ] );
    ]

let native_redacted parser data =
  Some [ (parser.metadata_key, obj [ ("redactedData", str data) ]) ]

let error_of_event ?raw json =
  let error_json =
    Option.value (field "error" json) ~default:(Message.Object [])
  in
  (* error-retention.test.ts: a malformed error frame (message not
     a string) is InvalidOutput, raw body retained. *)
  if
    match field "message" error_json with
    | Some (Message.String _) | None -> false
    | Some _ -> true
  then
    {
      Provider_openai.message = "Invalid anthropic/messages stream event";
      problem = "invalid-output";
      status = None;
      code = None;
      retry_after_ms = None;
      body = raw;
      http = None;
      cause = Some "error.message: expected string";
    }
  else
  let non_empty = function Some "" -> None | other -> other in
  let type_ = non_empty (string_field "type" error_json) in
  let message = non_empty (string_field "message" error_json) in
  let text =
    match (type_, message) with
    | Some t, Some m -> t ^ ": " ^ m
    | None, Some m -> m
    | Some t, None -> t
    | None, None -> "Anthropic Messages stream error"
  in
  Provider_openai.classify ~message:text ?code:type_
    ~raw_body:(Option.value raw ~default:(Provider_openai.json_to_string json)) ()

let finish_tool_events tool =
  let raw = Buffer.contents tool.input in
  let parsed =
    if String.trim raw = "" then Some (Message.Object [])
    else Stream.Json.parse_opt raw
  in
  let call =
    match parsed with
    | Some input ->
        Turn.Tool_call
          {
            id = tool.id;
            name = tool.name;
            namespace = None;
            input;
            providerExecuted =
              (if tool.provider_executed then Some true else None);
            native = None;
          }
    | None ->
        Turn.Tool_input_error
          { id = tool.id; name = tool.name; namespace = None; raw }
  in
  [
    Turn.Tool_input_end
      {
        id = tool.id;
        name = tool.name;
        namespace = None;
        native = None;
      };
    call;
  ]

let sse_events =
  [
    "message";
    "message_start";
    "message_delta";
    "message_stop";
    "content_block_start";
    "content_block_delta";
    "content_block_stop";
    "ping";
    "error";
  ]

let step_inner parser payload =
  match Stream.Json.parse_opt payload with
  | None ->
      Error
        {
          Provider_openai.message =
            "Invalid anthropic/messages stream event";
          problem = "unknown";
          status = None;
          code = None; retry_after_ms = None; body = None; http = None; cause = None;
        }
  | Some json -> (
      let type_ = Option.value (string_field "type" json) ~default:"" in
      (* withUntypedFrames: an untyped frame carrying a non-null
         error decodes as type="error". *)
      let type_ =
        if
          type_ = ""
          && (match field "error" json with
              | Some Message.Null | None -> false
              | Some _ -> true)
        then "error"
        else type_
      in
      if not (List.mem type_ sse_events) then Ok []
      else
        match type_ with
        | "ping" | "message" -> Ok []
        | "error" -> Error (error_of_event ~raw:payload json)
        | "message_start" ->
            let usage =
              match field "message" json with
              | Some message -> map_usage (field "usage" message)
              | None -> None
            in
            parser.usage <- merge_usage parser.usage usage;
            Ok []
        | "content_block_start" -> (
            let index = Option.value (int_field "index" json) ~default:0 in
            let block =
              Option.value (field "content_block" json)
                ~default:(Message.Object [])
            in
            match string_field "type" block with
            | Some ("tool_use" | "server_tool_use" as block_type) -> (
                match string_field "id" block with
                | None ->
                    Error
                      {
                        Provider_openai.message =
                          Printf.sprintf
                            "Anthropic tool_use missing id at index %d"
                            index;
                        problem = "unknown";
                        status = None;
                        code = None; retry_after_ms = None; body = None; http = None; cause = None;
                      }
                | Some id ->
                    let name =
                      Option.value (string_field "name" block) ~default:""
                    in
                    let provider_executed = block_type = "server_tool_use" in
                    let tool =
                      {
                        id;
                        name;
                        provider_executed;
                        input = Buffer.create 64;
                      }
                    in
                    (match field "input" block with
                     | Some (Message.Object (_ :: _) as input) ->
                         Buffer.add_string tool.input
                           (Provider_openai.json_to_string input)
                     | Some (Message.Object []) | None -> ()
                     | Some input ->
                         Buffer.add_string tool.input
                           (Provider_openai.json_to_string input));
                    Hashtbl.replace parser.tools index tool;
                    Hashtbl.replace parser.blocks index Tool_block;
                    Ok
                      [
                        Turn.Tool_input_start
                          {
                            id;
                            name;
                            namespace = None;
                            providerExecuted =
                              (if provider_executed then Some true
                               else None);
                            native = None;
                          };
                      ])
            | Some "text" ->
                Hashtbl.replace parser.blocks index Text_block;
                let id = Printf.sprintf "text-%d" index in
                let text =
                  Option.value (string_field "text" block) ~default:""
                in
                let events =
                  [ Turn.Text_start { id; native = None } ]
                in
                let events =
                  if text <> "" then
                    events
                    @ [ Turn.Text_delta { id; text; native = None } ]
                  else events
                in
                Ok events
            | Some "thinking" ->
                Hashtbl.replace parser.blocks index Thinking_block;
                let id = Printf.sprintf "reasoning-%d" index in
                let signature = string_field "signature" block in
                (match signature with
                 | Some s -> Hashtbl.replace parser.signatures index (s, false)
                 | None -> ());
                let native =
                  Option.bind signature (native_signature parser)
                in
                let thinking =
                  Option.value (string_field "thinking" block) ~default:""
                in
                let events =
                  [ Turn.Reasoning_start { id; native } ]
                in
                let events =
                  if thinking <> "" then
                    events
                    @ [
                        Turn.Reasoning_delta
                          { id; text = thinking; native };
                      ]
                  else events
                in
                Ok events
            | Some "compaction" ->
                Hashtbl.replace parser.blocks index Compaction_block;
                let content =
                  match field "content" block with
                  | Some (Message.String text) -> Some text
                  | _ -> None
                in
                Hashtbl.replace parser.compactions index content;
                Ok []
            | Some "redacted_thinking" ->
                Hashtbl.replace parser.blocks index Thinking_block;
                let data =
                  Option.value (string_field "data" block) ~default:""
                in
                Ok
                  [
                    Turn.Reasoning_start
                      {
                        id = Printf.sprintf "reasoning-%d" index;
                        native = native_redacted parser data;
                      };
                  ]
            | Some
                ( "web_search_tool_result" | "code_execution_tool_result"
                | "web_fetch_tool_result" as result_type ) ->
                let name =
                  match result_type with
                  | "web_search_tool_result" -> "web_search"
                  | "code_execution_tool_result" -> "code_execution"
                  | _ -> "web_fetch"
                in
                let content =
                  Option.value (field "content" block) ~default:Message.Null
                in
                let is_error =
                  match field "type" content with
                  | Some (Message.String t) ->
                      Provider_openai.contains_ci t "_tool_result_error"
                  | _ -> false
                in
                Ok
                  [
                    Turn.Tool_result
                      {
                        id =
                          Option.value
                            (string_field "tool_use_id" block)
                            ~default:"";
                        name;
                        namespace = None;
                        result =
                          obj
                            [
                              ( "type",
                                str (if is_error then "error" else "json") );
                              ("value", content);
                            ];
                        providerExecuted = Some true;
                        native =
                          Some
                            [
                              ( parser.metadata_key,
                                obj
                                  [
                                    ("blockType", str result_type);
                                    ("result", content);
                                  ] );
                            ];
                        metadata = None;
                      };
                  ]
            | _ -> Ok [])
        | "content_block_delta" -> (
            let index = Option.value (int_field "index" json) ~default:0 in
            let delta =
              Option.value (field "delta" json)
                ~default:(Message.Object [])
            in
            match string_field "type" delta with
            | Some "compaction_delta" -> (
                match field "content" delta with
                | Some (Message.String content)
                  when Hashtbl.mem parser.compactions index ->
                    Hashtbl.replace parser.compactions index (Some content);
                    Ok []
                | Some Message.Null
                  when Hashtbl.mem parser.compactions index ->
                    Hashtbl.replace parser.compactions index None;
                    Ok []
                | _ -> Ok [])
            | Some "text_delta" -> (
                match string_field "text" delta with
                | Some text when text <> "" ->
                    if Hashtbl.mem parser.blocks index then
                      Ok
                        [
                          Turn.Text_delta
                            {
                              id = Printf.sprintf "text-%d" index;
                              text;
                              native = None;
                            };
                        ]
                    else Ok []
                | _ -> Ok [])
            | Some "thinking_delta" -> (
                match string_field "thinking" delta with
                | Some text when text <> "" ->
                    if Hashtbl.mem parser.blocks index then
                      Ok
                        [
                          Turn.Reasoning_delta
                            {
                              id = Printf.sprintf "reasoning-%d" index;
                              text;
                              native = None;
                            };
                        ]
                    else Ok []
                | _ -> Ok [])
            | Some "signature_delta" -> (
                match string_field "signature" delta with
                | Some signature ->
                    let next =
                      match Hashtbl.find_opt parser.signatures index with
                      | Some (existing, true) -> existing ^ signature
                      | _ -> signature
                    in
                    Hashtbl.replace parser.signatures index (next, true);
                    Ok []
                | None -> Ok [])
            | Some "input_json_delta" -> (
                match
                  ( string_field "partial_json" delta,
                    Hashtbl.find_opt parser.tools index )
                with
                | Some fragment, Some tool when fragment <> "" ->
                    Buffer.add_string tool.input fragment;
                    Ok
                      [
                        Turn.Tool_input_delta
                          {
                            id = tool.id;
                            name = tool.name;
                            namespace = None;
                            text = fragment;
                          };
                      ]
                | _ -> Ok [])
            | _ -> Ok [])
        | "content_block_stop" -> (
            let index = Option.value (int_field "index" json) ~default:0 in
            match Hashtbl.find_opt parser.tools index with
            | Some tool ->
                Hashtbl.remove parser.tools index;
                Hashtbl.remove parser.blocks index;
                Ok (finish_tool_events tool)
            | None -> (
                match Hashtbl.find_opt parser.blocks index with
                | Some Compaction_block ->
                    Hashtbl.remove parser.blocks index;
                    let content =
                      Option.value
                        (Hashtbl.find_opt parser.compactions index)
                        ~default:None
                    in
                    Hashtbl.remove parser.compactions index;
                    Ok
                      [
                        Turn.Compaction
                          {
                            provider = parser.metadata_key;
                            id = None;
                            representation = Turn.Summary content;
                          };
                      ]
                | Some Text_block ->
                    Hashtbl.remove parser.blocks index;
                    Ok
                      [
                        Turn.Text_end
                          {
                            id = Printf.sprintf "text-%d" index;
                            text = None;
                            native = None;
                          };
                      ]
                | Some Thinking_block ->
                    Hashtbl.remove parser.blocks index;
                    let native =
                      match Hashtbl.find_opt parser.signatures index with
                      | Some (signature, _) ->
                          Hashtbl.remove parser.signatures index;
                          native_signature parser signature
                      | None -> None
                    in
                    Ok
                      [
                        Turn.Reasoning_end
                          {
                            id = Printf.sprintf "reasoning-%d" index;
                            text = None;
                            native;
                          };
                      ]
                | _ -> Ok []))
        | "message_delta" ->
            parser.usage <-
              merge_usage parser.usage (map_usage (field "usage" json));
            let delta =
              Option.value (field "delta" json)
                ~default:(Message.Object [])
            in
            (match string_field "stop_reason" delta with
             | Some stop_reason ->
                 let detail =
                   match field "stop_details" delta with
                   | Some details -> (
                       let category = string_field "category" details in
                       let explanation =
                         string_field "explanation" details
                       in
                       match (explanation, category) with
                       | Some e, Some c -> Some (e ^ " (" ^ c ^ ")")
                       | Some e, None -> Some e
                       | None, c -> c)
                   | None -> None
                 in
                 parser.pending_finish <-
                   Some
                     {
                       Turn.reason = map_finish_reason (Some stop_reason);
                       detail;
                       raw = Some stop_reason;
                     }
             | None -> ());
            Ok []
        | "message_stop" ->
            let events = ref [] in
            let tools =
              Hashtbl.fold
                (fun index tool acc -> (index, tool) :: acc)
                parser.tools []
              |> List.sort (fun (a, _) (b, _) -> compare a b)
            in
            List.iter
              (fun (_, tool) ->
                events := !events @ finish_tool_events tool)
              tools;
            Hashtbl.clear parser.tools;
            (* Lifecycle.finish closeOpenBlocks: every still-open
               text/reasoning block gets its end event. *)
            let open_blocks =
              Hashtbl.fold (fun index kind acc -> (index, kind) :: acc)
                parser.blocks []
              |> List.sort (fun (a, _) (b, _) -> compare a b)
            in
            List.iter
              (fun (index, kind) ->
                match kind with
                | Text_block ->
                    events :=
                      !events
                      @ [
                          Turn.Text_end
                            {
                              id = Printf.sprintf "text-%d" index;
                              text = None;
                              native = None;
                            };
                        ]
                | Thinking_block ->
                    let native =
                      match Hashtbl.find_opt parser.signatures index with
                      | Some (signature, _) ->
                          native_signature parser signature
                      | None -> None
                    in
                    events :=
                      !events
                      @ [
                          Turn.Reasoning_end
                            {
                              id = Printf.sprintf "reasoning-%d" index;
                              text = None;
                              native;
                            };
                        ]
                | Tool_block | Compaction_block | Other_block -> ())
              open_blocks;
            Hashtbl.clear parser.blocks;
            Hashtbl.clear parser.signatures;
            let finish =
              Option.value parser.pending_finish
                ~default:
                  { Turn.reason = Turn.Unknown; detail = None; raw = None }
            in
            events :=
              !events
              @ [
                  Turn.Finish
                    { finish; usage = parser.usage; native = None };
                ];
            parser.finished <- true;
            Ok !events
        | _ -> Ok [])

(* includeRaw: every frame is emitted as a raw event before the
   events it produces, including frames the protocol ignores. *)
let step parser payload =
  match step_inner parser payload with
  | Ok events ->
      if parser.include_raw then Ok (Turn.raw_of_payload payload :: events)
      else Ok events
  | Error e -> Error e

(* Parse a whole SSE body. Anthropic framing is sseEvents with the
   named event set above; payloads carry their own type field. *)
let parse_sse ?metadata_key ?include_raw body =
  try (
  let parser = create_parser ?metadata_key ?include_raw () in
  let payloads =
    if Option.value include_raw ~default:false then Stream.parse_all body
    else Stream.parse_all ~events:sse_events body
  in
  let rec go acc = function
    | [] -> Ok (List.rev acc)
    | payload :: rest -> (
        match step parser payload with
        | Ok events -> go (List.rev_append events acc) rest
        | Error e -> Error e)
  in
  go [] payloads
  ) with Stream.Framing_error message -> Error (Provider_openai.framing_error message)

end

(* ---- driver ---- *)

let show_usage label = function
  | None -> Printf.printf "%s usage=none\n" label
  | Some (u : Turn.usage) ->
      let f = function None -> "-" | Some v -> Printf.sprintf "%g" v in
      Printf.printf
        "%s usage in=%s out=%s noncached=%s cache_read=%s cache_write=%s \
         reasoning=%s total=%s ctx=%s cost=%s source=%s\n"
        label (f u.inputTokens) (f u.outputTokens)
        (f u.nonCachedInputTokens) (f u.cacheReadInputTokens)
        (f u.cacheWriteInputTokens) (f u.reasoningTokens)
        (f u.totalTokens) (f u.contextTokens) (f u.cost_usd)
        (Option.value u.cost_source ~default:"-")

let show_event = function
  | Turn.Step_start { index } -> Printf.printf "event step_start %d\n" index
  | Turn.Text_start { id; _ } -> Printf.printf "event text_start %s\n" id
  | Turn.Text_delta { id; text; _ } ->
      Printf.printf "event text_delta %s %S\n" id text
  | Turn.Text_end { id; text; _ } ->
      Printf.printf "event text_end %s %s\n" id
        (match text with None -> "-" | Some t -> Printf.sprintf "%S" t)
  | Turn.Reasoning_start { id; _ } ->
      Printf.printf "event reasoning_start %s\n" id
  | Turn.Reasoning_delta { id; text; _ } ->
      Printf.printf "event reasoning_delta %s %S\n" id text
  | Turn.Reasoning_end { id; text; _ } ->
      Printf.printf "event reasoning_end %s %s\n" id
        (match text with None -> "-" | Some t -> Printf.sprintf "%S" t)
  | Turn.Tool_input_start { id; name; _ } ->
      Printf.printf "event tool_input_start %s %s\n" id name
  | Turn.Tool_input_delta { id; name; text; _ } ->
      Printf.printf "event tool_input_delta %s %s %S\n" id name text
  | Turn.Tool_input_end { id; name; _ } ->
      Printf.printf "event tool_input_end %s %s\n" id name
  | Turn.Tool_input_error { id; name; raw; _ } ->
      Printf.printf "event tool_input_error %s %s %S\n" id name raw
  | Turn.Tool_call { id; name; input; _ } ->
      Printf.printf "event tool_call %s %s %s\n" id name
        (Turn.json_text input)
  | Turn.Tool_result { id; name; result; _ } ->
      Printf.printf "event tool_result %s %s %s\n" id name
        (Turn.json_text result)
  | Turn.Tool_progress { id; _ } ->
      Printf.printf "event tool_progress %s\n" id
  | Turn.Step_finish { index; finish; usage; _ } ->
      Printf.printf "event step_finish %d %s\n" index
        (Turn.finish_reason_to_string finish.Turn.reason);
      show_usage "step" usage
  | Turn.Finish { finish; usage; _ } ->
      Printf.printf "event finish %s\n"
        (Turn.finish_reason_to_string finish.Turn.reason);
      show_usage "finish" usage
  | Turn.Compaction { provider; id; _ } ->
      Printf.printf "event compaction %s %s\n" provider
        (Option.value id ~default:"-")
  | Turn.Raw json -> Printf.printf "event raw %s\n" (Turn.json_text json)

let () =
  Printf.printf "adapter=%s base=%s path=%s max_tokens=%d min_budget=%d\n"
    Provider_anthropic.adapter Provider_anthropic.default_base_url
    Provider_anthropic.path Provider_anthropic.default_max_tokens
    Provider_anthropic.min_thinking_budget;
  Printf.printf "headers=%s\n"
    (String.concat ","
       (List.map (fun (k, v) -> k ^ "=" ^ v) Provider_anthropic.headers));
  let tool : Provider_openai.tool =
    {
      name = "read_file";
      description = "Read a file";
      input_schema =
        Message.Object
          [
            ("type", Message.String "object");
            ( "properties",
              Message.Object
                [
                  ( "path",
                    Message.Object [ ("type", Message.String "string") ] );
                ] );
            ("required", Message.Array [ Message.String "path" ]);
          ];
      async_ = None;
      native = None;
      freeform = None;
    }
  in
  let request =
    {
      (Provider_anthropic.default_request ~model:"claude-sonnet-4-5"
         [
           Provider_anthropic.User "List the files";
           Provider_anthropic.Assistant
             {
               text = "Checking.";
               thinking = Some "need the listing first";
               signature = Some "sig-abc";
               tool_calls =
                 [
                   {
                     Provider_openai.id = "toolu_1";
                     name = "read_file";
                     input =
                       Message.Object
                         [ ("path", Message.String "src/main.ml") ];
                     native = None;
                   };
                 ];
             };
           Provider_anthropic.Tool_result
             { id = "toolu_1"; content = "let () = ()"; is_error = false };
           Provider_anthropic.User_content
             [
               Ai_core.Content_part.Text "and this image?";
               Ai_core.Content_part.Text "thanks";
             ];
         ])
      with
      Provider_anthropic.system = [ "You are careful."; "" ];
      tools = [ tool ];
      tool_choice = Some (Provider_anthropic.Tool "read_file");
      max_tokens = Some 8192;
      temperature = Some 0.5;
      top_k = Some 40;
      stop_sequences = Some [ "STOP" ];
      thinking = Some (Provider_anthropic.Enabled 4096);
    }
  in
  let body = Provider_anthropic.body request in
  Printf.printf "body=%s\n" (Turn.json_text body);
  Printf.printf "betas=%s\n"
    (Provider_anthropic.required_betas body);
  let adaptive =
    {
      (Provider_anthropic.default_request ~model:"claude-opus-4-8"
         [ Provider_anthropic.User "hi" ])
      with
      Provider_anthropic.thinking = Some Provider_anthropic.Adaptive;
      output_effort = Some "high";
    }
  in
  Printf.printf "adaptive body=%s\n"
    (Turn.json_text (Provider_anthropic.body adaptive));
  Printf.printf "budget fit 512/8192=%d 4096/2048=%d 8192/8192=%d\n"
    (Provider_anthropic.fit_thinking_budget 512 8192)
    (Provider_anthropic.fit_thinking_budget 4096 2048)
    (Provider_anthropic.fit_thinking_budget 8192 8192);
  List.iter
    (fun reason ->
      Printf.printf "finish %s -> %s\n"
        (Option.value reason ~default:"<none>")
        (Turn.finish_reason_to_string
           (Provider_anthropic.map_finish_reason reason)))
    [
      Some "end_turn";
      Some "max_tokens";
      Some "tool_use";
      Some "refusal";
      Some "pause_turn";
      Some "weird";
      None;
    ];
  let usage_json =
    Message.Object
      [
        ("input_tokens", Message.Int 1200);
        ("cache_read_input_tokens", Message.Int 300);
        ("cache_creation_input_tokens", Message.Int 50);
        ("output_tokens", Message.Int 240);
        ( "output_tokens_details",
          Message.Object [ ("thinking_tokens", Message.Int 90) ] );
      ]
  in
  show_usage "map" (Provider_anthropic.map_usage (Some usage_json));
  show_usage "map-none" (Provider_anthropic.map_usage None);
  let sse =
    String.concat ""
      [
        "event: message_start\n";
        "data: {\"type\":\"message_start\",\"message\":{\"id\":\"msg_1\",";
        "\"usage\":{\"input_tokens\":1200,\"cache_read_input_tokens\":300,";
        "\"cache_creation_input_tokens\":50,\"output_tokens\":1}}}\n\n";
        "event: content_block_start\n";
        "data: {\"type\":\"content_block_start\",\"index\":0,\"content_block\":";
        "{\"type\":\"thinking\",\"thinking\":\"\",\"signature\":\"\"}}\n\n";
        "event: content_block_delta\n";
        "data: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":";
        "{\"type\":\"thinking_delta\",\"thinking\":\"plan \"}}\n\n";
        "event: content_block_delta\n";
        "data: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":";
        "{\"type\":\"signature_delta\",\"signature\":\"sig-xyz\"}}\n\n";
        "event: content_block_stop\n";
        "data: {\"type\":\"content_block_stop\",\"index\":0}\n\n";
        "event: content_block_start\n";
        "data: {\"type\":\"content_block_start\",\"index\":1,\"content_block\":";
        "{\"type\":\"text\",\"text\":\"\"}}\n\n";
        "event: content_block_delta\n";
        "data: {\"type\":\"content_block_delta\",\"index\":1,\"delta\":";
        "{\"type\":\"text_delta\",\"text\":\"Hello \"}}\n\n";
        "event: content_block_delta\n";
        "data: {\"type\":\"content_block_delta\",\"index\":1,\"delta\":";
        "{\"type\":\"text_delta\",\"text\":\"world\"}}\n\n";
        "event: content_block_stop\n";
        "data: {\"type\":\"content_block_stop\",\"index\":1}\n\n";
        "event: content_block_start\n";
        "data: {\"type\":\"content_block_start\",\"index\":2,\"content_block\":";
        "{\"type\":\"tool_use\",\"id\":\"toolu_9\",\"name\":\"read_file\",";
        "\"input\":{}}}\n\n";
        "event: content_block_delta\n";
        "data: {\"type\":\"content_block_delta\",\"index\":2,\"delta\":";
        "{\"type\":\"input_json_delta\",\"partial_json\":\"{\\\"path\\\":\"}}\n\n";
        "event: content_block_delta\n";
        "data: {\"type\":\"content_block_delta\",\"index\":2,\"delta\":";
        "{\"type\":\"input_json_delta\",\"partial_json\":\"\\\"a.ml\\\"}\"}}\n\n";
        "event: content_block_stop\n";
        "data: {\"type\":\"content_block_stop\",\"index\":2}\n\n";
        "event: message_delta\n";
        "data: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":";
        "\"tool_use\"},\"usage\":{\"output_tokens\":240}}\n\n";
        "event: message_stop\n";
        "data: {\"type\":\"message_stop\"}\n\n";
      ]
  in
  (match Provider_anthropic.parse_sse sse with
   | Ok events -> List.iter show_event events
   | Error error ->
       Printf.printf "sse error %s\n" error.Provider_openai.message);
  (match
     Provider_anthropic.parse_sse
       "event: error\ndata: {\"type\":\"error\",\"error\":{\"type\":\
        \"overloaded_error\",\"message\":\"Overloaded\"}}\n\n"
   with
   | Ok events -> List.iter show_event events
   | Error error ->
       Printf.printf "sse overloaded error %s\n"
         error.Provider_openai.message)
