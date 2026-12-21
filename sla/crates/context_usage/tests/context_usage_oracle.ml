(* Differential oracle for the context_usage crate. Runs
   the original lib/context_usage.ml (extracted verbatim
   from git e5af7620 by the runner) against the s14pre
   stubs: Message (real type shapes @e5af7620),
   Models_catalog (real cost shape; lib/json.ml verbatim
   supplies the stub's Json.t), and Tui_util
   (cache_hit_percent copied verbatim from
   lib/tui_util.ml @e5af7620). Mirrors the SLA harness
   rows line for line. *)

let line label value = Printf.printf "%s=%s\n" label value
let b v = if v then "1" else "0"

let esc s =
  let buf = Buffer.create (String.length s) in
  String.iter
    (fun c ->
      match c with
      | '\\' -> Buffer.add_string buf "\\\\"
      | '\n' -> Buffer.add_string buf "\\n"
      | '\r' -> Buffer.add_string buf "\\r"
      | '\t' -> Buffer.add_string buf "\\t"
      | c when Char.code c < 32 || Char.code c >= 127 ->
          Buffer.add_string buf (Printf.sprintf "\\x%02x" (Char.code c))
      | c -> Buffer.add_char buf c)
    s;
  Buffer.contents buf

let base id : Message.base = { id; metadata = None; time_created = 0L }

let model providerID id variant : Message.model_ref =
  { id; providerID; variant }

let tok input output reasoning cache_read cache_write : Message.tokens =
  { input; output; reasoning; cache_read; cache_write }

let assistant id mdl tokens : Message.t =
  Message.Assistant
    { base = base id; agent = "build"; model = mdl;
      credentialID = None; content = []; snapshot = None;
      finish = None; rawFinish = None; native = None; cost = None;
      tokens; error = None; retry = None; time_first_token = None;
      time_streamed = None; time_completed = None }

let asst id provider mid variant tokens =
  assistant id (model provider mid variant) tokens

let compaction id status : Message.t =
  Message.Compaction { base = base id; reason = "auto"; status }

let completed =
  Message.Compaction_completed
    { model = None; credentialID = None; native_messages = None;
      native_extra = []; summary = "s"; cost = None; tokens = None }

let running = Message.Compaction_running { summary = "s" }

let failed =
  Message.Compaction_failed
    { error = { Message.type_ = "x"; message = "m"; status = None;
                retryAfterMs = None; response_body = None };
      cost = None; tokens = None }

let user id : Message.t =
  Message.User { base = base id; text = "hi"; files = None;
                 agents = None; skills = None }

let system id : Message.t =
  Message.System { base = base id; text = "hi"; description = None }

let opt_str = function None -> "none" | Some s -> "some:" ^ esc s

let variant_str = function None -> "none" | Some v -> esc v

let usage_str = function
  | None -> "none"
  | Some (u : Context_usage.t) ->
      Printf.sprintf "%d/%s/%s/%s/%s/%s" u.tokens
        (esc (Context_usage.model_key u.model))
        (variant_str u.model.variant)
        (opt_str u.cached_percent) (b u.cold_start)
        (b u.has_cache_support)

let bits f = Printf.sprintf "%016Lx" (Int64.bits_of_float f)

let last_str = function
  | None -> "none"
  | Some ((t : Message.tokens), (m : Message.model_ref)) ->
      Printf.sprintf "%s,%s,%s,%s,%s/%s/%s" (bits t.input)
        (bits t.output) (bits t.reasoning) (bits t.cache_read)
        (bits t.cache_write)
        (esc (Context_usage.model_key m)) (variant_str m.variant)

let () =
  let usage label ?boundary ?(cache_support = []) messages =
    line label
      (usage_str
         (Context_usage.of_messages ?boundary ~cache_support
            messages))
  in
  let last label ?boundary messages =
    line label
      (last_str
         (Context_usage.last_assistant_with_usage ?boundary
            messages))
  in
  let plain = tok 100. 50. 10. 0. 0. in
  (* ---- of_messages basics ---- *)
  usage "u_empty" [];
  usage "u_empty_boundary" ~boundary:"x" [];
  usage "u_single_no_cache"
    [ asst "a1" "prov" "m1" None (Some plain) ];
  usage "u_single_cache_read"
    [ asst "a1" "prov" "m1" None (Some (tok 100. 50. 10. 25. 0.)) ];
  usage "u_single_cache_write"
    [ asst "a1" "prov" "m1" (Some "fast")
        (Some (tok 100. 50. 10. 0. 25.)) ];
  usage "u_cold_support"
    ~cache_support:[ ("prov/m1", true) ]
    [ asst "a1" "prov" "m1" None (Some plain) ];
  usage "u_support_false"
    ~cache_support:[ ("prov/m1", false) ]
    [ asst "a1" "prov" "m1" None (Some plain) ];
  usage "u_support_other_key"
    ~cache_support:[ ("prov/other", true); ("x/m1", true) ]
    [ asst "a1" "prov" "m1" None (Some plain) ];
  usage "u_support_dup_false_first"
    ~cache_support:[ ("prov/m1", false); ("prov/m1", true) ]
    [ asst "a1" "prov" "m1" None (Some plain) ];
  usage "u_support_dup_true_first"
    ~cache_support:[ ("prov/m1", true); ("prov/m1", false) ]
    [ asst "a1" "prov" "m1" None (Some plain) ];
  usage "u_support_variant_key"
    ~cache_support:[ ("prov/m1#fast", true) ]
    [ asst "a1" "prov" "m1" (Some "fast") (Some plain) ];
  usage "u_no_tokens" [ asst "a1" "prov" "m1" None None ];
  usage "u_last_wins"
    [ asst "a1" "prov" "m1" None (Some (tok 10. 0. 0. 0. 0.));
      asst "a2" "prov" "m2" None (Some (tok 20. 0. 0. 0. 0.)) ];
  usage "u_last_no_tokens_skipped"
    [ asst "a1" "prov" "m1" None (Some (tok 10. 0. 0. 0. 0.));
      asst "a2" "prov" "m2" None None ];
  (* any_cache scans the whole history *)
  usage "u_any_cache_earlier"
    [ asst "a1" "prov" "m1" None (Some (tok 10. 0. 0. 5. 0.));
      asst "a2" "prov" "m2" None (Some plain) ];
  usage "u_any_cache_after_boundary" ~boundary:"b1"
    [ asst "a1" "prov" "m1" None (Some plain); user "b1";
      asst "a2" "prov" "m2" None (Some (tok 10. 0. 0. 0. 5.)) ];
  usage "u_any_cache_before_compaction"
    [ asst "a1" "prov" "m1" None (Some (tok 10. 0. 0. 5. 0.));
      compaction "c1" completed;
      asst "a2" "prov" "m2" None (Some plain) ];
  usage "u_any_cache_nan"
    [ asst "a1" "prov" "m1" None (Some (tok 10. 0. 0. nan 0.));
      asst "a2" "prov" "m2" None (Some plain) ];
  (* boundary *)
  usage "u_boundary_excludes" ~boundary:"a2"
    [ asst "a1" "prov" "m1" None (Some (tok 10. 0. 0. 0. 0.));
      asst "a2" "prov" "m2" None (Some (tok 20. 0. 0. 0. 0.)) ];
  usage "u_boundary_first" ~boundary:"a1"
    [ asst "a1" "prov" "m1" None (Some plain) ];
  usage "u_boundary_unknown" ~boundary:"nope"
    [ asst "a1" "prov" "m1" None (Some plain) ];
  usage "u_boundary_dup_id" ~boundary:"dup"
    [ asst "a1" "prov" "m1" None (Some (tok 10. 0. 0. 0. 0.));
      user "dup";
      asst "a2" "prov" "m2" None (Some (tok 20. 0. 0. 0. 0.));
      user "dup" ];
  usage "u_boundary_compaction" ~boundary:"c1"
    [ asst "a1" "prov" "m1" None (Some plain);
      compaction "c1" completed;
      asst "a2" "prov" "m2" None (Some (tok 20. 0. 0. 0. 0.)) ];
  (* compaction *)
  usage "u_compaction_resets"
    [ asst "a1" "prov" "m1" None (Some (tok 10. 0. 0. 0. 0.));
      compaction "c1" completed ];
  usage "u_compaction_then_assistant"
    [ asst "a1" "prov" "m1" None (Some (tok 10. 0. 0. 0. 0.));
      compaction "c1" completed;
      asst "a2" "prov" "m2" None (Some (tok 20. 0. 0. 0. 0.)) ];
  usage "u_compaction_running_no_reset"
    [ asst "a1" "prov" "m1" None (Some plain);
      compaction "c1" running ];
  usage "u_compaction_failed_no_reset"
    [ asst "a1" "prov" "m1" None (Some plain);
      compaction "c1" failed ];
  usage "u_compaction_twice"
    [ compaction "c1" completed;
      asst "a1" "prov" "m1" None (Some (tok 10. 0. 0. 0. 0.));
      compaction "c2" completed;
      asst "a2" "prov" "m2" None (Some (tok 20. 0. 0. 0. 0.)) ];
  usage "u_compaction_after_boundary" ~boundary:"b1"
    [ asst "a1" "prov" "m1" None (Some plain); user "b1";
      compaction "c1" completed;
      asst "a2" "prov" "m2" None (Some (tok 20. 0. 0. 0. 0.)) ];
  usage "u_compaction_before_boundary_assistant" ~boundary:"b1"
    [ asst "a1" "prov" "m1" None (Some (tok 10. 0. 0. 0. 0.));
      compaction "c1" completed;
      asst "a2" "prov" "m2" None (Some (tok 20. 0. 0. 0. 0.));
      user "b1" ];
  (* totals *)
  usage "u_total_zero"
    [ asst "a1" "prov" "m1" None (Some (tok 0. 0. 0. 0. 0.)) ];
  usage "u_total_negative"
    [ asst "a1" "prov" "m1" None (Some (tok (-5.) 1. 0. 0. 0.)) ];
  usage "u_total_frac_trunc"
    [ asst "a1" "prov" "m1" None (Some (tok 1.9 0. 0. 0. 0.)) ];
  usage "u_total_frac_below_one"
    [ asst "a1" "prov" "m1" None (Some (tok 0.999 0. 0. 0. 0.)) ];
  usage "u_total_neg_frac"
    [ asst "a1" "prov" "m1" None (Some (tok (-0.5) 1. 0. 0. 0.)) ];
  usage "u_total_exact_one"
    [ asst "a1" "prov" "m1" None (Some (tok 0.5 0.5 0. 0. 0.)) ];
  usage "u_total_nan"
    [ asst "a1" "prov" "m1" None (Some (tok nan 10. 0. 0. 0.)) ];
  usage "u_total_inf"
    [ asst "a1" "prov" "m1" None (Some (tok infinity 0. 0. 0. 0.)) ];
  usage "u_total_neg_inf"
    [ asst "a1" "prov" "m1" None
        (Some (tok neg_infinity 0. 0. 0. 0.)) ];
  usage "u_total_wrap_neg"
    [ asst "a1" "prov" "m1" None (Some (tok 5e18 0. 0. 0. 0.)) ];
  usage "u_total_wrap_pos"
    [ asst "a1" "prov" "m1" None (Some (tok 1e19 0. 0. 0. 0.)) ];
  usage "u_total_big"
    [ asst "a1" "prov" "m1" None (Some (tok 4e18 0. 0. 0. 0.)) ];
  (* cold start / prompt clamping *)
  usage "u_cold_write_only"
    ~cache_support:[ ("prov/m1", true) ]
    [ asst "a1" "prov" "m1" None (Some (tok 0. 10. 0. 0. 40.)) ];
  usage "u_cold_no_prompt"
    ~cache_support:[ ("prov/m1", true) ]
    [ asst "a1" "prov" "m1" None (Some (tok 0. 10. 0. 0. 0.)) ];
  usage "u_cold_neg_input"
    ~cache_support:[ ("prov/m1", true) ]
    [ asst "a1" "prov" "m1" None (Some (tok (-100.) 200. 0. 0. 0.)) ];
  usage "u_cold_neg_read"
    ~cache_support:[ ("prov/m1", true) ]
    [ asst "a1" "prov" "m1" None (Some (tok 100. 0. 0. (-5.) 0.)) ];
  usage "u_not_cold_read_tiny"
    [ asst "a1" "prov" "m1" None
        (Some (tok 100. 0. 0. 4.9406564584124654e-324 0.)) ];
  usage "u_percent_clamped"
    [ asst "a1" "prov" "m1" None (Some (tok (-100.) 0. 0. 50. (-10.))) ];
  (* percent rounding through of_messages *)
  let pct label input read write =
    usage label
      [ asst "a1" "prov" "m1" None
          (Some (tok input 1. 0. read write)) ]
  in
  pct "u_pct_99" 1. 99. 0.;
  pct "u_pct_99_8" 1. 990. 0.;
  pct "u_pct_99_9" 1. 9999. 0.;
  pct "u_pct_100" 0. 50. 0.;
  pct "u_pct_12_5" 175. 25. 0.;
  pct "u_pct_12_4" 219. 31. 0.;
  pct "u_pct_0_5" 199. 1. 0.;
  pct "u_pct_0_4" 249. 1. 0.;
  (* ---- last_assistant_with_usage direct ---- *)
  last "last_empty" [];
  last "last_single"
    [ asst "a1" "prov" "m1" (Some "v") (Some (tok 1.5 2.5 3.5 4.5 5.5)) ];
  last "last_boundary_unknown" ~boundary:"nope"
    [ asst "a1" "prov" "m1" None (Some plain) ];
  last "last_after_compaction"
    [ asst "a1" "prov" "m1" None (Some plain);
      compaction "c1" completed;
      asst "a2" "prov" "m2" None (Some (tok 7. 8. 9. 10. 11.)) ];
  last "last_before_boundary" ~boundary:"a2"
    [ asst "a1" "prov" "m1" None (Some (tok 7. 8. 9. 10. 11.));
      asst "a2" "prov" "m2" None (Some plain) ];
  last "last_other_messages"
    [ user "u1"; system "s1";
      asst "a1" "prov" "m1" None (Some plain); user "u2" ];
  (* ---- model_key ---- *)
  line "key_plain"
    (esc (Context_usage.model_key (model "prov" "m1" None)));
  line "key_variant_ignored"
    (esc (Context_usage.model_key (model "prov" "m1" (Some "fast"))));
  line "key_slashes"
    (esc (Context_usage.model_key (model "a/b" "c/d" None)));
  line "key_empty" (esc (Context_usage.model_key (model "" "" None)));
  (* ---- cost_tiers_price_cache ---- *)
  let cost tier_size cache_read cache_write : Models_catalog.cost =
    { tier_size; input = 1.; output = 2.; cache_read; cache_write }
  in
  let tiers label costs =
    line label (b (Context_usage.cost_tiers_price_cache costs))
  in
  tiers "tiers_empty" [];
  tiers "tiers_zero" [ cost None 0. 0. ];
  tiers "tiers_read" [ cost None 0.5 0. ];
  tiers "tiers_write" [ cost (Some 100) 0. 0.5 ];
  tiers "tiers_negative" [ cost None (-1.) (-2.) ];
  tiers "tiers_nan" [ cost None nan nan ];
  tiers "tiers_tiny" [ cost None 4.9406564584124654e-324 0. ];
  tiers "tiers_second" [ cost None 0. 0.; cost None 0. 1. ];
  tiers "tiers_inf" [ cost None infinity 0. ];
  (* ---- cache_hit_percent direct (Tui_util stub) ---- *)
  let hit label input cache_read cache_write =
    line label
      (opt_str
         (Tui_util.cache_hit_percent ~input ~cache_read
            ~cache_write))
  in
  hit "hit_zero_prompt" 0. 0. 0.;
  hit "hit_neg_all" (-1.) (-2.) (-3.);
  hit "hit_half" 50. 50. 0.;
  hit "hit_99" 1. 99. 0.;
  hit "hit_99_95" 1. 1999. 0.;
  hit "hit_99_99" 1. 9999. 0.;
  hit "hit_100" 0. 10. 5.;
  hit "hit_round_tie" 175. 25. 0.;
  hit "hit_round_down" 219. 31. 0.;
  hit "hit_nan_read" 100. nan 0.;
  hit "hit_nan_input" nan 50. 0.;
  hit "hit_inf_read" 100. infinity 0.;
  hit "hit_inf_input" infinity 50. 0.;
  hit "hit_write_only" 0. 0. 10.
