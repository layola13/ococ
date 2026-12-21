(* Differential oracle for the message crate (Message.json
   values). The runner extracts the json type verbatim from
   lib/message.ml into a Message module. *)

let esc s =
  let buf = Buffer.create (String.length s * 2) in
  String.iter
    (fun c ->
      let b = Char.code c in
      if b >= 32 && b <= 126 && b <> 92 then Buffer.add_char buf c
      else if b = 92 then Buffer.add_string buf "\\\\"
      else Printf.bprintf buf "\\x%02x" b)
    s;
  Buffer.contents buf

(* NaN sign/payload is unobservable in SLA (GAPS.md G6): both
   sides canonicalize NaN to 0x7ff8000000000000. Every non-NaN
   value is compared by exact bits. *)
let hexbits f =
  if f <> f then "7ff8000000000000"
  else Printf.sprintf "%016Lx" (Int64.bits_of_float f)

let rec json_canon (j : Message.json) =
  match j with
  | Message.Null -> "null"
  | Message.Bool b -> if b then "true" else "false"
  | Message.Int v -> string_of_int v
  | Message.Float f -> "F" ^ hexbits f
  | Message.String s -> "S" ^ esc s
  | Message.Array items ->
      "[" ^ String.concat "," (List.map json_canon items) ^ "]"
  | Message.Object fields ->
      "{"
      ^ String.concat ","
          (List.map (fun (k, v) -> esc k ^ ":" ^ json_canon v) fields)
      ^ "}"

(* P1 expansion: constructor tags, json_float_value mirror
   (Float payload, 0.0 for every other variant, as in
   message.sla), int/float boundaries, raw bit-pattern
   round trips, all-byte strings/keys, nesting/wide/mixed
   shapes. Every line is mirrored by message_harness.sla. *)
let tag (j : Message.json) =
  match j with
  | Message.Null -> "null"
  | Message.Bool _ -> "bool"
  | Message.Int _ -> "int"
  | Message.Float _ -> "float"
  | Message.String _ -> "string"
  | Message.Array _ -> "array"
  | Message.Object _ -> "object"

let float_value (j : Message.json) =
  match j with Message.Float f -> f | _ -> 0.0

let raw_bits sign biased frac =
  Int64.logor
    (Int64.shift_left (Int64.of_int sign) 63)
    (Int64.logor
       (Int64.shift_left (Int64.of_int biased) 52)
       (Int64.of_int frac))

let byte_string b = String.make 1 (Char.chr b)

let repeat_string s n =
  let buf = Buffer.create (String.length s * n) in
  for _ = 1 to n do
    Buffer.add_string buf s
  done;
  Buffer.contents buf

