(* Differential scenario: oauth_refresh (slice 25).
   Mirror of oauth_refresh_rattle.inc, line for line.
   Assumes p/pi/pb helpers and Oauth_refresh / Credential /
   Json modules (oauth_refresh.ml, credential.ml, json.ml
   verbatim; message.ml is oauth_refresh_dep_message.ml).
   File locks are real under /tmp/oauth_refresh_diff_lock;
   the Rattle fake host models the same observable lock
   file existence and the same Unix_error text for the
   nonexistent directory. Resolve's default clock is the
   real clock here and a silent scripted clock there;
   scenarios use expires values whose expiring outcome is
   the same under both. *)
let oauth_log : string list ref = ref []
let oauth_add s = oauth_log := !oauth_log @ [ s ]

let oauth_flush label =
  List.iter (fun s -> p (label ^ ".log") s) !oauth_log;
  oauth_log := []

let oauth_try label f =
  (match f () with
  | v -> p label v
  | exception Failure m -> p label ("raised Failure " ^ m)
  | exception exn -> p label ("raised " ^ Printexc.to_string exn));
  oauth_flush label

let oauth_oauth ?(method_id = "m1") ?metadata ~access ~refresh ~expires () :
    Credential.value =
  Credential.OAuth { method_id; refresh; access; expires; metadata }

let oauth_key k : Credential.value = Credential.Key { key = k; metadata = None }

let oauth_external () : Credential.value =
  Credential.External { method_id = "ext1"; metadata = None }

let oauth_vstr v = Credential.value_to_string v

let oauth_outcome_str = function
  | Oauth_refresh.Refreshed v -> "refreshed " ^ oauth_vstr v
  | Oauth_refresh.Already_refreshed v -> "already " ^ oauth_vstr v
  | Oauth_refresh.Discarded_changed v -> "discarded " ^ oauth_vstr v
  | Oauth_refresh.Gone -> "gone"

let oauth_refresh_result_str = function
  | Ok o -> "ok " ^ oauth_outcome_str o
  | Error e -> "auth-error " ^ Oauth_refresh.error_message e

let oauth_resolve_result_str = function
  | Ok None -> "ok none"
  | Ok (Some v) -> "ok some " ^ oauth_vstr v
  | Error e -> "auth-error " ^ Oauth_refresh.error_message e

let oauth_store_with rows =
  let store = Credential.create_store () in
  List.iter
    (fun (id, integration_id, value) ->
      ignore (Credential.create store ~id ~integration_id value))
    rows;
  store

let oauth_dump label store id =
  match Credential.get store id with
  | None -> p (label ^ ".store") "none"
  | Some e -> p (label ^ ".store") (Credential.entry_to_string e)

let oauth_clock_of queue =
  let q = ref queue in
  fun () ->
    match !q with
    | [] -> failwith "clock-empty"
    | v :: rest ->
        q := rest;
        oauth_add (Printf.sprintf "now->%d" v);
        v

let oauth_value_short = function
  | Credential.OAuth { access; refresh; expires; _ } ->
      Printf.sprintf "oauth access=%s refresh=%s expires=%d" access refresh
        expires
  | Credential.Key { key; _ } -> "key " ^ key
  | Credential.External { method_id; _ } -> "external " ^ method_id

let oauth_stale_const b value now =
  oauth_add
    (Printf.sprintf "stale now=%d value=%s -> %b" now
       (oauth_value_short value) b);
  b

let oauth_refresh_const result value =
  oauth_add ("refresh value=" ^ oauth_value_short value);
  result

let oauth_on_updated ~integration_id ~credential_id =
  oauth_add
    (Printf.sprintf "on_updated integration=%s credential=%s" integration_id
       credential_id)

let oauth_run_refresh label store ?lock_dir ?timeout_ms ~clock ~stale ~refresh
    ?(on_updated = oauth_on_updated) ~id () =
  oauth_try label (fun () ->
      oauth_refresh_result_str
        (Oauth_refresh.refresh store ?lock_dir ?timeout_ms ~now_ms:clock
           ~on_updated ~id ~stale ~refresh ()));
  oauth_dump label store id

let oauth_lock_dir = "/tmp/oauth_refresh_diff_lock"
let oauth_no_dir = "/tmp/oauth_refresh_no_such_dir_xyz"

