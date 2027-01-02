(* Slice 29 semantic probe: usage_limits (346 lines). Prints
   hex so non-UTF8 bytes are exact; floats print as Int64
   bits. Oracle copies json.ml/usage_limits.ml verbatim beside
   this file; credential.ml/identity.ml/connect.ml are verbatim
   subsets (value type / parse_iso8601_ms / console_server +
   console_headers). *)
module U = Usage_limits

let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let p l s = Printf.printf "%s %s\n" l (hex s)
let pi l i = Printf.printf "%s %d\n" l i
let pb l b = Printf.printf "%s %b\n" l b
let pf l f = p l (Int64.to_string (Int64.bits_of_float f))
let pfo l = function None -> p l "<none>" | Some f -> pf l f
let pio l = function None -> p l "<none>" | Some i -> pi l i
let pso l = function None -> p l "<none>" | Some s -> p l s

let fbits f = Int64.to_string (Int64.bits_of_float f)
let opt_f = function None -> "<none>" | Some f -> fbits f
let opt_s = function None -> "<none>" | Some s -> s

let meter_repr (m : U.meter) =
  String.concat "|"
    [ fbits m.percent; string_of_bool m.limited;
      string_of_int m.resets_at ]

let model_repr (m : U.budget_model) =
  String.concat "|"
    [ m.provider_id; m.model_id; m.name; opt_f m.spent ]

let budget_repr (b : U.budget) =
  String.concat "|"
    ([ b.id; fbits b.limit; fbits b.spent; b.scope; b.per;
       b.coverage ]
     @ List.map model_repr b.models
     @ [ "vendors=" ^ String.concat "," b.vendors;
         opt_f b.input_price_at_least; string_of_bool b.picked;
         string_of_bool b.shared; string_of_int b.resets_at ])

let go_repr (g : U.go) =
  String.concat "/"
    [ meter_repr g.rolling; meter_repr g.weekly;
      meter_repr g.monthly ]

let info_repr (i : U.info) =
  String.concat "|"
    ([ i.workspace_id; opt_s i.workspace_name; i.usage_url;
       (match i.go with None -> "<nogo>" | Some g -> go_repr g) ]
     @ List.map budget_repr i.budgets)

let unavail_repr (e : U.unavailable) = e.tag ^ "|" ^ e.message

(* ---------- origin_of / metadata_of / access_of ---------- *)
let section1 () =
  List.iteri
    (fun i url -> p (Printf.sprintf "origin%02d" i) (U.origin_of url))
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
          p
            (Printf.sprintf "meta%d-%s" i name)
            (String.concat ","
               (List.map
                  (fun (k, v) -> k ^ "=" ^ Json.to_string v)
                  (U.metadata_of cred)));
          p (Printf.sprintf "access%d-%s" i name) (U.access_of cred))
        creds)
    metas;
  let e = U.unavailable "boom \255" in
  p "unavail" (unavail_repr e);
  p "unavail-empty" (unavail_repr (U.unavailable ""))

(* ---------- field helpers ---------- *)
let section2 () =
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
      pfo ("finite-" ^ name) (U.finite_field fields name);
      pso ("string-" ^ name) (U.string_field fields name);
      (match U.bool_field fields name with
       | None -> p ("bool-" ^ name) "<none>"
       | Some b -> pb ("bool-" ^ name) b);
      pio ("date-" ^ name) (U.date_field fields name))
    [ "n"; "negzero"; "big"; "negbig"; "nan"; "inf"; "hex";
      "strnum"; "s"; "b"; "dup"; "null"; "arr"; "date"; "absent" ];
  List.iteri
    (fun i (value, allowed) ->
      pso
        (Printf.sprintf "lit%02d" i)
        (U.literal_field [ ("k", Json.String value) ] "k" allowed))
    [ ("each", [ "each"; "combined" ]); ("Each", [ "each" ]);
      ("", [ "" ]); ("x", []); ("x", [ "y"; "x"; "x" ]);
      (" each", [ "each" ]) ];
  pso "lit-nonstring"
    (U.literal_field [ ("k", Json.Number "1") ] "k" [ "1" ]);
  pso "lit-absent" (U.literal_field [] "k" [ "1" ])

(* ---------- date_field / parse_iso8601_ms quirks ---------- *)
let section3 () =
  List.iteri
    (fun i text ->
      pio
        (Printf.sprintf "iso%02d" i)
        (U.date_field [ ("d", Json.String text) ] "d"))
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
let budget_json ?(id = "\"r1\"") ?(limit = "100") ?(spent = "12.5")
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

