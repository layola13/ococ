(* Differential oracle for the codex_clean crate. Runs the
   original lib/codex_clean.ml (extracted verbatim from git
   e5af7620 by the runner, with the real lib/global_paths.ml)
   over the fixture tree the runner built under $FIXDIR.
   Output normalization, mirrored in the SLA harness: the
   FIXDIR prefix prints as FIX and backup stamp digits
   (.bak-YYYYMMDD-HHMMSS) print as .bak-STAMP, keeping any
   -N collision suffix. The runner sets TZ=Asia/Shanghai so
   Unix.localtime is the fixed +08:00 arm; the UTC arm uses
   Unix.gmtime. *)

let fix = Sys.getenv "FIXDIR"

let replace_all s from into_ =
  let lf = String.length from in
  if lf = 0 then s
  else begin
    let buf = Buffer.create (String.length s) in
    let i = ref 0 in
    while !i < String.length s do
      if !i + lf <= String.length s
         && String.sub s !i lf = from then begin
        Buffer.add_string buf into_;
        i := !i + lf
      end else begin
        Buffer.add_char buf s.[!i];
        incr i
      end
    done;
    Buffer.contents buf
  end

let is_digit c = c >= '0' && c <= '9'

(* .bak-<8 digits>-<6 digits> -> .bak-STAMP *)
let norm_stamp s =
  let buf = Buffer.create (String.length s) in
  let i = ref 0 in
  let n = String.length s in
  while !i < n do
    if !i + 20 <= n && String.sub s !i 5 = ".bak-"
       && is_digit s.[!i + 5] && is_digit s.[!i + 12]
       && s.[!i + 13] = '-' && is_digit s.[!i + 14]
       && is_digit s.[!i + 19] then begin
      Buffer.add_string buf ".bak-STAMP";
      i := !i + 20
    end else begin
      Buffer.add_char buf s.[!i];
      incr i
    end
  done;
  Buffer.contents buf

let norm s = norm_stamp (replace_all s fix "FIX")

let line label value = Printf.printf "%s=%s\n" label (norm value)
let opts l = String.concat "," l
let at rel = fix ^ "/" ^ rel

let write_file path content =
  let oc = open_out_bin path in
  output_string oc content;
  close_out oc

