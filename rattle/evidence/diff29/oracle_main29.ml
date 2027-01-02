(* Slice 29 differential: json float_of_string_opt leading
   C isspace fix (oracle stdlib parser skips space/\t/\n/
   \x0b/\x0c/\r before the sign; trailing whitespace and
   sign-digit gaps rejected), via Json.as_float/equal on
   directly constructed Number raws, plus generation
   duration_of_string VT cases after wrapper removal. *)
let slice29_jsonfix_run () =
  let show label = function
    | None -> Printf.printf "%s None\n" label
    | Some f -> Printf.printf "%s %Ld\n" label (Int64.bits_of_float f)
  in
  let cases =
    [ "1"; " 1"; "\t1"; "\n1"; "\x0b1"; "\x0c1"; "\r1";
      " \t\n\x0b\x0c\r1"; "1 "; "1\t"; "1\n"; "1\x0b"; "1\x0c";
      "1\r"; " +1"; " -1"; "+ 1"; "- 1"; "  inf"; " -inf";
      " +infinity"; " nan"; " -nan"; " 0x10"; " -0x1.8p1";
      " _1"; " 1e5"; " .5"; "  "; ""; " \x00" ^ "1"; "\xa01";
      "1 2"; " + 1"; "\x0b\x0b-2.5e2"; "\x0b+0"; " -0" ]
  in
  List.iteri
    (fun i s ->
      show (Printf.sprintf "f%d" i) (float_of_string_opt s);
      show (Printf.sprintf "a%d" i) (Json.as_float (Json.Number s)))
    cases;
  Printf.printf "eq1 %b\n" (Json.equal (Json.Number " 1") (Json.Number "1.0"));
  Printf.printf "eq2 %b\n" (Json.equal (Json.Number "\x0b2") (Json.Number "2"));
  Printf.printf "eq3 %b\n" (Json.equal (Json.Number "1 ") (Json.Number "1"));
  List.iteri
    (fun i s ->
      show (Printf.sprintf "d%d" i) (Generation.duration_of_string s))
    [ "\x0b5"; "\x0b5 seconds"; "5 seconds"; "\x0b-2 minutes";
      " \x0b5 seconds"; "\x0b\x0b1.5 hours" ]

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

(* Slice 29 differential driver (oracle side): server9
   (352 lines, deps Json only). Scenario-for-scenario mirror
   of slice29_server9_rattle.inc; probe scenarios from
   probe_server9.ml plus supplements. Generated by
   gen_inc.py from shared tables. Prints hex so non-ASCII
   bytes are exact. Compile beside verbatim copies of
   cat-sla lib/json.ml and lib/server9.ml:
   ocamlc -w -a -thread unix.cma threads.cma json.ml
     server9.ml oracle_main.ml
   where oracle_main.ml is this file plus
   let () = slice29_server9_run (). *)
module S29 = Server9

let s29_hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let s29_p l s = Printf.printf "%s %s\n" l (s29_hex s)
let s29_pi l i = Printf.printf "%s %d\n" l i
let s29_pb l b = Printf.printf "%s %b\n" l b
let s29_pl l xs = s29_p l (String.concat "|" xs)
let s29_po l = function None -> s29_p l "<none>" | Some s -> s29_p l s
let s29_poi l = function
  | None -> s29_p l "<none>" | Some i -> s29_pi l i

let s29_ev t seq =
  { S29.ev_type = t; ev_data = Json.String t; ev_seq = seq }

let s29_ev_repr = function
  | None -> "<none>"
  | Some e ->
      e.S29.ev_type ^ ":" ^ string_of_int e.S29.ev_seq ^ ":"
      ^ Json.to_string e.S29.ev_data

(* wait-idle state from the public fields; when idle the
   blocking call itself is exercised and must return. *)
let s29_wait_state l f =
  if f.S29.draining || S29.follow_pending_length f > 0 then
    s29_p l "waiting"
  else begin
    S29.follow_wait_idle f;
    s29_p l "idle"
  end

