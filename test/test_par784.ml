(* q85 residual perf (group 112706): cxu-web tokens /
   analytics / performance endpoints at a 40k-line
   cxu-requests seed (30k + 10k rotated, bench
   cxu_web_perf_check shape) measured p50 471-598ms while
   sibling list endpoints were 1.3-17.9ms; and the TUI
   drag-select first-motion 500ms no-frame report.

   Tokens face: price-book misses (7/8 of the seed) fell
   through to modelRates resolution, which re-stat'ed
   cxu.json and re-hashed the (provider, group, model)
   tuple for every log entry on every aggregation.
   Aggregation must stay in the sibling endpoints' cost
   class, with output unchanged and caches invalidated by
   the store/log stamps (append and rate edits below).

   Drag face: the probe's first motion repeated the press
   cell exactly, inside the click tolerance, so no
   selection starts and no frame is owed; the first
   beyond-tolerance motion must step+render promptly and
   release must copy the CJK/emoji text intact. *)

open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let contains haystack needle =
  let lh = String.length haystack and ln = String.length needle in
  let rec go i =
    i + ln <= lh && (String.sub haystack i ln = needle || go (i + 1))
  in
  ln = 0 || go 0

let write_file path text =
  let oc = open_out_bin path in
  output_string oc text;
  close_out oc

let median_ms f =
  ignore (f ());
  let samples =
    List.init 5 (fun _ ->
        let t0 = Unix.gettimeofday () in
        ignore (f ());
        (Unix.gettimeofday () -. t0) *. 1000.)
    |> List.sort compare
  in
  List.nth samples 2

