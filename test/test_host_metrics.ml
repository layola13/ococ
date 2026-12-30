(* Host performance sampling (user 2026-12-29): parsers,
   1Hz cache, live /proc cross-check on Linux. *)
open Ocaml_opencode_lib

let check name cond =
  if not cond then failwith ("FAIL " ^ name)

let () =
  let stat =
    "cpu  100 0 50 800 50 0 0 0 0 0\ncpu0 50 0 25 400 25 0 0 0 0 0\n\
     cpu1 50 0 25 400 25 0 0 0 0 0\nintr 1\n"
  in
  check "stat cpu"
    (Host_metrics.parse_stat_cpu stat = Some (850., 1000.));
  check "cores" (Host_metrics.count_cores stat = 2);
  let meminfo =
    "MemTotal:       16384000 kB\nMemFree:         1024000 kB\n\
     MemAvailable:    8192000 kB\nSwapTotal:       2097152 kB\n\
     SwapFree:        1048576 kB\n"
  in
  let total, free, swap_total, swap_free =
    Host_metrics.parse_meminfo meminfo
  in
  check "mem total" (total = Some (16384000. *. 1024.));
  check "mem available preferred" (free = Some (8192000. *. 1024.));
  check "swap" (swap_total = Some (2097152. *. 1024.)
                && swap_free = Some (1048576. *. 1024.));
  check "loadavg"
    (Host_metrics.parse_loadavg "0.52 0.58 0.59 1/234 5678"
     = Some (0.52, 0.58, 0.59));
  check "uptime" (Host_metrics.parse_uptime "12345.67 89012.34" = Some 12345.67);
  check "cpu model"
    (Host_metrics.parse_cpu_model
       "processor\t: 0\nmodel name\t: Intel(R) Core(TM) i7\n"
     = Some "Intel(R) Core(TM) i7");
  check "self jiffies"
    (Host_metrics.parse_self_cpu_jiffies
       "123 (opencode fast) S 1 2 3 4 5 6 7 8 9 10 111 222 0 0"
     = Some 333.);
  check "self rss"
    (Host_metrics.parse_self_rss "Name:\tx\nVmRSS:\t  51200 kB\n"
     = Some (51200. *. 1024.));
  (* live sample + 1Hz cache identity *)
  Host_metrics.reset_for_test ();
  let first = Host_metrics.sample () in
  let second = Host_metrics.sample () in
  check "cache same reading" (first.timestamp_ms = second.timestamp_ms);
  if Platform.is_linux then begin
    check "live mem total" (first.mem_total <> None);
    check "live cores" (first.cores <> None);
    check "live rss" (first.app_rss <> None);
    check "live disk" (first.disk_total <> None);
    check "first cpu delta none" (first.cpu_percent = None);
    (* after the cache window a delta exists *)
    Unix.sleepf 1.1;
    let third = Host_metrics.sample () in
    check "cpu delta present" (third.cpu_percent <> None);
    (match third.cpu_percent with
     | Some pct -> check "cpu range" (pct >= 0. && pct <= 100.)
     | None -> ());
    (match (third.mem_used, third.mem_total) with
     | Some used, Some total ->
         check "mem used range" (used >= 0. && used <= total)
     | _ -> failwith "FAIL mem used")
  end;
  (* sidebar Host section renders + folds *)
  let sidebar =
    Tui_sidebar.create_sidebar ~color_enabled:false
      ~host_rows:
        [ [ ("CPU ", Tui_sidebar.Host_base);
            ("52%", Tui_sidebar.Host_ok);
            (" \u{00b7} RAM ", Tui_sidebar.Host_base);
            ("81%", Tui_sidebar.Host_warn) ];
          [ ("APP ", Tui_sidebar.Host_base);
            ("90%", Tui_sidebar.Host_bad);
            (" \u{00b7} 100.8 MB \u{00b7} ", Tui_sidebar.Host_muted);
            ("50 FPS", Tui_sidebar.Host_ok) ];
          [ ("Disk ", Tui_sidebar.Host_base);
            ("2%", Tui_sidebar.Host_ok);
            (" \u{00b7} 7.3 GB free", Tui_sidebar.Host_muted) ];
          [ ("Load ", Tui_sidebar.Host_base);
            ("1.00 / 2.00 / 3.00", Tui_sidebar.Host_muted) ] ]
      ()
  in
  let text =
    String.concat "\n"
      (Tui_sidebar.render_sidebar ~height:30 sidebar)
  in
  let contains needle =
    let n = String.length needle and h = String.length text in
    let rec go i =
      i + n <= h && (String.sub text i n = needle || go (i + 1))
    in
    go 0
  in
  check "host header" (contains "Host");
  check "host cpu row" (contains "CPU 52%");
  check "host app row" (contains "100.8 MB");
  (* cxu 65/85 coloring: ok/warn/bad values carry the theme
     success/warning/error fg codes, not the muted grey *)
  let colored =
    String.concat "\n"
      (Tui_sidebar.render_sidebar ~height:30
         { sidebar with color_enabled = true })
  in
  let has needle =
    let n = String.length needle and h = String.length colored in
    let rec go i =
      i + n <= h && (String.sub colored i n = needle || go (i + 1))
    in
    go 0
  in
  let theme = Tui_theme.default in
  (* combined SGR merges fg+bg into one sequence; match the
     fg parameter run without its trailing m *)
  let fg_param c =
    let code = Tui_theme.fg_code c in
    String.sub code 0 (String.length code - 1)
  in
  check "host ok green"
    (has (fg_param theme.text_feedback_success.base));
  check "host warn yellow"
    (has (fg_param theme.text_feedback_warning.base));
  check "host bad red"
    (has (fg_param theme.text_feedback_error.base));
  let folded = Tui_sidebar.toggle_host sidebar in
  check "host folds" (not folded.host_open);
  let folded_text =
    String.concat "\n"
      (Tui_sidebar.render_sidebar ~height:30 folded)
  in
  check "folded hides rows"
    (not (String.length folded_text > 0
          && (let n = String.length "100.8 MB" in
              let rec go i =
                i + n <= String.length folded_text
                && (String.sub folded_text i n = "100.8 MB"
                    || go (i + 1))
              in
              go 0)));
  print_endline "test_host_metrics ok"