let () =
  let vals : Message.json list =
    [
      Message.Null;
      Message.Bool true;
      Message.Bool false;
      Message.Int 0;
      Message.Int (-1);
      Message.Int max_int;
      Message.Int min_int;
      Message.Float 2.25;
      Message.Float (-0.0);
      Message.Float infinity;
      Message.Float (0.0 /. 0.0);
      Message.String "";
      Message.String "a\"b\\c";
      Message.String "\xc3\xa9";
      Message.String "a\000b";
      Message.Array [];
      Message.Array
        [ Message.Int 1; Message.String "x"; Message.Array [ Message.Bool true ] ];
      Message.Object [];
      Message.Object
        [ ("b", Message.Int 2); ("a", Message.Int 1); ("c", Message.Null) ];
      Message.Object
        [
          ( "nested",
            Message.Object [ ("x", Message.Array [ Message.Float 0.5 ]) ] );
        ];
      Message.String "a\nb\tc";
    ]
  in
  List.iteri (fun i v -> Printf.printf "V%d %s\n" i (json_canon v)) vals;
  List.iteri
    (fun k f -> Printf.printf "W%d bits=%s\n" k (hexbits f))
    [ 2.25; -61.0; 0.1 ];
  (* I: int boundaries (63-bit OCaml int edges) + sequence *)
  let ints =
    [
      2; -2; 3; -3; 127; 128; 255; 256; -128; -129; 32767; 32768;
      -32768; -32769; 65535; 65536; (1 lsl 30) - 1; 1 lsl 30;
      (1 lsl 30) + 1; -((1 lsl 30) - 1); -(1 lsl 30);
      (1 lsl 31) - 1; 1 lsl 31; -((1 lsl 31) - 1); -(1 lsl 31);
      (1 lsl 32) - 1; 1 lsl 32; -(1 lsl 32);
      (1 lsl 52) - 1; 1 lsl 52; (1 lsl 52) + 1; -(1 lsl 52);
      (1 lsl 61) - 1; 1 lsl 61; -(1 lsl 61);
      max_int; min_int;
      max_int - 1; max_int - 2; min_int + 1; min_int + 2;
      1000000007; -1000000007; 123456789012345; -123456789012345;
    ]
  in
  List.iteri
    (fun k v -> Printf.printf "I%d %s\n" k (json_canon (Message.Int v)))
    ints;
  for i = -25 to 25 do
    Printf.printf "Iq%d %s\n" (i + 25)
      (json_canon (Message.Int ((i * i) - (3 * i) + 7)))
  done;
  (* F: float boundaries, arithmetic sequences, powers of two *)
  let floats =
    [
      0.0; -0.0; 1.0; -1.0; 0.5; -0.5; 1.5; 3.141592653589793;
      -3.141592653589793; 2.718281828459045; 1.0 /. 3.0; 2.0 /. 3.0;
      10.0 /. 3.0; sqrt 2.0; 1e6; 1e15; 1e16; 9007199254740992.0;
      9007199254740993.0; 1e100; 1e308; -1e308; max_float; -. max_float;
      min_float; -. min_float; epsilon_float; 1e-100; 1e-300; 1e-308;
      5e-324; -5e-324; 1e-323; 2.2250738585072014e-308;
      123456.789; -987.654321; 0.1; 0.2; 0.3; 0.1 +. 0.2;
      infinity; neg_infinity; nan; -1.0 /. 0.0; 1.0 /. -0.0;
    ]
  in
  List.iteri
    (fun k f ->
      Printf.printf "F%d %s val=%s\n" k
        (json_canon (Message.Float f))
        (hexbits (float_value (Message.Float f))))
    floats;
  for i = -20 to 20 do
    Printf.printf "Fq%d %s\n" (i + 20)
      (json_canon (Message.Float (float_of_int i *. 0.1)))
  done;
  for i = 1 to 20 do
    Printf.printf "Fr%d %s %s\n" i
      (json_canon (Message.Float (1.0 /. float_of_int i)))
      (json_canon (Message.Float (-1.0 /. float_of_int i)))
  done;
  let p = ref 1.0 in
  for k = 0 to 20 do
    Printf.printf "Fp%d %s\n" k (json_canon (Message.Float !p));
    p := !p *. 2.0
  done;
  let p = ref 1.0 in
  for k = 0 to 20 do
    Printf.printf "Fn%d %s\n" k (json_canon (Message.Float !p));
    p := !p /. 2.0
  done;
  (* R: raw bit patterns -> Float -> value bits (NaN payloads
     canonicalize on both sides, G6) *)
  let raws =
    [
      (0, 0, 0); (1, 0, 0); (0, 0, 1); (1, 0, 1); (0, 0, 2);
      (0, 0, 12345); (0, 1, 0); (1, 1, 0); (0, 1, 1);
      (0, 1023, 0); (1, 1023, 0); (0, 1023, 1);
      (0, 1024, 0); (0, 2046, 0); (1, 2046, 0);
      (0, 2047, 0); (1, 2047, 0);
      (0, 2047, 1); (0, 2047, 2251799813685248);
      (1, 2047, 2251799813685248); (0, 2047, 4503599627370495);
      (0, 500, 987654321); (1, 1500, 123456789);
      (0, 1022, 4503599627370495); (1, 2, 4503599627370495);
    ]
  in
  List.iteri
    (fun k (sign, biased, frac) ->
      let f = Int64.float_of_bits (raw_bits sign biased frac) in
      Printf.printf "R%d %s val=%s\n" k
        (json_canon (Message.Float f))
        (hexbits (float_value (Message.Float f))))
    raws;
  (* S: every single byte as a string, escapes, UTF-8 shapes,
     invalid sequences, long/repeated strings *)
  for b = 0 to 255 do
    Printf.printf "S%d %s\n" b (json_canon (Message.String (byte_string b)))
  done;
  let strings =
    [
      "hello"; "hello world"; "  leading"; "trailing  "; "\r\n";
      "\x7f\x80\xff"; "\xc3\xa9\xc3\xa8"; "\xe4\xb8\xad\xe6\x96\x87";
      "\xf0\x9f\x98\x80"; "\xc0\x80"; "\xed\xa0\x80"; "\xf4\x90\x80\x80";
      "\xe4\xb8"; "\xf0\x9f\x98"; "a\xffb"; "\"quoted\"";
      "'single'"; "back\\slash\\\\"; "tab\tsep"; "null\x00inside\x00";
      repeat_string "a" 100; repeat_string "ab" 50;
      repeat_string "\xc3\xa9" 40; repeat_string "0123456789" 30;
      String.make 64 'x'; String.make 65 'y';
    ]
  in
  List.iteri
    (fun k s -> Printf.printf "Sx%d %s\n" k (json_canon (Message.String s)))
    strings;
  (* K: object keys: every 8th byte, empty/dup/escape keys *)
  for b = 0 to 31 do
    let key = byte_string (b * 8) in
    Printf.printf "K%d %s\n" b
      (json_canon (Message.Object [ (key, Message.Int b) ]))
  done;
  let key_objs =
    [
      Message.Object [ ("", Message.Int 1) ];
      Message.Object [ ("a", Message.Int 1); ("a", Message.Int 2) ];
      Message.Object
        [ ("a", Message.Int 1); ("a", Message.Int 1); ("a", Message.Int 1) ];
      Message.Object [ ("a\"b", Message.Bool true); ("c\\d", Message.Null) ];
      Message.Object [ ("\x00", Message.Int 0); ("\xff", Message.Int 255) ];
      Message.Object [ (repeat_string "k" 80, Message.String "v") ];
      Message.Object
        [ ("z", Message.Int 26); ("y", Message.Int 25); ("x", Message.Int 24) ];
      Message.Object
        [ ("10", Message.Int 10); ("2", Message.Int 2); ("1", Message.Int 1) ];
    ]
  in
  List.iteri
    (fun k v -> Printf.printf "Kx%d %s\n" k (json_canon v))
    key_objs;
  (* A: nesting depth, wide shapes, mixed generated shapes *)
  let deep_arr = ref (Message.Int 42) in
  for d = 0 to 30 do
    Printf.printf "Da%d %s\n" d (json_canon !deep_arr);
    deep_arr := Message.Array [ !deep_arr ]
  done;
  let deep_obj = ref (Message.String "leaf") in
  for d = 0 to 30 do
    Printf.printf "Do%d %s\n" d (json_canon !deep_obj);
    deep_obj := Message.Object [ ("n", !deep_obj) ]
  done;
  let wide_arr =
    Message.Array (List.init 50 (fun i -> Message.Int (i * i)))
  in
  Printf.printf "Wa %s\n" (json_canon wide_arr);
  let wide_obj =
    Message.Object
      (List.init 50 (fun i -> (Printf.sprintf "k%d" i, Message.Int i)))
  in
  Printf.printf "Wo %s\n" (json_canon wide_obj);
  for i = 0 to 40 do
    let v =
      Message.Object
        [
          ("i", Message.Int i);
          ("s", Message.String (Printf.sprintf "v%d" i));
          ( "a",
            Message.Array
              [ Message.Bool (i mod 2 = 0); Message.Float (float_of_int i /. 7.0);
                Message.Null ] );
          ("o", Message.Object [ ("x", Message.Int (-i)) ]);
        ]
    in
    Printf.printf "M%d %s\n" i (json_canon v)
  done;
  let mixed =
    [
      Message.Array [ Message.Array []; Message.Object []; Message.Array [ Message.Object [] ] ];
      Message.Object [ ("a", Message.Array []); ("b", Message.Object []) ];
      Message.Array [ Message.Null; Message.Null; Message.Null ];
      Message.Array [ Message.Bool true; Message.Bool false; Message.Bool true ];
      Message.Object
        [ ("arr", Message.Array [ Message.Object [ ("deep", Message.Array [ Message.Int 1 ]) ] ]) ];
      Message.Array
        (List.init 10 (fun i -> Message.Object [ ("i", Message.Int i) ]));
      Message.Object
        (List.init 10 (fun i ->
             (Printf.sprintf "f%d" i, Message.Array [ Message.Int i; Message.Int (-i) ])));
    ]
  in
  List.iteri
    (fun k v -> Printf.printf "Mx%d %s\n" k (json_canon v))
    mixed;
  (* T: tag + float_value for every constructor shape *)
  let tagged =
    [
      Message.Null; Message.Bool true; Message.Bool false;
      Message.Int 0; Message.Int max_int; Message.Float 0.0;
      Message.Float (-0.0); Message.Float nan; Message.String "";
      Message.String "x"; Message.Array []; Message.Array [ Message.Null ];
      Message.Object []; Message.Object [ ("a", Message.Float 1.5) ];
    ]
  in
  List.iteri
    (fun k v ->
      Printf.printf "T%d %s %s val=%s\n" k (tag v) (json_canon v)
        (hexbits (float_value v)))
    tagged

