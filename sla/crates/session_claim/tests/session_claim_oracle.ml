(* Differential oracle for the session_claim crate. Runs the
   original lib/session_claim.ml + lib/global_paths.ml
   (extracted verbatim from git e5af7620 by the runner) in a
   temp HOME/XDG_STATE_HOME under $FIXDIR, with real child
   processes holding the flock for the foreign rows. Pid rows
   print booleans (is-self / is-child), never raw pids, so
   the double run is byte-identical. The only mirror row is
   cache_seq (exact 0.5 s boundary arithmetic); the cache
   itself is also exercised for real in the s2 sequence
   (cached after child exit, expired after a 0.65 s sleep). *)

let fix = Sys.getenv "FIXDIR"
let line label value = Printf.printf "%s=%s\n" label value
let b v = if v then "1" else "0"
let at rel = fix ^ "/" ^ rel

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

let norm s = replace_all s fix "FIX"
let write_file path content =
  let oc = open_out_bin path in
  output_string oc content;
  close_out oc

let wait_ready path =
  let rec go n =
    if Sys.file_exists path then ()
    else if n <= 0 then failwith ("ready timeout " ^ path)
    else begin
      Unix.sleepf 0.005;
      go (n - 1)
    end
  in
  go 1000

(* Child that acquires [ids], signals readiness, then sleeps.
   With [on_signal], SIGUSR1 writes the flag file and exits. *)
let spawn_holder ids ready on_signal =
  flush stdout;
  match Unix.fork () with
  | 0 ->
      (match on_signal with
       | Some flag ->
           Sys.set_signal Sys.sigusr1
             (Sys.Signal_handle
                (fun _ ->
                  write_file flag "sig";
                  Unix._exit 0))
       | None -> ());
      List.iter
        (fun id ->
          if not (Session_claim.acquire id) then Unix._exit 3)
        ids;
      write_file ready (string_of_int (Unix.getpid ()));
      while true do
        Unix.sleepf 0.05
      done;
      Unix._exit 0
  | pid ->
      wait_ready ready;
      pid

let opt_int = function Some n -> string_of_int n | None -> "none"

