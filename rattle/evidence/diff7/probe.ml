(* Semantic probe, slice 7: session_usage / location /
   server_auth (+ Provider_bedrock sha256/hmac subset). *)
let bits f =
  if Float.is_nan f then "nan"
  else Printf.sprintf "%016Lx" (Int64.bits_of_float f)
let p name v = Printf.printf "%s %s\n" name v
let pf name f = p name (bits f)
let pb name b = p name (string_of_bool b)
let po name = function None -> p name "none" | Some s -> p name ("some:" ^ s)
let hex s =
  let b = Buffer.create 64 in
  String.iter (fun c -> Buffer.add_string b (Printf.sprintf "%02x" (Char.code c))) s;
  Buffer.contents b

module SU = Session_usage
let usage ?nc ?cr ?cw ?out ?rs ?ctx ?cost ?src ?(native = []) () : SU.usage =
  { non_cached_input_tokens = nc; cache_read_input_tokens = cr;
    cache_write_input_tokens = cw; output_tokens = out;
    reasoning_tokens = rs; context_tokens = ctx; cost_usd = cost;
    cost_source = src; native }
let tok (t : Message.tokens) =
  Printf.sprintf "%s %s %s %s %s" (bits t.input) (bits t.output)
    (bits t.reasoning) (bits t.cache_read) (bits t.cache_write)
let cost ?tier input output cache_read cache_write : SU.cost =
  { tier_context_size = tier; input; output; cache_read; cache_write }
let billed i o r cr cw : Message.tokens =
  { input = i; output = o; reasoning = r; cache_read = cr; cache_write = cw }