(* ---- P2 face3: rest of lib/message.ml ---- *)
let ms_hex64 v = Printf.sprintf "%016Lx" v
let ms_fbits f =
  if f <> f then "7ff8000000000000"
  else ms_hex64 (Int64.bits_of_float f)

let rec ms_json (j : Message.json) =
  match j with
  | Message.Null -> "null"
  | Message.Bool b -> if b then "true" else "false"
  | Message.Int v -> "i:" ^ string_of_int v
  | Message.Float f -> "f:" ^ ms_fbits f
  | Message.String s -> "s:" ^ esc s
  | Message.Array items -> ms_json_list items
  | Message.Object fields -> ms_fields fields

and ms_json_list items =
  "[" ^ String.concat "," (List.map ms_json items) ^ "]"

and ms_fields fields =
  "{"
  ^ String.concat ","
      (List.map (fun (k, v) -> esc k ^ ":" ^ ms_json v) fields)
  ^ "}"

let ms_opt = function None -> "-" | Some s -> esc s
let ms_opt_i = function None -> "-" | Some v -> string_of_int v
let ms_opt_i64 = function None -> "-" | Some v -> Int64.to_string v
let ms_opt_bits = function None -> "-" | Some f -> ms_fbits f
let ms_opt_fields = function None -> "-" | Some f -> ms_fields f
let ms_opt_json_list = function
  | None -> "-"
  | Some items -> ms_json_list items

let ms_model (r : Message.model_ref) =
  esc r.providerID ^ "/" ^ esc r.id
  ^ (match r.variant with None -> "" | Some v -> "#" ^ esc v)

let ms_opt_model = function None -> "-" | Some r -> ms_model r

let ms_error (e : Message.error) =
  Printf.sprintf "err(%s,%s,%s,%s)" (esc e.type_) (esc e.message)
    (ms_opt_i e.status) (ms_opt_i e.retryAfterMs)

let ms_opt_error = function None -> "-" | Some e -> ms_error e

