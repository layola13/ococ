(* Differential oracle for the frontend_plugin crate.
   Runs the original lib/frontend_plugin.ml + lib/json.ml
   (extracted verbatim from git e5af7620 by the runner)
   against real fake renderer scripts (runner fixture:
   hello line + scripted reply queue, every received line
   logged to log.txt beside the script). The SLA harness
   injects the same hello/reply scripts into FepTransport
   and prints the same rows; sent NDJSON lines are read
   back from the renderer's log here and from the
   renderer's sent_log there. Pid prints as pid>0.
   Escaping mirrors the harness: backslash, \n, \r, \t
   named; other bytes < 32 or >= 127 as \xHH. *)

let fix = Sys.getenv "FIXDIR"

let esc s =
  let buf = Buffer.create (String.length s) in
  String.iter
    (fun c ->
      match c with
      | '\\' -> Buffer.add_string buf "\\\\"
      | '\n' -> Buffer.add_string buf "\\n"
      | '\r' -> Buffer.add_string buf "\\r"
      | '\t' -> Buffer.add_string buf "\\t"
      | c when Char.code c < 32 || Char.code c >= 127 ->
          Buffer.add_string buf (Printf.sprintf "\\x%02x" (Char.code c))
      | c -> Buffer.add_char buf c)
    s;
  Buffer.contents buf

let norm s =
  let lf = String.length fix in
  let buf = Buffer.create (String.length s) in
  let i = ref 0 in
  while !i < String.length s do
    if !i + lf <= String.length s && String.sub s !i lf = fix then begin
      Buffer.add_string buf "FIX";
      i := !i + lf
    end else begin
      Buffer.add_char buf s.[!i];
      incr i
    end
  done;
  Buffer.contents buf

let line label value = Printf.printf "%s=%s\n" label (esc (norm value))
let b v = if v then "1" else "0"
let opt = function Some s -> s | None -> "-"
let opts l = String.concat "," l

let renderer_path name = fix ^ "/renderers/" ^ name ^ "/frontend"

let state_s (r : Frontend_plugin.t) =
  String.concat "/"
    [
      r.name;
      opts r.exit_slashes;
      opts r.keys;
      opt r.session_id;
      b r.global_session;
      opt r.title;
      b r.blockers;
      b r.alive;
      b r.modal;
      string_of_int r.sent_settled;
      string_of_int r.sent_width;
      b (r.pid > 0);
    ]

let spawn_state label name =
  match Frontend_plugin.spawn (renderer_path name) with
  | None -> line label "-"
  | Some r ->
      line label (state_s r);
      Frontend_plugin.close r;
      Frontend_plugin.close r

let frame_s (r : Frontend_plugin.t) = function
  | None -> "-/" ^ string_of_int r.sent_settled ^ "/"
            ^ string_of_int r.sent_width
  | Some (f : Frontend_plugin.frame) ->
      String.concat "/"
        [
          opts f.settled;
          opts f.live;
          opts f.footer;
          string_of_int f.cursor_row;
          string_of_int f.cursor_col;
          opt f.action;
          string_of_int r.sent_settled;
          string_of_int r.sent_width;
        ]

let fields_s = function
  | None -> "-"
  | Some fields ->
      string_of_int (List.length fields)
      ^ "/" ^ opt (Frontend_plugin.string_field fields "type")
      ^ "/" ^ string_of_int (Frontend_plugin.int_field fields "n")
      ^ "/" ^ string_of_int (Frontend_plugin.int_field fields "value")

let read_log name =
  let path = fix ^ "/renderers/" ^ name ^ "/log.txt" in
  match open_in_bin path with
  | exception Sys_error _ -> []
  | ic ->
      let rows = ref [] in
      (try
         while true do
           rows := input_line ic :: !rows
         done
       with End_of_file -> ());
      close_in ic;
      List.rev !rows

