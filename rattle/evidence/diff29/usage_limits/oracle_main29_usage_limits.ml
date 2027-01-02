(* Slice 29 differential driver (oracle side):
   usage_limits (346 lines). Scenario-for-scenario mirror
   of slice29_usage_limits_rattle.inc; probe scenarios
   from probe_usage_limits.ml plus counterexample
   supplements (section8). Prints hex so non-UTF8 bytes
   are exact; floats print as Int64 bits. Compile beside
   verbatim copies of cat-sla lib/json.ml and
   lib/usage_limits.ml plus verbatim-subset stubs
   credential.ml (value type), identity.ml
   (parse_iso8601_ms), connect.ml (console_server /
   console_headers):
   ocamlc -w -a -thread -I +unix unix.cma threads.cma
     json.ml credential.ml identity.ml connect.ml
     usage_limits.ml oracle_main.ml
   where oracle_main.ml is this file plus
   let () = slice29_usage_limits_run (). *)
module S29U = Usage_limits

let s29_hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let s29_p l s = Printf.printf "%s %s\n" l (s29_hex s)
let s29_pi l i = Printf.printf "%s %d\n" l i
let s29_pb l b = Printf.printf "%s %b\n" l b
let s29_pf l f = s29_p l (Int64.to_string (Int64.bits_of_float f))
let s29_pfo l = function None -> s29_p l "<none>" | Some f -> s29_pf l f
let s29_pio l = function None -> s29_p l "<none>" | Some i -> s29_pi l i
let s29_pso l = function None -> s29_p l "<none>" | Some s -> s29_p l s

let s29_fbits f = Int64.to_string (Int64.bits_of_float f)
let s29_opt_f = function None -> "<none>" | Some f -> s29_fbits f
let s29_opt_s = function None -> "<none>" | Some s -> s

let s29_meter_repr (m : S29U.meter) =
  String.concat "|"
    [ s29_fbits m.percent; string_of_bool m.limited;
      string_of_int m.resets_at ]

let s29_model_repr (m : S29U.budget_model) =
  String.concat "|"
    [ m.provider_id; m.model_id; m.name; s29_opt_f m.spent ]

let s29_budget_repr (b : S29U.budget) =
  String.concat "|"
    ([ b.id; s29_fbits b.limit; s29_fbits b.spent; b.scope; b.per;
       b.coverage ]
     @ List.map s29_model_repr b.models
     @ [ "vendors=" ^ String.concat "," b.vendors;
         s29_opt_f b.input_price_at_least; string_of_bool b.picked;
         string_of_bool b.shared; string_of_int b.resets_at ])

let s29_go_repr (g : S29U.go) =
  String.concat "/"
    [ s29_meter_repr g.rolling; s29_meter_repr g.weekly;
      s29_meter_repr g.monthly ]

let s29_info_repr (i : S29U.info) =
  String.concat "|"
    ([ i.workspace_id; s29_opt_s i.workspace_name; i.usage_url;
       (match i.go with None -> "<nogo>" | Some g -> s29_go_repr g) ]
     @ List.map s29_budget_repr i.budgets)

let s29_unavail_repr (e : S29U.unavailable) = e.tag ^ "|" ^ e.message

(* ---------- origin_of / metadata_of / access_of ---------- *)
let s29_section1 () =
  List.iteri
    (fun i url -> s29_p (Printf.sprintf "origin%02d" i) (S29U.origin_of url))
    [ ""; "a"; "a/b"; "https://x"; "https://x/"; "https://x/y/z";
      "//host/path"; "//host"; "/"; "//"; "///a"; "a//b";
      "https:/x"; "https://x?y/z"; "://"; "a://b/c";
      "https://x:8080/p?q=1"; "\255\254://h/p"; "x//"; "//h//p";
      "a/b//c"; ":/"; ":///" ];
  let metas =
    [ None; Some []; Some [ ("orgID", Json.String "ws1") ];
      Some [ ("a", Json.Number "1"); ("b", Json.Bool true) ] ]
  in
  List.iteri
    (fun i metadata ->
      let creds =
        [ ("key", Credential.Key { key = "K\255"; metadata });
          ( "oauth",
            Credential.OAuth
              { method_id = "m"; refresh = "r"; access = "A";
                expires = 7; metadata } );
          ( "ext",
            Credential.External { method_id = "e"; metadata } ) ]
      in
      List.iter
        (fun (name, cred) ->
          s29_p
            (Printf.sprintf "meta%d-%s" i name)
            (String.concat ","
               (List.map
                  (fun (k, v) -> k ^ "=" ^ Json.to_string v)
                  (S29U.metadata_of cred)));
          s29_p (Printf.sprintf "access%d-%s" i name) (S29U.access_of cred))
        creds)
    metas;
  let e = S29U.unavailable "boom \255" in
  s29_p "unavail" (s29_unavail_repr e);
  s29_p "unavail-empty" (s29_unavail_repr (S29U.unavailable ""))