let ms_tokens (t : Message.tokens) =
  Printf.sprintf "tok(%s,%s,%s,%s,%s)" (ms_fbits t.input)
    (ms_fbits t.output) (ms_fbits t.reasoning)
    (ms_fbits t.cache_read) (ms_fbits t.cache_write)

let ms_opt_tokens = function None -> "-" | Some t -> ms_tokens t

let ms_tool_content = function
  | Message.ToolText { text } -> "text(" ^ esc text ^ ")"
  | Message.ToolFile { uri; mime; name } ->
      Printf.sprintf "file(%s,%s,%s)" (esc uri) (esc mime)
        (ms_opt name)

let ms_tc_list items =
  "[" ^ String.concat "," (List.map ms_tool_content items) ^ "]"

let ms_state = function
  | Message.Streaming { input } -> "streaming(" ^ esc input ^ ")"
  | Message.Running { input; metadata; data } ->
      Printf.sprintf "running(%s,%s,%s)" (ms_fields input)
        (ms_fields metadata)
        (match data with None -> "-" | Some j -> ms_json j)
  | Message.Completed { input; content; metadata } ->
      Printf.sprintf "completed(%s,%s,%s)" (ms_fields input)
        (ms_tc_list content) (ms_opt_fields metadata)
  | Message.Error { input; error; content; metadata } ->
      Printf.sprintf "error(%s,%s,%s,%s)" (ms_fields input)
        (ms_error error)
        (match content with None -> "-" | Some c -> ms_tc_list c)
        (ms_opt_fields metadata)

let ms_content = function
  | Message.Text { text; native } ->
      Printf.sprintf "text(%s,%s)" (esc text) (ms_opt_fields native)
  | Message.Reasoning { text; native; time_created; time_completed } ->
      Printf.sprintf "reasoning(%s,%s,%s,%s)" (esc text)
        (ms_opt_fields native) (ms_opt_i64 time_created)
        (ms_opt_i64 time_completed)
  | Message.Compaction_part { provider; id; encrypted; text } ->
      Printf.sprintf "compaction(%s,%s,%s,%s)" (esc provider)
        (ms_opt id) (ms_opt encrypted) (ms_opt text)
  | Message.Tool t ->
      Printf.sprintf "tool(%s,%s,%s,%s,%s,%Ld,%s,%s)" (esc t.id)
        (esc t.name)
        (match t.executed with
         | None -> "-"
         | Some b -> if b then "true" else "false")
        (ms_opt_fields t.native) (ms_state t.state) t.time_created
        (ms_opt_i64 t.time_ran) (ms_opt_i64 t.time_completed)

let ms_content_list items =
  "[" ^ String.concat "," (List.map ms_content items) ^ "]"

let ms_snapshot (s : Message.assistant_snapshot) =
  Printf.sprintf "snap(%s,%s,%s)" (ms_opt s.start) (ms_opt s.end_)
    (match s.files with
     | None -> "-"
     | Some files -> "[" ^ String.concat "," (List.map esc files) ^ "]")

let ms_retry (r : Message.assistant_retry) =
  Printf.sprintf "retry(%d,%Ld,%s)" r.attempt r.at (ms_error r.error)

let ms_location (l : Message.location_ref) =
  Printf.sprintf "loc(%s,%s)" (esc l.directory) (ms_opt l.workspaceID)

let ms_shell_output (o : Message.shell_output) =
  Printf.sprintf "out(%s,%d,%d,%s)" (esc o.output) o.cursor o.size
    (if o.truncated then "true" else "false")

let ms_compaction_status = function
  | Message.Compaction_running { summary } ->
      "running(" ^ esc summary ^ ")"
  | Message.Compaction_completed c ->
      Printf.sprintf "completed(%s,%s,%s,%s,%s,%s,%s)"
        (ms_opt_model c.model) (ms_opt c.credentialID)
        (ms_opt_json_list c.native_messages)
        (ms_fields c.native_extra) (esc c.summary)
        (ms_opt_bits c.cost) (ms_opt_tokens c.tokens)
  | Message.Compaction_failed { error; cost; tokens } ->
      Printf.sprintf "failed(%s,%s,%s)" (ms_error error)
        (ms_opt_bits cost) (ms_opt_tokens tokens)