let slice29_server9_run () =
  s29_pi "retry-after" S29.retry_after_ms;
  let f = S29.make_follow () in
  s29_pi "f0.len" (S29.follow_pending_length f);
  s29_p "f0.peek" (s29_ev_repr (S29.follow_peek f));
  s29_p "f0.deq" (s29_ev_repr (S29.follow_dequeue f));
  s29_poi "f0.seq" (S29.follow_seq f);
  s29_pl "f0.unchecked" (S29.unchecked_ids f);
  s29_pb "f0.draining" f.S29.draining;
  s29_pi "f0.retry-at" f.S29.retry_at;
  s29_wait_state "f0.wait" f;
  s29_pb "f0.retry-due-0" (S29.retry_due f ~now_ms:0);
  s29_pb "f0.catchup-0" (S29.catch_up_needed f ~latest:0);
  let a = s29_ev "a" 1 and b = s29_ev "b" 2 and c = s29_ev "c" 3 in
  s29_pb "f1.enq-a-start" (S29.follow_enqueue f a);
  s29_pb "f1.enq-b-start" (S29.follow_enqueue f b);
  s29_pi "f1.len" (S29.follow_pending_length f);
  s29_p "f1.peek" (s29_ev_repr (S29.follow_peek f));
  s29_pb "f1.peek-same"
    (match S29.follow_peek f with Some e -> e == a | None -> false);
  s29_pi "f1.len-after-peek" (S29.follow_pending_length f);
  s29_wait_state "f1.wait" f;
  s29_p "f1.deq1" (s29_ev_repr (S29.follow_dequeue f));
  s29_pb "f1.enq-c-start" (S29.follow_enqueue f c);
  s29_p "f1.deq2" (s29_ev_repr (S29.follow_dequeue f));
  s29_p "f1.deq3" (s29_ev_repr (S29.follow_dequeue f));
  s29_wait_state "f1.wait-draining-empty" f;
  s29_p "f1.deq-empty" (s29_ev_repr (S29.follow_dequeue f));
  s29_wait_state "f1.wait-after-empty-deq" f;
  s29_pb "f1.enq-again-start" (S29.follow_enqueue f a);
  let d = s29_ev "d" 4 in
  s29_pb "f2.enq-d-start" (S29.follow_enqueue f d);
  S29.follow_clear f;
  s29_pi "f2.len-after-clear" (S29.follow_pending_length f);
  s29_pb "f2.draining-after-clear" f.S29.draining;
  s29_wait_state "f2.wait-after-clear" f;
  s29_pb "f2.enq-after-clear-start" (S29.follow_enqueue f d);
  s29_p "f2.deq" (s29_ev_repr (S29.follow_dequeue f));
  s29_p "f2.deq-empty" (s29_ev_repr (S29.follow_dequeue f));
  s29_pb "f2.enq-after-empty-deq" (S29.follow_enqueue f d);
  ignore (S29.follow_dequeue f);
  ignore (S29.follow_dequeue f);
  (* FIFO order + identity through dequeue *)
  let fq = S29.make_follow () in
  let evs =
    List.map (fun i -> s29_ev ("e" ^ string_of_int i) i) [5; 4; 3; 2; 1]
  in
  List.iteri
    (fun i e ->
      s29_pb (Printf.sprintf "fq.enq%d" i) (S29.follow_enqueue fq e))
    evs;
  List.iteri
    (fun i e ->
      let got = S29.follow_dequeue fq in
      s29_p (Printf.sprintf "fq.deq%d" i) (s29_ev_repr got);
      s29_pb (Printf.sprintf "fq.same%d" i)
        (match got with Some g -> g == e | None -> false))
    evs;
  (* drop_head physical identity *)
  let f2 = S29.make_follow () in
  let x = s29_ev "x" 10 and y = s29_ev "y" 11 in
  let x_twin = s29_ev "x" 10 in
  ignore (S29.follow_enqueue f2 x);
  ignore (S29.follow_enqueue f2 y);
  S29.follow_drop_head f2 x_twin;
  s29_pi "f3.len-after-twin-drop" (S29.follow_pending_length f2);
  s29_p "f3.peek-after-twin" (s29_ev_repr (S29.follow_peek f2));
  S29.follow_drop_head f2 y;
  s29_pi "f3.len-after-nonhead-drop" (S29.follow_pending_length f2);
  S29.follow_drop_head f2 x;
  s29_pi "f3.len-after-head-drop" (S29.follow_pending_length f2);
  s29_pb "f3.draining-after-drop" f2.S29.draining;
  s29_p "f3.peek" (s29_ev_repr (S29.follow_peek f2));
  S29.follow_drop_head f2 x;
  s29_pi "f3.len-after-repeat-drop" (S29.follow_pending_length f2);
  let f3 = S29.make_follow () in
  S29.follow_drop_head f3 x;
  s29_pi "f4.len" (S29.follow_pending_length f3);
  s29_wait_state "f4.wait" f3;
  s29_pb "f4.enq-start" (S29.follow_enqueue f3 x);
  S29.follow_drop_head f3 x;
  s29_pb "f4.enq-after-drop-start" (S29.follow_enqueue f3 y);
  s29_p "f4.deq" (s29_ev_repr (S29.follow_dequeue f3));
  s29_p "f4.deq-empty" (s29_ev_repr (S29.follow_dequeue f3));
  s29_pb "f4.enq-after-empty" (S29.follow_enqueue f3 x);
  (* event payload shapes *)
  let fp = S29.make_follow () in
  let payloads =
    [ ("null", Json.Null, 0); ("bool", Json.Bool true, -1);
      ("num", Json.Number "1.50e3", max_int);
      ("arr", Json.Array [ Json.String "s"; Json.Number "2" ], min_int);
      ("obj", Json.Object [ ("k", Json.Bool false) ], 42);
      ("esc", Json.String "a\"b\\c\001\255", 7) ]
  in
  List.iter
    (fun (t, data, seq) ->
      ignore
        (S29.follow_enqueue fp
           { S29.ev_type = t; ev_data = data; ev_seq = seq }))
    payloads;
  List.iteri
    (fun i _ ->
      s29_p (Printf.sprintf "fp.deq%d" i)
        (s29_ev_repr (S29.follow_dequeue fp)))
    payloads;
  (* back_off / retry_due / reindex *)
  let f5 = S29.make_follow () in
  S29.reindex_result f5 ~message_ids:["m1"; "m2"; "m3"]
    ~unchecked:["m1"; "m3"];
  s29_pl "r1.unchecked" (S29.unchecked_ids f5);
  s29_pb "r1.due-neg" (S29.retry_due f5 ~now_ms:(-1));
  s29_pb "r1.due-0" (S29.retry_due f5 ~now_ms:0);
  S29.back_off f5 ~environment_ready:false ~unchecked_count:2 ~now_ms:1000;
  s29_pi "r1.retry-at-cold" f5.S29.retry_at;
  S29.back_off f5 ~environment_ready:true ~unchecked_count:0 ~now_ms:1000;
  s29_pi "r1.retry-at-zero" f5.S29.retry_at;
  S29.back_off f5 ~environment_ready:true ~unchecked_count:(-3) ~now_ms:1000;
  s29_pi "r1.retry-at-negcount" f5.S29.retry_at;
  S29.back_off f5 ~environment_ready:true ~unchecked_count:2 ~now_ms:1000;
  s29_pi "r1.retry-at" f5.S29.retry_at;
  s29_pb "r1.due-30999" (S29.retry_due f5 ~now_ms:30999);
  s29_pb "r1.due-31000" (S29.retry_due f5 ~now_ms:31000);
  S29.back_off f5 ~environment_ready:false ~unchecked_count:9 ~now_ms:999999;
  s29_pi "r1.retry-at-still" f5.S29.retry_at;
  S29.reindex_result f5 ~message_ids:["m3"; "m4"; "m4"; "m1"]
    ~unchecked:["m4"];
  s29_pl "r2.unchecked" (S29.unchecked_ids f5);
  S29.reindex_result f5 ~message_ids:["m9"; "m8"]
    ~unchecked:["m9"; "m8"; "m9"];
  s29_pl "r3.unchecked" (S29.unchecked_ids f5);
  S29.reindex_result f5 ~message_ids:[] ~unchecked:["zz"];
  s29_pl "r4.unchecked" (S29.unchecked_ids f5);
  S29.reindex_result f5 ~message_ids:["m8"; "m9"; "m4"] ~unchecked:[];
  s29_pl "r5.unchecked" (S29.unchecked_ids f5);
  s29_pb "r5.due-huge" (S29.retry_due f5 ~now_ms:max_int);
  let f6 = S29.make_follow () in
  S29.reindex_result f6 ~message_ids:["a"; "a"; "b"] ~unchecked:["a"; "b"];
  s29_pl "r6.unchecked" (S29.unchecked_ids f6);
  S29.reindex_result f6 ~message_ids:[""; "\255x"] ~unchecked:[""; "\255x"];
  s29_pl "r6.unchecked-esc" (S29.unchecked_ids f6);
  let f7 = S29.make_follow () in
  S29.reindex_result f7 ~message_ids:["a"] ~unchecked:["a"];
  S29.back_off f7 ~environment_ready:true ~unchecked_count:1 ~now_ms:max_int;
  s29_pi "r7.retry-at-wrap" f7.S29.retry_at;
  s29_pb "r7.due-max" (S29.retry_due f7 ~now_ms:max_int);
  s29_pb "r7.due-min" (S29.retry_due f7 ~now_ms:min_int);
  s29_pb "r7.due-0" (S29.retry_due f7 ~now_ms:0);
  S29.back_off f7 ~environment_ready:true ~unchecked_count:max_int
    ~now_ms:min_int;
  s29_pi "r7.retry-at-min" f7.S29.retry_at;
  (* catch_up / seq *)
  let f8 = S29.make_follow () in
  s29_pb "c1.none-latest-neg" (S29.catch_up_needed f8 ~latest:(-5));
  S29.set_follow_seq f8 10;
  s29_poi "c1.seq" (S29.follow_seq f8);
  s29_pb "c1.seq10-latest9" (S29.catch_up_needed f8 ~latest:9);
  s29_pb "c1.seq10-latest10" (S29.catch_up_needed f8 ~latest:10);
  s29_pb "c1.seq10-latest11" (S29.catch_up_needed f8 ~latest:11);
  S29.reindex_result f8 ~message_ids:["a"] ~unchecked:["a"];
  s29_pb "c2.seq10-latest9-unchecked" (S29.catch_up_needed f8 ~latest:9);
  s29_pb "c2.seq10-latest10-unchecked" (S29.catch_up_needed f8 ~latest:10);
  s29_pb "c2.seq10-latest11-unchecked" (S29.catch_up_needed f8 ~latest:11);
  S29.set_follow_seq f8 (-3);
  s29_poi "c3.seq" (S29.follow_seq f8);
  s29_pb "c3.seq-neg-latest-neg4" (S29.catch_up_needed f8 ~latest:(-4));
  S29.set_follow_seq f8 max_int;
  s29_pb "c4.seq-max-latest-max" (S29.catch_up_needed f8 ~latest:max_int);
  S29.set_follow_seq f8 min_int;
  s29_pb "c4.seq-min-latest-min" (S29.catch_up_needed f8 ~latest:min_int);
  (* race guard *)
  let g = S29.make_guard () in
  s29_pi "g0.gen" (S29.guard_generation g);
  s29_pb "g0.leading" (S29.guard_leading g);
  s29_pb "g0.may0" (S29.may_run g 0);
  s29_pb "g0.may-neg" (S29.may_run g (-1));
  let gen1 = S29.promote g in
  s29_pi "g1.gen" gen1;
  s29_pb "g1.leading" (S29.guard_leading g);
  s29_pb "g1.may-gen1" (S29.may_run g gen1);
  s29_pb "g1.may-0" (S29.may_run g 0);
  let gen2 = S29.promote g in
  s29_pi "g2.gen-repromote" gen2;
  s29_pb "g2.may-gen1" (S29.may_run g gen1);
  s29_pb "g2.may-gen2" (S29.may_run g gen2);
  S29.demote g;
  s29_pi "g3.gen" (S29.guard_generation g);
  s29_pb "g3.leading" (S29.guard_leading g);
  s29_pb "g3.may-gen3" (S29.may_run g 3);
  S29.demote g;
  s29_pi "g4.gen-redemote" (S29.guard_generation g);
  let gen5 = S29.promote g in
  s29_pi "g5.gen" gen5;
  s29_pb "g5.may" (S29.may_run g gen5);
  (* stats sql *)
  s29_p "sql0" (S29.stats_main_sql ~from_ms:0L ~to_ms:1000L);
  s29_p "sql-neg" (S29.stats_main_sql ~from_ms:(-5L) ~to_ms:(-1L));
  s29_p "sql-max"
    (S29.stats_main_sql ~from_ms:Int64.min_int ~to_ms:Int64.max_int);
  s29_p "sql-reversed" (S29.stats_main_sql ~from_ms:1000L ~to_ms:0L);
  (* static assets *)
  s29_pl "prefixes" S29.static_asset_prefixes;
  s29_pl "files" S29.static_asset_files;
  List.iteri
    (fun i k ->
      s29_pb (Printf.sprintf "prefix%02d" i) (S29.is_static_asset_path k);
      s29_pb (Printf.sprintf "prefix-web%02d" i)
        (S29.is_web_asset ("/" ^ k));
      s29_pb (Printf.sprintf "prefix-x%02d" i)
        (S29.is_static_asset_path (k ^ "x")))
    S29.static_asset_prefixes;
  List.iteri
    (fun i k ->
      s29_pb (Printf.sprintf "file%02d" i) (S29.is_static_asset_path k);
      s29_pb (Printf.sprintf "file-web%02d" i) (S29.is_web_asset ("/" ^ k));
      s29_pb (Printf.sprintf "file-x%02d" i)
        (S29.is_static_asset_path (k ^ "x")))
    S29.static_asset_files;
  List.iteri
    (fun i k ->
      s29_pb (Printf.sprintf "static%02d" i) (S29.is_static_asset_path k))
    [ ""; "assets/"; "assets"; "assetsx/"; "xassets/"; "assets/a.js"; "ASSETS/a"; "LICENSE"; "LICENSE/x"; "license"; "app.js"; "app.js "; " app.js"; "favicon.ico"; "themes.json"; "fonts/"; "spell/"; "spelling/"; "i18n/en.json"; "math/"; "_assets/x"; "snippets"; "sounds/a.mp3"; "icons"; "manifest.webmanifest"; "sw.js"; "warm.js"; "boot.js"; "mermaid.wasm"; "THIRD_PARTY_NOTICES.md"; "third_party_notices.md"; "index.html"; "a/b/c"; "assets//"; "fonts/x.woff2"; "LICENSE "; "app_bg.wasm"; "highlights.wasm"; "spell.wasm" ];
  List.iteri
    (fun i k -> s29_pb (Printf.sprintf "web%02d" i) (S29.is_web_asset k))
    [ ""; "/"; "/assets/a"; "assets/a"; "//assets/a"; "/LICENSE"; "LICENSE"; "//LICENSE"; "/index.html"; "/favicon.ico"; "///assets/a"; "/assets"; "/\255assets/a"; "/fonts/"; "fonts/"; "/spell/x.dic" ];
  List.iteri
    (fun i k ->
      s29_p (Printf.sprintf "ct%02d" i) (S29.asset_content_type k))
    [ ""; "x"; ".js"; "js"; "x.js"; "x.JS"; "x.mjs"; "x.css"; "x.html"; "x.htm"; "x.json"; "x.map"; "x.webmanifest"; "x.wasm"; "x.svg"; "x.svg.body"; "x.SVG.BODY"; "x.body"; "x.dic"; "x.aff"; "x.png"; "x.jpg"; "x.jpeg"; "x.gif"; "x.webp"; "x.ico"; "x.woff2"; "x.woff"; "x.ttf"; "x.md"; "x.txt"; "x.mp3"; "x.wav"; "x.mp4"; "x.webm"; "x.opus"; "x.ogg"; "x.flac"; "x.pdf"; "x.avif"; "x.bmp"; "x.csv"; "x.xml"; "x.otf"; "x.eot"; "x.js "; "x.js/evil"; "x.html.js"; "x.js.html"; "dir/x.PNG?v=1"; "\195\169.JS"; "x.tar.gz"; ".dic"; "x.dic.txt"; "x.txt.dic"; "x.MJS"; "x.WOFF2"; "x.JPEG"; "x.MD"; "x.AFF"; "a.b/c"; "x..js"; "..js"; "x.js.js"; "x.json.map"; "x.map.json" ];
  s29_p "csp0" (S29.web_csp ());
  s29_p "csp-empty" (S29.web_csp ~hash:"" ());
  s29_p "csp-hash" (S29.web_csp ~hash:"abc+/=" ());
  s29_p "csp-space" (S29.web_csp ~hash:" " ());
  s29_p "csp-quote" (S29.web_csp ~hash:"a'b" ());
  s29_p "csp-esc" (S29.web_csp ~hash:"\255\001" ());
  List.iteri
    (fun i h ->
      s29_po (Printf.sprintf "tp%02d" i) (S29.theme_preload_script h))
    [ ""; "no needle here"; "<script id=\"oc-theme-preload-script\">BODY</script>"; "<script id=\"oc-theme-preload-script\" src=\"x.js\">BODY</script>"; "<script src=\"x.js\" id=\"oc-theme-preload-script\">BODY</script>"; "<SCRIPT ID=\"OC-THEME-PRELOAD-SCRIPT\">BoDy</SCRIPT>"; "oc-theme-preload-script>plain</script>"; "xx oc-theme-preload-script>plain</script>tail"; "<div src=x> oc-theme-preload-script>b</script>"; "<div src=x><script id=\"oc-theme-preload-script\">b</script>"; "<script id=\"oc-theme-preload-script\"></script>"; "<script id=\"oc-theme-preload-script\">unclosed"; "<script id=\"oc-theme-preload-script\""; "<script id=\"oc-theme-preload-script\">a</scriptx>b</script>"; "<script id=\"oc-theme-preload-script\">a</ script>b"; "<script xsrc=\"y\" id=\"oc-theme-preload-script\">b</script>"; "<script src =\"y\" id=\"oc-theme-preload-script\">b</script>"; "<script SRC=\"y\" id=\"oc-theme-preload-script\">b</script>"; "<script src=\"oc-theme-preload-script\">b</script>"; "src=oc-theme-preload-script>b</script>"; "<oc-theme-preload-script>b</script>"; "oc-theme-preload-script"; "oc-theme-preload-scrip> b </script>"; "<script id=\"oc-theme-preload-script\">first</script><script id=\"oc-theme-preload-script\">second</script>"; "<script src=\"x\" id=\"oc-theme-preload-script\">first</script><script id=\"oc-theme-preload-script\">second</script>"; "<script id=\"oc-theme-preload-script\">a<script>b</script>c</script>"; "a>b<oc-theme-preload-script data-x=\"1>2\">body</script>"; "<script id='oc-theme-preload-script'>sq</script>"; "\255<script id=\"oc-theme-preload-script\">\254</script>"; "<script id=\"oc-theme-preload-script\">line1\010line2</script >"; "text <b>bold</b> oc-theme-preload-script>after</script>"; "<script id=\"oc-theme-preload-script\">x</ScRiPt>"; "oc-theme-preload-script></script>"; "< script id=\"oc-theme-preload-script\">sp</script>"; "oc-theme-preload-scriptoc-theme-preload-script>b</script>"; "<src oc-theme-preload-script>b</script>"; "<src= oc-theme-preload-script>b</script>"; "<script id=oc-theme-preload-script>b</script>"; "oc-theme-preload-script > spaced </script>"; "<script id=\"oc-theme-preload-script\">a>b</script>"; "<<oc-theme-preload-script>b</script>"; "a<src=x oc-theme-preload-script>b</script>" ];
  List.iteri
    (fun i (digest, brotli) ->
      let label = Printf.sprintf "etag%02d" i in
      match
        (try Ok (S29.web_etag ~digest_hex:digest ~brotli)
         with Failure m -> Error m)
      with
      | Ok s -> s29_p label s
      | Error m -> s29_p label ("<err>" ^ m))
    [ ("", false); ("", true); ("abcde", false); ("000000", false); ("ffffff", false); ("0123456789a", false); ("0123456789ab", false); ("0123456789abcdef01234567", false); ("0123456789abcdef01234567", true); ("e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", false); ("e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", true); ("ABCDEF012345", false); ("zz0000", false); ("0000zz000000", false); ("000000z", false); ("000000zzzzz", false); ("0000000000zz", false); ("0_0000", false); ("_10000", false); ("+10000", false); (" 10000", false); ("0x0000", false); ("f_0000", false); ("_f0000", false); ("__0000", false); ("00000_", false); ("\255\254\253\252\251\250", false); ("", true); ("0", false); ("01", true); ("012", false); ("0123", true); ("01234", false); ("012345", true); ("0123456", false); ("01234567", true); ("012345678", false); ("0123456789", true); ("0123456789a", false); ("0123456789ab", true); ("0123456789abc", false); ("0123456789abcd", true); ("0123456789abcde", false); ("0123456789abcdef", true); ("0123456789abcdef0", false); ("0123456789abcdef01", true); ("0123456789abcdef012", false); ("0123456789abcdef0123", true); ("0123456789abcdef01234", false); ("0123456789abcdef012345", true); ("0123456789abcdef0123456", false); ("0123456789abcdef01234567", true); ("0123456789abcdef012345678", false); ("0123456789abcdef0123456789", true); ("0123456789abcdef0123456789a", false); ("0123456789abcdef0123456789ab", true); ("0123456789abcdef0123456789abc", false); ("0123456789abcdef0123456789abcd", true) ];
  List.iteri
    (fun i (h, e) ->
      s29_pb (Printf.sprintf "inm%02d" i) (S29.if_none_match_matches h e))
    [ (None, "\"a\""); (Some "*", "\"a\""); (Some " * ", "\"a\""); (Some "\009*\010", "\"a\""); (Some "\012*\012", "\"a\""); (Some "\011*\011", "\"a\""); (Some "\"a\"", "\"a\""); (Some "\"a\"", "\"b\""); (Some "\"a\", \"b\"", "\"b\""); (Some "W/\"a\"", "\"a\""); (Some "\"a\"", "W/\"a\""); (Some "W/\"a\"", "W/\"a\""); (Some "\"a\"", "w/\"a\""); (Some "a", "\"a\""); (Some "", "\"a\""); (Some "   ", "\"a\""); (Some "\"*\"", "\"a\""); (Some "\"*\"", "\"*\""); (Some "*, \"a\"", "\"a\""); (Some "*, \"b\"", "\"a\""); (Some "\"a", "\"a\""); (Some "\"a\" junk \"b\"", "\"b\""); (Some "\"a\\\"b\"", "\"a\\\""); (Some "\"\"", "\"\""); (Some "\"a\"", "a"); (Some "*", "a"); (Some "\"a\"", "W/a"); (Some "W/ \"a\"", "\"a\""); (Some "\"a\",\"a\"", "\"a\""); (Some "\"-br\"", "\"x-br\""); (Some "\"x-br\"", "\"x-br\""); (Some "\"a\"", "W/W/\"a\""); (Some "W/W/\"a\"", "\"a\""); (Some "\"a\" \"b\" \"c\"", "\"c\""); (Some "xyz\"a\"xyz", "\"a\""); (Some "\"a\"x\"b", "\"b\"") ];
  List.iteri
    (fun i h ->
      s29_pb (Printf.sprintf "br%02d" i) (S29.accepts_brotli h))
    [ None; Some ""; Some "br"; Some "BR"; Some " br "; Some "gzip"; Some "gzip, br"; Some "br;q=0"; Some "br;q=0."; Some "br;q=0.0"; Some "br;q=0.00"; Some "br;q=0.01"; Some "br;q=00"; Some "br;q=1"; Some "br;q="; Some "br;q=."; Some "br;q=0x"; Some "br; q =0"; Some "br;q=0 "; Some "br;Q=0"; Some "br;q=0;q=1"; Some "br;q=1;q=0"; Some "gzip, br;q=0, br"; Some "brx"; Some "xbr"; Some ";br"; Some "br;"; Some "br;q=0.0001"; Some "br;q=0.0000"; Some "\009br\009;\009q=0\009"; Some "deflate, gzip;q=1.0, *;q=0.5"; Some "br;q=0,br;q=0"; Some "br ;q=0"; Some "br;foo=bar"; Some "br;foo=q=0"; Some ",br"; Some "br,"; Some "b r"; Some "br;q=-0"; Some "br;q=0.0000000001"; Some "BR;Q=0.0, br;q=0.5"; Some "br;q=0..0"; Some "br;q=0.0.0"; Some "br;;q=0"; Some "br;q=0, gzip" ]

