(* Probe for lib/plugin_transform.ml domain sections (lines 1-572
   and 816-1174; State 573-815 already ported, used here only as
   the transform/get/batch surface). Oracle json.ml +
   plugin_transform.ml verbatim in this dir. Prints labelled
   Json.to_string / %S / hex lines. *)

open Plugin_transform

let obj fields = Json.Object fields
let str s = Json.String s
let num s = Json.Number s
let arr items = Json.Array items
let parse s = Json.parse_exn s

let p label value = Printf.printf "%s = %s\n" label value
let pj label value = p label (Json.to_string value)
let pjo label = function
  | None -> p label "None"
  | Some value -> p label ("Some " ^ Json.to_string value)

let pjl label values = pj label (arr values)
let ps label s = p label (Printf.sprintf "%S" s)
let pso label = function
  | None -> p label "None"
  | Some s -> p label (Printf.sprintf "Some %S" s)

let pb label b = p label (string_of_bool b)
let pi label i = p label (string_of_int i)

let pss label ss =
  p label ("[" ^ String.concat "; " (List.map (Printf.sprintf "%S") ss) ^ "]")

let ppairs label pairs = pj label (obj pairs)

let hex s =
  let buf = Buffer.create (2 * String.length s) in
  String.iter
    (fun c -> Buffer.add_string buf (Printf.sprintf "%02x" (Char.code c)))
    s;
  Buffer.contents buf

let phex label s = p label (hex s)
let pjhex label value = phex label (Json.to_string value)

let show_result = function
  | Ok value -> "Ok " ^ Json.to_string value
  | Error message -> "Error " ^ Printf.sprintf "%S" message

let pres label result = p label (show_result result)

let attempt label f =
  match f () with
  | value -> p label ("ok " ^ value)
  | exception cause -> p label ("raise " ^ Printexc.to_string cause)

let record_json (record : provider_record) =
  obj
    ([ ("provider", record.provider); ("models", obj record.models) ]
    @
    match record.source_connection with
    | Some connection -> [ ("sourceConnection", connection) ]
    | None -> [])

let prec label record = pj label (record_json record)

let preco label = function
  | None -> p label "None"
  | Some record -> p label ("Some " ^ Json.to_string (record_json record))

let pprov_state label (state : provider_state) =
  pj label (obj (List.map (fun (id, record) -> (id, record_json record)) state))

let pagent_state label (state : agent_state) =
  pj label
    (obj
       [
         ("agents", obj state.agents);
         ( "default",
           match state.default with Some d -> str d | None -> Json.Null );
       ])

let pmodel_state label (state : model_state) =
  pj label
    (obj
       [
         ( "models",
           obj (List.map (fun (id, models) -> (id, obj models)) state.models) );
         ( "defaultModel",
           match state.default_model with
           | Some (provider_id, model_id) ->
               obj [ ("providerID", str provider_id); ("modelID", str model_id) ]
           | None -> Json.Null );
         ( "providers",
           obj
             (List.map
                (fun (id, record) -> (id, record_json record))
                state.providers) );
       ])

let pdefault_model label = function
  | None -> p label "None"
  | Some (provider_id, model_id) ->
      p label (Printf.sprintf "Some (%S, %S)" provider_id model_id)

(* ---------- field / string_field / set_field / clone ---------- *)

let () =
  let dup = obj [ ("a", num "1"); ("a", num "2"); ("b", num "3") ] in
  pjo "field dup a (first)" (field "a" dup);
  pjo "field dup b" (field "b" dup);
  pjo "field missing" (field "z" dup);
  pjo "field array" (field "a" (arr [ obj [ ("a", num "1") ] ]));
  pjo "field string" (field "a" (str "a"));
  pjo "field null" (field "a" Json.Null);
  pjo "field number" (field "a" (num "1"));
  pso "string_field dup strings"
    (string_field "a" (obj [ ("a", str "first"); ("a", str "second") ]));
  pso "string_field first non-string blocks second"
    (string_field "a" (obj [ ("a", num "1"); ("a", str "second") ]));
  pso "string_field null" (string_field "a" (obj [ ("a", Json.Null) ]));
  pso "string_field non-object" (string_field "a" (arr []));
  pj "set_field existing dup -> front, old keys deleted"
    (set_field "a" (num "9")
       (obj [ ("b", num "1"); ("a", num "2"); ("c", num "3"); ("a", num "4") ]));
  pj "set_field new key -> front"
    (set_field "z" (num "9") (obj [ ("b", num "1"); ("c", num "2") ]));
  pj "set_field empty object" (set_field "z" (num "9") (obj []));
  pj "set_field array unchanged" (set_field "a" (num "9") (arr [ num "1" ]));
  pj "set_field string unchanged" (set_field "a" (num "9") (str "x"));
  pj "set_field number unchanged" (set_field "a" (num "9") (num "1"));
  pj "set_field null unchanged" (set_field "a" (num "9") Json.Null);
  pj "set_field bool unchanged" (set_field "a" (num "9") (Json.Bool true));
  (* clone: round-trip through to_string/parse *)
  pj "clone dup keys" (clone dup);
  pj "clone nested dup keys"
    (clone
       (obj
          [
            ("x", obj [ ("k", num "1"); ("y", num "0"); ("k", num "2") ]);
            ("x", str "last");
          ]));
  pj "clone dup in array element"
    (clone (arr [ obj [ ("k", num "1"); ("k", num "2") ] ]));
  pj "clone number 1.50e+03" (clone (num "1.50e+03"));
  pj "clone number -0" (clone (num "-0"));
  pj "clone number 1E-9" (clone (num "1E-9"));
  pj "clone number 0.1000" (clone (num "0.1000"));
  pj "clone invalid number 01" (clone (num "01"));
  pj "clone invalid number abc (parse-error fallback)" (clone (num "abc"));
  let bad = num "abc" in
  pb "clone invalid number physically == original (fallback)" (clone bad == bad);
  pjhex "clone empty number hex (fallback, empty text)" (clone (num ""));
  pj "clone scalars" (arr [ clone Json.Null; clone (Json.Bool false); clone (str "s") ]);
  let escaped = parse "\"\\u0041\\/\\u00e9\\ud83d\\ude00\\n\\t\"" in
  pjhex "parsed escapes to_string hex" escaped;
  pjhex "clone parsed escapes hex" (clone escaped);
  pj "clone string controls"
    (clone (str "a\nb\tc\rd\be\012f\x01g\x1fh\x7fi\"j\\k/l"));
  pjhex "clone string controls hex"
    (clone (str "a\nb\tc\rd\be\012f\x01g\x1fh\x7fi\"j\\k/l"));
  pj "clone literal backslash-u chars" (clone (str "\\u0041"));
  let non_utf8 = str "\xff\xfe\x80abc\xc3\x28\xe2\x82" in
  pjhex "non-utf8 to_string hex" non_utf8;
  pjhex "clone non-utf8 hex" (clone non_utf8);
  pb "clone non-utf8 equal bytes" (clone non_utf8 = non_utf8);
  pjhex "clone non-utf8 key hex"
    (clone (obj [ ("\xffkey", num "1"); ("\xffkey", num "2") ]));
  pjhex "clone utf8 e-acute+emoji hex"
    (clone (str "\xc3\xa9\xf0\x9f\x98\x80"))

(* ---------- agent editor ---------- *)

let () =
  let initial =
    {
      agents =
        [
          ("a", obj [ ("id", str "a"); ("v", num "1"); ("v", num "2") ]);
          ("b", obj [ ("id", str "b") ]);
          ("a", obj [ ("id", str "a2"); ("v", num "3") ]);
        ];
      default = Some "b";
    }
  in
  let editor, get = agent_editor initial in
  pjl "agent list dup keys" (editor.agent_list ());
  pjo "agent get a (first dup)" (editor.agent_get "a");
  pjo "agent get missing" (editor.agent_get "z");
  let seen = ref Json.Null in
  let calls = ref 0 in
  editor.agent_update "a" (fun current ->
      incr calls;
      seen := current;
      obj [ ("id", str "WRONG"); ("x", num "1"); ("id", str "also-wrong") ]);
  pj "agent update existing: callback sees clone (dup v deduped)" !seen;
  pi "agent update dup keys: callback calls" !calls;
  pagent_state "agent update dup keys: all replaced, id forced front" (get ());
  editor.agent_update "c" (fun current ->
      seen := current;
      obj [ ("name", str "see"); ("id", str "WRONG") ]);
  pj "agent update absent: callback sees {id}" !seen;
  pagent_state "agent update absent: appended, id forced front" (get ());
  editor.agent_update "d" (fun _ -> str "not-object");
  editor.agent_update "e" (fun _ -> arr [ num "1" ]);
  editor.agent_update "b" (fun _ -> Json.Null);
  pagent_state "agent update returns non-object stored as-is" (get ());
  pjo "agent get non-object b" (editor.agent_get "b");
  editor.agent_default (Some "no-such-agent");
  pagent_state "agent default set unvalidated" (get ());
  editor.agent_default None;
  pagent_state "agent default cleared" (get ());
  editor.agent_remove "a";
  pagent_state "agent remove deletes all dup keys" (get ());
  editor.agent_remove "missing";
  pagent_state "agent remove missing no-op" (get ());
  attempt "agent update callback throws" (fun () ->
      editor.agent_update "new" (fun _ -> failwith "agent-boom");
      "returned");
  pagent_state "agent state after throwing update (no append)" (get ());
  pjl "agent list final" (editor.agent_list ())

