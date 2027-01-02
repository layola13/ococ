(* Probe: pin Tool_output oracle semantics before the Rattle port.
   Real FS fixture under /tmp/xhj_rattle17_probe. Identifier names
   are normalized (tool_<26 chars> -> tool_ID) because truncate/save
   use the wall clock; direct identifier_create calls pin the
   timestamp/counter/random shape deterministically. *)

let hex s =
  let b = Buffer.create (String.length s * 2) in
  String.iter (fun c -> Buffer.add_string b (Printf.sprintf "%02x" (Char.code c))) s;
  Buffer.contents b

let p label s = Printf.printf "%s %s\n" label (hex s)
let pi label n = Printf.printf "%s %d\n" label n
let pb label b = Printf.printf "%s %b\n" label b

let norm s =
  let n = String.length s in
  let b = Buffer.create n in
  let rec go i =
    if i < n then
      if i + 31 <= n && String.sub s i 5 = "tool_" then begin
        Buffer.add_string b "tool_ID";
        go (i + 31)
      end
      else begin
        Buffer.add_char b s.[i];
        go (i + 1)
      end
  in
  go 0;
  Buffer.contents b

let show_result label (r : Tool_output.result) =
  List.iteri
    (fun i item ->
      match item with
      | Tool_output.Text t -> p (Printf.sprintf "%s.content%d.text" label i) (norm t)
      | Tool_output.File j -> p (Printf.sprintf "%s.content%d.file" label i) (Json.to_string j))
    r.content;
  p (label ^ ".metadata")
    (norm (Json.to_string (Json.Object r.metadata)))

let read_file path =
  let ic = open_in_bin path in
  let s = really_input_string ic (in_channel_length ic) in
  close_in ic;
  s

let root = "/tmp/xhj_rattle17_probe"

let rm_rf path =
  let rec go p =
    match Unix.lstat p with
    | exception Unix.Unix_error _ -> ()
    | st ->
        if st.Unix.st_kind = Unix.S_DIR then begin
          Array.iter (fun e -> go (Filename.concat p e)) (Sys.readdir p);
          Unix.rmdir p
        end
        else Sys.remove p
  in
  go path