let () =
  (* --- tokens/analytics face --- *)
  let dir = Filename.temp_file "par784" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  Unix.putenv "OPENCODE_CONFIG_DIR" dir;
  let providers_json ~rates =
    let provider i =
      Printf.sprintf
        {|{"id":"relay%d","name":"relay%d","kind":"responsesRelay","baseUrl":"https://example.invalid/v1","defaultModel":"model-%d-0","nativeModels":[],"modelAliases":[],"groups":[{"id":"default","name":"default","kind":"text","status":"enabled","groupRatio":1,"keys":["sk-seeded"],"models":[],"responseProtocol":"openai"}]%s,"createdAt":1,"updatedAt":1}|}
        i i i
        (if rates && i = 4 then
           {|,"modelRates":[{"model":"model-4-4","inputUsdPerMillion":1000000,"outputUsdPerMillion":0}]|}
         else "")
    in
    Printf.sprintf {|{"providers":[%s]}|}
      (String.concat "," (List.init 20 provider))
  in
  write_file (Filename.concat dir "cxu.json")
    (providers_json ~rates:false);
  (* price book: only model-{i}-0 priced, like the bench *)
  let price_entries =
    List.init 20 (fun i ->
        Printf.sprintf
          {|{"key":"relay%d/default/model-%d-0","normalized":"relay%ddefaultmodel%d0","normalizedSuffix":"model%d0","currency":"USD","base":{"input":2,"output":8,"cacheRead":0.2,"cacheWrite":0.4},"tier":null,"source":"manual"}|}
          i i i i i)
    |> String.concat ","
  in
  Web_host.dispatch_override :=
    Some
      (fun ~method_ ~path ~query:_ ~body:_ ->
        match (method_, path) with
        | "GET", "/__plugin-web/token-prices" -> (
            match
              Json.parse
                (Printf.sprintf {|{"entries":[%s]}|} price_entries)
            with
            | Ok json -> Some (200, json)
            | Error _ -> Some (200, Json.Object []))
        | "POST", "/__plugin-web/normalize" ->
            Some
              ( 200,
                Json.Object
                  [ ("normalized", Json.Array [ Json.String "x" ]) ] )
        | _ -> None);
  let now_ms = Unix.gettimeofday () *. 1000. in
  let write_log path count start =
    let oc = open_out_bin path in
    for n = 0 to count - 1 do
      let i = start + n in
      Printf.fprintf oc
        {|{"at":%.0f,"provider":"relay%d","group":"default","model":"model-%d-%d","status":%d,"ms":%d,"inputTokens":100000,"cachedInputTokens":98000,"cacheWriteInputTokens":500,"outputTokens":800,"costUsd":0.0}|}
        (now_ms -. float_of_int (i mod (30 * 24 * 3600)) *. 1000.)
        (i mod 20) (i mod 20) (i mod 8)
        (if i mod 17 = 0 then 500 else 200)
        (30000 + (i mod 40000));
      output_char oc '\n'
    done;
    close_out oc
  in
  let stats = Filename.concat dir "cxu-requests.jsonl" in
  write_log (stats ^ ".1") 10000 0;
  write_log stats 30000 10000;
  Unix.putenv "CXU_STATS" stats;
  let summary () = Web_backend.gateway_tokens_summary () in
  let summary_text = Json.to_string (summary ()) in
  check "summary counts 40k" (contains summary_text {|"count":40000|});
  let timed name f =
    let ms = median_ms f in
    Printf.printf "par784 %s median %.1fms\n%!" name ms;
    check (name ^ " under 100ms") (ms < 100.)
  in
  timed "tokens summary" summary;
  timed "tokens daily" (fun () ->
      Web_backend.gateway_tokens_daily ~days:30);
  timed "tokens by" (fun () ->
      Web_backend.gateway_tokens_by ~dimension:"provider" ~days:30
        ~limit:10);
  timed "gateway performance" (fun () ->
      Web_backend.gateway_performance ~dimension:"model" ~days:30
        ~limit:5);
  timed "analytics overview" (fun () ->
      Web_backend.gateway_analytics ~mode:"overview"
        ~dimension:"provider"
        ~start_ms:(now_ms -. (29. *. 86_400_000.))
        ~end_ms:now_ms ~provider_id:None ~group_id:None ~model:None
        ~limit:10);
  (* append invalidation: one more line is counted *)
  let oc = open_out_gen [ Open_append; Open_binary ] 0o644 stats in
  Printf.fprintf oc
    {|{"at":%.0f,"provider":"relay0","group":"default","model":"model-0-0","status":200,"ms":10,"inputTokens":100,"cachedInputTokens":0,"cacheWriteInputTokens":0,"outputTokens":10,"costUsd":0.0}|}
    now_ms;
  output_char oc '\n';
  close_out oc;
  check "append counted"
    (contains (Json.to_string (summary ())) {|"count":40001|});
  (* rate-edit invalidation: adding modelRates to cxu.json
     reprices the previously unpriced model-4-4 rows *)
  let cost_of json =
    match Json.find "all" json with
    | Some all -> (
        match Option.bind (Json.find "cost" all) Json.as_float with
        | Some value -> value
        | None -> -1.)
    | None -> -1.
  in
  let before = cost_of (summary ()) in
  write_file (Filename.concat dir "cxu.json")
    (providers_json ~rates:true);
  let after = cost_of (summary ()) in
  Printf.printf "par784 cost before %.4f after %.1f\n%!" before after;
  check "modelRates edit reprices" (after > before +. 1_000_000.);

  (* --- drag-select face --- *)
  let model =
    { Message.id = "mock-1"; providerID = "mock"; variant = None }
  in
  let session = Session.create_new ~title:"Drag" () in
  let reply =
    List.init 12 (fun i ->
        Printf.sprintf
          "line%d \u{4e2d}\u{6587}\u{62d6}\u{9009}\u{6d4b}\u{8bd5}\u{884c} abcdefghij \u{1f600}\u{1f525} emoji \u{4e0e} CJK \u{6df7}\u{5408} 0123456789"
          i)
    |> String.concat "\n"
  in
  for i = 0 to 39 do
    ignore
      (Session.add_message session
         (Message.user (Printf.sprintf "turn %d please reply" i)));
    ignore
      (Session.add_message session
         (Message.assistant_text ~agent:"build" ~model reply))
  done;
  let tui =
    Tui.create ~model:"mock-1" ~provider:"mock"
      ~directory:"/tmp/proj" session
  in
  let state = Tui_app.create ~width:160 ~height:40 tui in
  ignore (Tui_app.render_lines ~width:160 ~height:40 state);
  let mouse kind x y = `Mouse (kind, (x, y), []) in
  let state, _ =
    Tui_app.step_term_event state (mouse (`Press `Left) 5 5)
  in
  (* same-cell motion: inside click tolerance, no selection *)
  let state, _ = Tui_app.step_term_event state (mouse `Drag 5 5) in
  check "same-cell drag starts no selection"
    (state.Tui_app.text_selection = None);
  (* first beyond-tolerance motion: step + render promptly *)
  let t0 = Unix.gettimeofday () in
  let state, _ = Tui_app.step_term_event state (mouse `Drag 9 6) in
  ignore (Tui_app.render_lines ~width:160 ~height:40 state);
  let first_ms = (Unix.gettimeofday () -. t0) *. 1000. in
  Printf.printf "par784 first drag motion %.2fms\n%!" first_ms;
  check "first drag motion under 100ms" (first_ms < 100.);
  check "selection live" (state.Tui_app.text_selection <> None);
  let state =
    List.fold_left
      (fun st i ->
        let st, _ =
          Tui_app.step_term_event st
            (mouse `Drag (9 + (i * 4)) (min 35 (6 + i)))
        in
        ignore (Tui_app.render_lines ~width:160 ~height:40 st);
        st)
      state
      (List.init 29 (fun i -> i + 1))
  in
  let _state, action =
    Tui_app.step_term_event state (mouse `Release 125 35)
  in
  (match action with
   | Tui_app.Copy_selection text ->
       check "copy long" (String.length text > 1000);
       check "copy cjk"
         (contains text "\u{4e2d}\u{6587}\u{62d6}\u{9009}");
       check "copy emoji" (contains text "\u{1f600}")
   | _ -> check "release copies" false);
  if !failures <> [] then begin
    Printf.printf "test_par784 FAILED %d/%d: %s\n%!"
      (List.length !failures) !total
      (String.concat ", " (List.rev !failures));
    exit 1
  end;
  Printf.printf "test_par784 ok (%d checks)\n%!" !total
