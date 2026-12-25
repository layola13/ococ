(* cxu stats charts: dimension share bars (provider/group,
   model) + time-trend buckets in cxu-stats output.
   Probe-compiles Cxu_common for the pure chart functions
   (bar scaling, success/error segments, share %, other-row
   folding, hour/day/multi-day bucket choice, bucket cap,
   empty/missing-field boundaries) and drives the built cxu
   CLI against a hand-written CXU_STATS jsonl (chart section
   sits between summary and recent, malformed lines and
   missing timestamps do not crash, empty/missing file). *)

let check name condition =
  if not condition then failwith ("check failed: " ^ name)

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let index_of haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i =
    if i + n > h then -1
    else if String.sub haystack i n = needle then i
    else go (i + 1)
  in
  go 0

let run_capture command =
  let channel = Unix.open_process_in command in
  let buffer = Buffer.create 4096 in
  (try
     while true do
       Buffer.add_channel buffer channel 4096
     done
   with End_of_file -> ());
  let status = Unix.close_process_in channel in
  (Buffer.contents buffer, status = Unix.WEXITED 0)

let write_file path text =
  let oc = open_out_bin path in
  output_string oc text;
  close_out oc

let () =
  let repo =
    let rec go dir depth =
      if
        Sys.file_exists (Filename.concat dir "lib/plugin_sdk.ml")
        && Sys.file_exists (Filename.concat dir "dune-project")
      then dir
      else if depth <= 0 then failwith "repo root not found"
      else go (Filename.dirname dir) (depth - 1)
    in
    go (Sys.getcwd ()) 6
  in
  let plugin = Filename.concat repo "plugins/cxu" in
  let home = Filename.temp_file "cxustatschart-home" "" in
  Sys.remove home;
  Unix.mkdir home 0o755;
  (* pure-function probe *)
  let probe = Filename.concat home "probe.ml" in
  write_file probe
    {|let check name cond =
  if not cond then failwith ("probe failed: " ^ name)

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let entry ?at ~provider ~group ~model ~status () =
  Json.Object
    ([ ("provider", Json.String provider);
       ("group", Json.String group);
       ("model", Json.String model);
       ("status", Json.Number (string_of_int status)) ]
     @ match at with
       | Some at ->
           [ ("at", Json.Number (Printf.sprintf "%.0f" at)) ]
       | None -> [])

let repeat n x = List.init n (fun _ -> x)

let () =
  (* formatCount/formatMoney exact reference thresholds *)
  let fc = Cxu_common.stats_format_count in
  let fm = Cxu_common.stats_format_money in
  check "formatCount plain below 1000"
    (fc 0.0 = "0" && fc 999.0 = "999" && fc 999.6 = "1000");
  check "formatCount K/M/B one decimal"
    (fc 1000.0 = "1.0K" && fc 12345.0 = "12.3K"
     && fc 1500000.0 = "1.5M" && fc 2500000000.0 = "2.5B"
     && fc (-1500.0) = "-1.5K");
  check "formatCount non-finite em dash"
    (fc Float.nan = "\xe2\x80\x94"
     && fc Float.infinity = "\xe2\x80\x94");
  check "formatMoney precision tiers"
    (fm 0.0 = "$0.0000" && fm 0.75 = "$0.7500"
     && fm 1.0 = "$1.00" && fm 99.999 = "$100.00"
     && fm 100.0 = "$100" && fm 123.4 = "$123"
     && fm (-2.5) = "$-2.50");
  check "formatMoney non-finite em dash"
    (fm Float.nan = "\xe2\x80\x94"
     && fm Float.neg_infinity = "\xe2\x80\x94");
  (* large chart values abbreviate, share stays exact *)
  let lines =
    Cxu_common.stats_dimension_chart_lines ~title:"t:"
      ~total:12345 [ ("a/g1", 12345, 12345) ]
  in
  check "dimension large count abbreviated"
    (contains (List.nth lines 1) "| 12.3K (100.0%)");
  let lines =
    Cxu_common.stats_metric_chart_lines ~title:"t:"
      ~format_value:Cxu_common.stats_format_money
      [ ("a/g1", 150.0) ]
  in
  check "metric large cost money tier"
    (contains (List.nth lines 1) "| $150 (100.0%)");
  (* bar scaling + success/error segments *)
  check "bar full width split 8/2 of 10"
    (Cxu_common.stats_bar ~max_count:10 ~count:10 ~success:8
     = String.make 24 '#' ^ String.make 6 'x');
  check "bar half scale all error"
    (Cxu_common.stats_bar ~max_count:10 ~count:5 ~success:0
     = String.make 15 'x');
  check "bar tiny count keeps one cell"
    (Cxu_common.stats_bar ~max_count:100 ~count:1 ~success:1
     = "#"
     && Cxu_common.stats_bar ~max_count:100 ~count:1 ~success:0
        = "x");
  check "bar both segments visible"
    (Cxu_common.stats_bar ~max_count:1000 ~count:100 ~success:99
     = "##x");
  check "bar zero count empty"
    (Cxu_common.stats_bar ~max_count:10 ~count:0 ~success:0 = "");
  (* dimension chart: sort, scale, share *)
  let lines =
    Cxu_common.stats_dimension_chart_lines ~title:"t:" ~total:15
      [ ("b/g2", 5, 0); ("a/g1", 10, 8) ]
  in
  check "dimension sorted desc with share"
    (lines
     = [ "t:";
         "  #1 a/g1 |" ^ String.make 24 '#' ^ String.make 6 'x'
         ^ "| 10 (66.7%)";
         "  #2 b/g2 |" ^ String.make 15 'x'
         ^ String.make 15 ' ' ^ "| 5 (33.3%)" ]);
  (* dimension tail folds into (other), shares still sum *)
  let many =
    List.init 20 (fun i ->
        (Printf.sprintf "n%02d" i, 20 - i, 20 - i))
  in
  let lines =
    Cxu_common.stats_dimension_chart_lines ~title:"t:" ~total:210
      many
  in
  check "dimension capped at 15 + other"
    (List.length lines = 1 + 15 + 1
     && contains (List.nth lines 16) "(other)"
     && contains (List.nth lines 16) "15 (7.1%)");
  (* metric chart: tokens/cost share, zero total omitted *)
  check "metric zero total omitted"
    (Cxu_common.stats_metric_chart_lines ~title:"t:"
       ~format_value:string_of_float [ ("a/g1", 0.0) ]
     = []);
  let lines =
    Cxu_common.stats_metric_chart_lines ~title:"t:"
      ~format_value:(fun v -> string_of_int (int_of_float v))
      [ ("b/g2", 250.0); ("a/g1", 750.0) ]
  in
  check "metric sorted desc with share"
    (lines
     = [ "t:";
         "  #1 a/g1 |" ^ String.make 30 '#' ^ "| 750 (75.0%)";
         "  #2 b/g2 |" ^ String.make 10 '#' ^ String.make 20 ' '
         ^ "| 250 (25.0%)" ]);
  (* requests+cost dual axis: count bar and cost marker
     scale to their own maxima, axis ranges labelled *)
  check "reqcost zero cost omitted"
    (Cxu_common.stats_req_cost_chart_lines ~title:"t:"
       [ ("a/g1", 10, 0.0) ]
     = []);
  let lines =
    Cxu_common.stats_req_cost_chart_lines ~title:"t:"
      [ ("b/g2", 5, 0.75); ("a/g1", 10, 0.25) ]
  in
  check "reqcost sorted, dual scaling + axis"
    (lines
     = [ "t:";
         "  #1 a/g1 |" ^ String.make 10 '#' ^ "o"
         ^ String.make 19 '#' ^ "| 10 $0.2500";
         "  #2 b/g2 |" ^ String.make 15 '#' ^ String.make 14 ' '
         ^ "o| 5 $0.7500";
         "  axis: requests 0..10, cost $0.0000..$0.7500" ]);
  let many =
    List.init 20 (fun i ->
        (Printf.sprintf "n%02d" i, 20 - i, 1.0))
  in
  let lines =
    Cxu_common.stats_req_cost_chart_lines ~title:"t:" many
  in
  check "reqcost capped at 15 + other sums both"
    (List.length lines = 1 + 16 + 1
     && contains (List.nth lines 16) "(other)"
     && contains (List.nth lines 16) "| 15 $5.00");
  (* grouped token bars: in/out/cached scaled to the
     largest single series value, total/share input+output *)
  check "grouped zero omitted"
    (Cxu_common.stats_grouped_token_chart_lines ~title:"t:"
       ~show_cached:true [ ("a/g1", 0, 0, 0) ]
     = []);
  let lines =
    Cxu_common.stats_grouped_token_chart_lines ~title:"t:"
      ~show_cached:true
      [ ("b/g2", 200, 50, 0); ("a/g1", 600, 150, 300) ]
  in
  check "grouped sorted desc, series scale + share"
    (lines
     = [ "t:";
         "  #1 a/g1 total 750 (75.0%)";
         "    in     |" ^ String.make 30 '#' ^ "| 600";
         "    out    |" ^ String.make 8 '=' ^ String.make 22 ' '
         ^ "| 150";
         "    cached |" ^ String.make 15 '.' ^ String.make 15 ' '
         ^ "| 300";
         "  #2 b/g2 total 250 (25.0%)";
         "    in     |" ^ String.make 10 '#' ^ String.make 20 ' '
         ^ "| 200";
         "    out    |" ^ String.make 3 '=' ^ String.make 27 ' '
         ^ "| 50";
         "    cached |" ^ String.make 30 ' ' ^ "| 0" ]);
  let lines =
    Cxu_common.stats_grouped_token_chart_lines ~title:"t:"
      ~show_cached:false [ ("a/g1", 600, 150, 300) ]
  in
  check "grouped cached hidden when field never logged"
    (List.length lines = 1 + 3
     && not (contains (String.concat "\n" lines) "cached"));
  let many =
    List.init 20 (fun i ->
        (Printf.sprintf "n%02d" i, 20 - i, 1, 1))
  in
  let lines =
    Cxu_common.stats_grouped_token_chart_lines ~title:"t:"
      ~show_cached:true many
  in
  check "grouped capped at 15 + other sums series"
    (List.length lines = 1 + (16 * 4)
     && contains (List.nth lines 61) "(other) total 20"
     && contains (List.nth lines 64) "| 5");
  (* trend: hour buckets, empty gap bucket kept *)
  let base = 1735689600000.0 in
  let hour = 3600000.0 in
  let lines =
    Cxu_common.stats_trend_chart_lines ~total:4
      [ (base, true); (base +. 1000.0, true);
        (base +. 2000.0, false); (base +. (2.0 *. hour), true) ]
  in
  check "trend hour buckets with gap"
    (List.length lines = 1 + 3
     && contains (List.hd lines) "hour buckets"
     && contains (List.nth lines 1) "|##"
     && contains (List.nth lines 1) "| 3"
     && contains (List.nth lines 2) "| 0"
     && contains (List.nth lines 3) "| 1");
  (* trend: day buckets past a day of span *)
  let day = 86400000.0 in
  let lines =
    Cxu_common.stats_trend_chart_lines ~total:2
      [ (base, true); (base +. (10.0 *. day), false) ]
  in
  check "trend day buckets"
    (List.length lines = 1 + 11
     && contains (List.hd lines) "day buckets"
     && contains (List.nth lines 11) "| 1");
  (* trend: bucket cap via multi-day buckets *)
  let lines =
    Cxu_common.stats_trend_chart_lines ~total:2
      [ (base, true); (base +. (100.0 *. day), true) ]
  in
  check "trend bucket cap 24"
    (List.length lines <= 1 + 24
     && contains (List.hd lines) "5-day buckets");
  (* trend boundaries *)
  check "trend no timestamps"
    (Cxu_common.stats_trend_chart_lines ~total:3 []
     = [ "requests over time:"; "  (no timestamps logged)" ]);
  let lines =
    Cxu_common.stats_trend_chart_lines ~total:4 [ (base, true) ]
  in
  check "trend reports untimestamped remainder"
    (contains
       (List.nth lines (List.length lines - 1))
       "(3 requests without timestamp not shown)");
  (* metric trend: tokens/cost over time, own-max scaling,
     gap bucket kept, untimestamped metric rows reported,
     zero/absent metric omitted *)
  let lines =
    Cxu_common.stats_metric_trend_chart_lines
      ~title:"tokens over time (in+out)"
      ~format_value:(fun v -> string_of_int (int_of_float v))
      ~missing:2
      [ (base, 750.0); (base +. 1000.0, 250.0);
        (base +. (2.0 *. hour), 500.0) ]
  in
  check "metric trend hour buckets with gap"
    (List.length lines = 1 + 3 + 1
     && contains (List.hd lines)
          "tokens over time (in+out) (hour buckets):"
     && contains (List.nth lines 1)
          ("|" ^ String.make 30 '#' ^ "| 1000")
     && contains (List.nth lines 2) "| 0"
     && contains (List.nth lines 3)
          ("|" ^ String.make 15 '#' ^ String.make 15 ' '
           ^ "| 500")
     && contains (List.nth lines 4)
          "(2 requests without timestamp not shown)");
  check "metric trend zero total omitted"
    (Cxu_common.stats_metric_trend_chart_lines ~title:"t"
       ~format_value:string_of_float ~missing:0
       [ (base, 0.0) ]
     = []);
  check "metric trend no samples omitted"
    (Cxu_common.stats_metric_trend_chart_lines ~title:"t"
       ~format_value:string_of_float ~missing:3 []
     = []);
  (* whole chart section over parsed entries *)
  check "charts empty entries" (Cxu_common.stats_chart_lines [] = []);
  let entries =
    repeat 8
      (entry ~at:base ~provider:"a" ~group:"g1" ~model:"m1"
         ~status:200 ())
    @ repeat 2
        (entry ~at:base ~provider:"a" ~group:"g1" ~model:"m1"
           ~status:500 ())
    @ repeat 5
        (entry ~provider:"b" ~group:"g2" ~model:"m2"
           ~status:503 ())
  in
  let text =
    String.concat "\n" (Cxu_common.stats_chart_lines entries)
  in
  check "charts group bar + share"
    (contains text
       ("a/g1 |" ^ String.make 24 '#' ^ String.make 6 'x'
        ^ "| 10 (66.7%)"));
  check "charts model bar + share"
    (contains text
       ("m2 |" ^ String.make 15 'x' ^ String.make 15 ' '
        ^ "| 5 (33.3%)"));
  check "charts trend counts only timestamped"
    (contains text "(5 requests without timestamp not shown)");
  (* single entry, every field missing: ? names, error
     segment, no-timestamp trend, no crash *)
  let text =
    String.concat "\n"
      (Cxu_common.stats_chart_lines [ Json.Object [] ])
  in
  check "charts missing fields degrade"
    (contains text ("?/? |" ^ String.make 30 'x' ^ "| 1 (100.0%)")
     && contains text "(no timestamps logged)");
  (* tokens/cost charts from usage fields; missing usage
     reported, absent metric omitted entirely *)
  let usage_entry provider group model status in_tok cached_tok
      out_tok cost =
    Json.Object
      [ ("provider", Json.String provider);
        ("group", Json.String group);
        ("model", Json.String model);
        ("status", Json.Number (string_of_int status));
        ("inputTokens", Json.Number (string_of_int in_tok));
        ("cachedInputTokens",
         Json.Number (string_of_int cached_tok));
        ("outputTokens", Json.Number (string_of_int out_tok));
        ("costUsd", Json.Number (Printf.sprintf "%.4f" cost)) ]
  in
  let text =
    String.concat "\n"
      (Cxu_common.stats_chart_lines
         [ usage_entry "a" "g1" "m1" 200 600 300 150 0.75;
           usage_entry "b" "g2" "m2" 200 200 0 50 0.25;
           entry ~provider:"b" ~group:"g2" ~model:"m2"
             ~status:503 () ])
  in
  check "charts grouped tokens by group + share"
    (contains text
       "tokens by provider/group (in/out/cached, # in, = out, \
        . cached):"
     && contains text "a/g1 total 750 (75.0%)"
     && contains text
          ("    cached |" ^ String.make 15 '.' ^ String.make 15 ' '
           ^ "| 300"));
  check "charts grouped tokens by model"
    (contains text "tokens by model (in/out/cached"
     && contains text "m2 total 250 (25.0%)");
  check "charts cost by group + model"
    (contains text "cost by provider/group (USD):"
     && contains text "| $0.7500 (75.0%)"
     && contains text "cost by model (USD):"
     && contains text "| $0.2500 (25.0%)");
  check "charts requests+cost by group + model"
    (contains text
       "requests+cost by provider/group (# requests, o cost):"
     && contains text "requests+cost by model (# requests, o cost):"
     && contains text
          "axis: requests 0..2, cost $0.0000..$0.7500");
  check "charts metric trend omitted without timestamps"
    (not (contains text "tokens over time")
     && not (contains text "cost over time"));
  check "charts missing usage/cost reported"
    (contains text "(1 requests without token usage not shown)"
     && contains text "(1 requests without cost not shown)");
  let text =
    String.concat "\n" (Cxu_common.stats_chart_lines entries)
  in
  check "charts no usage fields: metric charts omitted"
    (not (contains text "tokens by")
     && not (contains text "cost by")
     && not (contains text "requests+cost"));
  (* range filters: RangeTabs rolling windows + analytics
     local start/end dates *)
  check "range days exact"
    (Cxu_common.stats_range_days "all" = Some 365
     && Cxu_common.stats_range_days "month" = Some 30
     && Cxu_common.stats_range_days "week" = Some 7
     && Cxu_common.stats_range_days "day" = Some 1
     && Cxu_common.stats_range_days "year" = None);
  let day = Cxu_common.stats_day_ms in
  let start_ms =
    Cxu_common.stats_parse_day_ms ~end_of_day:false "2026-01-02"
  in
  let end_ms =
    Cxu_common.stats_parse_day_ms ~end_of_day:true "2026-01-02"
  in
  check "parse day inclusive span"
    (match (start_ms, end_ms) with
     | Some s, Some e -> e -. s = day -. 1.0
     | _ -> false);
  check "parse day rejects invalid"
    (Cxu_common.stats_parse_day_ms ~end_of_day:false "2026-02-30"
     = None
     && Cxu_common.stats_parse_day_ms ~end_of_day:false "2026/01/02"
        = None
     && Cxu_common.stats_parse_day_ms ~end_of_day:false "2026-1-2"
        = None);
  let now = 1_800_000_000_000.0 in
  let s, e =
    Cxu_common.stats_analytics_bounds ~now_ms:now ~start_date:None
      ~end_date:None
  in
  check "analytics default 29d..now"
    (s = now -. (29.0 *. day) && e = now);
  let s, e =
    Cxu_common.stats_analytics_bounds ~now_ms:now
      ~start_date:(Some "2026-01-10") ~end_date:(Some "2026-01-02")
  in
  check "analytics reversed bounds swap"
    (match
       ( Cxu_common.stats_parse_day_ms ~end_of_day:true "2026-01-02",
         Cxu_common.stats_parse_day_ms ~end_of_day:false "2026-01-10"
       )
     with
     | Some lo, Some hi -> s = lo && e = hi
     | _ -> false);
  let s, e =
    Cxu_common.stats_analytics_bounds ~now_ms:now
      ~start_date:(Some "2020-01-01") ~end_date:(Some "2026-01-02")
  in
  check "analytics span capped 366d"
    (e -. s = 366.0 *. day);
  let at_entry at =
    Json.Object [ ("at", Json.Number (string_of_float at)) ]
  in
  check "entry in bounds inclusive, missing excluded"
    (Cxu_common.stats_entry_in_bounds ~start_ms:100.0 ~end_ms:200.0
       (at_entry 100.0)
     && Cxu_common.stats_entry_in_bounds ~start_ms:100.0
          ~end_ms:200.0 (at_entry 200.0)
     && not
          (Cxu_common.stats_entry_in_bounds ~start_ms:100.0
             ~end_ms:200.0 (at_entry 99.0))
     && not
          (Cxu_common.stats_entry_in_bounds ~start_ms:100.0
             ~end_ms:200.0 (Json.Object [])));
  print_endline "probe ok"
|};
  let stage = Filename.concat home "stage" in
  ignore (run_capture ("mkdir -p " ^ Filename.quote stage));
  let out, ok =
    run_capture
      (Printf.sprintf
         "cp %s %s %s %s %s/ && cd %s && ocamlopt -thread -o probe \
          unix.cmxa threads.cmxa str.cmxa json.ml cxu_console.ml \
          cxu_common.ml probe.ml && ./probe"
         (Filename.quote (Filename.concat repo "lib/json.ml"))
         (Filename.quote (Filename.concat plugin "cxu_console.ml"))
         (Filename.quote (Filename.concat plugin "cxu_common.ml"))
         (Filename.quote probe) (Filename.quote stage)
         (Filename.quote stage))
  in
  check ("probe: " ^ out) (ok && contains out "probe ok");
  (* CLI end-to-end over a hand-written stats jsonl *)
  let _, ok =
    run_capture ("cd " ^ Filename.quote plugin ^ " && ./build.sh")
  in
  check "cxu built" ok;
  let cxu = Filename.concat plugin "cxu" in
  let stats = Filename.concat home "requests.jsonl" in
  let env =
    Printf.sprintf "HOME=%s CXU_STORE=%s CXU_STATS=%s"
      (Filename.quote home)
      (Filename.quote (Filename.concat home "cxu.json"))
      (Filename.quote stats)
  in
  let cli args =
    run_capture (env ^ " " ^ Filename.quote cxu ^ " " ^ args)
  in
  (* missing file: existing no-data message, no charts *)
  let out, ok = cli "stats" in
  check "stats missing file" (ok && contains out "no requests logged");
  (* empty file: zero total, no crash, no charts *)
  write_file stats "";
  let out, ok = cli "stats" in
  check "stats empty file"
    (ok && contains out "0 total" && not (contains out "charts:"));
  (* mixed data incl. malformed line + missing at *)
  let base = 1735689600000 in
  let line at provider group model status =
    Printf.sprintf
      "{\"at\":%d,\"provider\":\"%s\",\"group\":\"%s\",\
       \"model\":\"%s\",\"key\":\"sk-***\",\"status\":%d,\"ms\":12}"
      at provider group model status
  in
  write_file stats
    (String.concat "\n"
       (List.init 8 (fun _ -> line base "a" "g1" "m1" 200)
        @ List.init 2 (fun _ -> line base "a" "g1" "m1" 500)
        @ List.init 5 (fun _ -> line 0 "b" "g2" "m2" 503)
        @ [ "not json"; "" ])
     ^ "\n");
  let out, ok = cli "stats 3" in
  check ("stats cli ok: " ^ out) ok;
  check "stats summary kept"
    (contains out "a/g1: 10 requests, 80.0% success");
  check "stats chart section between summary and recent"
    (index_of out "a/g1: 10 requests" < index_of out "charts:"
     && index_of out "charts:" < index_of out "recent:");
  check "stats group chart bar"
    (contains out
       ("a/g1 |" ^ String.make 24 '#' ^ String.make 6 'x'
        ^ "| 10 (66.7%)"));
  check "stats model chart present"
    (contains out "requests by model" && contains out "m2 |");
  check "stats trend present with untimestamped note"
    (contains out "requests over time (hour buckets"
     && contains out "(5 requests without timestamp not shown)");
  (* CLI with usage/cost fields: metric charts present *)
  let usage_line provider group model in_tok cached_tok out_tok
      cost =
    Printf.sprintf
      "{\"at\":%d,\"provider\":\"%s\",\"group\":\"%s\",\"model\":\"%s\",\"key\":\"sk-***\",\"status\":200,\"ms\":12,\"inputTokens\":%d,\"cachedInputTokens\":%d,\"outputTokens\":%d,\"costUsd\":%.2f}"
      base provider group model in_tok cached_tok out_tok cost
  in
  write_file stats
    (usage_line "a" "g1" "m1" 600 300 150 0.75 ^ "\n"
     ^ usage_line "b" "g2" "m2" 200 0 50 0.25 ^ "\n");
  let out, ok = cli "stats" in
  check ("stats cli usage ok: " ^ out) ok;
  check ("stats cli tokens/cost charts: " ^ out)
    (contains out "tokens by provider/group (in/out/cached"
     && contains out "a/g1 total 750 (75.0%)"
     && contains out "| 300"
     && contains out "cost by model (USD):"
     && contains out "| $0.2500 (25.0%)"
     && contains out "tokens over time (in+out) (hour buckets):"
     && contains out "| 1.0K"
     && contains out "cost over time (USD) (hour buckets):"
     && contains out "| $1.00"
     && contains out "requests+cost by model (# requests, o cost):"
     && contains out
          "axis: requests 0..1, cost $0.0000..$0.7500");
  (* range filters over relative timestamps *)
  let now_ms = int_of_float (Unix.gettimeofday () *. 1000.0) in
  let day_ms = 86_400_000 in
  write_file stats
    (String.concat "\n"
       [ line now_ms "a" "g1" "m1" 200;
         line (now_ms - (3 * day_ms)) "b" "g2" "m2" 200;
         line (now_ms - (40 * day_ms)) "c" "g3" "m3" 200;
         "{\"provider\":\"d\",\"group\":\"g4\",\"model\":\"m4\",\
          \"status\":200,\"ms\":1}" ]
     ^ "\n");
  let out, ok = cli "stats day" in
  check ("stats range day: " ^ out)
    (ok && contains out "1 total (range day, last 1d)"
     && contains out "a/g1: 1 requests"
     && not (contains out "b/g2:")
     && contains out
          "(1 requests without timestamp excluded by range)");
  let out, ok = cli "stats week" in
  check ("stats range week: " ^ out)
    (ok && contains out "2 total (range week, last 7d)"
     && contains out "b/g2: 1 requests"
     && not (contains out "c/g3:"));
  let out, ok = cli "stats all" in
  check ("stats range all is 365d: " ^ out)
    (ok && contains out "3 total (range all, last 365d)"
     && contains out "c/g3: 1 requests");
  let today =
    let tm = Unix.localtime (Unix.gettimeofday ()) in
    Printf.sprintf "%04d-%02d-%02d" (tm.Unix.tm_year + 1900)
      (tm.Unix.tm_mon + 1) tm.Unix.tm_mday
  in
  let out, ok =
    cli (Printf.sprintf "stats --from %s --to %s" today today)
  in
  check ("stats analytics today: " ^ out)
    (ok && contains out "1 total" && contains out "a/g1: 1 requests"
     && not (contains out "b/g2:"));
  let out, ok = cli "stats bogus 2>&1" in
  check "stats bad range rejected" (not ok && contains out "usage");
  let out, ok = cli "stats week --from 2026-01-01 2>&1" in
  check "stats range+dates rejected"
    (not ok && contains out "cannot be combined");
  let out, ok = cli "stats" in
  check "stats unfiltered unchanged"
    (ok && contains out "4 total" && contains out "d/g4: 1 requests");
  print_endline "test_cxustatschart ok"