(* ---------- selectable / selected_default / list_sorted ---------- *)

let agent id fields = (id, obj (("id", str id) :: fields))

let () =
  let sel label value = pb ("selectable " ^ label) (selectable value) in
  sel "empty object" (obj []);
  sel "mode primary" (obj [ ("mode", str "primary") ]);
  sel "mode subagent" (obj [ ("mode", str "subagent") ]);
  sel "mode Subagent case" (obj [ ("mode", str "Subagent") ]);
  sel "mode non-string" (obj [ ("mode", num "1") ]);
  sel "mode dup first subagent"
    (obj [ ("mode", str "subagent"); ("mode", str "primary") ]);
  sel "mode dup first primary"
    (obj [ ("mode", str "primary"); ("mode", str "subagent") ]);
  sel "hidden true" (obj [ ("hidden", Json.Bool true) ]);
  sel "hidden false" (obj [ ("hidden", Json.Bool false) ]);
  sel "hidden string true" (obj [ ("hidden", str "true") ]);
  sel "hidden number 1" (obj [ ("hidden", num "1") ]);
  sel "hidden null" (obj [ ("hidden", Json.Null) ]);
  sel "hidden dup first true"
    (obj [ ("hidden", Json.Bool true); ("hidden", Json.Bool false) ]);
  sel "non-object string" (str "x");
  sel "non-object null" Json.Null;
  let state agents default = { agents; default } in
  let build = agent "build" [] in
  let plan = agent "plan" [] in
  let sub = agent "sub" [ ("mode", str "subagent") ] in
  let hid = agent "hid" [ ("hidden", Json.Bool true) ] in
  pjo "selected default selectable beats build"
    (agent_selected_default (state [ build; plan ] (Some "plan")));
  pjo "selected default subagent -> build"
    (agent_selected_default (state [ sub; build ] (Some "sub")));
  pjo "selected default hidden -> build"
    (agent_selected_default (state [ hid; build ] (Some "hid")));
  pjo "selected default missing -> build"
    (agent_selected_default (state [ plan; build ] (Some "ghost")));
  pjo "selected default None -> build not first"
    (agent_selected_default (state [ plan; build ] None));
  pjo "selected build subagent -> first selectable"
    (agent_selected_default
       (state [ agent "build" [ ("mode", str "subagent") ]; sub; plan ] None));
  pjo "selected build hidden -> first selectable"
    (agent_selected_default
       (state [ agent "build" [ ("hidden", Json.Bool true) ]; hid; plan ] None));
  pjo "selected none selectable"
    (agent_selected_default (state [ sub; hid ] (Some "sub")));
  pjo "selected empty" (agent_selected_default (state [] (Some "build")));
  pjo "selected default dup id first subagent blocks second"
    (agent_selected_default
       (state
          [
            agent "x" [ ("mode", str "subagent") ];
            agent "x" [];
            build;
          ]
          (Some "x")));
  pjo "selected default is build but hidden, fallback first"
    (agent_selected_default
       (state [ plan; agent "build" [ ("hidden", Json.Bool true) ] ]
          (Some "build")));
  pjl "list_sorted selected front, rest original order"
    (agent_list_sorted (state [ plan; build; sub ] None));
  pjl "list_sorted default front"
    (agent_list_sorted (state [ build; plan; sub ] (Some "plan")));
  pjl "list_sorted none selectable original"
    (agent_list_sorted (state [ sub; hid ] None));
  pjl "list_sorted empty" (agent_list_sorted (state [] None));
  (* selected value without id: selected_id=None, filter drops
     every agent whose id field is also None *)
  pjl "list_sorted selected has no id field"
    (agent_list_sorted
       (state
          [
            ("build", obj [ ("mode", str "primary") ]);
            ("noid", obj [ ("mode", str "primary") ]);
            plan;
            ("raw", str "not-object");
          ]
          None));
  pjl "list_sorted duplicate selected id copies filtered"
    (agent_list_sorted
       (state [ agent "build" [ ("v", num "1") ]; plan; agent "build" [ ("v", num "2") ] ]
          None));
  pjl "list_sorted selected value id != key"
    (agent_list_sorted
       (state
          [
            ("build", obj [ ("id", str "zzz") ]);
            agent "zzz" [];
            agent "build" [];
          ]
          None));
  pjl "list_sorted selected non-object value"
    (agent_list_sorted
       (state [ ("build", str "raw"); plan; ("x", Json.Null) ] None))

(* ---------- command editor ---------- *)

let () =
  let editor, get =
    command_editor
      [
        ("old", obj [ ("name", str "old"); ("description", str "d0") ]);
        ("dup", obj [ ("name", str "dup"); ("v", num "1") ]);
        ("dup", obj [ ("name", str "dup"); ("v", num "2") ]);
      ]
  in
  editor.command_add (obj [ ("description", str "no name") ]);
  editor.command_add (obj [ ("name", num "1") ]);
  editor.command_add (obj [ ("name", Json.Null) ]);
  editor.command_add (str "raw");
  editor.command_add (arr [ obj [ ("name", str "in-array") ] ]);
  ppairs "command add name missing/non-string/non-object no-op" (get ());
  editor.command_add
    (obj
       [
         ("name", str "new");
         ("description", str "desc");
         ("extra", num "1");
         ("template", str "dropped");
       ]);
  ppairs "command add keeps only name+description, appended" (get ());
  editor.command_add (obj [ ("name", str "nodesc"); ("extra", num "1") ]);
  editor.command_add
    (obj [ ("name", str "objdesc"); ("description", obj [ ("x", num "1") ]) ]);
  editor.command_add (obj [ ("name", str "nulldesc"); ("description", Json.Null) ]);
  editor.command_add (obj [ ("name", str "arrdesc"); ("description", arr [ num "1" ]) ]);
  editor.command_add (obj [ ("name", str "booldesc"); ("description", Json.Bool false) ]);
  ppairs "command description any type kept, missing omitted" (get ());
  editor.command_add
    (obj
       [
         ("name", str "dupdesc");
         ("description", str "first");
         ("description", str "second");
       ]);
  editor.command_add
    (obj [ ("name", str "first-name"); ("name", str "second-name") ]);
  editor.command_add (obj [ ("name", num "1"); ("name", str "blocked") ]);
  ppairs "command dup name/description fields first wins" (get ());
  editor.command_add (obj [ ("name", str "old"); ("description", str "replaced") ]);
  ppairs "command replace keeps position" (get ());
  editor.command_add (obj [ ("name", str "dup") ]);
  ppairs "command replace dup keys all replaced" (get ());
  ps "command_not_found" (command_not_found "xyz");
  ps "command_not_found empty" (command_not_found "")

(* ---------- skill editor ---------- *)

let () =
  let editor, get =
    skill_editor
      [
        ("s1", obj [ ("id", str "s1"); ("content", str "c1") ]);
        ("dup", obj [ ("id", str "dup"); ("content", str "a"); ("content", str "b") ]);
        ("dup", obj [ ("id", str "dup"); ("content", str "c") ]);
      ]
  in
  pjl "skill list" (editor.skill_list ());
  pjo "skill get dup first" (editor.skill_get "dup");
  pjo "skill get missing" (editor.skill_get "z");
  editor.skill_add (obj [ ("content", str "no id") ]);
  editor.skill_add (obj [ ("id", num "1"); ("content", str "x") ]);
  editor.skill_add (str "raw");
  ppairs "skill add id missing/non-string/non-object no-op" (get ());
  editor.skill_add (obj [ ("id", str "nocontent"); ("extra", num "1") ]);
  ppairs "skill add content missing -> \"\" prepended" (get ());
  editor.skill_add
    (obj [ ("id", str "numcontent"); ("content", num "5"); ("x", num "1") ]);
  editor.skill_add (obj [ ("id", str "nullcontent"); ("content", Json.Null) ]);
  editor.skill_add
    (obj [ ("id", str "objcontent"); ("content", obj [ ("x", num "1") ]) ]);
  ppairs "skill add content non-string -> \"\" front, old removed" (get ());
  editor.skill_add
    (obj [ ("extra", num "1"); ("id", str "kept"); ("content", str "body") ]);
  ppairs "skill add content string kept in place, extras kept" (get ());
  editor.skill_add (obj [ ("id", str "s1"); ("content", str "replaced") ]);
  ppairs "skill add replace keeps position" (get ());
  editor.skill_add (obj [ ("id", str "dup") ]);
  ppairs "skill add replace dup keys all, content normalized" (get ());
  let calls = ref 0 in
  editor.skill_update "absent" (fun current ->
      incr calls;
      current);
  pi "skill update absent callback calls" !calls;
  ppairs "skill update absent no create" (get ());
  let seen = ref Json.Null in
  editor.skill_update "kept" (fun current ->
      incr calls;
      seen := current;
      obj [ ("id", str "WRONG"); ("content", str "new") ]);
  pj "skill update callback sees clone" !seen;
  ppairs "skill update force id front" (get ());
  editor.skill_update "dup" (fun _ ->
      incr calls;
      str "raw-skill");
  pi "skill update dup keys callback total calls" !calls;
  ppairs "skill update dup all replaced, non-object stored" (get ());
  attempt "skill update callback throws" (fun () ->
      editor.skill_update "s1" (fun _ -> failwith "skill-boom");
      "returned");
  ppairs "skill state after throwing update" (get ());
  editor.skill_remove "dup";
  ppairs "skill remove all dup" (get ());
  editor.skill_remove "missing";
  ppairs "skill remove missing no-op" (get ())