(* ---------- field helpers ---------- *)
let s29_section2 () =
  let fields =
    [ ("n", Json.Number "1.5"); ("negzero", Json.Number "-0");
      ("big", Json.Number "1e999"); ("negbig", Json.Number "-1e999");
      ("nan", Json.Number "nan"); ("inf", Json.Number "inf");
      ("hex", Json.Number "0x10"); ("strnum", Json.String "5");
      ("s", Json.String "hi"); ("b", Json.Bool true);
      ("dup", Json.String "first"); ("dup", Json.String "second");
      ("null", Json.Null); ("arr", Json.Array []);
      ("date", Json.String "2027-01-02T03:04:05Z") ]
  in
  List.iter
    (fun name ->
      s29_pfo ("finite-" ^ name) (S29U.finite_field fields name);
      s29_pso ("string-" ^ name) (S29U.string_field fields name);
      (match S29U.bool_field fields name with
       | None -> s29_p ("bool-" ^ name) "<none>"
       | Some b -> s29_pb ("bool-" ^ name) b);
      s29_pio ("date-" ^ name) (S29U.date_field fields name))
    [ "n"; "negzero"; "big"; "negbig"; "nan"; "inf"; "hex";
      "strnum"; "s"; "b"; "dup"; "null"; "arr"; "date"; "absent" ];
  List.iteri
    (fun i (value, allowed) ->
      s29_pso
        (Printf.sprintf "lit%02d" i)
        (S29U.literal_field [ ("k", Json.String value) ] "k" allowed))
    [ ("each", [ "each"; "combined" ]); ("Each", [ "each" ]);
      ("", [ "" ]); ("x", []); ("x", [ "y"; "x"; "x" ]);
      (" each", [ "each" ]) ];
  s29_pso "lit-nonstring"
    (S29U.literal_field [ ("k", Json.Number "1") ] "k" [ "1" ]);
  s29_pso "lit-absent" (S29U.literal_field [] "k" [ "1" ])

(* ---------- date_field / parse_iso8601_ms quirks ---------- *)
let s29_section3 () =
  List.iteri
    (fun i text ->
      s29_pio
        (Printf.sprintf "iso%02d" i)
        (S29U.date_field [ ("d", Json.String text) ] "d"))
    [ "2027-01-02T03:04:05Z"; "2027-01-02 03:04:05";
      "2027-01-02X03:04:05"; "2027/01/02T03:04:05";
      "2027-13-02T03:04:05Z"; "2027-01-99T03:04:05Z";
      "2027-01-02T99:99:99Z"; "2027-00-00T00:00:00Z";
      "0000-01-01T00:00:00Z"; "9999-12-31T23:59:59Z";
      "2027-01-02T03:04:05.5Z"; "2027-01-02T03:04:05.1234Z";
      "2027-01-02T03:04:05.Z"; "2027-01-02T03:04:05.";
      "2027-01-02T03:04:05+05:30"; "2027-01-02T03:04:05-05:30";
      "2027-01-02T03:04:05+0530"; "2027-01-02T03:04:05+05";
      "2027-01-02T03:04:05+5"; "2027-01-02T03:04:05+05:3";
      "2027-01-02T03:04:05+05:300"; "2027-01-02T03:04:05+99:99";
      "2027-01-02T03:04:05z"; "2027-01-02T03:04:05UTC";
      "2027-01-02T03:04:05+05:30x"; "2027-01-02T03:04";
      "2027-01-02"; ""; "abcd-01-02T03:04:05Z";
      "0x27-01-02T03:04:05Z"; "2027- 1-02T03:04:05Z";
      "2027-+1-02T03:04:05Z"; "2027-1_-02T03:04:05Z";
      "-001-01-01T00:00:00Z"; "2027-01-02T03:04:05.000Z";
      "2027-01-02T03:04:05.999999999Z";
      "1969-12-31T23:59:59Z"; "1970-01-01T00:00:00.001Z";
      "2027-02-29T00:00:00Z"; "2028-02-29T00:00:00Z";
      "2027-01-02T03:04:05+00:00"; "2027-01-02T03:04:05-00:30";
      " 2027-01-02T03:04:05Z"; "2027-01-02T03:04:05+5:30";
      "2027-01-02T03:04:05++05:30"; "2027-01-02T03:04:05+ab:cd" ]

