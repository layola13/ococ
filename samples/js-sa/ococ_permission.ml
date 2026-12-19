(* ococ real-module subset, the largest yet: lib/json.ml
   (537 lines, c13e89b), lib/message.ml (574 lines, fe8d69d)
   and lib/permission.ml (1237 lines, ce39337) embedded
   verbatim as modules Json, Message and Permission below
   (permission depends on the other two), plus a driver
   exercising wildcard_match, policy evaluate/evaluate_all
   over the built-in explore ruleset, rules_of_json through
   Json.parse, normalize_action, expand_permissions with a
   fixed home, site, decide (allow/deny/ask/saved), and
   metadata_json serialization. The store/waiter surface
   (Mutex/Condition) is linked but not driven. Module bodies
   are unmodified. *)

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

module Permission = struct
(* Permission rule engine aligned with opencode:
   packages/schema/src/permission.ts (Rule/Request/Reply/Effect),
   packages/core/src/permission/policy.ts (Policy evaluate),
   packages/core/src/permission.ts (service semantics, errors),
   packages/core/src/util/wildcard.ts (Wildcard.match),
   packages/core/src/file-access.ts (external_directory),
   CLI --auto / TUI autoaccept and run noninteractive auto-reject. *)

type effect = Allow | Deny | Ask

let effect_to_string = function Allow -> "allow" | Deny -> "deny" | Ask -> "ask"

let effect_of_string = function
  | "allow" -> Some Allow
  | "deny" -> Some Deny
  | "ask" -> Some Ask
  | _ -> None

type rule = { action : string; resource : string; effect : effect }
type ruleset = rule list

type reply = Once | Always | Reject

let reply_to_string = function
  | Once -> "once"
  | Always -> "always"
  | Reject -> "reject"

(* Permission.ID: "per_" ^ ascending() *)
let create_id () = "per_" ^ Message.Identifier.ascending ()

type source = { message_id : string; id : string }

type request = {
  id : string;
  session_id : string;
  action : string;
  resources : string list;
  save : string list option;
  source : source option;
  message : string option;
  required : bool;
  (* Permission.assert metadata (artifact_publish carries title,
     provider, destination, visibility for the prompt). *)
  metadata : (string * string) list;
  (* Native-typed metadata (glob/grep assert booleans/numbers,
     generate_image/video carry {...input, model}); when present
     it replaces [metadata] on the wire. *)
  metadata_json : (string * Message.json) list option;
  (* The invoking tool call (acp/permission.ts Input.tool): ACP
     permission previews/title/locations/rawInput derive from it.
     None for asks raised outside a tool call. *)
  tool_name : string option;
  tool_input : Message.json option;
  (* Project scope the ask was raised in (location.project.id in
     the original, where the Permission service and its pending
     set are per-location). Internal only, never on the wire.
     [None] = unscoped legacy/internal ask: an Always reply may
     settle other pending asks only within the same session or
     the same scope, never across projects. *)
  scope : string option;
  (* Permission.assert metadata.files: the edit/write/patch diff
     preview (FileDiff.Info array) shown with the approval;
     acp/permission.ts permissionPreviews applies it to disk. *)
  files : Message.json option;
}

(* artifact_publish target + authorizer installed by the tool loop
   for one namespace-tool call (tool/plugin/artifact.ts publish). *)
type publish_target = {
  provider : string;
  destination : string;
  visibility : string;
  title : string;
}

let publish_authorizer : (publish_target -> (unit, string) result) option ref =
  ref None

(* Leaf permission.assert authorizer installed by the tool loop
   for one tool call whose leaf asserts inside the host handler
   (generate_image/video, MCP resources, artifact folder files):
   action/resources/save/metadata exactly as the original leaf
   asserts them. Raises the loop's blocked/corrected/declined
   settlement through the installed function. *)
type leaf_request = {
  action : string;
  resources : string list;
  save : string list option;
  metadata : (string * Message.json) list;
}

let leaf_authorizer : (leaf_request -> (unit, string) result) option ref =
  ref None

let assert_leaf request =
  match !leaf_authorizer with
  | None -> Ok ()
  | Some authorize -> authorize request

(* Model content a namespace leaf returns beyond its text
   (read_mcp_resource media file parts), consumed by the tool
   loop for the call that produced it. *)
let pending_tool_content : Message.tool_content list option ref = ref None

let make_request ?id ?save ?source ?message ?scope ?(required = false)
    ?(metadata = []) ?metadata_json ?tool_name ?tool_input ?files ~session_id ~action
    ~resources
    () =
  {
    id = Option.value id ~default:(create_id ());
    session_id;
    action;
    resources;
    save;
    source;
    message;
    required;
    metadata;
    metadata_json;
    tool_name;
    tool_input;
    scope;
    files;
  }

let rec json_of_message : Message.json -> Json.t = function
  | Message.Null -> Json.Null
  | Message.Bool value -> Json.Bool value
  | Message.Int value -> Json.Number (string_of_int value)
  | Message.Float value -> Json.Number (Printf.sprintf "%g" value)
  | Message.String text -> Json.String text
  | Message.Array items -> Json.Array (List.map json_of_message items)
  | Message.Object fields ->
      Json.Object
        (List.map (fun (key, value) -> (key, json_of_message value)) fields)

let metadata_json_fields metadata =
  List.map (fun (key, value) -> (key, json_of_message value)) metadata

(* The metadata as it goes on the wire: native entries when the
   leaf asserted them, else the string pairs. Assert metadata
   values are strings except webfetch's timeout, which the leaf
   asserts as the input number (tool/plugin/webfetch.ts
   metadata: input). *)