(* Slice 29 differential driver (oracle side): ai_speech
   (399 lines, dep Json only). Scenario-for-scenario mirror
   of slice29_ai_speech_rattle.inc (probe scenarios from
   probe_ai_speech.ml plus x01-x10 counterexamples).
   Prints hex so non-UTF8 bytes are exact; floats print as
   Int64 bits. Compile beside verbatim copies of cat-sla
   lib/json.ml and lib/ai_speech.ml:
   ocamlc -w -a -thread -I +unix -o oracle29_ai_speech
     unix.cma threads.cma json.ml ai_speech.ml
     oracle_main29_ai_speech.ml
   where oracle_main29_ai_speech.ml is this file plus
   let () = slice29_ai_speech_run (). *)
module A = Ai_speech

let s29_hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let s29_p l s = Printf.printf "%s %s\n" l (s29_hex s)
let s29_pi l i = Printf.printf "%s %d\n" l i
let s29_pb l b = Printf.printf "%s %b\n" l b
let s29_pf l f = s29_p l (Int64.to_string (Int64.bits_of_float f))
let s29_pfo l = function None -> s29_p l "<none>" | Some f -> s29_pf l f
let s29_pio l = function
  | None -> s29_p l "<none>"
  | Some i -> s29_p l (string_of_int i)