(* ---------- provider editor ---------- *)

let () =
  let editor, get = provider_editor [] in
  pjo "provider get absent" (Option.map record_json (editor.provider_get "p1"));
  pjl "provider list absent" (List.map record_json (editor.provider_list ()));
  editor.provider_models_remove "p1" "m1";
  pprov_state "provider get/list/models_remove do not create" (get ());
  let seen = ref Json.Null in
  editor.provider_update "p1" (fun current ->
      seen := current;
      obj [ ("name", str "P1"); ("id", str "WRONG") ]);
  pj "provider update absent callback sees {id}" !seen;
  pprov_state "provider update absent creates+appends, id forced front" (get ());
  editor.provider_models_set "p2"
    [
      obj [ ("id", str "m1"); ("v", num "1"); ("v", num "2") ];
      obj [ ("name", str "no id") ];
      obj [ ("id", num "3") ];
      str "raw";
      obj [ ("id", str "m1"); ("v", num "9") ];
      obj [ ("id", str "m2") ];
    ];
  pprov_state
    "provider models_set absent creates; index filters no-id, clones, dup ids kept"
    (get ());
  editor.provider_models_update "p3" "m1" (fun current ->
      seen := current;
      current);
  pj "provider models_update absent model default {id,providerID}" !seen;
  pprov_state "provider models_update absent provider creates, id forced front"
    (get ());
  editor.provider_models_update "p3" "m2" (fun _ ->
      obj [ ("providerID", str "changed"); ("id", str "WRONG"); ("x", num "1") ]);
  pprov_state "provider models_update providerID changed kept (not forced)" (get ());
  editor.provider_models_set "p3"
    [ obj [ ("id", str "bare"); ("x", num "1") ];
      obj [ ("id", str "withpid"); ("providerID", str "orig") ] ];
  editor.provider_models_update "p3" "bare" (fun current -> current);
  editor.provider_models_update "p3" "withpid" (fun _ -> obj [ ("id", str "withpid") ]);
  pprov_state
    "provider models_update no providerID not added; deleted providerID stays gone"
    (get ());
  editor.provider_models_update "p3" "bare" (fun _ -> str "raw-model");
  pprov_state "provider models_update non-object stored" (get ());
  editor.provider_models_remove "p3" "withpid";
  editor.provider_models_remove "p3" "missing-model";
  editor.provider_models_remove "ghost" "m1";
  pprov_state "provider models_remove; ghost provider not created" (get ());
  (* provider_add *)
  editor.provider_add
    { provider = obj [ ("name", str "no id") ]; models = []; source_connection = None };
  editor.provider_add
    { provider = obj [ ("id", num "1") ]; models = []; source_connection = None };
  editor.provider_add
    { provider = str "raw"; models = []; source_connection = None };
  editor.provider_add
    { provider = Json.Null; models = []; source_connection = None };
  pprov_state "provider_add id missing/non-string/non-object no-op" (get ());
  editor.provider_add
    {
      provider = obj [ ("id", str "p4"); ("v", num "1"); ("v", num "2") ];
      models = [ ("m1", obj [ ("id", str "m1"); ("v", num "1"); ("v", num "2") ]) ];
      source_connection = Some (obj [ ("kind", str "oauth") ]);
    };
  pprov_state "provider_add clones provider only (models dup fields kept)" (get ());
  editor.provider_add
    {
      provider = obj [ ("id", str "p1"); ("name", str "replaced") ];
      models = [];
      source_connection = None;
    };
  pprov_state "provider_add replace keeps position" (get ());
  editor.provider_remove "p2";
  editor.provider_remove "missing";
  pprov_state "provider remove" (get ());
  (* throwing update after entry creation *)
  attempt "provider update absent callback throws" (fun () ->
      editor.provider_update "boom" (fun _ -> failwith "provider-boom");
      "returned");
  pprov_state "provider entry created before throw stays in editor" (get ());
  preco "provider get boom after throw" (editor.provider_get "boom");
  attempt "provider models_update absent provider callback throws" (fun () ->
      editor.provider_models_update "boom2" "m1" (fun _ -> failwith "models-boom");
      "returned");
  pprov_state "provider entry from models_update throw stays, models empty" (get ());
  attempt "provider update existing callback throws" (fun () ->
      editor.provider_update "p1" (fun _ -> failwith "provider-boom2");
      "returned");
  preco "provider p1 unchanged after throw" (editor.provider_get "p1");
  attempt "provider models_update existing model throws" (fun () ->
      editor.provider_models_update "p4" "m1" (fun _ -> failwith "models-boom2");
      "returned");
  preco "provider p4 unchanged after models throw" (editor.provider_get "p4")

let () =
  (* duplicate provider keys *)
  let record id v models =
    {
      provider = obj [ ("id", str id); ("v", num v) ];
      models;
      source_connection = None;
    }
  in
  let editor, get =
    provider_editor
      [
        ("p", record "p" "1" [ ("m1", obj [ ("id", str "m1") ]) ]);
        ("q", record "q" "0" []);
        ("p", record "p" "2" [ ("m2", obj [ ("id", str "m2") ]) ]);
      ]
  in
  preco "provider get dup first" (editor.provider_get "p");
  editor.provider_update "p" (fun current ->
      set_field "touched" (Json.Bool true) current);
  pprov_state "provider update dup keys: both get first-record-derived value" (get ());
  editor.provider_models_set "p" [ obj [ ("id", str "only") ] ];
  pprov_state "provider models_set dup keys both replaced" (get ());
  editor.provider_models_remove "p" "only";
  pprov_state "provider models_remove dup keys both replaced" (get ());
  editor.provider_add (record "p" "9" []);
  pprov_state "provider_add dup keys both replaced" (get ());
  editor.provider_remove "p";
  pprov_state "provider remove dup keys all" (get ());
  (* duplicate model keys inside one provider *)
  let editor2, get2 =
    provider_editor
      [
        ( "p",
          record "p" "1"
            [
              ("m", obj [ ("id", str "m"); ("v", num "1") ]);
              ("n", obj [ ("id", str "n") ]);
              ("m", obj [ ("id", str "m"); ("v", num "2") ]);
            ] );
      ]
  in
  let calls = ref 0 in
  editor2.provider_models_update "p" "m" (fun current ->
      incr calls;
      set_field "touched" (Json.Bool true) current);
  pi "provider models_update dup model callback calls" !calls;
  pprov_state "provider models_update dup models both replaced from first" (get2 ());
  editor2.provider_models_remove "p" "m";
  pprov_state "provider models_remove dup models all" (get2 ())

(* ---------- model editor ---------- *)

let () =
  let provider_record id =
    {
      provider = obj [ ("id", str id) ];
      models = [];
      source_connection = None;
    }
  in
  let initial : model_state =
    {
      models =
        [
          ( "p1",
            [
              ("m1", obj [ ("id", str "m1"); ("v", num "1"); ("v", num "2") ]);
              ("m2", obj [ ("id", str "m2") ]);
              ("m1", obj [ ("id", str "m1"); ("v", num "3") ]);
            ] );
          ("p2", [ ("m3", obj [ ("id", str "m3") ]) ]);
          ("p1", [ ("mx", obj [ ("id", str "mx") ]) ]);
        ];
      default_model = Some ("p1", "m1");
      providers = [ ("p1", provider_record "p1"); ("p9", provider_record "p9") ];
    }
  in
  let editor, get = model_editor initial in
  pjl "model list Some p1 (first dup provider, clones dedupe)"
    (editor.model_list (Some "p1"));
  pjl "model list Some unknown" (editor.model_list (Some "ghost"));
  pjl "model list None (dup provider key repeats its models)"
    (editor.model_list None);
  pjo "model get clone dup model first" (editor.model_get "p1" "m1");
  pjo "model get unknown provider" (editor.model_get "ghost" "m1");
  pjo "model get unknown model" (editor.model_get "p1" "ghost");
  pdefault_model "model default get" (editor.model_default_get ());
  let calls = ref 0 in
  editor.model_update "ghost" "m1" (fun current ->
      incr calls;
      current);
  pi "model update provider absent callback calls" !calls;
  pmodel_state "model update provider absent no create" (get ());
  let seen = ref Json.Null in
  editor.model_update "p2" "new" (fun current ->
      seen := current;
      current);
  pj "model update absent model default {id,providerID}" !seen;
  pmodel_state "model update appends, providerID forced before id" (get ());
  editor.model_update "p2" "m3" (fun _ ->
      obj [ ("id", str "WRONG"); ("providerID", str "WRONG"); ("x", num "1") ]);
  pmodel_state "model update forces id+providerID, providerID front" (get ());
  editor.model_update "p2" "new" (fun _ -> str "raw-model");
  pmodel_state "model update non-object stored (both set_field no-op)" (get ());
  editor.model_update "p1" "m1" (fun current ->
      incr calls;
      set_field "touched" (Json.Bool true) current);
  pmodel_state
    "model update dup model+dup provider: all provider entries get same models"
    (get ());
  editor.model_remove "p1" "m1";
  pmodel_state "model remove dup models all, dup providers synced" (get ());
  editor.model_remove "ghost" "m1";
  editor.model_remove "p2" "missing";
  pmodel_state "model remove absent no-op" (get ());
  editor.model_default_set "ghost" "whatever";
  pdefault_model "model default set unvalidated" (editor.model_default_get ());
  pjl "model provider_list from state.providers"
    (List.map record_json (editor.model_provider_list ()));
  preco "model provider_get p9 (not in models)" (editor.model_provider_get "p9");
  preco "model provider_get p2 (in models, not providers)"
    (editor.model_provider_get "p2");
  attempt "model update callback throws" (fun () ->
      editor.model_update "p2" "m3" (fun _ -> failwith "model-boom");
      "returned");
  pmodel_state "model state after throwing update" (get ())