let ms_extra (m : Message.t) =
    match m with
    | Message.User u ->
        Printf.sprintf "user(%s,%s,%s,%s)" (esc u.text)
          (ms_opt_json_list u.files) (ms_opt_json_list u.agents)
          (ms_opt_json_list u.skills)
    | Message.Assistant a ->
        Printf.sprintf
          "assistant(%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s)"
          (esc a.agent) (ms_model a.model) (ms_opt a.credentialID)
          (ms_content_list a.content)
          (match a.snapshot with
           | None -> "-"
           | Some s -> ms_snapshot s)
          (ms_opt a.finish) (ms_opt a.rawFinish)
          (ms_opt_fields a.native) (ms_opt_bits a.cost)
          (ms_opt_tokens a.tokens) (ms_opt_error a.error)
          (match a.retry with None -> "-" | Some r -> ms_retry r)
          (ms_opt_i64 a.time_first_token)
          (ms_opt_i64 a.time_streamed)
          (ms_opt_i64 a.time_completed)
    | Message.System s ->
        Printf.sprintf "system(%s,%s)" (esc s.text)
          (ms_opt s.description)
    | Message.Synthetic s ->
        Printf.sprintf "synthetic(%s,%s)" (esc s.text)
          (ms_opt s.description)
    | Message.AgentSelected a ->
        Printf.sprintf "agent(%s,%s)" (esc a.agent) (ms_opt a.previous)
    | Message.ModelSelected a ->
        Printf.sprintf "model(%s,%s)" (ms_model a.model)
          (ms_opt_model a.previous)
    | Message.Idle a ->
        Printf.sprintf "idle(%s,%s)" (esc a.outcome)
          (ms_opt_error a.error)
    | Message.Compaction a ->
        Printf.sprintf "compaction(%s,%s)" (esc a.reason)
          (ms_compaction_status a.status)
    | Message.LocationSwitched a ->
        Printf.sprintf "location(%s,%s,%s,%s)" (ms_location a.location)
          (ms_opt a.projectID) (ms_opt a.subpath)
          (match a.previous with
           | None -> "-"
           | Some (loc, p, s) ->
               Printf.sprintf "prev(%s,%s,%s)" (ms_location loc)
                 (ms_opt p) (ms_opt s))
    | Message.Skill a ->
        Printf.sprintf "skill(%s,%s,%s)" (esc a.skill) (esc a.name)
          (esc a.text)
    | Message.Shell a ->
        Printf.sprintf "shell(%s,%s,%s,%s,%s,%s)" (esc a.shellID)
          (esc a.command) (esc a.status) (ms_opt_bits a.exit)
          (match a.output with
           | None -> "-"
           | Some o -> ms_shell_output o)
          (ms_opt_i64 a.time_completed)

let ms_dump tag (m : Message.t) =
  let base = Message.base_of m in
  let common =
    Printf.sprintf "MSG %s type=%s id=%s tc=%Ld md=%s text=%s llm=%s"
      tag (Message.type_name m) (esc (Message.id m))
      (Message.time_created m) (ms_opt_fields base.metadata)
      (esc (Message.text_of m))
      (ms_opt (Message.llm_user_text m))
  in
  let extra = ms_extra m in
  Printf.printf "%s %s\n" common extra


(* Identifier with injected timestamp/random: algorithm copied
   from lib/message.ml Identifier.create (host time/random are
   injected on the SLA side; exactness of the time/counter/
   descending encoding is what is compared). *)
let ms_ident_state = ref (0L, 0)

let ms_ident_create ~descending ~timestamp_ms ~random_idx =
  let last, counter = !ms_ident_state in
  let counter = if timestamp_ms <> last then 0 else counter in
  let counter = counter + 1 in
  ms_ident_state := (timestamp_ms, counter);
  let current =
    Int64.add (Int64.shift_left timestamp_ms 12)
      (Int64.of_int counter)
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
        let nibble =
          if i mod 2 = 0 then byte lsr 4 else byte land 0xf
        in
        "0123456789abcdef".[nibble])
  in
  let chars =
    "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
  in
  let random = String.init 14 (fun i -> chars.[random_idx.(i)]) in
  time ^ random