let metadata_json_of_request request =
  (match request.metadata_json with
   | Some entries -> metadata_json_fields entries
   | None ->
       List.map
         (fun (key, value) ->
           ( key,
             if
               request.action = "webfetch" && key = "timeout"
               && float_of_string_opt value <> None
             then Json.Number value
             else Json.String value ))
         request.metadata)
  (* permission.ts metadata is Record<string, unknown>: metadata.files
     (the FileDiff.Info array) rides through verbatim (par89). *)
  @ (match request.files with
    | Some files -> [ ("files", json_of_message files) ]
    | None -> [])

let metadata_json (request : request) =
  match metadata_json_of_request request with
  | [] -> None
  | fields -> Some (Json.Object fields)

(* ---------- Wildcard.match ---------- *)

let normalize_slashes s = String.map (fun c -> if c = '\\' then '/' else c) s

(* Tokens after the original's regex compilation: '*' -> any run,
   '?' -> any single char, everything else literal. A trailing " *"
   becomes an optional group: "foo *" matches "foo" and "foo ...".
   The original compiles to a JS RegExp without the u flag, so '.'
   is one UTF-16 code unit: a BMP character is one unit, an astral
   character two. Decode UTF-8 into code units to match. Matching
   is the classic two-row DP, O(tokens * units), no backtracking
   blowup on patterns like "*a*a*a*b". *)
type token = Lit of int | Star | Quest

let code_units s =
  let len = String.length s in
  let units = ref [] in
  let push cp =
    if cp < 0x10000 then units := cp :: !units
    else begin
      let v = cp - 0x10000 in
      units := (0xDC00 + (v land 0x3FF)) :: (0xD800 + (v lsr 10)) :: !units
    end
  in
  let cont i =
    if i < len then
      let c = Char.code s.[i] in
      if c >= 0x80 && c < 0xC0 then Some (c land 0x3F) else None
    else None
  in
  let rec go i =
    if i < len then begin
      let c = Char.code s.[i] in
      if c < 0x80 then begin push c; go (i + 1) end
      else if c >= 0xC2 && c < 0xE0 then
        match cont (i + 1) with
        | Some a -> push (((c land 0x1F) lsl 6) lor a); go (i + 2)
        | None -> push (0x110000 + c); go (i + 1)
      else if c >= 0xE0 && c < 0xF0 then
        match (cont (i + 1), cont (i + 2)) with
        | Some a, Some b ->
            push (((c land 0x0F) lsl 12) lor (a lsl 6) lor b); go (i + 3)
        | _ -> push (0x110000 + c); go (i + 1)
      else if c >= 0xF0 && c < 0xF5 then
        match (cont (i + 1), cont (i + 2), cont (i + 3)) with
        | Some a, Some b, Some d ->
            push
              (((c land 0x07) lsl 18) lor (a lsl 12) lor (b lsl 6) lor d);
            go (i + 4)
        | _ -> push (0x110000 + c); go (i + 1)
      else begin push (0x110000 + c); go (i + 1) end
    end
  in
  go 0;
  Array.of_list (List.rev !units)

(* JS RegExp i flag: Unicode simple case folding. Cover ASCII,
   Latin-1, Greek and Cyrillic capitals; other units fold to
   themselves. *)
let fold_unit u =
  if u >= 0x41 && u <= 0x5A then u + 0x20
  else if u >= 0xC0 && u <= 0xDE && u <> 0xD7 then u + 0x20
  else if u >= 0x391 && u <= 0x3A1 then u + 0x20
  else if u >= 0x3A3 && u <= 0x3AB then u + 0x20
  else if u >= 0x410 && u <= 0x42F then u + 0x20
  else if u = 0x212A then Char.code 'k'
  else if u = 0x178 then 0xFF
  else if u = 0x17F then Char.code 's'
  else u

let tokens_of_pattern pattern =
  Array.map
    (fun u ->
      if u = Char.code '*' then Star
      else if u = Char.code '?' then Quest
      else Lit u)
    (code_units pattern)

let match_tokens ~ignore_case tokens input =
  let n = Array.length input in
  let prev = Array.make (n + 1) false in
  prev.(0) <- true;
  Array.iter
    (fun token ->
      let cur = Array.make (n + 1) false in
      (match token with
       | Star ->
           cur.(0) <- prev.(0);
           for j = 1 to n do
             cur.(j) <- prev.(j) || cur.(j - 1)
           done
       | Quest ->
           for j = 1 to n do
             cur.(j) <- prev.(j - 1)
           done
       | Lit c ->
           let c = if ignore_case then fold_unit c else c in
           for j = 1 to n do
             let d = input.(j - 1) in
             let d = if ignore_case then fold_unit d else d in
             cur.(j) <- prev.(j - 1) && c = d
           done);
      Array.blit cur 0 prev 0 (n + 1))
    tokens;
  prev.(n)

let wildcard_match ?(ignore_case = false) input pattern =
  let input = code_units (normalize_slashes input) in
  let pattern = normalize_slashes pattern in
  let len = String.length pattern in
  if len >= 2 && pattern.[len - 2] = ' ' && pattern.[len - 1] = '*' then
    (* escaped.endsWith(" .*") -> "( .*)?" *)
    let prefix = String.sub pattern 0 (len - 2) in
    match_tokens ~ignore_case (tokens_of_pattern prefix) input
    || match_tokens ~ignore_case
         (Array.append (tokens_of_pattern prefix) [| Lit (Char.code ' '); Star |])
         input
  else match_tokens ~ignore_case (tokens_of_pattern pattern) input

(* ---------- policy.ts ---------- *)

let path_actions = [ "external_directory"; "read"; "edit" ]
let explicit_actions = [ "artifact_publish" ]

let is_universal_pattern pattern =
  let len = String.length pattern in
  let stars_end =
    let rec go i = if i < len && pattern.[i] = '*' then go (i + 1) else i in
    go 0
  in
  stars_end > 0
  && (stars_end = len
     || (stars_end + 2 = len && pattern.[stars_end] = ' '
        && pattern.[stars_end + 1] = '*'))

