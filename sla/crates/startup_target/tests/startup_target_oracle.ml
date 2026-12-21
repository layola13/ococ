(* Differential oracle for the startup_target crate. Runs the
   original lib/startup_target.ml (extracted verbatim from git
   e5af7620 by the runner): the 6 PRE rows (ae11_s14pre oracle
   row set) verbatim, then the full resolve combination grid
   and should_continue / initially_resolving grids, generated
   in the same order as the SLA harness. *)

let line label value = Printf.printf "%s=%s\n" label value
let b v = if v then "1" else "0"

let resolution_s (r : Startup_target.resolution) =
  let target =
    match r.target with
    | Startup_target.Existing_session id -> "existing:" ^ id
    | Startup_target.New_session_id id -> "new:" ^ id
    | Startup_target.Continued_session id -> "continued:" ^ id
    | Startup_target.Home -> "home"
  in
  let mode =
    match r.prompt_mode with
    | Startup_target.Auto_submit -> "auto"
    | Startup_target.Unsent -> "unsent"
    | Startup_target.No_prompt -> "none"
  in
  target ^ "/" ^ mode

let resolve = Startup_target.resolve

let () =
  (* PRE rows, verbatim cases *)
  line "startup_target.session_existing"
    (resolution_s
       (resolve ~session_id:(Some "ses_1") ~session_exists:true
          ~continue_:true ~continued_id:(Some "ses_2") ~prompt:(Some "hi")));
  line "startup_target.session_missing"
    (resolution_s
       (resolve ~session_id:(Some "ses_1") ~session_exists:false
          ~continue_:false ~continued_id:None ~prompt:None));
  line "startup_target.home_prompt"
    (resolution_s
       (resolve ~session_id:None ~session_exists:false ~continue_:false
          ~continued_id:None ~prompt:(Some "hi")));
  line "startup_target.continued"
    (resolution_s
       (resolve ~session_id:None ~session_exists:false ~continue_:true
          ~continued_id:(Some "ses_9") ~prompt:(Some "")));
  line "startup_target.continue_home_unsent"
    (resolution_s
       (resolve ~session_id:None ~session_exists:false ~continue_:true
          ~continued_id:None ~prompt:(Some "hi")));
  line "startup_target.should_continue"
    (b (Startup_target.should_continue ~continue_:true ~session_id:None)
    ^ b (Startup_target.should_continue ~continue_:true
           ~session_id:(Some "ses_1"))
    ^ b (Startup_target.initially_resolving ~continue_:false
           ~session_id:None));

  (* should_continue / initially_resolving grid:
     continue_ x session (0 None, 1 Some "", 2 Some "ses_1",
     3 Some "ses_2") *)
  let sessions = [| None; Some ""; Some "ses_1"; Some "ses_2" |] in
  for ct = 0 to 1 do
    for si = 0 to 3 do
      line
        (Printf.sprintf "sc%d%d" ct si)
        (b
           (Startup_target.should_continue ~continue_:(ct = 1)
              ~session_id:sessions.(si)));
      line
        (Printf.sprintf "ir%d%d" ct si)
        (b
           (Startup_target.initially_resolving ~continue_:(ct = 1)
              ~session_id:sessions.(si)))
    done
  done;

  (* resolve grid: session x exists x continue_ x continued
     (0 None, 1 Some "", 2 Some "ses_9") x prompt (0 None,
     1 Some "", 2 Some "hi", 3 Some " ") = 192 rows *)
  let continued = [| None; Some ""; Some "ses_9" |] in
  let prompts = [| None; Some ""; Some "hi"; Some " " |] in
  for si = 0 to 3 do
    for ex = 0 to 1 do
      for ct = 0 to 1 do
        for ci = 0 to 2 do
          for pi = 0 to 3 do
            line
              (Printf.sprintf "r%d%d%d%d%d" si ex ct ci pi)
              (resolution_s
                 (resolve ~session_id:sessions.(si)
                    ~session_exists:(ex = 1) ~continue_:(ct = 1)
                    ~continued_id:continued.(ci) ~prompt:prompts.(pi)))
          done
        done
      done
    done
  done
