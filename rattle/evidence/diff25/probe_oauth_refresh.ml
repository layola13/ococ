(* Probe: lib/oauth_refresh.ml semantics (slice25, before port).
   Oracle oauth_refresh.ml + credential.ml + json.ml verbatim;
   message.ml is oauth_refresh_dep_message.ml (deterministic
   Identifier.ascending stub). Real file locks under /tmp. *)
let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let p l s = Printf.printf "%s %s\n" l (hex s)
let pi l i = Printf.printf "%s %d\n" l i
let pb l b = Printf.printf "%s %b\n" l b

let log : string list ref = ref []
let add s = log := !log @ [ s ]
let flush label =
  List.iter (fun s -> p (label ^ ".log") s) !log;
  log := []

let try_show label f =
  (match f () with
  | v -> p label v
  | exception Failure m -> p label ("raised Failure " ^ m)
  | exception exn -> p label ("raised " ^ Printexc.to_string exn));
  flush label

let oauth ?(method_id = "m1") ?metadata ~access ~refresh ~expires () :
    Credential.value =
  Credential.OAuth { method_id; refresh; access; expires; metadata }

let key ?metadata k : Credential.value = Credential.Key { key = k; metadata }

let external_v ?(method_id = "ext1") ?metadata () : Credential.value =
  Credential.External { method_id; metadata }

let vstr v = Credential.value_to_string v
let estr e = Credential.entry_to_string e

let outcome_str = function
  | Oauth_refresh.Refreshed v -> "refreshed " ^ vstr v
  | Oauth_refresh.Already_refreshed v -> "already " ^ vstr v
  | Oauth_refresh.Discarded_changed v -> "discarded " ^ vstr v
  | Oauth_refresh.Gone -> "gone"

let refresh_result_str = function
  | Ok o -> "ok " ^ outcome_str o
  | Error e -> "auth-error " ^ Oauth_refresh.error_message e

let resolve_result_str = function
  | Ok None -> "ok none"
  | Ok (Some v) -> "ok some " ^ vstr v
  | Error e -> "auth-error " ^ Oauth_refresh.error_message e

let store_with rows =
  let store = Credential.create_store () in
  List.iter
    (fun (id, integration_id, value) ->
      ignore
        (Credential.create store ~id ~integration_id value))
    rows;
  store

let dump label store id =
  match Credential.get store id with
  | None -> p (label ^ ".store") "none"
  | Some e -> p (label ^ ".store") (estr e)

(* Scripted clock: pops queue, logs; empty queue is a Failure so
   unexpected extra clock reads are visible. *)
let clock_of queue =
  let q = ref queue in
  fun () ->
    match !q with
    | [] -> failwith "clock-empty"
    | v :: rest ->
        q := rest;
        add (Printf.sprintf "now->%d" v);
        v

let stale_const b value now =
  add (Printf.sprintf "stale now=%d value=%s -> %b" now (vstr value) b);
  b

let refresh_const result value =
  add ("refresh value=" ^ vstr value);
  result

let on_updated_log ~integration_id ~credential_id =
  add
    (Printf.sprintf "on_updated integration=%s credential=%s" integration_id
       credential_id)