let is_windows_rest s =
  let len = String.length s in
  (len >= 3
  && ((s.[0] >= 'A' && s.[0] <= 'Z') || (s.[0] >= 'a' && s.[0] <= 'z'))
  && s.[1] = ':' && (s.[2] = '/' || s.[2] = '\\'))
  || (len >= 2 && s.[0] = '/' && s.[1] = '/')
  || (len >= 2 && s.[0] = '\\' && s.[1] = '\\')

let is_workspace_id s =
  String.length s > 4 && String.sub s 0 4 = "wrk_"
  && String.for_all
       (fun c ->
         (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
         || (c >= '0' && c <= '9') || c = '_' || c = '-')
       (String.sub s 4 (String.length s - 4))

type evaluate_options = {
  case_insensitive : bool option;
  machine_case_insensitive : (string -> bool option) option;
}

let default_options =
  { case_insensitive = None; machine_case_insensitive = None }

(* Machine.Name: ^[a-z][a-z0-9-]{1,62}$ and not "local". *)
let is_machine_name s =
  let len = String.length s in
  len >= 2 && len <= 63 && s <> "local" && s.[0] >= 'a' && s.[0] <= 'z'
  && String.for_all
       (fun c ->
         (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c = '-')
       s

(* MACHINE_REST: ^(?:/(?!/)|~|[A-Za-z]:[\\/]|\\|\*$) *)
let is_machine_rest s =
  s = "*"
  || (String.length s >= 1 && s.[0] = '~')
  || (String.length s >= 1 && s.[0] = '\\')
  || (String.length s >= 1 && s.[0] = '/'
      && (String.length s = 1 || s.[1] <> '/'))
  || (String.length s >= 3
      && ((s.[0] >= 'A' && s.[0] <= 'Z') || (s.[0] >= 'a' && s.[0] <= 'z'))
      && s.[1] = ':' && (s.[2] = '/' || s.[2] = '\\'))

(* policy.ts: path actions ignore case by default on darwin and
   win32; only Windows-shaped path resources ignore case on Linux,
   plus an explicit case_insensitive option. *)
let platform_ignores_case =
  lazy
    (Sys.os_type = "Win32" || Sys.os_type = "Cygwin"
     || Sys.file_exists "/System/Library/CoreServices")

let ignores_case ?(options = default_options) action resource =
  if not (List.mem action path_actions) then
    Sys.os_type = "Win32" || Sys.os_type = "Cygwin"
  else
    match resource with
    | Some resource when is_windows_rest resource -> true
    | Some resource -> (
        match String.index_opt resource ':' with
        | Some colon when colon > 1 ->
            let prefix = String.sub resource 0 colon in
            let rest =
              String.sub resource (colon + 1)
                (String.length resource - colon - 1)
            in
            if
              (prefix = "local" || is_machine_name prefix
              || is_workspace_id prefix)
              && is_windows_rest rest
            then true
            else if is_workspace_id prefix then false
            else if is_machine_name prefix && is_machine_rest rest then
              match
                Option.bind options.machine_case_insensitive (fun f ->
                    f prefix)
              with
              | Some value -> value
              | None ->
                  Option.value options.case_insensitive
                    ~default:(Lazy.force platform_ignores_case)
            else
              Option.value options.case_insensitive
                ~default:(Lazy.force platform_ignores_case)
        | _ ->
            Option.value options.case_insensitive
              ~default:(Lazy.force platform_ignores_case))
    | None ->
        Option.value options.case_insensitive ~default:(Lazy.force platform_ignores_case)

type policy =
  | Rules of ruleset
  | Override of policy * ruleset
  | Fallback of policy * policy

let empty = Rules []
let from_rules rulesets = Rules (List.concat rulesets)

(* Session permissions are stored as the wire JSON rule list
   [{action,resource,effect}]; malformed entries drop. *)
let rules_of_json = function
  | Some (Json.Array items) ->
      List.filter_map
        (fun item ->
          match
            ( Json.find "action" item,
              Json.find "resource" item,
              Json.find "effect" item )
          with
          | Some (Json.String action), Some (Json.String resource),
            Some (Json.String effect) -> (
              match effect_of_string effect with
              | Some effect -> Some { action; resource; effect }
              | None -> None)
          | _ -> None)
        items
  | _ -> []

(* permission.ts configured policy: agent rules ++ session rules,
   last match wins. *)
let policy_for agent_rules session_permissions =
  from_rules [ agent_rules; rules_of_json session_permissions ]

let is_empty = function Rules [] -> true | _ -> false

let override base rulesets =
  let next = List.concat rulesets in
  if next = [] then base
  else
    match base with
    | Rules rules -> Rules (rules @ next)
    | _ -> Override (base, next)

let fallback base secondary =
  if is_empty base then secondary
  else if is_empty secondary then base
  else Fallback (base, secondary)

let matches_action rule action =
  if
    rule.effect = Allow && rule.action <> action
    && List.mem action explicit_actions
  then false
  else
    wildcard_match
      ~ignore_case:(Sys.os_type = "Win32" || Sys.os_type = "Cygwin")
      action rule.action

let match_last ?(options = default_options) rules action resource =
  let ignore_case = ignores_case ~options action (Some resource) in
  List.fold_left
    (fun found rule ->
      if
        matches_action rule action
        && wildcard_match ~ignore_case resource rule.resource
      then Some rule
      else found)
    None rules

let rec evaluate_rule ?options policy action resource =
  match policy with
  | Rules rules -> match_last ?options rules action resource
  | Override (base, next) -> (
      match match_last ?options next action resource with
      | Some _ as found -> found
      | None -> evaluate_rule ?options base action resource)
  | Fallback (base, secondary) -> (
      match evaluate_rule ?options base action resource with
      | Some rule when rule.effect <> Ask -> Some rule
      | primary -> (
          match evaluate_rule ?options secondary action resource with
          | Some _ as found -> found
          | None -> primary))

let evaluate ?options policy action resource =
  match evaluate_rule ?options policy action resource with
  | Some rule -> rule
  | None -> { action; resource = "*"; effect = Ask }

(* deny > ask > allow across resources *)
let evaluate_all ?options policy action resources =
  let effects =
    List.map (fun r -> (evaluate ?options policy action r).effect) resources
  in
  if List.mem Deny effects then Deny
  else if List.mem Ask effects then Ask
  else Allow

let fold_reachable initial rules action =
  List.fold_left
    (fun reachable rule ->
      if not (matches_action rule action) then reachable
      else if is_universal_pattern rule.resource then [ rule.effect ]
      else if List.mem rule.effect reachable then reachable
      else reachable @ [ rule.effect ])
    initial rules

let rec reachable_effects policy action =
  match policy with
  | Rules rules -> fold_reachable [ Ask ] rules action
  | Override (base, next) ->
      fold_reachable (reachable_effects base action) next action
  | Fallback (base, secondary) ->
      let base_effects = reachable_effects base action in
      if not (List.mem Ask base_effects) then base_effects
      else
        let without_ask = List.filter (fun e -> e <> Ask) base_effects in
        List.fold_left
          (fun acc e -> if List.mem e acc then acc else acc @ [ e ])
          without_ask
          (reachable_effects secondary action)

let is_action_denied policy action = reachable_effects policy action = [ Deny ]

let has_deny policy action = List.mem Deny (reachable_effects policy action)

let rec relevant policy action =
  match policy with
  | Rules rules -> List.filter (fun r -> matches_action r action) rules
  | Override (base, next) ->
      relevant base action
      @ List.filter (fun r -> matches_action r action) next
  | Fallback (base, secondary) ->
      let base_rules = relevant base action in
      if not (List.mem Ask (reachable_effects base action)) then base_rules
      else relevant secondary action @ base_rules

let live_scoped initial rules action =
  List.fold_left
    (fun acc rule ->
      if not (matches_action rule action) then acc
      else if is_universal_pattern rule.resource then []
      else acc @ [ rule ])
    initial rules

let rec scoped_rules policy action =
  match policy with
  | Rules rules -> live_scoped [] rules action
  | Override (base, next) -> live_scoped (scoped_rules base action) next action
  | Fallback (base, secondary) ->
      let base_rules = scoped_rules base action in
      if not (List.mem Ask (reachable_effects base action)) then base_rules
      else scoped_rules secondary action @ base_rules

(* ---------- config / agent rules ---------- *)

(* Missing agent: everything denied (permission.ts). *)
let missing_agent_permissions = [ { action = "*"; resource = "*"; effect = Deny } ]

(* Built-in agent permissions (plugin/agent.ts), before config rules. *)
let build_permissions = [ { action = "question"; resource = "*"; effect = Allow } ]

let general_permissions =
  [ { action = "question"; resource = "*"; effect = Deny } ]

let explore_permissions =
  [
    { action = "*"; resource = "*"; effect = Deny };
    { action = "shell"; resource = "*"; effect = Allow };
    { action = "grep"; resource = "*"; effect = Allow };
    { action = "glob"; resource = "*"; effect = Allow };
    { action = "webfetch"; resource = "*"; effect = Allow };
    { action = "websearch"; resource = "*"; effect = Allow };
    { action = "read"; resource = "*"; effect = Allow };
    { action = "read"; resource = "*.env"; effect = Ask };
    { action = "read"; resource = "*.env.*"; effect = Ask };
    { action = "read"; resource = "*.env.example"; effect = Allow };
    { action = "subagent"; resource = "*"; effect = Deny };
    { action = "external_directory"; resource = "*"; effect = Allow };
  ]

(* v1 action names renamed to v2 (v1/config/migrate.ts). *)
let renamed_tool = function
  | "experimental_image_generate" -> "generate_image"
  | "experimental_video_generate" -> "generate_video"
  | action -> action

let normalize_action = function
  | "write" | "patch" | "apply_patch" -> "edit"
  | "task" -> "subagent"
  | "bash" -> "shell"
  | action -> renamed_tool action

(* Config rules expand ~/ and $HOME/ only for path actions
   (config/plugin/agent.ts expandPermissions). *)
let expand_home ~home resource =
  (* path.posix.join for POSIX homes, path.win32.join otherwise:
     join normalizes ".", "..", duplicate and trailing separators. *)
  let windows = not (String.length home > 0 && home.[0] = '/') in
  let sep = if windows then '\\' else '/' in
  let join relative =
    let relative =
      if windows then
        String.map (fun c -> if c = '/' then '\\' else c) relative
      else relative
    in
    let home =
      if windows then
        String.map (fun c -> if c = '/' then '\\' else c) home
      else home
    in
    let absolute = String.length home > 0 && home.[0] = sep in
    let drive =
      if
        windows && String.length home >= 2 && home.[1] = ':'
      then String.sub home 0 2
      else ""
    in
    let segments text =
      String.split_on_char sep text
      |> List.filter (fun part -> part <> "" && part <> ".")
    in
    let home_segments =
      segments
        (if drive = "" then home
         else String.sub home 2 (String.length home - 2))
    in
    let stack =
      List.fold_left
        (fun stack part ->
          if part = ".." then
            match stack with
            | [] -> if absolute || drive <> "" then [] else [ ".." ]
            | ".." :: _ -> ".." :: stack
            | _ :: rest -> rest
          else part :: stack)
        (List.rev home_segments) (segments relative)
    in
    let body = String.concat (String.make 1 sep) (List.rev stack) in
    if drive <> "" then
      if absolute || (String.length home > 2 && home.[2] = sep) then
        drive ^ String.make 1 sep ^ body
      else if body = "" then drive ^ "."
      else drive ^ body
    else if absolute then String.make 1 sep ^ body
    else if body = "" then "."
    else body
  in
  if resource = "~" || resource = "$HOME" then home
  else if String.length resource >= 2 && String.sub resource 0 2 = "~/"
  then join (String.sub resource 2 (String.length resource - 2))
  else if
    String.length resource >= 6
    && (String.sub resource 0 6 = "$HOME/" || String.sub resource 0 6 = "$HOME\\")
  then join (String.sub resource 6 (String.length resource - 6))
  else resource

let expand_permissions ~home rules =
  List.map
    (fun (rule : rule) ->
      if List.mem rule.action path_actions then
        { rule with resource = expand_home ~home rule.resource }
      else rule)
    rules

(* Saved "Allow always" approvals settle asks via fallback. *)
let saved_policy saved =
  from_rules
    [
      List.map
        (fun (action, resource) -> { action; resource; effect = Allow })
        saved;
    ]

(* What "Allow always" saves for a web URL: its site (permission.ts). *)
let site url =
  let lower = String.lowercase_ascii url in
  let scheme_len =
    if String.length lower > 8 && String.sub lower 0 8 = "https://"
    then Some 8
    else if String.length lower > 7 && String.sub lower 0 7 = "http://"
    then Some 7
    else None
  in
  match scheme_len with
  | None -> if String.contains url '*' || String.contains url '?' then [] else [ url ]
  | Some n ->
      let rec scan i =
        if i >= String.length url then i
        else
          match url.[i] with
          | '/' | '\\' | '?' | '#' -> i
          | '@' | '*' | ' ' | '\t' | '\n' | '\r' | '\011' | '\012' -> -1
          | _ -> scan (i + 1)
      in
      let stop = scan n in
      if stop <= n then
        if String.contains url '*' || String.contains url '?' then []
        else [ url ]
      else
        let origin = String.sub url 0 stop in
        [ origin; origin ^ "/*" ]

(* ---------- errors (permission.ts) ---------- *)

type blocked = {
  rules : ruleset;
  permission : string;
  resources : string list;
  reason : string option;
}

let blocked_message blocked =
  Option.value blocked.reason
    ~default:("Permission denied: " ^ blocked.permission)

type error =
  | Blocked of blocked
  | Declined
  | Corrected of string
  | Not_found of string
  | Already_exists of string

let error_message = function
  | Blocked blocked -> blocked_message blocked
  | Declined -> "Permission declined"
  | Corrected feedback -> feedback
  | Not_found id -> "Permission request not found: " ^ id
  | Already_exists id -> "Permission request already pending: " ^ id

(* ---------- --auto / autoaccept ---------- *)

type mode = Prompt | Autoaccept

(* TUI: args.auto -> autoaccept, else config session.permissions.
   Required requests still prompt under autoaccept. *)
let mode_of ~auto ~config_mode = if auto then Autoaccept else config_mode

let auto_reply ~mode (request : request) =
  match mode with
  | Autoaccept when not request.required -> Some Once
  | _ -> None

(* run noninteractive: --auto approves once, otherwise auto-reject
   with feedback so the model continues without the action. *)
let permission_rejected_feedback =
  "This non-interactive run cannot ask the user for permission, so the \
   request was rejected. Continue without this action."

let noninteractive_reply ~auto (request : request) =
  if auto && not request.required then (Once, None)
  else (Reject, Some permission_rejected_feedback)

let noninteractive_requested_message (request : request) =
  Printf.sprintf "permission requested: %s (%s); auto-rejecting" request.action
    (String.concat ", " request.resources)


(* ---------- managed policy (managed-policy.ts) ---------- *)

(* Config policy statements in entry order (earliest-loaded first);
   the earliest match wins, so a managed deny cannot be lifted by a
   later user/project allow. *)
type managed_statement = {
  m_action : string;
  m_resource : string;
  m_effect : string; (* allow | deny *)
  m_message : string;
}

let policy_blocked_message organization =
  match organization with
  | Some name when name <> "" -> "Blocked by " ^ name ^ "'s policy"
  | Some _ -> "Blocked by your organization's policy"
  | None -> "Blocked by configuration policy"

let managed_match ?options ?tool_action ?tool_resource statements action
    resource =
  List.find_opt
    (fun statement ->
      statement.m_action = action
      && wildcard_match
           ~ignore_case:
             (ignores_case ?options
                (Option.value tool_action ~default:action)
                tool_resource)
           resource statement.m_resource)
    statements

let managed_decision statements action resource =
  match managed_match statements action resource with
  | Some statement -> statement.m_effect
  | None -> "allow"

type managed_tool_decision = Managed_deny of string | Managed_ask

let opaque_shell_denied statements action =
  let relevant =
    List.find_opt
      (fun statement ->
        statement.m_action = action
        &&
        if statement.m_effect = "allow" then
          statement.m_resource = "*" || statement.m_resource = "shell:*"
        else
          statement.m_resource = "*"
          || (String.length statement.m_resource >= 6
             && String.sub statement.m_resource 0 6 = "shell:"))
      statements
  in
  match relevant with
  | Some statement -> statement.m_effect = "deny"
  | None -> false

(* tool.use deny outranks experimental.tool.auto deny (fresh ask). *)
let managed_tool_policy ?options statements (request : request) =
  let denied =
    List.find_map
      (fun resource ->
        match
          managed_match ?options ~tool_action:request.action ~tool_resource:resource statements "tool.use"
            (request.action ^ ":" ^ resource)
        with
        | Some statement when statement.m_effect = "deny" ->
            Some statement.m_message
        | _ -> None)
      request.resources
  in
  match denied with
  | Some message -> Some (Managed_deny message)
  | None ->
    let auto_denied =
      List.exists
        (fun resource ->
          match
            managed_match ?options ~tool_action:request.action ~tool_resource:resource statements "experimental.tool.auto"
              (request.action ^ ":" ^ resource)
          with
          | Some statement -> statement.m_effect = "deny"
          | None -> false)
        request.resources
    in
    if auto_denied then Some Managed_ask
    else if
      request.action = "shell"
      && List.mem_assoc "reason" request.metadata
      && (opaque_shell_denied statements "tool.use"
         || opaque_shell_denied statements "experimental.tool.auto")
    then Some Managed_ask
    else None

let managed_save_denied ?options statements (request : request) =
  List.exists
    (fun resource ->
      match
        managed_match ?options ~tool_action:request.action ~tool_resource:resource statements "experimental.permission.save"
          (request.action ^ ":" ^ resource)
      with
      | Some statement -> statement.m_effect = "deny"
      | None -> false)
    (request.resources @ Option.value request.save ~default:[])

(* ---------- assert decision ---------- *)

type decision =
  | Allowed
  | Denied of blocked
  | Asking of request

(* evaluateInput core: configured rules first (deny wins), saved
   approvals settle asks, unattended rules settle asks for work
   nobody is present to answer, otherwise ask. *)
let decide ?options ?unattended ?(managed = []) ~policy ~saved
    (request : request) =
  let base_effect =
    evaluate_all ?options policy request.action request.resources
  in
  if base_effect = Deny then
    Denied
      {
        rules = relevant policy request.action;
        permission = request.action;
        resources = request.resources;
        reason = request.message;
      }
  else
    match managed_tool_policy ?options managed request with
    | Some (Managed_deny message) ->
        Denied
          {
            rules = relevant policy request.action;
            permission = request.action;
            resources = request.resources;
            reason = Some message;
          }
    | Some Managed_ask -> (
        match unattended with
        | None -> Asking { request with required = true; save = None }
        | Some _ ->
            Denied
              {
                rules = relevant policy request.action;
                permission = request.action;
                resources = request.resources;
                reason =
                  Some
                    (Printf.sprintf
                       "Permission %s needs approval, and nobody is \
                        present to give it"
                       request.action);
              })
    | None ->
    let save_denied = managed_save_denied ?options managed request in
    let request = if save_denied then { request with save = None } else request in
    let effective =
      if save_denied then policy else fallback policy (saved_policy saved)
    in
    let effect =
      evaluate_all ?options effective request.action request.resources
    in
    match effect with
    | Allow -> Allowed
    | Deny ->
        Denied
          {
            rules = relevant effective request.action;
            permission = request.action;
            resources = request.resources;
            reason = request.message;
          }
    | Ask -> (
        match unattended with
        | None -> Asking request
        | Some rules ->
            let settled = override effective [ rules ] in
            if
              evaluate_all ?options settled request.action request.resources
              = Allow
            then Allowed
            else
              Denied
                {
                  rules = relevant effective request.action;
                  permission = request.action;
                  resources = request.resources;
                  reason =
                    Some
                      (Printf.sprintf
                         "Permission %s needs approval, and nobody is \
                          present to give it"
                         request.action);
                })

(* An Always reply settles other pending asks only inside its own
   project scope (the original pending set is per-location, so a
   cascade can never cross projects). Same-session asks share the
   session's project; unscoped asks from other sessions fail
   closed instead of inheriting the approval. *)
let cascade_reaches (answered : request) (other : request) =
  match (answered.scope, other.scope) with
  | Some a, Some b -> a <> "" && a = b
  | _ -> other.session_id = answered.session_id

(* ---------- pending store (service reply semantics) ---------- *)

type outcome = Pending | Approved | Rejected of string option

type store = {
  mutable pending : (request * outcome ref) list;
  mutable saved : (string * string) list;
  policy : policy;
}

let create_store ~policy = { pending = []; saved = []; policy }

let ask store request =
  match decide ~policy:store.policy ~saved:store.saved request with
  | Allowed -> Ok Allow
  | Denied _ -> Ok Deny
  | Asking request ->
      if List.exists (fun (r, _) -> r.id = request.id) store.pending then
        Error (Already_exists request.id)
      else begin
        store.pending <- store.pending @ [ (request, ref Pending) ];
        Ok Ask
      end

let list_pending store = List.map fst store.pending

let reply store ~request_id ~reply ?message () =
  match List.find_opt (fun (r, _) -> r.id = request_id) store.pending with
  | None -> Error (Not_found request_id)
  | Some (existing, outcome) ->
      let remove id =
        store.pending <- List.filter (fun (r, _) -> r.id <> id) store.pending
      in
      (match reply with
      | Reject ->
          outcome := Rejected message;
          remove request_id;
          (* Reject cascades to pending asks from the same message. *)
          let cascaded =
            List.filter
              (fun (r, _) ->
                r.session_id = existing.session_id
                &&
                match (r.source, existing.source) with
                | Some a, Some b -> a.message_id = b.message_id
                | None, None -> true
                | _ -> false)
              store.pending
          in
          List.iter
            (fun (r, o) ->
              o := Rejected message;
              remove r.id)
            cascaded
      | Once ->
          outcome := Approved;
          remove request_id
      | Always ->
          (match existing.save with
          | Some resources when not existing.required ->
              List.iter
                (fun resource ->
                  if not (List.mem (existing.action, resource) store.saved)
                  then
                    store.saved <-
                      store.saved @ [ (existing.action, resource) ])
                resources
          | _ -> ());
          outcome := Approved;
          remove request_id;
          (* Saved approvals settle other pending asks they now allow. *)
          if existing.save <> None && existing.save <> Some [] then
            List.iter
              (fun (r, o) ->
                if (not r.required) && cascade_reaches existing r then
                  match
                    decide ~policy:store.policy ~saved:store.saved r
                  with
                  | Allowed ->
                      o := Approved;
                      remove r.id
                  | _ -> ())
              store.pending);
      Ok ()

(* ---------- blocking ask registry (serve surface) ----------
   A tool running on a serve worker thread registers its ask and
   blocks; the permission reply route resolves it. This is the
   same pending set the list/get/reply handlers read, so an ask
   raised by a real tool is visible and answerable over HTTP. *)

type waiter = {
  request : request;
  seq : int;
  mutable answer : (reply * string option) option;
}

let waiter_seq = ref 0

(* Bus publication seam: the serve producer registers here so
   permission.asked/replied reach SSE subscribers (original
   ephemeral bus events); headless surfaces leave it unset. *)
type event =
  | Asked of request
  | Replied of { session_id : string; request_id : string; reply : reply }

let event_hook : (event -> unit) ref = ref (fun _ -> ())
let set_event_hook hook = event_hook := hook
let emit_event event = try !event_hook event with _ -> ()

let waiters : (string, waiter) Hashtbl.t = Hashtbl.create 16
let waiters_mutex = Mutex.create ()
let waiters_cond = Condition.create ()

let pending_requests () =
  Mutex.lock waiters_mutex;
  let requests =
    Hashtbl.fold
      (fun _ waiter acc ->
        if waiter.answer = None then waiter :: acc else acc)
      waiters []
    |> List.sort (fun a b -> compare a.seq b.seq)
    |> List.map (fun waiter -> waiter.request)
  in
  Mutex.unlock waiters_mutex;
  requests

let find_pending request_id =
  Mutex.lock waiters_mutex;
  let found =
    match Hashtbl.find_opt waiters request_id with
    | Some waiter when waiter.answer = None -> Some waiter.request
    | _ -> None
  in
  Mutex.unlock waiters_mutex;
  found

let register_pending request =
  Mutex.lock waiters_mutex;
  let exists = Hashtbl.mem waiters request.id in
  if not exists then begin
    incr waiter_seq;
    Hashtbl.replace waiters request.id
      { request; seq = !waiter_seq; answer = None }
  end;
  Mutex.unlock waiters_mutex;
  if not exists then emit_event (Asked request);
  not exists

let remove_pending request_id =
  Mutex.lock waiters_mutex;
  Hashtbl.remove waiters request_id;
  Mutex.unlock waiters_mutex

(* Permission.forSession: pending asks raised by one session. *)
let for_session session_id =
  List.filter
    (fun request -> request.session_id = session_id)
    (pending_requests ())

(* InteractionSettlement.settle on SessionEvent.Deleted: a deleted
   session's pending asks are rejected at the owner, standalone
   asks included, instead of staying unanswerable. Blocked waiters
   wake with the reject; entries leave the pending set. *)
let reject_session session_id =
  Mutex.lock waiters_mutex;
  let doomed =
    Hashtbl.fold
      (fun id waiter acc ->
        if waiter.request.session_id = session_id then id :: acc else acc)
      waiters []
  in
  List.iter
    (fun id ->
      match Hashtbl.find_opt waiters id with
      | Some waiter ->
          if waiter.answer = None then waiter.answer <- Some (Reject, None);
          Hashtbl.remove waiters id
      | None -> ())
    doomed;
  Condition.broadcast waiters_cond;
  Mutex.unlock waiters_mutex

(* Resolve a pending ask; returns false when unknown/already
   answered. Reject cascades to pending asks from the same
   session+message, matching the store reply semantics above. *)
let resolve_pending ~request_id ~reply ?message () =
  Mutex.lock waiters_mutex;
  match Hashtbl.find_opt waiters request_id with
  | None ->
      Mutex.unlock waiters_mutex;
      false
  | Some waiter when waiter.answer <> None ->
      Mutex.unlock waiters_mutex;
      false
  | Some waiter ->
      let answered = ref [ waiter ] in
      waiter.answer <- Some (reply, message);
      (if reply = Always && not waiter.request.required then
         match waiter.request.save with
         | Some (_ :: _ as save) ->
             Hashtbl.iter
               (fun _ other ->
                 if
                   other.answer = None && not other.request.required
                   && cascade_reaches waiter.request other.request
                   && other.request.action = waiter.request.action
                   && List.for_all
                        (fun resource ->
                          List.exists
                            (fun pattern ->
                              wildcard_match
                                ~ignore_case:
                                  (ignores_case other.request.action
                                     (Some resource))
                                resource pattern)
                            save)
                        other.request.resources
                 then begin
                  other.answer <- Some (Always, message);
                  answered := other :: !answered
                end)
               waiters
         | _ -> ());
      (if reply = Reject then
         Hashtbl.iter
           (fun _ other ->
             if
               other.request.session_id = waiter.request.session_id
               &&
               match (other.request.source, waiter.request.source) with
               | Some a, Some b -> a.message_id = b.message_id
               | None, None -> true
               | _ -> false
             then
               if other.answer = None then begin
                 other.answer <- Some (Reject, message);
                 answered := other :: !answered
               end)
           waiters);
      Condition.broadcast waiters_cond;
      let answered = !answered in
      Mutex.unlock waiters_mutex;
      List.iter
        (fun waiter ->
          match waiter.answer with
          | Some (reply, _) ->
              emit_event
                (Replied
                   {
                     session_id = waiter.request.session_id;
                     request_id = waiter.request.id;
                     reply;
                   })
          | None -> ())
        answered;
      true

(* Block until the ask is answered through [resolve_pending]. *)
let wait_reply request =
  Mutex.lock waiters_mutex;
  let waiter, fresh =
    match Hashtbl.find_opt waiters request.id with
    | Some waiter -> (waiter, false)
    | None ->
        incr waiter_seq;
        let waiter = { request; seq = !waiter_seq; answer = None } in
        Hashtbl.replace waiters request.id waiter;
        (waiter, true)
  in
  Mutex.unlock waiters_mutex;
  if fresh then emit_event (Asked request);
  Mutex.lock waiters_mutex;
  while waiter.answer = None do
    Condition.wait waiters_cond waiters_mutex
  done;
  let answer = Option.get waiter.answer in
  Hashtbl.remove waiters request.id;
  Mutex.unlock waiters_mutex;
  answer
end

(* ---- driver ---- *)
open Permission

let rule action resource effect = { action; resource; effect }

let () =
  List.iter
    (fun (input, pattern) ->
      Printf.printf "match %S ~ %S = %b\n" input pattern
        (wildcard_match input pattern))
    [
      ("read", "read");
      ("read", "rea?");
      ("read", "rea");
      ("src/main.ml", "src/*.ml");
      ("src/lib/main.ml", "src/*.ml");
      ("src/lib/main.ml", "src/*");
      (".env", "*.env");
      (".env.local", "*.env.*");
      (".env.example", "*.env.example");
      ("anything", "*");
      ("", "*");
      ("", "?");
      ("a", "?");
      ("ab", "?");
      ("shell", "sh*ll");
      ("README.md", "*.MD");
    ];
  Printf.printf "match icase README.md ~ *.MD = %b\n"
    (wildcard_match ~ignore_case:true "README.md" "*.MD");
  let policy =
    from_rules
      [
        explore_permissions;
        [ rule "read" "secrets/*" Deny; rule "edit" "src/*" Allow ];
      ]
  in
  List.iter
    (fun (action, resource) ->
      let r = evaluate policy action resource in
      Printf.printf "eval %s %s -> %s (%s %s)\n" action resource
        (effect_to_string r.effect) r.action r.resource)
    [
      ("read", "src/main.ml");
      ("read", ".env");
      ("read", ".env.example");
      ("read", "secrets/key.pem");
      ("edit", "src/main.ml");
      ("edit", "docs/readme.md");
      ("subagent", "explore");
      ("question", "*");
      ("webfetch", "https://example.com");
    ];
  Printf.printf "eval_all read [ok; .env] = %s\n"
    (effect_to_string
       (evaluate_all policy "read" [ "src/main.ml"; ".env" ]));
  Printf.printf "eval_all read [ok; ok2] = %s\n"
    (effect_to_string
       (evaluate_all policy "read" [ "src/a.ml"; "src/b.ml" ]));
  Printf.printf "denied subagent=%b has_deny read=%b\n"
    (is_action_denied policy "subagent")
    (has_deny policy "read");
  (match
     Json.parse
       "[{\"action\":\"shell\",\"resource\":\"git *\",\"effect\":\"allow\"},\
        {\"action\":\"shell\",\"resource\":\"rm *\",\"effect\":\"deny\"},\
        {\"action\":\"bogus\"},\
        {\"action\":\"read\",\"resource\":\"*\",\"effect\":\"maybe\"}]"
   with
   | Error e -> Printf.printf "rules json error %s\n" (Json.error_to_string e)
   | Ok json ->
       let rules = rules_of_json (Some json) in
       Printf.printf "rules_of_json count=%d\n" (List.length rules);
       let p = policy_for build_permissions (Some json) in
       List.iter
         (fun (action, resource) ->
           Printf.printf "json eval %s %S -> %s\n" action resource
             (effect_to_string (evaluate p action resource).effect))
         [
           ("shell", "git status");
           ("shell", "rm -rf /");
           ("shell", "ls");
           ("question", "*");
         ]);
  List.iter
    (fun a -> Printf.printf "normalize %s -> %s\n" a (normalize_action a))
    [ "write"; "patch"; "apply_patch"; "task"; "bash"; "read";
      "experimental_image_generate" ];
  let expanded =
    expand_permissions ~home:"/home/dev"
      [
        rule "read" "~/notes/*.md" Allow;
        rule "edit" "$HOME/src/../docs/*" Ask;
        rule "shell" "~/bin/*" Allow;
        rule "read" "~" Allow;
      ]
  in
  List.iter
    (fun (r : rule) ->
      Printf.printf "expand %s %s %s\n" r.action r.resource
        (effect_to_string r.effect))
    expanded;
  List.iter
    (fun url ->
      Printf.printf "site %s -> [%s]\n" url (String.concat "; " (site url)))
    [
      "https://example.com/path?q=1";
      "http://sub.example.com:8080/a";
      "https://*.example.com/x";
      "not a url";
    ];
  let req action resources =
    make_request ~id:"per_1" ~session_id:"ses_1" ~action ~resources ()
  in
  let show_decision label = function
    | Allowed -> Printf.printf "decide %s allowed\n" label
    | Denied b ->
        Printf.printf "decide %s denied permission=%s resources=[%s] rules=%d\n"
          label b.permission
          (String.concat "; " b.resources)
          (List.length b.rules)
    | Asking r ->
        Printf.printf "decide %s asking action=%s required=%b\n" label
          r.action r.required
  in
  show_decision "read-src"
    (decide ~policy ~saved:[] (req "read" [ "src/main.ml" ]));
  show_decision "read-secret"
    (decide ~policy ~saved:[] (req "read" [ "secrets/key.pem" ]));
  show_decision "edit-docs"
    (decide ~policy ~saved:[] (req "edit" [ "docs/readme.md" ]));
  show_decision "edit-docs-ask"
    (decide ~policy:(from_rules [ build_permissions ]) ~saved:[]
       (req "edit" [ "docs/readme.md" ]));
  show_decision "edit-docs-saved"
    (decide ~policy:(from_rules [ build_permissions ])
       ~saved:[ ("edit", "docs/*") ]
       (req "edit" [ "docs/readme.md" ]));
  let meta_req =
    make_request ~id:"per_2" ~session_id:"ses_1" ~action:"read"
      ~resources:[ "src/main.ml" ]
      ~metadata_json:
        [
          ("count", Message.Int 3);
          ("ratio", Message.Float 0.5);
          ("flags", Message.Array [ Message.Bool true; Message.Null ]);
          ("nested", Message.Object [ ("k", Message.String "v") ]);
        ]
      ()
  in
  Printf.printf "metadata_json=%s\n"
    (match metadata_json meta_req with
     | Some json -> Json.to_string json
     | None -> "<none>");
  let pid = create_id () in
  Printf.printf "per id prefix=%s len=%d\n" (String.sub pid 0 4)
    (String.length pid)
