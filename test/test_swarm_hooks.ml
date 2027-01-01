(* Generic host hooks (docs/SWARM-HOOKS.md): board / wakeup /
   quota / session reverse-RPC dispatch in Plugin_wiring.
   Unit checks through on_reverse plus one real plugin process
   (compiled against Plugin_sdk) proving board.subscribe +
   board.post self-delivery, host board broadcast, wakeup
   delivery to the scheduling plugin, and the toast. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("check failed: " ^ name)

let contains haystack needle =
  let len = String.length needle in
  let rec go index =
    index + len <= String.length haystack
    && (String.sub haystack index len = needle || go (index + 1))
  in
  len = 0 || go 0

let expect_ok name = function
  | Ok value -> value
  | Error message -> failwith (name ^ ": unexpected Error: " ^ message)

let expect_error name needle = function
  | Ok value ->
      failwith
        (name ^ ": expected Error, got Ok " ^ Json.to_string value)
  | Error message ->
      check (name ^ " error mentions " ^ needle) (contains message needle)

let obj fields = Json.Object fields

let str value = Json.String value

let reverse method_name params = Plugin_wiring.on_reverse method_name params

let sleep_ms ms = Unix.sleepf (float_of_int ms /. 1000.)

let now_ms () = Unix.gettimeofday () *. 1000.

(* ---------- board: seq, log, validation ---------- *)

let () =
  let post channel text =
    reverse "board.post"
      (obj
         [
           ("channel", str channel);
           ("kind", str "note");
           ("text", str text);
           ("meta", obj [ ("n", Json.Number "1") ]);
         ])
  in
  let first = expect_ok "board.post 1" (post "hooks-a" "one") in
  check "seq starts at 1" (Json.find "seq" first = Some (Json.Number "1"));
  let second = expect_ok "board.post 2" (post "hooks-a" "two") in
  check "seq monotonic" (Json.find "seq" second = Some (Json.Number "2"));
  let other = expect_ok "board.post other" (post "hooks-b" "x") in
  check "seq per channel" (Json.find "seq" other = Some (Json.Number "1"));
  let log = Plugin_wiring.board_log ~channel:"hooks-a" in
  check "board log length" (List.length log = 2);
  check "board log order"
    (List.map (fun e -> Json.find "text" e) log
     = [ Some (str "one"); Some (str "two") ]);
  check "board log event shape"
    (match log with
     | entry :: _ ->
         Json.find "type" entry = Some (str "board.message")
         && Json.find "meta" entry <> None
         && Json.find "atEpochMs" entry <> None
     | [] -> false);
  expect_error "board.post missing text" "params.text"
    (reverse "board.post"
       (obj [ ("channel", str "c"); ("kind", str "k") ]));
  expect_error "board.post empty channel" "params.channel"
    (reverse "board.post"
       (obj [ ("channel", str "  "); ("kind", str "k"); ("text", str "t") ]));
  expect_error "board.post non-object" "object params"
    (reverse "board.post" (Json.Array []));
  expect_error "board.subscribe without host" "plugin host caller"
    (reverse "board.subscribe" (obj [ ("channel", str "hooks-a") ]));
  expect_error "unknown method" "Unknown reverse method"
    (reverse "board.nope" (obj []))

(* ---------- quota: unknown, never invented ---------- *)

let () =
  let result =
    expect_ok "quota.query"
      (reverse "quota.query" (obj [ ("providerID", str "acme") ]))
  in
  (match result with
   | Json.Array [ entry ] ->
       check "quota provider echo"
         (Json.find "providerID" entry = Some (str "acme"));
       check "quota source unknown"
         (Json.find "source" entry = Some (str "unknown"));
       check "quota numbers null"
         (Json.find "used" entry = Some Json.Null
          && Json.find "limit" entry = Some Json.Null
          && Json.find "resetsAt" entry = Some Json.Null)
   | _ -> failwith "quota.query shape");
  let result = expect_ok "quota.query bare" (reverse "quota.query" (obj [])) in
  (match result with
   | Json.Array [ entry ] ->
       check "quota bare provider null"
         (Json.find "providerID" entry = Some Json.Null)
   | _ -> failwith "quota.query bare shape");
  expect_error "quota bad providerID" "params.providerID"
    (reverse "quota.query" (obj [ ("providerID", Json.Number "3") ]));
  Plugin_wiring.set_quota_handler (fun provider_id ->
      Ok
        (Json.Array
           [
             obj
               [
                 ( "providerID",
                   match provider_id with
                   | Some id -> str id
                   | None -> Json.Null );
                 ("used", Json.Number "5");
                 ("limit", Json.Number "10");
                 ("resetsAt", Json.Null);
                 ("source", str "test");
               ];
           ]));
  let result =
    expect_ok "quota handler"
      (reverse "quota.query" (obj [ ("providerID", str "acme") ]))
  in
  check "quota handler used"
    (match result with
     | Json.Array [ entry ] -> Json.find "used" entry = Some (Json.Number "5")
     | _ -> false);
  Plugin_wiring.clear_quota_handler ()

(* ---------- session: handler slot, no fake success ---------- *)

let () =
  Plugin_wiring.clear_session_handler ();
  let spawn_params =
    obj
      [
        ("directory", str "/tmp/hooks-wt");
        ("prompt", str "do the thing");
        ("background", Json.Bool true);
      ]
  in
  expect_error "session.spawn unregistered" "no session handler"
    (reverse "session.spawn" spawn_params);
  expect_error "session.status unregistered" "no session handler"
    (reverse "session.status" (obj [ ("sessionID", str "ses_1") ]));
  expect_error "session.spawn relative directory" "absolute path"
    (reverse "session.spawn"
       (obj [ ("directory", str "relative/wt"); ("prompt", str "x") ]));
  expect_error "session.spawn missing prompt" "params.prompt"
    (reverse "session.spawn" (obj [ ("directory", str "/tmp/wt") ]));
  expect_error "session.spawn bad background" "params.background"
    (reverse "session.spawn"
       (obj
          [
            ("directory", str "/tmp/wt");
            ("prompt", str "x");
            ("background", str "yes");
          ]));
  expect_error "session.abort missing id" "params.sessionID"
    (reverse "session.abort" (obj []));
  let seen = ref [] in
  Plugin_wiring.set_session_handler
    {
      Plugin_wiring.spawn =
        (fun params ->
          seen := params :: !seen;
          Ok (obj [ ("sessionID", str "ses_fake1") ]));
      status =
        (fun _ ->
          Ok
            (obj
               [
                 ("state", str "running");
                 ("updated", Json.Number "123");
               ]));
      abort = (fun _ -> Ok (obj []));
      usage =
        (fun _ ->
          Ok
            (obj
               [
                 ("available", Json.Bool true);
                 ("steps", Json.Number "2");
                 ("input", Json.Number "1000");
               ]));
      list =
        (fun _ ->
          Ok
            (Json.Array
               [
                 obj
                   [
                     ("sessionID", str "ses_fake1");
                     ("title", str "t");
                     ("state", str "running");
                   ];
               ]));
    };
  let spawned = expect_ok "session.spawn" (reverse "session.spawn" spawn_params) in
  check "spawn sessionID"
    (Json.find "sessionID" spawned = Some (str "ses_fake1"));
  check "handler saw prompt"
    (match !seen with
     | params :: _ -> Json.find "prompt" params = Some (str "do the thing")
     | [] -> false);
  let status =
    expect_ok "session.status"
      (reverse "session.status" (obj [ ("sessionID", str "ses_fake1") ]))
  in
  check "status state" (Json.find "state" status = Some (str "running"));
  ignore
    (expect_ok "session.abort"
       (reverse "session.abort" (obj [ ("sessionID", str "ses_fake1") ])));
  let listed = expect_ok "session.list" (reverse "session.list" (obj [])) in
  check "list array" (match listed with Json.Array [ _ ] -> true | _ -> false);
  let usage =
    expect_ok "session.usage"
      (reverse "session.usage" (obj [ ("sessionID", str "ses_fake1") ]))
  in
  check "usage available"
    (Json.find "available" usage = Some (Json.Bool true));
  expect_error "session.usage missing id" "params.sessionID"
    (reverse "session.usage" (obj []));
  expect_error "session.list relative directory" "absolute path"
    (reverse "session.list" (obj [ ("directory", str "rel") ]));
  (* A handler that cannot name the session is not a success. *)
  Plugin_wiring.set_session_handler
    {
      Plugin_wiring.spawn = (fun _ -> Ok (obj []));
      status = (fun _ -> Ok (obj [ ("state", str "bogus") ]));
      abort = (fun _ -> Error "nope");
      usage = (fun _ -> Ok (obj []));
      list = (fun _ -> Ok (obj []));
    };
  expect_error "spawn without sessionID" "no sessionID"
    (reverse "session.spawn" spawn_params);
  expect_error "status bogus state" "no valid state"
    (reverse "session.status" (obj [ ("sessionID", str "ses_1") ]));
  expect_error "abort handler error" "handler failed: nope"
    (reverse "session.abort" (obj [ ("sessionID", str "ses_1") ]));
  expect_error "list non-array" "non-array"
    (reverse "session.list" (obj []));
  expect_error "usage without available flag" "no available flag"
    (reverse "session.usage" (obj [ ("sessionID", str "ses_1") ]));
  Plugin_wiring.clear_session_handler ();
  expect_error "session.spawn after clear" "no session handler"
    (reverse "session.spawn" spawn_params)

(* ---------- wakeup: validation, cancel, replace, toast ---------- *)

let toast_messages () =
  Tui_app.take_tui_events ()
  |> List.filter_map (fun (_, event) ->
         match event with
         | Tui_app.Tui_toast_show { message; _ } -> Some message
         | _ -> None)

let () =
  ignore (toast_messages ());
  expect_error "wakeup missing event" "params.event"
    (reverse "wakeup.schedule"
       (obj
          [
            ("id", str "w0");
            ("atEpochMs", Json.Number (Printf.sprintf "%.0f" (now_ms ())));
          ]));
  expect_error "wakeup bad atEpochMs" "atEpochMs"
    (reverse "wakeup.schedule"
       (obj
          [
            ("id", str "w0");
            ("atEpochMs", str "soon");
            ("event", obj []);
          ]));
  expect_error "wakeup too far" "366 days"
    (reverse "wakeup.schedule"
       (obj
          [
            ("id", str "w0");
            ( "atEpochMs",
              Json.Number
                (Printf.sprintf "%.0f"
                   (now_ms () +. (400. *. 24. *. 3600. *. 1000.))) );
            ("event", obj []);
          ]));
  let schedule id delay_ms message =
    expect_ok ("wakeup.schedule " ^ id)
      (reverse "wakeup.schedule"
         (obj
            [
              ("id", str id);
              ( "atEpochMs",
                Json.Number (Printf.sprintf "%.0f" (now_ms () +. delay_ms)) );
              ("event", obj [ ("message", str message) ]);
            ]))
  in
  ignore (schedule "w-cancel" 80. "never shown");
  ignore
    (expect_ok "wakeup.cancel"
       (reverse "wakeup.cancel" (obj [ ("id", str "w-cancel") ])));
  ignore
    (expect_ok "wakeup.cancel idempotent"
       (reverse "wakeup.cancel" (obj [ ("id", str "w-cancel") ])));
  sleep_ms 300;
  check "cancelled wakeup silent" (toast_messages () = []);
  ignore (schedule "w-replace" 80. "stale wakeup");
  ignore (schedule "w-replace" 450. "fresh wakeup");
  sleep_ms 250;
  check "replaced wakeup not fired early" (toast_messages () = []);
  sleep_ms 600;
  check "replacement wakeup toast" (toast_messages () = [ "fresh wakeup" ])

(* ---------- real plugin process ---------- *)

let repo_root () =
  let rec go dir depth =
    if
      Sys.file_exists (Filename.concat dir "lib/plugin_sdk.ml")
      && Sys.file_exists (Filename.concat dir "dune-project")
    then dir
    else if depth = 0 then failwith "repo root not found"
    else go (Filename.dirname dir) (depth - 1)
  in
  go (Sys.getcwd ()) 8

let write_file path content =
  let channel = open_out path in
  output_string channel content;
  close_out channel

let read_file path =
  if not (Sys.file_exists path) then ""
  else
    let channel = open_in path in
    let content = In_channel.input_all channel in
    close_in channel;
    content

let wait_for name path needle =
  let deadline = Unix.gettimeofday () +. 8. in
  let rec go () =
    if contains (read_file path) needle then ()
    else if Unix.gettimeofday () > deadline then
      failwith
        (name ^ ": timed out waiting for " ^ needle ^ " in "
        ^ read_file path)
    else begin
      sleep_ms 50;
      go ()
    end
  in
  go ()

let fixture_source =
  {|open Plugin_sdk

let out_path = ref ""

let () =
  serve_server
    {
      (default_server ~id:"swarm-hooks-fixture") with
      on_load =
        (fun params ->
          let options =
            match Json.find "options" params with
            | Some options -> options
            | None -> Json.Object []
          in
          (match string_field "out" options with
           | Some out -> out_path := out
           | None -> ());
          let channel =
            Option.value (string_field "channel" options)
              ~default:"hooks-live"
          in
          match board_subscribe ~channel with
          | Error message -> Error message
          | Ok _ -> (
              match
                board_post ~channel ~kind:"hello" ~text:"from-plugin" ()
              with
              | Ok _ -> Ok ()
              | Error message -> Error message));
      on_event =
        (fun event ->
          if !out_path <> "" then begin
            let channel =
              open_out_gen [ Open_append; Open_creat ] 0o644 !out_path
            in
            output_string channel (Json.to_string event ^ "\n");
            close_out channel
          end);
    }
|}

let () =
  let repo = repo_root () in
  let dir = Filename.temp_file "swarm-hooks" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  write_file (Filename.concat dir "fixture.ml") fixture_source;
  let program = Filename.concat dir "fixture" in
  let command =
    Printf.sprintf
      "cp %s %s %s && cd %s && ocamlopt -thread -o %s unix.cmxa \
       threads.cmxa json.ml plugin_sdk.ml fixture.ml"
      (Filename.quote (Filename.concat repo "lib/json.ml"))
      (Filename.quote (Filename.concat repo "lib/plugin_sdk.ml"))
      (Filename.quote dir) (Filename.quote dir) (Filename.quote program)
  in
  check "compile fixture" (Sys.command command = 0);
  let out = Filename.concat dir "events.log" in
  let host =
    expect_ok "spawn fixture" (Plugin_wiring.spawn_ocaml_host ~program ())
  in
  let _loaded =
    expect_ok "load fixture"
      (Plugin_js.load
         ~options:
           (obj [ ("out", str out); ("channel", str "hooks-live") ])
         host ~path:program)
  in
  (* Self-delivery: the fixture posted to its own channel during
     on_load; delivery must not deadlock and must arrive. *)
  wait_for "self board delivery" out "\"text\":\"from-plugin\"";
  check "self delivery seq 1" (contains (read_file out) "\"seq\":1");
  (* Host-side post broadcasts to the subscriber. *)
  ignore (toast_messages ());
  let posted =
    expect_ok "host board.post"
      (reverse "board.post"
         (obj
            [
              ("channel", str "hooks-live");
              ("kind", str "note");
              ("text", str "from-host");
            ]))
  in
  check "host post seq 2" (Json.find "seq" posted = Some (Json.Number "2"));
  wait_for "host board delivery" out "\"text\":\"from-host\"";
  (* Wakeup scheduled by/for this host: envelope + toast. *)
  ignore
    (expect_ok "wakeup for host"
       (Plugin_wiring.on_reverse_from (Some host) "wakeup.schedule"
          (obj
             [
               ("id", str "w-live");
               ( "atEpochMs",
                 Json.Number (Printf.sprintf "%.0f" (now_ms () +. 100.)) );
               ("event", obj [ ("message", str "wake-live") ]);
             ])));
  wait_for "wakeup delivery" out "\"type\":\"wakeup\"";
  check "wakeup event payload" (contains (read_file out) "wake-live");
  sleep_ms 100;
  check "wakeup toast" (toast_messages () = [ "wake-live" ]);
  (* Shutdown unregisters: later posts still work, seq continues. *)
  Plugin_wiring.shutdown_host host;
  let posted =
    expect_ok "post after shutdown"
      (reverse "board.post"
         (obj
            [
              ("channel", str "hooks-live");
              ("kind", str "note");
              ("text", str "after-shutdown");
            ]))
  in
  check "seq after shutdown" (Json.find "seq" posted = Some (Json.Number "3"));
  (* Host-side board post (cli worker-done signal) shares the
     same log/seq as plugin board.post. *)
  let posted =
    expect_ok "host_board_post"
      (Plugin_wiring.host_board_post ~channel:"hooks-live"
         ~kind:"worker-done" ~text:"worker ses_x done"
         ~meta:
           (obj
              [
                ("to", str "coordinator");
                ("sessionID", str "ses_x");
                ("state", str "done");
              ])
         ())
  in
  check "host_board_post seq 4"
    (Json.find "seq" posted = Some (Json.Number "4"));
  print_endline "test_swarm_hooks ok"