(* ---------- generic replayable registry ---------- *)

let () =
  let initial_calls = ref 0 in
  let log = ref [] in
  let reg =
    registry (fun () ->
        incr initial_calls;
        ref [])
  in
  pi "registry initial calls after create" !initial_calls;
  let dispose_a =
    register reg (fun editor ->
        log := !log @ [ "a" ];
        editor := !editor @ [ "a" ])
  in
  let dispose_b =
    register reg (fun editor ->
        log := !log @ [ "b" ];
        editor := !editor @ [ "b" ])
  in
  pi "registry initial calls after register x2" !initial_calls;
  pss "registry callback log after register (not immediate)" !log;
  pss "registry rebuild 1" !(rebuild reg);
  pss "registry callback log after rebuild 1" !log;
  pss "registry rebuild 2 (replay again)" !(rebuild reg);
  pss "registry callback log after rebuild 2" !log;
  pi "registry initial calls after 2 rebuilds" !initial_calls;
  pss "registry reload = rebuild" !(reload reg);
  pss "registry callback log after reload" !log;
  dispose_a ();
  pss "registry rebuild after dispose a" !(rebuild reg);
  dispose_a ();
  pss "registry rebuild after dispose a again (idempotent)" !(rebuild reg);
  let dispose_c =
    register reg (fun editor ->
        log := !log @ [ "c" ];
        editor := !editor @ [ "c" ])
  in
  pss "registry rebuild after late register c (order b,c)" !(rebuild reg);
  dispose_b ();
  dispose_c ();
  pss "registry rebuild after dispose all" !(rebuild reg);
  pss "registry callback log final" !log;
  (* throwing callback *)
  let log2 = ref [] in
  let reg2 = registry (fun () -> ref []) in
  let _dispose_first =
    register reg2 (fun editor ->
        log2 := !log2 @ [ "first" ];
        editor := !editor @ [ "first" ])
  in
  let dispose_boom =
    register reg2 (fun _ ->
        log2 := !log2 @ [ "boom" ];
        failwith "registry-boom")
  in
  let _dispose_never =
    register reg2 (fun editor ->
        log2 := !log2 @ [ "never" ];
        editor := !editor @ [ "never" ])
  in
  attempt "registry rebuild callback throws" (fun () ->
      ignore (rebuild reg2);
      "returned");
  pss "registry log after throw (later callback not run)" !log2;
  attempt "registry rebuild throws again (still registered)" (fun () ->
      ignore (rebuild reg2);
      "returned");
  pss "registry log after second throw" !log2;
  dispose_boom ();
  pss "registry rebuild after disposing thrower" !(rebuild reg2);
  pss "registry log final2" !log2

(* ---------- reverse_handler ---------- *)

let make_client log =
  let note entry = log := !log @ [ entry ] in
  {
    session =
      (fun name params ->
        note ("session:" ^ name ^ ":" ^ Json.to_string params);
        Ok (obj [ ("via", str ("session." ^ name)); ("params", params) ]));
    credential_activate =
      (fun params ->
        note ("credential.activate:" ^ Json.to_string params);
        Ok (obj [ ("via", str "credential.activate") ]));
    agent_list =
      (fun params ->
        note ("agent.list:" ^ Json.to_string params);
        Ok (arr [ str "agent-list" ]));
    agent_get =
      (fun id ->
        note ("agent.get:" ^ id);
        Ok (obj [ ("id", str id) ]));
    provider_list =
      (fun () ->
        note "provider.list";
        Ok (arr [ str "provider-list" ]));
    provider_get =
      (fun id ->
        note ("provider.get:" ^ id);
        Ok (obj [ ("id", str id) ]));
    model_list =
      (fun params ->
        note ("model.list:" ^ Json.to_string params);
        Ok (arr [ str "model-list" ]));
    model_default =
      (fun () ->
        note "model.default";
        Ok (obj [ ("providerID", str "p"); ("modelID", str "m") ]));
    command_list =
      (fun () ->
        note "command.list";
        Ok (arr [ str "command-list" ]));
    reload =
      (fun domain ->
        note ("reload:" ^ domain);
        Ok (obj [ ("reloaded", str domain) ]));
  }

let () =
  pss "session_methods" session_methods;
  pss "session_form_methods" session_form_methods;
  pss "session_instruction_methods" session_instruction_methods;
  pss "credential_methods" credential_methods;
  pres "not_found agent" (not_found "Agent" "x1");
  pres "not_found provider empty id" (not_found "Provider" "");
  let log = ref [] in
  let client = make_client log in
  let call label method_name params =
    log := [];
    pres label (reverse_handler client method_name params);
    pss (label ^ " client-log") !log
  in
  List.iter
    (fun name ->
      call ("reverse session." ^ name) ("session." ^ name)
        (obj [ ("x", num "1") ]))
    session_methods;
  (* session.command renaming *)
  call "reverse session.command name rename"
    "session.command"
    (obj [ ("name", str "foo"); ("other", num "1") ]);
  call "reverse session.command existing command replaced"
    "session.command"
    (obj [ ("command", str "old"); ("name", str "foo"); ("command", str "older") ]);
  call "reverse session.command name missing params unchanged"
    "session.command"
    (obj [ ("command", str "kept"); ("other", num "1") ]);
  call "reverse session.command name number renamed as-is"
    "session.command" (obj [ ("name", num "7") ]);
  call "reverse session.command name null renamed"
    "session.command" (obj [ ("name", Json.Null) ]);
  call "reverse session.command name object renamed"
    "session.command" (obj [ ("name", obj [ ("n", num "1") ]) ]);
  call "reverse session.command params array unchanged"
    "session.command" (arr [ obj [ ("name", str "foo") ] ]);
  call "reverse session.command params string unchanged"
    "session.command" (str "name=foo");
  call "reverse session.command params null unchanged" "session.command"
    Json.Null;
  call "reverse session unknown" "session.bogus" (obj []);
  call "reverse session case-sensitive" "session.List" (obj []);
  call "reverse session empty name" "session." (obj []);
  List.iter
    (fun name ->
      call ("reverse session.form." ^ name) ("session.form." ^ name)
        (obj [ ("x", num "1") ]))
    session_form_methods;
  call "reverse session.form unknown" "session.form.bogus" (obj []);
  call "reverse session.form no name" "session.form" (obj []);
  call "reverse session.form extra segment" "session.form.list.extra" (obj []);
  List.iter
    (fun name ->
      call
        ("reverse session.instructions.entry." ^ name)
        ("session.instructions.entry." ^ name)
        (obj [ ("x", num "1") ]))
    session_instruction_methods;
  call "reverse session.instructions.entry unknown"
    "session.instructions.entry.bogus" (obj []);
  call "reverse session.instructions.list (no entry)"
    "session.instructions.list" (obj []);
  call "reverse session.instructions.entry no name"
    "session.instructions.entry" (obj []);
  call "reverse session.instructions.entry extra"
    "session.instructions.entry.list.extra" (obj []);
  call "reverse credential.activate" "credential.activate"
    (obj [ ("id", str "c1") ]);
  call "reverse credential unknown" "credential.bogus" (obj []);
  call "reverse credential.activate extra" "credential.activate.extra" (obj []);
  call "reverse agent.list" "agent.list" (obj [ ("x", num "1") ]);
  call "reverse agent.get" "agent.get" (obj [ ("agentID", str "a1") ]);
  call "reverse agent.get missing agentID" "agent.get" (obj []);
  call "reverse agent.get agentID number" "agent.get"
    (obj [ ("agentID", num "1") ]);
  call "reverse agent.get params non-object" "agent.get" (str "a1");
  call "reverse agent.get dup agentID first bad" "agent.get"
    (obj [ ("agentID", num "1"); ("agentID", str "a2") ]);
  call "reverse agent unknown" "agent.bogus" (obj []);
  call "reverse provider.list params ignored" "provider.list"
    (obj [ ("x", num "1") ]);
  call "reverse provider.get" "provider.get" (obj [ ("providerID", str "p1") ]);
  call "reverse provider.get missing providerID" "provider.get" (obj []);
  call "reverse provider.get providerID bool" "provider.get"
    (obj [ ("providerID", Json.Bool true) ]);
  call "reverse provider.get params null" "provider.get" Json.Null;
  call "reverse model.list" "model.list" (obj [ ("providerID", str "p1") ]);
  call "reverse model.default params ignored" "model.default"
    (obj [ ("x", num "1") ]);
  call "reverse model unknown" "model.bogus" (obj []);
  call "reverse command.list params ignored" "command.list"
    (obj [ ("x", num "1") ]);
  call "reverse command unknown" "command.bogus" (obj []);
  List.iter
    (fun domain ->
      call ("reverse " ^ domain ^ ".reload") (domain ^ ".reload") (obj []))
    [ "agent"; "command"; "provider"; "model"; "skill"; "session"; "bogus" ];
  call "reverse reload alone" "reload" (obj []);
  call "reverse agent.reload extra" "agent.reload.extra" (obj []);
  call "reverse empty method" "" (obj []);
  call "reverse dot only" "." (obj []);
  call "reverse agent dot" "agent." (obj []);
  call "reverse dot list" ".list" (obj []);
  call "reverse agent.list trailing dot" "agent.list." (obj []);
  call "reverse three segments" "a.b.c" (obj []);
  call "reverse double dot" ".." (obj []);
  call "reverse session double dot list" "session..list" (obj []);
  (* client Error passthrough + throwing client *)
  let error_client =
    {
      client with
      session = (fun _ _ -> Error "client-session-error");
      agent_list = (fun _ -> Error "client-agent-error");
    }
  in
  pres "reverse client Error passthrough session"
    (reverse_handler error_client "session.list" (obj []));
  pres "reverse client Error passthrough agent.list"
    (reverse_handler error_client "agent.list" (obj []));
  let throwing_client =
    {
      client with
      session = (fun _ _ -> failwith "client-session-boom");
      reload = (fun _ -> failwith "client-reload-boom");
      agent_get = (fun _ -> failwith "client-agent-boom");
    }
  in
  attempt "reverse client session throws propagates" (fun () ->
      show_result (reverse_handler throwing_client "session.list" (obj [])));
  attempt "reverse client reload throws propagates" (fun () ->
      show_result (reverse_handler throwing_client "agent.reload" (obj [])));
  attempt "reverse client agent_get throws propagates" (fun () ->
      show_result
        (reverse_handler throwing_client "agent.get"
           (obj [ ("agentID", str "a1") ])))