let () =
  (* PRE rows (ae11_s14pre oracle row set, verbatim cases) *)
  line "codex_clean.targets"
    (opts (Codex_clean.targets ~config:"/cfg" ~cwd:"/work"));
  line "codex_clean.backup_path"
    (Codex_clean.backup_path "/cfg/codex-skin.json" "20261221-120000");
  line "codex_clean.run_empty"
    (opts (Codex_clean.run ~config:"/nonexistent-s14pre"
             ~cwd:"/nonexistent-s14pre" ()));

  (* targets variants *)
  let t label config cwd =
    line label (opts (Codex_clean.targets ~config ~cwd))
  in
  t "t_slash" "/cfg/" "/work/";
  t "t_empty" "" "";
  t "t_root" "/" "/";
  t "t_rel" "cfg" "work";
  t "t_dot" "." "..";
  t "t_dslash" "a//b" "c//";

  (* backup_path on the runner-built s_bp tree *)
  let bp label rel stamp =
    line label (Codex_clean.backup_path (at rel) stamp)
  in
  bp "bp_free" "s_bp/free.json" "20261221-120000";
  bp "bp_one" "s_bp/one.json" "20261221-120000";
  bp "bp_two" "s_bp/two.json" "20261221-120000";
  bp "bp_gap" "s_bp/gap.json" "20261221-120000";
  bp "bp_stampchars" "s_bp/free.json" "x y";
  (* injected-set mirror on the SLA side prints the same row *)
  bp "bp_in_two" "s_bp/two.json" "20261221-120000";

  (* timestamp formatting half: the original Printf expression
     over raw tm fields (timestamp itself reads the clock) *)
  let tm label y mo d h mi s =
    line label
      (Printf.sprintf "%04d%02d%02d-%02d%02d%02d" (y + 1900)
         (mo + 1) d h mi s)
  in
  tm "tm1" 126 11 21 12 0 0;
  tm "tm2" (-901) 0 1 0 0 0;
  tm "tm3" 70 0 1 0 0 60;
  tm "tm4" 200 12 31 23 59 59;
  tm "tm5" (-1900) 0 1 0 0 0;
  tm "tm6" 126 0 1 0 0 (-1);

  (* timestamp_at: gmtime arm (offset 0) and localtime arm
     (TZ=Asia/Shanghai, fixed +08:00 for these epochs) *)
  let fmt_tm (t : Unix.tm) =
    Printf.sprintf "%04d%02d%02d-%02d%02d%02d"
      (t.Unix.tm_year + 1900) (t.Unix.tm_mon + 1) t.Unix.tm_mday
      t.Unix.tm_hour t.Unix.tm_min t.Unix.tm_sec
  in
  let utc label epoch =
    line label (fmt_tm (Unix.gmtime (float_of_int epoch)))
  in
  let cst label epoch =
    line label (fmt_tm (Unix.localtime (float_of_int epoch)))
  in
  utc "ts_utc0" 0;
  utc "ts_utc_neg1" (-1);
  utc "ts_utc_2000leap" 951782400;
  utc "ts_utc_2024leap" 1709164800;
  utc "ts_utc_1900mar" (-2203891200);
  utc "ts_utc_2100" 4102444800;
  cst "ts_cst0" 0;
  cst "ts_cst_neg1" (-1);
  cst "ts_cst_2024leap" 1709164800;
  cst "ts_cst_2026" 1767225600;

  (* Unix.error_message for the rename errno table *)
  line "em_all"
    (String.concat ";"
       (List.map Unix.error_message
          [ Unix.EPERM; Unix.ENOENT; Unix.EIO; Unix.EACCES;
            Unix.EEXIST; Unix.EXDEV; Unix.ENOTDIR; Unix.EISDIR;
            Unix.EINVAL; Unix.EMFILE; Unix.ENOSPC; Unix.EROFS;
            Unix.ENAMETOOLONG; Unix.ENOTEMPTY; Unix.ELOOP ]));

  (* run on real fixture trees *)
  let run label config cwd =
    line label (opts (Codex_clean.run ~config ~cwd ()))
  in
  run "run_empty_tree" (at "s_empty/config") (at "s_empty/cwd");
  run "run_one" (at "s_one/config") (at "s_one/cwd");
  run "run_one_again" (at "s_one/config") (at "s_one/cwd");
  run "run_all" (at "s_all/config") (at "s_all/cwd");
  run "run_all_again" (at "s_all/config") (at "s_all/cwd");
  run "run_dedup" (at "s_dedup/work/.opencode") (at "s_dedup/work");
  run "run_links" (at "s_links/config") (at "s_links/cwd");
  (* defaults: OPENCODE_CONFIG_DIR + process cwd, set by runner *)
  line "run_defaults" (opts (Codex_clean.run ()));

  (* backup collision inside run: pre-create .bak-<stamp> and
     .bak-<stamp>-1 for the stamp run is about to read; retry
     in a fresh subdir if the second ticks in between *)
  let collide () =
    let rec attempt n =
      let dir = at (Printf.sprintf "s_collide/a%d" n) in
      Unix.mkdir dir 0o755;
      Unix.mkdir (dir ^ "/config") 0o755;
      Unix.mkdir (dir ^ "/cwd") 0o755;
      let path = dir ^ "/config/codex-skin.json" in
      write_file path "collide";
      let stamp = Codex_clean.timestamp () in
      write_file (path ^ ".bak-" ^ stamp) "b0";
      write_file (path ^ ".bak-" ^ stamp ^ "-1") "b1";
      let lines =
        Codex_clean.run ~config:(dir ^ "/config") ~cwd:(dir ^ "/cwd") ()
      in
      let suffix = ".bak-" ^ stamp ^ "-2" in
      let ok =
        match lines with
        | [ l ] ->
            String.length l >= String.length suffix
            && String.sub l (String.length l - String.length suffix)
                 (String.length suffix) = suffix
        | _ -> false
      in
      if ok || n >= 4 then (lines, path, stamp)
      else attempt (n + 1)
    in
    attempt 0
  in
  let lines, path, stamp = collide () in
  (* the attempt subdir name is timing-dependent; normalize it *)
  let strip_attempt s =
    let marker = "s_collide/a" in
    match replace_all s marker "s_collide/aN" with
    | s' ->
        (* drop the attempt digit after aN *)
        let buf = Buffer.create (String.length s') in
        let i = ref 0 in
        while !i < String.length s' do
          if !i + 12 <= String.length s'
             && String.sub s' !i 12 = "s_collide/aN" then begin
            Buffer.add_string buf "s_collide/aN";
            i := !i + 13
          end else begin
            Buffer.add_char buf s'.[!i];
            incr i
          end
        done;
        Buffer.contents buf
  in
  line "run_collide" (strip_attempt (opts lines));
  line "run_collide_probe"
    (Printf.sprintf "%b/%b" (Sys.file_exists path)
       (Sys.file_exists (path ^ ".bak-" ^ stamp ^ "-2")));

  (* injected-core counterparts: same scenarios on real trees;
     the SLA side runs cc_run_in on an injected CcFs *)
  run "inj_empty" (at "s_inj_empty/config") (at "s_inj_empty/cwd");
  run "inj_one" (at "s_inj_one/config") (at "s_inj_one/cwd");
  let inj_all_lines =
    Codex_clean.run ~config:(at "s_inj_all/config")
      ~cwd:(at "s_inj_all/cwd") ()
  in
  line "inj_all" (opts inj_all_lines);
  run "inj_dedup" (at "s_inj_dedup/work/.opencode")
    (at "s_inj_dedup/work");
  (* final-state probe over inj_all targets and their backups *)
  let probe_paths =
    Codex_clean.targets ~config:(at "s_inj_all/config")
      ~cwd:(at "s_inj_all/cwd")
  in
  line "inj_final"
    (String.concat ""
       (List.map
          (fun p -> if Sys.file_exists p then "1" else "0")
          probe_paths)
     ^ "/" ^ string_of_int (List.length inj_all_lines));
  (* rename-failure line: a real Unix.rename failure formatted
     exactly as run formats it (run-level failure cannot be
     forced on a same-parent rename as root; the SLA side
     injects the failure with cc_error_message ENOENT) *)
  let fail_path = at "s_inj_fail/config/codex-skin.json" in
  let fail_line =
    try
      Unix.rename fail_path (fail_path ^ ".bak-20261221-120000");
      "renamed"
    with Unix.Unix_error (error, _, _) ->
      Printf.sprintf "failed %s: %s" fail_path
        (Unix.error_message error)
  in
  line "inj_fail" fail_line