let () =
  (* PRE rows (ae11_s14pre oracle row set, verbatim cases) *)
  let fields =
    [
      ("name", Json.String "plug");
      ("keys", Json.Array [ Json.String "a"; Json.Number "1"; Json.String "b" ]);
      ("width", Json.Number "80");
      ("bad", Json.Number "x");
    ]
  in
  line "frontend_plugin.fields"
    (opt (Frontend_plugin.string_field fields "name")
    ^ "/" ^ opts (Frontend_plugin.strings_field fields "keys")
    ^ "/" ^ string_of_int (Frontend_plugin.int_field fields "width")
    ^ "/" ^ string_of_int (Frontend_plugin.int_field fields "bad")
    ^ "/" ^ string_of_int (Frontend_plugin.int_field fields "missing"));
  line "frontend_plugin.spawn_missing"
    (match Frontend_plugin.spawn "/nonexistent-s14pre/frontend" with
     | None -> "-"
     | Some _ -> "some");

  (* field accessors *)
  let int_cases =
    [
      "0x1F"; "-5"; "+5"; "1_000"; "5.0"; "9999999999999999999999";
      "0x4000000000000000"; "-0x7fffffffffffffff"; " 5"; "0b101";
      "0o17"; "5_"; "_5"; "0x_1"; "-0"; "4611686018427387903";
      "4611686018427387904"; "-4611686018427387904";
    ]
  in
  line "int_field_cases"
    (String.concat ","
       (List.map
          (fun raw ->
            string_of_int
              (Frontend_plugin.int_field [ ("n", Json.Number raw) ] "n"))
          int_cases));
  line "int_field_types"
    (String.concat ","
       (List.map
          (fun v ->
            string_of_int (Frontend_plugin.int_field [ ("n", v) ] "n"))
          [ Json.Bool true; Json.String "5"; Json.Null; Json.Array [] ]));
  let dup_fields =
    [
      ("name", Json.String "first");
      ("name", Json.String "second");
      ("keys", Json.Array [ Json.String "a" ]);
      ("keys", Json.Array [ Json.String "b" ]);
    ]
  in
  line "fields_dup_first"
    (opt (Frontend_plugin.string_field dup_fields "name")
    ^ "/" ^ opts (Frontend_plugin.strings_field dup_fields "keys"));
  line "fields_wrong_types"
    (opt (Frontend_plugin.string_field [ ("name", Json.Number "3") ] "name")
    ^ "/" ^ opts (Frontend_plugin.strings_field [ ("keys", Json.String "x") ] "keys")
    ^ "/" ^ opts
        (Frontend_plugin.strings_field
           [ ("keys", Json.Array [ Json.Number "1"; Json.Bool true ]) ]
           "keys"));

  (* Json.to_string surface the request line relies on *)
  let to_s label value = line label (Json.to_string value) in
  to_s "json_to_string_nested"
    (Json.Object
       [
         ("a", Json.Array [ Json.Number "1.50e3"; Json.Bool true; Json.Null ]);
         ("b", Json.Object []);
         ("c", Json.Array []);
       ]);
  to_s "json_to_string_escapes"
    (Json.String "q\"bs\\nl\ncr\rtb\tbs\bff\x0c\x01\x1f");
  to_s "json_to_string_invalid" (Json.String "\xff\xfeabc\xc3\x28\xe2\x82");
  to_s "json_to_string_surrogate" (Json.String "\xed\xa0\x80x\xed\xbf\xbf");
  to_s "json_to_string_unicode" (Json.String "h\xc3\xa9llo\xe2\x86\x92");
  to_s "json_to_string_key"
    (Json.Object [ ("k\"\\\xff", Json.String "v") ]);

  (* Filename.concat shapes discover builds on *)
  line "filename_concat"
    (String.concat "|"
       [
         Filename.concat "" "x";
         Filename.concat "/a/" "b";
         Filename.concat "a" "/b";
         Filename.concat "." ".config";
         Filename.concat "/" "b";
       ]);

  (* hello variants *)
  spawn_state "hello_minimal" "minimal";
  spawn_state "hello_wrongtypes" "wrongtypes";
  spawn_state "hello_boolfalse" "boolfalse";
  spawn_state "hello_dup" "duphello";
  spawn_state "hello_comment" "commenthello";
  spawn_state "hello_badtype" "badtype";
  spawn_state "hello_notype" "notype";
  spawn_state "hello_array" "arrayhello";
  spawn_state "hello_garbage" "garbagehello";
  spawn_state "hello_eof" "eofhello";
  line "hello_badtype_log" (opts (read_log "badtype"));

  (* good renderer: frame/key/capability/request sequence *)
  (match Frontend_plugin.spawn (renderer_path "good") with
   | None -> line "good_spawn" "-"
   | Some r ->
       line "good_spawn" (state_s r);
       let entry kind text detail = (kind, text, detail) in
       let settled2 =
         [
           entry "user" "hello" "";
           entry "assistant" "hi \"there\"\n" "detail";
         ]
       in
       let live1 = [ entry "tool" "run" "x" ] in
       line "frame1"
         (frame_s r
            (Frontend_plugin.frame r ~width:80 ~height:24
               ~settled:settled2 ~live:live1
               ~state_fields:
                 [
                   ("mode", Json.String "normal");
                   ("count", Json.Number "3");
                 ]));
       line "frame2_grow"
         (frame_s r
            (Frontend_plugin.frame r ~width:80 ~height:24
               ~settled:(settled2 @ [ entry "user" "again" "" ])
               ~live:[] ~state_fields:[]));
       line "frame3_shrink"
         (frame_s r
            (Frontend_plugin.frame r ~width:80 ~height:24
               ~settled:[ entry "user" "only" "" ] ~live:[]
               ~state_fields:[]));
       line "frame4_width"
         (frame_s r
            (Frontend_plugin.frame r ~width:100 ~height:30
               ~settled:[ entry "user" "only" "" ] ~live:live1
               ~state_fields:[]));
       line "frame5_wrongtype"
         (frame_s r
            (Frontend_plugin.frame r ~width:100 ~height:30
               ~settled:
                 [ entry "user" "only" ""; entry "user" "second" "" ]
               ~live:[] ~state_fields:[]));
       line "frame6_resend"
         (frame_s r
            (Frontend_plugin.frame r ~width:100 ~height:30
               ~settled:
                 [ entry "user" "only" ""; entry "user" "second" "" ]
               ~live:[] ~state_fields:[]));
       let key label name =
         let action = Frontend_plugin.key r name in
         line label (opt action ^ "/" ^ b r.modal)
       in
       key "key_modal" "ctrl+t";
       key "key_unmodal" "esc";
       key "key_other" "a";
       key "key_noaction" "b";
       line "capability"
         (fields_s
            (Frontend_plugin.capability r "context"
               [
                 ("raw", Json.String "\xff\xfeabc");
                 ("surr", Json.String "\xed\xa0\x80");
                 ("ctrl", Json.String "\x01\x1f");
                 ("uni", Json.String "h\xc3\xa9llo\xe2\x86\x92");
                 ( "nested",
                   Json.Object
                     [
                       ( "a",
                         Json.Array
                           [ Json.Number "1.50"; Json.Bool true; Json.Null ]
                       );
                     ] );
                 ("type", Json.String "shadow");
               ]));
       let req label =
         let result =
           Frontend_plugin.request r
             (Json.Object [ ("type", Json.String "ping") ])
         in
         line label (fields_s result ^ "/" ^ b r.alive)
       in
       req "request_garbage";
       req "request_array";
       req "request_trailing";
       req "request_comment";
       req "request_dupkeys";
       Frontend_plugin.close r;
       line "good_closed" (b r.alive ^ "/" ^ b r.modal);
       Frontend_plugin.close r;
       List.iteri
         (fun i sent -> line ("sent_" ^ string_of_int i) sent)
         (read_log "good"));

  (* reply EOF kills the renderer; later calls are inert *)
  (match Frontend_plugin.spawn (renderer_path "eofreply") with
   | None -> line "eofreply_spawn" "-"
   | Some r ->
       let eof_frame =
         Frontend_plugin.frame r ~width:80 ~height:24 ~settled:[]
           ~live:[] ~state_fields:[]
       in
       line "eofreply_frame" (frame_s r eof_frame ^ "/" ^ b r.alive);
       let eof_key = Frontend_plugin.key r "a" in
       line "eofreply_key" (opt eof_key ^ "/" ^ b r.alive);
       Frontend_plugin.close r;
       line "eofreply_closed" (b r.alive);
       List.iteri
         (fun i sent -> line ("eofreply_sent_" ^ string_of_int i) sent)
         (read_log "eofreply"));

  (* renderer exits right after hello: request fails, dead *)
  (match Frontend_plugin.spawn (renderer_path "exitafter") with
   | None -> line "exitafter_spawn" "-"
   | Some r ->
       let first =
         Frontend_plugin.request r
           (Json.Object [ ("type", Json.String "ping") ])
       in
       line "exitafter_request" (fields_s first ^ "/" ^ b r.alive);
       let second =
         Frontend_plugin.request r
           (Json.Object [ ("type", Json.String "ping") ])
       in
       line "exitafter_again" (fields_s second ^ "/" ^ b r.alive);
       Frontend_plugin.close r;
       line "exitafter_closed" (b r.alive));

  (* spawn failures with existing paths *)
  line "spawn_nonexec"
    (match Frontend_plugin.spawn (fix ^ "/renderers/nonexec/frontend") with
     | None -> "-"
     | Some _ -> "some");
  line "spawn_directory"
    (match Frontend_plugin.spawn (fix ^ "/renderers/good") with
     | None -> "-"
     | Some _ -> "some");

  (* discover: HOME/XDG unset first (runner env has
     neither), cwd at cwd2 whose .config holds the match *)
  let discover label name =
    match Frontend_plugin.discover ~name with
    | None -> line label "-"
    | Some (path, r) ->
        line label (path ^ "/" ^ r.name ^ "/" ^ b r.alive);
        Frontend_plugin.close r
  in
  Unix.chdir (fix ^ "/cwd2");
  discover "disc_home_unset" "homeplug";
  Unix.putenv "HOME" (fix ^ "/home");
  Unix.chdir (fix ^ "/cwd");
  discover "disc_other" "other";
  (match Frontend_plugin.discover ~name:"target" with
   | None -> line "disc_target" "-"
   | Some (path, r) ->
       line "disc_target" (path ^ "/" ^ r.name ^ "/" ^ b r.alive);
       line "disc_target_frame"
         (frame_s r
            (Frontend_plugin.frame r ~width:80 ~height:24
               ~settled:[ ("user", "hi", "") ] ~live:[]
               ~state_fields:[]));
       let disc_key = Frontend_plugin.key r "x" in
       line "disc_target_key" (opt disc_key ^ "/" ^ b r.modal);
       Frontend_plugin.close r);
  let aaa_log =
    let path =
      fix ^ "/home/.config/opencode/plugin/aaa/log.txt"
    in
    match open_in_bin path with
    | exception Sys_error _ -> []
    | ic ->
        let rows = ref [] in
        (try
           while true do
             rows := input_line ic :: !rows
           done
         with End_of_file -> ());
        close_in ic;
        List.rev !rows
  in
  line "disc_aaa_cleanups"
    (string_of_int
       (List.length
          (List.filter (fun l -> l = "{\"type\":\"cleanup\"}") aaa_log)));
  discover "disc_nope" "nope";
  Unix.putenv "XDG_CONFIG_HOME" (fix ^ "/xdgconfig");
  discover "disc_xdg" "xdgplug";
  Unix.putenv "XDG_CONFIG_HOME" "";
  discover "disc_xdg_empty" "target";
  Unix.putenv "HOME" (fix ^ "/emptyhome");
  discover "disc_cwdplug" "cwdplug";
  discover "disc_cwd_target" "target"