let () =
  rm_rf root;
  Unix.mkdir root 0o755;
  pi "const.max_lines" Tool_output.max_lines;
  pi "const.max_bytes" Tool_output.max_bytes;
  pi "const.retention_days" Tool_output.retention_days;
  p "const.directory_name" Tool_output.directory_name;

  (* identifier: counter reset on timestamp change, Int64 wrap *)
  Random.init 42;
  let ts_seq =
    [ 1000; 1000; 1000; 1001; 1000; 0; 0; -1; -1; 1750000000000;
      1750000000000; max_int; max_int; min_int; min_int ]
  in
  List.iteri
    (fun i ts ->
      p (Printf.sprintf "ident.%d.ts%d" i ts)
        (Tool_output.identifier_create ~timestamp:ts ()))
    ts_seq;
  p "file_name.ts1000" (Tool_output.file_name ~timestamp:1000 ());
  Random.init 1234;
  let bytes = List.init 60 (fun _ -> Random.int 256) in
  Printf.printf "random1234 %s\n"
    (String.concat "," (List.map string_of_int bytes));

  (* count_lines / after_lines *)
  let texts =
    [ ""; "a"; "a\n"; "\n"; "\n\n"; "a\nb"; "a\nb\n"; "a\r\nb"; "a\n\nb\n\n" ]
  in
  List.iteri
    (fun i t ->
      pi (Printf.sprintf "count_lines.%d" i) (Tool_output.count_lines t);
      List.iter
        (fun c ->
          pi (Printf.sprintf "after_lines.%d.%d" i c)
            (Tool_output.after_lines t c))
        [ -1; 0; 1; 2; 3; 99 ])
    texts;

  (* byte_boundary *)
  let bb label text budgets =
    List.iter
      (fun budget ->
        pi (Printf.sprintf "bb.%s.%d" label budget)
          (Tool_output.byte_boundary text budget))
      budgets
  in
  bb "ascii" "abcdef" [ -5; 0; 1; 3; 6; 7; 100 ];
  bb "crlf" "ab\r\ncd" [ 2; 3; 4; 5 ];
  bb "cr-only" "ab\rcd" [ 3; 4 ];
  bb "combining" "e\xcc\x81x" [ 1; 2; 3; 4 ];
  bb "cjk" "\xe4\xb8\xad\xe6\x96\x87x" [ 1; 2; 3; 4; 5; 6; 7 ];
  bb "zwj" "\xf0\x9f\x91\xa8\xe2\x80\x8d\xf0\x9f\x91\xa9x"
    [ 4; 5; 7; 8; 11; 12 ];
  bb "flag" "\xf0\x9f\x87\xba\xf0\x9f\x87\xb8x" [ 4; 5; 8; 9 ];
  bb "skintone" "\xf0\x9f\x91\x8d\xf0\x9f\x8f\xbdx" [ 4; 5; 8 ];
  bb "keycap" "1\xef\xb8\x8f\xe2\x83\xa3x" [ 1; 2; 4; 5; 7 ];
  bb "invalid" "a\xffb" [ 1; 2; 3 ];
  bb "invalid2" "\xff\xfeab" [ 1; 2; 3 ];
  bb "truncated-utf8" "a\xe4\xb8" [ 1; 2; 3 ];
  bb "cont-only" "\x80\x80\x80a" [ 1; 2; 3; 4 ];
  bb "after-newline-combining" "ab\ne\xcc\x81x" [ 4; 5; 6 ];
  bb "virama" "\xe0\xa4\x95\xe0\xa5\x8d\xe0\xa4\xb7x" [ 3; 4; 6; 7; 9 ];
  bb "crlf-nonascii" "\xe4\xb8\xad\r\nx" [ 3; 4; 5; 6 ];
  p "graphemes.invalid"
    (String.concat "|" (Tui_util.graphemes "a\xffb"));
  p "graphemes.combining"
    (String.concat "|" (Tui_util.graphemes "e\xcc\x81x"));

  (* is_tool_output *)
  let names =
    [ ""; "tool_"; "tool_0123456789ab"; "tool_0123456789a";
      "tool_0123456789abc"; "tool_0123456789AB"; "tool_0123456789ag";
      "xool_0123456789ab"; "tool_0123456789ab.txt"; "tool-0123456789ab" ]
  in
  List.iteri
    (fun i n -> pb (Printf.sprintf "is_tool_output.%d" i) (Tool_output.is_tool_output n))
    names;

  (* truncate scenarios with tiny limits *)
  let wake_count = ref 0 in
  let mk ?(wake = fun () -> incr wake_count) ?max_lines ?max_bytes data =
    let t = Tool_output.create ~data ~wake () in
    Tool_output.transform t (fun limits ->
        Tool_output.configure ?max_lines ?max_bytes limits);
    t
  in
  let res content metadata : Tool_output.result = { content; metadata } in
  let txt s = Tool_output.Text s in
  let file j = Tool_output.File j in

  let t = mk ~max_lines:2 ~max_bytes:10 root in
  wake_count := 0;
  show_result "tr.under"
    (Tool_output.truncate t (res [ txt "hello" ] [ ("a", Json.Number "1") ]));
  pi "tr.under.wake" !wake_count;
  show_result "tr.exact"
    (Tool_output.truncate t (res [ txt "1234567890" ] []));
  show_result "tr.exact-lines"
    (Tool_output.truncate t (res [ txt "a\nb" ] []));
  show_result "tr.already-false"
    (Tool_output.truncate t
       (res [ txt (String.make 100 'x') ] [ ("truncated", Json.Bool false) ]));
  show_result "tr.already-str"
    (Tool_output.truncate t
       (res [ txt (String.make 100 'x') ]
          [ ("a", Json.Null); ("truncated", Json.String "yes") ]));
  show_result "tr.bytes-first"
    (Tool_output.truncate t (res [ txt "12345678901" ] []));
  pi "tr.bytes-first.wake" !wake_count;
  show_result "tr.lines-first"
    (Tool_output.truncate t (res [ txt "a\nb\nc" ] []));
  show_result "tr.join-sep"
    (Tool_output.truncate t (res [ txt "12345"; txt "67890ABCDE" ] []));
  show_result "tr.join-nl"
    (Tool_output.truncate t (res [ txt "12345\n"; txt "67890ABCDE" ] []));
  show_result "tr.join-empty-first"
    (Tool_output.truncate t (res [ txt ""; txt "12345678901" ] []));
  show_result "tr.join-empty-mid"
    (Tool_output.truncate t (res [ txt "12345"; txt ""; txt "67890ABCDE" ] []));
  show_result "tr.file-mixed"
    (Tool_output.truncate t
       (res
          [ file (Json.String "f1"); txt "12345678901";
            file (Json.String "f2"); txt "more" ]
          []));
  show_result "tr.file-only"
    (Tool_output.truncate t (res [ file (Json.String "f") ] []));
  show_result "tr.empty" (Tool_output.truncate t (res [] []));
  show_result "tr.crlf-cut"
    (Tool_output.truncate t (res [ txt "12345678\r\nXYZ" ] []));
  show_result "tr.nl-at-end"
    (Tool_output.truncate t (res [ txt "123456789\nXYZ" ] []));
  show_result "tr.cr-at-end"
    (Tool_output.truncate t (res [ txt "123456789\rXYZ" ] []));
  (* saved file content of the bytes-first case is under root/tool-output *)
  let saved =
    Sys.readdir (Filename.concat root "tool-output") |> Array.to_list
    |> List.sort compare
  in
  pi "tr.saved-count" (List.length saved);
  List.iter
    (fun name ->
      pb "tr.saved.is_tool_output" (Tool_output.is_tool_output name);
      pi "tr.saved.name-len" (String.length name))
    saved;

  (* zero / negative limits *)
  let t0 = mk ~max_lines:0 ~max_bytes:0 root in
  show_result "tr.zero-limits" (Tool_output.truncate t0 (res [ txt "abc" ] []));
  show_result "tr.zero-empty" (Tool_output.truncate t0 (res [ txt "" ] []));
  let tneg = mk ~max_lines:(-1) ~max_bytes:(-5) root in
  show_result "tr.neg-limits" (Tool_output.truncate tneg (res [ txt "abc" ] []));
  show_result "tr.neg-empty" (Tool_output.truncate tneg (res [ txt "" ] []));

  (* marker range / last_line_cut shapes *)
  let t3 = mk ~max_lines:3 ~max_bytes:100 root in
  show_result "tr.range3"
    (Tool_output.truncate t3 (res [ txt "a\nb\nc\nd\ne" ] []));
  show_result "tr.range3-crlf"
    (Tool_output.truncate t3 (res [ txt "a\r\nb\r\nc\r\nd" ] []));
  let tb = mk ~max_lines:100 ~max_bytes:5 root in
  show_result "tr.cut-midline"
    (Tool_output.truncate tb (res [ txt "abcdefghij\nklm" ] []));
  show_result "tr.cut-at-nl"
    (Tool_output.truncate tb (res [ txt "abcde\nfghij" ] []));
  show_result "tr.cut-before-nl"
    (Tool_output.truncate tb (res [ txt "abcd\nfghij" ] []));
  show_result "tr.cut-crlf"
    (Tool_output.truncate tb (res [ txt "abc\r\nfghij" ] []));
  show_result "tr.cut-cr"
    (Tool_output.truncate tb (res [ txt "abcd\rfghij" ] []));
  show_result "tr.bounded-exact-fill"
    (Tool_output.truncate tb (res [ txt "abcde"; txt "fghij" ] []));
  show_result "tr.bounded-sep-eats"
    (Tool_output.truncate tb (res [ txt "abcd"; txt "efghij" ] []));
  show_result "tr.bounded-file-after"
    (Tool_output.truncate tb
       (res [ txt "abcdefghij"; file (Json.String "late") ] []));
  show_result "tr.bounded-empty-after-cut"
    (Tool_output.truncate tb (res [ txt "abcdefghij"; txt ""; txt "x" ] []));

  (* failure mapping via wake raising *)
  let fail_case label wake =
    let tf = mk ~wake ~max_lines:1 ~max_bytes:3 root in
    show_result label (Tool_output.truncate tf (res [ txt "abcdef" ] []))
  in
  fail_case "tr.fail-failure" (fun () -> failwith "boom");
  fail_case "tr.fail-sys" (fun () -> raise (Sys_error "first line\nsecond"));
  fail_case "tr.fail-sys-nonl" (fun () -> raise (Sys_error "only"));
  fail_case "tr.fail-unix" (fun () ->
      raise (Unix.Unix_error (Unix.EACCES, "mkdir", "/x")));
  fail_case "tr.fail-other" (fun () -> raise Not_found);
  (* directory under a regular file: ensure_dir mkdir ENOTDIR *)
  let blocker = Filename.concat root "blocker" in
  let oc = open_out_bin blocker in
  output_string oc "x";
  close_out oc;
  let tblocked = mk ~max_lines:1 ~max_bytes:3 blocker in
  show_result "tr.fail-enotdir"
    (Tool_output.truncate tblocked (res [ txt "abcdef" ] []));

  (* transform / reload / configure *)
  let tt = Tool_output.create ~data:root () in
  pi "cfg.default-lines" tt.limits.max_lines;
  pi "cfg.default-bytes" tt.limits.max_bytes;
  p "cfg.directory" (norm tt.directory);
  Tool_output.transform tt (fun l -> Tool_output.configure ~max_lines:5 l);
  pi "cfg.after1.lines" tt.limits.max_lines;
  pi "cfg.after1.bytes" tt.limits.max_bytes;
  Tool_output.transform tt (fun l ->
      l.max_lines <- l.max_lines + 1;
      Tool_output.configure ~max_bytes:7 l);
  pi "cfg.after2.lines" tt.limits.max_lines;
  pi "cfg.after2.bytes" tt.limits.max_bytes;
  tt.limits.max_lines <- 999;
  Tool_output.reload tt;
  pi "cfg.reloaded.lines" tt.limits.max_lines;
  pi "cfg.reloaded.bytes" tt.limits.max_bytes;
  Tool_output.configure tt.limits;
  pi "cfg.configure-none.lines" tt.limits.max_lines;

  (* save *)
  wake_count := 0;
  let ts = mk root in
  List.iteri
    (fun i ext ->
      let path = Tool_output.save ts "bin\x00\xffdata" ext in
      p (Printf.sprintf "save.%d.path" i) (norm path);
      p (Printf.sprintf "save.%d.content" i) (read_file path))
    [ ".txt"; ""; "txt"; ".tar.gz" ];
  pi "save.wake" !wake_count;
  (match Tool_output.save tblocked "x" ".bin" with
   | path -> p "save.blocked.ok" (norm path)
   | exception Unix.Unix_error (code, fn, arg) ->
       Printf.printf "save.blocked.unix %s %s %s\n"
         (Unix.error_message code) fn (norm arg)
   | exception Sys_error msg -> p "save.blocked.sys" (norm msg));

  (* ensure_dir / write_file direct *)
  let deep = Filename.concat root "a/b/c" in
  Tool_output.ensure_dir deep;
  pb "ensure.deep.exists" (Sys.file_exists deep);
  Tool_output.ensure_dir deep;
  Tool_output.ensure_dir "";
  Tool_output.ensure_dir ".";
  Tool_output.ensure_dir blocker;
  pb "ensure.blocker.is-file" (not (Sys.is_directory blocker));
  Tool_output.ensure_dir (deep ^ "/");
  (match Tool_output.ensure_dir (Filename.concat blocker "sub") with
   | () -> print_endline "ensure.under-file ok"
   | exception Unix.Unix_error (code, fn, arg) ->
       Printf.printf "ensure.under-file.unix %s %s %s\n"
         (Unix.error_message code) fn (norm arg));
  let wf = Filename.concat root "wf.bin" in
  Tool_output.write_file wf "hello\x00";
  p "write_file.content" (read_file wf);
  (match Tool_output.write_file deep "x" with
   | () -> print_endline "write_file.dir ok"
   | exception Sys_error msg -> p "write_file.dir.sys" (norm msg));
  (match Tool_output.write_file (Filename.concat root "no/such/f") "x" with
   | () -> print_endline "write_file.missing ok"
   | exception Sys_error msg -> p "write_file.missing.sys" (norm msg));

  (* cleanup: 7-day boundary, retained shapes *)
  let cdata = Filename.concat root "cleanup-data" in
  Unix.mkdir cdata 0o755;
  let cdir = Filename.concat cdata "tool-output" in
  Unix.mkdir cdir 0o755;
  let now = 1_800_000_000.0 in
  let day = 86400.0 in
  let mkfile name age_days =
    let path = Filename.concat cdir name in
    let oc = open_out_bin path in
    output_string oc "x";
    close_out oc;
    let mtime = now -. (age_days *. day) in
    Unix.utimes path mtime mtime
  in
  mkfile "tool_0123456789ab_old" 8.0;
  mkfile "tool_0123456789ac_exact" 7.0;
  mkfile "tool_0123456789ad_plus1s" (7.0 +. (1.0 /. day));
  mkfile "tool_0123456789ae_minus1s" (7.0 -. (1.0 /. day));
  mkfile "tool_0123456789af_fresh" 0.0;
  mkfile "notes.txt" 30.0;
  mkfile "tool_0123456789AB_upper" 30.0;
  mkfile "tool_short" 30.0;
  Unix.mkdir (Filename.concat cdir "tool_0123456789a0_dir") 0o755;
  let dpath = Filename.concat cdir "tool_0123456789a0_dir" in
  Unix.utimes dpath (now -. (30.0 *. day)) (now -. (30.0 *. day));
  Unix.symlink "tool_0123456789af_fresh"
    (Filename.concat cdir "tool_0123456789a1_linkfresh");
  Unix.symlink "missing-target"
    (Filename.concat cdir "tool_0123456789a2_linkmissing");
  let tc = Tool_output.create ~data:cdata () in
  pi "cleanup.remaining" (Tool_output.cleanup ~now tc);
  let remaining =
    Sys.readdir cdir |> Array.to_list |> List.sort compare
  in
  List.iter (fun n -> p "cleanup.entry" n) remaining;
  pi "cleanup.again" (Tool_output.cleanup ~now tc);
  let tmissing = Tool_output.create ~data:(Filename.concat root "nope") () in
  pi "cleanup.missing-dir" (Tool_output.cleanup ~now tmissing);
  let tfile = Tool_output.create ~data:blocker () in
  pi "cleanup.under-file" (Tool_output.cleanup ~now tfile);
  print_endline "probe done"