let () =
  let rand_a = Array.init 14 (fun i -> i * 4 mod 62) in
  let rand_b = Array.make 14 61 in
  let rand_c = Array.init 14 (fun i -> 61 - i) in
  ms_ident_state := (0L, 0);
  Printf.printf "ID0 %s\n"
    (ms_ident_create ~descending:false ~timestamp_ms:1700000000000L
       ~random_idx:rand_a);
  Printf.printf "ID1 %s\n"
    (ms_ident_create ~descending:false ~timestamp_ms:1700000000000L
       ~random_idx:rand_b);
  Printf.printf "ID2 %s\n"
    (ms_ident_create ~descending:false ~timestamp_ms:1700000000001L
       ~random_idx:rand_c);
  Printf.printf "ID3 %s\n"
    (ms_ident_create ~descending:true ~timestamp_ms:1700000000001L
       ~random_idx:rand_a);
  ms_ident_state := (1000L, 4095);
  Printf.printf "ID4 %s\n"
    (ms_ident_create ~descending:false ~timestamp_ms:1000L
       ~random_idx:rand_b);
  Printf.printf "ID5 %s\n"
    (ms_ident_create ~descending:true ~timestamp_ms:0L
       ~random_idx:rand_c);
  ms_ident_state := (0L, 0);
  Printf.printf "ID6 msg_%s\n"
    (ms_ident_create ~descending:false ~timestamp_ms:42L
       ~random_idx:rand_a);
  Printf.printf "ID7 ses_%s\n"
    (ms_ident_create ~descending:true ~timestamp_ms:42L
       ~random_idx:rand_a);
  (* real create_id/create_session_id shape properties *)
  let shape prefix s =
    String.length s = 30
    && String.sub s 0 4 = prefix
    && (let ok = ref true in
        String.iteri
          (fun i c ->
            if i >= 16 then
              if not (String.contains
                        "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
                        c)
              then ok := false)
          s;
        !ok)
  in
  Printf.printf "ID8 %s %s\n"
    (if shape "msg_" (Message.create_id ()) then "true" else "false")
    (if shape "ses_" (Message.create_session_id ()) then "true"
     else "false");
  (* parse_model_ref *)
  let inputs =
    [
      "openai/gpt-5"; "openai/gpt-5#high"; "a/b"; "a/b/c";
      "a/b#c/d"; "provider/model-name_v2#variant-1"; "a//b";
      "a/b#"; "a/"; "/b"; "ab"; ""; "#a/b"; "a#/b"; "a/b#c#d";
      "a/#v"; "/"; "#"; "a/b##"; "a b/c d#e f";
    ]
  in
  List.iteri
    (fun k input ->
      match Message.parse_model_ref input with
      | r ->
          Printf.printf "MR%d %s %s\n" k (ms_model r)
            (esc (Message.model_ref_to_string r))
      | exception Invalid_argument msg ->
          Printf.printf "MR%d invalid %s\n" k (esc msg))
    inputs;
  (* error_of_message *)
  let msgs =
    [
      "FreeUsageLimitError: slow down"; "Free usage limit reached";
      "prefix FreeUsageLimitError suffix"; "freeusagelimiterror";
      "Free usage limit reache"; ""; "unknown boom";
      "FreeUsageLimitErro"; "xFree usage limit reachedy";
    ]
  in
  List.iteri
    (fun k m ->
      Printf.printf "EM%d %s\n" k (ms_error (Message.error_of_message m)))
    msgs;
  (* normalize_error *)
  let types =
    [
      "provider.rate-limit"; "compaction.x"; "tool.y"; "unknown";
      "aborted"; "output-limit"; "rate-limit"; "quota";
      "context-overflow"; "payload-too-large"; "media-limit";
      "invalid-reasoning"; "invalid-request"; "auth";
      "content-policy"; "content-filter"; "internal";
      "unknown-provider"; "invalid-output"; "incomplete-stream";
      "timeout"; "network"; "unsupported"; "provider-configuration";
      "weird"; ""; "provider"; "compaction"; "tool"; "unknownx";
    ]
  in
  List.iteri
    (fun k t ->
      let e : Message.error =
        { type_ = t; message = "m"; status = Some 429;
          retryAfterMs = Some 5 }
      in
      Printf.printf "NE%d %s\n" k
        (ms_error (Message.normalize_error e)))
    types;
  (* status/type names *)
  let states : Message.tool_state list =
    [
      Streaming { input = "x" };
      Running { input = []; metadata = []; data = None };
      Completed { input = []; content = []; metadata = None };
      Error
        { input = []; error = Message.tools_interrupted_error;
          content = None; metadata = None };
    ]
  in
  List.iteri
    (fun k s -> Printf.printf "TS%d %s\n" k (Message.tool_state_status s))
    states;
  let contents : Message.assistant_content list =
    [
      Text { text = "t"; native = None };
      Reasoning
        { text = "r"; native = None; time_created = None;
          time_completed = None };
      Compaction_part
        { provider = "p"; id = None; encrypted = None; text = None };
      Tool
        { id = "1"; name = "n"; executed = None; native = None;
          state = Streaming { input = "" }; time_created = 1L;
          time_ran = None; time_completed = None };
    ]
  in
  List.iteri
    (fun k c ->
      Printf.printf "CT%d %s\n" k (Message.assistant_content_type c))
    contents;
  Printf.printf "TIE %s\n" (ms_error Message.tools_interrupted_error);
  (* NaN payload G6: bits preserved in Float representation,
     f64 round trip canonicalizes *)
  let payloads =
    [
      0x7ff8000000000001L; 0xfff8000000000001L; 0x7ff0000000000001L;
      0x7fffffffffffffffL; 0xffffffffffffffffL; 0x7ff8000000000000L;
    ]
  in
  List.iteri
    (fun k bits ->
      Printf.printf "NP%d f:%s rt=%s\n" k (ms_hex64 bits)
        (ms_fbits (Int64.float_of_bits bits)))
    payloads

let ms_dump_norm tag (m : Message.t) =
  (* constructors without id/time params: normalize host id/now *)
  let id = Message.id m in
  let shape =
    if String.length id = 30 && String.sub id 0 4 = "msg_" then
      "msg-shape"
    else "bad-id:" ^ esc id
  in
  let tc = if Message.time_created m > 0L then "pos" else "nonpos" in
  let base = Message.base_of m in
  Printf.printf "MSGN %s type=%s id=%s tc=%s md=%s text=%s llm=%s %s\n"
    tag (Message.type_name m) shape tc (ms_opt_fields base.metadata)
    (esc (Message.text_of m)) (ms_opt (Message.llm_user_text m))
    (ms_extra m)