let () =
  (* ---- constants / expiring / lock_filename ---- *)
  pi "const.default_margin_ms" Oauth_refresh.default_margin_ms;
  pi "const.refresh_timeout_ms" Oauth_refresh.refresh_timeout_ms;
  p "error.message"
    (Oauth_refresh.error_message (Oauth_refresh.Authorization_error "boom"));
  let exp_cases =
    [
      ("oauth.exp0.now0", oauth ~access:"a" ~refresh:"r" ~expires:0 (), 0, None);
      ("oauth.exp0.nowhuge", oauth ~access:"a" ~refresh:"r" ~expires:0 (), max_int, None);
      ("oauth.at-margin", oauth ~access:"a" ~refresh:"r" ~expires:1_300_000 (), 1_000_000, None);
      ("oauth.past-margin1", oauth ~access:"a" ~refresh:"r" ~expires:1_300_001 (), 1_000_000, None);
      ("oauth.expired", oauth ~access:"a" ~refresh:"r" ~expires:999_999 (), 1_000_000, None);
      ("oauth.negative-exp", oauth ~access:"a" ~refresh:"r" ~expires:(-5) (), 0, None);
      ("oauth.margin0.at", oauth ~access:"a" ~refresh:"r" ~expires:100 (), 100, Some 0);
      ("oauth.margin0.before", oauth ~access:"a" ~refresh:"r" ~expires:101 (), 100, Some 0);
      ("oauth.margin-neg", oauth ~access:"a" ~refresh:"r" ~expires:95 (), 100, Some (-10));
      ("oauth.margin-neg2", oauth ~access:"a" ~refresh:"r" ~expires:90 (), 100, Some (-10));
      ("oauth.wrap", oauth ~access:"a" ~refresh:"r" ~expires:100 (), max_int - 10, Some 100);
      ("oauth.wrap-neg-exp", oauth ~access:"a" ~refresh:"r" ~expires:(-100) (), max_int - 10, Some 100);
      ("key", key "k", max_int, None);
      ("external", external_v (), max_int, None);
    ]
  in
  List.iter
    (fun (label, v, now, margin) ->
      pb ("expiring." ^ label)
        (match margin with
        | None -> Oauth_refresh.expiring ~now_ms:now v
        | Some m -> Oauth_refresh.expiring ~margin_ms:m ~now_ms:now v))
    exp_cases;
  List.iter
    (fun (label, id) -> p ("lock_filename." ^ label) (Oauth_refresh.lock_filename id))
    [
      ("plain", "cred_ABC-123_x.y");
      ("empty", "");
      ("slash", "a/b\\c d:e");
      ("dots", "..");
      ("unicode", "caf\xc3\xa9\xff");
      ("symbols", "!@#$%^&*()+=~`'\";<>?,[]{}|");
    ];

  (* ---- with_file_lock: real fs ---- *)
  try_show "lock.none" (fun () ->
      Oauth_refresh.with_file_lock None "id1" (fun () -> "ran"));
  try_show "lock.none.raise" (fun () ->
      Oauth_refresh.with_file_lock None "id1" (fun () -> failwith "inside"));
  let dir = "/tmp/oauth_refresh_probe_lock" in
  (try Unix.mkdir dir 0o755 with Unix.Unix_error (Unix.EEXIST, _, _) -> ());
  let lockpath = Filename.concat dir (Oauth_refresh.lock_filename "a/b") in
  (try Unix.unlink lockpath with _ -> ());
  try_show "lock.some" (fun () ->
      let r =
        Oauth_refresh.with_file_lock (Some dir) "a/b" (fun () ->
            let st = Unix.stat lockpath in
            add
              (Printf.sprintf "inside exists perm=%o size=%d"
                 (st.Unix.st_perm land 0o777) st.Unix.st_size);
            (* Contention: a child process cannot F_TLOCK it. *)
            Stdlib.flush stdout;
            (match Unix.fork () with
            | 0 ->
                let fd =
                  Unix.openfile lockpath [ Unix.O_RDWR ] 0o600
                in
                let code =
                  try
                    Unix.lockf fd Unix.F_TLOCK 0;
                    0
                  with Unix.Unix_error _ -> 7
                in
                Unix.close fd;
                Unix._exit code
            | pid ->
                let _, status = Unix.waitpid [] pid in
                add
                  (match status with
                  | Unix.WEXITED n -> Printf.sprintf "child-tlock-exit=%d" n
                  | _ -> "child-other"));
            "ran")
      in
      add
        (Printf.sprintf "after exists=%b" (Sys.file_exists lockpath));
      r);
  try_show "lock.some.raise-then-retry" (fun () ->
      (try
         ignore
           (Oauth_refresh.with_file_lock (Some dir) "a/b" (fun () ->
                failwith "inside-some"))
       with Failure m -> add ("caught " ^ m));
      Oauth_refresh.with_file_lock (Some dir) "a/b" (fun () -> "retry-ran"));
  (* Nested same sanitized filename (a/b vs a_b), same process:
     POSIX lockf is per-process, inner unlock drops outer too. *)
  try_show "lock.nested-same-file" (fun () ->
      Oauth_refresh.with_file_lock (Some dir) "a/b" (fun () ->
          let inner =
            Oauth_refresh.with_file_lock (Some dir) "a_b" (fun () -> "inner")
          in
          add ("inner=" ^ inner);
          "outer"));
  try_show "lock.nonexistent-dir" (fun () ->
      Oauth_refresh.with_file_lock (Some "/tmp/oauth_refresh_no_such_dir_xyz")
        "id1" (fun () -> "ran"));
  let dirpath = Filename.concat dir (Oauth_refresh.lock_filename "isdir") in
  (try Unix.mkdir dirpath 0o755 with Unix.Unix_error (Unix.EEXIST, _, _) -> ());
  try_show "lock.path-is-dir" (fun () ->
      Oauth_refresh.with_file_lock (Some dir) "isdir" (fun () -> "ran"));
  try_show "lock.dir-is-file" (fun () ->
      Oauth_refresh.with_file_lock (Some lockpath) "id1" (fun () -> "ran"));

  (* ---- refresh: gone / already / basic ---- *)
  let base_oauth = oauth ~access:"a1" ~refresh:"r1" ~expires:1000 () in
  let new_oauth = oauth ~access:"a2" ~refresh:"r2" ~expires:2000 () in
  let run_refresh label store ?lock_dir ?timeout_ms ~clock ~stale ~refresh
      ?(on_updated = on_updated_log) ~id () =
    try_show label (fun () ->
        refresh_result_str
          (Oauth_refresh.refresh store ?lock_dir ?timeout_ms ~now_ms:clock
             ~on_updated ~id ~stale ~refresh ()));
    dump label store id
  in
  let s = store_with [] in
  run_refresh "refresh.missing" s ~clock:(clock_of []) ~stale:(stale_const true)
    ~refresh:(refresh_const (Ok new_oauth)) ~id:"nope" ();
  let s = store_with [ ("c1", "int1", key "k1") ] in
  run_refresh "refresh.key" s ~clock:(clock_of []) ~stale:(stale_const true)
    ~refresh:(refresh_const (Ok new_oauth)) ~id:"c1" ();
  let s = store_with [ ("c1", "int1", external_v ()) ] in
  run_refresh "refresh.external" s ~clock:(clock_of []) ~stale:(stale_const true)
    ~refresh:(refresh_const (Ok new_oauth)) ~id:"c1" ();
  let s = store_with [ ("c1", "int1", base_oauth) ] in
  run_refresh "refresh.not-stale" s ~clock:(clock_of [ 500 ])
    ~stale:(stale_const false) ~refresh:(refresh_const (Ok new_oauth)) ~id:"c1" ();
  let s = store_with [ ("c1", "int1", base_oauth) ] in
  run_refresh "refresh.ok" s ~clock:(clock_of [ 500; 600; 700 ])
    ~stale:(stale_const true) ~refresh:(refresh_const (Ok new_oauth)) ~id:"c1" ();
  let s = store_with [ ("c1", "int1", base_oauth) ] in
  run_refresh "refresh.error" s ~clock:(clock_of [ 500; 600; 999_999 ])
    ~stale:(stale_const true)
    ~refresh:(refresh_const (Error "provider said no")) ~id:"c1" ();
  (* timeout: elapsed == timeout ok, +1 timed out; message seconds
     is timeout_ms/1000 truncated. *)
  let s = store_with [ ("c1", "int1", base_oauth) ] in
  run_refresh "refresh.timeout-eq" s ~timeout_ms:1000
    ~clock:(clock_of [ 0; 100; 1100 ]) ~stale:(stale_const true)
    ~refresh:(refresh_const (Ok new_oauth)) ~id:"c1" ();
  let s = store_with [ ("c1", "int1", base_oauth) ] in
  run_refresh "refresh.timeout-over" s ~timeout_ms:1500
    ~clock:(clock_of [ 0; 100; 1601 ]) ~stale:(stale_const true)
    ~refresh:(refresh_const (Ok new_oauth)) ~id:"c1" ();
  let s = store_with [ ("c1", "int1", base_oauth) ] in
  run_refresh "refresh.timeout-999" s ~timeout_ms:999
    ~clock:(clock_of [ 0; 0; 1000 ]) ~stale:(stale_const true)
    ~refresh:(refresh_const (Ok new_oauth)) ~id:"c1" ();
  let s = store_with [ ("c1", "int1", base_oauth) ] in
  run_refresh "refresh.timeout-neg-clock-back" s ~timeout_ms:(-5)
    ~clock:(clock_of [ 0; 100; 90 ]) ~stale:(stale_const true)
    ~refresh:(refresh_const (Ok new_oauth)) ~id:"c1" ();
  let s = store_with [ ("c1", "int1", base_oauth) ] in
  run_refresh "refresh.timeout-default-over" s
    ~clock:(clock_of [ 0; 0; 30_001 ]) ~stale:(stale_const true)
    ~refresh:(refresh_const (Ok new_oauth)) ~id:"c1" ();
  (* stale uses first clock read, started uses second. *)
  let s = store_with [ ("c1", "int1", base_oauth) ] in
  run_refresh "refresh.clock-order" s ~timeout_ms:100
    ~clock:(clock_of [ 111; 222; 322 ]) ~stale:(stale_const true)
    ~refresh:(refresh_const (Ok new_oauth)) ~id:"c1" ();

  (* ---- refresh: meanwhile changes ---- *)
  let meanwhile label mutate result =
    let s = store_with [ ("c1", "int1", base_oauth) ] in
    run_refresh label s ~clock:(clock_of [ 0; 0; 10 ])
      ~stale:(stale_const true)
      ~refresh:(fun v ->
        add ("refresh value=" ^ vstr v);
        mutate s;
        result)
      ~id:"c1" ()
  in
  meanwhile "refresh.meanwhile-removed"
    (fun s -> ignore (Credential.remove s "c1"))
    (Ok new_oauth);
  meanwhile "refresh.meanwhile-key"
    (fun s -> ignore (Credential.update s "c1" ~value:(key "k9") ()))
    (Ok new_oauth);
  meanwhile "refresh.meanwhile-external"
    (fun s -> ignore (Credential.update s "c1" ~value:(external_v ()) ()))
    (Ok new_oauth);
  meanwhile "refresh.meanwhile-access"
    (fun s ->
      ignore
        (Credential.update s "c1"
           ~value:(oauth ~access:"aX" ~refresh:"r1" ~expires:1000 ()) ()))
    (Ok new_oauth);
  meanwhile "refresh.meanwhile-refresh"
    (fun s ->
      ignore
        (Credential.update s "c1"
           ~value:(oauth ~access:"a1" ~refresh:"rX" ~expires:1000 ()) ()))
    (Ok new_oauth);
  meanwhile "refresh.meanwhile-expires-only"
    (fun s ->
      ignore
        (Credential.update s "c1"
           ~value:(oauth ~access:"a1" ~refresh:"r1" ~expires:9999 ()) ()))
    (Ok new_oauth);
  meanwhile "refresh.meanwhile-method-meta"
    (fun s ->
      ignore
        (Credential.update s "c1"
           ~value:
             (oauth ~method_id:"mX"
                ~metadata:[ ("x", Json.String "y") ]
                ~access:"a1" ~refresh:"r1" ~expires:1000 ())
           ()))
    (Ok new_oauth);
  (* integration/label changed meanwhile (poke rows: simulates a
     DB row change): update writes value only, on_updated gets the
     ORIGINAL entry's integration_id. *)
  meanwhile "refresh.meanwhile-integration-empty-token"
    (fun s ->
      s.Credential.rows <-
        List.map
          (fun (row : Credential.stored) ->
            {
              row with
              entry =
                {
                  row.entry with
                  integration_id = "intX";
                  label = "labX";
                };
            })
          s.Credential.rows)
    (Ok (oauth ~access:"" ~refresh:"" ~expires:0 ()));

  (* ---- refresh: empty-token on_updated matrix ---- *)
  let empty_case label current result =
    let s = store_with [ ("c1", "int1", current) ] in
    run_refresh label s ~clock:(clock_of [ 0; 0; 10 ])
      ~stale:(stale_const true) ~refresh:(refresh_const (Ok result)) ~id:"c1" ()
  in
  empty_case "refresh.empty.both-was-nonempty" base_oauth
    (oauth ~access:"" ~refresh:"" ~expires:0 ());
  empty_case "refresh.empty.was-both-empty"
    (oauth ~access:"" ~refresh:"" ~expires:1000 ())
    (oauth ~access:"" ~refresh:"" ~expires:0 ());
  empty_case "refresh.empty.was-access-only"
    (oauth ~access:"a1" ~refresh:"" ~expires:1000 ())
    (oauth ~access:"" ~refresh:"" ~expires:0 ());
  empty_case "refresh.empty.was-refresh-only"
    (oauth ~access:"" ~refresh:"r1" ~expires:1000 ())
    (oauth ~access:"" ~refresh:"" ~expires:0 ());
  empty_case "refresh.empty.new-refresh-nonempty" base_oauth
    (oauth ~access:"" ~refresh:"r2" ~expires:0 ());
  empty_case "refresh.empty.new-access-nonempty" base_oauth
    (oauth ~access:"a2" ~refresh:"" ~expires:0 ());
  empty_case "refresh.new-key" base_oauth (key "k2");
  empty_case "refresh.new-external" base_oauth (external_v ());
  (* on_updated observes the already-updated store. *)
  let s = store_with [ ("c1", "int1", base_oauth) ] in
  run_refresh "refresh.on-updated-sees-new" s ~clock:(clock_of [ 0; 0; 10 ])
    ~stale:(stale_const true)
    ~refresh:
      (refresh_const (Ok (oauth ~access:"" ~refresh:"" ~expires:0 ())))
    ~on_updated:(fun ~integration_id ~credential_id ->
      add
        (Printf.sprintf "on_updated integration=%s credential=%s store=%s"
           integration_id credential_id
           (match Credential.get s credential_id with
           | Some e -> estr e
           | None -> "none")))
    ~id:"c1" ();

  (* ---- refresh: exceptions propagate, pending cleared ---- *)
  let exc_case label ~clock ~stale ~refresh ?on_updated () =
    let s = store_with [ ("c1", "int1", base_oauth) ] in
    run_refresh label s ~clock ~stale ~refresh ?on_updated ~id:"c1" ();
    (* retry same id: pending must be cleared *)
    run_refresh (label ^ ".retry") s ~clock:(clock_of [ 0 ])
      ~stale:(stale_const false) ~refresh:(refresh_const (Ok new_oauth))
      ~id:"c1" ()
  in
  exc_case "refresh.exc.stale" ~clock:(clock_of [ 0 ])
    ~stale:(fun _ _ -> failwith "stale-boom")
    ~refresh:(refresh_const (Ok new_oauth)) ();
  exc_case "refresh.exc.refresh" ~clock:(clock_of [ 0; 0 ])
    ~stale:(stale_const true)
    ~refresh:(fun _ -> failwith "refresh-boom") ();
  exc_case "refresh.exc.clock-stale" ~clock:(fun () -> failwith "clock-boom")
    ~stale:(stale_const true) ~refresh:(refresh_const (Ok new_oauth)) ();
  let clock_calls = ref 0 in
  exc_case "refresh.exc.clock-started"
    ~clock:(fun () ->
      incr clock_calls;
      if !clock_calls = 1 then 0 else failwith "clock-boom2")
    ~stale:(stale_const true) ~refresh:(refresh_const (Ok new_oauth)) ();
  let clock_calls = ref 0 in
  exc_case "refresh.exc.clock-after"
    ~clock:(fun () ->
      incr clock_calls;
      if !clock_calls <= 2 then 0 else failwith "clock-boom3")
    ~stale:(stale_const true) ~refresh:(refresh_const (Ok new_oauth)) ();
  exc_case "refresh.exc.on-updated" ~clock:(clock_of [ 0; 0; 10 ])
    ~stale:(stale_const true)
    ~refresh:
      (refresh_const (Ok (oauth ~access:"" ~refresh:"" ~expires:0 ())))
    ~on_updated:(fun ~integration_id:_ ~credential_id:_ ->
      failwith "updated-boom")
    ();
  (* lock_dir error: pending cleared, stale/refresh not called *)
  let s = store_with [ ("c1", "int1", base_oauth) ] in
  run_refresh "refresh.lock-error" s
    ~lock_dir:"/tmp/oauth_refresh_no_such_dir_xyz" ~clock:(clock_of [])
    ~stale:(stale_const true) ~refresh:(refresh_const (Ok new_oauth)) ~id:"c1" ();
  run_refresh "refresh.lock-error.retry" s ~clock:(clock_of [ 0 ])
    ~stale:(stale_const false) ~refresh:(refresh_const (Ok new_oauth)) ~id:"c1" ();
  let s = store_with [ ("c1", "int1", base_oauth) ] in
  run_refresh "refresh.lock-ok" s ~lock_dir:dir ~clock:(clock_of [ 0; 0; 10 ])
    ~stale:(stale_const true) ~refresh:(refresh_const (Ok new_oauth)) ~id:"c1" ();

  (* ---- refresh: pending reentrancy ---- *)
  let s =
    store_with
      [ ("c1", "int1", base_oauth); ("c2", "int1", base_oauth) ]
  in
  run_refresh "refresh.reenter-same" s ~clock:(clock_of [ 0; 0; 10 ])
    ~stale:(stale_const true)
    ~refresh:(fun v ->
      add ("refresh value=" ^ vstr v);
      let inner =
        Oauth_refresh.refresh s ~now_ms:(clock_of [])
          ~on_updated:on_updated_log ~id:"c1" ~stale:(stale_const true)
          ~refresh:(refresh_const (Ok new_oauth)) ()
      in
      add ("inner=" ^ refresh_result_str inner);
      Ok new_oauth)
    ~id:"c1" ();
  dump "refresh.reenter-same.c2" s "c2";
  let s =
    store_with
      [ ("c1", "int1", base_oauth); ("c2", "int1", base_oauth) ]
  in
  run_refresh "refresh.reenter-other" s ~clock:(clock_of [ 0; 0; 10 ])
    ~stale:(stale_const true)
    ~refresh:(fun v ->
      add ("refresh value=" ^ vstr v);
      let inner =
        Oauth_refresh.refresh s ~now_ms:(clock_of [ 0; 0; 10 ])
          ~on_updated:on_updated_log ~id:"c2" ~stale:(stale_const true)
          ~refresh:
            (refresh_const
               (Ok (oauth ~access:"aC2" ~refresh:"rC2" ~expires:3000 ())))
          ()
      in
      add ("inner=" ^ refresh_result_str inner);
      Ok new_oauth)
    ~id:"c1" ();
  dump "refresh.reenter-other.c2" s "c2";
  (* reenter during stale and during on_updated: still pending *)
  let s = store_with [ ("c1", "int1", base_oauth) ] in
  run_refresh "refresh.reenter-in-stale" s ~clock:(clock_of [ 0; 0; 10 ])
    ~stale:(fun v now ->
      add (Printf.sprintf "stale now=%d value=%s" now (vstr v));
      let inner =
        Oauth_refresh.refresh s ~now_ms:(clock_of [])
          ~on_updated:on_updated_log ~id:"c1" ~stale:(stale_const true)
          ~refresh:(refresh_const (Ok new_oauth)) ()
      in
      add ("inner=" ^ refresh_result_str inner);
      true)
    ~refresh:(refresh_const (Ok new_oauth)) ~id:"c1" ();
  let s = store_with [ ("c1", "int1", base_oauth) ] in
  run_refresh "refresh.reenter-in-on-updated" s ~clock:(clock_of [ 0; 0; 10 ])
    ~stale:(stale_const true)
    ~refresh:
      (refresh_const (Ok (oauth ~access:"" ~refresh:"" ~expires:0 ())))
    ~on_updated:(fun ~integration_id ~credential_id ->
      add
        (Printf.sprintf "on_updated integration=%s credential=%s"
           integration_id credential_id);
      let inner =
        Oauth_refresh.refresh s ~now_ms:(clock_of [])
          ~on_updated:on_updated_log ~id:"c1" ~stale:(stale_const true)
          ~refresh:(refresh_const (Ok new_oauth)) ()
      in
      add ("inner=" ^ refresh_result_str inner))
    ~id:"c1" ();
  (* outcome_value *)
  let ov label o =
    p ("outcome_value." ^ label)
      (match Oauth_refresh.outcome_value o with
      | None -> "none"
      | Some v -> "some " ^ vstr v)
  in
  ov "refreshed" (Oauth_refresh.Refreshed new_oauth);
  ov "already" (Oauth_refresh.Already_refreshed new_oauth);
  ov "discarded" (Oauth_refresh.Discarded_changed new_oauth);
  ov "gone" Oauth_refresh.Gone;

  (* ---- parse_token_response / is_invalid_grant ---- *)
  let tok_str = function
    | Ok (t : Oauth_refresh.token_response) ->
        Printf.sprintf "ok access=%s refresh=%s expires=%s scope=%s"
          t.access_token t.refresh_token
          (match t.expires_in with None -> "-" | Some n -> string_of_int n)
          (match t.scope with None -> "-" | Some s -> s)
    | Error m -> "error " ^ m
  in
  let parse_cases =
    [
      ("full", {|{"access_token":"A","refresh_token":"R","expires_in":3600,"scope":"read write","extra":1}|});
      ("minimal", {|{"access_token":"A","refresh_token":"R"}|});
      ("empty-tokens", {|{"access_token":"","refresh_token":""}|});
      ("missing-access", {|{"refresh_token":"R"}|});
      ("missing-refresh", {|{"access_token":"A"}|});
      ("access-number", {|{"access_token":1,"refresh_token":"R"}|});
      ("access-null", {|{"access_token":null,"refresh_token":"R"}|});
      ("refresh-bool", {|{"access_token":"A","refresh_token":true}|});
      ("not-json", "hello");
      ("empty", "");
      ("array", {|[{"access_token":"A"}]|});
      ("string", {|"access_token"|});
      ("null", "null");
      ("number", "42");
      ("dup-first", {|{"access_token":"A1","access_token":"A2","refresh_token":"R"}|});
      ("jsonc", "{/*c*/\"access_token\":\"A\",\"refresh_token\":\"R\",}");
      ("trailing", {|{"access_token":"A","refresh_token":"R"} x|});
      ("expires-float-int", {|{"access_token":"A","refresh_token":"R","expires_in":3600.0}|});
      ("expires-float-frac", {|{"access_token":"A","refresh_token":"R","expires_in":3600.5}|});
      ("expires-string", {|{"access_token":"A","refresh_token":"R","expires_in":"3600"}|});
      ("expires-null", {|{"access_token":"A","refresh_token":"R","expires_in":null}|});
      ("expires-bool", {|{"access_token":"A","refresh_token":"R","expires_in":true}|});
      ("expires-neg", {|{"access_token":"A","refresh_token":"R","expires_in":-5}|});
      ("expires-zero", {|{"access_token":"A","refresh_token":"R","expires_in":0}|});
      ("expires-exp", {|{"access_token":"A","refresh_token":"R","expires_in":1e3}|});
      ("expires-huge", {|{"access_token":"A","refresh_token":"R","expires_in":9007199254740992}|});
      ("expires-huge-ok", {|{"access_token":"A","refresh_token":"R","expires_in":9007199254740991}|});
      ("scope-empty", {|{"access_token":"A","refresh_token":"R","scope":""}|});
      ("scope-number", {|{"access_token":"A","refresh_token":"R","scope":3}|});
      ("unicode", {|{"access_token":"Aé","refresh_token":"R"}|});
    ]
  in
  List.iter
    (fun (label, body) ->
      p ("parse." ^ label) (tok_str (Oauth_refresh.parse_token_response body)))
    parse_cases;
  let grant_cases =
    [
      ("exact", {|{"error":"invalid_grant"}|});
      ("other", {|{"error":"invalid_client"}|});
      ("case", {|{"error":"Invalid_Grant"}|});
      ("non-string", {|{"error":1}|});
      ("nested", {|{"error":{"code":"invalid_grant"}}|});
      ("missing", {|{}|});
      ("not-json", "invalid_grant");
      ("array", {|["invalid_grant"]|});
      ("dup-first-bad", {|{"error":"x","error":"invalid_grant"}|});
      ("dup-first-good", {|{"error":"invalid_grant","error":"x"}|});
      ("jsonc", "{//c\n\"error\":\"invalid_grant\",}");
      ("trailing", {|{"error":"invalid_grant"} x|});
    ]
  in
  List.iter
    (fun (label, body) ->
      pb ("invalid_grant." ^ label) (Oauth_refresh.is_invalid_grant body))
    grant_cases;

  (* ---- form_encode / refresh_request ---- *)
  let form_cases =
    [
      ("empty", []);
      ("simple", [ ("a", "1"); ("b", "2") ]);
      ("unreserved", [ ("AZaz09-_.~", "AZaz09-_.~") ]);
      ("space-plus", [ ("a b", "c+d") ]);
      ("reserved", [ ("&=/?#", "%@!:;,") ]);
      ("empty-parts", [ ("", ""); ("x", "") ]);
      ("dup", [ ("k", "1"); ("k", "2") ]);
      ("controls", [ ("a\nb\tc", "\x01\x7f") ]);
      ("utf8", [ ("caf\xc3\xa9", "\xff\x80") ]);
    ]
  in
  List.iter
    (fun (label, pairs) ->
      p ("form." ^ label) (Oauth_refresh.form_encode pairs))
    form_cases;
  let req_str = function
    | Ok (r : Oauth_refresh.token_request) ->
        Printf.sprintf "ok url=%s ct=%s body=%s" r.url r.content_type r.body
    | Error m -> "error " ^ m
  in
  p "request.oauth"
    (req_str
       (Oauth_refresh.refresh_request ~url:"https://example.test/token"
          ~client_id:"cid 1" base_oauth));
  p "request.resource"
    (req_str
       (Oauth_refresh.refresh_request ~url:"u" ~client_id:"cid"
          ~resource:"api://x y" base_oauth));
  p "request.resource-empty"
    (req_str
       (Oauth_refresh.refresh_request ~url:"u" ~client_id:"cid" ~resource:""
          base_oauth));
  p "request.empty-refresh"
    (req_str
       (Oauth_refresh.refresh_request ~url:"u" ~client_id:"cid"
          (oauth ~access:"a" ~refresh:"" ~expires:0 ())));
  p "request.key"
    (req_str
       (Oauth_refresh.refresh_request ~url:"u" ~client_id:"cid" (key "k")));
  p "request.external"
    (req_str
       (Oauth_refresh.refresh_request ~url:"u" ~client_id:"cid"
          (external_v ())));

  (* ---- apply_token_response ---- *)
  let tokens ?expires_in ?scope () : Oauth_refresh.token_response =
    { access_token = "A2"; refresh_token = "R2"; expires_in; scope }
  in
  let apply_case label ~now_ms current toks =
    p ("apply." ^ label)
      (vstr (Oauth_refresh.apply_token_response ~now_ms current toks))
  in
  apply_case "default-expires" ~now_ms:1_000_000 base_oauth (tokens ());
  apply_case "expires-60" ~now_ms:1_000_000 base_oauth
    (tokens ~expires_in:60 ());
  apply_case "expires-0" ~now_ms:1_000_000 base_oauth
    (tokens ~expires_in:0 ());
  apply_case "expires-neg" ~now_ms:1_000_000 base_oauth
    (tokens ~expires_in:(-5) ());
  apply_case "expires-wrap" ~now_ms:(max_int - 10) base_oauth
    (tokens ~expires_in:3600 ());
  apply_case "expires-mul-wrap" ~now_ms:0 base_oauth
    (tokens ~expires_in:(max_int / 1000 + 1) ());
  let meta_current =
    oauth ~access:"a1" ~refresh:"r1" ~expires:1000
      ~metadata:
        [
          ("keep", Json.String "v");
          ("scopes", Json.Array [ Json.String "old" ]);
          ("keep2", Json.Number "3");
          ("scopes", Json.String "dup");
        ]
      ()
  in
  apply_case "scope-none-keeps-meta" ~now_ms:0 meta_current (tokens ());
  apply_case "scope-replaces" ~now_ms:0 meta_current
    (tokens ~scope:"read  write " ());
  apply_case "scope-empty" ~now_ms:0 meta_current (tokens ~scope:"" ());
  apply_case "scope-spaces" ~now_ms:0 meta_current (tokens ~scope:"   " ());
  apply_case "scope-tab" ~now_ms:0 meta_current
    (tokens ~scope:"a\tb c\nd" ());
  apply_case "scope-no-meta" ~now_ms:0 base_oauth
    (tokens ~scope:"read" ());
  apply_case "scope-empty-meta" ~now_ms:0
    (oauth ~access:"a1" ~refresh:"r1" ~expires:1000 ~metadata:[] ())
    (tokens ~scope:"" ());
  apply_case "key-unchanged" ~now_ms:0 (key "k1")
    (tokens ~expires_in:60 ~scope:"read" ());
  apply_case "external-unchanged" ~now_ms:0 (external_v ())
    (tokens ~expires_in:60 ~scope:"read" ());

  (* ---- refresh_via_endpoint ---- *)
  let endpoint_case label ?resource ?rejected_message ~send ~now_ms current =
    try_show ("endpoint." ^ label) (fun () ->
        match
          Oauth_refresh.refresh_via_endpoint ~url:"https://example.test/token"
            ~client_id:"cid" ?resource ?rejected_message ~send ~now_ms current
        with
        | Ok v -> "ok " ^ vstr v
        | Error m -> "error " ^ m)
  in
  let send_const result (req : Oauth_refresh.token_request) =
    add
      (Printf.sprintf "send url=%s ct=%s body=%s" req.url req.content_type
         req.body);
    result
  in
  endpoint_case "ok-200" ~now_ms:1_000_000 base_oauth
    ~send:
      (send_const
         (Ok (200, {|{"access_token":"A2","refresh_token":"R2","expires_in":60,"scope":"read"}|})));
  endpoint_case "ok-299-default-exp" ~now_ms:0 base_oauth
    ~send:
      (send_const (Ok (299, {|{"access_token":"A2","refresh_token":"R2"}|})));
  endpoint_case "status-199" ~now_ms:0 base_oauth
    ~send:(send_const (Ok (199, {|{"access_token":"A2","refresh_token":"R2"}|})));
  endpoint_case "status-300" ~now_ms:0 base_oauth
    ~send:(send_const (Ok (300, "{}")));
  endpoint_case "status-404" ~now_ms:0 base_oauth
    ~send:(send_const (Ok (404, {|{"error":"not_found"}|})));
  endpoint_case "invalid-grant-default" ~now_ms:0 base_oauth
    ~send:(send_const (Ok (400, {|{"error":"invalid_grant"}|})));
  endpoint_case "invalid-grant-rejected" ~now_ms:0 base_oauth
    ~rejected_message:"please reconnect"
    ~send:(send_const (Ok (400, {|{"error":"invalid_grant"}|})));
  endpoint_case "rejected-ignored-other" ~now_ms:0 base_oauth
    ~rejected_message:"please reconnect"
    ~send:(send_const (Ok (500, {|{"error":"server"}|})));
  endpoint_case "rejected-ignored-2xx-parse" ~now_ms:0 base_oauth
    ~rejected_message:"please reconnect"
    ~send:(send_const (Ok (200, {|{"error":"invalid_grant"}|})));
  endpoint_case "ok-invalid-json" ~now_ms:0 base_oauth
    ~send:(send_const (Ok (200, "nope")));
  endpoint_case "send-error" ~now_ms:0 base_oauth
    ~send:(send_const (Error "network down"));
  endpoint_case "send-raise" ~now_ms:0 base_oauth
    ~send:(fun _ -> failwith "send-boom");
  endpoint_case "non-oauth-no-send" ~now_ms:0 (key "k")
    ~send:(send_const (Ok (200, "{}")));
  endpoint_case "status-0-grant" ~now_ms:0 base_oauth
    ~rejected_message:"reconnect0"
    ~send:(send_const (Ok (0, {|{"error":"invalid_grant"}|})));
  endpoint_case "status-neg" ~now_ms:0 base_oauth
    ~send:(send_const (Ok (-1, "{}")));
  endpoint_case "resource" ~now_ms:0 ~resource:"res" base_oauth
    ~send:
      (send_const (Ok (200, {|{"access_token":"A2","refresh_token":"R2"}|})));

  (* ---- external_token cache ---- *)
  let ext_case label provider ?scope ~now_ms metadata =
    try_show ("external." ^ label) (fun () ->
        match Oauth_refresh.external_token provider ?scope ~now_ms metadata with
        | Ok t -> Printf.sprintf "ok access=%s expires=%d" t.access t.expires
        | Error e -> "auth-error " ^ Oauth_refresh.error_message e)
  in
  let fetch_script = ref [] in
  let fetch metadata =
    add
      ("fetch metadata="
      ^ (match metadata with
        | None -> "none"
        | Some fields -> Json.to_string (Json.Object fields)));
    match !fetch_script with
    | [] -> failwith "fetch-empty"
    | r :: rest ->
        fetch_script := rest;
        r
  in
  let provider =
    Oauth_refresh.external_provider ~method_id:"azure" ~fetch
  in
  p "external.method_id" provider.Oauth_refresh.method_id;
  fetch_script :=
    [ Ok { Oauth_refresh.access = "tok1"; expires = 1_000_000 } ];
  ext_case "first" provider ~now_ms:0 None;
  ext_case "cached" provider ~now_ms:699_999 None;
  (* expires-now == margin exactly: refetch *)
  fetch_script :=
    [ Ok { Oauth_refresh.access = "tok2"; expires = 2_000_000 } ];
  ext_case "margin-eq-refetch" provider ~now_ms:700_000
    (Some [ ("tenant", Json.String "t1") ]);
  ext_case "cached2" provider ~now_ms:700_001 None;
  (* different scope: separate fetch; metadata not in key *)
  fetch_script :=
    [ Ok { Oauth_refresh.access = "tokS"; expires = 2_000_000 } ];
  ext_case "other-scope" provider ~scope:"s1" ~now_ms:700_001 None;
  ext_case "other-scope-cached-meta-diff" provider ~scope:"s1" ~now_ms:700_002
    (Some [ ("tenant", Json.String "other") ]);
  ext_case "default-scope-still" provider ~now_ms:700_002 None;
  (* fetch error: wrapped, not cached *)
  fetch_script := [ Error "cli failed" ];
  ext_case "fetch-error" provider ~scope:"s2" ~now_ms:0 None;
  fetch_script :=
    [ Ok { Oauth_refresh.access = "tok3"; expires = 1_000_000 } ];
  ext_case "fetch-error-retry" provider ~scope:"s2" ~now_ms:0 None;
  (* invalid expiration: <=0 wrapped, not cached *)
  fetch_script :=
    [ Ok { Oauth_refresh.access = "bad"; expires = 0 } ];
  ext_case "expires-0" provider ~scope:"s3" ~now_ms:0 None;
  fetch_script :=
    [ Ok { Oauth_refresh.access = "bad"; expires = -5 } ];
  ext_case "expires-neg" provider ~scope:"s3" ~now_ms:(-1_000_000) None;
  fetch_script :=
    [ Ok { Oauth_refresh.access = "tok4"; expires = 1 } ];
  ext_case "expires-1" provider ~scope:"s3" ~now_ms:(-1_000_000) None;
  ext_case "expires-1-cached" provider ~scope:"s3" ~now_ms:(-1_000_000) None;
  (* already-expired but positive: returned, cached, next refetches *)
  fetch_script :=
    [ Ok { Oauth_refresh.access = "old"; expires = 500 } ];
  ext_case "already-expired" provider ~scope:"s4" ~now_ms:1000 None;
  fetch_script :=
    [ Ok { Oauth_refresh.access = "new"; expires = 2_000_000 } ];
  ext_case "already-expired-refetch" provider ~scope:"s4" ~now_ms:1000 None;
  (* fetch raises: propagates, not cached *)
  let raising_provider =
    Oauth_refresh.external_provider ~method_id:"x"
      ~fetch:(fun _ -> failwith "fetch-boom")
  in
  ext_case "fetch-raise" raising_provider ~now_ms:0 None;
  (* cache subtraction wrap: expires=max_int, now=-1 wraps *)
  fetch_script :=
    [ Ok { Oauth_refresh.access = "tokMax"; expires = max_int } ];
  ext_case "wrap-first" provider ~scope:"s5" ~now_ms:0 None;
  fetch_script :=
    [ Ok { Oauth_refresh.access = "tokMax2"; expires = max_int } ];
  ext_case "wrap-refetch" provider ~scope:"s5" ~now_ms:(-1) None;
  (* record copy shares cache *)
  let provider_copy = { provider with method_id = "azure2" } in
  ext_case "copy-shares-cache" provider_copy ~now_ms:700_002 None;

  (* ---- resolve ---- *)
  let resolve_case label store ?lock_dir ~clock ~refresh_impl ~id () =
    try_show ("resolve." ^ label) (fun () ->
        resolve_result_str
          (Oauth_refresh.resolve store ?lock_dir ~now_ms:clock ~id
             ~refresh_impl ()));
    dump ("resolve." ^ label) store id
  in
  let impl_const result value =
    add ("refresh_impl value=" ^ vstr value);
    result
  in
  let s = store_with [] in
  resolve_case "missing" s ~clock:(clock_of [])
    ~refresh_impl:(Some (impl_const (Ok new_oauth))) ~id:"nope" ();
  let s = store_with [ ("c1", "int1", key "k1") ] in
  resolve_case "key" s ~clock:(clock_of [])
    ~refresh_impl:(Some (impl_const (Ok new_oauth))) ~id:"c1" ();
  let s = store_with [ ("c1", "int1", external_v ()) ] in
  resolve_case "external" s ~clock:(clock_of [])
    ~refresh_impl:(Some (impl_const (Ok new_oauth))) ~id:"c1" ();
  (* OAuth: clock read even with no refresh_impl / not expiring *)
  let s =
    store_with
      [ ("c1", "int1", oauth ~access:"a1" ~refresh:"r1" ~expires:10_000_000 ()) ]
  in
  resolve_case "oauth-no-impl-expiring" s ~clock:(clock_of [ 9_900_000 ])
    ~refresh_impl:None ~id:"c1" ();
  let s =
    store_with
      [ ("c1", "int1", oauth ~access:"a1" ~refresh:"r1" ~expires:10_000_000 ()) ]
  in
  resolve_case "oauth-not-expiring" s ~clock:(clock_of [ 0 ])
    ~refresh_impl:(Some (impl_const (Ok new_oauth))) ~id:"c1" ();
  let s =
    store_with
      [ ("c1", "int1", oauth ~access:"a1" ~refresh:"r1" ~expires:0 ()) ]
  in
  resolve_case "oauth-expires0" s ~clock:(clock_of [ max_int ])
    ~refresh_impl:(Some (impl_const (Ok new_oauth))) ~id:"c1" ();
  (* expiring under injected clock AND real clock (expires=1000):
     refresh runs; note resolve does not pass now_ms into refresh,
     whose stale/timeout use the real clock. *)
  let s = store_with [ ("c1", "int1", base_oauth) ] in
  resolve_case "oauth-refresh-ok" s ~clock:(clock_of [ 900_000 ])
    ~refresh_impl:(Some (impl_const (Ok new_oauth))) ~id:"c1" ();
  let s = store_with [ ("c1", "int1", base_oauth) ] in
  resolve_case "oauth-refresh-error" s ~clock:(clock_of [ 900_000 ])
    ~refresh_impl:(Some (impl_const (Error "nope-impl"))) ~id:"c1" ();
  let s = store_with [ ("c1", "int1", base_oauth) ] in
  resolve_case "oauth-refresh-raise" s ~clock:(clock_of [ 900_000 ])
    ~refresh_impl:(Some (fun _ -> failwith "impl-boom")) ~id:"c1" ();
  (* expiring only under injected far-future clock: refresh's
     stale re-check uses real clock -> Already_refreshed, impl
     never called. *)
  let far =
    oauth ~access:"a1" ~refresh:"r1" ~expires:9_999_999_999_999 ()
  in
  let s = store_with [ ("c1", "int1", far) ] in
  resolve_case "oauth-injected-future-already" s
    ~clock:(clock_of [ 9_999_999_999_999 ])
    ~refresh_impl:(Some (impl_const (Ok new_oauth))) ~id:"c1" ();
  (* meanwhile removed / changed during resolve refresh *)
  let s = store_with [ ("c1", "int1", base_oauth) ] in
  resolve_case "oauth-meanwhile-removed" s ~clock:(clock_of [ 900_000 ])
    ~refresh_impl:
      (Some
         (fun v ->
           add ("refresh_impl value=" ^ vstr v);
           ignore (Credential.remove s "c1");
           Ok new_oauth))
    ~id:"c1" ();
  let s = store_with [ ("c1", "int1", base_oauth) ] in
  resolve_case "oauth-meanwhile-changed" s ~clock:(clock_of [ 900_000 ])
    ~refresh_impl:
      (Some
         (fun v ->
           add ("refresh_impl value=" ^ vstr v);
           ignore
             (Credential.update s "c1"
                ~value:(oauth ~access:"aX" ~refresh:"r1" ~expires:1000 ())
                ());
           Ok new_oauth))
    ~id:"c1" ();
  (* clock raises: OAuth only *)
  let s = store_with [ ("c1", "int1", base_oauth) ] in
  resolve_case "oauth-clock-raise" s
    ~clock:(fun () -> failwith "resolve-clock-boom")
    ~refresh_impl:(Some (impl_const (Ok new_oauth))) ~id:"c1" ();
  let s = store_with [ ("c1", "int1", key "k1") ] in
  resolve_case "key-clock-raise-not-called" s
    ~clock:(fun () -> failwith "resolve-clock-boom")
    ~refresh_impl:(Some (impl_const (Ok new_oauth))) ~id:"c1" ();
  (* lock_dir passed through *)
  let s = store_with [ ("c1", "int1", base_oauth) ] in
  resolve_case "oauth-lock-error" s
    ~lock_dir:"/tmp/oauth_refresh_no_such_dir_xyz" ~clock:(clock_of [ 900_000 ])
    ~refresh_impl:(Some (impl_const (Ok new_oauth))) ~id:"c1" ();
  let s = store_with [ ("c1", "int1", base_oauth) ] in
  resolve_case "oauth-lock-ok" s ~lock_dir:dir ~clock:(clock_of [ 900_000 ])
    ~refresh_impl:(Some (impl_const (Ok new_oauth))) ~id:"c1" ();
  (* resolve inside outer refresh, same id: already in progress *)
  let s = store_with [ ("c1", "int1", base_oauth) ] in
  run_refresh "resolve.reenter-same-outer" s ~clock:(clock_of [ 0; 0; 10 ])
    ~stale:(stale_const true)
    ~refresh:(fun v ->
      add ("refresh value=" ^ vstr v);
      let inner =
        Oauth_refresh.resolve s ~now_ms:(clock_of [ 900_000 ]) ~id:"c1"
          ~refresh_impl:(Some (impl_const (Ok new_oauth))) ()
      in
      add ("inner-resolve=" ^ resolve_result_str inner);
      Ok new_oauth)
    ~id:"c1" ();
  print_endline "probe_oauth_refresh done"