(* ---------- seed parsing ---------- *)

let () =
  pagent_state "agent_state agents array filter/dup/original"
    (agent_state_of_json
       (obj
          [
            ( "agents",
              arr
                [
                  obj [ ("id", str "a"); ("v", num "1"); ("v", num "2") ];
                  obj [ ("name", str "no id") ];
                  obj [ ("id", num "3") ];
                  str "raw";
                  obj [ ("id", str "a"); ("v", num "9") ];
                ] );
            ("default", str "a");
          ]));
  pagent_state "agent_state agents object fields as-is (key mismatch kept)"
    (agent_state_of_json
       (obj
          [
            ( "agents",
              obj
                [
                  ("key1", obj [ ("id", str "other") ]);
                  ("key2", str "raw");
                  ("key1", Json.Null);
                ] );
            ("default", str "key1");
          ]));
  pagent_state "agent_state agents string -> empty, default kept"
    (agent_state_of_json
       (obj [ ("agents", str "x"); ("default", str "a") ]));
  pagent_state "agent_state agents missing"
    (agent_state_of_json (obj [ ("default", str "a") ]));
  pagent_state "agent_state default non-string"
    (agent_state_of_json
       (obj [ ("agents", arr []); ("default", num "1") ]));
  pagent_state "agent_state default null"
    (agent_state_of_json (obj [ ("default", Json.Null) ]));
  pagent_state "agent_state default dup first bad"
    (agent_state_of_json
       (obj [ ("default", num "1"); ("default", str "a") ]));
  pagent_state "agent_state top array" (agent_state_of_json (arr []));
  pagent_state "agent_state top string" (agent_state_of_json (str "x"));
  pagent_state "agent_state top null" (agent_state_of_json Json.Null);
  ppairs "command_state array filter/dup/extras kept"
    (command_state_of_json
       (arr
          [
            obj [ ("name", str "c1"); ("extra", num "1") ];
            obj [ ("description", str "no name") ];
            obj [ ("name", num "2") ];
            str "raw";
            obj [ ("name", str "c1"); ("description", str "second") ];
          ]));
  ppairs "command_state object fields as-is"
    (command_state_of_json
       (obj [ ("key", obj [ ("name", str "other") ]); ("raw", str "x") ]));
  ppairs "command_state string -> empty" (command_state_of_json (str "x"));
  ppairs "command_state null -> empty" (command_state_of_json Json.Null);
  ppairs "command_state number -> empty" (command_state_of_json (num "1"));
  ppairs "skill_state array filter/dup/content not normalized"
    (skill_state_of_json
       (arr
          [
            obj [ ("id", str "s1") ];
            obj [ ("content", str "no id") ];
            obj [ ("id", Json.Bool true) ];
            obj [ ("id", str "s1"); ("content", num "5") ];
          ]));
  ppairs "skill_state object fields as-is"
    (skill_state_of_json
       (obj [ ("key", obj [ ("id", str "other") ]); ("raw", Json.Null) ]));
  ppairs "skill_state bool -> empty" (skill_state_of_json (Json.Bool true));
  ppairs "skill_state array empty" (skill_state_of_json (arr []))

let () =
  preco "provider_record provider missing"
    (provider_record_of_json (obj [ ("models", arr []) ]));
  preco "provider_record top non-object" (provider_record_of_json (str "x"));
  preco "provider_record provider null still Some"
    (provider_record_of_json (obj [ ("provider", Json.Null) ]));
  preco "provider_record provider string still Some"
    (provider_record_of_json (obj [ ("provider", str "p") ]));
  preco "provider_record models array index filter/clone/dup"
    (provider_record_of_json
       (obj
          [
            ("provider", obj [ ("id", str "p") ]);
            ( "models",
              arr
                [
                  obj [ ("id", str "m1"); ("v", num "1"); ("v", num "2") ];
                  obj [ ("name", str "no id") ];
                  obj [ ("id", str "m1"); ("v", num "9") ];
                ] );
          ]));
  preco "provider_record models object fields as-is"
    (provider_record_of_json
       (obj
          [
            ("provider", obj [ ("id", str "p") ]);
            ( "models",
              obj
                [
                  ("key", obj [ ("id", str "other"); ("v", num "1"); ("v", num "2") ]);
                  ("raw", str "x");
                ] );
          ]));
  preco "provider_record models string -> []"
    (provider_record_of_json
       (obj [ ("provider", obj [ ("id", str "p") ]); ("models", str "x") ]));
  preco "provider_record sourceConnection missing"
    (provider_record_of_json (obj [ ("provider", obj [ ("id", str "p") ]) ]));
  preco "provider_record sourceConnection null"
    (provider_record_of_json
       (obj
          [
            ("provider", obj [ ("id", str "p") ]);
            ("sourceConnection", Json.Null);
          ]));
  List.iter
    (fun (label, value) ->
      preco ("provider_record sourceConnection " ^ label)
        (provider_record_of_json
           (obj
              [
                ("provider", obj [ ("id", str "p") ]);
                ("sourceConnection", value);
              ])))
    [
      ("false", Json.Bool false);
      ("zero", num "0");
      ("empty string", str "");
      ("object", obj [ ("kind", str "oauth") ]);
      ("array", arr []);
    ];
  preco "provider_record sourceConnection dup first null"
    (provider_record_of_json
       (obj
          [
            ("provider", obj [ ("id", str "p") ]);
            ("sourceConnection", Json.Null);
            ("sourceConnection", obj [ ("kind", str "oauth") ]);
          ]));
  pprov_state "provider_state array by provider.id filter/dup"
    (provider_state_of_json
       (arr
          [
            obj [ ("provider", obj [ ("id", str "p1") ]); ("models", arr []) ];
            obj [ ("models", arr []) ];
            obj [ ("provider", obj [ ("name", str "no id") ]) ];
            obj [ ("provider", obj [ ("id", num "2") ]) ];
            obj [ ("provider", Json.Null) ];
            str "raw";
            obj
              [
                ("provider", obj [ ("id", str "p1"); ("v", num "2") ]);
                ("sourceConnection", str "conn");
              ];
          ]));
  pprov_state "provider_state object by key (id mismatch/null kept, invalid filtered)"
    (provider_state_of_json
       (obj
          [
            ("key1", obj [ ("provider", obj [ ("id", str "other") ]) ]);
            ("key2", obj [ ("provider", Json.Null) ]);
            ("key3", obj [ ("models", arr []) ]);
            ("key4", str "raw");
            ("key1", obj [ ("provider", obj [ ("id", str "dup") ]) ]);
          ]));
  pprov_state "provider_state string -> empty" (provider_state_of_json (str "x"));
  pprov_state "provider_state null -> empty" (provider_state_of_json Json.Null)

