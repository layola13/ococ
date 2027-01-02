(* Slice 28 probe: tui_util remainder semantics. Hex output. *)
open Tui_util

let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let p l s = Printf.printf "%s %s\n%!" l (hex s)
let pi l i = Printf.printf "%s %d\n%!" l i
let pb l b = Printf.printf "%s %b\n%!" l b
let po l = function None -> p l "<none>" | Some s -> p l s
let pl l xs = p l (String.concat "|" xs)

let attempt l f =
  match (try Ok (f ()) with e -> Error (Printexc.to_string e)) with
  | Ok s -> p l s
  | Error e -> p l ("EXC:" ^ e)

let read_all path =
  try
    let ic = open_in_bin path in
    let s = really_input_string ic (in_channel_length ic) in
    close_in ic;
    s
  with e -> "EXC:" ^ Printexc.to_string e

let () =
  (* timing_log: run with OPENCODE_DEBUG_TIMING unset *)
  pb "tm00_env_unset" (Sys.getenv_opt "OPENCODE_DEBUG_TIMING" = None);
  timing_log "noop" 0.0;
  Unix.putenv "OPENCODE_DEBUG_TIMING" "";
  timing_log "empty-path" 0.0;
  p "tm01_empty_path_survived" "yes";
  Unix.putenv "OPENCODE_DEBUG_TIMING" "/nonexistent-dir-xyz/timing.log";
  timing_log "bad-dir" 0.0;
  p "tm02_bad_dir_survived" "yes";
  Unix.putenv "OPENCODE_DEBUG_TIMING" "/tmp";
  timing_log "is-dir" 0.0;
  p "tm03_is_dir_survived" "yes";
  let path = "probe_timing.log" in
  (try Sys.remove path with _ -> ());
  Unix.putenv "OPENCODE_DEBUG_TIMING" path;
  timing_log "past" (Unix.gettimeofday () -. 1.2345);
  timing_log "future" (Unix.gettimeofday () +. 2.5);
  timing_log "pct%s\nnl\xff" (Unix.gettimeofday ());
  p "tm04_file" (read_all path);
  pi "tm05_mode" ((Unix.stat path).Unix.st_perm);
  (* append preserves *)
  timing_log "again" (Unix.gettimeofday ());
  let content = read_all path in
  pi "tm06_lines" (List.length (String.split_on_char '\n' content));
  pb "tm07_prefix_kept" (starts_with "past " content)

let () =
  List.iteri
    (fun i (w, h) ->
      let a, b = clamp_terminal_size w h in
      Printf.printf "cl%02d %d %d\n%!" i a b)
    [
      (80, 24); (0, 0); (-5, -1); (2000, 1000); (2001, 1001);
      (max_int, max_int); (min_int, min_int); (1, 1); (20, 5); (500, 200);
    ];
  pl "mt01" (map_tail (fun x -> x ^ "!") [ "a"; "b"; "c" ]);
  pl "mt02" (map_tail (fun x -> x) []);
  let order = ref [] in
  ignore (map_tail (fun x -> order := x :: !order; x) [ 1; 2; 3 ]);
  pl "mt03_order" (List.map string_of_int (List.rev !order));
  pl "tt01" (take_tail 2 [ "a"; "b"; "c" ]);
  pl "tt02" (take_tail 0 [ "a" ]);
  pl "tt03" (take_tail (-3) [ "a" ]);
  pl "tt04" (take_tail max_int [ "a"; "b" ]);
  pl "tt05" (take_tail 5 [])

let utf8_cases =
  [
    ""; "abc"; "\xff\xfe"; "\xc0\xaf"; "\xed\xa0\x80"; "\xf4\x90\x80\x80";
    "\xe2\x82"; "a\xe2\x82"; "\xe2\x28\xa1"; "\xf0\x9f\x87"; "\xf0\x28\x8c\x28";
    "\xef\xbf\xbd"; "a\xffb"; "\xc2\x80"; "\xc2"; "\xe0\x80\x80";
    "\xe0\xa0\x80"; "\xf0\x90\x80\x80"; "\x80\x80"; "caf\xc3\xa9";
    "\xf4\x8f\xbf\xbf"; "\xf5\x80"; "a\xe2\x82b";
  ]