let s29_opt_s = function None -> "<none>" | Some s -> s
let s29_opt_i = function None -> "<none>" | Some i -> string_of_int i

let s29_pd l (d : A.described) =
  let info =
    match d.info with
    | None -> "<none>"
    | Some i ->
        String.concat "|"
          [ i.format; s29_opt_s i.encoding; s29_opt_i i.sample_rate;
            s29_opt_i i.channels ]
  in
  s29_p l (d.media_type ^ " :: " ^ info)

let s29_pu l = function
  | None -> s29_p l "<none>"
  | Some (u : A.unsupported) ->
      s29_p l (String.concat "|" [ u.operation; u.provider; u.route ])

let s29_pe l = function
  | None -> s29_p l "<none>"
  | Some A.Provider_incomplete -> s29_p l "Provider_incomplete"
  | Some (A.Invalid_output s) -> s29_p l ("Invalid_output:" ^ s)
  | Some (A.Invalid_request s) -> s29_p l ("Invalid_request:" ^ s)
  | Some (A.Content_filter s) -> s29_p l ("Content_filter:" ^ s)

let s29_pr l = function
  | None -> s29_p l "<none>"
  | Some (r : A.record) ->
      let items =
        List.map
          (fun (i : A.timestamp_item) ->
            i.text ^ "@"
            ^ Int64.to_string (Int64.bits_of_float i.start_seconds)
            ^ ".."
            ^ Int64.to_string (Int64.bits_of_float i.end_seconds))
          r.items
      in
      s29_p l (r.audio_base64 ^ " :: " ^ String.concat ";" items)