let () =
  let providers_arg : provider_state =
    [
      ( "argp",
        {
          provider = obj [ ("id", str "argp") ];
          models = [];
          source_connection = None;
        } );
    ]
  in
  pmodel_state "model_state models object array/object/other per provider"
    (model_state_of_json providers_arg
       (obj
          [
            ( "models",
              obj
                [
                  ( "p1",
                    arr
                      [
                        obj [ ("id", str "m1"); ("v", num "1"); ("v", num "2") ];
                        obj [ ("name", str "no id") ];
                        obj [ ("id", str "m1"); ("v", num "9") ];
                      ] );
                  ("p2", obj [ ("key", obj [ ("id", str "other") ]) ]);
                  ("p3", str "raw");
                  ("p4", Json.Null);
                ] );
            ( "defaultModel",
              obj [ ("providerID", str "p1"); ("modelID", str "m1") ] );
            ("providers", obj [ ("ignored", obj [ ("provider", Json.Null) ]) ]);
          ]));
  pmodel_state "model_state models array -> empty"
    (model_state_of_json providers_arg
       (obj [ ("models", arr [ obj [ ("id", str "m1") ] ]) ]));
  pmodel_state "model_state models missing"
    (model_state_of_json providers_arg (obj []));
  pmodel_state "model_state top non-object"
    (model_state_of_json providers_arg (str "x"));
  let dm label value =
    pdefault_model ("model_state defaultModel " ^ label)
      (model_state_of_json [] (obj [ ("defaultModel", value) ])).default_model
  in
  dm "both" (obj [ ("providerID", str "p"); ("modelID", str "m") ]);
  dm "missing modelID" (obj [ ("providerID", str "p") ]);
  dm "missing providerID" (obj [ ("modelID", str "m") ]);
  dm "providerID non-string" (obj [ ("providerID", num "1"); ("modelID", str "m") ]);
  dm "modelID null" (obj [ ("providerID", str "p"); ("modelID", Json.Null) ]);
  dm "non-object string" (str "p/m");
  dm "null" Json.Null;
  dm "extra fields ignored"
    (obj [ ("providerID", str "p"); ("modelID", str "m"); ("x", num "1") ]);
  pdefault_model "model_state defaultModel missing"
    (model_state_of_json [] (obj [])).default_model;
  pprov_state "model_state providers arg stored as-is"
    (model_state_of_json providers_arg
       (obj [ ("providers", obj [ ("zzz", obj [ ("provider", Json.Null) ]) ]) ]))
      .providers

(* ---------- create_registry / registry reads / seed_json ---------- *)

let full_seed =
  obj
    [
      ( "agent",
        obj
          [
            ( "agents",
              obj
                [
                  ("build", obj [ ("id", str "build") ]);
                  ("plan", obj [ ("id", str "plan"); ("mode", str "primary") ]);
                ] );
            ("default", str "plan");
          ] );
      ( "command",
        obj
          [
            ( "c1",
              obj
                [
                  ("name", str "c1");
                  ("description", str "d1");
                  ("extra", str "seed-kept");
                ] );
          ] );
      ("skill", obj [ ("s1", obj [ ("id", str "s1") ]) ]);
      ( "provider",
        obj
          [
            ( "p1",
              obj
                [
                  ("provider", obj [ ("id", str "p1") ]);
                  ("models", obj [ ("m1", obj [ ("id", str "m1") ]) ]);
                  ("sourceConnection", obj [ ("kind", str "oauth") ]);
                ] );
            ( "p2",
              obj
                [
                  ("provider", obj [ ("id", str "p2") ]);
                  ("models", obj []);
                ] );
          ] );
      ( "model",
        obj
          [
            ( "models",
              obj
                [
                  ( "p1",
                    obj
                      [
                        ( "m1",
                          obj [ ("id", str "m1"); ("providerID", str "p1") ] );
                      ] );
                ] );
            ( "defaultModel",
              obj [ ("providerID", str "p1"); ("modelID", str "m1") ] );
            ( "providers",
              obj
                [
                  ( "bogus",
                    obj [ ("provider", obj [ ("id", str "bogus") ]) ] );
                ] );
          ] );
    ]

let print_registry label registry =
  pagent_state (label ^ " agents") (registry_agents registry);
  ppairs (label ^ " commands") (registry_commands registry);
  ppairs (label ^ " skills") (registry_skills registry);
  pprov_state (label ^ " providers") (registry_providers registry);
  pmodel_state (label ^ " models") (registry_models registry);
  pss (label ^ " events") (registry_events registry)

let () =
  let on_event_log = ref [] in
  let registry =
    create_registry ~seed:full_seed
      ~on_event:(fun event -> on_event_log := !on_event_log @ [ event ])
      ()
  in
  print_registry "create full-seed" registry;
  pss "create full-seed on_event log after reads" !on_event_log;
  pj "create full-seed seed_json" (registry_seed_json registry);
  (* provider transform: seed_json model.providers follows the
     provider domain, registry_models.providers stays at seed *)
  let dispose =
    State.transform (registry : domain_registry).providers (fun editor ->
        editor.provider_add
          {
            provider = obj [ ("id", str "p3") ];
            models = [ ("m9", obj [ ("id", str "m9") ]) ];
            source_connection = None;
          };
        editor.provider_update "p1" (fun current ->
            set_field "name" (str "P1-renamed") current))
  in
  pprov_state "after provider transform providers" (registry_providers registry);
  pprov_state "after provider transform models.providers (stale seed)"
    (registry_models registry).providers;
  pj "after provider transform seed_json (model.providers = current providers)"
    (registry_seed_json registry);
  pss "after provider transform events" (registry_events registry);
  pss "after provider transform on_event log" !on_event_log;
  dispose ();
  print_registry "after provider transform dispose" registry;
  pj "after dispose seed_json" (registry_seed_json registry);
  pss "after dispose on_event log" !on_event_log

let () =
  let registry = create_registry () in
  print_registry "create empty" registry;
  pj "create empty seed_json" (registry_seed_json registry);
  let registry2 = create_registry ~seed:(str "not-object") () in
  print_registry "create seed non-object" registry2;
  pj "create seed non-object seed_json" (registry_seed_json registry2);
  let registry3 =
    create_registry
      ~seed:
        (obj
           [
             ("agent", str "x");
             ("command", num "1");
             ("skill", Json.Null);
             ("provider", arr []);
             ("model", str "y");
           ])
      ()
  in
  print_registry "create seed fields wrong types" registry3;
  (* array forms also parse in seed, shapes are asymmetric *)
  let registry4 =
    create_registry
      ~seed:
        (obj
           [
             ( "agent",
               obj
                 [
                   ("agents", arr [ obj [ ("id", str "a1") ] ]);
                   ("default", str "a1");
                 ] );
             ("command", arr [ obj [ ("name", str "c1"); ("extra", num "1") ] ]);
             ("skill", arr [ obj [ ("id", str "s1") ] ]);
             ( "provider",
               arr
                 [
                   obj
                     [
                       ("provider", obj [ ("id", str "p1") ]);
                       ("models", arr [ obj [ ("id", str "m1") ] ]);
                     ];
                 ] );
             ( "model",
               obj
                 [
                   ( "models",
                     obj [ ("p1", arr [ obj [ ("id", str "m1") ] ]) ] );
                 ] );
           ])
      ()
  in
  print_registry "create seed array forms" registry4;
  pj "create seed array forms seed_json" (registry_seed_json registry4)

(* ---------- apply_snapshot ---------- *)

let apply_logged registry report_log snapshot =
  apply_snapshot registry
    ~report:(fun state cause ->
      report_log := !report_log @ [ state ^ ":" ^ cause ])
    snapshot

let () =
  let report_log = ref [] in
  let on_event_log = ref [] in
  let registry =
    create_registry ~seed:full_seed
      ~on_event:(fun event -> on_event_log := !on_event_log @ [ event ])
      ()
  in
  let snapshot =
    obj
      [
        ( "agent",
          obj
            [
              ( "agents",
                obj
                  [
                    ( "plan",
                      obj
                        [
                          ("id", str "plan");
                          ("mode", str "subagent");
                          ("extra", num "1");
                        ] );
                    ("newagent", obj [ ("id", str "newagent") ]);
                  ] );
              ("default", str "newagent");
            ] );
        ( "command",
          obj
            [
              ( "c1",
                obj
                  [
                    ("name", str "c1");
                    ("description", str "new-desc");
                    ("extra", str "dropped");
                  ] );
              ("c2", obj [ ("name", str "c2") ]);
            ] );
        ( "skill",
          obj
            [
              ("s1", obj [ ("id", str "s1") ]);
              ("s2", obj [ ("id", str "s2"); ("content", str "body") ]);
            ] );
        ( "provider",
          obj
            [
              ( "p1",
                obj
                  [
                    ("provider", obj [ ("id", str "p1"); ("name", str "replaced") ]);
                    ("models", obj [ ("m2", obj [ ("id", str "m2") ]) ]);
                    ("sourceConnection", Json.Null);
                  ] );
              ( "p3",
                obj
                  [
                    ("provider", obj [ ("id", str "p3") ]);
                    ("models", arr [ obj [ ("id", str "m9") ] ]);
                  ] );
            ] );
        ( "model",
          obj
            [
              ( "models",
                obj
                  [
                    ( "p1",
                      obj
                        [
                          ("m1", obj [ ("id", str "m1"); ("x", num "1") ]);
                          ("mnew", obj [ ("id", str "mnew") ]);
                        ] );
                    ("ghostp", obj [ ("gm", obj [ ("id", str "gm") ]) ]);
                  ] );
              ( "defaultModel",
                obj [ ("providerID", str "p1"); ("modelID", str "mnew") ] );
            ] );
      ]
  in
  let dispose = apply_logged registry report_log snapshot in
  print_registry "snapshot full applied" registry;
  pss "snapshot full on_event order" !on_event_log;
  pss "snapshot full report log (not called)" !report_log;
  pj "snapshot full seed_json" (registry_seed_json registry);
  dispose ();
  print_registry "snapshot full disposed (seed restored)" registry;
  pss "snapshot full on_event after dispose" !on_event_log;
  dispose ();
  pss "snapshot dispose again events (idempotent)" (registry_events registry);
  pss "snapshot report log after dispose" !report_log;
  let dispose2 = apply_logged registry report_log snapshot in
  pss "snapshot reapplied after dispose events" (registry_events registry);
  pagent_state "snapshot reapplied agents" (registry_agents registry);
  dispose2 ();
  pss "snapshot reapplied disposed events" (registry_events registry)

