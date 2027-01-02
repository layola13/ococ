  (* tool_output: scenario fragment, assumes hex/p/po/pj.
     Output lines prefixed tool_. Real FS fixture under
     /tmp/xhj_rattle17_tool (Rattle side mirrors it with a
     fake FS). truncate/save names use the wall clock, so
     tool_<26 chars> is normalized to tool_ID and the name
     shape is printed separately; direct identifier_create
     calls are deterministic via Random.init 42 (the Rattle
     side is fed the same Random.int 256 byte sequence).
     Must run before any other Tool_output identifier use:
     the oracle counter/last_timestamp are process globals. *)
  let tool_norm s =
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
  in
  let tool_show label (r : Tool_output.result) =
    List.iteri
      (fun i item ->
        match item with
        | Tool_output.Text t ->
            p (Printf.sprintf "%s_content%d_text" label i) (tool_norm t)
        | Tool_output.File j ->
            p (Printf.sprintf "%s_content%d_file" label i) (Json.to_string j))
      r.content;
    p (label ^ "_metadata")
      (tool_norm (Json.to_string (Json.Object r.metadata)))
  in
  let tool_read path =
    let ic = open_in_bin path in
    let s = really_input_string ic (in_channel_length ic) in
    close_in ic;
    s
  in
  let tool_root = "/tmp/xhj_rattle17_tool" in
  let tool_rm_rf path =
    let rec go pth =
      match Unix.lstat pth with
      | exception Unix.Unix_error _ -> ()
      | st ->
          if st.Unix.st_kind = Unix.S_DIR then begin
            Array.iter (fun e -> go (Filename.concat pth e)) (Sys.readdir pth);
            Unix.rmdir pth
          end
          else Sys.remove pth
    in
    go path
  in
  tool_rm_rf tool_root;
  Unix.mkdir tool_root 0o755;
  Printf.printf "tool_consts %d %d %d %s\n" Tool_output.max_lines
    Tool_output.max_bytes Tool_output.retention_days
    (hex Tool_output.directory_name);
  Random.init 42;
  List.iteri
    (fun i ts ->
      p (Printf.sprintf "tool_ident_%d" i)
        (Tool_output.identifier_create ~timestamp:ts ()))
    [ 1000; 1000; 1000; 1001; 1000; 0; 0; -1; -1; 1750000000000;
      1750000000000; max_int; max_int; min_int; min_int ];
  p "tool_file_name" (Tool_output.file_name ~timestamp:1000 ());
  let tool_texts =
    [ ""; "a"; "a\n"; "\n"; "\n\n"; "a\nb"; "a\nb\n"; "a\r\nb"; "a\n\nb\n\n" ]
  in
  List.iteri
    (fun i t ->
      Printf.printf "tool_count_%d %d\n" i (Tool_output.count_lines t);
      List.iter
        (fun c ->
          Printf.printf "tool_after_%d_%d %d\n" i c
            (Tool_output.after_lines t c))
        [ -1; 0; 1; 2; 3; 99 ])
    tool_texts;
  let tool_bb label text budgets =
    List.iter
      (fun budget ->
        Printf.printf "tool_bb_%s_%d %d\n" label budget
          (Tool_output.byte_boundary text budget))
      budgets
  in
  tool_bb "ascii" "abcdef" [ -5; 0; 1; 3; 6; 7; 100 ];
  tool_bb "crlf" "ab\r\ncd" [ 2; 3; 4; 5 ];
  tool_bb "cr" "ab\rcd" [ 3; 4 ];
  tool_bb "combining" "e\xcc\x81x" [ 1; 2; 3; 4 ];
  tool_bb "cjk" "\xe4\xb8\xad\xe6\x96\x87x" [ 1; 2; 3; 4; 5; 6; 7 ];
  tool_bb "zwj" "\xf0\x9f\x91\xa8\xe2\x80\x8d\xf0\x9f\x91\xa9x"
    [ 4; 5; 7; 8; 11; 12 ];
  tool_bb "flag" "\xf0\x9f\x87\xba\xf0\x9f\x87\xb8x" [ 4; 5; 8; 9 ];
  tool_bb "flag3" "\xf0\x9f\x87\xba\xf0\x9f\x87\xb8\xf0\x9f\x87\xa8x" [ 8; 12 ];
  tool_bb "skintone" "\xf0\x9f\x91\x8d\xf0\x9f\x8f\xbdx" [ 4; 5; 8 ];
  tool_bb "keycap" "1\xef\xb8\x8f\xe2\x83\xa3x" [ 1; 2; 4; 5; 7 ];
  tool_bb "invalid" "a\xffb" [ 1; 2; 3 ];
  tool_bb "invalid2" "\xff\xfeab" [ 1; 2; 3 ];
  tool_bb "truncutf8" "a\xe4\xb8" [ 1; 2; 3 ];
  tool_bb "contonly" "\x80\x80\x80a" [ 1; 2; 3; 4 ];
  tool_bb "nlcombining" "ab\ne\xcc\x81x" [ 4; 5; 6 ];
  tool_bb "virama" "\xe0\xa4\x95\xe0\xa5\x8d\xe0\xa4\xb7x" [ 3; 4; 6; 7; 9 ];
  tool_bb "spacing" "\xe0\xa4\x95\xe0\xa4\xbex" [ 3; 6; 7 ];
  tool_bb "jamo" "\xe1\x84\x80\xe1\x85\xa1x" [ 3; 6; 7 ];
  tool_bb "prepend" "\xd8\x80ax" [ 2; 3; 4 ];
  tool_bb "control" "\xe4\xb8\xad\x01x" [ 3; 4; 5 ];
  tool_bb "crlfnonascii" "\xe4\xb8\xad\r\nx" [ 3; 4; 5; 6 ];
  List.iteri
    (fun i n ->
      Printf.printf "tool_is_tool_output_%d %b\n" i
        (Tool_output.is_tool_output n))
    [ ""; "tool_"; "tool_0123456789ab"; "tool_0123456789a";
      "tool_0123456789abc"; "tool_0123456789AB"; "tool_0123456789ag";
      "xool_0123456789ab"; "tool_0123456789ab.txt"; "tool-0123456789ab" ];
  let tool_wake_count = ref 0 in
  let tool_wake_mode = ref 0 in
  let tool_wake () =
    incr tool_wake_count;
    match !tool_wake_mode with
    | 1 -> failwith "boom"
    | 2 -> raise (Sys_error "first line\nsecond")
    | 3 -> raise (Unix.Unix_error (Unix.EACCES, "mkdir", "/x"))
    | 4 -> raise Not_found
    | _ -> ()
  in
  let tool_mk ?max_lines ?max_bytes data =
    let t = Tool_output.create ~data ~wake:tool_wake () in
    Tool_output.transform t (fun limits ->
        Tool_output.configure ?max_lines ?max_bytes limits);
    t
  in
  let tool_res content metadata : Tool_output.result = { content; metadata } in
  let tool_txt s = Tool_output.Text s in
  let tool_file j = Tool_output.File j in
  let tool_t = tool_mk ~max_lines:2 ~max_bytes:10 tool_root in
  tool_wake_count := 0;
  tool_show "tool_tr_under"
    (Tool_output.truncate tool_t
       (tool_res [ tool_txt "hello" ] [ ("a", Json.Number "1") ]));
  Printf.printf "tool_wake_under %d\n" !tool_wake_count;
  tool_show "tool_tr_exact"
    (Tool_output.truncate tool_t (tool_res [ tool_txt "1234567890" ] []));
  tool_show "tool_tr_exact_lines"
    (Tool_output.truncate tool_t (tool_res [ tool_txt "a\nb" ] []));
  tool_show "tool_tr_already_false"
    (Tool_output.truncate tool_t
       (tool_res [ tool_txt (String.make 100 'x') ]
          [ ("truncated", Json.Bool false) ]));
  tool_show "tool_tr_already_str"
    (Tool_output.truncate tool_t
       (tool_res [ tool_txt (String.make 100 'x') ]
          [ ("a", Json.Null); ("truncated", Json.String "yes") ]));
  let tool_bytes_first =
    Tool_output.truncate tool_t (tool_res [ tool_txt "12345678901" ] [])
  in
  tool_show "tool_tr_bytes_first" tool_bytes_first;
  (match List.assoc_opt "outputPath" tool_bytes_first.metadata with
   | Some (Json.String path) ->
       p "tool_tr_bytes_first_saved" (tool_read path);
       Printf.printf "tool_tr_bytes_first_shape %d %b\n"
         (String.length (Filename.basename path))
         (Tool_output.is_tool_output (Filename.basename path))
   | _ -> print_endline "tool_tr_bytes_first_saved none");
  Printf.printf "tool_wake_bytes_first %d\n" !tool_wake_count;
  tool_show "tool_tr_lines_first"
    (Tool_output.truncate tool_t (tool_res [ tool_txt "a\nb\nc" ] []));
  tool_show "tool_tr_join_sep"
    (Tool_output.truncate tool_t
       (tool_res [ tool_txt "12345"; tool_txt "67890ABCDE" ] []));
  tool_show "tool_tr_join_nl"
    (Tool_output.truncate tool_t
       (tool_res [ tool_txt "12345\n"; tool_txt "67890ABCDE" ] []));
  tool_show "tool_tr_join_empty_first"
    (Tool_output.truncate tool_t
       (tool_res [ tool_txt ""; tool_txt "12345678901" ] []));
  tool_show "tool_tr_join_empty_mid"
    (Tool_output.truncate tool_t
       (tool_res [ tool_txt "12345"; tool_txt ""; tool_txt "67890ABCDE" ] []));
  tool_show "tool_tr_file_mixed"
    (Tool_output.truncate tool_t
       (tool_res
          [ tool_file (Json.String "f1"); tool_txt "12345678901";
            tool_file (Json.String "f2"); tool_txt "more" ]
          []));
  tool_show "tool_tr_file_only"
    (Tool_output.truncate tool_t (tool_res [ tool_file (Json.String "f") ] []));
  tool_show "tool_tr_empty" (Tool_output.truncate tool_t (tool_res [] []));
  tool_show "tool_tr_crlf_cut"
    (Tool_output.truncate tool_t (tool_res [ tool_txt "12345678\r\nXYZ" ] []));
  tool_show "tool_tr_nl_at_end"
    (Tool_output.truncate tool_t (tool_res [ tool_txt "123456789\nXYZ" ] []));
  tool_show "tool_tr_cr_at_end"
    (Tool_output.truncate tool_t (tool_res [ tool_txt "123456789\rXYZ" ] []));
  tool_show "tool_tr_meta_order"
    (Tool_output.truncate tool_t
       (tool_res [ tool_txt "12345678901" ]
          [ ("z", Json.Number "1"); ("a", Json.String "s") ]));
  let tool_saved =
    Sys.readdir (Filename.concat tool_root "tool-output") |> Array.to_list
    |> List.sort compare
  in
  Printf.printf "tool_saved_count %d\n" (List.length tool_saved);
  List.iter
    (fun name ->
      p "tool_saved_entry" (tool_norm name);
      Printf.printf "tool_saved_shape %d %b\n" (String.length name)
        (Tool_output.is_tool_output name))
    tool_saved;
  let tool_t0 = tool_mk ~max_lines:0 ~max_bytes:0 tool_root in
  tool_show "tool_tr_zero_limits"
    (Tool_output.truncate tool_t0 (tool_res [ tool_txt "abc" ] []));
  tool_show "tool_tr_zero_empty"
    (Tool_output.truncate tool_t0 (tool_res [ tool_txt "" ] []));
  let tool_tneg = tool_mk ~max_lines:(-1) ~max_bytes:(-5) tool_root in
  tool_show "tool_tr_neg_limits"
    (Tool_output.truncate tool_tneg (tool_res [ tool_txt "abc" ] []));
  tool_show "tool_tr_neg_empty"
    (Tool_output.truncate tool_tneg (tool_res [ tool_txt "" ] []));
  let tool_t3 = tool_mk ~max_lines:3 ~max_bytes:100 tool_root in
  tool_show "tool_tr_range3"
    (Tool_output.truncate tool_t3 (tool_res [ tool_txt "a\nb\nc\nd\ne" ] []));
  tool_show "tool_tr_range3_crlf"
    (Tool_output.truncate tool_t3
       (tool_res [ tool_txt "a\r\nb\r\nc\r\nd" ] []));
  let tool_tb = tool_mk ~max_lines:100 ~max_bytes:5 tool_root in
  tool_show "tool_tr_cut_midline"
    (Tool_output.truncate tool_tb (tool_res [ tool_txt "abcdefghij\nklm" ] []));
  tool_show "tool_tr_cut_at_nl"
    (Tool_output.truncate tool_tb (tool_res [ tool_txt "abcde\nfghij" ] []));
  tool_show "tool_tr_cut_before_nl"
    (Tool_output.truncate tool_tb (tool_res [ tool_txt "abcd\nfghij" ] []));
  tool_show "tool_tr_cut_crlf"
    (Tool_output.truncate tool_tb (tool_res [ tool_txt "abc\r\nfghij" ] []));
  tool_show "tool_tr_cut_cr"
    (Tool_output.truncate tool_tb (tool_res [ tool_txt "abcd\rfghij" ] []));
  tool_show "tool_tr_bounded_exact_fill"
    (Tool_output.truncate tool_tb
       (tool_res [ tool_txt "abcde"; tool_txt "fghij" ] []));
  tool_show "tool_tr_bounded_sep_eats"
    (Tool_output.truncate tool_tb
       (tool_res [ tool_txt "abcd"; tool_txt "efghij" ] []));
  tool_show "tool_tr_bounded_file_after"
    (Tool_output.truncate tool_tb
       (tool_res [ tool_txt "abcdefghij"; tool_file (Json.String "late") ] []));
  tool_show "tool_tr_bounded_empty_after_cut"
    (Tool_output.truncate tool_tb
       (tool_res [ tool_txt "abcdefghij"; tool_txt ""; tool_txt "x" ] []));
  let tool_tu = tool_mk ~max_lines:100 ~max_bytes:2 tool_root in
  tool_show "tool_tr_combining_cut"
    (Tool_output.truncate tool_tu (tool_res [ tool_txt "e\xcc\x81xyz" ] []));
  let tool_tu8 = tool_mk ~max_lines:100 ~max_bytes:8 tool_root in
  tool_show "tool_tr_zwj_cut"
    (Tool_output.truncate tool_tu8
       (tool_res [ tool_txt "\xf0\x9f\x91\xa8\xe2\x80\x8d\xf0\x9f\x91\xa9xyz" ] []));
  let tool_tcjk = tool_mk ~max_lines:1 ~max_bytes:100 tool_root in
  tool_show "tool_tr_cjk_lines"
    (Tool_output.truncate tool_tcjk
       (tool_res [ tool_txt "\xe4\xb8\xad\n\xe6\x96\x87\nx" ] []));
  let tool_fail_case label mode =
    tool_wake_mode := mode;
    let tf = tool_mk ~max_lines:1 ~max_bytes:3 tool_root in
    tool_show label (Tool_output.truncate tf (tool_res [ tool_txt "abcdef" ] []));
    tool_wake_mode := 0
  in
  tool_fail_case "tool_tr_fail_failure" 1;
  tool_fail_case "tool_tr_fail_sys" 2;
  tool_fail_case "tool_tr_fail_unix" 3;
  tool_fail_case "tool_tr_fail_other" 4;
  let tool_blocker = Filename.concat tool_root "blocker" in
  let tool_oc = open_out_bin tool_blocker in
  output_string tool_oc "x";
  close_out tool_oc;
  let tool_tblocked = tool_mk ~max_lines:1 ~max_bytes:3 tool_blocker in
  tool_show "tool_tr_fail_enotdir"
    (Tool_output.truncate tool_tblocked (tool_res [ tool_txt "abcdef" ] []));
  let tool_tt = Tool_output.create ~data:tool_root () in
  Printf.printf "tool_cfg_default %d %d %s\n" tool_tt.limits.max_lines
    tool_tt.limits.max_bytes (hex (tool_norm tool_tt.directory));
  Tool_output.transform tool_tt (fun l ->
      Tool_output.configure ~max_lines:5 l);
  Printf.printf "tool_cfg_after1 %d %d\n" tool_tt.limits.max_lines
    tool_tt.limits.max_bytes;
  Tool_output.transform tool_tt (fun l ->
      l.max_lines <- l.max_lines + 1;
      Tool_output.configure ~max_bytes:7 l);
  Printf.printf "tool_cfg_after2 %d %d\n" tool_tt.limits.max_lines
    tool_tt.limits.max_bytes;
  tool_tt.limits.max_lines <- 999;
  Tool_output.reload tool_tt;
  Printf.printf "tool_cfg_reloaded %d %d\n" tool_tt.limits.max_lines
    tool_tt.limits.max_bytes;
  Tool_output.configure tool_tt.limits;
  Printf.printf "tool_cfg_configure_none %d %d\n" tool_tt.limits.max_lines
    tool_tt.limits.max_bytes;
  tool_wake_count := 0;
  let tool_ts = tool_mk tool_root in
  List.iteri
    (fun i ext ->
      let path = Tool_output.save tool_ts "bin\x00\xffdata" ext in
      p (Printf.sprintf "tool_save_%d_path" i) (tool_norm path);
      p (Printf.sprintf "tool_save_%d_content" i) (tool_read path))
    [ ".txt"; ""; "txt"; ".tar.gz" ];
  Printf.printf "tool_save_wake %d\n" !tool_wake_count;
  (match Tool_output.save tool_tblocked "x" ".bin" with
   | path -> p "tool_save_blocked_ok" (tool_norm path)
   | exception Unix.Unix_error (code, _, _) ->
       Printf.printf "tool_save_blocked unix %s\n"
         (hex (Unix.error_message code))
   | exception Sys_error msg ->
       Printf.printf "tool_save_blocked sys %s\n" (hex (tool_norm msg)));
  let tool_deep = Filename.concat tool_root "a/b/c" in
  Tool_output.ensure_dir tool_deep;
  Printf.printf "tool_ensure_deep %b\n" (Sys.file_exists tool_deep);
  Tool_output.ensure_dir tool_deep;
  Tool_output.ensure_dir "";
  Tool_output.ensure_dir ".";
  Tool_output.ensure_dir tool_blocker;
  Printf.printf "tool_ensure_blocker_is_file %b\n"
    (not (Sys.is_directory tool_blocker));
  Tool_output.ensure_dir (tool_deep ^ "/");
  (match Tool_output.ensure_dir (Filename.concat tool_blocker "sub") with
   | () -> print_endline "tool_ensure_under_file ok"
   | exception Unix.Unix_error (code, _, _) ->
       Printf.printf "tool_ensure_under_file unix %s\n"
         (hex (Unix.error_message code)));
  let tool_wf = Filename.concat tool_root "wf.bin" in
  Tool_output.write_file tool_wf "hello\x00";
  p "tool_write_content" (tool_read tool_wf);
  (match Tool_output.write_file tool_deep "x" with
   | () -> print_endline "tool_write_dir ok"
   | exception Sys_error msg ->
       Printf.printf "tool_write_dir sys %s\n" (hex (tool_norm msg)));
  (match Tool_output.write_file (Filename.concat tool_root "no/such/f") "x" with
   | () -> print_endline "tool_write_missing ok"
   | exception Sys_error msg ->
       Printf.printf "tool_write_missing sys %s\n" (hex (tool_norm msg)));
  (match Sys.readdir (Filename.concat tool_root "missing-dir") with
   | _ -> print_endline "tool_fs_readdir_missing ok"
   | exception Sys_error msg ->
       Printf.printf "tool_fs_readdir_missing sys %s\n" (hex (tool_norm msg)));
  (match Sys.readdir tool_blocker with
   | _ -> print_endline "tool_fs_readdir_file ok"
   | exception Sys_error msg ->
       Printf.printf "tool_fs_readdir_file sys %s\n" (hex (tool_norm msg)));
  (match Unix.stat (Filename.concat tool_root "missing-dir") with
   | _ -> print_endline "tool_fs_stat_missing ok"
   | exception Unix.Unix_error (code, _, _) ->
       Printf.printf "tool_fs_stat_missing unix %s\n"
         (hex (Unix.error_message code)));
  (match Sys.remove tool_deep with
   | () -> print_endline "tool_fs_remove_dir ok"
   | exception Sys_error msg ->
       Printf.printf "tool_fs_remove_dir sys %s\n" (hex (tool_norm msg)));
  (match Sys.remove (Filename.concat tool_root "missing-dir") with
   | () -> print_endline "tool_fs_remove_missing ok"
   | exception Sys_error msg ->
       Printf.printf "tool_fs_remove_missing sys %s\n" (hex (tool_norm msg)));
  (match Unix.mkdir tool_root 0o755 with
   | () -> print_endline "tool_fs_mkdir_exist ok"
   | exception Unix.Unix_error (code, _, _) ->
       Printf.printf "tool_fs_mkdir_exist unix %s %b\n"
         (hex (Unix.error_message code)) (code = Unix.EEXIST));
  (match Unix.mkdir (Filename.concat tool_root "missing-dir/sub") 0o755 with
   | () -> print_endline "tool_fs_mkdir_missing_parent ok"
   | exception Unix.Unix_error (code, _, _) ->
       Printf.printf "tool_fs_mkdir_missing_parent unix %s %b\n"
         (hex (Unix.error_message code)) (code = Unix.EEXIST));
  let tool_cdata = Filename.concat tool_root "cleanup-data" in
  Unix.mkdir tool_cdata 0o755;
  let tool_cdir = Filename.concat tool_cdata "tool-output" in
  Unix.mkdir tool_cdir 0o755;
  let tool_now = 1_800_000_000.0 in
  let tool_day = 86400.0 in
  let tool_mkfile name age_days =
    let path = Filename.concat tool_cdir name in
    let oc = open_out_bin path in
    output_string oc "x";
    close_out oc;
    let mtime = tool_now -. (age_days *. tool_day) in
    Unix.utimes path mtime mtime
  in
  tool_mkfile "tool_0123456789ab_old" 8.0;
  tool_mkfile "tool_0123456789ac_exact" 7.0;
  tool_mkfile "tool_0123456789ad_plus1s" (7.0 +. (1.0 /. tool_day));
  tool_mkfile "tool_0123456789ae_minus1s" (7.0 -. (1.0 /. tool_day));
  tool_mkfile "tool_0123456789af_fresh" 0.0;
  tool_mkfile "notes.txt" 30.0;
  tool_mkfile "tool_0123456789AB_upper" 30.0;
  tool_mkfile "tool_short" 30.0;
  Unix.mkdir (Filename.concat tool_cdir "tool_0123456789a0_dir") 0o755;
  let tool_dpath = Filename.concat tool_cdir "tool_0123456789a0_dir" in
  Unix.utimes tool_dpath (tool_now -. (30.0 *. tool_day))
    (tool_now -. (30.0 *. tool_day));
  Unix.symlink "tool_0123456789af_fresh"
    (Filename.concat tool_cdir "tool_0123456789a1_linkfresh");
  Unix.symlink "missing-target"
    (Filename.concat tool_cdir "tool_0123456789a2_linkmissing");
  let tool_tc = Tool_output.create ~data:tool_cdata () in
  Printf.printf "tool_cleanup_remaining %d\n"
    (Tool_output.cleanup ~now:tool_now tool_tc);
  List.iter
    (fun n -> p "tool_cleanup_entry" n)
    (Sys.readdir tool_cdir |> Array.to_list |> List.sort compare);
  Printf.printf "tool_cleanup_again %d\n"
    (Tool_output.cleanup ~now:tool_now tool_tc);
  let tool_tmissing =
    Tool_output.create ~data:(Filename.concat tool_root "nope") ()
  in
  Printf.printf "tool_cleanup_missing %d\n"
    (Tool_output.cleanup ~now:tool_now tool_tmissing);
  let tool_tfile = Tool_output.create ~data:tool_blocker () in
  Printf.printf "tool_cleanup_under_file %d\n"
    (Tool_output.cleanup ~now:tool_now tool_tfile);