let () =
  List.iteri
    (fun i s ->
      p (Printf.sprintf "us%02d" i) (utf8_sanitize s);
      pi (Printf.sprintf "ul%02d" i) (utf8_length s);
      List.iter
        (fun n ->
          p (Printf.sprintf "up%02d_%d" i n) (utf8_prefix s n))
        [ -1; 0; 1; 2; 3; 100 ];
      List.iter
        (fun n ->
          p (Printf.sprintf "ub%02d_%d" i n) (utf8_byte_prefix s n))
        [ -1; 0; 1; 2; 3; 4; 100 ])
    utf8_cases;
  attempt "up_huge" (fun () -> utf8_prefix "abc" max_int);
  attempt "up_huge2" (fun () -> string_of_int (String.length (utf8_prefix "abc" (max_int / 2))));
  attempt "ub_huge" (fun () -> utf8_byte_prefix "abc" max_int)

let () =
  List.iteri
    (fun i input -> po (Printf.sprintf "ft%02d" i) (filetype input))
    [
      None; Some ""; Some "x.ml"; Some ".ml"; Some "Makefile"; Some "makefile";
      Some "MAKEFILE"; Some "a/b.ML"; Some "a/b."; Some "a/b"; Some "a.tar.gz";
      Some "x.html.erb"; Some "dir.with.dots/file"; Some "a/"; Some "/";
      Some ".gitignore"; Some "x.tsx"; Some "x.jsx"; Some "x.js"; Some "x.mts";
      Some "foo.dockerfile"; Some "Dockerfile"; Some ".dockerfile";
      Some "a\\b.ml"; Some "x.c++"; Some "x.html"; Some "..ml"; Some ".";
      Some ".."; Some "a/.hidden.py"; Some "x.unknownext"; Some "makefile.py";
      Some "a/Makefile"; Some "a/.makefile"; Some "x.TS"; Some "\xff.ml";
    ];
  pi "ft_table_len" (List.length language_extensions)

let () =
  let mq l value width offset =
    let parts = marquee_text_parts value width offset in
    pl l
      (List.map
         (fun part -> part.value ^ (if part.separator then "<S>" else ""))
         parts);
    p (l ^ "_text") (marquee_text value width offset)
  in
  mq "mq01" "hello" 10 0;
  mq "mq02" "hello" 5 3;
  mq "mq03" "hello world" 5 0;
  mq "mq04" "hello world" 5 1;
  mq "mq05" "hello world" 5 2;
  mq "mq06" "hello world" 5 5;
  mq "mq07" "hello world" 5 11;
  mq "mq08" "hello world" 5 13;
  mq "mq09" "hello world" 5 14;
  mq "mq10" "hello world" 5 100;
  mq "mq11" "hello" 0 5;
  mq "mq12" "hello" (-3) 5;
  mq "mq13" "hello world" 5 (-2);
  mq "mq14" "" 5 3;
  mq "mq15" "\xe4\xb8\xad\xe6\x96\x87abc" 4 1;
  mq "mq16" "\xe4\xb8\xad\xe6\x96\x87abc" 4 2;
  mq "mq17" "\xe4\xb8\xad\xe6\x96\x87abc" 4 3;
  mq "mq18" "a\xc2\xb7b cdef" 4 2;
  mq "mq19" "a\xc2\xb7b cdef" 4 6;
  mq "mq20" "abcdef" 3 max_int;
  mq "mq21" "\xf0\x9f\x87\xba\xf0\x9f\x87\xb8xyz" 3 2;
  mq "mq22" "e\xcc\x81xyz w" 3 1;
  mq "mq23" "\x1b[31mabcdef" 3 2;
  pi "mq24_cycle" (marquee_cycle_width "hello");
  pi "mq25_cycle_empty" (marquee_cycle_width "");
  pb "mq26_over" (marquee_overflows "hello" 5);
  pb "mq27_over" (marquee_overflows "hello" 4);
  pb "mq28_over_neg" (marquee_overflows "" (-1));
  p "mq29_gap" marquee_gap

let () =
  let hc l counts ids models =
    pb l
      (has_connected_provider ~integration_connection_counts:counts
         ~provider_ids:ids ~models)
  in
  hc "hc01" [] [] [];
  hc "hc02" [ 0; 0 ] [] [];
  hc "hc03" [ 0; 1 ] [] [];
  hc "hc04" [ -1 ] [] [];
  hc "hc05" [] [ "opencode" ] [ ("opencode", None) ];
  hc "hc06" [] [ "anthropic" ] [ ("anthropic", Some "deprecated") ];
  hc "hc07" [] [ "anthropic" ] [ ("anthropic", Some "active") ];
  hc "hc08" [] [ "anthropic" ] [ ("anthropic", None) ];
  hc "hc09" [] [ "other" ] [ ("anthropic", None) ];
  hc "hc10" [] [ "anthropic"; "anthropic" ] [ ("anthropic", Some "Deprecated") ];
  hc "hc11" [ 0 ] [ "opencode"; "x" ] [ ("opencode", None); ("x", Some "deprecated") ]