let () =
  (* identical snapshots: agent/command/skill dedupe via
     State.changes (first notify always publishes), provider/model
     unconditional *)
  let report_log = ref [] in
  let seed =
    obj
      [
        ( "agent",
          obj
            [
              ("agents", obj [ ("build", obj [ ("id", str "build") ]) ]);
              ("default", str "build");
            ] );
        ("command", obj [ ("c1", obj [ ("name", str "c1") ]) ]);
        ("skill", obj [ ("s1", obj [ ("id", str "s1"); ("content", str "b") ]) ]);
        ( "provider",
          obj
            [
              ( "p1",
                obj
                  [
                    ("provider", obj [ ("id", str "p1") ]);
                    ("models", obj []);
                  ] );
            ] );
        ( "model",
          obj
            [
              ("models", obj [ ("p1", obj [ ("m1", obj [ ("id", str "m1") ]) ]) ]);
              ( "defaultModel",
                obj [ ("providerID", str "p1"); ("modelID", str "m1") ] );
            ] );
      ]
  in
  let identical =
    obj
      [
        ( "agent",
          obj
            [
              ("agents", obj [ ("build", obj [ ("id", str "build") ]) ]);
              ("default", str "build");
            ] );
        ("command", obj [ ("c1", obj [ ("name", str "c1") ]) ]);
        ("skill", obj [ ("s1", obj [ ("id", str "s1"); ("content", str "b") ]) ]);
        ( "provider",
          obj
            [
              ( "p1",
                obj
                  [
                    ("provider", obj [ ("id", str "p1") ]);
                    ("models", obj []);
                  ] );
            ] );
        ( "model",
          obj
            [
              ("models", obj [ ("p1", obj [ ("m1", obj [ ("id", str "m1") ]) ]) ]);
              ( "defaultModel",
                obj [ ("providerID", str "p1"); ("modelID", str "m1") ] );
            ] );
      ]
  in
  let registry = create_registry ~seed () in
  let dispose1 = apply_logged registry report_log identical in
  pss "identical snapshot 1st events" (registry_events registry);
  let dispose2 = apply_logged registry report_log identical in
  pss "identical snapshot 2nd events (only provider/model refire)"
    (registry_events registry);
  dispose2 ();
  pss "identical snapshot dispose 2nd events" (registry_events registry);
  dispose1 ();
  pss "identical snapshot dispose 1st events" (registry_events registry);
  pss "identical snapshot report log" !report_log;
  (* empty domain objects still register transforms *)
  let registry2 = create_registry ~seed () in
  let d1 =
    apply_logged registry2 report_log
      (obj [ ("agent", obj []); ("provider", obj []); ("model", obj []) ])
  in
  pss "empty-domain snapshot 1st events" (registry_events registry2);
  let d2 =
    apply_logged registry2 report_log
      (obj [ ("agent", obj []); ("provider", obj []); ("model", obj []) ])
  in
  pss "empty-domain snapshot 2nd events" (registry_events registry2);
  d2 ();
  d1 ();
  pss "empty-domain snapshot disposed events" (registry_events registry2);
  (* agent default change invisible to projection when sorted list
     unchanged (both defaults missing, build selected) *)
  let registry3 = create_registry ~seed () in
  let da =
    apply_logged registry3 report_log
      (obj [ ("agent", obj [ ("agents", obj []); ("default", str "ghost1") ]) ])
  in
  pss "agent default ghost1 events" (registry_events registry3);
  pagent_state "agent default ghost1 state" (registry_agents registry3);
  let db =
    apply_logged registry3 report_log
      (obj [ ("agent", obj [ ("agents", obj []); ("default", str "ghost2") ]) ])
  in
  pss "agent default ghost2 events (no new event)" (registry_events registry3);
  pagent_state "agent default ghost2 state" (registry_agents registry3);
  db ();
  pss "agent default ghost2 disposed events" (registry_events registry3);
  pagent_state "agent default back to ghost1" (registry_agents registry3);
  da ();
  pss "agent default ghost1 disposed events" (registry_events registry3);
  pagent_state "agent default restored seed" (registry_agents registry3)

let () =
  let report_log = ref [] in
  (* missing domains untouched *)
  let registry = create_registry ~seed:full_seed () in
  let dispose =
    apply_logged registry report_log
      (obj
         [
           ( "agent",
             obj
               [
                 ("agents", obj [ ("x", obj [ ("id", str "x") ]) ]);
               ] );
         ])
  in
  print_registry "snapshot only agent (default not cleared)" registry;
  dispose ();
  pss "snapshot only agent disposed events" (registry_events registry);
  (* non-object snapshots *)
  List.iter
    (fun (label, snapshot) ->
      let registry = create_registry ~seed:full_seed () in
      let dispose = apply_logged registry report_log snapshot in
      pss ("snapshot " ^ label ^ " events") (registry_events registry);
      dispose ();
      pss ("snapshot " ^ label ^ " disposed events") (registry_events registry))
    [
      ("string", str "x");
      ("array", arr [ obj [ ("agent", obj []) ] ]);
      ("null", Json.Null);
      ("empty object", obj []);
    ];
  (* domains present but wrong type *)
  let registry2 = create_registry ~seed:full_seed () in
  let wrong =
    obj
      [
        ("agent", str "x");
        ("command", num "1");
        ("skill", Json.Null);
        ("provider", str "y");
        ("model", arr []);
      ]
  in
  let dw1 = apply_logged registry2 report_log wrong in
  pss "snapshot wrong-type domains 1st events" (registry_events registry2);
  print_registry "snapshot wrong-type domains state" registry2;
  let dw2 = apply_logged registry2 report_log wrong in
  pss "snapshot wrong-type domains 2nd events" (registry_events registry2);
  dw2 ();
  pss "snapshot wrong-type dispose 2nd events" (registry_events registry2);
  dw1 ();
  pss "snapshot wrong-type dispose 1st events" (registry_events registry2);
  (* key-mismatch / array forms / no-clear semantics *)
  let registry3 = create_registry ~seed:full_seed () in
  let dispose3 =
    apply_logged registry3 report_log
      (obj
         [
           ( "agent",
             obj
               [
                 ( "agents",
                   obj [ ("keyname", obj [ ("id", str "value-id") ]) ] );
               ] );
           ( "command",
             obj
               [
                 ( "wrongkey",
                   obj [ ("name", str "real-cmd"); ("description", str "d") ] );
               ] );
           ("skill", obj [ ("wrongkey", obj [ ("id", str "real-skill") ]) ]);
           ( "provider",
             obj
               [
                 ( "wrongkey",
                   obj
                     [
                       ("provider", obj [ ("id", str "real-provider") ]);
                       ("models", obj []);
                     ] );
                 ("nullprov", obj [ ("provider", Json.Null); ("models", obj []) ]);
               ] );
           ( "model",
             obj
               [
                 ( "models",
                   obj [ ("p1", obj [ ("rawmodel", str "not-object") ]) ] );
               ] );
         ])
  in
  print_registry
    "snapshot key mismatch (agent id forced to key, others use value id, defaults kept)"
    registry3;
  dispose3 ();
  pss "snapshot key mismatch disposed events" (registry_events registry3);
  let registry4 = create_registry ~seed:full_seed () in
  let dispose4 =
    apply_logged registry4 report_log
      (obj
         [
           ("command", arr [ obj [ ("name", str "arr-cmd"); ("extra", num "1") ] ]);
           ("skill", arr [ obj [ ("id", str "arr-skill") ] ]);
           ( "provider",
             arr
               [
                 obj
                   [
                     ("provider", obj [ ("id", str "arr-provider") ]);
                     ("models", arr [ obj [ ("id", str "am") ] ]);
                   ];
               ] );
         ])
  in
  print_registry "snapshot array forms command/skill/provider" registry4;
  dispose4 ();
  pss "snapshot array forms disposed events" (registry_events registry4);
  pss "snapshot misc report log (never called)" !report_log

(* ---------- editor_ref sync ---------- *)