let parse_exn s =
  match Json.parse s with Ok v -> v | Error _ -> Json.Null

let pbudget label text =
  match U.budget_of_json (parse_exn text) with
  | None -> p label "<none>"
  | Some b -> p label (budget_repr b)

let pmeter label text =
  match U.meter_of_json (parse_exn text) with
  | None -> p label "<none>"
  | Some m -> p label (meter_repr m)

let section4 () =
  pbudget "bud-ok" (budget_json ());
  pbudget "bud-full"
    (budget_json ~limit:"-0" ~spent:"0" ~scope:"\"combined\""
       ~per:"\"model\"" ~coverage:"\"models\""
       ~models:
         "[{\"providerID\":\"p1\",\"modelID\":\"m1\",\"name\":\"N1\",\
          \"spentDollars\":1.25},{\"providerID\":\"p2\",\
          \"modelID\":\"m2\",\"name\":\"N2\"}]"
       ~vendors:"[{\"name\":\"v1\"},{\"name\":\"v2\",\"x\":1}]"
       ~picked:"false" ~shared:"true"
       ~extra:",\"inputPriceAtLeast\":2.5,\"unknown\":[1]" ());
  pbudget "bud-price-bad"
    (budget_json ~extra:",\"inputPriceAtLeast\":\"x\"" ());
  pbudget "bud-price-inf"
    (budget_json ~extra:",\"inputPriceAtLeast\":1e999" ());
  pbudget "bud-price-neg"
    (budget_json ~extra:",\"inputPriceAtLeast\":-3" ());
  List.iteri
    (fun i text -> pbudget (Printf.sprintf "budbad%02d" i) text)
    [ budget_json ~id:"1" (); budget_json ~id:"\"\"" ();
      budget_json ~limit:"\"100\"" (); budget_json ~limit:"1e999" ();
      budget_json ~limit:"null" (); budget_json ~spent:"true" ();
      budget_json ~scope:"\"Each\"" ();
      budget_json ~scope:"\"each \"" ();
      budget_json ~per:"\"models\"" ();
      budget_json ~coverage:"\"set\"" ();
      budget_json ~models:"{}" ();
      budget_json ~models:"[1]" ();
      budget_json ~models:"[{\"providerID\":\"p\",\"modelID\":\"m\"}]" ();
      budget_json
        ~models:
          "[{\"providerID\":\"p\",\"modelID\":\"m\",\"name\":1}]" ();
      budget_json
        ~models:
          "[{\"providerID\":\"p\",\"modelID\":\"m\",\"name\":\"n\",\
           \"spentDollars\":1e999}]" ();
      budget_json ~vendors:"\"v\"" ();
      budget_json ~vendors:"[{\"name\":1}]" ();
      budget_json ~vendors:"[\"v\"]" ();
      budget_json ~picked:"\"true\"" ();
      budget_json ~shared:"0" ();
      budget_json ~resets:"\"tomorrow\"" ();
      budget_json ~resets:"123" ();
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
  (match U.budget_of_json dup with
   | None -> p "bud-dup" "<none>"
   | Some b -> p "bud-dup" (budget_repr b));
  pmeter "meter-ok"
    "{\"status\":\"ok\",\"percent\":42.5,\
     \"resetsAt\":\"2027-01-03T00:00:00Z\"}";
  pmeter "meter-limited"
    "{\"status\":\"rate-limited\",\"percent\":100,\
     \"resetsAt\":\"2027-01-03T00:00:00.250+01:00\"}";
  List.iteri
    (fun i text -> pmeter (Printf.sprintf "meterbad%02d" i) text)
    [ "{\"status\":\"OK\",\"percent\":1,\"resetsAt\":\"2027-01-03T00:00:00Z\"}";
      "{\"status\":\"ok\",\"percent\":1e999,\"resetsAt\":\"2027-01-03T00:00:00Z\"}";
      "{\"status\":\"ok\",\"percent\":\"1\",\"resetsAt\":\"2027-01-03T00:00:00Z\"}";
      "{\"status\":\"ok\",\"percent\":-0,\"resetsAt\":\"bad\"}";
      "{\"percent\":1,\"resetsAt\":\"2027-01-03T00:00:00Z\"}";
      "[]"; "null"; "{}" ];
  pmeter "meter-negzero"
    "{\"status\":\"ok\",\"percent\":-0,\
     \"resetsAt\":\"2027-01-03T00:00:00Z\",\"extra\":true}"

(* ---------- scripted service ---------- *)
let log = ref []
let note s = log := s :: !log
let flush_log label =
  List.iteri
    (fun i s -> p (Printf.sprintf "%s-log%d" label i) s)
    (List.rev !log);
  log := []

let headers_repr headers =
  String.concat "&" (List.map (fun (k, v) -> k ^ "=" ^ v) headers)

(* http script: queue of answers; Raise msg raises Failure msg *)
type http_answer = Answer of (int * string, string) result | Raise of string

let make_svc ?(cred = Ok None) ?(answers = []) ?(nows = [])
    ?(refresh_raise = None) ?(now_raise = false)
    ?(cred_raise = None) () =
  let answers = ref answers in
  let nows = ref nows in
  U.make_service
    ~credential:(fun () ->
      note "credential";
      match cred_raise with
      | Some msg -> failwith msg
      | None -> cred)
    ~http:
      { U.get =
          (fun ~url ~headers ->
            note ("get " ^ url ^ " ?" ^ headers_repr headers);
            match !answers with
            | [] -> Error "no-script"
            | Answer a :: rest ->
                answers := rest;
                a
            | Raise msg :: rest ->
                answers := rest;
                failwith msg)
      }
    ~refresh:(fun arg ->
      note ("refresh " ^ arg);
      match refresh_raise with
      | Some msg -> failwith msg
      | None -> ())
    ~now_ms:(fun () ->
      note "now";
      if now_raise then failwith "now-boom"
      else
        match !nows with
        | [] -> 0
        | n :: rest ->
            nows := rest;
            n)

let key_cred ?(key = "KEY") metadata =
  Credential.Key { key; metadata }

let oauth_cred ?(access = "ACC") metadata =
  Credential.OAuth
    { method_id = "m"; refresh = "r"; access; expires = 0; metadata }

let ws_meta extra =
  Some
    ([ ("orgID", Json.String "ws1");
       ("orgName", Json.String "Workspace One") ]
     @ extra)

let budgets_body = "[" ^ budget_json () ^ "]"

let go_body =
  "{\"usage\":{\"rolling\":{\"status\":\"ok\",\"percent\":10,\
   \"resetsAt\":\"2027-01-03T00:00:00Z\"},\"weekly\":\
   {\"status\":\"rate-limited\",\"percent\":100,\
   \"resetsAt\":\"2027-01-09T00:00:00Z\"},\"monthly\":\
   {\"status\":\"ok\",\"percent\":55.5,\
   \"resetsAt\":\"2027-02-01T00:00:00Z\"}}}"

let pget label svc =
  (match
     try `Ok (U.get svc) with Failure msg -> `Raised msg
   with
   | `Raised msg -> p label ("raised|" ^ msg)
   | `Ok (Error e) -> p label ("error|" ^ unavail_repr e)
   | `Ok (Ok None) -> p label "none"
   | `Ok (Ok (Some info)) -> p label ("some|" ^ info_repr info));
  flush_log label

(* ---------- read_budgets / read_go direct ---------- *)
let section5 () =
  let cred = key_cred (ws_meta []) in
  let run_budgets label answers ?(server = "https://srv/console")
      ?(cred = cred) () =
    let svc = make_svc ~answers () in
    (match
       try `Ok (U.read_budgets svc ~server ~credential:cred)
       with Failure msg -> `Raised msg
     with
     | `Raised msg -> p label ("raised|" ^ msg)
     | `Ok (Error e) -> p label ("error|" ^ unavail_repr e)
     | `Ok (Ok budgets) ->
         p label
           ("ok|" ^ String.concat "/" (List.map budget_repr budgets)));
    flush_log label
  in
  run_budgets "rb-ok" [ Answer (Ok (200, budgets_body)) ] ();
  run_budgets "rb-empty" [ Answer (Ok (204, "[]")) ] ();
  run_budgets "rb-two"
    [ Answer
        (Ok (201, "[" ^ budget_json () ^ "," ^ budget_json ~id:"\"r2\"" () ^ "]")) ]
    ();
  run_budgets "rb-403" [ Answer (Ok (403, "denied")) ] ();
  List.iter
    (fun status ->
      run_budgets
        (Printf.sprintf "rb-status%d" status)
        [ Answer (Ok (status, budgets_body)) ] ())
    [ 199; 299; 300; 404; 500; 0; -1 ];
  run_budgets "rb-transport" [ Answer (Error "conn refused \255") ] ();
  run_budgets "rb-transport-empty" [ Answer (Error "") ] ();
  run_budgets "rb-raise" [ Raise "http-boom" ] ();
  List.iteri
    (fun i body ->
      run_budgets
        (Printf.sprintf "rb-body%02d" i)
        [ Answer (Ok (200, body)) ] ())
    [ ""; "not json"; "{}"; "null"; "42"; "[{}]";
      "[" ^ budget_json () ^ ",{}]";
      "[{}, " ^ budget_json () ^ "]";
      budgets_body ^ " trailing";
      "// comment\n" ^ budgets_body ];
  run_budgets "rb-slash-server" [ Answer (Ok (200, "[]")) ]
    ~server:"https://srv/console/" ();
  run_budgets "rb-oauth" [ Answer (Ok (200, "[]")) ]
    ~cred:(oauth_cred (ws_meta [])) ();
  run_budgets "rb-ext" [ Answer (Ok (200, "[]")) ]
    ~cred:
      (Credential.External
         { method_id = "e"; metadata = ws_meta [] })
    ();
  run_budgets "rb-no-org" [ Answer (Ok (200, "[]")) ]
    ~cred:(key_cred None) ();
  run_budgets "rb-org-nonstring" [ Answer (Ok (200, "[]")) ]
    ~cred:(key_cred (Some [ ("orgID", Json.Number "3") ])) ();
  let run_go label answers ?(server = "https://srv/console")
      ?(cred = cred) ?(workspace_id = "ws1") () =
    let svc = make_svc ~answers () in
    (match
       try `Ok (U.read_go svc ~server ~credential:cred ~workspace_id)
       with Failure msg -> `Raised msg
     with
     | `Raised msg -> p label ("raised|" ^ msg)
     | `Ok (Error e) -> p label ("error|" ^ unavail_repr e)
     | `Ok (Ok None) -> p label "none"
     | `Ok (Ok (Some g)) -> p label ("some|" ^ go_repr g));
    flush_log label
  in
  run_go "rg-ok" [ Answer (Ok (200, go_body)) ] ();
  run_go "rg-403" [ Answer (Ok (403, go_body)) ] ();
  List.iter
    (fun status ->
      run_go
        (Printf.sprintf "rg-status%d" status)
        [ Answer (Ok (status, go_body)) ] ())
    [ 199; 299; 300; 401; 500 ];
  run_go "rg-transport" [ Answer (Error "dns") ] ();
  run_go "rg-raise" [ Raise "go-boom" ] ();
  List.iteri
    (fun i body ->
      run_go (Printf.sprintf "rg-body%02d" i) [ Answer (Ok (200, body)) ] ())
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
  run_go "rg-server-path" [ Answer (Ok (200, go_body)) ]
    ~server:"https://srv/console/deep/path" ();
  run_go "rg-server-noscheme" [ Answer (Ok (200, go_body)) ]
    ~server:"srv/console" ();
  run_go "rg-ext" [ Answer (Ok (403, "")) ]
    ~cred:
      (Credential.External
         { method_id = "e"; metadata = ws_meta [] })
    ~workspace_id:"" ()

(* ---------- announce ---------- *)
let section6 () =
  let svc = make_svc ~nows:[ 1000; 60999; 61000; 61001; 121000 ] () in
  List.iteri
    (fun i ws ->
      (match
         try `Ok (U.announce svc ws) with Failure msg -> `Raised msg
       with
       | `Raised msg -> p (Printf.sprintf "ann%d" i) ("raised|" ^ msg)
       | `Ok () -> p (Printf.sprintf "ann%d" i) "ok");
      flush_log (Printf.sprintf "ann%d" i))
    [ "ws1"; "ws1"; "ws1"; "ws2"; "ws1" ];
  (* clock going backwards: suppressed *)
  let svc = make_svc ~nows:[ 100000; 0; 159999; 160000 ] () in
  List.iteri
    (fun i _ ->
      U.announce svc "ws";
      flush_log (Printf.sprintf "annback%d" i))
    [ 0; 1; 2; 3 ];
  (* refresh raising: announced already replaced *)
  let svc =
    make_svc ~nows:[ 5000; 6000; 65000 ]
      ~refresh_raise:(Some "refresh-boom") ()
  in
  List.iteri
    (fun i _ ->
      (match
         try `Ok (U.announce svc "ws") with Failure msg -> `Raised msg
       with
       | `Raised msg -> p (Printf.sprintf "annraise%d" i) ("raised|" ^ msg)
       | `Ok () -> p (Printf.sprintf "annraise%d" i) "ok");
      flush_log (Printf.sprintf "annraise%d" i))
    [ 0; 1; 2 ];
  let svc = make_svc ~now_raise:true () in
  (match
     try `Ok (U.announce svc "ws") with Failure msg -> `Raised msg
   with
   | `Raised msg -> p "ann-nowraise" ("raised|" ^ msg)
   | `Ok () -> p "ann-nowraise" "ok");
  flush_log "ann-nowraise"

(* ---------- get ---------- *)
let section7 () =
  pget "get-cred-error"
    (make_svc ~cred:(Error "resolve failed") ());
  pget "get-cred-error-empty" (make_svc ~cred:(Error "") ());
  pget "get-cred-raise" (make_svc ~cred_raise:(Some "cred-boom") ());
  pget "get-none" (make_svc ());
  pget "get-ext"
    (make_svc
       ~cred:
         (Ok
            (Some
               (Credential.External
                  { method_id = "e"; metadata = ws_meta [] })))
       ());
  pget "get-no-org"
    (make_svc ~cred:(Ok (Some (key_cred None))) ());
  pget "get-org-nonstring"
    (make_svc
       ~cred:
         (Ok (Some (key_cred (Some [ ("orgID", Json.Bool true) ]))))
       ());
  pget "get-org-dup-nonstring-first"
    (make_svc
       ~cred:
         (Ok
            (Some
               (key_cred
                  (Some
                     [ ("orgID", Json.Number "1");
                       ("orgID", Json.String "ws1") ]))))
       ());
  let ok_answers =
    [ Answer (Ok (200, budgets_body)); Answer (Ok (200, go_body)) ]
  in
  pget "get-ok"
    (make_svc ~cred:(Ok (Some (key_cred (ws_meta []))))
       ~answers:ok_answers ~nows:[ 1000 ] ());
  pget "get-ok-oauth"
    (make_svc ~cred:(Ok (Some (oauth_cred (ws_meta []))))
       ~answers:ok_answers ~nows:[ 1000 ] ());
  pget "get-go-none"
    (make_svc ~cred:(Ok (Some (key_cred (ws_meta []))))
       ~answers:
         [ Answer (Ok (200, budgets_body)); Answer (Ok (403, "")) ]
       ~nows:[ 1000 ] ());
  pget "get-budgets-403-go-ok"
    (make_svc ~cred:(Ok (Some (key_cred (ws_meta []))))
       ~answers:[ Answer (Ok (403, "")); Answer (Ok (200, go_body)) ]
       ~nows:[ 1000 ] ());
  pget "get-budgets-error"
    (make_svc ~cred:(Ok (Some (key_cred (ws_meta []))))
       ~answers:[ Answer (Error "down") ] ());
  pget "get-go-error"
    (make_svc ~cred:(Ok (Some (key_cred (ws_meta []))))
       ~answers:
         [ Answer (Ok (200, budgets_body));
           Answer (Ok (500, "x")) ]
       ());
  pget "get-http-raise-budgets"
    (make_svc ~cred:(Ok (Some (key_cred (ws_meta []))))
       ~answers:[ Raise "http-boom" ] ());
  pget "get-http-raise-go"
    (make_svc ~cred:(Ok (Some (key_cred (ws_meta []))))
       ~answers:[ Answer (Ok (200, "[]")); Raise "go-boom" ] ());
  pget "get-refresh-raise"
    (make_svc ~cred:(Ok (Some (key_cred (ws_meta []))))
       ~answers:ok_answers ~nows:[ 1000 ]
       ~refresh_raise:(Some "refresh-boom") ());
  pget "get-now-raise-go"
    (make_svc ~cred:(Ok (Some (key_cred (ws_meta []))))
       ~answers:ok_answers ~now_raise:true ());
  pget "get-now-raise-nogo"
    (make_svc ~cred:(Ok (Some (key_cred (ws_meta []))))
       ~answers:
         [ Answer (Ok (200, "[]")); Answer (Ok (403, "")) ]
       ~now_raise:true ());
  (* orgName variants + server metadata variants *)
  let variant label metadata =
    pget label
      (make_svc ~cred:(Ok (Some (key_cred metadata)))
         ~answers:
           [ Answer (Ok (200, "[]")); Answer (Ok (403, "")) ]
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
    (ws_meta [ ("server", Json.String "https://custom.example/base") ]);
  variant "get-server-legacy"
    (ws_meta
       [ ("server", Json.String "https://console.opencode.ai") ]);
  variant "get-server-legacy-path"
    (ws_meta
       [ ("server", Json.String "https://console.opencode.ai/foo") ]);
  variant "get-server-legacy-prefix-only"
    (ws_meta
       [ ("server", Json.String "https://console.opencode.ai.evil/x") ]);
  variant "get-server-nonstring"
    (ws_meta [ ("server", Json.Number "1") ]);
  variant "get-server-empty"
    (ws_meta [ ("server", Json.String "") ]);
  variant "get-server-trailing-slash"
    (ws_meta [ ("server", Json.String "https://srv/") ]);
  (* announce throttle across get calls, same service *)
  let svc =
    make_svc ~cred:(Ok (Some (key_cred (ws_meta []))))
      ~answers:(ok_answers @ ok_answers @ ok_answers)
      ~nows:[ 1000; 30000; 61000 ] ()
  in
  pget "get-throttle1" svc;
  pget "get-throttle2" svc;
  pget "get-throttle3" svc

(* ---------- counterexample supplements ---------- *)
let section8 () =
  (* announce at 63-bit extremes: subtraction wraps *)
  let svc =
    make_svc
      ~nows:
        [ 4611686018427357903; -4611686018427357904;
          -4611686018427297905; -4611686018427297904 ]
      ()
  in
  List.iteri
    (fun i _ ->
      U.announce svc "";
      flush_log (Printf.sprintf "xann%d" i))
    [ 0; 1; 2; 3 ];
  (* duplicate orgID, string first: proceeds with first *)
  pget "x-org-dup-string-first"
    (make_svc
       ~cred:
         (Ok
            (Some
               (key_cred
                  (Some
                     [ ("orgID", Json.String "ws1");
                       ("orgID", Json.Number "1") ]))))
       ~answers:
         [ Answer (Ok (200, "[]")); Answer (Ok (403, "")) ]
       ());
  (* duplicate usage / rolling keys in Go body: parse dedup *)
  let cred = key_cred (ws_meta []) in
  let svc =
    make_svc
      ~answers:
        [ Answer
            (Ok
               ( 200,
                 "{\"usage\":null,\"usage\":{\"rolling\":                  {\"status\":\"rate-limited\",\"percent\":1,                  \"resetsAt\":\"2027-01-03T00:00:00Z\"},                  \"rolling\":{\"status\":\"ok\",                  \"percent\":2,                  \"resetsAt\":\"2027-01-03T00:00:00Z\"},                  \"weekly\":{\"status\":\"ok\",                  \"percent\":3,                  \"resetsAt\":\"2027-01-03T00:00:00Z\"},                  \"monthly\":{\"status\":\"ok\",                  \"percent\":4,                  \"resetsAt\":\"2027-01-03T00:00:00Z\"}}}" )) ]
      ()
  in
  (match
     U.read_go svc ~server:"https://srv/console" ~credential:cred
       ~workspace_id:"ws1"
   with
   | Ok (Some g) -> p "x-go-dup" (go_repr g)
   | Ok None -> p "x-go-dup" "none"
   | Error e -> p "x-go-dup" ("error|" ^ unavail_repr e));
  flush_log "x-go-dup";
  pfo "x-finite-hexfloat"
    (U.finite_field [ ("n", Json.Number "0x1p4") ] "n");
  pmeter "x-meter-huge"
    "{\"status\":\"ok\",\"percent\":1e308,     \"resetsAt\":\"2027-01-03T00:00:00Z\"}";
  List.iteri
    (fun i text ->
      pio
        (Printf.sprintf "xiso%d" i)
        (U.date_field [ ("d", Json.String text) ] "d"))
    [ "2027-01-02T03:04:05+:"; "2027-01-02T03:04:05+:30";
      "2027-01-02T03:04:05.5x"; "2027-01-02T03:04:05+::";
      "2027-01-02T03:04:05-00:00" ]


let () =
  section1 ();
  section2 ();
  section3 ();
  section4 ();
  section5 ();
  section6 ();
  section7 ();
  section8 ()