let () =
  let model : Message.model_ref =
    { id = "gpt-5"; providerID = "openai"; variant = Some "high" }
  in
  let model2 : Message.model_ref =
    { id = "m2"; providerID = "p2"; variant = None }
  in
  let tokens : Message.tokens =
    { input = 1.5; output = -0.0; reasoning = nan;
      cache_read = infinity; cache_write = 5e-324 }
  in
  let err : Message.error =
    { type_ = "provider.rate-limit"; message = "slow";
      status = Some 429; retryAfterMs = None }
  in
  let md = [ ("k", Message.Int 1); ("background", Message.Bool true) ] in
  (* user: exact id/time, defaults, lists *)
  ms_dump "u0"
    (Message.user ~id:"msg_u0" ~time_created:100L "hello");
  ms_dump "u1"
    (Message.user ~id:"msg_u1" ~metadata:md
       ~files:[ Message.String "f"; Message.Float nan ]
       ~agents:[] ~skills:[ Message.Object [ ("s", Message.Bool true) ] ]
       ~time_created:101L "hi\\there");
  ms_dump_norm "u2"
    (Message.user ~metadata:[] ~time_created:102L "");
  (* assistant full *)
  let content : Message.assistant_content list =
    [
      Text { text = "Hello "; native = Some [ ("n", Message.Int 2) ] };
      Reasoning
        { text = "think"; native = None; time_created = Some 10L;
          time_completed = Some 11L };
      Compaction_part
        { provider = "openai"; id = Some "cp1";
          encrypted = Some "enc"; text = None };
      Tool
        { id = "t1"; name = "bash"; executed = Some true;
          native = None;
          state =
            Completed
              { input = [ ("cmd", Message.String "ls") ];
                content =
                  [
                    ToolText { text = "out" };
                    ToolFile
                      { uri = "file:///x"; mime = "text/plain";
                        name = Some "x.txt" };
                    ToolFile
                      { uri = "u2"; mime = "m2"; name = None };
                  ];
                metadata = Some [ ("ms", Message.Int 3) ] };
          time_created = 20L; time_ran = Some 21L;
          time_completed = Some 22L };
      Tool
        { id = "t2"; name = "read"; executed = Some false;
          native = Some [];
          state =
            Running
              { input = [ ("path", Message.String "/tmp") ];
                metadata = []; data = Some (Message.Int 7) };
          time_created = 23L; time_ran = None; time_completed = None };
      Tool
        { id = "t3"; name = "write"; executed = None; native = None;
          state = Streaming { input = "{\"partial" };
          time_created = 24L; time_ran = None; time_completed = None };
      Tool
        { id = "t4"; name = "edit"; executed = None; native = None;
          state =
            Error
              { input = []; error = err;
                content = Some [ ToolText { text = "partial" } ];
                metadata = None };
          time_created = 25L; time_ran = Some 26L;
          time_completed = Some 27L };
      Text { text = "world"; native = None };
    ]
  in
  ms_dump "a0"
    (Message.assistant ~id:"msg_a0" ~metadata:md
       ~credentialID:"cred1"
       ~snapshot:
         { start = Some "s0"; end_ = None;
           files = Some [ "a.ml"; "b.ml" ] }
       ~finish:"stop" ~rawFinish:"end_turn"
       ~native:[ ("api", Message.String "responses") ] ~cost:nan
       ~tokens ~error:err
       ~retry:{ attempt = 2; at = 999L; error = err }
       ~time_created:200L ~time_first_token:210L ~time_streamed:220L
       ~time_completed:230L ~agent:"build" ~model content);
  ms_dump "a1"
    (Message.assistant ~id:"msg_a1" ~time_created:201L ~agent:"plan"
       ~model:model2 []);
  ms_dump_norm "at0"
    (Message.assistant_text ~metadata:md ~credentialID:"c"
       ~finish:"stop" ~cost:0.25 ~tokens ~time_completed:300L
       ~agent:"build" ~model "answer");
  ms_dump_norm "at1"
    (Message.assistant_text ~agent:"x" ~model:model2 "");
  (* fail_unsettled_tools: now normalized in time_completed *)
  let unsettled : Message.assistant_content list =
    [
      Text { text = "keep"; native = None };
      Tool
        { id = "s1"; name = "a"; executed = None; native = None;
          state = Streaming { input = "partial" };
          time_created = 1L; time_ran = Some 2L; time_completed = None };
      Tool
        { id = "r1"; name = "b"; executed = Some true; native = None;
          state =
            Running
              { input = [ ("x", Message.Int 1) ]; metadata = [];
                data = Some Message.Null };
          time_created = 3L; time_ran = None; time_completed = None };
      Tool
        { id = "r2"; name = "c"; executed = None; native = None;
          state =
            Running
              { input = []; metadata = [ ("m", Message.Bool false) ];
                data = None };
          time_created = 4L; time_ran = None;
          time_completed = Some 5L };
      Tool
        { id = "c1"; name = "d"; executed = None; native = None;
          state =
            Completed
              { input = []; content = [ ToolText { text = "done" } ];
                metadata = None };
          time_created = 6L; time_ran = None; time_completed = Some 7L };
      Tool
        { id = "e1"; name = "e"; executed = None; native = None;
          state =
            Error
              { input = []; error = err; content = None;
                metadata = Some [] };
          time_created = 8L; time_ran = None; time_completed = Some 9L };
      Reasoning
        { text = "r"; native = None; time_created = None;
          time_completed = None };
    ]
  in
  let failed = Message.fail_unsettled_tools unsettled in
  (* normalize the injected now_ms in newly-failed tools *)
  let norm_tc = function
    | Message.Tool t when t.id = "s1" || t.id = "r1" || t.id = "r2" ->
        Message.Tool
          { t with
            time_completed =
              (match t.time_completed with
               | Some v when v > 0L -> Some 424242L
               | other -> other)
          }
    | other -> other
  in
  Printf.printf "FU0 %s\n" (ms_content_list (List.map norm_tc failed));
  Printf.printf "FU1 %s\n" (ms_content_list unsettled);
  (* system/synthetic/idle/model/skill/location: norm id/now,
     full fields via direct record dump where needed *)
  ms_dump_norm "sy0" (Message.system ~metadata:md ~description:"d" "sys");
  ms_dump_norm "sy1" (Message.system "plain");
  ms_dump_norm "sn0" (Message.synthetic ~description:"d2" "syn");
  ms_dump_norm "sn1" (Message.synthetic "syn2");
  ms_dump_norm "id0" (Message.idle ~metadata:md ~error:err "completed");
  ms_dump_norm "id1" (Message.idle "aborted");
  ms_dump_norm "ms0" (Message.model_selected ~previous:model2 model);
  ms_dump_norm "ms1" (Message.model_selected model2);
  ms_dump_norm "sk0"
    (Message.skill ~metadata:md ~skill:"git" ~name:"Git" "do git");
  ms_dump_norm "lc0"
    (Message.location_switched ~metadata:md ~projectID:"prj"
       ~subpath:"sub"
       ~previous:
         ( { directory = "/old"; workspaceID = Some "ws0" },
           Some "p0", None )
       { directory = "/new dir"; workspaceID = Some "ws1" });
  ms_dump_norm "lc1"
    (Message.location_switched
       { directory = "/x"; workspaceID = None });
  (* shell exact *)
  ms_dump "sh0"
    (Message.shell ~id:"msg_sh0" ~metadata:md ~exit:nan
       ~output:
         { output = "out\\n"; cursor = 4; size = 100;
           truncated = true }
       ~time_completed:400L ~time_created:390L ~shellID:"sh1"
       ~command:"ls -la" ~status:"exited" ());
  ms_dump "sh1"
    (Message.shell ~id:"msg_sh1" ~time_created:391L ~shellID:"sh2"
       ~command:"sleep" ~status:"running" ());
  ms_dump "sh2"
    (Message.shell ~id:"msg_sh2"
       ~metadata:[ ("background", Message.Bool false) ]
       ~exit:(-0.0)
       ~output:
         { output = ""; cursor = 0; size = 0; truncated = false }
       ~time_created:392L ~shellID:"sh3" ~command:"true"
       ~status:"exited" ());
  ms_dump "sh3"
    (Message.shell ~id:"msg_sh3"
       ~metadata:
         [ ("background", Message.String "yes");
           ("background", Message.Bool true) ]
       ~time_created:393L ~shellID:"sh4" ~command:"bg"
       ~status:"killed" ());
  (* agent/compaction records (no lib constructor) *)
  let base : Message.base =
    { id = "msg_ag0"; metadata = Some md; time_created = 500L }
  in
  ms_dump "ag0"
    (Message.AgentSelected
       { base; agent = "plan"; previous = Some "build" });
  ms_dump "ag1"
    (Message.AgentSelected
       { base = { base with id = "msg_ag1"; metadata = None };
         agent = "build"; previous = None });
  ms_dump "cp0"
    (Message.Compaction
       { base = { base with id = "msg_cp0" }; reason = "auto";
         status = Compaction_running { summary = "so far" } });
  ms_dump "cp1"
    (Message.Compaction
       { base = { base with id = "msg_cp1" }; reason = "manual";
         status =
           Compaction_completed
             { model = Some model; credentialID = Some "cred";
               native_messages =
                 Some [ Message.Object [ ("role", Message.String "user") ] ];
               native_extra = [ ("api", Message.String "responses") ];
               summary = "done"; cost = Some 1.25;
               tokens = Some tokens } });
  ms_dump "cp2"
    (Message.Compaction
       { base = { base with id = "msg_cp2"; metadata = None };
         reason = "auto";
         status =
           Compaction_failed
             { error = err; cost = None; tokens = None } });
  ms_dump "cp3"
    (Message.Compaction
       { base = { base with id = "msg_cp3" }; reason = "manual";
         status =
           Compaction_completed
             { model = None; credentialID = None;
               native_messages = None; native_extra = [];
               summary = ""; cost = Some nan; tokens = None } });
  (* truncate_title *)
  let rep s n = String.concat "" (List.init n (fun _ -> s)) in
  let titles =
    [
      ""; "short"; rep "a" 100; rep "a" 101; rep "a" 200;
      rep "\xc3\xa9" 100; rep "\xc3\xa9" 101;
      rep "\xe4\xb8\xad" 100; rep "\xe4\xb8\xad" 101;
      rep "\xf0\x9f\x98\x80" 50; rep "\xf0\x9f\x98\x80" 51;
      rep "a" 96 ^ "\xf0\x9f\x98\x80" ^ rep "b" 10;
      rep "a" 97 ^ "\xf0\x9f\x98\x80" ^ rep "b" 10;
      rep "a" 98 ^ "\xf0\x9f\x98\x80";
      rep "\xff" 101; rep "\x80" 101; rep "\xc3" 60;
      rep "a" 99 ^ "\xc3\xa9"; rep "a" 100 ^ "\xc3\xa9";
    ]
  in
  List.iteri
    (fun k t ->
      Printf.printf "TT%d %s\n" k (esc (Message.truncate_title t)))
    titles