let () =
  let cell = ref { agents = [ ("a", obj [ ("id", str "a") ]) ]; default = None } in
  let editor = agent_editor_ref cell in
  editor.agent_update "b" (fun current -> current);
  pagent_state "editor_ref agent cell synced after update" !cell;
  cell := { agents = [ ("external", obj [ ("id", str "external") ]) ]; default = Some "external" };
  pjl "editor_ref agent list ignores external cell mutation" (editor.agent_list ());
  pjo "editor_ref agent get external" (editor.agent_get "external");
  editor.agent_default (Some "b");
  pagent_state "editor_ref agent next op overwrites external cell" !cell;
  attempt "editor_ref agent update throws" (fun () ->
      editor.agent_update "boom" (fun _ -> failwith "ref-agent-boom");
      "returned");
  pagent_state "editor_ref agent cell unchanged after throw" !cell;
  pjl "editor_ref agent list unchanged after throw" (editor.agent_list ());
  editor.agent_update "c" (fun current -> current);
  pagent_state "editor_ref agent cell synced after recovery update" !cell;
  (* command: even a no-op add syncs *)
  let ccell = ref [ ("c1", obj [ ("name", str "c1") ]) ] in
  let ceditor = command_editor_ref ccell in
  ccell := [ ("external", obj [ ("name", str "external") ]) ];
  ceditor.command_add (obj [ ("description", str "no name, no-op") ]);
  ppairs "editor_ref command no-op add still syncs (external lost)" !ccell;
  (* skill: update absent no-op still syncs *)
  let scell = ref [ ("s1", obj [ ("id", str "s1"); ("content", str "b") ]) ] in
  let seditor = skill_editor_ref scell in
  scell := [ ("external", obj [ ("id", str "external") ]) ];
  seditor.skill_update "absent" (fun current -> current);
  ppairs "editor_ref skill absent update still syncs (external lost)" !scell;
  pjl "editor_ref skill list internal" (seditor.skill_list ());
  (* provider: entry created before throw lives in editor internal
     state but not in cell, until next successful op syncs *)
  let pcell : provider_state ref = ref [] in
  let peditor = provider_editor_ref pcell in
  attempt "editor_ref provider update absent throws" (fun () ->
      peditor.provider_update "boom" (fun _ -> failwith "ref-provider-boom");
      "returned");
  pprov_state "editor_ref provider cell after throw (not synced)" !pcell;
  pjl "editor_ref provider list after throw (phantom entry)"
    (List.map record_json (peditor.provider_list ()));
  preco "editor_ref provider get boom after throw" (peditor.provider_get "boom");
  peditor.provider_remove "missing";
  pprov_state "editor_ref provider cell after next op (phantom synced)" !pcell;
  (* model *)
  let mcell : model_state ref =
    ref
      {
        models = [ ("p1", [ ("m1", obj [ ("id", str "m1") ]) ]) ];
        default_model = None;
        providers = [];
      }
  in
  let meditor = model_editor_ref mcell in
  meditor.model_default_set "p1" "m1";
  pmodel_state "editor_ref model cell synced after default_set" !mcell;
  attempt "editor_ref model update throws" (fun () ->
      meditor.model_update "p1" "m1" (fun _ -> failwith "ref-model-boom");
      "returned");
  pmodel_state "editor_ref model cell unchanged after throw" !mcell;
  pjl "editor_ref model list after throw" (meditor.model_list None)

let () =
  let registry = create_registry ~seed:full_seed () in
  let d_agent =
    State.transform (registry : domain_registry).agents (fun editor ->
        editor.agent_update "via-transform" (fun current -> current);
        editor.agent_default (Some "via-transform"))
  in
  pagent_state "transform agent registry read" (registry_agents registry);
  pss "transform agent events" (registry_events registry);
  let d_command =
    State.transform (registry : domain_registry).commands (fun editor ->
        editor.command_add
          (obj [ ("name", str "via-transform"); ("extra", num "1") ]))
  in
  ppairs "transform command registry read" (registry_commands registry);
  let d_skill =
    State.transform (registry : domain_registry).skills (fun editor ->
        editor.skill_add (obj [ ("id", str "via-transform") ]))
  in
  ppairs "transform skill registry read" (registry_skills registry);
  let d_provider =
    State.transform (registry : domain_registry).providers (fun editor ->
        editor.provider_models_update "new-provider" "m1" (fun current -> current))
  in
  pprov_state "transform provider registry read" (registry_providers registry);
  let d_model =
    State.transform (registry : domain_registry).models (fun editor ->
        editor.model_update "p1" "via-transform" (fun current -> current);
        editor.model_default_set "p1" "via-transform")
  in
  pmodel_state "transform model registry read" (registry_models registry);
  pss "transform all domains events" (registry_events registry);
  d_agent ();
  d_command ();
  d_skill ();
  d_provider ();
  d_model ();
  print_registry "transform all disposed" registry

let () =
  (* ungrouped throw inside transform: registration itself raises
     (notify rebuilds eagerly), every later read replays and
     re-raises, partial ops never commit *)
  let registry = create_registry ~seed:full_seed () in
  let runs = ref 0 in
  let partial_calls = ref 0 in
  attempt "transform ungrouped throw at registration" (fun () ->
      let _dispose =
        State.transform (registry : domain_registry).agents (fun editor ->
            incr runs;
            editor.agent_update "partial" (fun current ->
                incr partial_calls;
                current);
            editor.agent_update "boom" (fun _ -> failwith "transform-boom"))
      in
      "returned dispose");
  pi "transform throw runs after registration attempt" !runs;
  pi "transform throw partial callback calls" !partial_calls;
  pss "transform throw events" (registry_events registry);
  attempt "transform throw registry_agents read 1" (fun () ->
      Json.to_string (obj (registry_agents registry).agents));
  pi "transform throw runs after read 1" !runs;
  attempt "transform throw registry_agents read 2" (fun () ->
      Json.to_string (obj (registry_agents registry).agents));
  pi "transform throw runs after read 2" !runs;
  pi "transform throw partial callback calls after reads" !partial_calls;
  ppairs "transform throw other domain still readable"
    (registry_commands registry);
  pss "transform throw events after reads" (registry_events registry);
  attempt "transform throw registry_seed_json" (fun () ->
      Json.to_string (registry_seed_json registry));
  (* provider entry-creation throw through transform *)
  let registry2 = create_registry ~seed:full_seed () in
  let runs2 = ref 0 in
  attempt "transform provider update throw at registration" (fun () ->
      let _dispose =
        State.transform (registry2 : domain_registry).providers (fun editor ->
            incr runs2;
            editor.provider_update "boom-provider" (fun _ ->
                failwith "transform-provider-boom"))
      in
      "returned dispose");
  pi "transform provider throw runs" !runs2;
  attempt "transform provider throw registry_providers read" (fun () ->
      string_of_int (List.length (registry_providers registry2)));
  pi "transform provider throw runs after read" !runs2;
  pss "transform provider throw events" (registry_events registry2);
  pmodel_state "transform provider throw model domain readable"
    (registry_models registry2)

(* ---------- misc extra pins ---------- *)

let () =
  (* same callback registered twice: dispose removes only its own *)
  let reg = registry (fun () -> ref []) in
  let callback editor = editor := !editor @ [ "x" ] in
  let dispose_first = register reg callback in
  let _dispose_second = register reg callback in
  pss "registry same callback twice rebuild" !(rebuild reg);
  dispose_first ();
  pss "registry same callback dispose first only" !(rebuild reg);
  (* session.command duplicate name field: first wins *)
  let log = ref [] in
  let client = make_client log in
  pres "reverse session.command dup name first wins"
    (reverse_handler client "session.command"
       (obj [ ("name", str "first"); ("name", str "second") ]));
  pss "reverse session.command dup name client-log" !log;
  (* snapshot agent array form + model per-provider array form *)
  let report_log = ref [] in
  let registry = create_registry ~seed:full_seed () in
  let dispose =
    apply_logged registry report_log
      (obj
         [
           ( "agent",
             obj
               [
                 ( "agents",
                   arr
                     [
                       obj [ ("id", str "arr-agent") ];
                       obj [ ("name", str "no id filtered") ];
                     ] );
               ] );
           ( "model",
             obj
               [
                 ( "models",
                   obj
                     [
                       ( "p1",
                         arr
                           [
                             obj [ ("id", str "arr-model") ];
                             obj [ ("name", str "no id filtered") ];
                           ] );
                     ] );
               ] );
         ])
  in
  pagent_state "snapshot agent array form agents" (registry_agents registry);
  pmodel_state "snapshot model array form models" (registry_models registry);
  pss "snapshot array-form agent/model events" (registry_events registry);
  dispose ();
  pss "snapshot array-form agent/model disposed events"
    (registry_events registry);
  (* on_event throws: event appended before on_event runs; the
     rebuilt value is already committed and the dispose handle is
     never returned, so the transform stays registered *)
  let on_event_log = ref [] in
  let registry2 =
    create_registry ~seed:full_seed
      ~on_event:(fun event ->
        on_event_log := !on_event_log @ [ event ];
        failwith "on-event-boom")
      ()
  in
  let dispose_ref = ref (fun () -> ()) in
  attempt "on_event throws at transform registration" (fun () ->
      dispose_ref :=
        State.transform (registry2 : domain_registry).providers (fun editor ->
            editor.provider_update "p1" (fun current ->
                set_field "name" (str "renamed") current));
      "returned dispose");
  pss "on_event throw events (appended before callback)"
    (registry_events registry2);
  pss "on_event throw log" !on_event_log;
  pprov_state "on_event throw providers read (value committed)"
    (registry_providers registry2);
  pss "on_event throw events after read (no renotify)"
    (registry_events registry2);
  attempt "on_event dispose handle never assigned (noop ref)" (fun () ->
      !dispose_ref ();
      "returned");
  pss "on_event throw events after noop dispose" (registry_events registry2);
  pprov_state "on_event throw providers still renamed (transform stuck)"
    (registry_providers registry2);
  print_endline "probe_plugin_transform done"