let () =
  (* visible_output_tokens / tokens / safe *)
  pf "vis-basic" (SU.visible_output_tokens (usage ~out:100. ~rs:30. ()));
  pf "vis-neg" (SU.visible_output_tokens (usage ~out:10. ~rs:30. ()));
  pf "vis-none" (SU.visible_output_tokens (usage ()));
  pf "vis-out-nan" (SU.visible_output_tokens (usage ~out:Float.nan ~rs:1. ()));
  pf "vis-rs-nan" (SU.visible_output_tokens (usage ~out:10. ~rs:Float.nan ()));
  pf "vis-inf" (SU.visible_output_tokens (usage ~out:Float.infinity ~rs:1. ()));
  pf "vis-inf-inf"
    (SU.visible_output_tokens (usage ~out:Float.infinity ~rs:Float.infinity ()));
  p "tok-mixed"
    (tok (SU.tokens (usage ~nc:(-5.) ~cr:Float.nan ~cw:Float.infinity
                       ~out:50. ~rs:80. ())));
  p "tok-negzero" (tok (SU.tokens (usage ~nc:(-0.) ~out:(-0.) ~rs:0. ())));
  (* cache_ttl *)
  let ttl native = SU.cache_ttl (usage ~native ()) "k" in
  let obj f = Message.Object f in
  let int n = Message.Int n and flt f = Message.Float f in
  po "ttl-none" (ttl []);
  po "ttl-other-key" (SU.cache_ttl (usage ~native:[("x", obj [])] ()) "k");
  po "ttl-1h" (ttl [("k", obj [("cache_creation",
      obj [("ephemeral_1h_input_tokens", int 5);
           ("ephemeral_5m_input_tokens", int 5)])])]);
  po "ttl-5m" (ttl [("k", obj [("cache_creation",
      obj [("ephemeral_1h_input_tokens", int 0);
           ("ephemeral_5m_input_tokens", flt 0.5)])])]);
  po "ttl-creation-nonobj-fallthrough"
    (ttl [("k", obj [("cache_creation", int 3);
      ("input_tokens_details", obj [("cache_write_tokens_details",
        obj [("ttl_12h_tokens", int 1)])])])]);
  po "ttl-30m-wins" (ttl [("k", obj [("prompt_tokens_details",
      obj [("cache_write_tokens_details",
        obj [("ttl_30m_tokens", int 1); ("ttl_12h_tokens", int 1)])])])]);
  po "ttl-details-nonobj-no-fallback"
    (ttl [("k", obj [("input_tokens_details", int 3);
      ("prompt_tokens_details", obj [("cache_write_tokens_details",
        obj [("ttl_30m_tokens", int 1)])])])]);
  po "ttl-nan-not-positive" (ttl [("k", obj [("cache_creation",
      obj [("ephemeral_1h_input_tokens", flt Float.nan);
           ("ephemeral_5m_input_tokens", Message.String "9")])])]);
  po "ttl-dup-key-first" (ttl [("k", obj []); ("k", obj [("cache_creation",
      obj [("ephemeral_1h_input_tokens", int 1)])])]);
  po "ttl-raw-nonobj" (ttl [("k", int 1)]);
  (* calculate_cost *)
  let b = billed 1e6 5e5 1e5 2e6 3e5 in
  pf "cost-base" (SU.calculate_cost [cost 2. 10. 0.5 4.] b None);
  pf "cost-none" (SU.calculate_cost [] b None);
  pf "cost-tier-only-no-match"
    (SU.calculate_cost [cost ~tier:1e9 2. 10. 0.5 4.] b None);
  pf "cost-tier-strict-eq"
    (SU.calculate_cost [cost 1. 1. 1. 1.; cost ~tier:3.3e6 9. 9. 9. 9.] b None);
  pf "cost-tier-over"
    (SU.calculate_cost [cost 1. 1. 1. 1.; cost ~tier:3.3e6 9. 9. 9. 9.]
       b (Some (3.3e6 +. 1.)));
  pf "cost-tier-largest-wins"
    (SU.calculate_cost
       [cost ~tier:100. 1. 0. 0. 0.; cost ~tier:1000. 2. 0. 0. 0.;
        cost ~tier:500. 3. 0. 0. 0.; cost 4. 0. 0. 0.]
       (billed 1e6 0. 0. 0. 0.) (Some 2000.));
  pf "cost-tier-equal-size-first"
    (SU.calculate_cost
       [cost ~tier:100. 1. 0. 0. 0.; cost ~tier:100. 2. 0. 0. 0.]
       (billed 1e6 0. 0. 0. 0.) (Some 200.));
  pf "cost-ctx-nan" (SU.calculate_cost [cost 1. 0. 0. 0.; cost ~tier:0. 2. 0. 0. 0.]
                        (billed 1e6 0. 0. 0. 0.) (Some Float.nan));
  pf "cost-ctx-neg" (SU.calculate_cost [cost 1. 0. 0. 0.; cost ~tier:(-1.) 2. 0. 0. 0.]
                        (billed 1e6 0. 0. 0. 0.) (Some (-50.)));
  pf "cost-nonfinite-prices"
    (SU.calculate_cost [cost Float.nan Float.infinity (-2.) 3.] b None);
  pf "cost-neg-tokens" (SU.calculate_cost [cost 1. 1. 1. 1.]
                           (billed (-1e6) 0. 0. 0. 0.) None);
  pf "cost-nan-token" (SU.calculate_cost [cost 1. 1. 1. 1.]
                          (billed Float.nan 0. 0. 0. 0.) None);
  (* context_sized_tokens *)
  p "ctx-none" (tok (SU.context_sized_tokens b None));
  p "ctx-eq" (tok (SU.context_sized_tokens b (Some 3.3e6)));
  p "ctx-grow" (tok (SU.context_sized_tokens b (Some 4e6)));
  p "ctx-shrink" (tok (SU.context_sized_tokens (billed 100. 7. 3. 60. 40.) (Some 100.)));
  p "ctx-shrink-round" (tok (SU.context_sized_tokens (billed 1. 0. 0. 1. 1.) (Some 2.)));
  p "ctx-zero" (tok (SU.context_sized_tokens b (Some 0.)));
  p "ctx-neg" (tok (SU.context_sized_tokens (billed 100. 0. 0. 60. 40.) (Some (-50.))));
  p "ctx-prompt0-grow" (tok (SU.context_sized_tokens (billed 0. 5. 0. 0. 0.) (Some 10.)));
  p "ctx-prompt0-neg" (tok (SU.context_sized_tokens (billed 0. 5. 0. 0. 0.) (Some (-10.))));
  p "ctx-nan" (tok (SU.context_sized_tokens b (Some Float.nan)));
  p "ctx-inf" (tok (SU.context_sized_tokens b (Some Float.infinity)));
  pf "round-2.5" (SU.round_half_up 2.5);
  pf "round--2.5" (SU.round_half_up (-2.5));
  pf "round--0.5" (SU.round_half_up (-0.5));
  pf "round-just-under" (SU.round_half_up 0.49999999999999994);
  (* record *)
  let rec1 u costs =
    let r = SU.record u costs in
    Printf.sprintf "%s | %s" (tok r.tokens) (bits r.cost) in
  p "rec-provider-zero" (rec1 (usage ~nc:1e6 ~cost:0. ~src:"provider" ())
                            [cost 5. 5. 5. 5.]);
  p "rec-provider-nan" (rec1 (usage ~nc:1e6 ~cost:Float.nan ~src:"provider" ())
                           [cost 5. 5. 5. 5.]);
  p "rec-provider-nocost" (rec1 (usage ~nc:1e6 ~src:"provider" ())
                              [cost 5. 0. 0. 0.]);
  p "rec-estimate-with-cost" (rec1 (usage ~nc:1e6 ~cost:99. ~src:"estimate" ())
                                 [cost 5. 0. 0. 0.]);
  p "rec-ctx-neg-safed" (rec1 (usage ~nc:100. ~cr:60. ~cw:40. ~ctx:(-50.) ())
                            [cost 1. 0. 0. 0.]);
  p "rec-ctx-inf-safed" (rec1 (usage ~nc:100. ~ctx:Float.infinity ())
                            [cost 1. 0. 0. 0.]);
  p "add" (let r = SU.add { SU.tokens = billed 1. 2. 3. 4. 5.; cost = 0.1 }
                          { SU.tokens = billed 10. 20. 30. 40. 50.; cost = 0.2 } in
           Printf.sprintf "%s | %s" (tok r.tokens) (bits r.cost));
  (* location *)
  let module L = Location in
  let calls = ref [] in
  let resolve dir ~persist ~local =
    calls := (dir, persist, local) :: !calls;
    { L.project = { id = "p"; directory = dir; canonical = dir ^ "/c" };
      vcs = Some { type_ = "git"; store = "/s" } } in
  let bind_case name ~host ~ws dir =
    calls := [];
    let t = L.bind ~host_available:host ~resolve
              { directory = dir; workspace_id = ws } in
    let (d, persist, local) = List.hd !calls in
    Printf.printf "%s dir=%s ws=%s proj=%s canon=%s vcs=%s resolve=(%s,%b,%b)\n"
      name t.directory
      (match t.workspace_id with None -> "none" | Some w -> w)
      t.project.id t.project.canonical
      (match t.vcs with None -> "none" | Some v -> v.type_ ^ ":" ^ v.store)
      d persist local in
  bind_case "loc-local-dir" ~host:true ~ws:None "/tmp";
  bind_case "loc-local-file" ~host:true ~ws:None "/etc/hosts";
  bind_case "loc-local-missing" ~host:true ~ws:None "/nonexistent-xhj-7";
  bind_case "loc-remote" ~host:true ~ws:(Some "ws1") "/tmp";
  bind_case "loc-nohost" ~host:false ~ws:None "/tmp";
  bind_case "loc-remote-nohost" ~host:false ~ws:(Some "ws1") "/tmp";
  pb "isdir-tmp" (L.is_dir "/tmp");
  pb "isdir-file" (L.is_dir "/etc/hosts");
  pb "isdir-missing" (L.is_dir "/nonexistent-xhj-7");
  pb "isdir-empty" (L.is_dir "");
  let rr = L.resolve_remote "/x" ~persist:true ~local:true in
  Printf.printf "resolve-remote %s %s %s vcs=%s\n" rr.project.id
    rr.project.directory rr.project.canonical
    (match rr.vcs with None -> "none" | Some _ -> "some");
  (* sha256 / hmac *)
  let sha s = hex (Provider_bedrock.sha256_raw s) in
  p "sha-empty" (sha "");
  p "sha-abc" (sha "abc");
  List.iter (fun n ->
    p (Printf.sprintf "sha-len%d" n) (sha (String.make n 'a')))
    [55; 56; 57; 63; 64; 65; 119; 120; 127; 128; 1000];
  p "sha-binary" (sha "\000\255\128\001");
  p "sha-hex" (Provider_bedrock.sha256_hex "abc");
  let hmac k m = hex (Provider_bedrock.hmac_sha256 ~key:k m) in
  p "hmac-rfc4231-1" (hmac (String.make 20 '\011') "Hi There");
  p "hmac-rfc4231-2" (hmac "Jefe" "what do ya want for nothing?");
  p "hmac-rfc4231-6"
    (hmac (String.make 131 '\170')
       "Test Using Larger Than Block-Size Key - Hash Key First");
  p "hmac-empty-key" (hmac "" "msg");
  p "hmac-empty-msg" (hmac "key" "");
  p "hmac-key64" (hmac (String.make 64 'k') "m");
  p "hmac-key65" (hmac (String.make 65 'k') "m");
  (* server_auth *)
  let module A = Server_auth in
  p "b64-empty" (A.base64url_encode "");
  p "b64-1" (A.base64url_encode "f");
  p "b64-2" (A.base64url_encode "fo");
  p "b64-3" (A.base64url_encode "foo");
  p "b64-4" (A.base64url_encode "foob");
  p "b64-binary" (A.base64url_encode "\251\255\254");
  p "sign-basic" (A.sign "pw" "12345");
  p "sign-label" (A.sign ~label:"other" "pw" "12345");
  p "sign-empty-pw" (A.sign "" "");
  pb "ct-eq" (A.ct_equal "abc" "abc");
  pb "ct-ne" (A.ct_equal "abc" "abd");
  pb "ct-len" (A.ct_equal "abc" "abcd");
  pb "ct-empty" (A.ct_equal "" "");
  pb "ct-empty-ne" (A.ct_equal "" "a");
  pb "eq-secret" (A.equal_secret "pw" "pw");
  pb "eq-secret-ne" (A.equal_secret "pw" "pW");
  pb "eq-secret-empty" (A.equal_secret "" "");
  let cfg = { A.password = Some "secret"; username = "opencode" } in
  let cfg_none = { A.password = None; username = "opencode" } in
  let cfg_empty = { A.password = Some ""; username = "opencode" } in
  pb "required" (A.required cfg);
  pb "required-none" (A.required cfg_none);
  pb "required-empty" (A.required cfg_empty);
  po "issue-none" (A.issue_session cfg_none ~now_ms:0);
  po "issue-0" (A.issue_session cfg ~now_ms:0);
  po "issue-neg1" (A.issue_session cfg ~now_ms:(-1));
  po "issue-neg-big" (A.issue_session cfg ~now_ms:(-40_000_000_000));
  let tok0 = match A.issue_session cfg ~now_ms:1_700_000_000_000 with
    | Some t -> t | None -> "" in
  p "issue-2023" tok0;
  pb "verify-ok" (A.verify_session ~now_ms:1_700_000_000_000 tok0 cfg);
  pb "verify-at-expiry"
    (A.verify_session ~now_ms:((1_700_000_000 + A.session_cookie_seconds) * 1000)
       tok0 cfg);
  pb "verify-before-expiry"
    (A.verify_session
       ~now_ms:((1_700_000_000 + A.session_cookie_seconds) * 1000 - 1000)
       tok0 cfg);
  pb "verify-none-cfg" (A.verify_session ~now_ms:0 tok0 cfg_none);
  pb "verify-tamper" (A.verify_session ~now_ms:0 (tok0 ^ "x") cfg);
  (* verify_signature shapes; mac side-effect count *)
  let mac_calls = ref 0 in
  let mac stamp = incr mac_calls; "MAC<" ^ stamp ^ ">" in
  let vs name token =
    mac_calls := 0;
    let r = A.verify_signature token mac in
    Printf.printf "%s %s mac_calls=%d\n" name
      (match r with None -> "none" | Some n -> string_of_int n) !mac_calls in
  vs "vs-ok" "123.MAC<123>";
  vs "vs-leading-zero" "007.MAC<007>";
  vs "vs-max-int" (string_of_int max_int ^ ".MAC<" ^ string_of_int max_int ^ ">");
  vs "vs-over-max" "4611686018427387904.MAC<4611686018427387904>";
  vs "vs-huge" "99999999999999999999999999.x";
  vs "vs-plus" "+5.MAC<+5>";
  vs "vs-space" " 5.x";
  vs "vs-empty-stamp" ".x";
  vs "vs-empty-mac" "5.";
  vs "vs-two-dots" "5.a.b";
  vs "vs-empty" "";
  vs "vs-nodot" "123";
  vs "vs-alpha" "12a.x";
  vs "vs-neg" "-5.x";
  vs "vs-empty-expected" "5.x";
  (* empty expected mac: mac returns "" *)
  (match A.verify_signature "5." (fun _ -> "") with
   | None -> p "vs-both-empty" "none" | Some n -> p "vs-both-empty" (string_of_int n));
  (* file ticket *)
  (match A.issue_file_ticket cfg ~path:"/a/b.txt" ~now_ms:1_700_000_000_000 with
   | None -> p "ticket" "none"
   | Some (t, exp) ->
       Printf.printf "ticket %s exp=%d\n" t exp;
       pb "ticket-verify" (A.verify_file_ticket t ~path:"/a/b.txt" cfg
                              ~now_ms:1_700_000_000_000);
       pb "ticket-wrong-path" (A.verify_file_ticket t ~path:"/a/c.txt" cfg
                                  ~now_ms:1_700_000_000_000);
       pb "ticket-at-expiry" (A.verify_file_ticket t ~path:"/a/b.txt" cfg
                                 ~now_ms:exp);
       pb "ticket-before-expiry" (A.verify_file_ticket t ~path:"/a/b.txt" cfg
                                     ~now_ms:(exp - 1)));
  (* ticket stamp overflow: expires*1000 wraps in 63-bit *)
  let big_stamp = string_of_int max_int in
  let big_ticket =
    big_stamp ^ "."
    ^ A.sign ~label:A.file_ticket_key_label "secret" (big_stamp ^ "\n/p") in
  pb "ticket-max-stamp" (A.verify_file_ticket big_ticket ~path:"/p" cfg ~now_ms:0);
  let stamp2 = "4611686018427387" in
  let ticket2 =
    stamp2 ^ "."
    ^ A.sign ~label:A.file_ticket_key_label "secret" (stamp2 ^ "\n/p") in
  pb "ticket-near-overflow" (A.verify_file_ticket ticket2 ~path:"/p" cfg ~now_ms:0);
  (match A.issue_file_ticket cfg ~path:"/p" ~now_ms:max_int with
   | None -> p "ticket-issue-max" "none"
   | Some (t, exp) -> Printf.printf "ticket-issue-max %s exp=%d\n" t exp);
  (* authorized *)
  pb "auth-ok" (A.authorized ~now_ms:0 ~username:"opencode" ~password:"secret" cfg);
  pb "auth-bad-user" (A.authorized ~now_ms:0 ~username:"admin" ~password:"secret" cfg);
  pb "auth-bad-pass" (A.authorized ~now_ms:0 ~username:"opencode" ~password:"nope" cfg);
  pb "auth-session-token"
    (A.authorized ~now_ms:1_700_000_000_000 ~username:"opencode"
       ~password:tok0 cfg);
  pb "auth-session-expired"
    (A.authorized
       ~now_ms:((1_700_000_000 + A.session_cookie_seconds) * 1000)
       ~username:"opencode" ~password:tok0 cfg);
  pb "auth-none-cfg" (A.authorized ~now_ms:0 ~username:"opencode" ~password:"" cfg_none);
  let cfg_user = { A.password = Some "secret"; username = "alice" } in
  pb "auth-custom-user" (A.authorized ~now_ms:0 ~username:"alice" ~password:"secret" cfg_user);
  pb "auth-custom-user-opencode"
    (A.authorized ~now_ms:0 ~username:"opencode" ~password:"secret" cfg_user);
  Printf.printf "consts %d %d %s %s\n" A.session_cookie_seconds
    A.file_ticket_ttl_seconds A.session_key_label A.file_ticket_key_label