let () =
  List.iteri
    (fun i s ->
      let m = parse_model s in
      p (Printf.sprintf "pm%02d" i)
        (m.provider_id ^ "|" ^ m.model_id ^ "|"
        ^ Option.value m.variant ~default:"<none>"))
    [ ""; "/"; "a"; "a/b"; "a/b/c"; "/b"; "a/"; "//"; "a//b" ];
  let fm l m = p l (format_model_ref m) in
  fm "fm01" { provider_id = "p"; model_id = "m"; variant = None };
  fm "fm02" { provider_id = "p"; model_id = "m"; variant = Some "v" };
  fm "fm03" { provider_id = ""; model_id = ""; variant = Some "" };
  fm "fm04" { provider_id = "p"; model_id = "a/b"; variant = Some "v/x" };
  let sl l ?models ?previous m = p l (switch_label ?models ?previous m) in
  let cur = { provider_id = "p"; model_id = "m"; variant = Some "high" } in
  sl "sl01" cur;
  sl "sl02" ~previous:{ cur with variant = Some "low" } cur;
  sl "sl03" ~previous:cur { cur with variant = None };
  sl "sl04" ~previous:{ cur with model_id = "other" } cur;
  sl "sl05" ~models:[ ("p", "m", "Pretty") ] cur;
  sl "sl06" ~models:[ ("p", "m", "Pretty") ] { cur with variant = Some "default" };
  sl "sl07" ~models:[ ("p", "m", "Pretty") ] { cur with variant = None };
  sl "sl08" ~models:[ ("p", "m", "Pretty") ] { cur with variant = Some "" };
  sl "sl09" ~models:[ ("p", "m", "First"); ("p", "m", "Second") ] cur;
  sl "sl10" ~models:[] cur;
  sl "sl11" ~models:[ ("p", "m", "") ] cur;
  sl "sl12" ~previous:{ cur with provider_id = "q" }
    ~models:[ ("p", "m", "Pretty") ] cur;
  sl "sl13" ~previous:{ cur with variant = None } cur

let node id parent_id = { id; parent_id }

let () =
  let sf l sessions id =
    pl l
      (List.map
         (fun (s, prefix) -> prefix ^ s.id)
         (session_family sessions id))
  in
  sf "sf01" [] "x";
  sf "sf02" [ node "root" None ] "root";
  sf "sf03" [ node "root" None; node "a" (Some "root"); node "b" (Some "root") ] "a";
  sf "sf04"
    [
      node "root" None; node "a" (Some "root"); node "b" (Some "root");
      node "a1" (Some "a"); node "a2" (Some "a"); node "b1" (Some "b");
      node "a1x" (Some "a1");
    ]
    "a1x";
  sf "sf05" [ node "orphan" (Some "ghost"); node "kid" (Some "orphan") ] "kid";
  sf "sf06" [ node "root" None; node "a" (Some "root") ] "missing";
  (* duplicate ids: first match for by_id, both children listed *)
  sf "sf07"
    [
      node "root" None; node "a" (Some "root"); node "a" (Some "root");
      node "k" (Some "a");
    ]
    "a";
  (* sf08 cycle/duplicate-root-id case nonterminates in the oracle
     (walk re-expands children of the duplicated root id forever);
     see probe_cycle.ml / probe_cycle.out. Terminating variant: *)
  sf "sf08"
    [ node "root" None; node "a" (Some "root"); node "root2" (Some "a") ]
    "a";
  sf "sf09"
    [
      node "r" None; node "a" (Some "r"); node "b" (Some "r");
      node "c" (Some "r"); node "b1" (Some "b"); node "b2" (Some "b");
      node "b1x" (Some "b1");
    ]
    "b2"

let job kind job_id session_id child_session_id title =
  { kind; job_id; session_id; child_session_id; title }

