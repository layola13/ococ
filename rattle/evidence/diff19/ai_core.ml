(* Substitute: verbatim extract of lib/ai_core.ml lines 162-482
   (partial-JSON section: Allow / Partial_json / Malformed_json /
   repair_json / parse_partial), frozen oracle, unmodified. *)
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
