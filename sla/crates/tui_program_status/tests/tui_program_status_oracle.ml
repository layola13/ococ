(* Differential oracle for the tui_program_status crate.
   Runs the original lib/tui_program_status.ml (extracted
   verbatim from git e5af7620 by the runner) over the
   verbatim Provider_bedrock sha256 stub
   (sla/assembly/ae11_s14pre_oracle/stubs/provider_bedrock.ml,
   itself copied from lib/provider_bedrock.ml @e5af7620):
   the PRE rows, then clip / record_id / record_of /
   root_record / reports / encode / sync / clear_root /
   local_sessions / pending_of / mini_pending grids.
   Encoded records and clip values are hex-encoded on both
   sides so ESC / UTF-8 bytes compare exactly. *)

module T = Tui_program_status

let line label value = Printf.printf "%s=%s\n" label value
let b v = if v then "1" else "0"
let opt = function None -> "-" | Some s -> s

let hex s =
  let buf = Buffer.create (String.length s * 2) in
  String.iter (fun c -> Printf.bprintf buf "%02x" (Char.code c)) s;
  Buffer.contents buf

let hex_opt = function None -> "-" | Some s -> hex s

let clip_s input bytes =
  try hex_opt (T.clip input bytes)
  with Invalid_argument _ -> "raise"

let pending id title state : T.pending =
  { T.session_id = id; pending_title = title; pending_state = state }

let state_s = function
  | T.Blocked (kind, msg) ->
      "blocked:" ^ T.kind_to_string kind ^ ":" ^ hex_opt msg
  | T.Working -> "working"
  | T.Done -> "done"
  | T.Error -> "error"

let pending_s (p : T.pending) =
  p.T.session_id ^ ":" ^ state_s p.T.pending_state ^ ":"
  ^ hex_opt p.T.pending_title

let pendings_s ps = String.concat ";" (List.map pending_s ps)

let sent_s sent =
  String.concat ";"
    (List.map (fun (k, r) -> k ^ "=" ^ hex (T.encode r)) sent)

let log_s log = String.concat ";" (List.map (fun r -> hex (T.encode r)) log)

(* deliver closure over a script; true once exhausted *)
let deliver_of script =
  let rest = ref script in
  let log = ref [] in
  let deliver record =
    log := !log @ [ record ];
    match !rest with
    | [] -> true
    | r :: tl ->
        rest := tl;
        r
  in
  (deliver, log)

