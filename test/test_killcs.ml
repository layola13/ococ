open Ocaml_opencode_lib

let uniq prefix =
  Printf.sprintf "%s-%d-%d" prefix (Unix.getpid ())
    (int_of_float (Unix.gettimeofday () *. 1000.) mod 100000000)

let wait_foreign id =
  let rec go tries =
    if Session_claim.foreign_active id then ()
    else if tries <= 0 then assert false
    else begin
      Unix.sleepf 0.05;
      go (tries - 1)
    end
  in
  go 100

let () =
  (* no foreign owner *)
  let id0 = uniq "killcs-none" in
  assert (Session_claim.kill_foreign id0 = Session_claim.No_foreign);

  (* owned by self *)
  let id_self = uniq "killcs-self" in
  assert (Session_claim.acquire id_self);
  assert (Session_claim.kill_foreign id_self = Session_claim.Owned_by_self);
  Session_claim.release id_self;

  (* cooperative: owner sees the kill flag and releases *)
  let id1 = uniq "killcs-coop" in
  (match Unix.fork () with
   | 0 ->
       ignore (Session_claim.acquire id1);
       let since = Unix.gettimeofday () -. 1. in
       let rec wait tries =
         if Session_claim.kill_requested id1 ~since then begin
           Session_claim.release id1;
           exit 0
         end
         else if tries <= 0 then exit 2
         else begin
           Unix.sleepf 0.05;
           wait (tries - 1)
         end
       in
       wait 200
   | child ->
       wait_foreign id1;
       (match Session_claim.owner_identity id1 with
        | Some (pid, Some _) -> assert (pid = child)
        | _ -> assert false);
       (match
          Session_claim.kill_foreign ~cooperative_timeout:5. id1
        with
        | Session_claim.Released_cooperative pid -> assert (pid = child)
        | _ -> assert false);
       ignore (Unix.waitpid [] child);
       assert (not (Session_claim.foreign_active id1)));

  (* TERM escalation: owner ignores SIGUSR1 and never releases *)
  let id2 = uniq "killcs-term" in
  (match Unix.fork () with
   | 0 ->
       Sys.set_signal Sys.sigusr1 Sys.Signal_ignore;
       ignore (Session_claim.acquire id2);
       Unix.sleep 30;
       exit 0
   | child ->
       wait_foreign id2;
       (match
          Session_claim.kill_foreign ~cooperative_timeout:0.3
            ~term_timeout:5. id2
        with
        | Session_claim.Released_term pid -> assert (pid = child)
        | _ -> assert false);
       (match Unix.waitpid [] child with
        | _, Unix.WSIGNALED signal -> assert (signal = Sys.sigterm)
        | _ -> assert false));

  (* pid reuse: recorded starttime no longer matches the pid,
     kill must refuse and never signal *)
  let id3 = uniq "killcs-reuse" in
  (match Unix.fork () with
   | 0 ->
       Sys.set_signal Sys.sigusr1 Sys.Signal_ignore;
       ignore (Session_claim.acquire id3);
       Unix.sleep 30;
       exit 0
   | child ->
       wait_foreign id3;
       (match Session_claim.owner_identity id3 with
        | Some (pid, Some start) ->
            assert (pid = child);
            assert (Session_claim.owner_identity_valid (pid, Some start));
            assert (
              not
                (Session_claim.owner_identity_valid (pid, Some (start + 1))));
            (* tamper the lock file to a recycled identity *)
            let path =
              Filename.concat
                (Filename.concat
                   (Platform.Paths.current ()).Platform.Paths.state
                   "session-locks")
                (id3 ^ ".lock")
            in
            let oc = open_out path in
            Printf.fprintf oc "%d %d" pid (start + 1);
            close_out oc
        | _ -> assert false);
       (match Session_claim.kill_foreign ~cooperative_timeout:0.3 id3 with
        | Session_claim.Failed _ -> ()
        | _ -> assert false);
       (* child untouched, still holding *)
       assert (Session_claim.foreign_active id3);
       Unix.kill child Sys.sigkill;
       ignore (Unix.waitpid [] child));

  print_endline "test_killcs ok"