(* Optional arguments forward transparently: the caller
   passes the request's own option value. *)
let s29_full ?speed ?language ?provider ?language_allowed ~route ~model
    ~format ~timestamps ~instructions ~voice ~stream () =
  A.check_unsupported_full ?speed ?language ?provider ?language_allowed
    ~route ~model ~format ~timestamps ~instructions ~voice ~stream ()

let s29_show_chunks tag chunks =
  let records = A.records_of_chunks chunks in
  s29_pi tag (List.length records);
  List.iteri
    (fun i r -> s29_pr (Printf.sprintf "%s-r%d" tag i) (Some r))
    records;
  s29_p (tag ^ "-events")
    (String.concat "," (A.event_types_of_records records))

let slice29_ai_speech_run () =

  s29_p "mime-wav" (A.mime_of_format "wav");
  s29_p "mime-pcm" (A.mime_of_format "pcm");
  s29_p "mime-opus" (A.mime_of_format "opus");
  s29_p "mime-aac" (A.mime_of_format "aac");
  s29_p "mime-flac" (A.mime_of_format "flac");
  s29_p "mime-mp3" (A.mime_of_format "mp3");
  s29_p "mime-" (A.mime_of_format "");
  s29_p "mime-WAV" (A.mime_of_format "WAV");
  s29_p "mime-Mp3" (A.mime_of_format "Mp3");
  s29_p "mime-ogg" (A.mime_of_format "ogg");
  s29_p "mime-mulaw" (A.mime_of_format "mulaw");
  s29_p "mime- wav" (A.mime_of_format " wav");
  s29_p "mime-wav " (A.mime_of_format "wav ");
  s29_pd "oa-none-none" (A.describe_openai ~format:None ~native_format:None);
  s29_pd "oa-wav-none" (A.describe_openai ~format:(Some "wav") ~native_format:None);
  s29_pd "oa-pcm-none" (A.describe_openai ~format:(Some "pcm") ~native_format:None);
  s29_pd "oa-wav-pcm" (A.describe_openai ~format:(Some "wav") ~native_format:(Some "pcm"));
  s29_pd "oa-pcm-wav" (A.describe_openai ~format:(Some "pcm") ~native_format:(Some "wav"));
  s29_pd "oa-none-empty" (A.describe_openai ~format:None ~native_format:(Some ""));
  s29_pd "oa-empty-none" (A.describe_openai ~format:(Some "") ~native_format:None);
  s29_pd "oa-PCM" (A.describe_openai ~format:(Some "PCM") ~native_format:None);
  s29_pd "oa-unknown" (A.describe_openai ~format:(Some "ogg") ~native_format:None);
  s29_pd "dg-e0-c0" (A.describe_deepgram ~encoding:None ~container:None ~sample_rate:None);
  s29_pd "dg-e0-c1" (A.describe_deepgram ~encoding:None ~container:(Some "none") ~sample_rate:None);
  s29_pd "dg-e0-c2" (A.describe_deepgram ~encoding:None ~container:(Some "wav") ~sample_rate:None);
  s29_pd "dg-e0-c3" (A.describe_deepgram ~encoding:None ~container:(Some "WAV") ~sample_rate:None);
  s29_pd "dg-e0-c4" (A.describe_deepgram ~encoding:None ~container:(Some "") ~sample_rate:None);
  s29_pd "dg-e0-c5" (A.describe_deepgram ~encoding:None ~container:(Some "ogg") ~sample_rate:None);
  s29_pd "dg-e1-c0" (A.describe_deepgram ~encoding:(Some "linear16") ~container:None ~sample_rate:None);
  s29_pd "dg-e1-c1" (A.describe_deepgram ~encoding:(Some "linear16") ~container:(Some "none") ~sample_rate:None);
  s29_pd "dg-e1-c2" (A.describe_deepgram ~encoding:(Some "linear16") ~container:(Some "wav") ~sample_rate:None);
  s29_pd "dg-e1-c3" (A.describe_deepgram ~encoding:(Some "linear16") ~container:(Some "WAV") ~sample_rate:None);
  s29_pd "dg-e1-c4" (A.describe_deepgram ~encoding:(Some "linear16") ~container:(Some "") ~sample_rate:None);
  s29_pd "dg-e1-c5" (A.describe_deepgram ~encoding:(Some "linear16") ~container:(Some "ogg") ~sample_rate:None);
  s29_pd "dg-e2-c0" (A.describe_deepgram ~encoding:(Some "mulaw") ~container:None ~sample_rate:None);
  s29_pd "dg-e2-c1" (A.describe_deepgram ~encoding:(Some "mulaw") ~container:(Some "none") ~sample_rate:None);
  s29_pd "dg-e2-c2" (A.describe_deepgram ~encoding:(Some "mulaw") ~container:(Some "wav") ~sample_rate:None);
  s29_pd "dg-e2-c3" (A.describe_deepgram ~encoding:(Some "mulaw") ~container:(Some "WAV") ~sample_rate:None);
  s29_pd "dg-e2-c4" (A.describe_deepgram ~encoding:(Some "mulaw") ~container:(Some "") ~sample_rate:None);
  s29_pd "dg-e2-c5" (A.describe_deepgram ~encoding:(Some "mulaw") ~container:(Some "ogg") ~sample_rate:None);
  s29_pd "dg-e3-c0" (A.describe_deepgram ~encoding:(Some "alaw") ~container:None ~sample_rate:None);
  s29_pd "dg-e3-c1" (A.describe_deepgram ~encoding:(Some "alaw") ~container:(Some "none") ~sample_rate:None);
  s29_pd "dg-e3-c2" (A.describe_deepgram ~encoding:(Some "alaw") ~container:(Some "wav") ~sample_rate:None);
  s29_pd "dg-e3-c3" (A.describe_deepgram ~encoding:(Some "alaw") ~container:(Some "WAV") ~sample_rate:None);
  s29_pd "dg-e3-c4" (A.describe_deepgram ~encoding:(Some "alaw") ~container:(Some "") ~sample_rate:None);
  s29_pd "dg-e3-c5" (A.describe_deepgram ~encoding:(Some "alaw") ~container:(Some "ogg") ~sample_rate:None);
  s29_pd "dg-e4-c0" (A.describe_deepgram ~encoding:(Some "mp3") ~container:None ~sample_rate:None);
  s29_pd "dg-e4-c1" (A.describe_deepgram ~encoding:(Some "mp3") ~container:(Some "none") ~sample_rate:None);
  s29_pd "dg-e4-c2" (A.describe_deepgram ~encoding:(Some "mp3") ~container:(Some "wav") ~sample_rate:None);
  s29_pd "dg-e4-c3" (A.describe_deepgram ~encoding:(Some "mp3") ~container:(Some "WAV") ~sample_rate:None);
  s29_pd "dg-e4-c4" (A.describe_deepgram ~encoding:(Some "mp3") ~container:(Some "") ~sample_rate:None);
  s29_pd "dg-e4-c5" (A.describe_deepgram ~encoding:(Some "mp3") ~container:(Some "ogg") ~sample_rate:None);
  s29_pd "dg-e5-c0" (A.describe_deepgram ~encoding:(Some "wav") ~container:None ~sample_rate:None);
  s29_pd "dg-e5-c1" (A.describe_deepgram ~encoding:(Some "wav") ~container:(Some "none") ~sample_rate:None);
  s29_pd "dg-e5-c2" (A.describe_deepgram ~encoding:(Some "wav") ~container:(Some "wav") ~sample_rate:None);
  s29_pd "dg-e5-c3" (A.describe_deepgram ~encoding:(Some "wav") ~container:(Some "WAV") ~sample_rate:None);
  s29_pd "dg-e5-c4" (A.describe_deepgram ~encoding:(Some "wav") ~container:(Some "") ~sample_rate:None);
  s29_pd "dg-e5-c5" (A.describe_deepgram ~encoding:(Some "wav") ~container:(Some "ogg") ~sample_rate:None);
  s29_pd "dg-e6-c0" (A.describe_deepgram ~encoding:(Some "") ~container:None ~sample_rate:None);
  s29_pd "dg-e6-c1" (A.describe_deepgram ~encoding:(Some "") ~container:(Some "none") ~sample_rate:None);
  s29_pd "dg-e6-c2" (A.describe_deepgram ~encoding:(Some "") ~container:(Some "wav") ~sample_rate:None);
  s29_pd "dg-e6-c3" (A.describe_deepgram ~encoding:(Some "") ~container:(Some "WAV") ~sample_rate:None);
  s29_pd "dg-e6-c4" (A.describe_deepgram ~encoding:(Some "") ~container:(Some "") ~sample_rate:None);
  s29_pd "dg-e6-c5" (A.describe_deepgram ~encoding:(Some "") ~container:(Some "ogg") ~sample_rate:None);
  s29_pd "dg-e7-c0" (A.describe_deepgram ~encoding:(Some "LINEAR16") ~container:None ~sample_rate:None);
  s29_pd "dg-e7-c1" (A.describe_deepgram ~encoding:(Some "LINEAR16") ~container:(Some "none") ~sample_rate:None);
  s29_pd "dg-e7-c2" (A.describe_deepgram ~encoding:(Some "LINEAR16") ~container:(Some "wav") ~sample_rate:None);
  s29_pd "dg-e7-c3" (A.describe_deepgram ~encoding:(Some "LINEAR16") ~container:(Some "WAV") ~sample_rate:None);
  s29_pd "dg-e7-c4" (A.describe_deepgram ~encoding:(Some "LINEAR16") ~container:(Some "") ~sample_rate:None);
  s29_pd "dg-e7-c5" (A.describe_deepgram ~encoding:(Some "LINEAR16") ~container:(Some "ogg") ~sample_rate:None);
  s29_pd "dg-e8-c0" (A.describe_deepgram ~encoding:(Some "opus") ~container:None ~sample_rate:None);
  s29_pd "dg-e8-c1" (A.describe_deepgram ~encoding:(Some "opus") ~container:(Some "none") ~sample_rate:None);
  s29_pd "dg-e8-c2" (A.describe_deepgram ~encoding:(Some "opus") ~container:(Some "wav") ~sample_rate:None);
  s29_pd "dg-e8-c3" (A.describe_deepgram ~encoding:(Some "opus") ~container:(Some "WAV") ~sample_rate:None);
  s29_pd "dg-e8-c4" (A.describe_deepgram ~encoding:(Some "opus") ~container:(Some "") ~sample_rate:None);
  s29_pd "dg-e8-c5" (A.describe_deepgram ~encoding:(Some "opus") ~container:(Some "ogg") ~sample_rate:None);
  s29_pd "dg-rate0" (A.describe_deepgram ~encoding:(Some "linear16") ~container:(Some "none") ~sample_rate:(Some (0)));
  s29_pd "dg-rate-neg" (A.describe_deepgram ~encoding:(Some "mulaw") ~container:(Some "none") ~sample_rate:(Some (-5)));
  s29_pd "dg-rate-ignored-wav" (A.describe_deepgram ~encoding:(Some "linear16") ~container:(Some "wav") ~sample_rate:(Some (12345)));
  s29_pd "dg-rate-ignored-mp3" (A.describe_deepgram ~encoding:(Some "mp3") ~container:None ~sample_rate:(Some (12345)));
  s29_pd "x01-dg-container-none-space" (A.describe_deepgram ~encoding:(Some "linear16") ~container:(Some "none ") ~sample_rate:None);
  s29_pd "x02-dg-container-None" (A.describe_deepgram ~encoding:(Some "linear16") ~container:(Some "None") ~sample_rate:None);
  s29_pio "srm00" (A.sample_rate_of_mime None);
  s29_pio "srm01" (A.sample_rate_of_mime (Some ""));
  s29_pio "srm02" (A.sample_rate_of_mime (Some "audio/L16;codec=pcm;rate=24000"));
  s29_pio "srm03" (A.sample_rate_of_mime (Some "audio/L16;rate=8000"));
  s29_pio "srm04" (A.sample_rate_of_mime (Some "RATE=16000"));
  s29_pio "srm05" (A.sample_rate_of_mime (Some "Rate=11025"));
  s29_pio "srm06" (A.sample_rate_of_mime (Some "xrate=123"));
  s29_pio "srm07" (A.sample_rate_of_mime (Some "rate="));
  s29_pio "srm08" (A.sample_rate_of_mime (Some "rate=;rate=16000"));
  s29_pio "srm09" (A.sample_rate_of_mime (Some "rate=abc;rate=16000"));
  s29_pio "srm10" (A.sample_rate_of_mime (Some "rate=-5"));
  s29_pio "srm11" (A.sample_rate_of_mime (Some "rate= 5"));
  s29_pio "srm12" (A.sample_rate_of_mime (Some "rate=+5"));
  s29_pio "srm13" (A.sample_rate_of_mime (Some "rate=0016000x"));
  s29_pio "srm14" (A.sample_rate_of_mime (Some "rate=16000.5"));
  s29_pio "srm15" (A.sample_rate_of_mime (Some "rate=0"));
  s29_pio "srm16" (A.sample_rate_of_mime (Some "rate=4611686018427387903"));
  s29_pio "srm17" (A.sample_rate_of_mime (Some "rate=4611686018427387904"));
  s29_pio "srm18" (A.sample_rate_of_mime (Some "rate=99999999999999999999999"));
  s29_pio "srm19" (A.sample_rate_of_mime (Some "rate=00000000000000000000000001"));
  s29_pio "srm20" (A.sample_rate_of_mime (Some "rat=5"));
  s29_pio "srm21" (A.sample_rate_of_mime (Some "rate"));
  s29_pio "srm22" (A.sample_rate_of_mime (Some "rate=5rate=6"));
  s29_pio "srm23" (A.sample_rate_of_mime (Some "audio/wav; rate =8000"));
  s29_pio "srm24" (A.sample_rate_of_mime (Some "\xffrate=42"));
  s29_pio "srm25" (A.sample_rate_of_mime (Some "rate=5;rate="));
  s29_pio "srm26" (A.sample_rate_of_mime (Some "rate==5"));
  s29_pio "srm27" (A.sample_rate_of_mime (Some "raterate=7"));
  s29_pd "gg00" (A.describe_google ~mime_type:None);
  s29_pd "gg01" (A.describe_google ~mime_type:(Some ""));
  s29_pd "gg02" (A.describe_google ~mime_type:(Some "audio/wav"));
  s29_pd "gg03" (A.describe_google ~mime_type:(Some "AUDIO/WAV"));
  s29_pd "gg04" (A.describe_google ~mime_type:(Some " audio/wav ; rate=8000"));
  s29_pd "gg05" (A.describe_google ~mime_type:(Some "audio/wav;rate=0"));
  s29_pd "gg06" (A.describe_google ~mime_type:(Some "audio/wav;rate="));
  s29_pd "gg07" (A.describe_google ~mime_type:(Some "audio/wav;rate=99999999999999999"));
  s29_pd "gg08" (A.describe_google ~mime_type:(Some "audio/L16;codec=pcm;rate=16000"));
  s29_pd "gg09" (A.describe_google ~mime_type:(Some "Audio/PCM"));
  s29_pd "gg10" (A.describe_google ~mime_type:(Some " audio/mpeg "));
  s29_pd "gg11" (A.describe_google ~mime_type:(Some "\x0baudio/wav\x0b"));
  s29_pd "gg12" (A.describe_google ~mime_type:(Some "\x0caudio/wav\x0c"));
  s29_pd "gg13" (A.describe_google ~mime_type:(Some "audio/wavx"));
  s29_pd "gg14" (A.describe_google ~mime_type:(Some ";rate=4000"));
  s29_pd "gg15" (A.describe_google ~mime_type:(Some "audio/wav;RATE=22050"));
  s29_pd "gg16" (A.describe_google ~mime_type:(Some "text/plain;rate=1;rate=2"));
  s29_pd "gg17" (A.describe_google ~mime_type:(Some "\xff\xfe"));
  s29_pd "gg18" (A.describe_google ~mime_type:(Some "audio/wav;"));
  s29_pd "gg19" (A.describe_google ~mime_type:(Some "audio/wav ;x"));
  s29_pd "gg20" (A.describe_google ~mime_type:(Some ";audio/wav"));
  s29_p "prov-openai-speech" (A.provider_of_route "openai-speech");
  s29_p "prov-google-speech" (A.provider_of_route "google-speech");
  s29_p "prov-elevenlabs-speech" (A.provider_of_route "elevenlabs-speech");
  s29_p "prov-cartesia-speech" (A.provider_of_route "cartesia-speech");
  s29_p "prov-deepgram-speech" (A.provider_of_route "deepgram-speech");
  s29_p "prov-xai-speech" (A.provider_of_route "xai-speech");
  s29_p "prov-" (A.provider_of_route "");
  s29_p "prov-openai" (A.provider_of_route "openai");
  s29_p "prov-OpenAI-speech" (A.provider_of_route "OpenAI-speech");
  s29_p "prov-custom-route" (A.provider_of_route "custom-route");
  s29_pb "gem00" (A.is_gemini_38_tts "");
  s29_pb "gem38-00" (A.is_gemini_38 "");
  s29_pb "gem01" (A.is_gemini_38_tts "gemini-3.8-");
  s29_pb "gem38-01" (A.is_gemini_38 "gemini-3.8-");
  s29_pb "gem02" (A.is_gemini_38_tts "gemini-3.8-tts");
  s29_pb "gem38-02" (A.is_gemini_38 "gemini-3.8-tts");
  s29_pb "gem03" (A.is_gemini_38_tts "gemini-3.8--tts");
  s29_pb "gem38-03" (A.is_gemini_38 "gemini-3.8--tts");
  s29_pb "gem04" (A.is_gemini_38_tts "gemini-3.8-x-tts");
  s29_pb "gem38-04" (A.is_gemini_38 "gemini-3.8-x-tts");
  s29_pb "gem05" (A.is_gemini_38_tts "gemini-3.8-x-tts-hd");
  s29_pb "gem38-05" (A.is_gemini_38 "gemini-3.8-x-tts-hd");
  s29_pb "gem06" (A.is_gemini_38_tts "gemini-3.8-x-ttsfoo");
  s29_pb "gem38-06" (A.is_gemini_38 "gemini-3.8-x-ttsfoo");
  s29_pb "gem07" (A.is_gemini_38_tts "gemini-3.8-x-ttsfoo-tts");
  s29_pb "gem38-07" (A.is_gemini_38 "gemini-3.8-x-ttsfoo-tts");
  s29_pb "gem08" (A.is_gemini_38_tts "gemini-3.8-x-tt");
  s29_pb "gem38-08" (A.is_gemini_38 "gemini-3.8-x-tt");
  s29_pb "gem09" (A.is_gemini_38_tts "gemini-3.8-x-tt-tts");
  s29_pb "gem38-09" (A.is_gemini_38 "gemini-3.8-x-tt-tts");
  s29_pb "gem10" (A.is_gemini_38_tts "gemini-3.8-tts-tts");
  s29_pb "gem38-10" (A.is_gemini_38 "gemini-3.8-tts-tts");
  s29_pb "gem11" (A.is_gemini_38_tts "gemini-3.80-x-tts");
  s29_pb "gem38-11" (A.is_gemini_38 "gemini-3.80-x-tts");
  s29_pb "gem12" (A.is_gemini_38_tts "gemini-3.8");
  s29_pb "gem38-12" (A.is_gemini_38 "gemini-3.8");
  s29_pb "gem13" (A.is_gemini_38_tts "GEMINI-3.8-x-tts");
  s29_pb "gem38-13" (A.is_gemini_38 "GEMINI-3.8-x-tts");
  s29_pb "gem14" (A.is_gemini_38_tts "gemini-3.8-X-TTS");
  s29_pb "gem38-14" (A.is_gemini_38 "gemini-3.8-X-TTS");
  s29_pb "gem15" (A.is_gemini_38_tts "xgemini-3.8-x-tts");
  s29_pb "gem38-15" (A.is_gemini_38 "xgemini-3.8-x-tts");
  s29_pb "gem16" (A.is_gemini_38_tts "gemini-3.8--tts-");
  s29_pb "gem38-16" (A.is_gemini_38 "gemini-3.8--tts-");
  s29_pb "gem17" (A.is_gemini_38_tts "gemini-3.8-a-b-c-tts");
  s29_pb "gem38-17" (A.is_gemini_38 "gemini-3.8-a-b-c-tts");
  s29_pb "gem18" (A.is_gemini_38_tts "gemini-3.8-\xff-tts");
  s29_pb "gem38-18" (A.is_gemini_38 "gemini-3.8-\xff-tts");
  s29_pb "gem19" (A.is_gemini_38_tts "gemini-3.8--tts-x");
  s29_pb "gem38-19" (A.is_gemini_38 "gemini-3.8--tts-x");
  s29_pb "gem20" (A.is_gemini_38_tts "gemini-3.8- -tts");
  s29_pb "gem38-20" (A.is_gemini_38 "gemini-3.8- -tts");
  s29_pu "cu-base-openai-speech" (s29_full ~route:"openai-speech" ~model:"m" ~format:None ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-base-google-speech" (s29_full ~route:"google-speech" ~model:"m" ~format:None ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-base-elevenlabs-speech" (s29_full ~route:"elevenlabs-speech" ~model:"m" ~format:None ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-base-cartesia-speech" (s29_full ~route:"cartesia-speech" ~model:"m" ~format:None ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-base-deepgram-speech" (s29_full ~route:"deepgram-speech" ~model:"m" ~format:None ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-base-xai-speech" (s29_full ~route:"xai-speech" ~model:"m" ~format:None ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-base-unknown" (s29_full ~route:"unknown" ~model:"m" ~format:None ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-base-" (s29_full ~route:"" ~model:"m" ~format:None ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-oa-lang" (s29_full ~language:(Some "en") ~route:"openai-speech" ~model:"m" ~format:(Some "ogg") ~timestamps:true ~instructions:(Some "i") ~voice:(Some "v") ~stream:true ());
  s29_pu "cu-oa-lang-allowed" (s29_full ~language:(Some "en") ~language_allowed:true ~route:"openai-speech" ~model:"m" ~format:(Some "ogg") ~timestamps:true ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-oa-lang-explicit-none" (s29_full ~language:None ~route:"openai-speech" ~model:"m" ~format:None ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-oa-lang-empty" (s29_full ~language:(Some "") ~route:"openai-speech" ~model:"m" ~format:None ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "x03-oa-allowed-format" (s29_full ~language:(Some "en") ~language_allowed:true ~route:"openai-speech" ~model:"m" ~format:(Some "ogg") ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-oa-fmt-mp3" (s29_full ~route:"openai-speech" ~model:"m" ~format:(Some "mp3") ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-oa-fmt-opus" (s29_full ~route:"openai-speech" ~model:"m" ~format:(Some "opus") ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-oa-fmt-aac" (s29_full ~route:"openai-speech" ~model:"m" ~format:(Some "aac") ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-oa-fmt-flac" (s29_full ~route:"openai-speech" ~model:"m" ~format:(Some "flac") ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-oa-fmt-wav" (s29_full ~route:"openai-speech" ~model:"m" ~format:(Some "wav") ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-oa-fmt-pcm" (s29_full ~route:"openai-speech" ~model:"m" ~format:(Some "pcm") ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-oa-fmt-MP3" (s29_full ~route:"openai-speech" ~model:"m" ~format:(Some "MP3") ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-oa-fmt-" (s29_full ~route:"openai-speech" ~model:"m" ~format:(Some "") ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-oa-fmt-ogg" (s29_full ~route:"openai-speech" ~model:"m" ~format:(Some "ogg") ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-gg-all" (s29_full ~speed:(Some 1.5) ~route:"google-speech" ~model:"gemini-3.8-x-tts" ~format:(Some "pcm") ~timestamps:true ~instructions:(Some "i") ~voice:None ~stream:false ());
  s29_pu "cu-gg-speed-nan" (s29_full ~speed:(Some nan) ~route:"google-speech" ~model:"m" ~format:None ~timestamps:true ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-gg-speed-explicit-none" (s29_full ~speed:None ~route:"google-speech" ~model:"m" ~format:None ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "x04-gg-speed-zero" (s29_full ~speed:(Some 0.) ~route:"google-speech" ~model:"m" ~format:None ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-gg-ts" (s29_full ~route:"google-speech" ~model:"gemini-3.8-x-tts" ~format:(Some "pcm") ~timestamps:true ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-gg-pcm-gem-nostream" (s29_full ~route:"google-speech" ~model:"gemini-3.8-x-tts" ~format:(Some "pcm") ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-gg-pcm-gem-stream" (s29_full ~route:"google-speech" ~model:"gemini-3.8-x-tts" ~format:(Some "pcm") ~timestamps:false ~instructions:None ~voice:None ~stream:true ());
  s29_pu "cu-gg-pcm-other" (s29_full ~route:"google-speech" ~model:"other" ~format:(Some "pcm") ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-gg-wav" (s29_full ~route:"google-speech" ~model:"m" ~format:(Some "wav") ~timestamps:false ~instructions:None ~voice:None ~stream:true ());
  s29_pu "cu-el-instr" (s29_full ~route:"elevenlabs-speech" ~model:"m" ~format:(Some "wav") ~timestamps:true ~instructions:(Some "") ~voice:None ~stream:true ());
  s29_pu "cu-el-stream-wav" (s29_full ~route:"elevenlabs-speech" ~model:"m" ~format:(Some "wav") ~timestamps:false ~instructions:None ~voice:None ~stream:true ());
  s29_pu "cu-el-nostream-wav" (s29_full ~route:"elevenlabs-speech" ~model:"m" ~format:(Some "wav") ~timestamps:true ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-el-stream-mp3" (s29_full ~route:"elevenlabs-speech" ~model:"m" ~format:(Some "mp3") ~timestamps:true ~instructions:None ~voice:None ~stream:true ());
  s29_pu "x05-el-stream-none" (s29_full ~route:"elevenlabs-speech" ~model:"m" ~format:None ~timestamps:false ~instructions:None ~voice:None ~stream:true ());
  s29_pu "cu-ca-pcm-stream" (s29_full ~route:"cartesia-speech" ~model:"m" ~format:(Some "pcm") ~timestamps:false ~instructions:None ~voice:None ~stream:true ());
  s29_pu "cu-ca-wav-stream" (s29_full ~route:"cartesia-speech" ~model:"m" ~format:(Some "wav") ~timestamps:false ~instructions:None ~voice:None ~stream:true ());
  s29_pu "cu-ca-mp3-ts" (s29_full ~route:"cartesia-speech" ~model:"m" ~format:(Some "mp3") ~timestamps:true ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-ca-wav-plain" (s29_full ~route:"cartesia-speech" ~model:"m" ~format:(Some "wav") ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-ca-none-stream" (s29_full ~route:"cartesia-speech" ~model:"m" ~format:None ~timestamps:false ~instructions:None ~voice:None ~stream:true ());
  s29_pu "cu-ca-ogg-plain" (s29_full ~route:"cartesia-speech" ~model:"m" ~format:(Some "ogg") ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-ca-ogg-stream" (s29_full ~route:"cartesia-speech" ~model:"m" ~format:(Some "ogg") ~timestamps:true ~instructions:None ~voice:None ~stream:true ());
  s29_pu "cu-ca-empty" (s29_full ~route:"cartesia-speech" ~model:"m" ~format:(Some "") ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-ca-pcm-ts" (s29_full ~route:"cartesia-speech" ~model:"m" ~format:(Some "pcm") ~timestamps:true ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-ca-instr-first" (s29_full ~route:"cartesia-speech" ~model:"m" ~format:(Some "ogg") ~timestamps:true ~instructions:(Some "i") ~voice:None ~stream:true ());
  s29_pu "cu-dg-all" (s29_full ~language:(Some "en") ~route:"deepgram-speech" ~model:"m" ~format:(Some "ogg") ~timestamps:true ~instructions:(Some "i") ~voice:(Some "v") ~stream:true ());
  s29_pu "cu-dg-lang" (s29_full ~language:(Some "en") ~route:"deepgram-speech" ~model:"m" ~format:None ~timestamps:true ~instructions:(Some "i") ~voice:None ~stream:false ());
  s29_pu "cu-dg-instr" (s29_full ~route:"deepgram-speech" ~model:"m" ~format:None ~timestamps:true ~instructions:(Some "i") ~voice:None ~stream:false ());
  s29_pu "cu-dg-ts" (s29_full ~route:"deepgram-speech" ~model:"m" ~format:(Some "ogg") ~timestamps:true ~instructions:None ~voice:None ~stream:false ());
  s29_pu "x06-dg-voice-empty" (s29_full ~route:"deepgram-speech" ~model:"m" ~format:None ~timestamps:false ~instructions:None ~voice:(Some "") ~stream:false ());
  s29_pu "cu-xai-fmt-mp3" (s29_full ~route:"xai-speech" ~model:"m" ~format:(Some "mp3") ~timestamps:true ~instructions:None ~voice:None ~stream:true ());
  s29_pu "cu-xai-fmt-wav" (s29_full ~route:"xai-speech" ~model:"m" ~format:(Some "wav") ~timestamps:true ~instructions:None ~voice:None ~stream:true ());
  s29_pu "cu-xai-fmt-pcm" (s29_full ~route:"xai-speech" ~model:"m" ~format:(Some "pcm") ~timestamps:true ~instructions:None ~voice:None ~stream:true ());
  s29_pu "cu-xai-fmt-mulaw" (s29_full ~route:"xai-speech" ~model:"m" ~format:(Some "mulaw") ~timestamps:true ~instructions:None ~voice:None ~stream:true ());
  s29_pu "cu-xai-fmt-alaw" (s29_full ~route:"xai-speech" ~model:"m" ~format:(Some "alaw") ~timestamps:true ~instructions:None ~voice:None ~stream:true ());
  s29_pu "cu-xai-fmt-opus" (s29_full ~route:"xai-speech" ~model:"m" ~format:(Some "opus") ~timestamps:true ~instructions:None ~voice:None ~stream:true ());
  s29_pu "cu-xai-fmt-" (s29_full ~route:"xai-speech" ~model:"m" ~format:(Some "") ~timestamps:true ~instructions:None ~voice:None ~stream:true ());
  s29_pu "cu-xai-instr-first" (s29_full ~route:"xai-speech" ~model:"m" ~format:(Some "opus") ~timestamps:false ~instructions:(Some "i") ~voice:None ~stream:false ());
  s29_pu "cu-provider-override" (s29_full ~provider:"custom" ~route:"openai-speech" ~model:"m" ~format:None ~timestamps:true ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-provider-empty" (s29_full ~provider:"" ~route:"openai-speech" ~model:"m" ~format:None ~timestamps:true ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-unknown-all" (s29_full ~speed:(Some 1.) ~language:(Some "en") ~route:"mystery" ~model:"gemini-3.8-x-tts" ~format:(Some "ogg") ~timestamps:true ~instructions:(Some "i") ~voice:(Some "v") ~stream:true ());
  s29_pu "cu-wrap-google-pcm-gem" (A.check_unsupported ~route:"google-speech" ~model:"gemini-3.8-x-tts" ~format:(Some "pcm") ~timestamps:false ~instructions:None ~voice:None ~stream:false);
  s29_pu "cu-wrap-openai-ts" (A.check_unsupported ~route:"openai-speech" ~model:"m" ~format:None ~timestamps:true ~instructions:None ~voice:None ~stream:false);
  s29_pu "cu-wrap-deepgram-ts" (A.check_unsupported ~route:"deepgram-speech" ~model:"m" ~format:None ~timestamps:true ~instructions:None ~voice:None ~stream:false);
  s29_pu "x07-wrap-cartesia-wav-stream" (A.check_unsupported ~route:"cartesia-speech" ~model:"m" ~format:(Some "wav") ~timestamps:false ~instructions:None ~voice:None ~stream:true);
  s29_pb "vs00" (A.valid_speed None);
  s29_pb "vs01" (A.valid_speed (Some 1.));
  s29_pb "vs02" (A.valid_speed (Some 0.));
  s29_pb "vs03" (A.valid_speed (Some (-0.)));
  s29_pb "vs04" (A.valid_speed (Some (-1.)));
  s29_pb "vs05" (A.valid_speed (Some nan));
  s29_pb "vs06" (A.valid_speed (Some infinity));
  s29_pb "vs07" (A.valid_speed (Some neg_infinity));
  s29_pb "vs08" (A.valid_speed (Some 1e-320));
  s29_pb "vs09" (A.valid_speed (Some 4.9e-324));
  s29_pfo "puh00" (A.parse_usage_header None);
  s29_pfo "puh01" (A.parse_usage_header (Some ""));
  s29_pfo "puh02" (A.parse_usage_header (Some " "));
  s29_pfo "puh03" (A.parse_usage_header (Some "\x09\x0a\x0d\x0c"));
  s29_pfo "puh04" (A.parse_usage_header (Some "5"));
  s29_pfo "puh05" (A.parse_usage_header (Some " 5 "));
  s29_pfo "puh06" (A.parse_usage_header (Some "+5"));
  s29_pfo "puh07" (A.parse_usage_header (Some "-5"));
  s29_pfo "puh08" (A.parse_usage_header (Some "-0"));
  s29_pfo "puh09" (A.parse_usage_header (Some "0"));
  s29_pfo "puh10" (A.parse_usage_header (Some ".5"));
  s29_pfo "puh11" (A.parse_usage_header (Some "5."));
  s29_pfo "puh12" (A.parse_usage_header (Some "1e3"));
  s29_pfo "puh13" (A.parse_usage_header (Some "1E-3"));
  s29_pfo "puh14" (A.parse_usage_header (Some "0x1p4"));
  s29_pfo "puh15" (A.parse_usage_header (Some "0x10"));
  s29_pfo "puh16" (A.parse_usage_header (Some "1_000"));
  s29_pfo "puh17" (A.parse_usage_header (Some "_1"));
  s29_pfo "puh18" (A.parse_usage_header (Some "1_"));
  s29_pfo "puh19" (A.parse_usage_header (Some "inf"));
  s29_pfo "puh20" (A.parse_usage_header (Some "Infinity"));
  s29_pfo "puh21" (A.parse_usage_header (Some "-inf"));
  s29_pfo "puh22" (A.parse_usage_header (Some "nan"));
  s29_pfo "puh23" (A.parse_usage_header (Some "nan(123)"));
  s29_pfo "puh24" (A.parse_usage_header (Some "5 5"));
  s29_pfo "puh25" (A.parse_usage_header (Some "5x"));
  s29_pfo "puh26" (A.parse_usage_header (Some "x5"));
  s29_pfo "puh27" (A.parse_usage_header (Some "\x0b5"));
  s29_pfo "puh28" (A.parse_usage_header (Some "\x0b 5"));
  s29_pfo "puh29" (A.parse_usage_header (Some "5\x0b"));
  s29_pfo "puh30" (A.parse_usage_header (Some "1e999"));
  s29_pfo "puh31" (A.parse_usage_header (Some "1e-999"));
  s29_pfo "puh32" (A.parse_usage_header (Some "-1e-999"));
  s29_pfo "puh33" (A.parse_usage_header (Some "0.1"));
  s29_pfo "puh34" (A.parse_usage_header (Some "  +0x1.8p1  "));
  s29_pfo "puh35" (A.parse_usage_header (Some "5\x0a5"));
  s29_pfo "puh36" (A.parse_usage_header (Some "."));
  s29_pfo "puh37" (A.parse_usage_header (Some "+"));
  s29_pfo "puh38" (A.parse_usage_header (Some "e5"));
  s29_pfo "puh39" (A.parse_usage_header (Some "1e"));
  s29_pfo "puh40" (A.parse_usage_header (Some "1e+"));
  s29_pfo "puh41" (A.parse_usage_header (Some "0b101"));
  s29_pfo "puh42" (A.parse_usage_header (Some "0o17"));
  s29_pfo "puh43" (A.parse_usage_header (Some "1_000.5"));
  s29_pfo "puh44" (A.parse_usage_header (Some "0x1p-2"));
  s29_pfo "puh45" (A.parse_usage_header (Some "5e-324"));
  s29_pfo "puh46" (A.parse_usage_header (Some "2.5e-324"));
  s29_pfo "puh47" (A.parse_usage_header (Some "0x1.fffffffffffffp1023"));
  s29_pfo "puh48" (A.parse_usage_header (Some "9007199254740993"));
  s29_pfo "puh49" (A.parse_usage_header (Some "1e308"));
  s29_pfo "puh50" (A.parse_usage_header (Some "1.7976931348623157e308"));
  s29_pe "cof00" (A.classify_openai_frame "");
  s29_pe "cof01" (A.classify_openai_frame "not json");
  s29_pe "cof02" (A.classify_openai_frame "{");
  s29_pe "cof03" (A.classify_openai_frame "null");
  s29_pe "cof04" (A.classify_openai_frame "[]");
  s29_pe "cof05" (A.classify_openai_frame "123");
  s29_pe "cof06" (A.classify_openai_frame "\"x\"");
  s29_pe "cof07" (A.classify_openai_frame "{}");
  s29_pe "cof08" (A.classify_openai_frame "{\"type\":\"speech.audio.delta\",\"audio\":\"aGVsbG8=\"}");
  s29_pe "cof09" (A.classify_openai_frame "{\"type\":\"speech.audio.delta\",\"audio\":\"\"}");
  s29_pe "cof10" (A.classify_openai_frame "{\"type\":\"speech.audio.delta\",\"audio\":\"===\"}");
  s29_pe "cof11" (A.classify_openai_frame "{\"type\":\"speech.audio.delta\",\"audio\":\"a-b_c\"}");
  s29_pe "cof12" (A.classify_openai_frame "{\"type\":\"speech.audio.delta\",\"audio\":\"a b\"}");
  s29_pe "cof13" (A.classify_openai_frame "{\"type\":\"speech.audio.delta\",\"audio\":\"a\\nb\"}");
  s29_pe "cof14" (A.classify_openai_frame "{\"type\":\"speech.audio.delta\"}");
  s29_pe "cof15" (A.classify_openai_frame "{\"type\":\"speech.audio.delta\",\"audio\":123}");
  s29_pe "cof16" (A.classify_openai_frame "{\"type\":\"speech.audio.delta\",\"audio\":null}");
  s29_pe "cof17" (A.classify_openai_frame "{\"type\":\"speech.audio.done\"}");
  s29_pe "cof18" (A.classify_openai_frame "{\"type\":123,\"audio\":\"!!!\"}");
  s29_pe "cof19" (A.classify_openai_frame "{\"audio\":\"!!!\"}");
  s29_pe "cof20" (A.classify_openai_frame "{\"type\":\"speech.audio.delta\",\"type\":\"other\",\"audio\":\"!!!\"}");
  s29_pe "cof21" (A.classify_openai_frame "{\"type\":\"other\",\"type\":\"speech.audio.delta\",\"audio\":\"!!!\"}");
  s29_pe "cof22" (A.classify_openai_frame "{/*c*/\"type\":\"speech.audio.delta\",\"audio\":\"QUJD\",}");
  s29_pe "cof23" (A.classify_openai_frame "\xef\xbb\xbf{\"type\":\"speech.audio.delta\",\"audio\":\"QUJD\"}");
  s29_pe "cof24" (A.classify_openai_frame "{\"type\":\"speech.audio.delta\",\"audio\":\"\xc3\xa9\"}");
  s29_pe "cof25" (A.classify_openai_frame "{\"type\":\"speech.audio.delta\",\"audio\":\"+/\"}");
  s29_pe "cof26" (A.classify_openai_frame "{\"type\":\"speech.audio.delta\",\"audio\":\"QUJDRA\"}");
  s29_pe "ccf00" (A.classify_cartesia_frame "");
  s29_pe "ccf01" (A.classify_cartesia_frame "not json");
  s29_pe "ccf02" (A.classify_cartesia_frame "null");
  s29_pe "ccf03" (A.classify_cartesia_frame "[]");
  s29_pe "ccf04" (A.classify_cartesia_frame "{}");
  s29_pe "ccf05" (A.classify_cartesia_frame "{\"type\":\"error\",\"title\":\"T\",\"message\":\"M\"}");
  s29_pe "ccf06" (A.classify_cartesia_frame "{\"type\":\"error\"}");
  s29_pe "ccf07" (A.classify_cartesia_frame "{\"type\":\"error\",\"title\":1,\"message\":null}");
  s29_pe "ccf08" (A.classify_cartesia_frame "{\"type\":\"error\",\"title\":\"\",\"message\":\"\"}");
  s29_pe "ccf09" (A.classify_cartesia_frame "{\"type\":\"Error\",\"title\":\"T\"}");
  s29_pe "ccf10" (A.classify_cartesia_frame "{\"type\":\"data\",\"title\":\"T\"}");
  s29_pe "ccf11" (A.classify_cartesia_frame "{\"type\":\"error\",\"title\":\"a\",\"title\":\"b\",\"message\":\"m\"}");
  s29_pe "ccf12" (A.classify_cartesia_frame "{\"type\":\"error\",\"message\":\"\xff\"}");
  s29_pe "ccf13" (A.classify_cartesia_frame "{\"type\":\"error\",\"title\":\"%s %d\",\"message\":\"100%\"}");
  s29_pe "cgb00" (A.classify_google_body "");
  s29_pe "cgb01" (A.classify_google_body "not json");
  s29_pe "cgb02" (A.classify_google_body "null");
  s29_pe "cgb03" (A.classify_google_body "{}");
  s29_pe "cgb04" (A.classify_google_body "{\"promptFeedback\":{\"blockReason\":\"SAFETY\"}}");
  s29_pe "cgb05" (A.classify_google_body "{\"promptFeedback\":{\"blockReason\":null}}");
  s29_pe "cgb06" (A.classify_google_body "{\"promptFeedback\":{\"blockReason\":0}}");
  s29_pe "cgb07" (A.classify_google_body "{\"promptFeedback\":{}}");
  s29_pe "cgb08" (A.classify_google_body "{\"promptFeedback\":\"blockReason\"}");
  s29_pe "cgb09" (A.classify_google_body "{\"promptFeedback\":[{\"blockReason\":1}]}");
  s29_pe "cgb10" (A.classify_google_body "{\"promptFeedback\":null}");
  s29_pe "cgb11" (A.classify_google_body "{\"candidates\":[]}");
  s29_pe "cgb12" (A.classify_google_body "{\"promptFeedback\":{\"blockReason\":\"X\"},\"promptFeedback\":{}}");
  s29_pe "cgb13" (A.classify_google_body "{\"promptFeedback\":{\"blockReason\":false}}");
  s29_pr "prec00" (A.parse_record "");
  s29_pr "prec01" (A.parse_record "not json");
  s29_pr "prec02" (A.parse_record "null");
  s29_pr "prec03" (A.parse_record "[]");
  s29_pr "prec04" (A.parse_record "123");
  s29_pr "prec05" (A.parse_record "\"x\"");
  s29_pr "prec06" (A.parse_record "{}");
  s29_pr "prec07" (A.parse_record "{\"audio_base64\":\"QUJD\"}");
  s29_pr "prec08" (A.parse_record "{\"audio_base64\":123}");
  s29_pr "prec09" (A.parse_record "{\"audio_base64\":\"QQ==\",\"alignment\":{\"characters\":[\"a\",\"b\"],\"character_start_times_seconds\":[0,0.5],\"character_end_times_seconds\":[0.5,1]}}");
  s29_pr "prec10" (A.parse_record "{\"alignment\":{\"characters\":[\"a\",1,\"b\",null,\"c\"],\"character_start_times_seconds\":[0,\"x\",2],\"character_end_times_seconds\":[1]}}");
  s29_pr "prec11" (A.parse_record "{\"alignment\":{\"characters\":[\"a\"],\"character_start_times_seconds\":[1e999,-0],\"character_end_times_seconds\":[-0.0]}}");
  s29_pr "prec12" (A.parse_record "{\"alignment\":\"nope\"}");
  s29_pr "prec13" (A.parse_record "{\"alignment\":null}");
  s29_pr "prec14" (A.parse_record "{\"alignment\":{\"characters\":\"ab\"}}");
  s29_pr "prec15" (A.parse_record "{\"alignment\":{\"characters\":[],\"character_start_times_seconds\":[1]}}");
  s29_pr "prec16" (A.parse_record "{\"audio_base64\":\"a\",\"audio_base64\":\"b\"}");
  s29_pr "prec17" (A.parse_record "{\"alignment\":{\"characters\":[\"\\u00e9\",\"\\ud83d\\ude00\"]}}");
  s29_pr "prec18" (A.parse_record "{\"alignment\":{\"characters\":[[\"a\"],\"b\"],\"character_start_times_seconds\":[true,2],\"character_end_times_seconds\":[3,4,5]}}");
  s29_pr "prec19" (A.parse_record "{\"alignment\":{\"characters\":[\"a\",\"b\"],\"character_start_times_seconds\":\"nope\"}}");
  s29_show_chunks "ch-empty" [];
  s29_show_chunks "ch-one" [ "{\"audio_base64\":\"QQ==\"}\x0a" ];
  s29_show_chunks "ch-no-newline" [ "{\"audio_base64\":\"QQ==\"}" ];
  s29_show_chunks "ch-split" [ "{\"audio_base64\":"; "\"QQ==\"}\x0a{\"audio_"; "base64\":\"Qg==\"}\x0a" ];
  s29_show_chunks "ch-multi" [ "{\"audio_base64\":\"QQ==\"}\x0a{\"audio_base64\":\"Qg==\"}\x0a" ];
  s29_show_chunks "ch-blank-lines" [ "\x0a  \x0a\x09\x0a{\"audio_base64\":\"QQ==\"}\x0a\x0a" ];
  s29_show_chunks "ch-crlf" [ "{\"audio_base64\":\"QQ==\"}\x0d\x0a" ];
  s29_show_chunks "ch-spaces" [ "  {\"audio_base64\":\"QQ==\"}  \x0a" ];
  s29_show_chunks "ch-vt" [ "\x0b{\"audio_base64\":\"QQ==\"}\x0a" ];
  s29_show_chunks "ch-bad-then-good" [ "not json\x0a{\"audio_base64\":\"QQ==\"}\x0a{\"bad\"\x0a{\"audio_base64\":\"Qg==\"}\x0a" ];
  s29_show_chunks "ch-nonobject" [ "null\x0a123\x0a" ];
  s29_show_chunks "ch-trailing-partial" [ "{\"audio_base64\":\"QQ==\"}\x0a{\"audio_base64\":\"Qg==\"}" ];
  s29_show_chunks "ch-empty-chunks" [ ""; ""; "{\"audio_base64\":\"QQ==\"}\x0a"; "" ];
  s29_show_chunks "x08-ch-cr-split" [ "{\"audio_base64\":\"QQ==\"}\x0d"; "\x0a" ];
  s29_show_chunks "x09-ch-ff-line" [ "{\"audio_base64\":\"QQ==\"}\x0c\x0a" ];
  s29_show_chunks "x10-ch-blank-between" [ "{\"audio_base64\":\"QQ==\"}\x0a\x0a\x0a{\"audio_base64\":\"Qg==\"}\x0a" ];
  s29_p "events-empty" (String.concat "," (A.event_types_of_records []))

let () =
  slice29_jsonfix_run ();
  slice29_usage_limits_run ();
  slice29_server9_run ();
  slice29_ai_speech_run ()