let () =
  (* PRE rows, verbatim cases (values hex-encoded) *)
  line "tui_program_status.clip"
    (clip_s (Some "  a\t b\nc  ") 192 ^ "/"
    ^ clip_s (Some "abcdefghij") 8 ^ "/" ^ clip_s None 8);
  line "tui_program_status.record_id"
    (T.record_id "ses_abc-1.2" ^ "/" ^ T.record_id "bad id/with slash");
  line "tui_program_status.encode_blocked"
    (hex
       (T.encode
          (T.record_of ~id:"ses_1"
             (pending "ses_1" (Some "Title: x=y")
                (T.Blocked (T.Permission, Some "Permission needs input"))))));
  line "tui_program_status.root_idle" (hex (T.encode (T.root_record [])));
  line "tui_program_status.root_multi_blocked"
    (hex
       (T.encode
          (T.root_record
             [ pending "ses_1" None (T.Blocked (T.Question, None));
               pending "ses_2" None (T.Blocked (T.Permission, None)) ])));
  line "tui_program_status.reports"
    (sent_s (T.reports [ pending "ses_1" (Some "T") T.Working ]));
  line "tui_program_status.local_sessions"
    (String.concat ","
       (T.local_sessions ~tabs_enabled:true ~tab_ids:[ "a"; "b"; "c" ]
          ~viewed:(Some "c") ~previous:[ "a" ]));
  line "tui_program_status.mini_pending"
    (pendings_s
       (T.mini_pending ~session_id:"ses_1" ~title:None ~view:`Prompt
          ~running:false ~queued:2 ~subagent_running:false));

  line "kind_app_root_query"
    (T.kind_to_string T.Permission ^ "/" ^ T.kind_to_string T.Question
    ^ "/" ^ T.app_name ^ "/" ^ hex T.root_key ^ "/" ^ hex T.query);

  (* clip grid *)
  let clip_inputs =
    [ None; Some ""; Some "   "; Some "  a\t b\nc  ";
      Some "\x00\x01a\x7fb\x1fc"; Some "a\xc2\xa0b";
      Some "a\xe1\x9a\x80b"; Some "a\xe2\x80\x83b";
      Some "a\xe2\x80\xa8b"; Some "a\xe2\x80\xafb";
      Some "a\xe2\x81\x9fb"; Some "a\xe3\x80\x80b";
      Some "a\xef\xbb\xbfb"; Some "a\xc2\x85b"; Some "a\xc2\xa1b";
      Some "a\xe2\x80"; Some "a\xe2"; Some "a\xc2";
      Some "\x80\x80x"; Some "ab\xe2\x82\xaccd";
      Some "a\xf0\x9f\x98\x80b"; Some "word1 word2 word3";
      Some "\xc2\xa0\xc2\xa0"; Some "a\x0bb\x0cc\x0dd" ]
  in
  List.iteri
    (fun i input ->
      List.iter
        (fun bytes ->
          line
            (Printf.sprintf "clip%d_%d" i bytes)
            (clip_s input bytes))
        [ 192; 8; 5 ])
    clip_inputs;
  let long_a = Some (String.make 300 'a') in
  List.iter
    (fun bytes ->
      line (Printf.sprintf "cliplong_%d" bytes) (clip_s long_a bytes))
    [ 192; 191; 193; 300; 299; 3; 4; 2; 0; -1; -5 ];
  List.iter
    (fun (input, bytes) ->
      line
        (Printf.sprintf "clipx_%s_%d" (hex (Option.value input ~default:"")) bytes)
        (clip_s input bytes))
    [ (Some "ab\xe2\x82\xaccd", 6); (Some "ab\xe2\x82\xaccd", 7);
      (Some "ab\xe2\x82\xaccd", 4); (Some "a\xf0\x9f\x98\x80b", 4);
      (Some "a\xf0\x9f\x98\x80b", 6); (Some "a\xf0\x9f\x98\x80b", 7);
      (Some "abc\xe2\x82\xac", 6); (Some "abc\xe2\x82\xac", 7);
      (Some "ab cd ef", 5); (Some "ab cd ef", 6) ];

  (* record_id grid *)
  List.iter
    (fun id -> line ("rid:" ^ hex id) (T.record_id id))
    [ ""; "a"; String.make 32 'a'; String.make 33 'a'; "ses_abc-1.2";
      "a+b_c.d-e"; "a/b"; "a b"; "\xc3\xa9"; "a:b"; "-"; "."; "+"; "_";
      String.make 31 'a' ^ "!"; "ses_"; "A9_-.+z" ];

  (* record_of states *)
  let long_msg = Some (String.make 2100 'm') in
  List.iteri
    (fun i (id, p) ->
      line (Printf.sprintf "record_of%d" i)
        (hex (T.encode (T.record_of ?id p))))
    [ (None, pending "s1" (Some "T") T.Working);
      (Some "s1", pending "s1" None T.Done);
      (Some "s1", pending "s1" (Some "  spaced  title ") T.Error);
      (None, pending "s1" None (T.Blocked (T.Question, long_msg)));
      (Some "s1", pending "s1" (Some (String.make 300 't'))
         (T.Blocked (T.Permission, None))) ];

  (* root_record scenarios *)
  let w id = pending id None T.Working in
  let dn id = pending id None T.Done in
  let er id = pending id None T.Error in
  let bp id = pending id None (T.Blocked (T.Permission, None)) in
  let bq id = pending id (Some "Q") (T.Blocked (T.Question, Some "m")) in
  List.iteri
    (fun i sessions ->
      line (Printf.sprintf "root%d" i) (hex (T.encode (T.root_record sessions))))
    [ []; [ w "a" ]; [ w "a"; w "b" ]; [ dn "a" ]; [ dn "a"; dn "b" ];
      [ er "a" ]; [ er "a"; er "b" ]; [ dn "a"; er "b" ];
      [ w "a"; er "b" ]; [ bp "a" ]; [ bp "a"; bp "b" ];
      [ bp "a"; bq "b" ]; [ bq "a"; bq "b"; w "c" ]; [ dn "a"; w "b" ];
      [ dn "a"; dn "b"; er "c" ]; [ bp "a"; bp "b"; bp "c" ] ];

  (* reports / clear / encode_value / encode *)
  line "reports_empty" (sent_s (T.reports []));
  line "reports_multi"
    (sent_s
       (T.reports
          [ pending "bad id" (Some "T") (T.Blocked (T.Permission, Some "m"));
            dn "ses_2" ]));
  line "clear_root_rec" (hex (T.encode (T.clear_record "")));
  line "clear_ses" (hex (T.encode (T.clear_record "ses_1")));
  List.iter
    (fun v -> line ("encval:" ^ hex v) (hex (T.encode_value v)))
    [ "a:b=c;d%e\x1bf\x07g"; ""; "plain"; "\xc3\xa9:\xe2\x82\xac";
      "%3A"; "a b" ];
  line "encode_bare"
    (hex
       (T.encode
          { T.state = "idle"; id = None; kind = None; app = None;
            title = None; message = None }));

  (* sync sequences *)
  let sync_row label sent sessions script =
    let deliver, log = deliver_of script in
    let sent' = T.sync ~sent sessions deliver in
    line label (sent_s sent' ^ "|" ^ log_s !log);
    sent'
  in
  let s_a = sync_row "sync_a1" [] [ w "ses_1" ] [] in
  let s_a2 = sync_row "sync_a2_same" s_a [ w "ses_1" ] [] in
  let _ = sync_row "sync_a3_empty" s_a2 [] [] in
  let s_b = sync_row "sync_b1_refuse_root" [] [ w "ses_1" ] [ false; true ] in
  let _ = sync_row "sync_b2_retry" s_b [ w "ses_1" ] [] in
  let s_c = sync_row "sync_c1" [] [ w "ses_1"; w "ses_2" ] [] in
  let s_c2 =
    sync_row "sync_c2_clear_refused" s_c [ w "ses_1" ] [ false ]
  in
  let _ = sync_row "sync_c3_clear_retry" s_c2 [ w "ses_1" ] [] in
  let s_d =
    sync_row "sync_d1_title" []
      [ pending "ses_1" (Some "one") T.Working ] []
  in
  let _ =
    sync_row "sync_d2_title_change" s_d
      [ pending "ses_1" (Some "two") T.Working ] []
  in
  let dup_sent =
    [ ("k", T.clear_record "x"); ("k", T.clear_record "y");
      ("", T.root_record []) ]
  in
  let _ = sync_row "sync_dup_keys" dup_sent [] [] in
  let _ = sync_row "sync_refuse_all" [] [ bp "ses_9" ] [ false; false ] in
  (* clear_root *)
  let cr_row label sent script =
    let deliver, log = deliver_of script in
    let sent' = T.clear_root ~sent deliver in
    line label (sent_s sent' ^ "|" ^ log_s !log)
  in
  cr_row "clear_root_ok" s_a [];
  cr_row "clear_root_refused" s_a [ false ];
  cr_row "clear_root_empty" [] [];

  (* local_sessions grid *)
  List.iter
    (fun tabs_enabled ->
      List.iter
        (fun viewed ->
          List.iter
            (fun previous ->
              line
                (Printf.sprintf "local_%s_%s_%s" (b tabs_enabled)
                   (opt viewed) (String.concat "+" previous))
                (String.concat ","
                   (T.local_sessions ~tabs_enabled
                      ~tab_ids:[ "a"; "b"; "c"; "b" ] ~viewed ~previous)))
            [ []; [ "a" ]; [ "b"; "c" ]; [ "x" ] ])
        [ None; Some "b"; Some "x" ])
    [ true; false ];

  (* pending_of grid: single status *)
  let status attention busy unread outcome has_jobs : T.session_status =
    { T.status_id = "ses_1"; status_title = Some "T"; attention; busy;
      unread; outcome; has_jobs }
  in
  List.iter
    (fun terminal_results ->
      List.iter
        (fun focused ->
          List.iter
            (fun viewed ->
              List.iteri
                (fun i st ->
                  line
                    (Printf.sprintf "pend_%s_%s_%s_%d"
                       (b terminal_results)
                       (match focused with
                        | None -> "-"
                        | Some f -> b f)
                       (opt viewed) i)
                    (pendings_s
                       (T.pending_of ~terminal_results ~focused ~viewed
                          [ st ])))
                [ status (Some T.Permission) false false None false;
                  status (Some T.Question) true true (Some "failed") true;
                  status None true false None false;
                  status None false true (Some "succeeded") false;
                  status None false true (Some "failed") false;
                  status None false true (Some "interrupted") false;
                  status None false true None false;
                  status None false false (Some "succeeded") false;
                  status None false true (Some "succeeded") true ])
            [ None; Some "ses_1"; Some "ses_2" ])
        [ None; Some true; Some false ])
    [ true; false ];
  line "pend_multi"
    (pendings_s
       (T.pending_of ~terminal_results:true ~focused:(Some true)
          ~viewed:None
          [ status None true false None false;
            { (status None false true (Some "failed") false) with
              T.status_id = "ses_2" } ]));

  (* mini_pending grid *)
  List.iter
    (fun (vname, view) ->
      List.iter
        (fun running ->
          List.iter
            (fun queued ->
              List.iter
                (fun sub ->
                  line
                    (Printf.sprintf "mini_%s_%s_%d_%s" vname (b running)
                       queued (b sub))
                    (pendings_s
                       (T.mini_pending ~session_id:"ses_1"
                          ~title:(Some "T") ~view ~running ~queued
                          ~subagent_running:sub)))
                [ false; true ])
            [ 0; 1; -1 ])
        [ false; true ])
    [ ("perm", `Permission); ("form", `Form); ("prompt", `Prompt) ]