(* ---------- budget_of_json / meter_of_json ---------- *)
let s29_budget_json ?(id = "\"r1\"") ?(limit = "100") ?(spent = "12.5")
    ?(scope = "\"each\"") ?(per = "\"set\"")
    ?(coverage = "\"all\"") ?(models = "[]") ?(vendors = "[]")
    ?(picked = "true") ?(shared = "false")
    ?(resets = "\"2027-02-01T00:00:00Z\"") ?(extra = "") () =
  Printf.sprintf
    "{\"ruleID\":%s,\"limitDollars\":%s,\"spentDollars\":%s,\
     \"scope\":%s,\"per\":%s,\"coverage\":%s,\"models\":%s,\
     \"vendors\":%s,\"picked\":%s,\"shared\":%s,\"resetsAt\":%s%s}"
    id limit spent scope per coverage models vendors picked shared
    resets extra

let s29_parse_exn s =
  match Json.parse s with Ok v -> v | Error _ -> Json.Null

let s29_pbudget label text =
  match S29U.budget_of_json (s29_parse_exn text) with
  | None -> s29_p label "<none>"
  | Some b -> s29_p label (s29_budget_repr b)

let s29_pmeter label text =
  match S29U.meter_of_json (s29_parse_exn text) with
  | None -> s29_p label "<none>"
  | Some m -> s29_p label (s29_meter_repr m)

let s29_section4 () =
  s29_pbudget "bud-ok" (s29_budget_json ());
  s29_pbudget "bud-full"
    (s29_budget_json ~limit:"-0" ~spent:"0" ~scope:"\"combined\""
       ~per:"\"model\"" ~coverage:"\"models\""
       ~models:
         "[{\"providerID\":\"p1\",\"modelID\":\"m1\",\"name\":\"N1\",\
          \"spentDollars\":1.25},{\"providerID\":\"p2\",\
          \"modelID\":\"m2\",\"name\":\"N2\"}]"
       ~vendors:"[{\"name\":\"v1\"},{\"name\":\"v2\",\"x\":1}]"
       ~picked:"false" ~shared:"true"
       ~extra:",\"inputPriceAtLeast\":2.5,\"unknown\":[1]" ());
  s29_pbudget "bud-price-bad"
    (s29_budget_json ~extra:",\"inputPriceAtLeast\":\"x\"" ());
  s29_pbudget "bud-price-inf"
    (s29_budget_json ~extra:",\"inputPriceAtLeast\":1e999" ());
  s29_pbudget "bud-price-neg"
    (s29_budget_json ~extra:",\"inputPriceAtLeast\":-3" ());
  List.iteri
    (fun i text -> s29_pbudget (Printf.sprintf "budbad%02d" i) text)
    [ s29_budget_json ~id:"1" (); s29_budget_json ~id:"\"\"" ();
      s29_budget_json ~limit:"\"100\"" (); s29_budget_json ~limit:"1e999" ();
      s29_budget_json ~limit:"null" (); s29_budget_json ~spent:"true" ();
      s29_budget_json ~scope:"\"Each\"" ();
      s29_budget_json ~scope:"\"each \"" ();
      s29_budget_json ~per:"\"models\"" ();
      s29_budget_json ~coverage:"\"set\"" ();
      s29_budget_json ~models:"{}" ();
      s29_budget_json ~models:"[1]" ();
      s29_budget_json ~models:"[{\"providerID\":\"p\",\"modelID\":\"m\"}]" ();
      s29_budget_json
        ~models:
          "[{\"providerID\":\"p\",\"modelID\":\"m\",\"name\":1}]" ();
      s29_budget_json
        ~models:
          "[{\"providerID\":\"p\",\"modelID\":\"m\",\"name\":\"n\",\
           \"spentDollars\":1e999}]" ();
      s29_budget_json ~vendors:"\"v\"" ();
      s29_budget_json ~vendors:"[{\"name\":1}]" ();
      s29_budget_json ~vendors:"[\"v\"]" ();
      s29_budget_json ~picked:"\"true\"" ();
      s29_budget_json ~shared:"0" ();
      s29_budget_json ~resets:"\"tomorrow\"" ();
      s29_budget_json ~resets:"123" ();
      "{}"; "[]"; "null"; "\"x\""; "42";
      "{\"ruleID\":\"r\"}" ];
  (* duplicate keys: direct construction, first wins *)
  let dup =
    Json.Object
      [ ("ruleID", Json.String "first");
        ("ruleID", Json.String "second");
        ("limitDollars", Json.Number "1");
        ("limitDollars", Json.Number "2");
        ("spentDollars", Json.Number "3"); ("scope", Json.String "each");
        ("per", Json.String "set"); ("coverage", Json.String "all");
        ("models", Json.Array []); ("vendors", Json.Array []);
        ("picked", Json.Bool true); ("shared", Json.Bool false);
        ("resetsAt", Json.String "2027-02-01T00:00:00Z") ]
  in
  (match S29U.budget_of_json dup with
   | None -> s29_p "bud-dup" "<none>"
   | Some b -> s29_p "bud-dup" (s29_budget_repr b));
  s29_pmeter "meter-ok"
    "{\"status\":\"ok\",\"percent\":42.5,\
     \"resetsAt\":\"2027-01-03T00:00:00Z\"}";
  s29_pmeter "meter-limited"
    "{\"status\":\"rate-limited\",\"percent\":100,\
     \"resetsAt\":\"2027-01-03T00:00:00.250+01:00\"}";
  List.iteri
    (fun i text -> s29_pmeter (Printf.sprintf "meterbad%02d" i) text)
    [ "{\"status\":\"OK\",\"percent\":1,\"resetsAt\":\"2027-01-03T00:00:00Z\"}";
      "{\"status\":\"ok\",\"percent\":1e999,\"resetsAt\":\"2027-01-03T00:00:00Z\"}";
      "{\"status\":\"ok\",\"percent\":\"1\",\"resetsAt\":\"2027-01-03T00:00:00Z\"}";
      "{\"status\":\"ok\",\"percent\":-0,\"resetsAt\":\"bad\"}";
      "{\"percent\":1,\"resetsAt\":\"2027-01-03T00:00:00Z\"}";
      "[]"; "null"; "{}" ];
  s29_pmeter "meter-negzero"
    "{\"status\":\"ok\",\"percent\":-0,\
     \"resetsAt\":\"2027-01-03T00:00:00Z\",\"extra\":true}"