let () =
  (* PRE rows (ae11_s14pre oracle row set, verbatim cases) *)
  line "session_claim.sanitize"
    (Session_claim.sanitize "ses_abc-123/../x y");
  line "session_claim.owned_by_self"
    (b (Session_claim.owned_by_self "ses_never_claimed_s14pre"));

  line "sanitize_empty" (Session_claim.sanitize "");
  line "sanitize_allowed" (Session_claim.sanitize "Az09_-");
  line "sanitize_boundary" (Session_claim.sanitize "@[`{/:;.");
  line "sanitize_utf8" (Session_claim.sanitize "\195\169x");
  line "lock_dir" (norm (Session_claim.lock_dir ()));
  line "lock_path" (norm (Session_claim.lock_path "ses 1/x"));

  (* mkdir_p *)
  Session_claim.mkdir_p (at "mk/a/b/c");
  line "mkdir_nested" (b (Sys.file_exists (at "mk/a/b/c")));
  line "mkdir_existing"
    (b
       (try
          Session_claim.mkdir_p (at "mk/a/b/c");
          true
        with _ -> false));
  line "mkdir_dot_empty"
    (b
       (try
          Session_claim.mkdir_p ".";
          Session_claim.mkdir_p "";
          true
        with _ -> false));
  write_file (at "mkfile") "x";
  line "mkdir_file_exists"
    (b
       (try
          Session_claim.mkdir_p (at "mkfile");
          true
        with _ -> false));
  line "mkdir_parent_file_raises"
    (b
       (try
          Session_claim.mkdir_p (at "mkfile/sub");
          false
        with Unix.Unix_error _ -> true));

  (* acquire / re-entrancy / release *)
  line "acq1" (b (Session_claim.acquire "s1"));
  line "owned1" (b (Session_claim.owned_by_self "s1"));
  line "acq_reentrant" (b (Session_claim.acquire "s1"));
  line "owned_reentrant" (b (Session_claim.owned_by_self "s1"));
  Session_claim.release "s1";
  line "rel1_owned" (b (Session_claim.owned_by_self "s1"));
  Session_claim.release "s1";
  line "rel2_owned" (b (Session_claim.owned_by_self "s1"));
  Session_claim.release "s1";
  line "rel3_owned" (b (Session_claim.owned_by_self "s1"));
  line "owner_pid_is_self"
    (b (Session_claim.owner_pid "s1" = Some (Unix.getpid ())));
  line "lockdir_exists" (b (Sys.file_exists (Session_claim.lock_dir ())));
  line "acq_again" (b (Session_claim.acquire "s1"));
  Session_claim.release "s1";
  line "rel_final_owned" (b (Session_claim.owned_by_self "s1"));

  (* sanitize collision: a/b and a_b share one lock file *)
  line "acq_slash" (b (Session_claim.acquire "a/b"));
  line "acq_underscore_same_path" (b (Session_claim.acquire "a_b"));
  line "owned_both"
    (b (Session_claim.owned_by_self "a/b"
        && Session_claim.owned_by_self "a_b"));
  Session_claim.release "a/b";
  line "rel_collision_owned" (b (Session_claim.owned_by_self "a_b"));
  Session_claim.release "a_b";

  (* foreign child holding s2 *)
  let child_a =
    spawn_holder [ "s2" ] (at "ready_a") (Some (at "sig_a"))
  in
  line "foreign_active" (b (Session_claim.foreign_active "s2"));
  line "acquire_foreign" (b (Session_claim.acquire "s2"));
  line "owned_foreign" (b (Session_claim.owned_by_self "s2"));
  line "owner_pid_is_child"
    (b (Session_claim.owner_pid "s2" = Some child_a));
  (* refresh the 0.5 s cache right before the exit so the
     cached-after-exit row has the full window *)
  Unix.sleepf 0.6;
  ignore (Session_claim.foreign_active "s2");
  line "interrupt_foreign" (b (Session_claim.request_interrupt "s2"));
  let _, status = Unix.waitpid [] child_a in
  line "child_got_signal"
    (b (Sys.file_exists (at "sig_a")
        && status = Unix.WEXITED 0));
  line "foreign_cached_after_exit"
    (b (Session_claim.foreign_active "s2"));
  Unix.sleepf 0.65;
  line "foreign_after_expiry" (b (Session_claim.foreign_active "s2"));

  (* holder B: s4 s7 s8 s9 s10 *)
  let dead_pid =
    flush stdout;
    match Unix.fork () with
    | 0 -> Unix._exit 0
    | pid ->
        let _ = Unix.waitpid [] pid in
        pid
  in
  let child_b =
    spawn_holder [ "s4"; "s7"; "s8"; "s9"; "s10" ] (at "ready_b") None
  in
  let fd3 = Session_claim.open_lock "s3" in
  line "try_lock_self"
    (b (Session_claim.try_lock fd3 && Session_claim.try_lock fd3));
  (try Unix.lockf fd3 Unix.F_ULOCK 0 with _ -> ());
  Unix.close fd3;
  let fd4 = Session_claim.open_lock "s4" in
  line "try_lock_foreign" (b (Session_claim.try_lock fd4));
  Unix.close fd4;
  (* a read-only fd makes lockf raise EBADF, not EACCES *)
  let fdnull =
    Unix.openfile (Session_claim.lock_path "s3") [ Unix.O_RDONLY ] 0
  in
  line "try_lock_error"
    (b
       (try
          ignore (Session_claim.try_lock fdnull);
          false
        with Unix.Unix_error _ -> true));
  Unix.close fdnull;

  line "acq_s5" (b (Session_claim.acquire "s5"));
  line "interrupt_owned" (b (Session_claim.request_interrupt "s5"));
  Session_claim.release "s5";
  line "interrupt_not_foreign"
    (b (Session_claim.request_interrupt "s6"));
  write_file (Session_claim.lock_path "s7")
    (string_of_int (Unix.getpid ()));
  line "interrupt_same_pid" (b (Session_claim.request_interrupt "s7"));
  write_file (Session_claim.lock_path "s8") "abc";
  line "interrupt_bad_pid" (b (Session_claim.request_interrupt "s8"));
  write_file (Session_claim.lock_path "s9") (string_of_int dead_pid);
  line "interrupt_dead_pid" (b (Session_claim.request_interrupt "s9"));
  line "acquire_busy" (b (Session_claim.acquire "s10"));
  Unix.kill child_b Sys.sigkill;
  let _ = Unix.waitpid [] child_b in
  line "acquire_after_free" (b (Session_claim.acquire "s10"));
  line "owned_after_free" (b (Session_claim.owned_by_self "s10"));
  Session_claim.release "s10";

  (* foreign cache boundary: mirror arithmetic *)
  let cache_seq =
    let cache = ref None in
    let probe t present =
      match !cache with
      | Some (at_, value) when t -. at_ < 0.5 -> value
      | _ ->
          cache := Some (t, present);
          present
    in
    String.concat ","
      (List.map
         (fun (t, present) -> b (probe t present))
         [ (2000.0, true); (2000.4, false); (2000.5, false);
           (2000.9, true); (2001.1, true) ])
  in
  line "cache_seq" cache_seq;

  (* owner_pid parsing *)
  let contents =
    [ "123"; " 123 \n"; "1"; "2"; "0"; "-5"; "abc"; "12a"; "";
      "   "; "+42"; "0x10"; "1_000"; "4611686018427387904"; "3.0";
      "0x4000000000000000"; "  +7\t"; "0o17"; "0b101"; "1__0";
      "1_"; "_1" ]
  in
  line "owner_pid_contents"
    (String.concat ","
       (List.mapi
          (fun i content ->
            let id = Printf.sprintf "op%d" i in
            write_file (Session_claim.lock_path id) content;
            opt_int (Session_claim.owner_pid id))
          contents));
  line "owner_pid_missing"
    (opt_int (Session_claim.owner_pid "never_existed_xyz"));

  (* lock dir is a regular file: fallback paths *)
  Unix.mkdir (at "badstate") 0o755;
  Unix.mkdir (at "badstate/opencode") 0o755;
  write_file (at "badstate/opencode/session-locks") "x";
  Unix.putenv "XDG_STATE_HOME" (at "badstate");
  line "bad_acquire" (b (Session_claim.acquire "bad1"));
  line "bad_owned" (b (Session_claim.owned_by_self "bad1"));
  line "bad_foreign" (b (Session_claim.foreign_active "bad1"));
  line "bad_owner_pid" (opt_int (Session_claim.owner_pid "bad1"));
  line "bad_interrupt" (b (Session_claim.request_interrupt "bad1"))