let oauth_refresh_run () =
  (try Unix.mkdir oauth_lock_dir 0o755
   with Unix.Unix_error (Unix.EEXIST, _, _) -> ());
  pi "oauth.const.margin" Oauth_refresh.default_margin_ms;
  pi "oauth.const.timeout" Oauth_refresh.refresh_timeout_ms;
  p "oauth.error.message"
    (Oauth_refresh.error_message (Oauth_refresh.Authorization_error "boom"));
  let base = oauth_oauth ~access:"a1" ~refresh:"r1" ~expires:1000 () in
  let newv = oauth_oauth ~access:"a2" ~refresh:"r2" ~expires:2000 () in
  let exp_cases =
    [
      ("exp0", oauth_oauth ~access:"a" ~refresh:"r" ~expires:0 (), max_int, None);
      ("at-margin", oauth_oauth ~access:"a" ~refresh:"r" ~expires:1_300_000 (), 1_000_000, None);
      ("past-margin", oauth_oauth ~access:"a" ~refresh:"r" ~expires:1_300_001 (), 1_000_000, None);
      ("negative", oauth_oauth ~access:"a" ~refresh:"r" ~expires:(-5) (), 0, None);
      ("margin0", oauth_oauth ~access:"a" ~refresh:"r" ~expires:101 (), 100, Some 0);
      ("wrap", oauth_oauth ~access:"a" ~refresh:"r" ~expires:100 (), max_int - 10, Some 100);
      ("key", oauth_key "k", max_int, None);
      ("external", oauth_external (), max_int, None);
    ]
  in
  List.iter
    (fun (label, v, now, margin) ->
      pb ("oauth.expiring." ^ label)
        (match margin with
        | None -> Oauth_refresh.expiring ~now_ms:now v
        | Some m -> Oauth_refresh.expiring ~margin_ms:m ~now_ms:now v))
    exp_cases;
  List.iter
    (fun (label, id) ->
      p ("oauth.lock_filename." ^ label) (Oauth_refresh.lock_filename id))
    [ ("plain", "cred_ABC-123_x.y"); ("empty", ""); ("slash", "a/b\\c d:e");
      ("unicode", "caf\xc3\xa9\xff") ];
  (* with_file_lock direct *)
  oauth_try "oauth.lock.none" (fun () ->
      Oauth_refresh.with_file_lock None "id1" (fun () -> "ran"));
  oauth_try "oauth.lock.none-raise" (fun () ->
      Oauth_refresh.with_file_lock None "id1" (fun () -> failwith "inside"));
  let lockpath =
    Filename.concat oauth_lock_dir (Oauth_refresh.lock_filename "a/b")
  in
  (try Unix.unlink lockpath with _ -> ());
  oauth_try "oauth.lock.some" (fun () ->
      let r =
        Oauth_refresh.with_file_lock (Some oauth_lock_dir) "a/b" (fun () ->
            oauth_add
              (Printf.sprintf "inside exists=%b" (Sys.file_exists lockpath));
            "ran")
      in
      oauth_add (Printf.sprintf "after exists=%b" (Sys.file_exists lockpath));
      r);
  oauth_try "oauth.lock.some-raise-retry" (fun () ->
      (try
         ignore
           (Oauth_refresh.with_file_lock (Some oauth_lock_dir) "a/b"
              (fun () -> failwith "inside-some"))
       with Failure m -> oauth_add ("caught " ^ m));
      Oauth_refresh.with_file_lock (Some oauth_lock_dir) "a/b" (fun () ->
          "retry-ran"));
  oauth_try "oauth.lock.nested-same-file" (fun () ->
      Oauth_refresh.with_file_lock (Some oauth_lock_dir) "a/b" (fun () ->
          let inner =
            Oauth_refresh.with_file_lock (Some oauth_lock_dir) "a_b" (fun () ->
                "inner")
          in
          oauth_add ("inner=" ^ inner);
          "outer"));
  oauth_try "oauth.lock.nonexistent" (fun () ->
      Oauth_refresh.with_file_lock (Some oauth_no_dir) "id1" (fun () -> "ran"));
  (* refresh basic *)
  let s = oauth_store_with [] in
  oauth_run_refresh "oauth.refresh.missing" s ~clock:(oauth_clock_of [])
    ~stale:(oauth_stale_const true) ~refresh:(oauth_refresh_const (Ok newv))
    ~id:"nope" ();
  let s = oauth_store_with [ ("c1", "int1", oauth_key "k1") ] in
  oauth_run_refresh "oauth.refresh.key" s ~clock:(oauth_clock_of [])
    ~stale:(oauth_stale_const true) ~refresh:(oauth_refresh_const (Ok newv))
    ~id:"c1" ();
  let s = oauth_store_with [ ("c1", "int1", oauth_external ()) ] in
  oauth_run_refresh "oauth.refresh.external" s ~clock:(oauth_clock_of [])
    ~stale:(oauth_stale_const true) ~refresh:(oauth_refresh_const (Ok newv))
    ~id:"c1" ();
  let s = oauth_store_with [ ("c1", "int1", base) ] in
  oauth_run_refresh "oauth.refresh.not-stale" s ~clock:(oauth_clock_of [ 500 ])
    ~stale:(oauth_stale_const false) ~refresh:(oauth_refresh_const (Ok newv))
    ~id:"c1" ();
  let s = oauth_store_with [ ("c1", "int1", base) ] in
  oauth_run_refresh "oauth.refresh.ok" s
    ~clock:(oauth_clock_of [ 500; 600; 700 ]) ~stale:(oauth_stale_const true)
    ~refresh:(oauth_refresh_const (Ok newv)) ~id:"c1" ();
  let s = oauth_store_with [ ("c1", "int1", base) ] in
  oauth_run_refresh "oauth.refresh.error" s
    ~clock:(oauth_clock_of [ 500; 600; 999_999 ])
    ~stale:(oauth_stale_const true)
    ~refresh:(oauth_refresh_const (Error "provider said no")) ~id:"c1" ();
  let s = oauth_store_with [ ("c1", "int1", base) ] in
  oauth_run_refresh "oauth.refresh.timeout-eq" s ~timeout_ms:1000
    ~clock:(oauth_clock_of [ 0; 100; 1100 ]) ~stale:(oauth_stale_const true)
    ~refresh:(oauth_refresh_const (Ok newv)) ~id:"c1" ();
  let s = oauth_store_with [ ("c1", "int1", base) ] in
  oauth_run_refresh "oauth.refresh.timeout-over" s ~timeout_ms:1500
    ~clock:(oauth_clock_of [ 0; 100; 1601 ]) ~stale:(oauth_stale_const true)
    ~refresh:(oauth_refresh_const (Ok newv)) ~id:"c1" ();
  let s = oauth_store_with [ ("c1", "int1", base) ] in
  oauth_run_refresh "oauth.refresh.timeout-999" s ~timeout_ms:999
    ~clock:(oauth_clock_of [ 0; 0; 1000 ]) ~stale:(oauth_stale_const true)
    ~refresh:(oauth_refresh_const (Ok newv)) ~id:"c1" ();
  let s = oauth_store_with [ ("c1", "int1", base) ] in
  oauth_run_refresh "oauth.refresh.timeout-neg" s ~timeout_ms:(-1500)
    ~clock:(oauth_clock_of [ 0; 100; 90 ]) ~stale:(oauth_stale_const true)
    ~refresh:(oauth_refresh_const (Ok newv)) ~id:"c1" ();
  (* meanwhile changes *)
  let meanwhile label mutate result =
    let s = oauth_store_with [ ("c1", "int1", base) ] in
    oauth_run_refresh label s ~clock:(oauth_clock_of [ 0; 0; 10 ])
      ~stale:(oauth_stale_const true)
      ~refresh:(fun v ->
        oauth_add ("refresh value=" ^ oauth_value_short v);
        mutate s;
        result)
      ~id:"c1" ()
  in
  meanwhile "oauth.refresh.meanwhile-removed"
    (fun s -> ignore (Credential.remove s "c1")) (Ok newv);
  meanwhile "oauth.refresh.meanwhile-key"
    (fun s -> ignore (Credential.update s "c1" ~value:(oauth_key "k9") ()))
    (Ok newv);
  meanwhile "oauth.refresh.meanwhile-access"
    (fun s ->
      ignore
        (Credential.update s "c1"
           ~value:(oauth_oauth ~access:"aX" ~refresh:"r1" ~expires:1000 ())
           ()))
    (Ok newv);
  meanwhile "oauth.refresh.meanwhile-refresh"
    (fun s ->
      ignore
        (Credential.update s "c1"
           ~value:(oauth_oauth ~access:"a1" ~refresh:"rX" ~expires:1000 ())
           ()))
    (Ok newv);
  meanwhile "oauth.refresh.meanwhile-expires-only"
    (fun s ->
      ignore
        (Credential.update s "c1"
           ~value:(oauth_oauth ~access:"a1" ~refresh:"r1" ~expires:9999 ())
           ()))
    (Ok newv);
  meanwhile "oauth.refresh.meanwhile-integration-empty"
    (fun s ->
      s.Credential.rows <-
        List.map
          (fun (row : Credential.stored) ->
            { row with
              entry =
                { row.entry with integration_id = "intX"; label = "labX" } })
          s.Credential.rows)
    (Ok (oauth_oauth ~access:"" ~refresh:"" ~expires:0 ()));
  (* empty-token matrix *)
  let empty_case label current result =
    let s = oauth_store_with [ ("c1", "int1", current) ] in
    oauth_run_refresh label s ~clock:(oauth_clock_of [ 0; 0; 10 ])
      ~stale:(oauth_stale_const true)
      ~refresh:(oauth_refresh_const (Ok result)) ~id:"c1" ()
  in
  empty_case "oauth.refresh.empty.was-nonempty" base
    (oauth_oauth ~access:"" ~refresh:"" ~expires:0 ());
  empty_case "oauth.refresh.empty.was-empty"
    (oauth_oauth ~access:"" ~refresh:"" ~expires:1000 ())
    (oauth_oauth ~access:"" ~refresh:"" ~expires:0 ());
  empty_case "oauth.refresh.empty.was-access-only"
    (oauth_oauth ~access:"a1" ~refresh:"" ~expires:1000 ())
    (oauth_oauth ~access:"" ~refresh:"" ~expires:0 ());
  empty_case "oauth.refresh.empty.new-refresh" base
    (oauth_oauth ~access:"" ~refresh:"r2" ~expires:0 ());
  empty_case "oauth.refresh.new-key" base (oauth_key "k2");
  (* exceptions propagate, pending cleared *)
  let exc_case label ~clock ~stale ~refresh ?on_updated () =
    let s = oauth_store_with [ ("c1", "int1", base) ] in
    oauth_run_refresh label s ~clock ~stale ~refresh ?on_updated ~id:"c1" ();
    oauth_run_refresh (label ^ ".retry") s ~clock:(oauth_clock_of [ 0 ])
      ~stale:(oauth_stale_const false) ~refresh:(oauth_refresh_const (Ok newv))
      ~id:"c1" ()
  in
  exc_case "oauth.refresh.exc.stale" ~clock:(oauth_clock_of [ 0 ])
    ~stale:(fun _ _ -> failwith "stale-boom")
    ~refresh:(oauth_refresh_const (Ok newv)) ();
  exc_case "oauth.refresh.exc.refresh" ~clock:(oauth_clock_of [ 0; 0 ])
    ~stale:(oauth_stale_const true) ~refresh:(fun _ -> failwith "refresh-boom")
    ();
  exc_case "oauth.refresh.exc.clock" ~clock:(fun () -> failwith "clock-boom")
    ~stale:(oauth_stale_const true) ~refresh:(oauth_refresh_const (Ok newv))
    ();
  exc_case "oauth.refresh.exc.on-updated" ~clock:(oauth_clock_of [ 0; 0; 10 ])
    ~stale:(oauth_stale_const true)
    ~refresh:
      (oauth_refresh_const (Ok (oauth_oauth ~access:"" ~refresh:"" ~expires:0 ())))
    ~on_updated:(fun ~integration_id:_ ~credential_id:_ ->
      failwith "updated-boom")
    ();
  let s = oauth_store_with [ ("c1", "int1", base) ] in
  oauth_run_refresh "oauth.refresh.lock-error" s ~lock_dir:oauth_no_dir
    ~clock:(oauth_clock_of []) ~stale:(oauth_stale_const true)
    ~refresh:(oauth_refresh_const (Ok newv)) ~id:"c1" ();
  oauth_run_refresh "oauth.refresh.lock-error.retry" s
    ~clock:(oauth_clock_of [ 0 ]) ~stale:(oauth_stale_const false)
    ~refresh:(oauth_refresh_const (Ok newv)) ~id:"c1" ();
  let s = oauth_store_with [ ("c1", "int1", base) ] in
  oauth_run_refresh "oauth.refresh.lock-ok" s ~lock_dir:oauth_lock_dir
    ~clock:(oauth_clock_of [ 0; 0; 10 ]) ~stale:(oauth_stale_const true)
    ~refresh:(oauth_refresh_const (Ok newv)) ~id:"c1" ();
  pb "oauth.refresh.lock-ok.file-exists"
    (Sys.file_exists
       (Filename.concat oauth_lock_dir (Oauth_refresh.lock_filename "c1")));
  (* pending reentrancy *)
  let s = oauth_store_with [ ("c1", "int1", base); ("c2", "int1", base) ] in
  oauth_run_refresh "oauth.refresh.reenter-same" s
    ~clock:(oauth_clock_of [ 0; 0; 10 ]) ~stale:(oauth_stale_const true)
    ~refresh:(fun v ->
      oauth_add ("refresh value=" ^ oauth_value_short v);
      let inner =
        Oauth_refresh.refresh s ~now_ms:(oauth_clock_of [])
          ~on_updated:oauth_on_updated ~id:"c1"
          ~stale:(oauth_stale_const true)
          ~refresh:(oauth_refresh_const (Ok newv)) ()
      in
      oauth_add ("inner=" ^ oauth_refresh_result_str inner);
      Ok newv)
    ~id:"c1" ();
  oauth_dump "oauth.refresh.reenter-same.c2" s "c2";
  let s = oauth_store_with [ ("c1", "int1", base); ("c2", "int1", base) ] in
  oauth_run_refresh "oauth.refresh.reenter-other" s
    ~clock:(oauth_clock_of [ 0; 0; 10 ])
    ~stale:(oauth_stale_const true)
    ~refresh:(fun v ->
      oauth_add ("refresh value=" ^ oauth_value_short v);
      let inner =
        Oauth_refresh.refresh s
          ~now_ms:(oauth_clock_of [ 0; 0; 10 ])
          ~on_updated:oauth_on_updated ~id:"c2"
          ~stale:(oauth_stale_const true)
          ~refresh:
            (oauth_refresh_const
               (Ok (oauth_oauth ~access:"aC2" ~refresh:"rC2" ~expires:3000 ())))
          ()
      in
      oauth_add ("inner=" ^ oauth_refresh_result_str inner);
      Ok newv)
    ~id:"c1" ();
  oauth_dump "oauth.refresh.reenter-other.c2" s "c2";
  let s = oauth_store_with [ ("c1", "int1", base) ] in
  oauth_run_refresh "oauth.refresh.reenter-in-stale" s
    ~clock:(oauth_clock_of [ 0; 0; 10 ])
    ~stale:(fun v now ->
      oauth_add
        (Printf.sprintf "stale now=%d value=%s" now (oauth_value_short v));
      let inner =
        Oauth_refresh.refresh s ~now_ms:(oauth_clock_of [])
          ~on_updated:oauth_on_updated ~id:"c1"
          ~stale:(oauth_stale_const true)
          ~refresh:(oauth_refresh_const (Ok newv)) ()
      in
      oauth_add ("inner=" ^ oauth_refresh_result_str inner);
      true)
    ~refresh:(oauth_refresh_const (Ok newv)) ~id:"c1" ();
  let ov label o =
    p ("oauth.outcome_value." ^ label)
      (match Oauth_refresh.outcome_value o with
      | None -> "none"
      | Some v -> "some " ^ oauth_vstr v)
  in
  ov "refreshed" (Oauth_refresh.Refreshed newv);
  ov "discarded" (Oauth_refresh.Discarded_changed newv);
  ov "gone" Oauth_refresh.Gone;
  (* parse / invalid_grant / form / request *)
  let tok_str = function
    | Ok (t : Oauth_refresh.token_response) ->
        Printf.sprintf "ok access=%s refresh=%s expires=%s scope=%s"
          t.access_token t.refresh_token
          (match t.expires_in with None -> "-" | Some n -> string_of_int n)
          (match t.scope with None -> "-" | Some s -> s)
    | Error m -> "error " ^ m
  in
  List.iter
    (fun (label, body) ->
      p ("oauth.parse." ^ label)
        (tok_str (Oauth_refresh.parse_token_response body)))
    [
      ("full", {|{"access_token":"A","refresh_token":"R","expires_in":3600,"scope":"read write"}|});
      ("minimal", {|{"access_token":"A","refresh_token":"R"}|});
      ("missing", {|{"refresh_token":"R"}|});
      ("non-string", {|{"access_token":1,"refresh_token":"R"}|});
      ("not-json", "hello");
      ("array", {|[{"access_token":"A"}]|});
      ("dup-last", {|{"access_token":"A1","access_token":"A2","refresh_token":"R"}|});
      ("jsonc", "{/*c*/\"access_token\":\"A\",\"refresh_token\":\"R\",}");
      ("expires-float", {|{"access_token":"A","refresh_token":"R","expires_in":3600.0}|});
      ("expires-frac", {|{"access_token":"A","refresh_token":"R","expires_in":3600.5}|});
      ("expires-string", {|{"access_token":"A","refresh_token":"R","expires_in":"3600"}|});
      ("expires-neg", {|{"access_token":"A","refresh_token":"R","expires_in":-5}|});
      ("expires-huge", {|{"access_token":"A","refresh_token":"R","expires_in":9007199254740992}|});
      ("scope-number", {|{"access_token":"A","refresh_token":"R","scope":3}|});
    ];
  List.iter
    (fun (label, body) ->
      pb ("oauth.invalid_grant." ^ label) (Oauth_refresh.is_invalid_grant body))
    [
      ("exact", {|{"error":"invalid_grant"}|});
      ("other", {|{"error":"invalid_client"}|});
      ("not-json", "invalid_grant");
      ("dup-last", {|{"error":"x","error":"invalid_grant"}|});
      ("trailing", {|{"error":"invalid_grant"} x|});
    ];
  List.iter
    (fun (label, pairs) -> p ("oauth.form." ^ label) (Oauth_refresh.form_encode pairs))
    [
      ("empty", []);
      ("simple", [ ("a", "1"); ("b", "2") ]);
      ("unreserved", [ ("AZaz09-_.~", "AZaz09-_.~") ]);
      ("space-plus", [ ("a b", "c+d") ]);
      ("reserved", [ ("&=/?#", "%@!:;,") ]);
      ("utf8", [ ("caf\xc3\xa9", "\xff\x80") ]);
    ];
  let req_str = function
    | Ok (r : Oauth_refresh.token_request) ->
        Printf.sprintf "ok url=%s ct=%s body=%s" r.url r.content_type r.body
    | Error m -> "error " ^ m
  in
  p "oauth.request.oauth"
    (req_str
       (Oauth_refresh.refresh_request ~url:"https://example.test/token"
          ~client_id:"cid 1" base));
  p "oauth.request.resource-empty"
    (req_str
       (Oauth_refresh.refresh_request ~url:"u" ~client_id:"cid" ~resource:""
          base));
  p "oauth.request.key"
    (req_str (Oauth_refresh.refresh_request ~url:"u" ~client_id:"cid" (oauth_key "k")));
  (* apply *)
  let tokens ?expires_in ?scope () : Oauth_refresh.token_response =
    { access_token = "A2"; refresh_token = "R2"; expires_in; scope }
  in
  let apply_case label ~now_ms current toks =
    p ("oauth.apply." ^ label)
      (oauth_vstr (Oauth_refresh.apply_token_response ~now_ms current toks))
  in
  apply_case "default" ~now_ms:1_000_000 base (tokens ());
  apply_case "expires-neg" ~now_ms:1_000_000 base (tokens ~expires_in:(-5) ());
  apply_case "expires-wrap" ~now_ms:(max_int - 10) base (tokens ~expires_in:3600 ());
  let meta_current =
    oauth_oauth ~access:"a1" ~refresh:"r1" ~expires:1000
      ~metadata:
        [ ("keep", Json.String "v");
          ("scopes", Json.Array [ Json.String "old" ]);
          ("scopes", Json.String "dup") ]
      ()
  in
  apply_case "scope-replaces" ~now_ms:0 meta_current (tokens ~scope:"read  write " ());
  apply_case "scope-empty" ~now_ms:0 meta_current (tokens ~scope:"" ());
  apply_case "scope-tab" ~now_ms:0 meta_current (tokens ~scope:"a\tb c" ());
  apply_case "scope-no-meta" ~now_ms:0 base (tokens ~scope:"read" ());
  apply_case "key-unchanged" ~now_ms:0 (oauth_key "k1")
    (tokens ~expires_in:60 ~scope:"read" ());
  (* endpoint *)
  let send_const result (req : Oauth_refresh.token_request) =
    oauth_add
      (Printf.sprintf "send url=%s ct=%s body=%s" req.url req.content_type
         req.body);
    result
  in
  let endpoint_case label ?rejected_message ~send ~now_ms current =
    oauth_try ("oauth.endpoint." ^ label) (fun () ->
        match
          Oauth_refresh.refresh_via_endpoint ~url:"https://example.test/token"
            ~client_id:"cid" ?rejected_message ~send ~now_ms current
        with
        | Ok v -> "ok " ^ oauth_vstr v
        | Error m -> "error " ^ m)
  in
  endpoint_case "ok-200" ~now_ms:1_000_000 base
    ~send:
      (send_const
         (Ok (200, {|{"access_token":"A2","refresh_token":"R2","expires_in":60,"scope":"read"}|})));
  endpoint_case "status-199" ~now_ms:0 base
    ~send:(send_const (Ok (199, {|{"access_token":"A2","refresh_token":"R2"}|})));
  endpoint_case "invalid-grant-rejected" ~now_ms:0 base
    ~rejected_message:"please reconnect"
    ~send:(send_const (Ok (400, {|{"error":"invalid_grant"}|})));
  endpoint_case "invalid-grant-default" ~now_ms:0 base
    ~send:(send_const (Ok (400, {|{"error":"invalid_grant"}|})));
  endpoint_case "rejected-ignored-2xx" ~now_ms:0 base
    ~rejected_message:"please reconnect"
    ~send:(send_const (Ok (200, {|{"error":"invalid_grant"}|})));
  endpoint_case "ok-invalid-json" ~now_ms:0 base
    ~send:(send_const (Ok (200, "nope")));
  endpoint_case "send-error" ~now_ms:0 base
    ~send:(send_const (Error "network down"));
  endpoint_case "send-raise" ~now_ms:0 base
    ~send:(fun _ -> failwith "send-boom");
  endpoint_case "non-oauth-no-send" ~now_ms:0 (oauth_key "k")
    ~send:(send_const (Ok (200, "{}")));
  (* external cache *)
  let fetch_script = ref [] in
  let fetch metadata =
    oauth_add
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
  let provider = Oauth_refresh.external_provider ~method_id:"azure" ~fetch in
  p "oauth.external.method_id" provider.Oauth_refresh.method_id;
  let ext_case label ?scope ~now_ms metadata =
    oauth_try ("oauth.external." ^ label) (fun () ->
        match Oauth_refresh.external_token provider ?scope ~now_ms metadata with
        | Ok t -> Printf.sprintf "ok access=%s expires=%d" t.access t.expires
        | Error e -> "auth-error " ^ Oauth_refresh.error_message e)
  in
  fetch_script := [ Ok { Oauth_refresh.access = "tok1"; expires = 1_000_000 } ];
  ext_case "first" ~now_ms:0 None;
  ext_case "cached" ~now_ms:699_999 None;
  fetch_script := [ Ok { Oauth_refresh.access = "tok2"; expires = 2_000_000 } ];
  ext_case "margin-eq-refetch" ~now_ms:700_000
    (Some [ ("tenant", Json.String "t1") ]);
  fetch_script := [ Ok { Oauth_refresh.access = "tokS"; expires = 2_000_000 } ];
  ext_case "other-scope" ~scope:"s1" ~now_ms:700_001 None;
  ext_case "other-scope-cached" ~scope:"s1" ~now_ms:700_002
    (Some [ ("tenant", Json.String "other") ]);
  fetch_script := [ Error "cli failed" ];
  ext_case "fetch-error" ~scope:"s2" ~now_ms:0 None;
  fetch_script := [ Ok { Oauth_refresh.access = "bad"; expires = 0 } ];
  ext_case "expires-0" ~scope:"s3" ~now_ms:0 None;
  fetch_script := [ Ok { Oauth_refresh.access = "old"; expires = 500 } ];
  ext_case "already-expired" ~scope:"s4" ~now_ms:1000 None;
  fetch_script := [ Ok { Oauth_refresh.access = "tokMax"; expires = max_int } ];
  ext_case "wrap-first" ~scope:"s5" ~now_ms:0 None;
  fetch_script := [ Ok { Oauth_refresh.access = "tokMax2"; expires = max_int } ];
  ext_case "wrap-refetch" ~scope:"s5" ~now_ms:(-1) None;
  let raising_provider =
    Oauth_refresh.external_provider ~method_id:"x"
      ~fetch:(fun _ -> failwith "fetch-boom")
  in
  oauth_try "oauth.external.fetch-raise" (fun () ->
      match Oauth_refresh.external_token raising_provider ~now_ms:0 None with
      | Ok t -> "ok " ^ t.access
      | Error e -> "auth-error " ^ Oauth_refresh.error_message e);
  (* resolve *)
  let impl_const result value =
    oauth_add ("refresh_impl value=" ^ oauth_value_short value);
    result
  in
  let resolve_case label store ?lock_dir ~clock ~refresh_impl ~id () =
    oauth_try ("oauth.resolve." ^ label) (fun () ->
        oauth_resolve_result_str
          (Oauth_refresh.resolve store ?lock_dir ~now_ms:clock ~id
             ~refresh_impl ()));
    oauth_dump ("oauth.resolve." ^ label) store id
  in
  let s = oauth_store_with [] in
  resolve_case "missing" s ~clock:(oauth_clock_of [])
    ~refresh_impl:(Some (impl_const (Ok newv))) ~id:"nope" ();
  let s = oauth_store_with [ ("c1", "int1", oauth_key "k1") ] in
  resolve_case "key" s ~clock:(oauth_clock_of [])
    ~refresh_impl:(Some (impl_const (Ok newv))) ~id:"c1" ();
  let s =
    oauth_store_with
      [ ("c1", "int1", oauth_oauth ~access:"a1" ~refresh:"r1" ~expires:10_000_000 ()) ]
  in
  resolve_case "oauth-no-impl" s ~clock:(oauth_clock_of [ 9_900_000 ])
    ~refresh_impl:None ~id:"c1" ();
  let s =
    oauth_store_with
      [ ("c1", "int1", oauth_oauth ~access:"a1" ~refresh:"r1" ~expires:10_000_000 ()) ]
  in
  resolve_case "oauth-not-expiring" s ~clock:(oauth_clock_of [ 0 ])
    ~refresh_impl:(Some (impl_const (Ok newv))) ~id:"c1" ();
  let s = oauth_store_with [ ("c1", "int1", base) ] in
  resolve_case "oauth-refresh-ok" s ~clock:(oauth_clock_of [ 900_000 ])
    ~refresh_impl:(Some (impl_const (Ok newv))) ~id:"c1" ();
  let s = oauth_store_with [ ("c1", "int1", base) ] in
  resolve_case "oauth-refresh-error" s ~clock:(oauth_clock_of [ 900_000 ])
    ~refresh_impl:(Some (impl_const (Error "nope-impl"))) ~id:"c1" ();
  let far = oauth_oauth ~access:"a1" ~refresh:"r1" ~expires:9_999_999_999_999 () in
  let s = oauth_store_with [ ("c1", "int1", far) ] in
  resolve_case "oauth-injected-future-already" s
    ~clock:(oauth_clock_of [ 9_999_999_999_999 ])
    ~refresh_impl:(Some (impl_const (Ok newv))) ~id:"c1" ();
  let s = oauth_store_with [ ("c1", "int1", base) ] in
  resolve_case "oauth-meanwhile-removed" s ~clock:(oauth_clock_of [ 900_000 ])
    ~refresh_impl:
      (Some
         (fun v ->
           oauth_add ("refresh_impl value=" ^ oauth_value_short v);
           ignore (Credential.remove s "c1");
           Ok newv))
    ~id:"c1" ();
  let s = oauth_store_with [ ("c1", "int1", base) ] in
  resolve_case "oauth-clock-raise" s
    ~clock:(fun () -> failwith "resolve-clock-boom")
    ~refresh_impl:(Some (impl_const (Ok newv))) ~id:"c1" ();
  let s = oauth_store_with [ ("c1", "int1", base) ] in
  resolve_case "oauth-lock-error" s ~lock_dir:oauth_no_dir
    ~clock:(oauth_clock_of [ 900_000 ])
    ~refresh_impl:(Some (impl_const (Ok newv))) ~id:"c1" ()