(* ---------- scripted service ---------- *)
let s29_log = ref []
let s29_note s = s29_log := s :: !s29_log
let s29_flush_log label =
  List.iteri
    (fun i s -> s29_p (Printf.sprintf "%s-log%d" label i) s)
    (List.rev !s29_log);
  s29_log := []

let s29_headers_repr headers =
  String.concat "&" (List.map (fun (k, v) -> k ^ "=" ^ v) headers)

(* http script: queue of answers; Raise msg raises Failure msg *)
type s29_http_answer = S29Answer of (int * string, string) result | S29Raise of string

let s29_make_svc ?(cred = Ok None) ?(answers = []) ?(nows = [])
    ?(refresh_raise = None) ?(now_raise = false)
    ?(cred_raise = None) () =
  let answers = ref answers in
  let nows = ref nows in
  S29U.make_service
    ~credential:(fun () ->
      s29_note "credential";
      match cred_raise with
      | Some msg -> failwith msg
      | None -> cred)
    ~http:
      { S29U.get =
          (fun ~url ~headers ->
            s29_note ("get " ^ url ^ " ?" ^ s29_headers_repr headers);
            match !answers with
            | [] -> Error "no-script"
            | S29Answer a :: rest ->
                answers := rest;
                a
            | S29Raise msg :: rest ->
                answers := rest;
                failwith msg)
      }
    ~refresh:(fun arg ->
      s29_note ("refresh " ^ arg);
      match refresh_raise with
      | Some msg -> failwith msg
      | None -> ())
    ~now_ms:(fun () ->
      s29_note "now";
      if now_raise then failwith "now-boom"
      else
        match !nows with
        | [] -> 0
        | n :: rest ->
            nows := rest;
            n)

let s29_key_cred ?(key = "KEY") metadata =
  Credential.Key { key; metadata }

let s29_oauth_cred ?(access = "ACC") metadata =
  Credential.OAuth
    { method_id = "m"; refresh = "r"; access; expires = 0; metadata }

let s29_ws_meta extra =
  Some
    ([ ("orgID", Json.String "ws1");
       ("orgName", Json.String "Workspace One") ]
     @ extra)

let s29_budgets_body = "[" ^ s29_budget_json () ^ "]"