let () =
  let parents =
    [ ("child", Some "mid"); ("mid", Some "root"); ("root", None);
      ("loop1", Some "loop2"); ("loop2", Some "loop1"); ("self", Some "self") ]
  in
  let parent_id id =
    match List.assoc_opt id parents with Some p -> p | None -> None
  in
  let oj l jobs sid =
    pl l (List.map (fun j -> j.job_id) (owned_jobs jobs sid parent_id))
  in
  let jobs =
    [
      job "shell" "j1" "root" None None;
      job "subagent" "j2" "root" (Some "child") None;
      job "subagent" "j3" "root" None None;
      job "subagent" "j4" "elsewhere" (Some "orphan") None;
      job "other" "j5" "mid" (Some "child") None;
      job "subagent" "j6" "root" (Some "loop1") None;
      job "shell" "j7" "loop1" None None;
      job "shell" "j8" "self" None None;
      job "subagent" "j9" "root" (Some "root") None;
    ]
  in
  oj "oj01" jobs "root";
  oj "oj02" jobs "mid";
  oj "oj03" jobs "child";
  oj "oj04" jobs "loop1";
  oj "oj05" jobs "self";
  oj "oj06" jobs "orphan";
  oj "oj07" jobs "elsewhere";
  oj "oj08" [] "root";
  (* parent_id unknown for subagent child falls back to job.session_id *)
  oj "oj09" [ job "subagent" "jx" "root" (Some "unknown-child") None ] "root";
  oj "oj10" [ job "subagent" "jx" "root" (Some "unknown-child") None ] "unknown-child"

let () =
  let sc l codes title =
    p l (script_label codes (job "subagent" "j" "s" None title))
  in
  sc "sc01" [] None;
  sc "sc02" [] (Some "My Title");
  sc "sc03" [] (Some "");
  sc "sc04" [ "echo hi" ] None;
  sc "sc05" [ "first"; "second" ] None;
  sc "sc06" [ "first"; "\n  \n\t\n" ] (Some "T");
  sc "sc07" [ "\n\n  ls -la  \n echo x" ] None;
  sc "sc08" [ "\r\n\x0c hi \r\n" ] None;
  sc "sc09" [ "" ] None;
  sc "sc10" [ "  \x0bvertical\x0b  " ] None;
  List.iteri
    (fun i (tokens, percent) ->
      p (Printf.sprintf "cu%02d" i) (format_context_usage tokens percent))
    [
      (0, None); (999, Some 0); (1000, Some 5); (1234567, Some 100);
      (-5, Some (-1)); (max_int, Some max_int); (min_int, None);
    ]

let () =
  let sp l patch size =
    match
      (try Ok (split_added_patch patch size)
       with e -> Error (Printexc.to_string e))
    with
    | Error e -> p l ("EXC:" ^ e)
    | Ok None -> p l "<none>"
    | Ok (Some chunks) ->
        pl l
          (List.map
             (fun c ->
               Printf.sprintf "rows=%d lines=[%s] patch=<%s>" c.rows
                 (String.concat "," c.lines) c.patch)
             chunks)
  in
  sp "sp01" "@@ -0,0 +1,3 @@\n+a\n+b\n+c\n" 2;
  sp "sp02" "@@ -0,0 +1,3 @@\n+a\n+b\n+c" 2;
  sp "sp03" "diff --git a/x b/x\n--- /dev/null\n+++ b/x\n@@ -0,0 +1,2 @@\n+a\n+b\n" 1;
  sp "sp04" "no header\n+a\n" 2;
  sp "sp05" "@@ -0,0 +1,3 @@\n+a\n+b\n" 2;
  sp "sp06" "@@ -0,0 +1,2 @@\n+a\n-b\n" 2;
  sp "sp07" "@@ -0,0 +1,2 @@\n+a\n+b\n\\ No newline at end of file" 1;
  sp "sp08" "@@ -0,0 +1,2 @@\n+a\n+b\n\\ No newline at end of file\n" 1;
  sp "sp09" "@@ -0,0 +1,0 @@\n" 5;
  sp "sp10" "@@ -0,0 +1,0 @@\n" 1;
  sp "sp11" "@@ -0,0 +1,2 @@\n+a\n+b\n" 0;
  sp "sp12" "@@ -0,0 +1,2 @@\n+a\n+b\n" (-1);
  sp "sp13" "@@ -0,0 +1,2 @@\n+a\n+b\n" 100;
  sp "sp14" "@@ -0,0 +1,03 @@\n+a\n+b\n+c\n" 3;
  sp "sp15" "@@ -0,0 +1,0x2 @@\n+a\n+b\n" 2;
  sp "sp16" "@@ -0,0 +1,1_0 @@\n+a\n+b\n+c\n+d\n+e\n+f\n+g\n+h\n+i\n+j\n" 5;
  sp "sp17" "@@ -0,0 +1,+2 @@\n+a\n+b\n" 2;
  sp "sp18" "@@ -0,0 +1,-1 @@\n" 2;
  sp "sp19" "@@ -0,0 +1,2@@\n+a\n+b\n" 2;
  sp "sp20" "@@ -0,0 +1,2" 2;
  sp "sp21" "@@ -0,0 +1,x @@\n@@ -0,0 +1,1 @@\n+a\n" 1;
  sp "sp22" "@@ -0,0 +1,2 @@ extra\n+a\n+b\n" 2;
  sp "sp23" "@@ -0,0 +1,2 @@\n+a\n+b\n\n" 2;
  sp "sp24" "@@ -0,0 +1,1 @@\n+\n" 1;
  sp "sp25" "@@ -0,0 +1,1 @@\r\n+a\r\n" 1;
  sp "sp26" "@@ -0,0 +1,999999999999999999999 @@\n+a\n" 2;
  sp "sp27" "" 1;
  sp "sp28" "@@ -0,0 +1,2 @@\n+a\n\\ No newline at end of file\n" 2;
  sp "sp29" "@@ -0,0 +1,3 @@\n+a\n+b\n+c\n\\ No newline at end of file extra" 2;
  sp "sp30" "pre\n@@ -0,0 +1,1 @@\n+x" max_int

let () =
  List.iteri
    (fun i s -> p (Printf.sprintf "wd%02d" i) (wildcard_directory s))
    [
      "no-wild"; "*"; "/*"; "//*"; "C:\\*"; "C:/*"; "C:*"; "/a/b/*";
      "/a/b*"; "a/**"; "\\*"; "\\\\server\\share\\*"; "C:\\a\\*";
      "a/b/c*"; "*a"; ":/ *"; "a/b/"; ""; "/a//b//*"; "ab*cd*";
      "C:\\\\*"; "\\\\*"; "x:\\y*"; "1:\\*";
    ];
  let pp l action resources metadata =
    let r = permission_presentation ~action ~resources ~metadata in
    pl l (r.icon :: r.title :: r.lines)
  in
  pp "pp01" "external_directory" [ "/a/*"; "/b/*" ] [];
  pp "pp02" "external_directory" [ "/a/*" ] [ ("filepath", "/f/*") ];
  pp "pp03" "external_directory" [ "/a/*" ]
    [ ("parentDir", "/p/*"); ("filepath", "/f/*") ];
  pp "pp04" "external_directory" [] [];
  pp "pp05" "external_directory" [] [ ("parentDir", ""); ("filepath", "") ];
  pp "pp06" "webfetch" [] [ ("url", "https://x") ];
  pp "pp07" "webfetch" [ "ignored" ] [];
  pp "pp08" "websearch" [] [ ("query", "cats") ];
  pp "pp09" "websearch" [] [];
  pp "pp10" "artifact_publish" []
    [ ("title", "T"); ("destination", "D"); ("visibility", "public") ];
  pp "pp11" "artifact_publish" [] [];
  pp "pp12" "doom_loop" [ "x" ] [];
  pp "pp13" "shell" [ "ls"; "pwd" ] [];
  pp "pp14" "shell" [] [];
  pp "pp15" "edit" [ "x" ] [];
  pp "pp16" "" [] [];
  pp "pp17" "webfetch" [] [ ("url", "first"); ("url", "second") ];
  let pa l action save =
    pl l (permission_always_lines ~action ~save)
  in
  pa "pa01" "shell" [ "*" ];
  pa "pa02" "shell" [];
  pa "pa03" "shell" [ "*"; "x" ];
  pa "pa04" "edit" [ "/a/*"; "/b/*" ];
  List.iteri
    (fun i s -> p (Printf.sprintf "po%02d" i) (permission_option_label s))
    [ "once"; "always"; "reject"; "confirm"; "cancel"; ""; "ONCE"; " once" ];
  p "ps01" (permission_semantic_label "shell" None);
  p "ps02" (permission_semantic_label "shell" (Some ""));
  p "ps03" (permission_semantic_label "shell" (Some "Run ls"))