let s29_go_body =
  "{\"usage\":{\"rolling\":{\"status\":\"ok\",\"percent\":10,\
   \"resetsAt\":\"2027-01-03T00:00:00Z\"},\"weekly\":\
   {\"status\":\"rate-limited\",\"percent\":100,\
   \"resetsAt\":\"2027-01-09T00:00:00Z\"},\"monthly\":\
   {\"status\":\"ok\",\"percent\":55.5,\
   \"resetsAt\":\"2027-02-01T00:00:00Z\"}}}"

let s29_pget label svc =
  (match
     try `Ok (S29U.get svc) with Failure msg -> `Raised msg
   with
   | `Raised msg -> s29_p label ("raised|" ^ msg)
   | `Ok (Error e) -> s29_p label ("error|" ^ s29_unavail_repr e)
   | `Ok (Ok None) -> s29_p label "none"
   | `Ok (Ok (Some info)) -> s29_p label ("some|" ^ s29_info_repr info));
  s29_flush_log label

(* ---------- read_budgets / read_go direct ---------- *)
let s29_section5 () =
  let cred = s29_key_cred (s29_ws_meta []) in
  let run_budgets label answers ?(server = "https://srv/console")
      ?(cred = cred) () =
    let svc = s29_make_svc ~answers () in
    (match
       try `Ok (S29U.read_budgets svc ~server ~credential:cred)
       with Failure msg -> `Raised msg
     with
     | `Raised msg -> s29_p label ("raised|" ^ msg)
     | `Ok (Error e) -> s29_p label ("error|" ^ s29_unavail_repr e)
     | `Ok (Ok budgets) ->
         s29_p label
           ("ok|" ^ String.concat "/" (List.map s29_budget_repr budgets)));
    s29_flush_log label
  in
  run_budgets "rb-ok" [ S29Answer (Ok (200, s29_budgets_body)) ] ();
  run_budgets "rb-empty" [ S29Answer (Ok (204, "[]")) ] ();
  run_budgets "rb-two"
    [ S29Answer
        (Ok (201, "[" ^ s29_budget_json () ^ "," ^ s29_budget_json ~id:"\"r2\"" () ^ "]")) ]
    ();
  run_budgets "rb-403" [ S29Answer (Ok (403, "denied")) ] ();
  List.iter
    (fun status ->
      run_budgets
        (Printf.sprintf "rb-status%d" status)
        [ S29Answer (Ok (status, s29_budgets_body)) ] ())
    [ 199; 299; 300; 404; 500; 0; -1 ];
  run_budgets "rb-transport" [ S29Answer (Error "conn refused \255") ] ();
  run_budgets "rb-transport-empty" [ S29Answer (Error "") ] ();
  run_budgets "rb-raise" [ S29Raise "http-boom" ] ();
  List.iteri
    (fun i body ->
      run_budgets
        (Printf.sprintf "rb-body%02d" i)
        [ S29Answer (Ok (200, body)) ] ())
    [ ""; "not json"; "{}"; "null"; "42"; "[{}]";
      "[" ^ s29_budget_json () ^ ",{}]";
      "[{}, " ^ s29_budget_json () ^ "]";
      s29_budgets_body ^ " trailing";
      "// comment\n" ^ s29_budgets_body ];
  run_budgets "rb-slash-server" [ S29Answer (Ok (200, "[]")) ]
    ~server:"https://srv/console/" ();
  run_budgets "rb-oauth" [ S29Answer (Ok (200, "[]")) ]
    ~cred:(s29_oauth_cred (s29_ws_meta [])) ();
  run_budgets "rb-ext" [ S29Answer (Ok (200, "[]")) ]
    ~cred:
      (Credential.External
         { method_id = "e"; metadata = s29_ws_meta [] })
    ();
  run_budgets "rb-no-org" [ S29Answer (Ok (200, "[]")) ]
    ~cred:(s29_key_cred None) ();
  run_budgets "rb-org-nonstring" [ S29Answer (Ok (200, "[]")) ]
    ~cred:(s29_key_cred (Some [ ("orgID", Json.Number "3") ])) ();
  let run_go label answers ?(server = "https://srv/console")
      ?(cred = cred) ?(workspace_id = "ws1") () =
    let svc = s29_make_svc ~answers () in
    (match
       try `Ok (S29U.read_go svc ~server ~credential:cred ~workspace_id)
       with Failure msg -> `Raised msg
     with
     | `Raised msg -> s29_p label ("raised|" ^ msg)
     | `Ok (Error e) -> s29_p label ("error|" ^ s29_unavail_repr e)
     | `Ok (Ok None) -> s29_p label "none"
     | `Ok (Ok (Some g)) -> s29_p label ("some|" ^ s29_go_repr g));
    s29_flush_log label
  in
  run_go "rg-ok" [ S29Answer (Ok (200, s29_go_body)) ] ();
  run_go "rg-403" [ S29Answer (Ok (403, s29_go_body)) ] ();
  List.iter
    (fun status ->
      run_go
        (Printf.sprintf "rg-status%d" status)
        [ S29Answer (Ok (status, s29_go_body)) ] ())
    [ 199; 299; 300; 401; 500 ];
  run_go "rg-transport" [ S29Answer (Error "dns") ] ();
  run_go "rg-raise" [ S29Raise "go-boom" ] ();
  List.iteri
    (fun i body ->
      run_go (Printf.sprintf "rg-body%02d" i) [ S29Answer (Ok (200, body)) ] ())
    [ ""; "{}"; "{\"usage\":null}"; "{\"usage\":[]}";
      "{\"usage\":{\"rolling\":{\"status\":\"ok\",\"percent\":1,\
       \"resetsAt\":\"2027-01-03T00:00:00Z\"}}}";
      "{\"usage\":{\"rolling\":{\"status\":\"ok\",\"percent\":1,\
       \"resetsAt\":\"2027-01-03T00:00:00Z\"},\"weekly\":\
       {\"status\":\"ok\",\"percent\":2,\
       \"resetsAt\":\"2027-01-03T00:00:00Z\"},\"monthly\":\
       {\"status\":\"bogus\",\"percent\":3,\
       \"resetsAt\":\"2027-01-03T00:00:00Z\"}}}";
      "[]"; "null" ];
  run_go "rg-server-path" [ S29Answer (Ok (200, s29_go_body)) ]
    ~server:"https://srv/console/deep/path" ();
  run_go "rg-server-noscheme" [ S29Answer (Ok (200, s29_go_body)) ]
    ~server:"srv/console" ();
  run_go "rg-ext" [ S29Answer (Ok (403, "")) ]
    ~cred:
      (Credential.External
         { method_id = "e"; metadata = s29_ws_meta [] })
    ~workspace_id:"" ()

(* ---------- announce ---------- *)
let s29_section6 () =
  let svc = s29_make_svc ~nows:[ 1000; 60999; 61000; 61001; 121000 ] () in
  List.iteri
    (fun i ws ->
      (match
         try `Ok (S29U.announce svc ws) with Failure msg -> `Raised msg
       with
       | `Raised msg -> s29_p (Printf.sprintf "ann%d" i) ("raised|" ^ msg)
       | `Ok () -> s29_p (Printf.sprintf "ann%d" i) "ok");
      s29_flush_log (Printf.sprintf "ann%d" i))
    [ "ws1"; "ws1"; "ws1"; "ws2"; "ws1" ];
  (* clock going backwards: suppressed *)
  let svc = s29_make_svc ~nows:[ 100000; 0; 159999; 160000 ] () in
  List.iteri
    (fun i _ ->
      S29U.announce svc "ws";
      s29_flush_log (Printf.sprintf "annback%d" i))
    [ 0; 1; 2; 3 ];
  (* refresh raising: announced already replaced *)
  let svc =
    s29_make_svc ~nows:[ 5000; 6000; 65000 ]
      ~refresh_raise:(Some "refresh-boom") ()
  in
  List.iteri
    (fun i _ ->
      (match
         try `Ok (S29U.announce svc "ws") with Failure msg -> `Raised msg
       with
       | `Raised msg -> s29_p (Printf.sprintf "annraise%d" i) ("raised|" ^ msg)
       | `Ok () -> s29_p (Printf.sprintf "annraise%d" i) "ok");
      s29_flush_log (Printf.sprintf "annraise%d" i))
    [ 0; 1; 2 ];
  let svc = s29_make_svc ~now_raise:true () in
  (match
     try `Ok (S29U.announce svc "ws") with Failure msg -> `Raised msg
   with
   | `Raised msg -> s29_p "ann-nowraise" ("raised|" ^ msg)
   | `Ok () -> s29_p "ann-nowraise" "ok");
  s29_flush_log "ann-nowraise"

(* ---------- get ---------- *)
let s29_section7 () =
  s29_pget "get-cred-error"
    (s29_make_svc ~cred:(Error "resolve failed") ());
  s29_pget "get-cred-error-empty" (s29_make_svc ~cred:(Error "") ());
  s29_pget "get-cred-raise" (s29_make_svc ~cred_raise:(Some "cred-boom") ());
  s29_pget "get-none" (s29_make_svc ());
  s29_pget "get-ext"
    (s29_make_svc
       ~cred:
         (Ok
            (Some
               (Credential.External
                  { method_id = "e"; metadata = s29_ws_meta [] })))
       ());
  s29_pget "get-no-org"
    (s29_make_svc ~cred:(Ok (Some (s29_key_cred None))) ());
  s29_pget "get-org-nonstring"
    (s29_make_svc
       ~cred:
         (Ok (Some (s29_key_cred (Some [ ("orgID", Json.Bool true) ]))))
       ());
  s29_pget "get-org-dup-nonstring-first"
    (s29_make_svc
       ~cred:
         (Ok
            (Some
               (s29_key_cred
                  (Some
                     [ ("orgID", Json.Number "1");
                       ("orgID", Json.String "ws1") ]))))
       ());
  let ok_answers =
    [ S29Answer (Ok (200, s29_budgets_body)); S29Answer (Ok (200, s29_go_body)) ]
  in
  s29_pget "get-ok"
    (s29_make_svc ~cred:(Ok (Some (s29_key_cred (s29_ws_meta []))))
       ~answers:ok_answers ~nows:[ 1000 ] ());
  s29_pget "get-ok-oauth"
    (s29_make_svc ~cred:(Ok (Some (s29_oauth_cred (s29_ws_meta []))))
       ~answers:ok_answers ~nows:[ 1000 ] ());
  s29_pget "get-go-none"
    (s29_make_svc ~cred:(Ok (Some (s29_key_cred (s29_ws_meta []))))
       ~answers:
         [ S29Answer (Ok (200, s29_budgets_body)); S29Answer (Ok (403, "")) ]
       ~nows:[ 1000 ] ());
  s29_pget "get-budgets-403-go-ok"
    (s29_make_svc ~cred:(Ok (Some (s29_key_cred (s29_ws_meta []))))
       ~answers:[ S29Answer (Ok (403, "")); S29Answer (Ok (200, s29_go_body)) ]
       ~nows:[ 1000 ] ());
  s29_pget "get-budgets-error"
    (s29_make_svc ~cred:(Ok (Some (s29_key_cred (s29_ws_meta []))))
       ~answers:[ S29Answer (Error "down") ] ());
  s29_pget "get-go-error"
    (s29_make_svc ~cred:(Ok (Some (s29_key_cred (s29_ws_meta []))))
       ~answers:
         [ S29Answer (Ok (200, s29_budgets_body));
           S29Answer (Ok (500, "x")) ]
       ());
  s29_pget "get-http-raise-budgets"
    (s29_make_svc ~cred:(Ok (Some (s29_key_cred (s29_ws_meta []))))
       ~answers:[ S29Raise "http-boom" ] ());
  s29_pget "get-http-raise-go"
    (s29_make_svc ~cred:(Ok (Some (s29_key_cred (s29_ws_meta []))))
       ~answers:[ S29Answer (Ok (200, "[]")); S29Raise "go-boom" ] ());
  s29_pget "get-refresh-raise"
    (s29_make_svc ~cred:(Ok (Some (s29_key_cred (s29_ws_meta []))))
       ~answers:ok_answers ~nows:[ 1000 ]
       ~refresh_raise:(Some "refresh-boom") ());
  s29_pget "get-now-raise-go"
    (s29_make_svc ~cred:(Ok (Some (s29_key_cred (s29_ws_meta []))))
       ~answers:ok_answers ~now_raise:true ());
  s29_pget "get-now-raise-nogo"
    (s29_make_svc ~cred:(Ok (Some (s29_key_cred (s29_ws_meta []))))
       ~answers:
         [ S29Answer (Ok (200, "[]")); S29Answer (Ok (403, "")) ]
       ~now_raise:true ());
  (* orgName variants + server metadata variants *)
  let variant label metadata =
    s29_pget label
      (s29_make_svc ~cred:(Ok (Some (s29_key_cred metadata)))
         ~answers:
           [ S29Answer (Ok (200, "[]")); S29Answer (Ok (403, "")) ]
         ())
  in
  variant "get-name-absent" (Some [ ("orgID", Json.String "ws1") ]);
  variant "get-name-nonstring"
    (Some
       [ ("orgID", Json.String "ws1"); ("orgName", Json.Number "2") ]);
  variant "get-name-empty"
    (Some
       [ ("orgID", Json.String "ws1"); ("orgName", Json.String "") ]);
  variant "get-org-empty"
    (Some [ ("orgID", Json.String ""); ("orgName", Json.String "N") ]);
  variant "get-server-custom"
    (s29_ws_meta [ ("server", Json.String "https://custom.example/base") ]);
  variant "get-server-legacy"
    (s29_ws_meta
       [ ("server", Json.String "https://console.opencode.ai") ]);
  variant "get-server-legacy-path"
    (s29_ws_meta
       [ ("server", Json.String "https://console.opencode.ai/foo") ]);
  variant "get-server-legacy-prefix-only"
    (s29_ws_meta
       [ ("server", Json.String "https://console.opencode.ai.evil/x") ]);
  variant "get-server-nonstring"
    (s29_ws_meta [ ("server", Json.Number "1") ]);
  variant "get-server-empty"
    (s29_ws_meta [ ("server", Json.String "") ]);
  variant "get-server-trailing-slash"
    (s29_ws_meta [ ("server", Json.String "https://srv/") ]);
  (* announce throttle across get calls, same service *)
  let svc =
    s29_make_svc ~cred:(Ok (Some (s29_key_cred (s29_ws_meta []))))
      ~answers:(ok_answers @ ok_answers @ ok_answers)
      ~nows:[ 1000; 30000; 61000 ] ()
  in
  s29_pget "get-throttle1" svc;
  s29_pget "get-throttle2" svc;
  s29_pget "get-throttle3" svc

(* ---------- counterexample supplements ---------- *)
let s29_section8 () =
  (* announce at 63-bit extremes: subtraction wraps *)
  let svc =
    s29_make_svc
      ~nows:
        [ 4611686018427357903; -4611686018427357904;
          -4611686018427297905; -4611686018427297904 ]
      ()
  in
  List.iteri
    (fun i _ ->
      S29U.announce svc "";
      s29_flush_log (Printf.sprintf "xann%d" i))
    [ 0; 1; 2; 3 ];
  (* duplicate orgID, string first: proceeds with first *)
  s29_pget "x-org-dup-string-first"
    (s29_make_svc
       ~cred:
         (Ok
            (Some
               (s29_key_cred
                  (Some
                     [ ("orgID", Json.String "ws1");
                       ("orgID", Json.Number "1") ]))))
       ~answers:
         [ S29Answer (Ok (200, "[]")); S29Answer (Ok (403, "")) ]
       ());
  (* duplicate usage / rolling keys in Go body: parse dedup *)
  let cred = s29_key_cred (s29_ws_meta []) in
  let svc =
    s29_make_svc
      ~answers:
        [ S29Answer
            (Ok
               ( 200,
                 "{\"usage\":null,\"usage\":{\"rolling\":                  {\"status\":\"rate-limited\",\"percent\":1,                  \"resetsAt\":\"2027-01-03T00:00:00Z\"},                  \"rolling\":{\"status\":\"ok\",                  \"percent\":2,                  \"resetsAt\":\"2027-01-03T00:00:00Z\"},                  \"weekly\":{\"status\":\"ok\",                  \"percent\":3,                  \"resetsAt\":\"2027-01-03T00:00:00Z\"},                  \"monthly\":{\"status\":\"ok\",                  \"percent\":4,                  \"resetsAt\":\"2027-01-03T00:00:00Z\"}}}" )) ]
      ()
  in
  (match
     S29U.read_go svc ~server:"https://srv/console" ~credential:cred
       ~workspace_id:"ws1"
   with
   | Ok (Some g) -> s29_p "x-go-dup" (s29_go_repr g)
   | Ok None -> s29_p "x-go-dup" "none"
   | Error e -> s29_p "x-go-dup" ("error|" ^ s29_unavail_repr e));
  s29_flush_log "x-go-dup";
  s29_pfo "x-finite-hexfloat"
    (S29U.finite_field [ ("n", Json.Number "0x1p4") ] "n");
  s29_pmeter "x-meter-huge"
    "{\"status\":\"ok\",\"percent\":1e308,     \"resetsAt\":\"2027-01-03T00:00:00Z\"}";
  List.iteri
    (fun i text ->
      s29_pio
        (Printf.sprintf "xiso%d" i)
        (S29U.date_field [ ("d", Json.String text) ] "d"))
    [ "2027-01-02T03:04:05+:"; "2027-01-02T03:04:05+:30";
      "2027-01-02T03:04:05.5x"; "2027-01-02T03:04:05+::";
      "2027-01-02T03:04:05-00:00" ]


let slice29_usage_limits_run () =
  s29_section1 ();
  s29_section2 ();
  s29_section3 ();
  s29_section4 ();
  s29_section5 ();
  s29_section6 ();
  s29_section7 ();
  s29_section8 ()
let () = slice29_usage_limits_run ()