let () =
  let ed l ~title ~error ?context ?diagnostic_ref () =
    let text, prompt = error_details ~title ~error ?context ?diagnostic_ref () in
    p (l ^ "_text") text;
    p (l ^ "_prompt") prompt
  in
  ed "ed01" ~title:"T" ~error:"boom" ();
  ed "ed02" ~title:"T" ~error:"boom" ~context:"ctx" ~diagnostic_ref:"ref-1" ();
  ed "ed03" ~title:"" ~error:"" ~context:"" ~diagnostic_ref:"" ();
  let er l ?session ?updated_version () =
    match epilogue_rows ?session ?updated_version () with
    | None -> p l "<none>"
    | Some rows -> pl l rows
  in
  er "er01" ();
  er "er02" ~updated_version:"v2" ();
  er "er03" ~session:("My Title", "ses_1") ();
  er "er04" ~session:("T", "s") ~updated_version:"v2" ();
  er "er05" ~session:("", "") ~updated_version:"" ()

let () =
  let co l output max_lines max_chars =
    let text, collapsed = collapse_tool_output output max_lines max_chars in
    p l (text ^ (if collapsed then "<C>" else "<F>"))
  in
  co "co01" "a\nb" 2 10;
  co "co02" "a\nb\nc" 2 10;
  co "co03" "abcdef" 5 3;
  co "co04" "a\nb\nc" 0 10;
  co "co05" "a\nb\nc" (-1) 10;
  co "co06" "abc" 5 0;
  co "co07" "abc" 5 (-2);
  co "co08" "abc" 5 1;
  co "co09" "" 0 0;
  co "co10" "" 1 0;
  co "co11" "a\n" 1 10;
  co "co12" "a\nb\ncdefgh" 2 4;
  co "co13" "\xff\xfe\xfd" 5 2;
  co "co14" "\xff\xfe" 5 10;
  co "co15" "\xe4\xb8\xad\xe6\x96\x87\xe5\xad\x97" 5 2;
  co "co16" "line1\nline2\nline3" 2 100;
  co "co17" "abc" 3 3;
  co "co18" "abcd" 3 3;
  co "co19" "a\nb" 1 1;
  co "co20" "a\nb" 1 2;
  co "co21" "a\nb" 1 3;
  co "co22" "\n\n\n" 2 10

let () =
  let fl l input =
    attempt l (fun () ->
        let r = parse_file_line_range input in
        r.base ^ "|"
        ^
        match r.line_range with
        | None -> "<none>"
        | Some (a, None) -> Printf.sprintf "%d-" a
        | Some (a, Some b) -> Printf.sprintf "%d-%d" a b)
  in
  List.iteri
    (fun i s -> fl (Printf.sprintf "fl%02d" i) s)
    [
      "a.ts"; "a.ts#5"; "a.ts#5-10"; "a.ts#5-"; "a.ts#10-5"; "#5"; "a#";
      "a#-5"; "a#05"; "a#0"; "a#0-0"; "a##5"; "a#5#6"; "a#5-6-7";
      "a# 5"; "a#5 "; "a#999999999999999999999"; "a#5-999999999999999999999";
      "a#4611686018427387903"; "a#4611686018427387904"; ""; "#";
      "a#b"; "a#5-b"; "\xff#3";
    ];
  List.iteri
    (fun i s -> p (Printf.sprintf "st%02d" i) (strip_file_line_range s))
    [ "a#5"; "a"; "#5" ];
  let sh l ?(any = false) text =
    match parse_slash_head ~any_whitespace:any text with
    | None -> p l "<none>"
    | Some (cmd, rest, split) ->
        p l (Printf.sprintf "%s|%s|%d" cmd rest split)
  in
  sh "sh01" "";
  sh "sh02" "/";
  sh "sh03" "/cmd";
  sh "sh04" "/cmd arg rest";
  sh "sh05" "/ cmd";
  sh "sh06" "/cmd\targ";
  sh "sh07" "/cmd\narg";
  sh "sh08" "/cmd\rarg";
  sh "sh09" ~any:true "/cmd\rarg";
  sh "sh10" ~any:true "/cmd\x0barg";
  sh "sh11" "/cmd\x0carg";
  sh "sh12" ~any:true "/cmd\x0carg";
  sh "sh13" "cmd";
  sh "sh14" " /cmd";
  sh "sh15" "/cmd ";
  sh "sh16" "//x y";
  sh "sh17" "/\xff arg";
  let pt l mode visible =
    let capture, status = prompt_traits ~mode ~autocomplete_visible:visible in
    p l
      ((match capture with None -> "<none>" | Some xs -> String.concat "," xs)
      ^ "|" ^ Option.value status ~default:"<none>")
  in
  pt "pt01" "normal" true;
  pt "pt02" "normal" false;
  pt "pt03" "shell" true;
  pt "pt04" "shell" false;
  pt "pt05" "" false;
  pt "pt06" "NORMAL" true
