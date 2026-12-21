(* Oracle driver for the mcp_wiring differential: runs the real
   lib/mcp_wiring.ml (oracle_src verbatim) over the scripted
   Mcp/Mcp_remote faces and dumps canonical lines that the SLA
   harness mirrors case-for-case.

   Line format: `<case-id> <key>="<escaped>"`, `<case-id> <key>="N"`
   for integers (also quoted, matching h_kv), booleans as
   true/false strings, floats as 16-digit lowercase IEEE-754 bits
   hex, JSON via Json.to_string then escaped. Lists emit a count
   line plus indexed element lines.

   Determinism: Sqlite_store/Message clocks pinned at
   1700000000000 (advanced only inside retry cases, restored
   after); credential expiry values are 0 (never), 1000 (long
   expired) or 4102444800000 (far future) so the lib's real
   wall-clock reads never sit near a boundary; refresh-applied
   expiry is bucketed, never emitted raw. Pool keys are kept
   disjoint across groups by distinct versions/urls/commands.
   Maintenance cases use fresh db paths. Watcher/await_startup
   threads are polled to a settled state before emitting. *)

(* ---------- canonical emission ---------- *)

let esc s =
  let buf = Buffer.create (String.length s + 2) in
  Buffer.add_char buf '"';
  String.iter
    (fun c ->
      match c with
      | '"' -> Buffer.add_string buf "\\\""
      | '\\' -> Buffer.add_string buf "\\\\"
      | '\n' -> Buffer.add_string buf "\\n"
      | '\r' -> Buffer.add_string buf "\\r"
      | '\t' -> Buffer.add_string buf "\\t"
      | c when Char.code c < 0x20 || Char.code c >= 0x7f ->
          Printf.bprintf buf "\\x%02x" (Char.code c)
      | c -> Buffer.add_char buf c)
    s;
  Buffer.add_char buf '"';
  Buffer.contents buf

let line id text = Printf.printf "%s %s\n%!" id text
let kv id key value = line id (key ^ "=" ^ esc value)
let kvi id key value = kv id key (string_of_int value)
let kvb id key value = kv id key (if value then "true" else "false")

let kvf id key value =
  kv id key (Printf.sprintf "%016Lx" (Int64.bits_of_float value))

let kvj id key value = kv id key (Json.to_string value)
let kvopt id key = function None -> kv id key "-" | Some v -> kv id key v

let kvopti id key = function
  | None -> kv id key "-"
  | Some v -> kvi id key v

let kvoptb id key = function
  | None -> kv id key "-"
  | Some v -> kvb id key v

let kvoptj id key = function
  | None -> kv id key "-"
  | Some v -> kvj id key v

let kv_result id key = function
  | Ok v -> kv id (key ^ ".ok") v
  | Error e -> kv id (key ^ ".err") e

let kv_result_u id key = function
  | Ok () -> kv id (key ^ ".ok") ""
  | Error e -> kv id (key ^ ".err") e

let list_lines id key items emit =
  kvi id (key ^ ".count") (List.length items);
  List.iteri (fun i item -> emit (key ^ "[" ^ string_of_int i ^ "]") item) items

let str_list id key items =
  list_lines id key items (fun k v -> kv id k v)

let pair_list id key pairs =
  list_lines id key pairs (fun k (a, b) ->
      kv id (k ^ ".a") a;
      kv id (k ^ ".b") b)

(* ---------- shared canons ---------- *)

let status_kind = function
  | Mcp.Connected -> "connected"
  | Mcp.Pending -> "pending"
  | Mcp.Disabled -> "disabled"
  | Mcp.Failed _ -> "failed"
  | Mcp.Needs_auth _ -> "needs_auth"

let status_msg = function
  | Mcp.Failed m | Mcp.Needs_auth m -> m
  | _ -> ""

let dump_status id key (st : Mcp.server_status) =
  kv id (key ^ ".name") st.name;
  kv id (key ^ ".status") (status_kind st.status);
  kv id (key ^ ".status_msg") (status_msg st.status);
  kvopt id (key ^ ".title") st.title

let dump_statuses id key registry =
  list_lines id key (Mcp_wiring.statuses registry) (dump_status id)

let dump_status_list id key statuses =
  list_lines id key statuses (dump_status id)

let rec msg_json_canon id key = function
  | Message.Null -> kv id key "null"
  | Message.Bool b -> kv id key ("bool:" ^ if b then "true" else "false")
  | Message.Int n -> kv id key ("int:" ^ string_of_int n)
  | Message.Float f ->
      kv id key ("float:" ^ Printf.sprintf "%016Lx" (Int64.bits_of_float f))
  | Message.String s -> kv id (key ^ ".str") s
  | Message.Array items ->
      kv id key "array";
      list_lines id (key ^ ".items") items (msg_json_canon id)
  | Message.Object fields ->
      kv id key "object";
      list_lines id (key ^ ".fields") fields (fun k (name, v) ->
          kv id (k ^ ".name") name;
          msg_json_canon id (k ^ ".value") v)

let dump_tool id key (tool : Mcp.tool) =
  kv id (key ^ ".server") tool.server;
  kv id (key ^ ".name") tool.name;
  kv id (key ^ ".eff") (Mcp_wiring.effective_name tool);
  kvopt id (key ^ ".title") tool.title;
  kvopt id (key ^ ".desc") tool.description;
  kvj id (key ^ ".schema") tool.input_schema;
  kvoptj id (key ^ ".out_schema") tool.output_schema;
  kvoptj id (key ^ ".annotations") tool.annotations;
  kvoptj id (key ^ ".meta") tool.meta;
  kvb id (key ^ ".codemode") tool.codemode

let dump_tools id key tools = list_lines id key tools (dump_tool id)

let dump_prompt id key (p : Mcp.prompt) =
  kv id (key ^ ".server") p.server;
  kv id (key ^ ".name") p.name;
  kvopt id (key ^ ".title") p.title;
  kvopt id (key ^ ".desc") p.description;
  kv id (key ^ ".cmd") (Mcp_wiring.prompt_command_name p);
  list_lines id (key ^ ".args") p.arguments (fun k (a : Mcp.prompt_argument) ->
      kv id (k ^ ".name") a.name;
      kvopt id (k ^ ".title") a.title;
      kvopt id (k ^ ".desc") a.description;
      kvoptb id (k ^ ".required") a.required);
  kvj id (key ^ ".raw") p.raw

let dump_prompts id key prompts = list_lines id key prompts (dump_prompt id)

let dump_resource id key (r : Mcp.resource) =
  kv id (key ^ ".server") r.server;
  kv id (key ^ ".name") r.name;
  kv id (key ^ ".uri") r.uri;
  kvopt id (key ^ ".title") r.title;
  kvopt id (key ^ ".desc") r.description;
  kvopt id (key ^ ".mime") r.mime_type;
  kvj id (key ^ ".raw") r.raw

let dump_template id key (t : Mcp.resource_template) =
  kv id (key ^ ".server") t.server;
  kv id (key ^ ".name") t.name;
  kv id (key ^ ".uri_template") t.uri_template;
  kvopt id (key ^ ".title") t.title;
  kvopt id (key ^ ".desc") t.description;
  kvopt id (key ^ ".mime") t.mime_type;
  kvj id (key ^ ".raw") t.raw

let dump_catalog id key (c : Mcp_wiring.resource_catalog) =
  list_lines id (key ^ ".resources") c.resources (dump_resource id);
  list_lines id (key ^ ".templates") c.templates (dump_template id);
  kvj id (key ^ ".json") (Mcp_wiring.catalog_json c)

let dump_content_part id key = function
  | Mcp.Resource_text { uri; text; mime_type; meta } ->
      kv id (key ^ ".kind") "text";
      kv id (key ^ ".uri") uri;
      kv id (key ^ ".text") text;
      kvopt id (key ^ ".mime") mime_type;
      kvoptj id (key ^ ".meta") meta
  | Mcp.Resource_blob { uri; blob; mime_type; meta } ->
      kv id (key ^ ".kind") "blob";
      kv id (key ^ ".uri") uri;
      kv id (key ^ ".blob") blob;
      kvopt id (key ^ ".mime") mime_type;
      kvoptj id (key ^ ".meta") meta

let dump_resource_content id key (c : Mcp.resource_content) =
  kv id (key ^ ".server") c.server;
  kv id (key ^ ".uri") c.uri;
  list_lines id (key ^ ".parts") c.contents (dump_content_part id);
  kvj id (key ^ ".json") (Mcp_wiring.resource_content_json c)

let dump_skill id key (s : Mcp.skill) =
  kv id (key ^ ".uri") s.uri;
  kvj id (key ^ ".frontmatter") s.frontmatter;
  (match s.resources with
   | `Dynamic -> kv id (key ^ ".resources") "dynamic"
   | `Files files ->
       kv id (key ^ ".resources") "files";
       list_lines id (key ^ ".files") files
         (fun k (f : Mcp.skill_file_entry) ->
           kv id (k ^ ".uri") f.uri;
           kv id (k ^ ".digest") f.digest;
           kvi id (k ^ ".size") f.size));
  kvj id (key ^ ".raw") s.raw

let dump_server_state id key (s : Mcp_wiring.server_state) =
  kv id (key ^ ".name") s.name;
  kv id (key ^ ".status") (status_kind s.status);
  kv id (key ^ ".status_msg") (status_msg s.status);
  kvopt id (key ^ ".title") s.title;
  kvopt id (key ^ ".integration") s.integration_id;
  kvopt id (key ^ ".credential_id") s.credential_id;
  kvb id (key ^ ".shared") s.shared;
  kvopt id (key ^ ".pool_key") s.pool_key;
  kvb id (key ^ ".connected") (s.connection <> None);
  kvb id (key ^ ".ever_connected") s.ever_connected;
  kvb id (key ^ ".prompts_stale") s.prompts_stale;
  kvopt id (key ^ ".instructions") s.instructions;
  dump_tools id (key ^ ".tools") s.tools;
  dump_prompts id (key ^ ".prompts") s.prompts;
  list_lines id (key ^ ".skills") s.skills (dump_skill id);
  (match s.retained with
   | None -> kv id (key ^ ".retained") "none"
   | Some r ->
       kv id (key ^ ".retained") "some";
       kvi id (key ^ ".retained.tools") (List.length r.tools);
       kvopt id (key ^ ".retained.instructions") r.instructions;
       kvi id (key ^ ".retained.skills") (List.length r.skills));
  (match s.retry with
   | None -> kv id (key ^ ".retry") "none"
   | Some r ->
       kv id (key ^ ".retry") "some";
       kvi id (key ^ ".retry.failures") r.failures;
       kvi id (key ^ ".retry.in_ms")
         (r.retry_at - Int64.to_int (Sqlite_store.now_ms ())))

let dump_find id key registry name =
  match Mcp_wiring.find registry name with
  | None -> kv id key "none"
  | Some s ->
      kv id key "some";
      dump_server_state id key s

let dump_changed id key (registry : Mcp_wiring.t) =
  pair_list id key registry.changed_events

let dump_local_logs id =
  list_lines id "oplog" (Mcp.script_op_log ()) (fun k v -> kv id k v);
  list_lines id "connlog" (Mcp.script_connect_log ())
    (fun k (name, version, roots, events, skills, apps, dir, proto, cmd) ->
      kv id (k ^ ".name") name;
      kv id (k ^ ".version") version;
      kvb id (k ^ ".roots") roots;
      kvb id (k ^ ".events") events;
      kvb id (k ^ ".skills") skills;
      kvb id (k ^ ".apps") apps;
      kv id (k ^ ".dir") dir;
      kv id (k ^ ".proto") proto;
      kv id (k ^ ".cmd") cmd)

let dump_remote_logs id =
  list_lines id "roplog" (Mcp_remote.script_op_log ()) (fun k v -> kv id k v);
  list_lines id "rconnlog" (Mcp_remote.script_connect_log ())
    (fun k (name, version, roots, events, skills, apps, dir, url) ->
      kv id (k ^ ".name") name;
      kv id (k ^ ".version") version;
      kvb id (k ^ ".roots") roots;
      kvb id (k ^ ".events") events;
      kvb id (k ^ ".skills") skills;
      kvb id (k ^ ".apps") apps;
      kv id (k ^ ".dir") dir;
      kv id (k ^ ".url") url)

let dump_close id names =
  List.iter
    (fun name ->
      kvi id ("close." ^ name) (Mcp.script_close_count name);
      kvi id ("rclose." ^ name) (Mcp_remote.script_close_count name))
    names

let dump_kv id key db =
  list_lines id key (Sqlite_store.script_kv_dump db)
    (fun k (name, value, updated) ->
      kv id (k ^ ".key") name;
      kvj id (k ^ ".value") value;
      kvi id (k ^ ".time_updated") updated);
  list_lines id (key ^ ".exec") (Sqlite_store.script_exec_log db) (fun k v ->
      kv id k v)

let dump_session_log id key state =
  list_lines id key (Session_deep.script_log state) (fun k v -> kv id k v)

let dump_cred_value id key = function
  | Credential.Key { key = k; metadata } ->
      kv id (key ^ ".kind") "key";
      kv id (key ^ ".key") k;
      (match metadata with
       | None -> kv id (key ^ ".metadata") "-"
       | Some fields -> kvj id (key ^ ".metadata") (Json.Object fields))
  | Credential.OAuth { method_id; refresh; access; expires; metadata } ->
      kv id (key ^ ".kind") "oauth";
      kv id (key ^ ".method_id") method_id;
      kv id (key ^ ".refresh") refresh;
      kv id (key ^ ".access") access;
      kv id (key ^ ".expires_bucket")
        (if expires = 0 then "never"
         else if expires <= 1700000000000 then "past"
         else "future");
      (match metadata with
       | None -> kv id (key ^ ".metadata") "-"
       | Some fields -> kvj id (key ^ ".metadata") (Json.Object fields))
  | Credential.External { method_id; metadata } ->
      kv id (key ^ ".kind") "external";
      kv id (key ^ ".method_id") method_id;
      (match metadata with
       | None -> kv id (key ^ ".metadata") "-"
       | Some fields -> kvj id (key ^ ".metadata") (Json.Object fields))

let dump_cred_entry id key (e : Credential.entry) =
  kv id (key ^ ".id") e.id;
  kv id (key ^ ".integration") e.integration_id;
  kv id (key ^ ".label") e.label;
  kvb id (key ^ ".active") e.active;
  dump_cred_value id (key ^ ".value") e.value

let dump_cred_rows id key store integration_id =
  list_lines id key (Credential.list store integration_id)
    (dump_cred_entry id)

let dump_settled id key (s : Tool_loop.settled) =
  kv id (key ^ ".call_id") s.call.id;
  kv id (key ^ ".call_name") s.call.name;
  kvb id (key ^ ".provider_executed") s.call.provider_executed;
  (match s.outcome with
   | Tool_loop.Completed { content; metadata; output } ->
       kv id (key ^ ".outcome") "completed";
       list_lines id (key ^ ".content") content (fun k -> function
         | Message.ToolText { text } ->
             kv id (k ^ ".kind") "text";
             kv id (k ^ ".text") text
         | Message.ToolFile { uri; mime; name } ->
             kv id (k ^ ".kind") "file";
             kv id (k ^ ".uri") uri;
             kv id (k ^ ".mime") mime;
             kvopt id (k ^ ".name") name);
       (match metadata with
        | None -> kv id (key ^ ".metadata") "-"
        | Some fields ->
            list_lines id (key ^ ".metadata") fields (fun k (n, v) ->
                kv id (k ^ ".name") n;
                msg_json_canon id (k ^ ".value") v));
       (match output with
        | None -> kv id (key ^ ".output") "-"
        | Some v -> msg_json_canon id (key ^ ".output") v)
   | Tool_loop.Failed e ->
       kv id (key ^ ".outcome") "failed";
       kv id (key ^ ".error_type") e.type_;
       kv id (key ^ ".error_msg") e.message;
       kvopti id (key ^ ".error_status") e.status;
       kvopti id (key ^ ".error_retry") e.retryAfterMs
   | Tool_loop.Declined -> kv id (key ^ ".outcome") "declined");
  (match s.content with
   | Message.Tool t ->
       kv id (key ^ ".content_kind") "tool";
       kv id (key ^ ".content_id") t.id;
       kvoptb id (key ^ ".executed") t.executed;
       kv id (key ^ ".time_created") (Int64.to_string t.time_created);
       kv id (key ^ ".time_ran")
         (match t.time_ran with None -> "-" | Some v -> Int64.to_string v);
       kv id (key ^ ".time_completed")
         (match t.time_completed with
          | None -> "-"
          | Some v -> Int64.to_string v);
       (match t.state with
        | Message.Streaming { input } ->
            kv id (key ^ ".state") "streaming";
            kv id (key ^ ".state_input") input
        | Message.Running { input; metadata; data } ->
            kv id (key ^ ".state") "running";
            kvi id (key ^ ".state_input") (List.length input);
            kvi id (key ^ ".state_metadata") (List.length metadata);
            (match data with
             | None -> kv id (key ^ ".state_data") "-"
             | Some v -> msg_json_canon id (key ^ ".state_data") v)
        | Message.Completed { input; content; metadata } ->
            kv id (key ^ ".state") "completed";
            list_lines id (key ^ ".state_input") input (fun k (n, v) ->
                kv id (k ^ ".name") n;
                msg_json_canon id (k ^ ".value") v);
            kvi id (key ^ ".state_content") (List.length content);
            (match metadata with
             | None -> kv id (key ^ ".state_metadata") "-"
             | Some fields -> kvi id (key ^ ".state_metadata") (List.length fields))
        | Message.Error { input; error; content; metadata } ->
            kv id (key ^ ".state") "error";
            list_lines id (key ^ ".state_input") input (fun k (n, v) ->
                kv id (k ^ ".name") n;
                msg_json_canon id (k ^ ".value") v);
            kv id (key ^ ".state_error_type") error.type_;
            kv id (key ^ ".state_error_msg") error.message;
            (match content with
             | None -> kv id (key ^ ".state_content") "-"
             | Some c -> kvi id (key ^ ".state_content") (List.length c));
            (match metadata with
             | None -> kv id (key ^ ".state_metadata") "-"
             | Some fields -> kvi id (key ^ ".state_metadata") (List.length fields)))
   | Message.Text _ -> kv id (key ^ ".content_kind") "text")

(* ---------- builders ---------- *)

let jparse s = Json.parse_exn s

let local_cfg ?cwd ?environment ?disabled ?codemode ?timeout ?protocol ?pool
    command : Mcp.server_config =
  Mcp.Local
    {
      command;
      cwd;
      environment;
      disabled;
      codemode;
      timeout;
      protocol;
      pool;
    }

let remote_cfg ?headers ?(oauth = Mcp.Oauth_default) ?identity ?disabled
    ?codemode ?timeout ?protocol ?pool url : Mcp.server_config =
  Mcp.Remote
    { url; headers; oauth; identity; disabled; codemode; timeout; protocol; pool }

let oauth_cfg ?client_id ?client_secret ?scope ?callback_port ?redirect_uri
    ?auth_server_metadata_url () : Mcp.oauth =
  { client_id; client_secret; scope; callback_port; redirect_uri; auth_server_metadata_url }

let timeout3 ?startup ?catalog ?execution () : Mcp.timeout =
  { startup; catalog; execution }

let mktool ?(server = "srv") ?title ?description
    ?(schema = jparse {|{"type":"object","properties":{}}|}) ?output_schema
    ?annotations ?meta ?(codemode = true) name : Mcp.tool =
  {
    server;
    name;
    title;
    description;
    input_schema = schema;
    output_schema;
    annotations;
    meta;
    codemode;
  }

let mkprompt ?(server = "srv") ?title ?description ?(arguments = [])
    ?(raw = Json.Null) name : Mcp.prompt =
  { server; name; title; description; arguments; raw }

let prompt_arg ?title ?description ?required name : Mcp.prompt_argument =
  { name; title; description; required }

let mkresource ?(server = "srv") ?title ?description ?mime_type
    ?(raw = Json.Null) ~name uri : Mcp.resource =
  { server; name; uri; title; description; mime_type; raw }

let mktmpl ?(server = "srv") ?title ?description ?mime_type
    ?(raw = Json.Null) ~name uri_template : Mcp.resource_template =
  { server; name; uri_template; title; description; mime_type; raw }

let skill_raw uri name desc resources_json =
  Json.Object
    [
      ("uri", Json.String uri);
      ( "frontmatter",
        Json.Object
          [ ("name", Json.String name); ("description", Json.String desc) ] );
      ("resources", resources_json);
    ]

let mkskill_dynamic ~uri ~name ~desc : Mcp.skill =
  {
    uri;
    frontmatter =
      Json.Object
        [ ("name", Json.String name); ("description", Json.String desc) ];
    resources = `Dynamic;
    raw = skill_raw uri name desc (Json.String "dynamic");
  }

let mkskill_files ~uri ~name ~desc files : Mcp.skill =
  (* files: (uri, text) pairs; digest/size computed for real *)
  let entries =
    List.map
      (fun (furi, text) ->
        {
          Mcp.uri = furi;
          digest = "sha256:" ^ Provider_bedrock.sha256_hex text;
          size = String.length text;
        })
      files
  in
  {
    uri;
    frontmatter =
      Json.Object
        [ ("name", Json.String name); ("description", Json.String desc) ];
    resources = `Files entries;
    raw =
      skill_raw uri name desc
        (Json.Array
           (List.map
              (fun (e : Mcp.skill_file_entry) ->
                Json.Object
                  [
                    ("uri", Json.String e.uri);
                    ("digest", Json.String e.digest);
                    ("size", Json.Number (string_of_int e.size));
                  ])
              entries));
  }

let call_ok ?(is_error = false) ?(blocks = []) ?structured ?meta content :
    Mcp.call_result =
  { is_error; content; blocks; structured; meta }

let text_block text =
  Json.Object [ ("type", Json.String "text"); ("text", Json.String text) ]

let full_caps = [ "resources"; "io.modelcontextprotocol/events" ]

let local_ok ?(modern = true) ?title ?instructions ?(caps = full_caps) () :
    Mcp.script_connect =
  Mcp.SConnect_ok { modern; title; instructions; caps }

let remote_ok ?(modern = true) ?title ?instructions ?(caps = full_caps) () :
    Mcp_remote.script_connect =
  Mcp_remote.RConnect_ok { modern; title; instructions; caps }

let oauth_cred ?(method_id = "m") ?(refresh = "") ?(expires = 0) ?metadata
    access : Credential.value =
  Credential.OAuth { method_id; refresh; access; expires; metadata }

let oauth_meta ?client_id ?auth_server ?resource ?scopes () =
  let fields = ref [] in
  (match client_id with
   | Some cid ->
       fields :=
         !fields
         @ [
             ( "client",
               Json.Object
                 [
                   ("client_id", Json.String cid);
                   ("client_secret", Json.String "csecret");
                   ( "redirect_uris",
                     Json.Array [ Json.String "http://localhost/cb" ] );
                 ] );
           ]
   | None -> ());
  (match auth_server with
   | Some srv ->
       fields :=
         !fields
         @ [
             ( "discovery",
               Json.Object
                 ([
                    ("authorizationServer", Json.String srv);
                  ]
                 @
                 match resource with
                 | Some r -> [ ("resource", Json.String r) ]
                 | None -> []) );
           ]
   | None -> ());
  (match scopes with
   | Some ss ->
       fields :=
         !fields
         @ [ ("scopes", Json.Array (List.map (fun s -> Json.String s) ss)) ]
   | None -> ());
  !fields

let form_req ?id ?(session_id = "ses_form") ?(title = "Input needed")
    ?(metadata = Json.Object []) ?(fields = []) () : Mcp.form_request =
  { id; session_id; title; metadata; fields }

let ff ?title ?description ?required ?hidden ?when_ ?format ?min_length
    ?max_length ?pattern ?minimum ?maximum ?min_items ?max_items ?options
    ?option_descriptions ?placeholder ?custom ?default ?url ~key field_type :
    Auth_login.form_field =
  Auth_login.form_field ?title ?description ?required ?hidden ?when_ ?format
    ?min_length ?max_length ?pattern ?minimum ?maximum ?min_items ?max_items
    ?options ?option_descriptions ?placeholder ?custom ?default ?url ~key
    field_type

let reset_all () =
  Mcp.script_reset_all ();
  Mcp_remote.script_reset_all ();
  Sqlite_store.script_set_now 1700000000000;
  Message.script_set_now 1700000000000L;
  Permission.script_reset_id_counter ()

let fresh_store () = Credential.create_store ()

let mk_registry ?(version = "v1") ?refresh_send ?elicitation_ask
    ?elicitation_reply ?form_state ?kv_db ?workspace_id ?identity_service
    ?identities ?apps ?(directory = "/home/tester") ?global_timeout store
    servers =
  Mcp_wiring.create ~directory ~version ~credentials:store ?refresh_send
    ?elicitation_ask ?elicitation_reply ?form_state ?kv_db ?workspace_id
    ?identity_service ?identities ?apps
    { Mcp.timeout = global_timeout; servers }

let script_local_connect_ok name ?title ?instructions ?caps tools =
  Mcp.script_set_connect name [ local_ok ?title ?instructions ?caps () ];
  Mcp.script_set_tools name [ Ok tools ];
  Mcp.script_set_prompts name [ Ok [] ];
  Mcp.script_set_skills name [ Ok [] ]

let script_remote_connect_ok name ?title ?instructions ?caps tools =
  Mcp_remote.script_set_connect name [ remote_ok ?title ?instructions ?caps () ];
  Mcp_remote.script_set_tools name [ Ok tools ];
  Mcp_remote.script_set_prompts name [ Ok [] ];
  Mcp_remote.script_set_skills name [ Ok [] ]

let allow_policy =
  Permission.from_rules
    [ [ { Permission.action = "*"; resource = "*"; effect = Permission.Allow } ] ]

let deny_policy =
  Permission.from_rules
    [ [ { Permission.action = "*"; resource = "*"; effect = Permission.Deny } ] ]

let mk_ctx ?(policy = allow_policy) ?saved ?ask ?last_step ?ends_turn_tool
    ?codemode ?message_id ?on_save ?(session_id = "ses_test") () =
  Tool_loop.make_context ~cwd:"/home/tester" ~session_id ~policy ?saved ?ask
    ?last_step ?ends_turn_tool ?codemode ?message_id ?on_save ()

let mk_call ?provider_executed id name input =
  Tool_loop.call ?provider_executed ~id ~name input

let poll_until ?(tries = 300) pred =
  let rec go n =
    if pred () then true
    else if n <= 0 then false
    else begin
      Thread.delay 0.01;
      go (n - 1)
    end
  in
  go tries

let status_is registry name kind =
  match Mcp_wiring.find registry name with
  | Some s -> status_kind s.status = kind
  | None -> false

(* ---------- pure helpers ---------- *)

let pure01 () =
  let id = "pure01" in
  let pairs =
    [
      ("web", "https://example.com/mcp");
      ("", "");
      ("web", "");
      ("", "https://example.com/mcp");
      ("caf\xc3\xa9", "https://example.com/caf\xc3\xa9");
      ("a\x00b", "https://example.com/mcp");
      ("Web", "https://example.com/mcp");
      ("web", "https://example.com/mcp/");
      ("my server", "http://127.0.0.1:8080/mcp?x=1&y=2");
      ("s\xe2\x82\xac", "https://example.com/\xe2\x82\xac");
    ]
  in
  list_lines id "pair" pairs (fun k (name, url) ->
      kv id (k ^ ".name") name;
      kv id (k ^ ".url") url;
      kv id (k ^ ".integration") (Mcp_wiring.integration_id ~name ~url);
      kv id (k ^ ".method") (Mcp_wiring.method_id ~name ~url);
      kvb id (k ^ ".same")
        (Mcp_wiring.integration_id ~name ~url
        = Mcp_wiring.method_id ~name ~url))

let pure02 () =
  let id = "pure02" in
  let cases =
    [
      ("local", local_cfg [ "srv" ]);
      ("remote_default", remote_cfg "https://example.com/mcp");
      ("remote_disabled", remote_cfg ~oauth:Mcp.Oauth_disabled "https://example.com/mcp");
      ( "remote_config",
        remote_cfg ~oauth:(Mcp.Oauth_config (oauth_cfg ~client_id:"cid" ()))
          "https://example.com/mcp" );
      ( "remote_identity",
        remote_cfg ~identity:"corp" "https://example.com/mcp" );
      ( "remote_identity_disabled",
        remote_cfg ~identity:"corp" ~oauth:Mcp.Oauth_disabled
          "https://example.com/mcp" );
      ( "remote_identity_empty",
        remote_cfg ~identity:"" "https://example.com/mcp" );
    ]
  in
  list_lines id "case" cases (fun k (name, cfg) ->
      kv id (k ^ ".name") name;
      kvb id (k ^ ".capable") (Mcp_wiring.oauth_capable cfg))

let oidc_info name : Identity.info =
  Identity.Oidc
    {
      name;
      issuer = "https://issuer.example.com";
      client_id = "oidc-client";
      client_secret = None;
      scope = Some "openid";
      token = Some Identity.Access;
      callback_port = Some 8976;
      redirect_uri = None;
    }

let pure03 () =
  let id = "pure03" in
  let identities =
    [
      ("corp", oidc_info "Corp");
      ("cmd", Identity.Command { command_name = "CmdId"; argv = [ "get-token" ] });
    ]
  in
  let cases =
    [
      ("local", local_cfg [ "srv" ], []);
      ("remote_default", remote_cfg "https://example.com/mcp", []);
      ("remote_disabled", remote_cfg ~oauth:Mcp.Oauth_disabled "https://example.com/mcp", []);
      ("remote_config", remote_cfg ~oauth:(Mcp.Oauth_config (oauth_cfg ())) "https://example.com/mcp", []);
      ("identity_oidc", remote_cfg ~identity:"corp" "https://example.com/mcp", identities);
      ("identity_cmd", remote_cfg ~identity:"cmd" "https://example.com/mcp", identities);
      ("identity_missing", remote_cfg ~identity:"ghost" "https://example.com/mcp", identities);
      ("identity_nolist", remote_cfg ~identity:"corp" "https://example.com/mcp", []);
      ("identity_oidc_disabled", remote_cfg ~identity:"corp" ~oauth:Mcp.Oauth_disabled "https://example.com/mcp", identities);
    ]
  in
  list_lines id "case" cases (fun k (name, cfg, ids) ->
      kv id (k ^ ".name") name;
      kvopt id (k ^ ".integration")
        (Mcp_wiring.server_integration_id ~identities:ids "srvx" cfg);
      kvopt id (k ^ ".integration_default_ids")
        (Mcp_wiring.server_integration_id "srvx" cfg))

let pure04 () =
  let id = "pure04" in
  let token_ref = ref (Ok "tok-1") in
  let get_ref = ref (Some (oidc_info "Corp SSO")) in
  let service : Identity.service =
    {
      get = (fun _ -> !get_ref);
      token = (fun _ -> !token_ref);
      headers = (fun h -> Ok h);
    }
  in
  let provider =
    Mcp_wiring.identity_provider service ~server:"websrv" ~identity:"corp"
  in
  kvopt id "tok_ok" (provider.token ());
  kv_result_u id "unauth_after_ok" (provider.on_unauthorized { resource_metadata_url = None; scope = None });
  token_ref :=
    Error
      (Identity.Sign_in_required
         { identity = "corp"; name = "Corp SSO"; reason = Some "Session expired" });
  kvopt id "tok_signin" (provider.token ());
  kv_result_u id "unauth_signin" (provider.on_unauthorized { resource_metadata_url = Some "https://example.com/meta"; scope = Some "mcp:read" });
  token_ref :=
    Error
      (Identity.Sign_in_required
         { identity = "corp"; name = "Corp SSO"; reason = None });
  kvopt id "tok_signin_noreason" (provider.token ());
  kv_result_u id "unauth_signin_noreason" (provider.on_unauthorized { resource_metadata_url = None; scope = None });
  token_ref :=
    Error
      (Identity.Token_error { identity = "corp"; name = "Corp SSO"; detail = "keychain locked" });
  kvopt id "tok_error" (provider.token ());
  kv_result_u id "unauth_error" (provider.on_unauthorized { resource_metadata_url = None; scope = None });
  token_ref := Error (Identity.Not_found "corp");
  kvopt id "tok_notfound" (provider.token ());
  kv_result_u id "unauth_notfound" (provider.on_unauthorized { resource_metadata_url = None; scope = None });
  (* refused cleared by a later Ok token; name falls back to identity id *)
  get_ref := None;
  token_ref := Ok "tok-2";
  kvopt id "tok_ok2" (provider.token ());
  kv_result_u id "unauth_fallback_name" (provider.on_unauthorized { resource_metadata_url = None; scope = None });
  get_ref := Some (Identity.Command { command_name = "CmdId"; argv = [] });
  kv_result_u id "unauth_command_name" (provider.on_unauthorized { resource_metadata_url = None; scope = None })

let pure05 () =
  let id = "pure05" in
  let base =
    local_cfg ~cwd:"/work" ~environment:[ ("A", "1"); ("B", "2") ]
      [ "srv"; "--flag" ]
  in
  let key ?(version = "v1") ?credential_id ?cwd cfg =
    Mcp_wiring.pool_key_of ~version ?credential_id ?cwd cfg
  in
  let base_key = key ~cwd:"/work" base in
  kv id "base" base_key;
  let variants =
    [
      ("cwd_none", key base);
      ("cwd_other", key ~cwd:"/other" base);
      ("cwd_same", key ~cwd:"/work" base);
      ("version2", key ~version:"v2" ~cwd:"/work" base);
      ("cred", key ~credential_id:"cred_x" ~cwd:"/work" base);
      ( "env_order",
        key ~cwd:"/work"
          (local_cfg ~environment:[ ("B", "2"); ("A", "1") ] [ "srv"; "--flag" ]) );
      ( "env_value",
        key ~cwd:"/work"
          (local_cfg ~environment:[ ("A", "1"); ("B", "3") ] [ "srv"; "--flag" ]) );
      ( "env_none",
        key ~cwd:"/work" (local_cfg [ "srv"; "--flag" ]) );
      ( "env_empty",
        key ~cwd:"/work"
          (local_cfg ~environment:[] [ "srv"; "--flag" ]) );
      ( "cmd_diff",
        key ~cwd:"/work"
          (local_cfg ~environment:[ ("A", "1"); ("B", "2") ] [ "srv"; "--other" ]) );
      ( "codemode_false",
        key ~cwd:"/work"
          (local_cfg ~codemode:false ~environment:[ ("A", "1"); ("B", "2") ] [ "srv"; "--flag" ]) );
      ( "pool_false",
        key ~cwd:"/work"
          (local_cfg ~pool:false ~environment:[ ("A", "1"); ("B", "2") ] [ "srv"; "--flag" ]) );
      ( "disabled",
        key ~cwd:"/work"
          (local_cfg ~disabled:true ~environment:[ ("A", "1"); ("B", "2") ] [ "srv"; "--flag" ]) );
      ( "protocol_legacy",
        key ~cwd:"/work"
          (local_cfg ~protocol:Mcp.Legacy ~environment:[ ("A", "1"); ("B", "2") ] [ "srv"; "--flag" ]) );
      ( "protocol_auto",
        key ~cwd:"/work"
          (local_cfg ~protocol:Mcp.Auto ~environment:[ ("A", "1"); ("B", "2") ] [ "srv"; "--flag" ]) );
      ( "protocol_2026",
        key ~cwd:"/work"
          (local_cfg ~protocol:Mcp.V2026_07_28 ~environment:[ ("A", "1"); ("B", "2") ] [ "srv"; "--flag" ]) );
      ( "timeout",
        key ~cwd:"/work"
          (local_cfg ~timeout:(timeout3 ~catalog:5000 ()) ~environment:[ ("A", "1"); ("B", "2") ] [ "srv"; "--flag" ]) );
      ( "timeout_empty",
        key ~cwd:"/work"
          (local_cfg ~timeout:(timeout3 ()) ~environment:[ ("A", "1"); ("B", "2") ] [ "srv"; "--flag" ]) );
    ]
  in
  list_lines id "variant" variants (fun k (name, k2) ->
      kv id (k ^ ".name") name;
      kv id (k ^ ".key") k2;
      kvb id (k ^ ".eq_base") (k2 = base_key))

let pure06 () =
  let id = "pure06" in
  let base =
    remote_cfg ~headers:[ ("X-A", "1"); ("X-B", "2") ]
      "https://example.com/mcp"
  in
  let key ?(version = "v1") ?credential_id ?cwd cfg =
    Mcp_wiring.pool_key_of ~version ?credential_id ?cwd cfg
  in
  let base_key = key base in
  kv id "base" base_key;
  let variants =
    [
      ("cred_a", key ~credential_id:"cred_a" base);
      ("cred_b", key ~credential_id:"cred_b" base);
      ("cwd_ignored", key ~cwd:"/work" base);
      ( "headers_order",
        key (remote_cfg ~headers:[ ("X-B", "2"); ("X-A", "1") ] "https://example.com/mcp") );
      ( "headers_value",
        key (remote_cfg ~headers:[ ("X-A", "1"); ("X-B", "9") ] "https://example.com/mcp") );
      ("headers_none", key (remote_cfg "https://example.com/mcp"));
      ( "headers_empty",
        key (remote_cfg ~headers:[] "https://example.com/mcp") );
      ("url_diff", key (remote_cfg ~headers:[ ("X-A", "1"); ("X-B", "2") ] "https://example.com/other"));
      ( "oauth_disabled",
        key (remote_cfg ~oauth:Mcp.Oauth_disabled ~headers:[ ("X-A", "1"); ("X-B", "2") ] "https://example.com/mcp") );
      ( "oauth_config_empty",
        key (remote_cfg ~oauth:(Mcp.Oauth_config (oauth_cfg ())) ~headers:[ ("X-A", "1"); ("X-B", "2") ] "https://example.com/mcp") );
      ( "oauth_client",
        key (remote_cfg ~oauth:(Mcp.Oauth_config (oauth_cfg ~client_id:"cid" ())) "https://example.com/mcp") );
      ( "oauth_secret_a",
        key (remote_cfg ~oauth:(Mcp.Oauth_config (oauth_cfg ~client_secret:"s1" ())) "https://example.com/mcp") );
      ( "oauth_secret_b",
        key (remote_cfg ~oauth:(Mcp.Oauth_config (oauth_cfg ~client_secret:"s2" ())) "https://example.com/mcp") );
      ( "oauth_full",
        key
          (remote_cfg
             ~oauth:
               (Mcp.Oauth_config
                  (oauth_cfg ~client_id:"cid" ~scope:"read write"
                     ~callback_port:8976
                     ~redirect_uri:"http://localhost/cb"
                     ~auth_server_metadata_url:"https://example.com/meta" ()))
             "https://example.com/mcp") );
      ( "codemode_false",
        key (remote_cfg ~codemode:false ~headers:[ ("X-A", "1"); ("X-B", "2") ] "https://example.com/mcp") );
      ( "codemode_true",
        key (remote_cfg ~codemode:true ~headers:[ ("X-A", "1"); ("X-B", "2") ] "https://example.com/mcp") );
      ( "protocol_legacy",
        key (remote_cfg ~protocol:Mcp.Legacy ~headers:[ ("X-A", "1"); ("X-B", "2") ] "https://example.com/mcp") );
      ( "timeout",
        key (remote_cfg ~timeout:(timeout3 ~startup:1000 ~execution:2000 ()) ~headers:[ ("X-A", "1"); ("X-B", "2") ] "https://example.com/mcp") );
      ( "pool_false",
        key (remote_cfg ~pool:false ~headers:[ ("X-A", "1"); ("X-B", "2") ] "https://example.com/mcp") );
      ( "identity",
        key (remote_cfg ~identity:"corp" ~headers:[ ("X-A", "1"); ("X-B", "2") ] "https://example.com/mcp") );
    ]
  in
  list_lines id "variant" variants (fun k (name, k2) ->
      kv id (k ^ ".name") name;
      kv id (k ^ ".key") k2;
      kvb id (k ^ ".eq_base") (k2 = base_key))

let pure07 () =
  let id = "pure07" in
  let cases =
    [
      ("remote_default", remote_cfg "https://example.com/mcp");
      ("remote_pool_false", remote_cfg ~pool:false "https://example.com/mcp");
      ("remote_pool_true", remote_cfg ~pool:true "https://example.com/mcp");
      ("remote_legacy", remote_cfg ~protocol:Mcp.Legacy "https://example.com/mcp");
      ("remote_2026", remote_cfg ~protocol:Mcp.V2026_07_28 "https://example.com/mcp");
      ("remote_identity", remote_cfg ~identity:"corp" "https://example.com/mcp");
      ("remote_disabled", remote_cfg ~disabled:true "https://example.com/mcp");
      ("local_default", local_cfg [ "srv" ]);
      ("local_pool_true", local_cfg ~pool:true [ "srv" ]);
      ("local_pool_false", local_cfg ~pool:false [ "srv" ]);
      ("local_pool_true_legacy", local_cfg ~pool:true ~protocol:Mcp.Legacy [ "srv" ]);
      ("local_pool_true_2026", local_cfg ~pool:true ~protocol:Mcp.V2026_07_28 [ "srv" ]);
    ]
  in
  list_lines id "case" cases (fun k (name, cfg) ->
      kv id (k ^ ".name") name;
      kvb id (k ^ ".eligible") (Mcp_wiring.pooled_eligible cfg))

let pure08 () =
  let id = "pure08" in
  let jsons =
    [
      ("null", Json.Null);
      ("bool", Json.Bool true);
      ("num", Json.Number "12.50");
      ("str", Json.String "a\"b\\c\nd");
      ("arr", Json.Array [ Json.Number "1"; Json.String "x"; Json.Null ]);
      ("obj_order", jparse {|{"b":1,"a":2,"c":{"z":0,"y":[3,2,1]}}|});
      ("obj_nested", jparse {|{"a":{"b":{"c":[true,false,null]}}}|});
      ("obj_dup_keys", Json.Object [ ("a", Json.Number "1"); ("a", Json.Number "2") ]);
      ("empty_obj", Json.Object []);
      ("empty_arr", Json.Array []);
      ("unicode_key", Json.Object [ ("caf\xc3\xa9", Json.Number "1") ]);
    ]
  in
  list_lines id "json" jsons (fun k (name, v) ->
      kv id (k ^ ".name") name;
      kv id (k ^ ".canonical") (Mcp_wiring.canonical_json v);
      kvj id (k ^ ".plain") v);
  let fps =
    [
      ("none", None);
      ("empty", Some []);
      ("one", Some [ ("A", "1") ]);
      ("order1", Some [ ("B", "2"); ("A", "1") ]);
      ("order2", Some [ ("A", "1"); ("B", "2") ]);
      ("dup", Some [ ("A", "1"); ("A", "2") ]);
      ("empty_val", Some [ ("A", "") ]);
    ]
  in
  list_lines id "fp" fps (fun k (name, v) ->
      kv id (k ^ ".name") name;
      kvj id (k ^ ".fingerprint") (Mcp_wiring.fingerprint v));
  let fpss = [ ("none", None); ("empty", Some ""); ("secret", Some "hunter2"); ("unicode", Some "caf\xc3\xa9") ] in
  list_lines id "fps" fpss (fun k (name, v) ->
      kv id (k ^ ".name") name;
      kvj id (k ^ ".fingerprint") (Mcp_wiring.fingerprint_string v))

let pure09 () =
  let id = "pure09" in
  let fields =
    [
      ("minimal", ff ~key:"name" "string");
      ( "full_string",
        ff ~key:"email" ~title:"Email" ~description:"Your email"
          ~required:true ~format:"email" ~min_length:3 ~max_length:64
          ~pattern:"^[^@]+@[^@]+$" ~placeholder:"you@example.com"
          ~default:(Json.String "a@b.c") "string" );
      ( "hidden_when",
        ff ~key:"extra" ~hidden:true
          ~when_:[ ("kind", "eq", Json.String "x"); ("n", "neq", Json.Number "3") ]
          "string" );
      ( "number",
        ff ~key:"score" ~minimum:1.5 ~maximum:9.25 ~default:(Json.Number "2.5")
          "number" );
      ("integer", ff ~key:"count" ~minimum:0.0 ~maximum:100.0 "integer");
      ("boolean", ff ~key:"agree" ~required:true ~default:(Json.Bool true) "boolean");
      ( "multiselect",
        ff ~key:"tags" ~min_items:1 ~max_items:3
          ~options:[ ("a", "Alpha"); ("b", "Beta") ]
          ~option_descriptions:[ ("a", "first") ]
          ~default:(Json.Array [ Json.String "a" ]) "multiselect" );
      ( "external",
        ff ~key:"oauth" ~url:"https://example.com/auth" "external" );
      ("custom", ff ~key:"weird" ~custom:true "string");
      ("when_empty", ff ~key:"w" ~when_:[] "string");
      ("default_null", ff ~key:"d" ~default:Json.Null "string");
      ( "default_obj",
        ff ~key:"cfg" ~default:(jparse {|{"x":[1,true]}|}) "string" );
      ("date_format", ff ~key:"when" ~format:"date-time" "string");
      ("neg_float", ff ~key:"temp" ~minimum:(-0.5) ~maximum:0.1 "number");
    ]
  in
  list_lines id "field" fields (fun k (name, f) ->
      kv id (k ^ ".name") name;
      kvj id (k ^ ".json") (Mcp_wiring.form_field_json f))

let pure10 () =
  let id = "pure10" in
  let prompts =
    [
      ("plain", mkprompt ~server:"web" "search");
      ("dots", mkprompt ~server:"my.srv" "do.thing");
      ("spaces", mkprompt ~server:"my srv" "do thing");
      ("colon", mkprompt ~server:"a:b" "c:d");
      ("slash", mkprompt ~server:"a/b" "c\\d");
      ("empty", mkprompt ~server:"" "");
      ("unicode", mkprompt ~server:"caf\xc3\xa9" "na\xc3\xafve");
      ("dash_under", mkprompt ~server:"a-b_c" "d-e_f");
      ("digits", mkprompt ~server:"123" "456");
      ("symbols", mkprompt ~server:"!@#" "$%^");
      ("mixed_case", mkprompt ~server:"AbC" "DeF");
      ("newline", mkprompt ~server:"a\nb" "c\td");
    ]
  in
  list_lines id "prompt" prompts (fun k (name, p) ->
      kv id (k ^ ".name") name;
      kv id (k ^ ".cmd") (Mcp_wiring.prompt_command_name p);
      kv id (k ^ ".san_server") (Mcp_wiring.sanitize_command_part p.server);
      kv id (k ^ ".san_name") (Mcp_wiring.sanitize_command_part p.name))

let pure11 () =
  let id = "pure11" in
  let inputs =
    [
      "";
      "   ";
      "one";
      "one two three";
      "  spaced   out  ";
      "\"quoted string\" rest";
      "'single quoted' rest";
      "\"a b\"'c d'";
      "key=value other=2";
      "{\"a\": 1}";
      "[Image 1] hello";
      "[image 2]";
      "[Image  3] x";
      "[Image x] y";
      "[Image1] z";
      "pre[Image 1]post";
      "\"unclosed";
      "'unclosed";
      "a\"b c\"d";
      "\"\" empty";
      "'' empty";
      "tab\there\nnewline\rcr";
      "\"a'b\" \"c\"d";
      "one \"two three\" four 'five six' seven";
      "[IMAGE 10] [image 0]";
      "x [Image 1][Image 2] y";
    ]
  in
  list_lines id "input" inputs (fun k input ->
      kv id (k ^ ".input") input;
      str_list id (k ^ ".args") (Mcp_wiring.parse_arguments input))

let pure12 () =
  reset_all ();
  let id = "pure12" in
  let store = fresh_store () in
  let registry =
    mk_registry ~global_timeout:(timeout3 ~startup:1111 ~execution:3333 ())
      store
      [
        ("plain", local_cfg [ "srv" ]);
        ("own", local_cfg ~timeout:(timeout3 ~catalog:2222 ()) [ "srv" ]);
        ( "full",
          remote_cfg
            ~timeout:(timeout3 ~startup:10 ~catalog:20 ~execution:30 ())
            "https://example.com/mcp" );
        ("empty_to", local_cfg ~timeout:(timeout3 ()) [ "srv" ]);
      ]
  in
  List.iter
    (fun name ->
      match Mcp_wiring.find registry name with
      | None -> kv id ("srv." ^ name) "none"
      | Some s ->
          let t = Mcp_wiring.timeouts registry s in
          kvopti id ("srv." ^ name ^ ".startup") t.startup;
          kvopti id ("srv." ^ name ^ ".catalog") t.catalog;
          kvopti id ("srv." ^ name ^ ".execution") t.execution;
          kvi id ("srv." ^ name ^ ".catalog_timeout")
            (Mcp_wiring.catalog_timeout registry s);
          kvi id ("srv." ^ name ^ ".execution_timeout")
            (Mcp_wiring.execution_timeout registry s);
          kvi id ("srv." ^ name ^ ".catalog_timeout_of")
            (Mcp_wiring.catalog_timeout_of registry s))
    [ "plain"; "own"; "full"; "empty_to" ];
  let registry2 = mk_registry store [ ("plain", local_cfg [ "srv" ]) ] in
  (match Mcp_wiring.find registry2 "plain" with
   | Some s ->
       let t = Mcp_wiring.timeouts registry2 s in
       kvopti id "noglobal.startup" t.startup;
       kvopti id "noglobal.catalog" t.catalog;
       kvopti id "noglobal.execution" t.execution
   | None -> kv id "noglobal" "none")

let pure13 () =
  let id = "pure13" in
  let jsons =
    [
      ("null", Json.Null);
      ("true", Json.Bool true);
      ("false", Json.Bool false);
      ("int", Json.Number "42");
      ("neg_int", Json.Number "-7");
      ("zero", Json.Number "0");
      ("float", Json.Number "1.5");
      ("exp", Json.Number "1e3");
      ("exp2", Json.Number "2.5E-2");
      ("big", Json.Number "9007199254740993");
      ("leading_zero", Json.Number "007");
      ("plus", Json.Number "+5");
      ("bad_num", Json.Number "abc");
      ("empty_num", Json.Number "");
      ("str", Json.String "hi\n\"x\"");
      ("arr", Json.Array [ Json.Number "1"; Json.String "a"; Json.Bool false ]);
      ( "obj",
        Json.Object
          [ ("a", Json.Number "1.25"); ("b", Json.Array [ Json.Null ]) ] );
      ("nested", jparse {|{"x":{"y":[1,2.5,"s",true,null]}}|});
    ]
  in
  list_lines id "json" jsons (fun k (name, v) ->
      kv id (k ^ ".name") name;
      let m = Mcp_wiring.message_json_of_json v in
      msg_json_canon id (k ^ ".msg") m;
      let back = Mcp_wiring.json_of_message_json m in
      kvj id (k ^ ".back") back;
      kvb id (k ^ ".roundtrip_equal") (Json.equal v back));
  let msgs =
    [
      ("null", Message.Null);
      ("bool", Message.Bool false);
      ("int", Message.Int (-123));
      ("float15", Message.Float 1.5);
      ("float2", Message.Float 2.0);
      ("float_big", Message.Float 1e20);
      ("float_small", Message.Float 0.0000123);
      ("float_negzero", Message.Float (-0.0));
      ("float_inf", Message.Float infinity);
      ("float_nan", Message.Float nan);
      ("str", Message.String "text");
      ( "obj",
        Message.Object
          [ ("n", Message.Int 3); ("f", Message.Float 0.1); ("a", Message.Array [ Message.String "x" ]) ] );
    ]
  in
  list_lines id "msg" msgs (fun k (name, v) ->
      kv id (k ^ ".name") name;
      msg_json_canon id (k ^ ".msg") v;
      let j = Mcp_wiring.json_of_message_json v in
      kvj id (k ^ ".json") j;
      let back = Mcp_wiring.message_json_of_json j in
      msg_json_canon id (k ^ ".back") back;
      kvb id (k ^ ".roundtrip_equal") (back = v))

let pure14 () =
  let id = "pure14" in
  let resources =
    [
      ("bare", mkresource ~name:"r1" "file:///a");
      ( "full",
        mkresource ~server:"web" ~title:"T" ~description:"D"
          ~mime_type:"text/plain" ~name:"r2" "https://example.com/r" );
      ("mime_only", mkresource ~mime_type:"application/json" ~name:"r3" "db://x");
    ]
  in
  list_lines id "resource" resources (fun k (name, r) ->
      kv id (k ^ ".name") name;
      kvj id (k ^ ".json") (Mcp_wiring.resource_json r));
  let tmpls =
    [
      ("bare", mktmpl ~name:"t1" "file:///{id}");
      ( "full",
        mktmpl ~server:"web" ~title:"T" ~description:"D"
          ~mime_type:"text/html" ~name:"t2" "https://example.com/{a}/{b}" );
    ]
  in
  list_lines id "template" tmpls (fun k (name, t) ->
      kv id (k ^ ".name") name;
      kvj id (k ^ ".json") (Mcp_wiring.resource_template_json t));
  let contents =
    [
      ( "text",
        {
          Mcp.server = "web";
          uri = "file:///a";
          contents =
            [ Mcp.Resource_text { uri = "file:///a"; text = "hello"; mime_type = Some "text/plain"; meta = None } ];
        } );
      ( "blob",
        {
          Mcp.server = "web";
          uri = "file:///b";
          contents =
            [ Mcp.Resource_blob { uri = "file:///b"; blob = "aGk="; mime_type = None; meta = Some (jparse {|{"csp":"none"}|}) } ];
        } );
      ( "mixed",
        {
          Mcp.server = "local";
          uri = "x://y";
          contents =
            [
              Mcp.Resource_text { uri = "x://y"; text = ""; mime_type = None; meta = Some Json.Null };
              Mcp.Resource_blob { uri = "x://y2"; blob = ""; mime_type = Some "image/png"; meta = None };
            ];
        } );
      ("empty", { Mcp.server = "s"; uri = "u"; contents = [] });
    ]
  in
  list_lines id "content" contents (fun k (name, c) ->
      kv id (k ^ ".name") name;
      kvj id (k ^ ".json") (Mcp_wiring.resource_content_json c));
  kvj id "catalog_empty" (Mcp_wiring.catalog_json Mcp_wiring.empty_catalog);
  kvj id "catalog_full"
    (Mcp_wiring.catalog_json
       {
         Mcp_wiring.resources = List.map snd resources;
         templates = List.map snd tmpls;
       })

let pure15 () =
  let id = "pure15" in
  let r server name uri = mkresource ~server ~name uri in
  let t server name uri = mktmpl ~server ~name uri in
  let catalog : Mcp_wiring.resource_catalog =
    {
      resources =
        [
          r "b" "x" "u2";
          r "a" "y" "u1";
          r "a" "x" "u3";
          r "a" "x" "u1";
          r "b" "x" "u1";
          r "a" "x" "u1";
        ];
      templates =
        [ t "b" "x" "t2"; t "a" "x" "t1"; t "a" "a" "t9"; t "a" "x" "t1" ];
    }
  in
  dump_catalog id "before" catalog;
  dump_catalog id "after" (Mcp_wiring.sort_catalog catalog);
  dump_catalog id "empty_sorted" (Mcp_wiring.sort_catalog Mcp_wiring.empty_catalog)

let pure16 () =
  let id = "pure16" in
  let results =
    [
      ("empty", call_ok []);
      ("text", call_ok [ Mcp.Text "hello" ]);
      ( "media_uri",
        call_ok [ Mcp.Media { data = "aGk="; mime_type = "image/png"; uri = Some "https://example.com/i.png" } ] );
      ( "media_data",
        call_ok [ Mcp.Media { data = "aGk="; mime_type = "audio/wav"; uri = None } ] );
      ( "mixed",
        call_ok
          [
            Mcp.Text "a";
            Mcp.Media { data = ""; mime_type = "text/plain"; uri = None };
            Mcp.Text "";
          ] );
    ]
  in
  list_lines id "result" results (fun k (name, r) ->
      kv id (k ^ ".name") name;
      list_lines id (k ^ ".content") (Mcp_wiring.content_of_result r)
        (fun kk -> function
          | Message.ToolText { text } ->
              kv id (kk ^ ".kind") "text";
              kv id (kk ^ ".text") text
          | Message.ToolFile { uri; mime; name } ->
              kv id (kk ^ ".kind") "file";
              kv id (kk ^ ".uri") uri;
              kv id (kk ^ ".mime") mime;
              kvopt id (kk ^ ".name") name))

let pure17 () =
  let id = "pure17" in
  let results =
    [
      ("text", call_ok ~is_error:true [ Mcp.Text " broke " ]);
      ("multi", call_ok ~is_error:true [ Mcp.Text "one"; Mcp.Text "two" ]);
      ("media_only", call_ok ~is_error:true [ Mcp.Media { data = "x"; mime_type = "image/png"; uri = None } ]);
      ("structured_only", call_ok ~is_error:true ~structured:(jparse {|{"code":7}|}) []);
      ("both", call_ok ~is_error:true ~structured:(jparse {|{"code":7}|}) [ Mcp.Text "msg" ]);
      ("empty", call_ok ~is_error:true []);
      ("blank_text", call_ok ~is_error:true [ Mcp.Text "  \n " ]);
      ("blank_structured", call_ok ~is_error:true ~structured:(Json.String "s") [ Mcp.Text " " ]);
      ("mixed", call_ok ~is_error:true [ Mcp.Media { data = "x"; mime_type = "image/png"; uri = None }; Mcp.Text "tail" ]);
    ]
  in
  list_lines id "result" results (fun k (name, r) ->
      kv id (k ^ ".name") name;
      kv id (k ^ ".plain") (Mcp_wiring.error_message_of_result r);
      kv id (k ^ ".codemode")
        (Mcp_wiring.error_message_of_result ~codemode:true r))

let dump_freeform id key = function
  | None -> kv id key "-"
  | Some f ->
      kv id (key ^ ".type") (Ai_freeform.format_type f);
      kvopt id (key ^ ".field") (Ai_freeform.format_field f);
      (match f with
       | Ai_freeform.Text _ -> ()
       | Ai_freeform.Lark { grammar; _ } -> kv id (key ^ ".grammar") grammar
       | Ai_freeform.Regex { pattern; _ } -> kv id (key ^ ".pattern") pattern)

let pure18 () =
  let id = "pure18" in
  let tools =
    [
      ("plain", mktool ~server:"web" "search");
      ("async_true", mktool ~meta:(jparse {|{"async":true}|}) "a");
      ("async_false", mktool ~meta:(jparse {|{"async":false}|}) "a");
      ("async_str", mktool ~meta:(jparse {|{"async":"yes"}|}) "a");
      ("native_obj", mktool ~meta:(jparse {|{"native":{"kind":"web","n":3}}|}) "a");
      ("native_arr", mktool ~meta:(jparse {|{"native":[1,2]}|}) "a");
      ("native_null", mktool ~meta:(jparse {|{"native":null}|}) "a");
      ("ff_text", mktool ~meta:(jparse {|{"freeform":{"type":"text"}}|}) "a");
      ("ff_text_field", mktool ~meta:(jparse {|{"freeform":{"type":"text","field":"body"}}|}) "a");
      ("ff_lark", mktool ~meta:(jparse {|{"freeform":{"type":"lark","grammar":"start: x","field":"f"}}|}) "a");
      ("ff_regex", mktool ~meta:(jparse {|{"freeform":{"type":"regex","pattern":"[a-z]+"}}|}) "a");
      ("ff_lark_nogrammar", mktool ~meta:(jparse {|{"freeform":{"type":"lark"}}|}) "a");
      ("ff_unknown", mktool ~meta:(jparse {|{"freeform":{"type":"yaml"}}|}) "a");
      ("ff_str", mktool ~meta:(jparse {|{"freeform":"text"}|}) "a");
      ("meta_str", mktool ~meta:(Json.String "x") "a");
      ("meta_arr", mktool ~meta:(Json.Array []) "a");
      ("dots", mktool ~server:"my.srv" "do.thing");
      ("spaces", mktool ~server:"my srv" "do thing");
      ("empty_names", mktool ~server:"" "");
      ("unicode", mktool ~server:"caf\xc3\xa9" "na\xc3\xafve");
      ("dash", mktool ~server:"a-b" "c-d");
    ]
  in
  list_lines id "tool" tools (fun k (name, t) ->
      kv id (k ^ ".name") name;
      kvoptb id (k ^ ".async") (Mcp_wiring.meta_async t);
      kvoptj id (k ^ ".native") (Mcp_wiring.meta_native t);
      dump_freeform id (k ^ ".freeform") (Mcp_wiring.meta_freeform t);
      kv id (k ^ ".eff") (Mcp_wiring.effective_name t))

let dump_form_state id key = function
  | Mcp.Answered fields ->
      kv id (key ^ ".kind") "answered";
      list_lines id (key ^ ".fields") fields (fun k (n, v) ->
          kv id (k ^ ".name") n;
          kvj id (k ^ ".value") v)
  | Mcp.Not_answered -> kv id (key ^ ".kind") "not_answered"

let pure19 () =
  let id = "pure19" in
  let state = Session_deep.create_state () in
  Session_deep.script_set_polls state "frm-p1"
    [
      Json.Object [ ("status", Json.String "pending") ];
      Json.Object
        [
          ("status", Json.String "answered");
          ("answer", Json.Object [ ("name", Json.String "bob"); ("n", Json.Number "3") ]);
        ];
    ];
  dump_form_state id "answered"
    (Mcp_wiring.form_ask_of_state state (form_req ~id:"frm-p1" ()));
  Session_deep.script_set_polls state "frm-p2"
    [ Json.Object [ ("status", Json.String "cancelled"); ("message", Json.String "no") ] ];
  dump_form_state id "cancelled"
    (Mcp_wiring.form_ask_of_state state (form_req ~id:"frm-p2" ()));
  Session_deep.script_set_polls state "frm-p3"
    [
      Json.Object
        [ ("status", Json.String "answered"); ("answer", Json.String "scalar") ];
    ];
  dump_form_state id "answered_scalar"
    (Mcp_wiring.form_ask_of_state state (form_req ~id:"frm-p3" ()));
  Session_deep.script_set_polls state "frm-p4"
    [ Json.Object [ ("status", Json.String "answered") ] ];
  dump_form_state id "answered_noanswer"
    (Mcp_wiring.form_ask_of_state state (form_req ~id:"frm-p4" ()));
  Session_deep.script_create_error state "frm-p5" "bad fields";
  dump_form_state id "create_error"
    (Mcp_wiring.form_ask_of_state state (form_req ~id:"frm-p5" ()));
  (* duplicate id: second create fails *)
  dump_form_state id "dup"
    (Mcp_wiring.form_ask_of_state state (form_req ~id:"frm-p1" ()));
  (* generated id path *)
  Session_deep.script_set_polls state "frm_sd1"
    [
      Json.Object
        [
          ("status", Json.String "answered");
          ("answer", Json.Object [ ("ok", Json.Bool true) ]);
        ];
    ];
  dump_form_state id "generated"
    (Mcp_wiring.form_ask_of_state state (form_req ()));
  dump_session_log id "log" state

let pure20 () =
  reset_all ();
  let id = "pure20" in
  let store = fresh_store () in
  let state = Session_deep.create_state () in
  let registry =
    mk_registry ~version:"v-pure20" ~form_state:state store
      [ ("srv", local_cfg [ "srv" ]) ]
  in
  kvb id "ask_some" (Mcp_wiring.elicitation_ask_of registry <> None);
  (match Mcp_wiring.elicitation_handler registry with
   | None -> kv id "handler" "none"
   | Some h ->
       kv id "handler" "some";
       kv id "form_id1" (h.new_form_id ());
       kv id "form_id2" (h.new_form_id ()));
  (* create a pending form directly, then reply via elicitation_reply_of *)
  ignore
    (Session_deep.form_create state ~id:(Some "frm-r1") ~session_id:"ses"
       ~title:"T" ~metadata:None ~fields:[]);
  Mcp_wiring.elicitation_reply_of registry "frm-r1";
  (match Session_deep.form_get state "frm-r1" with
   | Some e -> kvj id "after_reply" e.state
   | None -> kv id "after_reply" "none");
  Mcp_wiring.elicitation_reply_of registry "frm-r1";
  Mcp_wiring.elicitation_reply_of registry "frm-missing";
  ignore
    (Session_deep.form_create state ~id:(Some "frm-c1") ~session_id:"ses"
       ~title:"T" ~metadata:None ~fields:[]);
  Mcp_wiring.elicitation_cancel registry "frm-c1";
  (match Session_deep.form_get state "frm-c1" with
   | Some e -> kvj id "after_cancel" e.state
   | None -> kv id "after_cancel" "none");
  Mcp_wiring.elicitation_cancel registry "frm-c1";
  Mcp_wiring.elicitation_cancel registry "frm-missing";
  dump_session_log id "log" state;
  (* injected ask wins over form_state; injected reply wins *)
  let replies = ref [] in
  let registry2 =
    mk_registry ~version:"v-pure20b" ~form_state:state
      ~elicitation_ask:(fun _ -> Mcp.Answered [ ("x", Json.Number "1") ])
      ~elicitation_reply:(fun fid -> replies := !replies @ [ fid ])
      store [ ("srv", local_cfg [ "srv" ]) ]
  in
  (match Mcp_wiring.elicitation_ask_of registry2 with
   | Some ask -> dump_form_state id "injected_ask" (ask (form_req ()))
   | None -> kv id "injected_ask" "none");
  Mcp_wiring.elicitation_reply_of registry2 "frm-z9";
  str_list id "replies" !replies;
  (* neither ask nor form_state *)
  let registry3 =
    mk_registry ~version:"v-pure20c" store [ ("srv", local_cfg [ "srv" ]) ]
  in
  kvb id "noask" (Mcp_wiring.elicitation_ask_of registry3 = None);
  kvb id "nohandler" (Mcp_wiring.elicitation_handler registry3 = None);
  Mcp_wiring.elicitation_reply_of registry3 "frm-x";
  Mcp_wiring.elicitation_cancel registry3 "frm-x";
  kv id "noop_done" "yes";
  (* reply-only registry: still no ask *)
  let registry4 =
    mk_registry ~version:"v-pure20d"
      ~elicitation_reply:(fun fid -> replies := !replies @ [ "r4:" ^ fid ])
      store [ ("srv", local_cfg [ "srv" ]) ]
  in
  kvb id "reply_only_noask" (Mcp_wiring.elicitation_ask_of registry4 = None);
  Mcp_wiring.elicitation_reply_of registry4 "frm-y";
  str_list id "replies2" !replies

let pure21 () =
  reset_all ();
  let id = "pure21" in
  let store = fresh_store () in
  let web_int = Mcp_wiring.integration_id ~name:"web" ~url:"https://example.com/mcp" in
  let registry =
    mk_registry ~version:"v-pure21"
      ~identities:[ ("corp", oidc_info "Corp") ]
      store
      [
        ("web", remote_cfg "https://example.com/mcp");
        ("idweb", remote_cfg ~identity:"corp" "https://example.com/id");
        ("loc", local_cfg [ "srv" ]);
      ]
  in
  List.iter
    (fun name ->
      match Mcp_wiring.find registry name with
      | None -> kv id ("srv." ^ name) "none"
      | Some s ->
          kvopt id ("srv." ^ name ^ ".cred_integration")
            (Mcp_wiring.credentials_integration s);
          kvopt id ("srv." ^ name ^ ".identity")
            (Mcp_wiring.server_identity s))
    [ "web"; "idweb"; "loc" ];
  (match Mcp_wiring.latest_credential registry web_int with
   | None -> kv id "latest_empty" "none"
   | Some e -> dump_cred_entry id "latest_empty" e);
  let e1 =
    Credential.create store ~id:"cred_a" ~label:"first" ~integration_id:web_int
      (oauth_cred "tok-a")
  in
  let e2 =
    Credential.create store ~id:"cred_b" ~label:"second" ~integration_id:web_int
      (Credential.Key { key = "k2"; metadata = None })
  in
  let e3 =
    Credential.create store ~id:"cred_c" ~label:"third" ~activate:false
      ~integration_id:web_int (oauth_cred "tok-c")
  in
  ignore (e1, e2, e3);
  dump_cred_rows id "rows" store web_int;
  (match Mcp_wiring.latest_credential registry web_int with
   | None -> kv id "latest" "none"
   | Some e -> dump_cred_entry id "latest" e);
  ignore (Credential.activate store "cred_a");
  dump_cred_rows id "rows_after_activate" store web_int;
  (match Mcp_wiring.latest_credential registry web_int with
   | None -> kv id "latest2" "none"
   | Some e -> dump_cred_entry id "latest2" e);
  ignore (Credential.remove store "cred_a");
  (match Mcp_wiring.latest_credential registry web_int with
   | None -> kv id "latest3" "none"
   | Some e -> dump_cred_entry id "latest3" e)

let pure22 () =
  reset_all ();
  let id = "pure22" in
  let store = fresh_store () in
  let registry =
    mk_registry ~version:"v-pure22" ~workspace_id:"ws-1" store
      [
        ("loc", local_cfg ~cwd:"rel/dir" [ "srv"; "x" ]);
        ("locabs", local_cfg ~cwd:"/abs/dir" [ "srv" ]);
        ("lochome", local_cfg ~cwd:"~/sub" [ "srv" ]);
        ("loctilde", local_cfg ~cwd:"~" [ "srv" ]);
        ("locnone", local_cfg [ "srv" ]);
        ("web", remote_cfg "https://example.com/mcp");
      ]
  in
  List.iter
    (fun name ->
      match Mcp_wiring.find registry name with
      | None -> kv id ("srv." ^ name) "none"
      | Some s ->
          str_list id ("srv." ^ name ^ ".keys_none")
            (Mcp_wiring.saved_keys registry s None);
          str_list id ("srv." ^ name ^ ".keys_cred")
            (Mcp_wiring.saved_keys registry s (Some "cred_a")))
    [ "loc"; "locabs"; "lochome"; "loctilde"; "locnone"; "web" ];
  let registry2 =
    mk_registry ~version:"v-pure22b" store [ ("loc", local_cfg [ "srv" ]) ]
  in
  (match Mcp_wiring.find registry2 "loc" with
   | Some s ->
       str_list id "nows.keys" (Mcp_wiring.saved_keys registry2 s None)
   | None -> kv id "nows" "none")

let pure23 () =
  let id = "pure23" in
  (* Mcp pure helpers the wiring surface relies on *)
  let cases =
    [
      ("plain", "web", "search");
      ("dots", "my.srv", "do.thing");
      ("spaces", "my srv", "do thing");
      ("empty", "", "");
      ("unicode", "caf\xc3\xa9", "na\xc3\xafve");
      ("dash", "a-b", "c-d");
      ("slash", "a/b", "c/d");
    ]
  in
  list_lines id "case" cases (fun k (name, server, tool) ->
      kv id (k ^ ".name") name;
      kv id (k ^ ".normalized") (Mcp.normalized_name server);
      kv id (k ^ ".namespace") (Mcp.namespace server);
      kv id (k ^ ".tool_name") (Mcp.tool_name server tool));
  let req = Mcp.permission_request ~server:"web" ~tool:"search" ~input:(jparse {|{"q":"x"}|}) in
  kv id "perm.action" req.action;
  str_list id "perm.resources" req.resources;
  str_list id "perm.save" req.save;
  kvj id "perm.input" req.metadata_input;
  let lists =
    [
      ("empty", []);
      ( "one",
        [ { Mcp.name = "a"; status = Mcp.Connected; title = Some "T" } ] );
      ( "mixed",
        [
          { Mcp.name = "longname"; status = Mcp.Failed "boom"; title = None };
          { Mcp.name = "b"; status = Mcp.Needs_auth "x"; title = None };
          { Mcp.name = "mid"; status = Mcp.Pending; title = None };
          { Mcp.name = "z"; status = Mcp.Disabled; title = None };
        ] );
    ]
  in
  list_lines id "list" lists (fun k (name, servers) ->
      kv id (k ^ ".name") name;
      kv id (k ^ ".rendered") (Mcp.render_list servers))

(* ---------- config / create ---------- *)

let dump_decoded id key (cfg : Mcp.config) =
  (match cfg.timeout with
   | None -> kv id (key ^ ".timeout") "-"
   | Some t ->
       kvopti id (key ^ ".timeout.startup") t.startup;
       kvopti id (key ^ ".timeout.catalog") t.catalog;
       kvopti id (key ^ ".timeout.execution") t.execution);
  list_lines id (key ^ ".servers") cfg.servers (fun k (name, server) ->
      kv id (k ^ ".name") name;
      kvb id (k ^ ".disabled") (Mcp.server_disabled server);
      kvb id (k ^ ".codemode") (Mcp.server_codemode server);
      (match server with
       | Mcp.Local l ->
           kv id (k ^ ".kind") "local";
           str_list id (k ^ ".command") l.command;
           kvopt id (k ^ ".cwd") l.cwd;
           (match l.environment with
            | None -> kv id (k ^ ".env") "-"
            | Some pairs -> pair_list id (k ^ ".env") pairs);
           kvoptb id (k ^ ".disabled_opt") l.disabled;
           kvoptb id (k ^ ".codemode_opt") l.codemode;
           kvoptb id (k ^ ".pool") l.pool;
           kv id (k ^ ".protocol")
             (match l.protocol with
              | None -> "-"
              | Some p -> Mcp.protocol_to_string p);
           (match l.timeout with
            | None -> kv id (k ^ ".timeout") "-"
            | Some t ->
                kvopti id (k ^ ".timeout.startup") t.startup;
                kvopti id (k ^ ".timeout.catalog") t.catalog;
                kvopti id (k ^ ".timeout.execution") t.execution)
       | Mcp.Remote r ->
           kv id (k ^ ".kind") "remote";
           kv id (k ^ ".url") r.url;
           (match r.headers with
            | None -> kv id (k ^ ".headers") "-"
            | Some pairs -> pair_list id (k ^ ".headers") pairs);
           (match r.oauth with
            | Mcp.Oauth_default -> kv id (k ^ ".oauth") "default"
            | Mcp.Oauth_disabled -> kv id (k ^ ".oauth") "disabled"
            | Mcp.Oauth_config o ->
                kv id (k ^ ".oauth") "config";
                kvopt id (k ^ ".oauth.client_id") o.client_id;
                kvopt id (k ^ ".oauth.client_secret") o.client_secret;
                kvopt id (k ^ ".oauth.scope") o.scope;
                kvopti id (k ^ ".oauth.callback_port") o.callback_port;
                kvopt id (k ^ ".oauth.redirect_uri") o.redirect_uri;
                kvopt id (k ^ ".oauth.metadata_url") o.auth_server_metadata_url);
           kvopt id (k ^ ".identity") r.identity;
           kvoptb id (k ^ ".disabled_opt") r.disabled;
           kvoptb id (k ^ ".codemode_opt") r.codemode;
           kvoptb id (k ^ ".pool") r.pool;
           kv id (k ^ ".protocol")
             (match r.protocol with
              | None -> "-"
              | Some p -> Mcp.protocol_to_string p);
           (match r.timeout with
            | None -> kv id (k ^ ".timeout") "-"
            | Some t ->
                kvopti id (k ^ ".timeout.startup") t.startup;
                kvopti id (k ^ ".timeout.catalog") t.catalog;
                kvopti id (k ^ ".timeout.execution") t.execution)))

let cfg01 () =
  reset_all ();
  let id = "cfg01" in
  let store = fresh_store () in
  let config : Config.t =
    {
      extra =
        [
          ( "mcp",
            jparse
              {|{"servers":{
                "loc":{"type":"local","command":["srv","--x"],"cwd":"sub","environment":{"A":"1"}},
                "web":{"type":"remote","url":"https://example.com/mcp","headers":{"X-A":"1"}},
                "off":{"type":"local","command":["srv"],"disabled":true},
                "offr":{"type":"remote","url":"https://example.com/off","enabled":false}
              }}|} );
        ];
      policies = None;
    }
  in
  let registry =
    Mcp_wiring.of_config ~directory:"/home/tester" ~version:"v-cfg01"
      ~credentials:store config
  in
  dump_statuses id "statuses" registry;
  kv id "rendered" (Mcp_wiring.render_list registry);
  dump_find id "find_loc" registry "loc";
  dump_find id "find_missing" registry "missing";
  dump_decoded id "decoded" (Mcp.of_config config)

let cfg02 () =
  reset_all ();
  let id = "cfg02" in
  let store = fresh_store () in
  let config : Config.t =
    {
      extra =
        [
          ( "mcp",
            jparse
              {|{
                "timeout": 45000,
                "legacy":{"type":"local","command":["old"]},
                "clash":{"type":"local","command":["legacy-clash"]},
                "enabled_only":{"enabled":true},
                "servers":{
                  "clash":{"type":"remote","url":"https://example.com/clash"},
                  "native":{"type":"local","command":["new"]}
                }
              }|} );
        ];
      policies = None;
    }
  in
  dump_decoded id "decoded" (Mcp.of_config config);
  let registry =
    Mcp_wiring.of_config ~directory:"/home/tester" ~version:"v-cfg02"
      ~credentials:store config
  in
  dump_statuses id "statuses" registry;
  (* timeout object + non-object mcp value *)
  let config2 : Config.t =
    {
      extra =
        [
          ( "mcp",
            jparse
              {|{"timeout":{"startup":100,"catalog":0,"execution":-5},"servers":{}}|} );
        ];
      policies = None;
    }
  in
  dump_decoded id "decoded2" (Mcp.of_config config2);
  let config3 : Config.t = { extra = [ ("mcp", Json.String "nope") ]; policies = None } in
  dump_decoded id "decoded3" (Mcp.of_config config3);
  let config4 : Config.t = { extra = []; policies = None } in
  dump_decoded id "decoded4" (Mcp.of_config config4)

let cfg03 () =
  reset_all ();
  let id = "cfg03" in
  let store = fresh_store () in
  let stmt action resource effect message : Permission.managed_statement =
    { m_action = action; m_resource = resource; m_effect = effect; m_message = message }
  in
  let config : Config.t =
    {
      extra =
        [
          ( "mcp",
            jparse
              {|{"servers":{
                "keep":{"type":"local","command":["srv"]},
                "blocked":{"type":"local","command":["srv"]},
                "alsoblocked":{"type":"remote","url":"https://example.com/mcp"}
              }}|} );
        ];
      policies = None;
    }
  in
  let registry =
    Mcp_wiring.of_config ~directory:"/home/tester" ~version:"v-cfg03"
      ~credentials:store
      ~managed:[ stmt "mcp.use" "blocked" "deny" "no" ]
      config
  in
  dump_statuses id "exact" registry;
  let registry2 =
    Mcp_wiring.of_config ~directory:"/home/tester" ~version:"v-cfg03b"
      ~credentials:store
      ~managed:[ stmt "mcp.use" "also*" "deny" "no" ]
      config
  in
  dump_statuses id "wildcard" registry2;
  let registry3 =
    Mcp_wiring.of_config ~directory:"/home/tester" ~version:"v-cfg03c"
      ~credentials:store
      ~managed:
        [
          stmt "mcp.use" "blocked" "allow" "ok";
          stmt "other.action" "keep" "deny" "no";
        ]
      config
  in
  dump_statuses id "allow_other" registry3;
  kv id "decision_blocked"
    (Managed_policy.decision [ stmt "mcp.use" "blocked" "deny" "no" ] "mcp.use" "blocked");
  kvb id "denied_keep"
    (Managed_policy.denied [ stmt "mcp.use" "blocked" "deny" "no" ] "mcp.use" "keep")

let cfg04 () =
  let id = "cfg04" in
  let decoded =
    Mcp.decode_config
      (jparse
         {|{"servers":{
           "oauth_off":{"type":"remote","url":"https://example.com/a","oauth":false},
           "oauth_camel":{"type":"remote","url":"https://example.com/b","oauth":{"clientId":"camel","client_id":"snake","clientSecret":"cs","callbackPort":1234,"callback_port":9999,"redirectUri":"http://x/cb","scope":"read"}},
           "oauth_badport":{"type":"remote","url":"https://example.com/c","oauth":{"callback_port":70000}},
           "proto_legacy":{"type":"local","command":["s"],"protocol":"legacy"},
           "proto_2026":{"type":"local","command":["s"],"protocol":"2026-07-28"},
           "proto_bad":{"type":"local","command":["s"],"protocol":"weird"},
           "cmd_bad":{"type":"local","command":["s",3]},
           "cmd_missing":{"type":"local"},
           "url_missing":{"type":"remote"},
           "type_bad":{"type":"carrier-pigeon","command":["s"]},
           "not_object":"hello",
           "env_bad":{"type":"local","command":["s"],"environment":{"A":3}},
           "headers_bad":{"type":"remote","url":"https://example.com/d","headers":{"A":3}},
           "enabled_true":{"type":"local","command":["s"],"enabled":true},
           "disabled_wins":{"type":"local","command":["s"],"enabled":true,"disabled":true},
           "codemode_off":{"type":"local","command":["s"],"codemode":false},
           "executor":{"type":"local","command":["executor","mcp","run"]},
           "posthog":{"type":"remote","url":"https://mcp.posthog.com/mcp"},
           "timeout_bare":{"type":"local","command":["s"],"timeout":7000},
           "timeout_obj":{"type":"remote","url":"https://example.com/e","timeout":{"catalog":1234}},
           "pool_on":{"type":"local","command":["s"],"pool":true},
           "identity":{"type":"remote","url":"https://example.com/f","identity":"corp"}
         }}|})
  in
  dump_decoded id "decoded" decoded

let cfg05 () =
  reset_all ();
  let id = "cfg05" in
  let store = fresh_store () in
  let registry = mk_registry ~version:"v-cfg05" store [] in
  dump_statuses id "statuses" registry;
  kv id "rendered" (Mcp_wiring.render_list registry);
  kvi id "instructions" (List.length (Mcp_wiring.instructions registry));
  kvi id "guidance" (List.length (Mcp_wiring.guidance_summaries registry));
  kvi id "all_tools" (List.length (Mcp_wiring.all_tools registry));
  kvi id "definitions" (List.length (Mcp_wiring.definitions registry));
  kvi id "provider_tools" (List.length (Mcp_wiring.provider_tools registry));
  kvi id "auth_choices" (List.length (Mcp_wiring.auth_choices registry));
  kvi id "prompts" (List.length (Mcp_wiring.prompts registry));
  dump_catalog id "catalog" (Mcp_wiring.resource_catalog registry);
  kvi id "skills" (List.length (Mcp_wiring.skills registry));
  kv_result_u id "connect_one_missing" (Mcp_wiring.connect_one registry "nope");
  kv_result id "prompt_missing_server"
    (match Mcp_wiring.prompt registry ~server:"nope" ~name:"p" ~args:[] with
     | Ok _ -> Ok "some"
     | Error e -> Error e);
  kv_result id "resources_missing_server"
    (match Mcp_wiring.resources registry ~server:"nope" with
     | Ok _ -> Ok "ok"
     | Error e -> Error e)

let cfg06 () =
  reset_all ();
  let id = "cfg06" in
  let store = fresh_store () in
  let registry =
    mk_registry ~version:"v-cfg06" store
      [
        ("zeta", local_cfg [ "srv" ]);
        ("a", remote_cfg "https://example.com/mcp");
        ("mid-length", local_cfg ~disabled:true [ "srv" ]);
      ]
  in
  dump_statuses id "statuses" registry;
  kv id "rendered" (Mcp_wiring.render_list registry);
  dump_changed id "changed" registry;
  kvb id "started" registry.started

(* ---------- connect ---------- *)

let conn01 () =
  reset_all ();
  let id = "conn01" in
  let store = fresh_store () in
  Mcp.script_set_connect "loc1"
    [ local_ok ~title:"Local One" ~instructions:"Use echo wisely" () ];
  Mcp.script_set_tools "loc1"
    [ Ok [ mktool ~server:"loc1" ~description:"Echo" "echo"; mktool ~server:"loc1" "noop" ] ];
  Mcp.script_set_prompts "loc1"
    [ Ok [ mkprompt ~server:"loc1" ~description:"Greet" "greet" ] ];
  Mcp.script_set_skills "loc1"
    [ Ok [ mkskill_dynamic ~uri:"skill://loc1/hello/SKILL.md" ~name:"hello" ~desc:"Say hello" ] ];
  let registry =
    mk_registry ~version:"v-conn01" store [ ("loc1", local_cfg [ "srv"; "--x" ]) ]
  in
  kv_result_u id "connect" (Mcp_wiring.connect_one registry "loc1");
  dump_find id "server" registry "loc1";
  dump_statuses id "statuses" registry;
  kv id "rendered" (Mcp_wiring.render_list registry);
  pair_list id "instructions" (Mcp_wiring.instructions registry);
  dump_changed id "changed" registry;
  dump_local_logs id;
  dump_close id [ "loc1" ]

let conn02 () =
  reset_all ();
  let id = "conn02" in
  let store = fresh_store () in
  Mcp.script_set_connect "locleg"
    [ local_ok ~modern:false ~title:"Legacy" ~caps:[] () ];
  Mcp.script_set_tools "locleg" [ Ok [ mktool ~server:"locleg" "old" ] ];
  Mcp.script_set_prompts "locleg" [ Ok [] ];
  Mcp.script_set_skills "locleg" [ Ok [] ];
  let registry =
    mk_registry ~version:"v-conn02" store
      [ ("locleg", local_cfg ~protocol:Mcp.Legacy [ "srv" ]) ]
  in
  kv_result_u id "connect" (Mcp_wiring.connect_one registry "locleg");
  dump_find id "server" registry "locleg";
  dump_local_logs id

let conn03 () =
  reset_all ();
  let id = "conn03" in
  let store = fresh_store () in
  let fails =
    [
      ("spawn", { Mcp.message = "spawn failed: ENOENT"; refusal = None });
      ("proto", { Mcp.message = "protocol error"; refusal = Some Mcp.Refusal_answered });
      ("missing", { Mcp.message = "server gone"; refusal = Some Mcp.Refusal_missing });
      ("repeats", { Mcp.message = "keeps failing"; refusal = Some Mcp.Refusal_repeats });
      ("timeout", { Mcp.message = "startup timed out"; refusal = None });
    ]
  in
  list_lines id "case" fails (fun k (name, err) ->
      kv id (k ^ ".name") name;
      let sname = "fail_" ^ name in
      Mcp.script_set_connect sname [ Mcp.SConnect_fail err ];
      let registry =
        mk_registry ~version:("v-conn03-" ^ name) store
          [ (sname, local_cfg [ "srv" ]) ]
      in
      kv_result_u id (k ^ ".connect") (Mcp_wiring.connect_one registry sname);
      dump_find id (k ^ ".server") registry sname);
  dump_local_logs id;
  dump_close id [ "fail_spawn"; "fail_proto"; "fail_missing" ]

let conn04 () =
  reset_all ();
  let id = "conn04" in
  let store = fresh_store () in
  Mcp.script_set_connect "toolerr" [ local_ok () ];
  Mcp.script_set_tools "toolerr" [ Error "tools/list exploded" ];
  let registry =
    mk_registry ~version:"v-conn04" store [ ("toolerr", local_cfg [ "srv" ]) ]
  in
  kv_result_u id "connect" (Mcp_wiring.connect_one registry "toolerr");
  dump_find id "server" registry "toolerr";
  dump_local_logs id;
  dump_close id [ "toolerr" ]

let conn05 () =
  reset_all ();
  let id = "conn05" in
  let store = fresh_store () in
  Mcp.script_set_connect "caterr" [ local_ok () ];
  Mcp.script_set_tools "caterr" [ Ok [ mktool ~server:"caterr" "echo" ] ];
  Mcp.script_set_prompts "caterr" [ Error "prompts unavailable" ];
  Mcp.script_set_skills "caterr" [ Error "skills unavailable" ];
  let registry =
    mk_registry ~version:"v-conn05" store [ ("caterr", local_cfg [ "srv" ]) ]
  in
  kv_result_u id "connect" (Mcp_wiring.connect_one registry "caterr");
  dump_find id "server" registry "caterr";
  dump_changed id "changed" registry;
  dump_local_logs id

let conn06 () =
  reset_all ();
  let id = "conn06" in
  let store = fresh_store () in
  script_remote_connect_ok "anon" ~title:"Anon Remote"
    [ mktool ~server:"anon" "ping" ];
  let registry =
    mk_registry ~version:"v-conn06" store
      [ ("anon", remote_cfg ~oauth:Mcp.Oauth_disabled "https://example.com/anon") ]
  in
  kv_result_u id "connect" (Mcp_wiring.connect_one registry "anon");
  dump_find id "server" registry "anon";
  dump_remote_logs id;
  dump_close id [ "anon" ]

let conn07 () =
  reset_all ();
  let id = "conn07" in
  let store = fresh_store () in
  Mcp_remote.script_set_connect "needauth"
    [
      Mcp_remote.RConnect_unauthorized
        {
          challenge =
            {
              resource_metadata_url =
                Some "https://example.com/.well-known/oauth-protected-resource/mcp";
              scope = Some "mcp:read";
            };
          modern = true;
          title = None;
          instructions = None;
          caps = full_caps;
        };
    ];
  let registry =
    mk_registry ~version:"v-conn07" store
      [ ("needauth", remote_cfg "https://example.com/needauth") ]
  in
  kv_result_u id "connect" (Mcp_wiring.connect_one registry "needauth");
  dump_find id "server" registry "needauth";
  kv id "rendered" (Mcp_wiring.render_list registry);
  dump_cred_rows id "rows"
    store
    (Mcp_wiring.integration_id ~name:"needauth" ~url:"https://example.com/needauth");
  dump_remote_logs id

let conn08 () =
  reset_all ();
  let id = "conn08" in
  let store = fresh_store () in
  let intid =
    Mcp_wiring.integration_id ~name:"keyweb" ~url:"https://example.com/key"
  in
  ignore
    (Credential.create store ~id:"cred_key" ~label:"keyrow" ~integration_id:intid
       (Credential.Key { key = "sk-123"; metadata = None }));
  script_remote_connect_ok "keyweb" [ mktool ~server:"keyweb" "ping" ];
  let registry =
    mk_registry ~version:"v-conn08" store
      [ ("keyweb", remote_cfg "https://example.com/key") ]
  in
  kv_result_u id "connect" (Mcp_wiring.connect_one registry "keyweb");
  dump_find id "server" registry "keyweb";
  dump_remote_logs id

let conn09 () =
  reset_all ();
  let id = "conn09" in
  let store = fresh_store () in
  let url = "https://example.com/oauth" in
  let intid = Mcp_wiring.integration_id ~name:"oauthweb" ~url in
  ignore
    (Credential.create store ~id:"cred_o1" ~label:"oauth" ~integration_id:intid
       (oauth_cred "tok-good"));
  script_remote_connect_ok "oauthweb" ~title:"OAuth Web"
    [ mktool ~server:"oauthweb" "ping" ];
  let registry =
    mk_registry ~version:"v-conn09" store [ ("oauthweb", remote_cfg url) ]
  in
  kv_result_u id "connect" (Mcp_wiring.connect_one registry "oauthweb");
  dump_find id "server" registry "oauthweb";
  dump_remote_logs id;
  (* unauthorized with a refresh-less OAuth credential signs out *)
  let unauth : Mcp_remote.script_connect =
    Mcp_remote.RConnect_unauthorized
      {
        challenge = { resource_metadata_url = None; scope = None };
        modern = true;
        title = None;
        instructions = None;
        caps = full_caps;
      }
  in
  (* the sign-out publishes a credential switch; the watcher
     reconnects once more into needs_auth *)
  Mcp_remote.script_set_connect "oauthweb" [ unauth; unauth ];
  kv_result_u id "reconnect" (Mcp_wiring.connect_one registry "oauthweb");
  kvb id "watcher_settled"
    (poll_until (fun () ->
         List.length (Mcp_remote.script_connect_log ()) >= 3
         && status_is registry "oauthweb" "needs_auth"));
  dump_find id "server2" registry "oauthweb";
  dump_cred_rows id "rows" store intid;
  dump_remote_logs id

let refresh_recorder responses =
  let requests = ref [] in
  let queue = ref responses in
  let send (req : Oauth_refresh.token_request) =
    requests := !requests @ [ req ];
    match !queue with
    | r :: rest ->
        queue := rest;
        r
    | [] -> Error "no scripted refresh response"
  in
  (send, requests)

let dump_refresh id key requests =
  list_lines id key !requests (fun k (r : Oauth_refresh.token_request) ->
      kv id (k ^ ".url") r.url;
      kv id (k ^ ".content_type") r.content_type;
      kv id (k ^ ".body") r.body)

let conn10 () =
  reset_all ();
  let id = "conn10" in
  let store = fresh_store () in
  let url = "https://example.com/refresh" in
  let intid = Mcp_wiring.integration_id ~name:"refweb" ~url in
  ignore
    (Credential.create store ~id:"cred_r1" ~label:"ref" ~integration_id:intid
       (oauth_cred ~refresh:"rt-old" ~expires:4102444800000
          ~metadata:
            (oauth_meta ~client_id:"cid-1"
               ~auth_server:"https://auth.example.com" ~resource:url
               ~scopes:[ "old" ] ())
          "tok-old"));
  let send, requests =
    refresh_recorder
      [
        Ok
          ( 200,
            {|{"access_token":"tok-new","refresh_token":"rt-new","expires_in":3600,"scope":"mcp:read mcp:write"}|} );
      ]
  in
  Mcp_remote.script_set_connect "refweb"
    [
      Mcp_remote.RConnect_unauthorized
        {
          challenge = { resource_metadata_url = None; scope = Some "mcp:read" };
          modern = true;
          title = Some "Ref Web";
          instructions = None;
          caps = full_caps;
        };
    ];
  Mcp_remote.script_set_tools "refweb" [ Ok [ mktool ~server:"refweb" "ping" ] ];
  Mcp_remote.script_set_prompts "refweb" [ Ok [] ];
  Mcp_remote.script_set_skills "refweb" [ Ok [] ];
  let registry =
    mk_registry ~version:"v-conn10" ~refresh_send:send store
      [ ("refweb", remote_cfg url) ]
  in
  kv_result_u id "connect" (Mcp_wiring.connect_one registry "refweb");
  dump_find id "server" registry "refweb";
  dump_refresh id "refresh" requests;
  dump_cred_rows id "rows" store intid;
  dump_remote_logs id

let conn11 () =
  reset_all ();
  let id = "conn11" in
  let store = fresh_store () in
  let url = "https://example.com/ahead" in
  let intid = Mcp_wiring.integration_id ~name:"aheadweb" ~url in
  ignore
    (Credential.create store ~id:"cred_a1" ~label:"ahead" ~integration_id:intid
       (oauth_cred ~refresh:"rt-a" ~expires:1000
          ~metadata:
            (oauth_meta ~client_id:"cid-a"
               ~auth_server:"https://auth.example.com" ())
          "tok-stale"));
  let send, requests =
    refresh_recorder
      [ Ok (200, {|{"access_token":"tok-fresh","refresh_token":"rt-b"}|}) ]
  in
  script_remote_connect_ok "aheadweb" [ mktool ~server:"aheadweb" "ping" ];
  let registry =
    mk_registry ~version:"v-conn11" ~refresh_send:send store
      [ ("aheadweb", remote_cfg url) ]
  in
  kv_result_u id "connect" (Mcp_wiring.connect_one registry "aheadweb");
  dump_find id "server" registry "aheadweb";
  dump_refresh id "refresh" requests;
  dump_cred_rows id "rows" store intid;
  dump_remote_logs id

let conn12 () =
  reset_all ();
  let id = "conn12" in
  let store = fresh_store () in
  let url = "https://example.com/aheadfail" in
  let intid = Mcp_wiring.integration_id ~name:"afweb" ~url in
  ignore
    (Credential.create store ~id:"cred_af" ~label:"af" ~integration_id:intid
       (oauth_cred ~refresh:"rt-a" ~expires:1000
          ~metadata:
            (oauth_meta ~client_id:"cid-a"
               ~auth_server:"https://auth.example.com" ())
          "tok-stale"));
  let send, requests = refresh_recorder [ Error "network down" ] in
  script_remote_connect_ok "afweb" [ mktool ~server:"afweb" "ping" ];
  let registry =
    mk_registry ~version:"v-conn12" ~refresh_send:send store
      [ ("afweb", remote_cfg url) ]
  in
  kv_result_u id "connect" (Mcp_wiring.connect_one registry "afweb");
  dump_find id "server" registry "afweb";
  dump_refresh id "refresh" requests;
  dump_cred_rows id "rows" store intid;
  dump_remote_logs id;
  (* expiring but no discovery saved: no refresh attempt *)
  let store2 = fresh_store () in
  let url2 = "https://example.com/nodisc" in
  let intid2 = Mcp_wiring.integration_id ~name:"ndweb" ~url:url2 in
  ignore
    (Credential.create store2 ~id:"cred_nd" ~label:"nd" ~integration_id:intid2
       (oauth_cred ~refresh:"rt-a" ~expires:1000 "tok-stale"));
  let send2, requests2 = refresh_recorder [] in
  script_remote_connect_ok "ndweb" [ mktool ~server:"ndweb" "ping" ];
  let registry2 =
    mk_registry ~version:"v-conn12b" ~refresh_send:send2 store2
      [ ("ndweb", remote_cfg url2) ]
  in
  kv_result_u id "connect2" (Mcp_wiring.connect_one registry2 "ndweb");
  dump_refresh id "refresh2" requests2;
  dump_remote_logs id

let conn13 () =
  reset_all ();
  let id = "conn13" in
  let run name url responses =
    let store = fresh_store () in
    let intid = Mcp_wiring.integration_id ~name ~url in
    ignore
      (Credential.create store ~id:("cred_" ^ name) ~label:"x"
         ~integration_id:intid
         (oauth_cred ~refresh:"rt-a" ~expires:4102444800000
            ~metadata:
              (oauth_meta ~client_id:"cid"
                 ~auth_server:"https://auth.example.com" ())
            "tok-a"));
    let send, requests = refresh_recorder responses in
    let unauth : Mcp_remote.script_connect =
      Mcp_remote.RConnect_unauthorized
        {
          challenge = { resource_metadata_url = None; scope = None };
          modern = true;
          title = None;
          instructions = None;
          caps = full_caps;
        }
    in
    Mcp_remote.script_set_connect name [ unauth; unauth ];
    let registry =
      mk_registry ~version:("v-conn13-" ^ name) ~refresh_send:send store
        [ (name, remote_cfg url) ]
    in
    kv_result_u id (name ^ ".connect") (Mcp_wiring.connect_one registry name);
    (* a sign-out (rejweb) triggers one watcher reconnect *)
    kvb id (name ^ ".settled")
      (poll_until (fun () ->
           status_is registry name "needs_auth"
           && (name <> "rejweb"
              || List.length (Mcp_remote.script_connect_log ()) >= 2)));
    dump_find id (name ^ ".server") registry name;
    dump_refresh id (name ^ ".refresh") requests;
    dump_cred_rows id (name ^ ".rows") store intid
  in
  run "rejweb" "https://example.com/rej" [ Error "invalid_grant" ];
  run "httpweb" "https://example.com/http"
    [ Ok (400, {|{"error":"invalid_grant"}|}) ];
  run "transweb" "https://example.com/trans" [ Error "net down" ];
  run "badjsonweb" "https://example.com/badjson" [ Ok (200, "not json") ];
  dump_remote_logs id

let conn14 () =
  reset_all ();
  let id = "conn14" in
  let store = fresh_store () in
  Mcp_remote.script_set_connect "httpfail"
    [
      Mcp_remote.RConnect_fail
        {
          error = Mcp_remote.Http { status = 503; message = "maintenance" };
          refusal = Some Mcp.Refusal_answered;
        };
    ];
  Mcp_remote.script_set_connect "transfail"
    [
      Mcp_remote.RConnect_fail
        { error = Mcp_remote.Transport "dns failed"; refusal = None };
    ];
  Mcp_remote.script_set_connect "gonefail"
    [
      Mcp_remote.RConnect_fail
        {
          error = Mcp_remote.Rpc_code { code = -32000; message = "gone" };
          refusal = Some Mcp.Refusal_missing;
        };
    ];
  let registry =
    mk_registry ~version:"v-conn14" store
      [
        ("httpfail", remote_cfg ~pool:false "https://example.com/httpfail");
        ("transfail", remote_cfg ~pool:false "https://example.com/transfail");
        ("gonefail", remote_cfg ~pool:false "https://example.com/gonefail");
      ]
  in
  dump_status_list id "statuses" (Mcp_wiring.connect_all registry);
  dump_find id "httpfail" registry "httpfail";
  dump_find id "transfail" registry "transfail";
  dump_find id "gonefail" registry "gonefail";
  dump_remote_logs id

let conn15 () =
  reset_all ();
  let id = "conn15" in
  let store = fresh_store () in
  let registry =
    mk_registry ~version:"v-conn15" store
      [ ("off", local_cfg ~disabled:true [ "srv" ]) ]
  in
  kv_result_u id "missing" (Mcp_wiring.connect_one registry "ghost");
  kv_result_u id "disabled" (Mcp_wiring.connect_one registry "off");
  dump_find id "server" registry "off";
  dump_local_logs id;
  dump_close id [ "off" ]

let conn16 () =
  reset_all ();
  let id = "conn16" in
  let store = fresh_store () in
  (* cold-start retry: fail, not due, advance clock, revive *)
  Mcp.script_set_connect "revive"
    [
      Mcp.SConnect_fail { message = "down"; refusal = None };
      local_ok ();
    ];
  Mcp.script_set_tools "revive" [ Ok [ mktool ~server:"revive" "echo" ] ];
  Mcp.script_set_prompts "revive" [ Ok [] ];
  Mcp.script_set_skills "revive" [ Ok [] ];
  let registry =
    mk_registry ~version:"v-conn16" store [ ("revive", local_cfg [ "srv" ]) ]
  in
  kv_result_u id "first" (Mcp_wiring.connect_one registry "revive");
  dump_find id "after_fail" registry "revive";
  (match Mcp_wiring.find registry "revive" with
   | Some s -> Mcp_wiring.ensure_ready registry s
   | None -> ());
  dump_find id "not_due" registry "revive";
  Sqlite_store.script_set_now 1700000002000;
  (match Mcp_wiring.find registry "revive" with
   | Some s -> Mcp_wiring.ensure_ready registry s
   | None -> ());
  dump_find id "revived" registry "revive";
  dump_local_logs id;
  Sqlite_store.script_set_now 1700000000000;
  (* ensure_ready on a never-connected pending server: no-op *)
  let registry2 =
    mk_registry ~version:"v-conn16b" store [ ("pend", local_cfg [ "srv" ]) ]
  in
  (match Mcp_wiring.find registry2 "pend" with
   | Some s -> Mcp_wiring.ensure_ready registry2 s
   | None -> ());
  dump_find id "pending" registry2 "pend";
  (* needs_auth ensure_ready reauthenticates when a credential appeared *)
  let store3 = fresh_store () in
  let url3 = "https://example.com/reauth" in
  let intid3 = Mcp_wiring.integration_id ~name:"reauthweb" ~url:url3 in
  Mcp_remote.script_set_connect "reauthweb"
    [
      Mcp_remote.RConnect_unauthorized
        {
          challenge = { resource_metadata_url = None; scope = None };
          modern = true;
          title = None;
          instructions = None;
          caps = full_caps;
        };
      remote_ok ();
    ];
  Mcp_remote.script_set_tools "reauthweb" [ Ok [ mktool ~server:"reauthweb" "ping" ] ];
  Mcp_remote.script_set_prompts "reauthweb" [ Ok [] ];
  Mcp_remote.script_set_skills "reauthweb" [ Ok [] ];
  let registry3 =
    mk_registry ~version:"v-conn16c" store3 [ ("reauthweb", remote_cfg url3) ]
  in
  kv_result_u id "reauth_first" (Mcp_wiring.connect_one registry3 "reauthweb");
  dump_find id "reauth_needs" registry3 "reauthweb";
  registry3.started <- false;
  ignore
    (Credential.create store3 ~id:"cred_re" ~label:"re" ~integration_id:intid3
       (oauth_cred "tok-re"));
  (match Mcp_wiring.find registry3 "reauthweb" with
   | Some s -> Mcp_wiring.ensure_ready registry3 s
   | None -> ());
  dump_find id "reauth_done" registry3 "reauthweb";
  dump_remote_logs id

let conn17 () =
  reset_all ();
  let id = "conn17" in
  let store = fresh_store () in
  Mcp.script_set_connect "startup"
    [
      Mcp.SConnect_fail { message = "down"; refusal = None };
      local_ok ();
    ];
  Mcp.script_set_tools "startup" [ Ok [ mktool ~server:"startup" "echo" ] ];
  Mcp.script_set_prompts "startup" [ Ok [] ];
  Mcp.script_set_skills "startup" [ Ok [] ];
  let registry =
    mk_registry ~version:"v-conn17" store [ ("startup", local_cfg [ "srv" ]) ]
  in
  kv_result_u id "first" (Mcp_wiring.connect_one registry "startup");
  Mcp_wiring.await_startup registry;
  dump_find id "not_due" registry "startup";
  Sqlite_store.script_set_now 1700000005000;
  Mcp_wiring.await_startup registry;
  kvb id "revived" (poll_until (fun () -> status_is registry "startup" "connected"));
  dump_find id "after" registry "startup";
  dump_local_logs id;
  Sqlite_store.script_set_now 1700000000000

let conn18 () =
  reset_all ();
  let id = "conn18" in
  let store = fresh_store () in
  script_local_connect_ok "mixloc" [ mktool ~server:"mixloc" "echo" ];
  Mcp.script_set_connect "mixfail"
    [ Mcp.SConnect_fail { message = "nope"; refusal = None } ];
  Mcp_remote.script_set_connect "mixauth"
    [
      Mcp_remote.RConnect_unauthorized
        {
          challenge = { resource_metadata_url = None; scope = None };
          modern = true;
          title = None;
          instructions = None;
          caps = full_caps;
        };
    ];
  script_remote_connect_ok "mixweb" [ mktool ~server:"mixweb" "ping" ];
  let registry =
    mk_registry ~version:"v-conn18" store
      [
        ("mixloc", local_cfg [ "srv" ]);
        ("mixfail", local_cfg [ "srv" ]);
        ("mixauth", remote_cfg "https://example.com/mixauth");
        ("mixoff", local_cfg ~disabled:true [ "srv" ]);
        ("mixweb", remote_cfg ~oauth:Mcp.Oauth_disabled "https://example.com/mixweb");
      ]
  in
  dump_status_list id "statuses" (Mcp_wiring.connect_all registry);
  kv id "rendered" (Mcp_wiring.render_list registry);
  dump_changed id "changed" registry;
  dump_local_logs id;
  dump_remote_logs id

let conn19 () =
  reset_all ();
  let id = "conn19" in
  let store = fresh_store () in
  Mcp.script_set_connect "disloc"
    [ local_ok ~instructions:"stay" () ];
  Mcp.script_set_tools "disloc" [ Ok [ mktool ~server:"disloc" "echo" ] ];
  Mcp.script_set_prompts "disloc" [ Ok [ mkprompt ~server:"disloc" "greet" ] ];
  Mcp.script_set_skills "disloc" [ Ok [] ];
  script_remote_connect_ok "disweb" [ mktool ~server:"disweb" "ping" ];
  let registry =
    mk_registry ~version:"v-conn19" store
      [
        ("disloc", local_cfg [ "srv" ]);
        ("disweb", remote_cfg ~oauth:Mcp.Oauth_disabled "https://example.com/disweb");
      ]
  in
  ignore (Mcp_wiring.connect_all registry);
  (match Mcp_wiring.find registry "disloc" with
   | Some s -> Mcp_wiring.disconnect s
   | None -> ());
  dump_find id "after_disconnect" registry "disloc";
  dump_tools id "all_tools" (Mcp_wiring.all_tools registry);
  (match Mcp_wiring.find registry "disloc" with
   | Some s -> Mcp_wiring.disconnect s
   | None -> ());
  dump_close id [ "disloc"; "disweb" ];
  Mcp_wiring.close_all registry;
  dump_close id [ "disloc"; "disweb" ];
  dump_statuses id "statuses" registry;
  Mcp_wiring.close_all registry;
  dump_close id [ "disloc"; "disweb" ]

let conn20 () =
  reset_all ();
  let id = "conn20" in
  let store = fresh_store () in
  Mcp.script_set_connect "chg" [ local_ok () ];
  Mcp.script_set_tools "chg"
    [
      Ok [ mktool ~server:"chg" "echo" ];
      Ok [ mktool ~server:"chg" "echo"; mktool ~server:"chg" "extra" ];
    ];
  Mcp.script_set_prompts "chg"
    [
      Ok [ mkprompt ~server:"chg" "greet" ];
      Ok [ mkprompt ~server:"chg" "greet"; mkprompt ~server:"chg" "bye" ];
    ];
  Mcp.script_set_skills "chg"
    [
      Ok [];
      Ok [ mkskill_dynamic ~uri:"skill://chg/new/SKILL.md" ~name:"new" ~desc:"New skill" ];
    ];
  let registry =
    mk_registry ~version:"v-conn20" store [ ("chg", local_cfg [ "srv" ]) ]
  in
  kv_result_u id "connect" (Mcp_wiring.connect_one registry "chg");
  dump_find id "initial" registry "chg";
  Mcp.script_fire_tools_changed "chg";
  dump_find id "after_tools_changed" registry "chg";
  Mcp.script_fire_prompts_changed "chg";
  dump_find id "after_prompts_changed" registry "chg";
  dump_prompts id "prompts" (Mcp_wiring.prompts registry);
  dump_find id "after_prompts_read" registry "chg";
  Mcp.script_fire_resources_changed "chg";
  dump_find id "after_resources_changed" registry "chg";
  dump_changed id "changed" registry;
  dump_local_logs id

let conn21 () =
  reset_all ();
  let id = "conn21" in
  let store = fresh_store () in
  Mcp.script_set_connect "stale" [ local_ok () ];
  Mcp.script_set_tools "stale"
    [ Ok [ mktool ~server:"stale" "echo" ]; Error "relist failed" ];
  Mcp.script_set_prompts "stale"
    [ Ok [ mkprompt ~server:"stale" "greet" ]; Error "relist failed" ];
  Mcp.script_set_skills "stale" [ Ok [] ];
  let registry =
    mk_registry ~version:"v-conn21" store [ ("stale", local_cfg [ "srv" ]) ]
  in
  kv_result_u id "connect" (Mcp_wiring.connect_one registry "stale");
  Mcp.script_fire_tools_changed "stale";
  dump_find id "after_tools_fail" registry "stale";
  Mcp.script_fire_prompts_changed "stale";
  dump_prompts id "prompts" (Mcp_wiring.prompts registry);
  dump_find id "after_prompts_fail" registry "stale";
  dump_changed id "changed" registry;
  dump_local_logs id

let conn22 () =
  reset_all ();
  let id = "conn22" in
  let store = fresh_store () in
  (* retained server: backoff 1s, revive keeps retained tools on failure *)
  Mcp.script_set_connect "ret"
    [
      local_ok ();
      Mcp.SConnect_fail { message = "down again"; refusal = None };
      local_ok ();
    ];
  Mcp.script_set_tools "ret"
    [ Ok [ mktool ~server:"ret" "echo" ]; Ok [ mktool ~server:"ret" "echo2" ] ];
  Mcp.script_set_prompts "ret" [ Ok []; Ok [] ];
  Mcp.script_set_skills "ret" [ Ok []; Ok [] ];
  let registry =
    mk_registry ~version:"v-conn22" store [ ("ret", local_cfg [ "srv" ]) ]
  in
  kv_result_u id "first" (Mcp_wiring.connect_one registry "ret");
  kv_result_u id "second" (Mcp_wiring.connect_one registry "ret");
  dump_find id "after_fail" registry "ret";
  Sqlite_store.script_set_now 1700000001000;
  (match Mcp_wiring.find registry "ret" with
   | Some s -> Mcp_wiring.ensure_ready registry s
   | None -> ());
  dump_find id "revived" registry "ret";
  dump_local_logs id;
  dump_close id [ "ret" ];
  Sqlite_store.script_set_now 1700000000000

let conn23 () =
  reset_all ();
  let id = "conn23" in
  let store = fresh_store () in
  (* remote tools_list needs_auth after a good handshake *)
  Mcp_remote.script_set_connect "tlna" [ remote_ok () ];
  Mcp_remote.script_set_tools "tlna"
    [
      Error
        (Mcp_remote.Needs_auth
           {
             server = "tlna";
             message = "token expired";
             challenge = { resource_metadata_url = None; scope = None };
           });
    ];
  let registry =
    mk_registry ~version:"v-conn23" store
      [ ("tlna", remote_cfg ~pool:false "https://example.com/tlna") ]
  in
  kv_result_u id "connect" (Mcp_wiring.connect_one registry "tlna");
  dump_find id "server" registry "tlna";
  dump_remote_logs id;
  dump_close id [ "tlna" ];
  (* reconnect replaces the client *)
  script_local_connect_ok "twice" [ mktool ~server:"twice" "echo" ];
  Mcp.script_set_connect "twice" [ local_ok (); local_ok () ];
  Mcp.script_set_tools "twice"
    [ Ok [ mktool ~server:"twice" "echo" ]; Ok [ mktool ~server:"twice" "echo2" ] ];
  Mcp.script_set_prompts "twice" [ Ok []; Ok [] ];
  Mcp.script_set_skills "twice" [ Ok []; Ok [] ];
  let registry2 =
    mk_registry ~version:"v-conn23b" store [ ("twice", local_cfg [ "srv" ]) ]
  in
  kv_result_u id "twice1" (Mcp_wiring.connect_one registry2 "twice");
  kv_result_u id "twice2" (Mcp_wiring.connect_one registry2 "twice");
  dump_find id "twice_server" registry2 "twice";
  dump_close id [ "twice" ]

let conn24 () =
  reset_all ();
  let id = "conn24" in
  let token_ref = ref (Ok "id-token") in
  let service : Identity.service =
    {
      get = (fun _ -> Some (oidc_info "Corp SSO"));
      token = (fun _ -> !token_ref);
      headers = (fun h -> Ok h);
    }
  in
  let store = fresh_store () in
  script_remote_connect_ok "idweb" [ mktool ~server:"idweb" "ping" ];
  let registry =
    mk_registry ~version:"v-conn24" ~identity_service:service
      ~identities:[ ("corp", oidc_info "Corp SSO") ]
      store
      [ ("idweb", remote_cfg ~identity:"corp" "https://example.com/idweb") ]
  in
  kv_result_u id "connect" (Mcp_wiring.connect_one registry "idweb");
  dump_find id "server" registry "idweb";
  dump_remote_logs id;
  (* unauthorized: identity token refused wording in op log *)
  Mcp_remote.script_set_connect "idweb"
    [
      Mcp_remote.RConnect_unauthorized
        {
          challenge = { resource_metadata_url = None; scope = None };
          modern = true;
          title = None;
          instructions = None;
          caps = full_caps;
        };
    ];
  kv_result_u id "unauth" (Mcp_wiring.connect_one registry "idweb");
  dump_find id "server2" registry "idweb";
  (* token error path *)
  token_ref :=
    Error
      (Identity.Token_error { identity = "corp"; name = "Corp SSO"; detail = "locked" });
  Mcp_remote.script_set_connect "idweb"
    [
      Mcp_remote.RConnect_unauthorized
        {
          challenge = { resource_metadata_url = None; scope = None };
          modern = true;
          title = None;
          instructions = None;
          caps = full_caps;
        };
    ];
  kv_result_u id "unauth2" (Mcp_wiring.connect_one registry "idweb");
  dump_remote_logs id;
  (* identity server without a service: falls back to integration provider *)
  let store2 = fresh_store () in
  script_remote_connect_ok "idweb2" [ mktool ~server:"idweb2" "ping" ];
  let registry2 =
    mk_registry ~version:"v-conn24b"
      ~identities:[ ("corp", oidc_info "Corp SSO") ]
      store2
      [ ("idweb2", remote_cfg ~identity:"corp" "https://example.com/idweb2") ]
  in
  kv_result_u id "noservice" (Mcp_wiring.connect_one registry2 "idweb2");
  dump_find id "server3" registry2 "idweb2";
  dump_remote_logs id

let conn25 () =
  reset_all ();
  let id = "conn25" in
  let store = fresh_store () in
  Mcp.script_set_connect "cmoff" [ local_ok () ];
  Mcp.script_set_tools "cmoff" [ Ok [ mktool ~server:"cmoff" "echo" ] ];
  Mcp.script_set_prompts "cmoff" [ Ok [] ];
  Mcp.script_set_skills "cmoff" [ Ok [] ];
  Mcp.script_set_connect "tocustom" [ local_ok () ];
  Mcp.script_set_tools "tocustom" [ Ok [ mktool ~server:"tocustom" "echo" ] ];
  Mcp.script_set_prompts "tocustom" [ Ok [] ];
  Mcp.script_set_skills "tocustom" [ Ok [] ];
  let registry =
    mk_registry ~version:"v-conn25"
      ~global_timeout:(timeout3 ~catalog:7777 ())
      store
      [
        ("cmoff", local_cfg ~codemode:false [ "srv" ]);
        ("tocustom", local_cfg ~timeout:(timeout3 ~catalog:1234 ()) [ "srv" ]);
      ]
  in
  ignore (Mcp_wiring.connect_all registry);
  dump_local_logs id;
  dump_find id "cmoff" registry "cmoff"

(* ---------- pooling ---------- *)

let pool01 () =
  reset_all ();
  let id = "pool01" in
  let url = "https://example.com/pool01" in
  script_remote_connect_ok "pa" ~title:"Pooled" ~instructions:"shared"
    [ mktool ~server:"pa" "ping" ];
  let store_a = fresh_store () in
  let store_b = fresh_store () in
  let reg_a =
    mk_registry ~version:"v-pool01" store_a [ ("pa", remote_cfg url) ]
  in
  let reg_b =
    mk_registry ~version:"v-pool01" store_b [ ("pb", remote_cfg url) ]
  in
  kv_result_u id "a_connect" (Mcp_wiring.connect_one reg_a "pa");
  kv_result_u id "b_connect" (Mcp_wiring.connect_one reg_b "pb");
  dump_find id "a" reg_a "pa";
  dump_find id "b" reg_b "pb";
  dump_changed id "b_changed" reg_b;
  dump_remote_logs id;
  dump_close id [ "pa"; "pb" ]

let pool02 () =
  reset_all ();
  let id = "pool02" in
  let url = "https://example.com/pool02" in
  script_remote_connect_ok "qa" [ mktool ~server:"qa" "ping" ];
  let reg_a =
    mk_registry ~version:"v-pool02" (fresh_store ()) [ ("qa", remote_cfg url) ]
  in
  let reg_b =
    mk_registry ~version:"v-pool02" (fresh_store ()) [ ("qb", remote_cfg url) ]
  in
  ignore (Mcp_wiring.connect_one reg_a "qa");
  ignore (Mcp_wiring.connect_one reg_b "qb");
  (match Mcp_wiring.find reg_a "qa" with
   | Some s -> Mcp_wiring.disconnect s
   | None -> ());
  dump_find id "a_after" reg_a "qa";
  dump_find id "b_after" reg_b "qb";
  dump_close id [ "qa"; "qb" ];
  (match Mcp_wiring.find reg_b "qb" with
   | Some s -> Mcp_wiring.disconnect s
   | None -> ());
  dump_close id [ "qa"; "qb" ];
  dump_remote_logs id

let pool03 () =
  reset_all ();
  let id = "pool03" in
  let url = "https://example.com/pool03" in
  script_remote_connect_ok "na" [ mktool ~server:"na" "ping" ];
  script_remote_connect_ok "nb" [ mktool ~server:"nb" "ping" ];
  let reg_a =
    mk_registry ~version:"v-pool03" (fresh_store ())
      [ ("na", remote_cfg ~pool:false url) ]
  in
  let reg_b =
    mk_registry ~version:"v-pool03" (fresh_store ())
      [ ("nb", remote_cfg ~pool:false url) ]
  in
  ignore (Mcp_wiring.connect_one reg_a "na");
  ignore (Mcp_wiring.connect_one reg_b "nb");
  dump_find id "a" reg_a "na";
  dump_find id "b" reg_b "nb";
  dump_remote_logs id

let pool04 () =
  reset_all ();
  let id = "pool04" in
  let url = "https://example.com/pool04" in
  script_remote_connect_ok "ca" [ mktool ~server:"ca" "ping" ];
  script_remote_connect_ok "cb" [ mktool ~server:"cb" "ping" ];
  let store_a = fresh_store () in
  let store_b = fresh_store () in
  ignore
    (Credential.create store_a ~id:"cred_pool_a" ~label:"a"
       ~integration_id:(Mcp_wiring.integration_id ~name:"ca" ~url)
       (oauth_cred "tok-a"));
  ignore
    (Credential.create store_b ~id:"cred_pool_b" ~label:"b"
       ~integration_id:(Mcp_wiring.integration_id ~name:"cb" ~url)
       (oauth_cred "tok-b"));
  let reg_a = mk_registry ~version:"v-pool04" store_a [ ("ca", remote_cfg url) ] in
  let reg_b = mk_registry ~version:"v-pool04" store_b [ ("cb", remote_cfg url) ] in
  ignore (Mcp_wiring.connect_one reg_a "ca");
  ignore (Mcp_wiring.connect_one reg_b "cb");
  dump_find id "a" reg_a "ca";
  dump_find id "b" reg_b "cb";
  dump_remote_logs id

let pool05 () =
  reset_all ();
  let id = "pool05" in
  let url = "https://example.com/pool05" in
  Mcp_remote.script_set_connect "la"
    [ remote_ok ~modern:false (); remote_ok ~modern:false () ];
  Mcp_remote.script_set_tools "la" [ Ok [ mktool ~server:"la" "ping" ] ];
  Mcp_remote.script_set_prompts "la" [ Ok [] ];
  Mcp_remote.script_set_skills "la" [ Ok [] ];
  Mcp_remote.script_set_connect "lb" [ remote_ok ~modern:false () ];
  Mcp_remote.script_set_tools "lb" [ Ok [ mktool ~server:"lb" "ping" ] ];
  Mcp_remote.script_set_prompts "lb" [ Ok [] ];
  Mcp_remote.script_set_skills "lb" [ Ok [] ];
  let reg_a =
    mk_registry ~version:"v-pool05" (fresh_store ()) [ ("la", remote_cfg url) ]
  in
  let reg_b =
    mk_registry ~version:"v-pool05" (fresh_store ()) [ ("lb", remote_cfg url) ]
  in
  kv_result_u id "a_connect" (Mcp_wiring.connect_one reg_a "la");
  dump_find id "a" reg_a "la";
  kv_result_u id "b_connect" (Mcp_wiring.connect_one reg_b "lb");
  dump_find id "b" reg_b "lb";
  dump_remote_logs id;
  dump_close id [ "la"; "lb" ];
  (* local pooled legacy *)
  Mcp.script_set_connect "lla"
    [ local_ok ~modern:false (); local_ok ~modern:false () ];
  Mcp.script_set_tools "lla" [ Ok [ mktool ~server:"lla" "echo" ] ];
  Mcp.script_set_prompts "lla" [ Ok [] ];
  Mcp.script_set_skills "lla" [ Ok [] ];
  Mcp.script_set_connect "llb" [ local_ok ~modern:false () ];
  Mcp.script_set_tools "llb" [ Ok [ mktool ~server:"llb" "echo" ] ];
  Mcp.script_set_prompts "llb" [ Ok [] ];
  Mcp.script_set_skills "llb" [ Ok [] ];
  let reg_c =
    mk_registry ~version:"v-pool05l" (fresh_store ())
      [ ("lla", local_cfg ~pool:true ~cwd:"/work" [ "srv" ]) ]
  in
  let reg_d =
    mk_registry ~version:"v-pool05l" (fresh_store ())
      [ ("llb", local_cfg ~pool:true ~cwd:"/work" [ "srv" ]) ]
  in
  kv_result_u id "c_connect" (Mcp_wiring.connect_one reg_c "lla");
  kv_result_u id "d_connect" (Mcp_wiring.connect_one reg_d "llb");
  dump_find id "c" reg_c "lla";
  dump_find id "d" reg_d "llb";
  dump_local_logs id;
  dump_close id [ "lla"; "llb" ]

let pool06 () =
  reset_all ();
  let id = "pool06" in
  let url = "https://example.com/pool06" in
  Mcp_remote.script_set_connect "ra"
    [
      Mcp_remote.RConnect_fail
        {
          error = Mcp_remote.Http { status = 400; message = "bad handshake" };
          refusal = Some Mcp.Refusal_answered;
        };
      remote_ok ();
    ];
  Mcp_remote.script_set_tools "ra" [ Ok [ mktool ~server:"ra" "ping" ] ];
  Mcp_remote.script_set_prompts "ra" [ Ok [] ];
  Mcp_remote.script_set_skills "ra" [ Ok [] ];
  script_remote_connect_ok "rb" [ mktool ~server:"rb" "ping" ];
  let reg_a =
    mk_registry ~version:"v-pool06" (fresh_store ()) [ ("ra", remote_cfg url) ]
  in
  let reg_b =
    mk_registry ~version:"v-pool06" (fresh_store ()) [ ("rb", remote_cfg url) ]
  in
  kv_result_u id "a_connect" (Mcp_wiring.connect_one reg_a "ra");
  dump_find id "a" reg_a "ra";
  kv_result_u id "b_connect" (Mcp_wiring.connect_one reg_b "rb");
  dump_find id "b" reg_b "rb";
  dump_remote_logs id

let pool07 () =
  reset_all ();
  let id = "pool07" in
  let url = "https://example.com/pool07" in
  Mcp_remote.script_set_connect "fa"
    [
      Mcp_remote.RConnect_fail
        { error = Mcp_remote.Transport "dns failed"; refusal = None };
    ];
  Mcp_remote.script_set_connect "fb"
    [
      Mcp_remote.RConnect_fail
        { error = Mcp_remote.Transport "dns failed"; refusal = None };
    ];
  let reg_a =
    mk_registry ~version:"v-pool07" (fresh_store ()) [ ("fa", remote_cfg url) ]
  in
  let reg_b =
    mk_registry ~version:"v-pool07" (fresh_store ()) [ ("fb", remote_cfg url) ]
  in
  kv_result_u id "a_connect" (Mcp_wiring.connect_one reg_a "fa");
  dump_find id "a" reg_a "fa";
  kv_result_u id "b_connect" (Mcp_wiring.connect_one reg_b "fb");
  dump_find id "b" reg_b "fb";
  dump_remote_logs id;
  (* pooled tools_list failure closes the shared client *)
  let url2 = "https://example.com/pool07b" in
  Mcp_remote.script_set_connect "fc" [ remote_ok () ];
  Mcp_remote.script_set_tools "fc" [ Error (Mcp_remote.Rpc "tools boom") ];
  let reg_c =
    mk_registry ~version:"v-pool07b" (fresh_store ()) [ ("fc", remote_cfg url2) ]
  in
  kv_result_u id "c_connect" (Mcp_wiring.connect_one reg_c "fc");
  dump_find id "c" reg_c "fc";
  dump_close id [ "fc" ];
  dump_remote_logs id

let pool08 () =
  reset_all ();
  let id = "pool08" in
  let url = "https://example.com/pool08" in
  Mcp_remote.script_set_connect "ba" [ remote_ok () ];
  Mcp_remote.script_set_tools "ba"
    [
      Ok [ mktool ~server:"ba" "ping" ];
      Ok [ mktool ~server:"ba" "ping"; mktool ~server:"ba" "pong" ];
      Ok [ mktool ~server:"ba" "ping"; mktool ~server:"ba" "pong" ];
    ];
  Mcp_remote.script_set_prompts "ba"
    [
      Ok [ mkprompt ~server:"ba" "greet" ];
      Ok [ mkprompt ~server:"ba" "greet"; mkprompt ~server:"ba" "bye" ];
    ];
  Mcp_remote.script_set_skills "ba" [ Ok [] ];
  let reg_a =
    mk_registry ~version:"v-pool08" (fresh_store ()) [ ("ba", remote_cfg url) ]
  in
  let reg_b =
    mk_registry ~version:"v-pool08" (fresh_store ()) [ ("bb", remote_cfg url) ]
  in
  ignore (Mcp_wiring.connect_one reg_a "ba");
  ignore (Mcp_wiring.connect_one reg_b "bb");
  Mcp_remote.script_fire_tools_changed "ba";
  dump_find id "a_tools" reg_a "ba";
  dump_find id "b_tools" reg_b "bb";
  Mcp_remote.script_fire_prompts_changed "ba";
  dump_find id "a_stale" reg_a "ba";
  dump_find id "b_stale" reg_b "bb";
  dump_prompts id "b_prompts" (Mcp_wiring.prompts reg_b);
  dump_find id "a_after_b_read" reg_a "ba";
  dump_remote_logs id;
  dump_changed id "a_changed" reg_a;
  dump_changed id "b_changed" reg_b

let pool09 () =
  reset_all ();
  let id = "pool09" in
  script_local_connect_ok "wa" [ mktool ~server:"wa" "echo" ];
  let reg_a =
    mk_registry ~version:"v-pool09" (fresh_store ())
      [ ("wa", local_cfg ~pool:true ~cwd:"/work" [ "srv" ]) ]
  in
  let reg_b =
    mk_registry ~version:"v-pool09" (fresh_store ())
      [ ("wb", local_cfg ~pool:true ~cwd:"/work" [ "srv" ]) ]
  in
  ignore (Mcp_wiring.connect_one reg_a "wa");
  ignore (Mcp_wiring.connect_one reg_b "wb");
  dump_find id "a" reg_a "wa";
  dump_find id "b" reg_b "wb";
  dump_local_logs id;
  (* cwd-less local pool: directory decides the key *)
  script_local_connect_ok "xa" [ mktool ~server:"xa" "echo" ];
  script_local_connect_ok "xb" [ mktool ~server:"xb" "echo" ];
  let reg_c =
    mk_registry ~version:"v-pool09b" ~directory:"/home/tester/a"
      (fresh_store ()) [ ("xa", local_cfg ~pool:true [ "srv" ]) ]
  in
  let reg_d =
    mk_registry ~version:"v-pool09b" ~directory:"/home/tester/b"
      (fresh_store ()) [ ("xb", local_cfg ~pool:true [ "srv" ]) ]
  in
  ignore (Mcp_wiring.connect_one reg_c "xa");
  ignore (Mcp_wiring.connect_one reg_d "xb");
  dump_find id "c" reg_c "xa";
  dump_find id "d" reg_d "xb";
  dump_local_logs id

let pool10 () =
  reset_all ();
  let id = "pool10" in
  let url = "https://example.com/pool10" in
  script_remote_connect_ok "ea" [ mktool ~server:"ea" "ask" ];
  Mcp_remote.script_set_call "ea"
    [
      Mcp_remote.RCall_elicit
        ( form_req ~id:"frm-pool10" ~fields:[ ff ~key:"name" "string" ] (),
          Mcp_remote.RCall_ok
            (call_ok ~blocks:[ text_block "done" ] [ Mcp.Text "done" ]) );
    ];
  let asks = ref [] in
  let reg_a =
    mk_registry ~version:"v-pool10"
      ~elicitation_ask:(fun req ->
        asks := !asks @ [ req.title ];
        Mcp.Answered [ ("name", Json.String "bob") ])
      (fresh_store ()) [ ("ea", remote_cfg url) ]
  in
  ignore (Mcp_wiring.connect_one reg_a "ea");
  let ctx = mk_ctx () in
  (match
     Mcp_wiring.execute reg_a ctx
       (mk_call "c1" "ea_ask" (Message.Object []))
   with
   | None -> kv id "execute" "none"
   | Some s -> dump_settled id "execute" s);
  str_list id "asks" !asks;
  dump_remote_logs id

let pool11 () =
  reset_all ();
  let id = "pool11" in
  (* two holders race an elicitation: holder A answers at once,
     holder B never answers and is cancelled *)
  let url = "https://example.com/pool11" in
  script_remote_connect_ok "ra1" [ mktool ~server:"ra1" "ask" ];
  Mcp_remote.script_set_call "ra1"
    [
      Mcp_remote.RCall_elicit
        ( form_req ~fields:[ ff ~key:"name" "string" ] (),
          Mcp_remote.RCall_ok
            (call_ok ~blocks:[ text_block "raced" ] [ Mcp.Text "raced" ]) );
    ];
  let state_a = Session_deep.create_state () in
  let state_b = Session_deep.create_state () in
  Session_deep.script_set_polls state_b "frm_mcp_race_1_1"
    [
      Json.Object [ ("status", Json.String "pending") ];
      Json.Object [ ("status", Json.String "cancelled") ];
    ];
  Session_deep.script_set_polls state_a "frm_mcp_race_1_0"
    [
      Json.Object
        [
          ("status", Json.String "answered");
          ("answer", Json.Object [ ("name", Json.String "from-a") ]);
        ];
    ];
  let reg_a =
    mk_registry ~version:"v-pool11" ~form_state:state_a (fresh_store ())
      [ ("ra1", remote_cfg url) ]
  in
  let reg_b =
    mk_registry ~version:"v-pool11" ~form_state:state_b (fresh_store ())
      [ ("rb1", remote_cfg url) ]
  in
  ignore (Mcp_wiring.connect_one reg_a "ra1");
  ignore (Mcp_wiring.connect_one reg_b "rb1");
  (* server-initiated elicitation on the shared connection races
     every holder (per-request execute binds the caller's own
     handler instead, as in pool10) *)
  dump_form_state id "race"
    (Mcp_remote.script_elicit_ask "ra1"
       (form_req ~fields:[ ff ~key:"name" "string" ] ()));
  let form_status state fid =
    match Hashtbl.find_opt state.Session_deep.forms fid with
    | Some e -> (
        match Json.find "status" e.state with
        | Some (Json.String s) -> s
        | _ -> "?")
    | None -> "missing"
  in
  kvb id "race_settled"
    (poll_until (fun () -> form_status state_b "frm_mcp_race_1_1" = "cancelled"));
  kv id "form_a_status" (form_status state_a "frm_mcp_race_1_0");
  kv id "form_b_status" (form_status state_b "frm_mcp_race_1_1");
  dump_remote_logs id

(* ---------- saved listings / maintenance ---------- *)

let saved01 () =
  reset_all ();
  let id = "saved01" in
  let db = Sqlite_store.create "/tmp/mw-saved01.db" in
  Mcp.script_set_connect "saveloc"
    [ local_ok ~instructions:"saved instructions" () ];
  Mcp.script_set_tools "saveloc"
    [ Ok [ mktool ~server:"saveloc" ~description:"Echo" "echo" ] ];
  Mcp.script_set_prompts "saveloc" [ Ok [] ];
  Mcp.script_set_skills "saveloc"
    [ Ok [ mkskill_dynamic ~uri:"skill://saveloc/hi/SKILL.md" ~name:"hi" ~desc:"Hi" ] ];
  let registry =
    mk_registry ~version:"v-saved01" ~kv_db:db ~workspace_id:"ws-1"
      (fresh_store ())
      [ ("saveloc", local_cfg ~cwd:"sub" [ "srv" ]) ]
  in
  kv_result_u id "connect" (Mcp_wiring.connect_one registry "saveloc");
  dump_kv id "kv" db;
  dump_find id "server" registry "saveloc"

let saved02 () =
  reset_all ();
  let id = "saved02" in
  let db = Sqlite_store.create "/tmp/mw-saved02.db" in
  Mcp.script_set_connect "svloc"
    [
      local_ok ~instructions:"kept" ();
      Mcp.SConnect_fail { message = "down"; refusal = None };
    ];
  Mcp.script_set_tools "svloc" [ Ok [ mktool ~server:"svloc" "echo" ] ];
  Mcp.script_set_prompts "svloc" [ Ok [] ];
  Mcp.script_set_skills "svloc"
    [ Ok [ mkskill_dynamic ~uri:"skill://svloc/hi/SKILL.md" ~name:"hi" ~desc:"Hi" ] ];
  let reg1 =
    mk_registry ~version:"v-saved02" ~kv_db:db (fresh_store ())
      [ ("svloc", local_cfg [ "srv" ]) ]
  in
  kv_result_u id "first" (Mcp_wiring.connect_one reg1 "svloc");
  let reg2 =
    mk_registry ~version:"v-saved02" ~kv_db:db (fresh_store ())
      [ ("svloc", local_cfg [ "srv" ]) ]
  in
  kv_result_u id "second" (Mcp_wiring.connect_one reg2 "svloc");
  dump_find id "server" reg2 "svloc";
  dump_tools id "all_tools" (Mcp_wiring.all_tools reg2);
  pair_list id "instructions" (Mcp_wiring.instructions reg2);
  list_lines id "skills" (Mcp_wiring.skills reg2) (fun k (name, s) ->
      kv id (k ^ ".server") name;
      dump_skill id k s);
  dump_kv id "kv" db

let saved03 () =
  reset_all ();
  let id = "saved03" in
  let db = Sqlite_store.create "/tmp/mw-saved03.db" in
  Mcp.script_set_connect "nosave"
    [ Mcp.SConnect_fail { message = "down"; refusal = None } ];
  let registry =
    mk_registry ~version:"v-saved03" ~kv_db:db (fresh_store ())
      [ ("nosave", local_cfg [ "srv" ]) ]
  in
  kv_result_u id "connect" (Mcp_wiring.connect_one registry "nosave");
  dump_find id "server" registry "nosave";
  dump_kv id "kv" db;
  (* no kv_db at all *)
  Mcp.script_set_connect "nodb" [ local_ok () ];
  Mcp.script_set_tools "nodb" [ Ok [ mktool ~server:"nodb" "echo" ] ];
  Mcp.script_set_prompts "nodb" [ Ok [] ];
  Mcp.script_set_skills "nodb" [ Ok [] ];
  let registry2 =
    mk_registry ~version:"v-saved03b" (fresh_store ()) [ ("nodb", local_cfg [ "srv" ]) ]
  in
  kv_result_u id "nodb_connect" (Mcp_wiring.connect_one registry2 "nodb");
  dump_find id "nodb_server" registry2 "nodb"

let saved04 () =
  reset_all ();
  let id = "saved04" in
  let db = Sqlite_store.create "/tmp/mw-saved04.db" in
  let url = "https://example.com/saved04" in
  let store_a = fresh_store () in
  ignore
    (Credential.create store_a ~id:"cred_sv_a" ~label:"a"
       ~integration_id:(Mcp_wiring.integration_id ~name:"svweb" ~url)
       (oauth_cred "tok-a"));
  script_remote_connect_ok "svweb" [ mktool ~server:"svweb" "ping" ];
  let reg_a =
    mk_registry ~version:"v-saved04" ~kv_db:db store_a [ ("svweb", remote_cfg url) ]
  in
  kv_result_u id "a_connect" (Mcp_wiring.connect_one reg_a "svweb");
  dump_kv id "kv_after_a" db;
  (* same credential, connect fails: saved applies *)
  Mcp_remote.script_set_connect "svweb"
    [
      Mcp_remote.RConnect_fail
        { error = Mcp_remote.Transport "down"; refusal = None };
    ];
  let reg_a2 =
    mk_registry ~version:"v-saved04" ~kv_db:db store_a [ ("svweb", remote_cfg url) ]
  in
  kv_result_u id "a2_connect" (Mcp_wiring.connect_one reg_a2 "svweb");
  dump_find id "a2_server" reg_a2 "svweb";
  (* different credential: saved does not apply *)
  let store_b = fresh_store () in
  ignore
    (Credential.create store_b ~id:"cred_sv_b" ~label:"b"
       ~integration_id:(Mcp_wiring.integration_id ~name:"svweb" ~url)
       (oauth_cred "tok-b"));
  Mcp_remote.script_set_connect "svweb"
    [
      Mcp_remote.RConnect_fail
        { error = Mcp_remote.Transport "down"; refusal = None };
    ];
  let reg_b =
    mk_registry ~version:"v-saved04" ~kv_db:db store_b [ ("svweb", remote_cfg url) ]
  in
  kv_result_u id "b_connect" (Mcp_wiring.connect_one reg_b "svweb");
  dump_find id "b_server" reg_b "svweb"

let saved05 () =
  reset_all ();
  let id = "saved05" in
  let db = Sqlite_store.create "/tmp/mw-saved05.db" in
  Mcp.script_set_connect "goneloc"
    [
      local_ok ();
      Mcp.SConnect_fail { message = "gone"; refusal = Some Mcp.Refusal_missing };
    ];
  Mcp.script_set_tools "goneloc" [ Ok [ mktool ~server:"goneloc" "echo" ] ];
  Mcp.script_set_prompts "goneloc" [ Ok [] ];
  Mcp.script_set_skills "goneloc" [ Ok [] ];
  let reg1 =
    mk_registry ~version:"v-saved05" ~kv_db:db (fresh_store ())
      [ ("goneloc", local_cfg [ "srv" ]) ]
  in
  kv_result_u id "first" (Mcp_wiring.connect_one reg1 "goneloc");
  dump_kv id "kv_after_first" db;
  let reg2 =
    mk_registry ~version:"v-saved05" ~kv_db:db (fresh_store ())
      [ ("goneloc", local_cfg [ "srv" ]) ]
  in
  kv_result_u id "second" (Mcp_wiring.connect_one reg2 "goneloc");
  dump_find id "server" reg2 "goneloc";
  dump_kv id "kv_after_gone" db;
  (* ever-connected remote missing refusal keeps the listing *)
  let url = "https://example.com/saved05" in
  script_remote_connect_ok "goneweb" [ mktool ~server:"goneweb" "ping" ];
  let reg3 =
    mk_registry ~version:"v-saved05b" ~kv_db:db (fresh_store ())
      [ ("goneweb", remote_cfg ~pool:false url) ]
  in
  kv_result_u id "web_first" (Mcp_wiring.connect_one reg3 "goneweb");
  Mcp_remote.script_set_connect "goneweb"
    [
      Mcp_remote.RConnect_fail
        {
          error = Mcp_remote.Rpc "gone";
          refusal = Some Mcp.Refusal_missing;
        };
    ];
  kv_result_u id "web_second" (Mcp_wiring.connect_one reg3 "goneweb");
  dump_find id "web_server" reg3 "goneweb";
  dump_kv id "kv_final" db

let saved06 () =
  reset_all ();
  let id = "saved06" in
  let db = Sqlite_store.create "/tmp/mw-saved06.db" in
  let service : Identity.service =
    {
      get = (fun _ -> Some (oidc_info "Corp"));
      token = (fun _ -> Ok "id-tok");
      headers = (fun h -> Ok h);
    }
  in
  script_remote_connect_ok "idsave" [ mktool ~server:"idsave" "ping" ];
  let registry =
    mk_registry ~version:"v-saved06" ~kv_db:db ~identity_service:service
      ~identities:[ ("corp", oidc_info "Corp") ]
      (fresh_store ())
      [ ("idsave", remote_cfg ~identity:"corp" "https://example.com/idsave") ]
  in
  kv_result_u id "connect" (Mcp_wiring.connect_one registry "idsave");
  dump_find id "server" registry "idsave";
  dump_kv id "kv" db;
  (* disabled server never reads saved *)
  Mcp.script_set_connect "seedloc" [ local_ok () ];
  Mcp.script_set_tools "seedloc" [ Ok [ mktool ~server:"seedloc" "echo" ] ];
  Mcp.script_set_prompts "seedloc" [ Ok [] ];
  Mcp.script_set_skills "seedloc" [ Ok [] ];
  let reg_seed =
    mk_registry ~version:"v-saved06b" ~kv_db:db (fresh_store ())
      [ ("seedloc", local_cfg [ "srv" ]) ]
  in
  ignore (Mcp_wiring.connect_one reg_seed "seedloc");
  let reg_off =
    mk_registry ~version:"v-saved06b" ~kv_db:db (fresh_store ())
      [ ("seedloc", local_cfg ~disabled:true [ "srv" ]) ]
  in
  kv_result_u id "off_connect" (Mcp_wiring.connect_one reg_off "seedloc");
  dump_find id "off_server" reg_off "seedloc"

let saved07 () =
  reset_all ();
  let id = "saved07" in
  let db = Sqlite_store.create "/tmp/mw-saved07.db" in
  let registry =
    mk_registry ~version:"v-saved07" ~kv_db:db (fresh_store ())
      [ ("direct", local_cfg [ "srv" ]) ]
  in
  (match Mcp_wiring.find registry "direct" with
   | None -> kv id "server" "none"
   | Some s ->
       kv id "read_none"
         (match Mcp_wiring.read_saved registry s with
          | None -> "none"
          | Some _ -> "some");
       Mcp_wiring.capture_listing registry s;
       dump_kv id "kv_empty_capture" db;
       s.tools <- [ mktool ~server:"direct" "echo" ];
       s.instructions <- Some "direct instructions";
       Mcp_wiring.capture_listing registry s;
       dump_find id "after_capture" registry "direct";
       dump_kv id "kv_after_capture" db;
       s.retained <-
         Some
           {
             Mcp_resilience.tools = [ mktool ~server:"other" "renamed" ];
             instructions = Some "renamed instructions";
             skills = [];
           };
       Mcp_wiring.apply_retained s;
       dump_find id "after_apply" registry "direct";
       s.retained <- None;
       Mcp_wiring.apply_retained s;
       dump_find id "after_clear" registry "direct";
       Mcp_wiring.remove_saved registry s;
       dump_kv id "kv_after_remove" db)

let saved08 () =
  reset_all ();
  let id = "saved08" in
  let db = Sqlite_store.create "/tmp/mw-saved08.db" in
  let now = 1700000000000 in
  let ttl = 2592000000 in
  let set_at time key value =
    Sqlite_store.script_set_now time;
    Kv.set db key value
  in
  let saved_value updated =
    Json.Object
      [
        ("updated", Json.Number (string_of_int updated));
        ("tools", Json.Array []);
        ("skills", Json.Array []);
      ]
  in
  set_at (now - ttl - 1000) "mcp/tools/expired" (saved_value (now - ttl - 1000));
  set_at (now - ttl + 1000) "mcp/tools/fresh" (saved_value (now - ttl + 1000));
  set_at (now - 1000) "mcp/tools/noupdated" (Json.Object [ ("tools", Json.Array []) ]);
  set_at (now - ttl - 1000) "other/key" (saved_value 1);
  set_at (now + 100000) "mcp/tools/future" (saved_value (now + 100000));
  set_at (now - ttl) "mcp/tools/boundary" (saved_value (now - ttl));
  Sqlite_store.script_set_now now;
  dump_kv id "before" db;
  let registry =
    mk_registry ~version:"v-saved08" ~kv_db:db (fresh_store ()) []
  in
  ignore registry;
  dump_kv id "after_create" db;
  let registry2 =
    mk_registry ~version:"v-saved08" ~kv_db:db (fresh_store ()) []
  in
  ignore registry2;
  dump_kv id "after_second_create" db;
  Mcp_wiring.run_maintenance db;
  dump_kv id "after_direct" db;
  (* a different path runs again *)
  let db2 = Sqlite_store.create "/tmp/mw-saved08-other.db" in
  Mcp_wiring.run_maintenance db2;
  dump_kv id "other_db" db2

let saved09 () =
  reset_all ();
  let id = "saved09" in
  let db = Sqlite_store.create "/tmp/mw-saved09.db" in
  let cfg = local_cfg [ "srv" ] in
  let key =
    Mcp_resilience.saved_key ~cwd:"/home/tester" cfg
  in
  let run name value =
    Kv.set db key value;
    Mcp.script_set_connect "badloc"
      [ Mcp.SConnect_fail { message = "down"; refusal = None } ];
    let registry =
      mk_registry ~version:("v-saved09-" ^ name) ~kv_db:db (fresh_store ())
        [ ("badloc", cfg) ]
    in
    kv_result_u id (name ^ ".connect") (Mcp_wiring.connect_one registry "badloc");
    dump_find id (name ^ ".server") registry "badloc"
  in
  run "not_object" (Json.String "junk");
  run "no_updated" (Json.Object [ ("tools", Json.Array []) ]);
  run "updated_string"
    (Json.Object [ ("updated", Json.String "1"); ("tools", Json.Array []) ]);
  run "tools_not_array"
    (Json.Object [ ("updated", Json.Number "1"); ("tools", Json.Object []) ]);
  run "tool_bad_schema"
    (Json.Object
       [
         ("updated", Json.Number "1");
         ( "tools",
           Json.Array
             [
               Json.Object
                 [
                   ("name", Json.String "echo");
                   ("inputSchema", Json.Object [ ("type", Json.String "string") ]);
                 ];
             ] );
       ]);
  run "tool_missing_name"
    (Json.Object
       [
         ("updated", Json.Number "1");
         ( "tools",
           Json.Array
             [
               Json.Object
                 [
                   ( "inputSchema",
                     Json.Object [ ("type", Json.String "object") ] );
                 ];
             ] );
       ]);
  run "one_bad_among_good"
    (Json.Object
       [
         ("updated", Json.Number "1");
         ( "tools",
           Json.Array
             [
               Json.Object
                 [
                   ("name", Json.String "echo");
                   ( "inputSchema",
                     Json.Object [ ("type", Json.String "object") ] );
                 ];
               Json.Object [ ("name", Json.String "bad") ];
             ] );
       ]);
  run "good_with_bad_skill"
    (Json.Object
       [
         ("updated", Json.Number "1700000000000");
         ("instructions", Json.String "from saved");
         ( "tools",
           Json.Array
             [
               Json.Object
                 [
                   ("name", Json.String "echo");
                   ("title", Json.String "Echo T");
                   ("description", Json.String "Echo D");
                   ( "inputSchema",
                     Json.Object
                       [
                         ("type", Json.String "object");
                         ("properties", Json.Object []);
                       ] );
                   ("outputSchema", Json.Object [ ("type", Json.String "object") ]);
                   ("annotations", Json.Object [ ("readOnlyHint", Json.Bool true) ]);
                   ("_meta", Json.Object [ ("async", Json.Bool true) ]);
                 ];
             ] );
         ( "skills",
           Json.Array
             [
               Json.Object [ ("uri", Json.String "skill://x/SKILL.md") ];
               skill_raw "skill://badloc/hi/SKILL.md" "hi" "Hi"
                 (Json.String "dynamic");
             ] );
       ]);
  dump_kv id "kv" db

(* ---------- tools surface ---------- *)

let dump_definition id key (d : Tool_loop.definition) =
  kv id (key ^ ".name") d.name;
  kv id (key ^ ".id") d.id;
  kv id (key ^ ".desc") d.description;
  kvopt id (key ^ ".codemode_desc") d.codemode_description;
  kv id (key ^ ".permission_action") d.permission_action;
  kv id (key ^ ".codemode")
    (match d.codemode with
     | Tool_loop.Direct -> "direct"
     | Tool_loop.Codemode -> "codemode"
     | Tool_loop.Full_codemode -> "full_codemode");
  kvopt id (key ^ ".namespace") d.namespace;
  kv id (key ^ ".leaf") d.leaf_name;
  kvb id (key ^ ".idempotent") d.idempotent;
  kvb id (key ^ ".pinned") d.pinned;
  kvoptb id (key ^ ".async") d.async_;
  (match d.native with
   | None -> kv id (key ^ ".native") "-"
   | Some v -> msg_json_canon id (key ^ ".native") v);
  dump_freeform id (key ^ ".freeform") d.freeform

let dump_provider_tool id key (t : Provider_openai.tool) =
  kv id (key ^ ".name") t.name;
  kv id (key ^ ".desc") t.description;
  msg_json_canon id (key ^ ".schema") t.input_schema;
  kvoptb id (key ^ ".async") t.async_;
  (match t.native with
   | None -> kv id (key ^ ".native") "-"
   | Some v -> msg_json_canon id (key ^ ".native") v);
  dump_freeform id (key ^ ".freeform") t.freeform

let tools01 () =
  reset_all ();
  let id = "tools01" in
  Mcp.script_set_connect "ta" [ local_ok () ];
  Mcp.script_set_tools "ta"
    [
      Ok
        [
          mktool ~server:"ta" ~description:"Model tool" "model_tool";
          mktool ~server:"ta"
            ~meta:(jparse {|{"ui":{"visibility":["app"],"resourceUri":"ui://ta/app"}}|})
            "app_only";
          mktool ~server:"ta"
            ~meta:(jparse {|{"ui":{"visibility":["model","app"]}}|}) "both";
          mktool ~server:"ta" ~meta:(jparse {|{"ui":{"visibility":[]}}|}) "hidden";
          mktool ~server:"ta" ~meta:(jparse {|{"ui/resourceUri":"ui://ta/legacy"}|})
            "legacy_uri";
          mktool ~server:"ta" ~meta:(jparse {|{"ui":{"resourceUri":"https://example.com/not-ui"}}|})
            "bad_uri";
        ];
    ];
  Mcp.script_set_prompts "ta" [ Ok [] ];
  Mcp.script_set_skills "ta" [ Ok [] ];
  let registry =
    mk_registry ~version:"v-tools01" (fresh_store ()) [ ("ta", local_cfg [ "srv" ]) ]
  in
  ignore (Mcp_wiring.connect_one registry "ta");
  dump_tools id "all" (Mcp_wiring.all_tools registry);
  dump_tools id "model" (Mcp_wiring.model_tools registry);
  list_lines id "views" (Mcp_wiring.all_tools registry) (fun k t ->
      let v = Mcp.app_view t in
      kv id (k ^ ".name") t.name;
      kvopt id (k ^ ".resource_uri") v.resource_uri;
      str_list id (k ^ ".visibility") v.visibility);
  (* apps disabled: model_tools = all_tools *)
  let registry2 =
    mk_registry ~version:"v-tools01b" ~apps:false (fresh_store ())
      [ ("ta", local_cfg [ "srv" ]) ]
  in
  Mcp.script_set_connect "ta" [ local_ok () ];
  Mcp.script_set_tools "ta"
    [
      Ok
        [
          mktool ~server:"ta"
            ~meta:(jparse {|{"ui":{"visibility":["app"]}}|}) "app_only";
        ];
    ];
  Mcp.script_set_prompts "ta" [ Ok [] ];
  Mcp.script_set_skills "ta" [ Ok [] ];
  ignore (Mcp_wiring.connect_one registry2 "ta");
  dump_tools id "noapps_all" (Mcp_wiring.all_tools registry2);
  dump_tools id "noapps_model" (Mcp_wiring.model_tools registry2)

let tools02 () =
  reset_all ();
  let id = "tools02" in
  Mcp.script_set_connect "td" [ local_ok () ];
  Mcp.script_set_tools "td"
    [
      Ok
        [
          mktool ~server:"td" ~description:"Search things"
            ~schema:(jparse {|{"type":"object","properties":{"q":{"type":"string"}},"required":["q"]}|})
            "search";
          mktool ~server:"td" "nodesc";
          mktool ~server:"td"
            ~meta:
              (jparse
                 {|{"async":true,"native":{"kind":"web_search","n":3,"f":1.5,"s":"x","arr":[1,true,null],"obj":{"a":"b"}},"freeform":{"type":"lark","grammar":"start: word","field":"body"}}|})
            "fancy";
          mktool ~server:"td"
            ~meta:(jparse {|{"async":false,"freeform":{"type":"regex","pattern":"[0-9]+"}}|})
            "regexer";
          mktool ~server:"my srv" "do.thing";
        ];
    ];
  Mcp.script_set_prompts "td" [ Ok [] ];
  Mcp.script_set_skills "td" [ Ok [] ];
  let registry =
    mk_registry ~version:"v-tools02" (fresh_store ()) [ ("td", local_cfg [ "srv" ]) ]
  in
  ignore (Mcp_wiring.connect_one registry "td");
  list_lines id "definitions" (Mcp_wiring.definitions registry)
    (dump_definition id);
  list_lines id "provider" (Mcp_wiring.provider_tools registry)
    (dump_provider_tool id)

let tools03 () =
  reset_all ();
  let id = "tools03" in
  Mcp.script_set_connect "tf" [ local_ok () ];
  Mcp.script_set_tools "tf"
    [
      Ok
        [
          mktool ~server:"tf" "echo";
          mktool ~server:"tf"
            ~meta:(jparse {|{"ui":{"visibility":["app"]}}|}) "app_only";
        ];
    ];
  Mcp.script_set_prompts "tf" [ Ok [] ];
  Mcp.script_set_skills "tf" [ Ok [] ];
  Mcp.script_set_connect "my srv" [ local_ok () ];
  Mcp.script_set_tools "my srv" [ Ok [ mktool ~server:"my srv" "do.thing" ] ];
  Mcp.script_set_prompts "my srv" [ Ok [] ];
  Mcp.script_set_skills "my srv" [ Ok [] ];
  let registry =
    mk_registry ~version:"v-tools03" (fresh_store ())
      [ ("tf", local_cfg [ "srv" ]); ("my srv", local_cfg [ "srv" ]) ]
  in
  ignore (Mcp_wiring.connect_all registry);
  List.iter
    (fun name ->
      match Mcp_wiring.find_tool registry name with
      | None -> kv id ("find." ^ name) "none"
      | Some t -> dump_tool id ("find." ^ name) t)
    [ "tf_echo"; "tf_app_only"; "my_srv_do_thing"; "echo"; "nope"; "" ];
  dump_tools id "all" (Mcp_wiring.all_tools registry)

(* ---------- execute ---------- *)

let exec_setup () =
  reset_all ();
  Mcp.script_set_connect "ex" [ local_ok ~instructions:"exec server" () ];
  Mcp.script_set_tools "ex"
    [
      Ok
        [
          mktool ~server:"ex" ~description:"Echo" "echo";
          mktool ~server:"ex" "fail";
          mktool ~server:"ex" "media";
          mktool ~server:"ex" "raiser";
          mktool ~server:"ex"
            ~meta:(jparse {|{"ui":{"visibility":["app"],"resourceUri":"ui://ex/app"}}|})
            "app_only";
          mktool ~server:"ex"
            ~meta:(jparse {|{"ui":{"visibility":["model","app"],"resourceUri":"ui://ex/view"}}|})
            "view_tool";
        ];
    ];
  Mcp.script_set_prompts "ex" [ Ok [] ];
  Mcp.script_set_skills "ex" [ Ok [] ];
  let registry =
    mk_registry ~version:"v-exec" (fresh_store ()) [ ("ex", local_cfg [ "srv" ]) ]
  in
  ignore (Mcp_wiring.connect_one registry "ex");
  registry

let dump_exec id key registry ctx call =
  match Mcp_wiring.execute registry ctx call with
  | None -> kv id key "none"
  | Some s -> dump_settled id key s

let dump_ask_log id key ctx =
  pair_list id key (Tool_loop.script_ask_log ctx)

let exec01 () =
  let id = "exec01" in
  let registry = exec_setup () in
  Mcp.script_set_call "ex"
    [
      Mcp.SCall_ok
        (call_ok
           ~blocks:[ text_block "echo:hi" ]
           ~structured:(jparse {|{"echoed":"hi","n":3}|})
           ~meta:(jparse {|{"trace":"t1"}|})
           [ Mcp.Text "echo:hi" ]);
    ];
  let ctx = mk_ctx ~message_id:"msg_1" () in
  dump_exec id "echo" registry ctx
    (mk_call "call_1" "ex_echo" (Message.Object [ ("text", Message.String "hi") ]));
  dump_ask_log id "ask_log" ctx;
  dump_local_logs id

let exec02 () =
  let id = "exec02" in
  let registry = exec_setup () in
  Mcp.script_set_call "ex"
    [
      Mcp.SCall_ok
        (call_ok
           [
             Mcp.Text "see";
             Mcp.Media { data = "aGk="; mime_type = "image/png"; uri = None };
             Mcp.Media
               {
                 data = "AA==";
                 mime_type = "audio/wav";
                 uri = Some "https://example.com/a.wav";
               };
           ]);
    ];
  let ctx = mk_ctx () in
  dump_exec id "media" registry ctx (mk_call "c1" "ex_media" (Message.Object []))

let exec03 () =
  let id = "exec03" in
  let registry = exec_setup () in
  Mcp.script_set_call "ex"
    [
      Mcp.SCall_ok (call_ok ~is_error:true [ Mcp.Text "it broke" ]);
      Mcp.SCall_ok
        (call_ok ~is_error:true ~structured:(jparse {|{"code":7,"msg":"bad"}|}) []);
      Mcp.SCall_ok (call_ok ~is_error:true []);
      Mcp.SCall_ok
        (call_ok ~is_error:true ~structured:(jparse {|{"code":8}|})
           [ Mcp.Text "text wins" ]);
    ];
  let ctx = mk_ctx () in
  dump_exec id "text" registry ctx (mk_call "c1" "ex_fail" (Message.Object []));
  dump_exec id "structured" registry ctx (mk_call "c2" "ex_fail" (Message.Object []));
  dump_exec id "empty" registry ctx (mk_call "c3" "ex_fail" (Message.Object []));
  dump_exec id "both_plain" registry ctx (mk_call "c4" "ex_fail" (Message.Object []));
  Mcp.script_set_call "ex"
    [
      Mcp.SCall_ok
        (call_ok ~is_error:true ~structured:(jparse {|{"code":8}|})
           [ Mcp.Text "text wins" ]);
    ];
  let ctx_cm = mk_ctx ~codemode:true () in
  dump_exec id "both_codemode" registry ctx_cm
    (mk_call "c5" "ex_fail" (Message.Object []))

let exec04 () =
  let id = "exec04" in
  let registry = exec_setup () in
  Mcp.script_set_call "ex"
    [
      Mcp.SCall_err "rpc exploded";
      Mcp.SCall_raise (Mcp.Raise_unix Unix.EACCES);
      Mcp.SCall_raise (Mcp.Raise_unix Unix.ENOENT);
      Mcp.SCall_raise (Mcp.Raise_sys "disk gone");
      Mcp.SCall_raise (Mcp.Raise_failure "bad input");
    ];
  let ctx = mk_ctx () in
  dump_exec id "err" registry ctx (mk_call "c1" "ex_echo" (Message.Object []));
  dump_exec id "unix_eacces" registry ctx (mk_call "c2" "ex_raiser" (Message.Object []));
  dump_exec id "unix_enoent" registry ctx (mk_call "c3" "ex_raiser" (Message.Object []));
  dump_exec id "sys" registry ctx (mk_call "c4" "ex_raiser" (Message.Object []));
  dump_exec id "failure" registry ctx (mk_call "c5" "ex_raiser" (Message.Object []));
  dump_local_logs id

let exec05 () =
  let id = "exec05" in
  let registry = exec_setup () in
  Mcp.script_set_call "ex"
    [ Mcp.SCall_ok (call_ok [ Mcp.Text "never" ]) ];
  let ctx = mk_ctx ~policy:deny_policy () in
  dump_exec id "denied" registry ctx
    (mk_call "c1" "ex_echo" (Message.Object [ ("text", Message.String "hi") ]));
  dump_ask_log id "ask_log" ctx;
  dump_local_logs id

let ask_queue replies =
  let queue = ref replies in
  let seen = ref [] in
  let ask (req : Permission.request) =
    seen :=
      !seen
      @ [
          ( req.id,
            req.action,
            String.concat "," req.resources,
            (match req.save with
             | None -> "-"
             | Some rs -> String.concat "," rs),
            req.session_id,
            Option.value req.tool_name ~default:"-" );
        ];
    match !queue with
    | r :: rest ->
        queue := rest;
        r
    | [] -> (Permission.Reject, Some "queue empty")
  in
  (ask, seen)

let dump_ask_seen id key seen =
  list_lines id key !seen (fun k (rid, action, resources, save, session, tool) ->
      kv id (k ^ ".id") rid;
      kv id (k ^ ".action") action;
      kv id (k ^ ".resources") resources;
      kv id (k ^ ".save") save;
      kv id (k ^ ".session") session;
      kv id (k ^ ".tool") tool)

let exec06 () =
  let id = "exec06" in
  let registry = exec_setup () in
  Mcp.script_set_call "ex"
    [
      Mcp.SCall_ok (call_ok [ Mcp.Text "once ok" ]);
      Mcp.SCall_ok (call_ok [ Mcp.Text "always ok" ]);
      Mcp.SCall_ok (call_ok [ Mcp.Text "saved ok" ]);
    ];
  let ask, seen =
    ask_queue [ (Permission.Once, None); (Permission.Always, None) ]
  in
  let saved = ref [] in
  let saves = ref [] in
  let ctx =
    mk_ctx ~policy:Permission.empty ~saved ~ask
      ~on_save:(fun a r -> saves := !saves @ [ (a, r) ])
      ()
  in
  dump_exec id "once" registry ctx (mk_call "c1" "ex_echo" (Message.Object []));
  dump_exec id "always" registry ctx (mk_call "c2" "ex_echo" (Message.Object []));
  dump_exec id "saved" registry ctx (mk_call "c3" "ex_echo" (Message.Object []));
  dump_ask_seen id "asks" seen;
  pair_list id "saved" !saved;
  pair_list id "saves" !saves;
  dump_ask_log id "ask_log" ctx;
  dump_local_logs id

let exec07 () =
  let id = "exec07" in
  let registry = exec_setup () in
  Mcp.script_set_call "ex"
    [
      Mcp.SCall_ok (call_ok [ Mcp.Text "never" ]);
      Mcp.SCall_ok (call_ok [ Mcp.Text "never2" ]);
    ];
  let ask, seen =
    ask_queue
      [
        (Permission.Reject, Some "try another way");
        (Permission.Reject, None);
      ]
  in
  let ctx = mk_ctx ~policy:Permission.empty ~ask () in
  dump_exec id "reject_feedback" registry ctx
    (mk_call "c1" "ex_echo" (Message.Object []));
  dump_exec id "reject_plain" registry ctx
    (mk_call "c2" "ex_echo" (Message.Object []));
  kvb id "declined_flag" !(ctx.declined);
  dump_ask_seen id "asks" seen;
  dump_local_logs id

let exec08 () =
  let id = "exec08" in
  let registry = exec_setup () in
  Mcp.script_set_call "ex"
    [
      Mcp.SCall_ok (call_ok [ Mcp.Text "last step ok" ]);
      Mcp.SCall_ok (call_ok [ Mcp.Text "never" ]);
    ];
  let ctx = mk_ctx () in
  dump_exec id "provider_executed" registry ctx
    (mk_call ~provider_executed:true "c1" "ex_echo" (Message.Object []));
  dump_ask_log id "ask_log_pe" ctx;
  let ctx_last = mk_ctx ~last_step:true () in
  dump_exec id "last_step" registry ctx_last
    (mk_call "c2" "ex_echo" (Message.Object []));
  let ctx_ends = mk_ctx ~last_step:true ~ends_turn_tool:"ex_echo" () in
  dump_exec id "ends_turn" registry ctx_ends
    (mk_call "c3" "ex_echo" (Message.Object []));
  dump_local_logs id

let exec09 () =
  let id = "exec09" in
  let registry = exec_setup () in
  let ctx = mk_ctx () in
  dump_exec id "unknown" registry ctx (mk_call "c1" "nope" (Message.Object []));
  dump_exec id "app_only_apps_on" registry ctx
    (mk_call "c2" "ex_app_only" (Message.Object []));
  Mcp.script_set_call "ex" [ Mcp.SCall_ok (call_ok [ Mcp.Text "app ran" ]) ];
  let registry2 =
    mk_registry ~version:"v-exec-noapps" ~apps:false (fresh_store ())
      [ ("ex", local_cfg [ "srv" ]) ]
  in
  Mcp.script_set_connect "ex" [ local_ok () ];
  Mcp.script_set_tools "ex"
    [
      Ok
        [
          mktool ~server:"ex"
            ~meta:(jparse {|{"ui":{"visibility":["app"]}}|}) "app_only";
        ];
    ];
  Mcp.script_set_prompts "ex" [ Ok [] ];
  Mcp.script_set_skills "ex" [ Ok [] ];
  ignore (Mcp_wiring.connect_one registry2 "ex");
  dump_exec id "app_only_apps_off" registry2 ctx
    (mk_call "c3" "ex_app_only" (Message.Object []))

let exec10 () =
  let id = "exec10" in
  let registry = exec_setup () in
  Mcp.script_set_call "ex"
    [
      Mcp.SCall_ok
        (call_ok
           ~blocks:
             [
               text_block "shown";
               Json.Object
                 [
                   ("type", Json.String "resource_link");
                   ("uri", Json.String "file:///x");
                 ];
               Json.Object
                 [
                   ("type", Json.String "image");
                   ("data", Json.String "aGk=");
                   ("mimeType", Json.String "image/png");
                 ];
               Json.Object
                 [
                   ("type", Json.String "resource");
                   ( "resource",
                     Json.Object [ ("text", Json.String "embedded") ] );
                 ];
               Json.String "junk";
             ]
           ~structured:(jparse {|{"v":1}|})
           ~meta:(jparse {|{"trace":"t9"}|})
           [ Mcp.Text "shown" ]);
      Mcp.SCall_ok (call_ok ~meta:(Json.String "not-object") [ Mcp.Text "plain" ]);
      Mcp.SCall_ok (call_ok [ Mcp.Text "bare" ]);
    ];
  let ctx = mk_ctx () in
  dump_exec id "view" registry ctx (mk_call "c1" "ex_view_tool" (Message.Object []));
  dump_exec id "meta_scalar" registry ctx (mk_call "c2" "ex_echo" (Message.Object []));
  dump_exec id "bare" registry ctx (mk_call "c3" "ex_echo" (Message.Object []))

let exec11 () =
  let id = "exec11" in
  let registry = exec_setup () in
  (match Mcp_wiring.find registry "ex" with
   | Some s -> Mcp_wiring.disconnect s
   | None -> ());
  dump_find id "disconnected" registry "ex";
  let ctx = mk_ctx () in
  dump_exec id "allow" registry ctx (mk_call "c1" "ex_echo" (Message.Object []));
  let ctx_deny = mk_ctx ~policy:deny_policy () in
  dump_exec id "deny" registry ctx_deny (mk_call "c2" "ex_echo" (Message.Object []));
  let ask, _seen = ask_queue [ (Permission.Reject, None) ] in
  let ctx_ask = mk_ctx ~policy:Permission.empty ~ask () in
  dump_exec id "decline" registry ctx_ask (mk_call "c3" "ex_echo" (Message.Object []));
  dump_local_logs id

let exec12 () =
  let id = "exec12" in
  let registry = exec_setup () in
  Mcp.script_set_call "ex"
    [
      Mcp.SCall_elicit
        ( form_req ~id:"frm-ex12" ~fields:[ ff ~key:"name" "string" ] (),
          Mcp.SCall_ok (call_ok [ Mcp.Text "after answer" ]) );
      Mcp.SCall_elicit
        ( form_req ~id:"frm-ex12b" (),
          Mcp.SCall_ok (call_ok [ Mcp.Text "after cancel" ]) );
    ];
  (* registry from exec_setup has no elicitation: no-handler path *)
  let ctx = mk_ctx () in
  dump_exec id "no_handler" registry ctx (mk_call "c1" "ex_echo" (Message.Object []));
  dump_local_logs id;
  (* with an injected ask *)
  let answers =
    ref [ Mcp.Answered [ ("name", Json.String "bob") ]; Mcp.Not_answered ]
  in
  let registry2 =
    mk_registry ~version:"v-exec-elicit"
      ~elicitation_ask:(fun _ ->
        match !answers with
        | a :: rest ->
            answers := rest;
            a
        | [] -> Mcp.Not_answered)
      (fresh_store ()) [ ("ex", local_cfg [ "srv" ]) ]
  in
  Mcp.script_set_connect "ex" [ local_ok () ];
  Mcp.script_set_tools "ex" [ Ok [ mktool ~server:"ex" "echo" ] ];
  Mcp.script_set_prompts "ex" [ Ok [] ];
  Mcp.script_set_skills "ex" [ Ok [] ];
  ignore (Mcp_wiring.connect_one registry2 "ex");
  Mcp.script_set_call "ex"
    [
      Mcp.SCall_elicit
        ( form_req ~id:"frm-ex12" ~fields:[ ff ~key:"name" "string" ] (),
          Mcp.SCall_ok (call_ok [ Mcp.Text "after answer" ]) );
      Mcp.SCall_elicit
        ( form_req ~id:"frm-ex12b" (),
          Mcp.SCall_err "gave up" );
    ];
  dump_exec id "answered" registry2 ctx (mk_call "c2" "ex_echo" (Message.Object []));
  dump_exec id "cancelled" registry2 ctx (mk_call "c3" "ex_echo" (Message.Object []));
  dump_local_logs id

let exec13 () =
  reset_all ();
  let id = "exec13" in
  let store = fresh_store () in
  Mcp_remote.script_set_connect "rex"
    [ remote_ok (); remote_ok (); remote_ok () ];
  Mcp_remote.script_set_tools "rex"
    [
      Ok [ mktool ~server:"rex" "ping" ];
      Ok [ mktool ~server:"rex" "ping" ];
      Ok [ mktool ~server:"rex" "ping" ];
    ];
  Mcp_remote.script_set_prompts "rex" [ Ok []; Ok []; Ok [] ];
  Mcp_remote.script_set_skills "rex" [ Ok []; Ok []; Ok [] ];
  Mcp_remote.script_set_call "rex"
    [
      Mcp_remote.RCall_err (Mcp_remote.Session_expired { server = "rex" });
      Mcp_remote.RCall_ok (call_ok [ Mcp.Text "recovered" ]);
      Mcp_remote.RCall_err (Mcp_remote.Request_interrupted { server = "rex" });
      Mcp_remote.RCall_ok (call_ok [ Mcp.Text "recovered2" ]);
      Mcp_remote.RCall_err
        (Mcp_remote.Needs_auth
           {
             server = "rex";
             message = "login again";
             challenge = { resource_metadata_url = None; scope = None };
           });
      Mcp_remote.RCall_err (Mcp_remote.Http { status = 500; message = "oops" });
      Mcp_remote.RCall_err (Mcp_remote.Reply_lost { server = "rex" });
    ];
  let registry =
    mk_registry ~version:"v-exec13" store
      [ ("rex", remote_cfg ~pool:false "https://example.com/rex") ]
  in
  ignore (Mcp_wiring.connect_one registry "rex");
  let ctx = mk_ctx () in
  dump_exec id "session_expired" registry ctx (mk_call "c1" "rex_ping" (Message.Object []));
  dump_exec id "interrupted" registry ctx (mk_call "c2" "rex_ping" (Message.Object []));
  dump_exec id "needs_auth" registry ctx (mk_call "c3" "rex_ping" (Message.Object []));
  dump_find id "after_needs_auth" registry "rex";
  (* reconnect so later calls have a connection *)
  Mcp_remote.script_set_connect "rex" [ remote_ok () ];
  Mcp_remote.script_set_tools "rex" [ Ok [ mktool ~server:"rex" "ping" ] ];
  Mcp_remote.script_set_prompts "rex" [ Ok [] ];
  Mcp_remote.script_set_skills "rex" [ Ok [] ];
  ignore (Mcp_wiring.connect_one registry "rex");
  Mcp_remote.script_set_call "rex"
    [
      Mcp_remote.RCall_err (Mcp_remote.Http { status = 500; message = "oops" });
      Mcp_remote.RCall_err (Mcp_remote.Reply_lost { server = "rex" });
      Mcp_remote.RCall_err (Mcp_remote.Rpc_code { code = -32602; message = "bad params" });
    ];
  dump_exec id "http" registry ctx (mk_call "c4" "rex_ping" (Message.Object []));
  dump_exec id "reply_lost" registry ctx (mk_call "c5" "rex_ping" (Message.Object []));
  dump_exec id "rpc_code" registry ctx (mk_call "c6" "rex_ping" (Message.Object []));
  dump_remote_logs id;
  dump_close id [ "rex" ]

let exec14 () =
  let id = "exec14" in
  let registry = exec_setup () in
  Mcp.script_set_call "ex"
    [
      Mcp.SCall_ok (call_ok [ Mcp.Text "one" ]);
      Mcp.SCall_ok (call_ok ~is_error:true [ Mcp.Text "two broke" ]);
      Mcp.SCall_ok (call_ok [ Mcp.Text "three" ]);
    ];
  let ctx = mk_ctx () in
  let settled =
    Mcp_wiring.execute_calls registry ctx
      [
        mk_call "c1" "ex_echo" (Message.Object []);
        mk_call "c2" "ex_fail" (Message.Object []);
        mk_call "c3" "ex_echo" (Message.Object []);
        mk_call "c4" "unknown_tool" (Message.Object []);
      ]
  in
  list_lines id "settled" settled (dump_settled id)

let exec15 () =
  let id = "exec15" in
  let registry = exec_setup () in
  Mcp.script_set_call "ex"
    [
      Mcp.SCall_ok (call_ok [ Mcp.Text "never" ]);
      Mcp.SCall_ok (call_ok [ Mcp.Text "never2" ]);
    ];
  let ask, _seen = ask_queue [ (Permission.Reject, None) ] in
  let ctx = mk_ctx ~policy:Permission.empty ~ask () in
  let settled =
    Mcp_wiring.execute_calls registry ctx
      [
        mk_call "c1" "ex_echo" (Message.Object []);
        mk_call "c2" "ex_echo" (Message.Object []);
        mk_call "c3" "ex_echo" (Message.Object []);
      ]
  in
  list_lines id "settled" settled (dump_settled id);
  kvb id "declined_flag" !(ctx.declined);
  (* declined flag resets for the next batch *)
  let settled2 =
    Mcp_wiring.execute_calls registry ctx
      [ mk_call "c4" "ex_echo" (Message.Object []) ]
  in
  list_lines id "settled2" settled2 (dump_settled id);
  dump_local_logs id

let exec16 () =
  let id = "exec16" in
  let registry = exec_setup () in
  Mcp.script_set_call "ex"
    [
      Mcp.SCall_ok (call_ok [ Mcp.Text "input shapes" ]);
      Mcp.SCall_ok (call_ok [ Mcp.Text "scalar input" ]);
    ];
  let ctx = mk_ctx ~session_id:"ses_exec16" () in
  dump_exec id "rich_input" registry ctx
    (mk_call "c1" "ex_echo"
       (Message.Object
          [
            ("s", Message.String "x");
            ("i", Message.Int 42);
            ("f", Message.Float 1.5);
            ("b", Message.Bool true);
            ("n", Message.Null);
            ("a", Message.Array [ Message.Int 1; Message.Float 2.5 ]);
            ("o", Message.Object [ ("k", Message.String "v") ]);
          ]));
  dump_exec id "scalar_input" registry ctx
    (mk_call "c2" "ex_echo" (Message.String "bare"));
  dump_local_logs id

(* ---------- auth ---------- *)

let dump_choice id key (c : Mcp_remote.auth_choice) =
  kv id (key ^ ".integration") c.integration_id;
  kv id (key ^ ".label") c.label;
  kvb id (key ^ ".connected") c.connected;
  kvopt id (key ^ ".hint") c.hint

let dump_plan id key (p : Mcp_wiring.auth_plan) =
  kv id (key ^ ".server") p.server.name;
  kv id (key ^ ".integration") p.integration_id;
  kv id (key ^ ".method") p.method_id;
  kvopt id (key ^ ".warning") p.warning;
  kvopt id (key ^ ".confirm") p.confirm;
  list_lines id (key ^ ".previous") p.previous (dump_cred_entry id)

let auth_setup () =
  reset_all ();
  let store = fresh_store () in
  script_remote_connect_ok "aweb" [ mktool ~server:"aweb" "ping" ];
  script_remote_connect_ok "cweb" [ mktool ~server:"cweb" "ping" ];
  script_remote_connect_ok "idweb" [ mktool ~server:"idweb" "ping" ];
  script_remote_connect_ok "cmdweb" [ mktool ~server:"cmdweb" "ping" ];
  script_local_connect_ok "loc" [ mktool ~server:"loc" "echo" ];
  Mcp_remote.script_set_connect "bweb"
    [
      Mcp_remote.RConnect_unauthorized
        {
          challenge = { resource_metadata_url = None; scope = None };
          modern = true;
          title = None;
          instructions = None;
          caps = full_caps;
        };
    ];
  let aweb_int =
    Mcp_wiring.integration_id ~name:"aweb" ~url:"https://example.com/aweb"
  in
  ignore
    (Credential.create store ~id:"cred_auth_a" ~label:"aweb" ~integration_id:aweb_int
       (oauth_cred "tok-a"));
  let registry =
    mk_registry ~version:"v-auth"
      ~identities:[ ("corp", oidc_info "Corp") ]
      store
      [
        ("aweb", remote_cfg "https://example.com/aweb");
        ("bweb", remote_cfg "https://example.com/bweb");
        ("cweb", remote_cfg ~oauth:Mcp.Oauth_disabled "https://example.com/cweb");
        ("idweb", remote_cfg ~identity:"corp" "https://example.com/idweb");
        ("cmdweb", remote_cfg ~identity:"cmdid" "https://example.com/cmdweb");
        ("loc", local_cfg [ "srv" ]);
      ]
  in
  ignore (Mcp_wiring.connect_all registry);
  registry.started <- false;
  (registry, store, aweb_int)

let auth01 () =
  let id = "auth01" in
  let registry, _store, _intid = auth_setup () in
  list_lines id "choices" (Mcp_wiring.auth_choices registry) (dump_choice id);
  dump_statuses id "statuses" registry

let auth02 () =
  let id = "auth02" in
  let registry, _store, _intid = auth_setup () in
  let plan name ?interactive () =
    match Mcp_wiring.plan_auth ?interactive registry name with
    | Ok p -> dump_plan id ("plan." ^ name) p
    | Error e -> kv id ("plan." ^ name ^ ".err") e
  in
  plan "missing" ();
  plan "loc" ();
  plan "cweb" ();
  plan "bweb" ();
  plan "aweb" ();
  plan "aweb" ~interactive:false ();
  plan "idweb" ();
  plan "cmdweb" ()

let auth03 () =
  let id = "auth03" in
  let registry, store, aweb_int = auth_setup () in
  (* needs_auth with a kept credential warns *)
  let bweb_int =
    Mcp_wiring.integration_id ~name:"bweb" ~url:"https://example.com/bweb"
  in
  ignore
    (Credential.create store ~id:"cred_auth_b" ~label:"bweb" ~integration_id:bweb_int
       (oauth_cred "tok-b"));
  (match Mcp_wiring.plan_auth registry "bweb" with
   | Ok p -> dump_plan id "bweb_needs" p
   | Error e -> kv id "bweb_needs.err" e);
  (match Mcp_wiring.plan_auth ~interactive:false registry "bweb" with
   | Ok p -> dump_plan id "bweb_needs_noninteractive" p
   | Error e -> kv id "bweb_needs_noninteractive.err" e);
  (* multiple previous rows *)
  ignore
    (Credential.create store ~id:"cred_auth_a2" ~label:"aweb 2"
       ~integration_id:aweb_int (oauth_cred "tok-a2"));
  (match Mcp_wiring.plan_auth registry "aweb" with
   | Ok p -> dump_plan id "aweb_multi" p
   | Error e -> kv id "aweb_multi.err" e)

let auth04 () =
  let id = "auth04" in
  let registry, _store, _intid = auth_setup () in
  (match Mcp_wiring.start_auth ~interactive:false registry None with
   | Ok _ -> kv id "noninteractive" "ok"
   | Error e -> kv id "noninteractive.err" e);
  (match Mcp_wiring.start_auth registry None with
   | Ok (Mcp_wiring.Auth_pick choices) ->
       kv id "pick" "pick";
       list_lines id "pick.choices" choices (dump_choice id)
   | Ok (Mcp_wiring.Auth_no_servers text) -> kv id "pick.no_servers" text
   | Ok (Mcp_wiring.Auth_plan p) -> dump_plan id "pick.plan" p
   | Error e -> kv id "pick.err" e);
  (match Mcp_wiring.start_auth registry (Some "aweb") with
   | Ok (Mcp_wiring.Auth_plan p) -> dump_plan id "named" p
   | Ok _ -> kv id "named" "other"
   | Error e -> kv id "named.err" e);
  (match Mcp_wiring.start_auth registry (Some "missing") with
   | Ok _ -> kv id "named_missing" "ok"
   | Error e -> kv id "named_missing.err" e);
  (* no choices at all *)
  let empty_registry =
    mk_registry ~version:"v-auth04b" (fresh_store ()) [ ("loc", local_cfg [ "srv" ]) ]
  in
  (match Mcp_wiring.start_auth empty_registry None with
   | Ok (Mcp_wiring.Auth_no_servers text) -> kv id "no_servers" text
   | Ok _ -> kv id "no_servers" "other"
   | Error e -> kv id "no_servers.err" e)

let auth05 () =
  let id = "auth05" in
  let registry, store, aweb_int = auth_setup () in
  (match Mcp_wiring.plan_auth registry "aweb" with
   | Error e -> kv id "plan.err" e
   | Ok plan -> (
       match
         Mcp_wiring.complete_auth registry plan
           ~authorize:(fun _ -> Ok (oauth_cred "tok-new"))
       with
       | Ok entry ->
           dump_cred_entry id "entry" entry;
           dump_cred_rows id "rows" store aweb_int;
           dump_find id "server" registry "aweb"
       | Error e -> kv id "complete.err" e));
  (* failed authorize keeps rows *)
  (match Mcp_wiring.plan_auth registry "aweb" with
   | Error e -> kv id "plan2.err" e
   | Ok plan -> (
       match
         Mcp_wiring.complete_auth registry plan
           ~authorize:(fun _ -> Error "user cancelled")
       with
       | Ok _ -> kv id "complete2" "ok"
       | Error e ->
           kv id "complete2.err" e;
           dump_cred_rows id "rows2" store aweb_int));
  (* authorize sees the plan *)
  (match Mcp_wiring.plan_auth registry "bweb" with
   | Error e -> kv id "plan3.err" e
   | Ok plan -> (
       match
         Mcp_wiring.complete_auth registry plan ~authorize:(fun p ->
             kv id "authorize.integration" p.integration_id;
             kv id "authorize.method" p.method_id;
             Ok (Credential.Key { key = "k-new"; metadata = None }))
       with
       | Ok entry ->
           dump_cred_entry id "entry3" entry;
           dump_cred_rows id "rows3" store
             (Mcp_wiring.integration_id ~name:"bweb" ~url:"https://example.com/bweb")
       | Error e -> kv id "complete3.err" e))

let auth06 () =
  let id = "auth06" in
  let registry, store, aweb_int = auth_setup () in
  kv_result id "missing" (Mcp_wiring.logout registry "missing");
  kv_result id "local" (Mcp_wiring.logout registry "loc");
  kv_result id "no_rows" (Mcp_wiring.logout registry "bweb");
  kv_result id "removed" (Mcp_wiring.logout registry "aweb");
  dump_cred_rows id "rows" store aweb_int;
  dump_find id "server" registry "aweb";
  dump_close id [ "aweb" ];
  kv_result id "again" (Mcp_wiring.logout registry "aweb");
  kv_result id "oauth_disabled" (Mcp_wiring.logout registry "cweb");
  kv_result id "identity" (Mcp_wiring.logout registry "idweb")

let auth07 () =
  reset_all ();
  let id = "auth07" in
  let store = fresh_store () in
  let url = "https://example.com/auth07" in
  let intid = Mcp_wiring.integration_id ~name:"swweb" ~url in
  ignore
    (Credential.create store ~id:"cred_sw_a" ~label:"a" ~integration_id:intid
       (oauth_cred "tok-a"));
  script_remote_connect_ok "swweb" [ mktool ~server:"swweb" "ping" ];
  let registry =
    mk_registry ~version:"v-auth07" store [ ("swweb", remote_cfg url) ]
  in
  ignore (Mcp_wiring.connect_one registry "swweb");
  dump_find id "before" registry "swweb";
  registry.started <- false;
  ignore
    (Credential.create store ~id:"cred_sw_b" ~label:"b" ~integration_id:intid
       (oauth_cred "tok-b"));
  Mcp_remote.script_set_connect "swweb" [ remote_ok () ];
  Mcp_remote.script_set_tools "swweb" [ Ok [ mktool ~server:"swweb" "ping2" ] ];
  Mcp_remote.script_set_prompts "swweb" [ Ok [] ];
  Mcp_remote.script_set_skills "swweb" [ Ok [] ];
  (match Mcp_wiring.find registry "swweb" with
   | Some s -> Mcp_wiring.switch_credential registry s
   | None -> ());
  dump_find id "after_switch" registry "swweb";
  dump_changed id "changed" registry;
  dump_remote_logs id;
  dump_close id [ "swweb" ];
  (* reauthenticate no-ops *)
  Mcp_wiring.reauthenticate registry "missing";
  Mcp_wiring.reauthenticate registry "swweb";
  dump_find id "after_reauth_noop" registry "swweb";
  (* reauthenticate when the account changed under needs_auth *)
  Mcp_remote.script_set_connect "swweb"
    [
      Mcp_remote.RConnect_unauthorized
        {
          challenge = { resource_metadata_url = None; scope = None };
          modern = true;
          title = None;
          instructions = None;
          caps = full_caps;
        };
    ];
  ignore (Credential.remove store "cred_sw_b");
  ignore (Credential.remove store "cred_sw_a");
  kv_result_u id "to_needs" (Mcp_wiring.connect_one registry "swweb");
  dump_find id "needs" registry "swweb";
  registry.started <- false;
  ignore
    (Credential.create store ~id:"cred_sw_c" ~label:"c" ~integration_id:intid
       (oauth_cred "tok-c"));
  Mcp_remote.script_set_connect "swweb" [ remote_ok () ];
  Mcp_remote.script_set_tools "swweb" [ Ok [ mktool ~server:"swweb" "ping3" ] ];
  Mcp_remote.script_set_prompts "swweb" [ Ok [] ];
  Mcp_remote.script_set_skills "swweb" [ Ok [] ];
  Mcp_wiring.reauthenticate registry "swweb";
  dump_find id "reauthenticated" registry "swweb";
  Mcp_wiring.reauthenticate registry "swweb";
  dump_find id "reauth_again" registry "swweb";
  dump_remote_logs id

let auth08 () =
  reset_all ();
  let id = "auth08" in
  let store = fresh_store () in
  let url = "https://example.com/auth08" in
  let intid = Mcp_wiring.integration_id ~name:"apweb" ~url in
  let registry =
    mk_registry ~version:"v-auth08" store [ ("apweb", remote_cfg url) ]
  in
  let server = Option.get (Mcp_wiring.find registry "apweb") in
  let provider = Mcp_wiring.auth_provider registry server in
  let challenge : Mcp_remote.challenge =
    { resource_metadata_url = None; scope = None }
  in
  kvopt id "token_none" (provider.token ());
  kv_result_u id "unauth_none" (provider.on_unauthorized challenge);
  ignore
    (Credential.create store ~id:"cred_ap_k" ~label:"k" ~integration_id:intid
       (Credential.Key { key = "sk"; metadata = None }));
  kvopt id "token_key" (provider.token ());
  ignore (Credential.remove store "cred_ap_k");
  ignore
    (Credential.create store ~id:"cred_ap_o" ~label:"o" ~integration_id:intid
       (oauth_cred ~expires:4102444800000 "tok-valid"));
  kvopt id "token_valid" (provider.token ());
  kv_result_u id "unauth_no_refresh" (provider.on_unauthorized challenge);
  dump_cred_rows id "rows_after_signout" store intid;
  (* refresh success on unauthorized *)
  let send, requests =
    refresh_recorder
      [ Ok (200, {|{"access_token":"tok-r2","refresh_token":"rt-2"}|}) ]
  in
  let registry2 =
    mk_registry ~version:"v-auth08b" ~refresh_send:send store
      [ ("apweb", remote_cfg url) ]
  in
  let server2 = Option.get (Mcp_wiring.find registry2 "apweb") in
  let provider2 = Mcp_wiring.auth_provider registry2 server2 in
  ignore
    (Credential.create store ~id:"cred_ap_r" ~label:"r" ~integration_id:intid
       (oauth_cred ~refresh:"rt-1" ~expires:4102444800000
          ~metadata:
            (oauth_meta ~client_id:"cid" ~auth_server:"https://auth.example.com" ())
          "tok-r1"));
  kv_result_u id "unauth_refresh_ok" (provider2.on_unauthorized challenge);
  kvopt id "token_after_refresh" (provider2.token ());
  dump_refresh id "refresh" requests;
  dump_cred_rows id "rows" store intid;
  (* refresh rejected signs out *)
  let send3, _requests3 = refresh_recorder [ Error "invalid_client" ] in
  let registry3 =
    mk_registry ~version:"v-auth08c" ~refresh_send:send3 store
      [ ("apweb", remote_cfg url) ]
  in
  let provider3 =
    Mcp_wiring.auth_provider registry3 (Option.get (Mcp_wiring.find registry3 "apweb"))
  in
  kv_result_u id "unauth_rejected" (provider3.on_unauthorized challenge);
  dump_cred_rows id "rows3" store intid;
  (* transient refresh failure keeps rows *)
  ignore
    (Credential.create store ~id:"cred_ap_t" ~label:"t" ~integration_id:intid
       (oauth_cred ~refresh:"rt-t" ~expires:4102444800000
          ~metadata:
            (oauth_meta ~client_id:"cid" ~auth_server:"https://auth.example.com" ())
          "tok-t"));
  let send4, _requests4 = refresh_recorder [ Error "net down" ] in
  let registry4 =
    mk_registry ~version:"v-auth08d" ~refresh_send:send4 store
      [ ("apweb", remote_cfg url) ]
  in
  let provider4 =
    Mcp_wiring.auth_provider registry4 (Option.get (Mcp_wiring.find registry4 "apweb"))
  in
  kv_result_u id "unauth_transient" (provider4.on_unauthorized challenge);
  dump_cred_rows id "rows4" store intid;
  (* refresh ahead spent: second token() does not refresh again *)
  let send5, requests5 =
    refresh_recorder
      [ Ok (200, {|{"access_token":"tok-s2","refresh_token":"rt-s2"}|}) ]
  in
  let registry5 =
    mk_registry ~version:"v-auth08e" ~refresh_send:send5 store
      [ ("apweb", remote_cfg url) ]
  in
  let provider5 =
    Mcp_wiring.auth_provider registry5 (Option.get (Mcp_wiring.find registry5 "apweb"))
  in
  ignore (Credential.remove store "cred_ap_t");
  ignore
    (Credential.create store ~id:"cred_ap_s" ~label:"s" ~integration_id:intid
       (oauth_cred ~refresh:"rt-s1" ~expires:1000
          ~metadata:
            (oauth_meta ~client_id:"cid" ~auth_server:"https://auth.example.com" ())
          "tok-s1"));
  kvopt id "token_ahead1" (provider5.token ());
  kvopt id "token_ahead2" (provider5.token ());
  dump_refresh id "refresh5" requests5

(* ---------- prompts ---------- *)

let prompt_setup () =
  reset_all ();
  Mcp.script_set_connect "pa" [ local_ok () ];
  Mcp.script_set_tools "pa" [ Ok [ mktool ~server:"pa" "echo" ] ];
  Mcp.script_set_prompts "pa"
    [
      Ok
        [
          mkprompt ~server:"pa" ~description:"Greet"
            ~arguments:
              [
                prompt_arg ~required:true "name";
                prompt_arg "style";
                prompt_arg ~required:false "lang";
              ]
            "greet";
          mkprompt ~server:"pa" "aaa";
        ];
    ];
  Mcp.script_set_skills "pa" [ Ok [] ];
  Mcp.script_set_connect "pb" [ local_ok () ];
  Mcp.script_set_tools "pb" [ Ok [] ];
  Mcp.script_set_prompts "pb"
    [ Ok [ mkprompt ~server:"pb" "greet"; mkprompt ~server:"pb" "zzz" ] ];
  Mcp.script_set_skills "pb" [ Ok [] ];
  let registry =
    mk_registry ~version:"v-prompt" (fresh_store ())
      [ ("pb", local_cfg [ "srv" ]); ("pa", local_cfg [ "srv" ]) ]
  in
  ignore (Mcp_wiring.connect_all registry);
  registry

let dump_prompt_result id key (r : Mcp.prompt_result) =
  kvopt id (key ^ ".desc") r.description;
  list_lines id (key ^ ".messages") r.messages (fun k (m : Mcp.prompt_message) ->
      kv id (k ^ ".role") m.role;
      kvj id (k ^ ".content") m.content;
      kv id (k ^ ".text") (Mcp.prompt_message_text m.content));
  kvj id (key ^ ".raw") r.raw

let prompt01 () =
  let id = "prompt01" in
  let registry = prompt_setup () in
  dump_prompts id "prompts" (Mcp_wiring.prompts registry);
  dump_local_logs id

let prompt02 () =
  let id = "prompt02" in
  let registry = prompt_setup () in
  Mcp.script_set_prompt_get "pa"
    [
      Mcp.SPrompt_ok
        {
          description = Some "A greeting";
          messages =
            [
              { role = "user"; content = text_block "Hello bob" };
              {
                role = "assistant";
                content =
                  Json.Object
                    [
                      ("type", Json.String "resource");
                      ( "resource",
                        Json.Object
                          [
                            ("uri", Json.String "file:///g");
                            ("text", Json.String "embedded text");
                          ] );
                    ];
              };
              {
                role = "user";
                content =
                  Json.Object
                    [
                      ("type", Json.String "image");
                      ("data", Json.String "aGk=");
                      ("mimeType", Json.String "image/png");
                    ];
              };
            ];
          raw = jparse {|{"description":"A greeting"}|};
        };
      Mcp.SPrompt_err "prompt exploded";
    ];
  (match
     Mcp_wiring.prompt registry ~server:"pa" ~name:"greet"
       ~args:[ ("name", "bob"); ("style", "formal") ]
   with
   | Ok (Some r) -> dump_prompt_result id "get" r
   | Ok None -> kv id "get" "none"
   | Error e -> kv id "get.err" e);
  (match Mcp_wiring.prompt registry ~server:"pa" ~name:"greet" ~args:[] with
   | Ok (Some r) -> dump_prompt_result id "get_err" r
   | Ok None -> kv id "get_err" "none"
   | Error e -> kv id "get_err.err" e);
  (match Mcp_wiring.prompt registry ~server:"ghost" ~name:"greet" ~args:[] with
   | Ok _ -> kv id "missing_server" "ok"
   | Error e -> kv id "missing_server.err" e);
  let registry2 =
    mk_registry ~version:"v-prompt02b" (fresh_store ()) [ ("pa", local_cfg [ "srv" ]) ]
  in
  (match Mcp_wiring.prompt registry2 ~server:"pa" ~name:"greet" ~args:[] with
   | Ok None -> kv id "unconnected" "none"
   | Ok (Some _) -> kv id "unconnected" "some"
   | Error e -> kv id "unconnected.err" e);
  dump_local_logs id

let prompt03 () =
  let id = "prompt03" in
  let registry = prompt_setup () in
  Mcp.script_set_prompts "pa"
    [ Ok [ mkprompt ~server:"pa" "greet"; mkprompt ~server:"pa" "newone" ] ];
  Mcp.script_fire_prompts_changed "pa";
  dump_prompts id "prompts" (Mcp_wiring.prompts registry);
  (* second read does not relist *)
  dump_prompts id "prompts2" (Mcp_wiring.prompts registry);
  dump_local_logs id;
  dump_changed id "changed" registry

let prompt04 () =
  let id = "prompt04" in
  let registry = prompt_setup () in
  let greet =
    List.find
      (fun (p : Mcp.prompt) -> p.server = "pa" && p.name = "greet")
      (Mcp_wiring.prompts registry)
  in
  Mcp.script_set_prompt_get "pa"
    [
      Mcp.SPrompt_ok
        {
          description = None;
          messages =
            [
              { role = "user"; content = text_block "Hello bob" };
              { role = "user"; content = text_block "  spaced  " };
            ];
          raw = Json.Null;
        };
      Mcp.SPrompt_ok
        {
          description = None;
          messages = [ { role = "user"; content = text_block "quoted one" } ];
          raw = Json.Null;
        };
      Mcp.SPrompt_err "backend down";
    ];
  kv_result id "positional"
    (Mcp_wiring.execute_prompt_command registry greet "bob formal");
  kv_result id "quoted"
    (Mcp_wiring.execute_prompt_command registry greet "\"bob smith\"");
  kv_result id "missing_required"
    (Mcp_wiring.execute_prompt_command registry greet "");
  kv_result id "backend_err"
    (Mcp_wiring.execute_prompt_command registry greet "bob");
  let ghost_prompt = mkprompt ~server:"ghost" "greet" in
  kv_result id "ghost_server"
    (Mcp_wiring.execute_prompt_command registry ghost_prompt "bob");
  let registry2 =
    mk_registry ~version:"v-prompt04b" (fresh_store ()) [ ("pa", local_cfg [ "srv" ]) ]
  in
  kv_result id "unconnected"
    (Mcp_wiring.execute_prompt_command registry2 greet "bob");
  (* optional-only prompt: no args is fine *)
  let aaa =
    List.find
      (fun (p : Mcp.prompt) -> p.server = "pa" && p.name = "aaa")
      (Mcp_wiring.prompts registry)
  in
  Mcp.script_set_prompt_get "pa"
    [
      Mcp.SPrompt_ok
        {
          description = None;
          messages = [ { role = "user"; content = text_block "aaa!" } ];
          raw = Json.Null;
        };
    ];
  kv_result id "optional_only"
    (Mcp_wiring.execute_prompt_command registry aaa "extra args ignored");
  dump_local_logs id

let prompt05 () =
  let id = "prompt05" in
  let p1 = mkprompt ~server:"a b" "x.y" in
  let p2 = mkprompt ~server:"a_b" "x_y" in
  kv id "p1" (Mcp_wiring.prompt_command_name p1);
  kv id "p2" (Mcp_wiring.prompt_command_name p2);
  kvb id "collide"
    (Mcp_wiring.prompt_command_name p1 = Mcp_wiring.prompt_command_name p2);
  (* remote prompt get + errors *)
  reset_all ();
  Mcp_remote.script_set_connect "rp" [ remote_ok () ];
  Mcp_remote.script_set_tools "rp" [ Ok [] ];
  Mcp_remote.script_set_prompts "rp" [ Ok [ mkprompt ~server:"rp" "greet" ] ];
  Mcp_remote.script_set_skills "rp" [ Ok [] ];
  Mcp_remote.script_set_prompt_get "rp"
    [
      Mcp_remote.RPrompt_ok
        {
          description = Some "remote";
          messages = [ { role = "user"; content = text_block "hi remote" } ];
          raw = Json.Null;
        };
      Mcp_remote.RPrompt_err (Mcp_remote.Rpc_code { code = -32602; message = "bad args" });
      Mcp_remote.RPrompt_err (Mcp_remote.Http { status = 404; message = "no prompt" });
    ];
  let registry =
    mk_registry ~version:"v-prompt05" (fresh_store ())
      [ ("rp", remote_cfg ~pool:false "https://example.com/rp") ]
  in
  ignore (Mcp_wiring.connect_one registry "rp");
  (match Mcp_wiring.prompt registry ~server:"rp" ~name:"greet" ~args:[] with
   | Ok (Some r) -> dump_prompt_result id "remote_get" r
   | Ok None -> kv id "remote_get" "none"
   | Error e -> kv id "remote_get.err" e);
  (match Mcp_wiring.prompt registry ~server:"rp" ~name:"greet" ~args:[] with
   | Ok _ -> kv id "remote_err" "ok"
   | Error e -> kv id "remote_err.err" e);
  (match Mcp_wiring.prompt registry ~server:"rp" ~name:"greet" ~args:[] with
   | Ok _ -> kv id "remote_err2" "ok"
   | Error e -> kv id "remote_err2.err" e);
  dump_remote_logs id

let prompt06 () =
  reset_all ();
  let id = "prompt06" in
  Mcp.script_set_connect "pe" [ local_ok () ];
  Mcp.script_set_tools "pe" [ Ok [] ];
  Mcp.script_set_prompts "pe" [ Ok [ mkprompt ~server:"pe" "ask" ] ];
  Mcp.script_set_skills "pe" [ Ok [] ];
  Mcp.script_set_prompt_get "pe"
    [
      Mcp.SPrompt_elicit
        ( form_req ~id:"frm-prompt06" (),
          Mcp.SPrompt_ok
            {
              description = None;
              messages = [ { role = "user"; content = text_block "answered" } ];
              raw = Json.Null;
            } );
    ];
  let registry =
    mk_registry ~version:"v-prompt06"
      ~elicitation_ask:(fun _ -> Mcp.Answered [ ("name", Json.String "bob") ])
      (fresh_store ()) [ ("pe", local_cfg [ "srv" ]) ]
  in
  ignore (Mcp_wiring.connect_one registry "pe");
  (match Mcp_wiring.prompt registry ~server:"pe" ~name:"ask" ~args:[] with
   | Ok (Some r) -> dump_prompt_result id "get" r
   | Ok None -> kv id "get" "none"
   | Error e -> kv id "get.err" e);
  dump_local_logs id

(* ---------- resources ---------- *)

let res_setup () =
  reset_all ();
  Mcp.script_set_connect "ra" [ local_ok () ];
  Mcp.script_set_tools "ra" [ Ok [] ];
  Mcp.script_set_prompts "ra" [ Ok [] ];
  Mcp.script_set_skills "ra" [ Ok [] ];
  Mcp.script_set_resources "ra"
    [
      Ok
        [
          mkresource ~server:"ra" ~name:"zeta" "file:///z";
          mkresource ~server:"ra" ~name:"alpha" ~description:"A" ~mime_type:"text/plain" "file:///a";
          mkresource ~server:"ra" ~name:"alpha" "file:///a2";
        ];
    ];
  Mcp.script_set_templates "ra"
    [
      Ok
        [
          mktmpl ~server:"ra" ~name:"byid" "file:///{id}";
          mktmpl ~server:"ra" ~name:"aaa" "file:///a/{x}";
        ];
    ];
  Mcp.script_set_connect "rb" [ local_ok () ];
  Mcp.script_set_tools "rb" [ Ok [] ];
  Mcp.script_set_prompts "rb" [ Ok [] ];
  Mcp.script_set_skills "rb" [ Ok [] ];
  Mcp.script_set_resources "rb"
    [ Ok [ mkresource ~server:"rb" ~name:"mid" "db://mid" ] ];
  Mcp.script_set_templates "rb" [ Error "templates unsupported" ];
  let registry =
    mk_registry ~version:"v-res" (fresh_store ())
      [ ("rb", local_cfg [ "srv" ]); ("ra", local_cfg [ "srv" ]) ]
  in
  ignore (Mcp_wiring.connect_all registry);
  registry

let res01 () =
  let id = "res01" in
  let registry = res_setup () in
  (match Mcp_wiring.resources registry ~server:"ra" with
   | Ok c -> dump_catalog id "ra" c
   | Error e -> kv id "ra.err" e);
  (match Mcp_wiring.resources registry ~server:"rb" with
   | Ok c -> dump_catalog id "rb" c
   | Error e -> kv id "rb.err" e);
  (match Mcp_wiring.resources registry ~server:"ghost" with
   | Ok _ -> kv id "ghost" "ok"
   | Error e -> kv id "ghost.err" e);
  let registry2 =
    mk_registry ~version:"v-res01b" (fresh_store ()) [ ("ra", local_cfg [ "srv" ]) ]
  in
  (match Mcp_wiring.resources registry2 ~server:"ra" with
   | Ok c -> dump_catalog id "unconnected" c
   | Error e -> kv id "unconnected.err" e);
  dump_local_logs id

let res02 () =
  let id = "res02" in
  let registry = res_setup () in
  dump_catalog id "catalog" (Mcp_wiring.resource_catalog registry);
  (* a failing server contributes nothing *)
  Mcp.script_set_resources "ra"
    [ Error "resources exploded"; Error "resources exploded" ];
  Mcp.script_set_templates "ra" [ Ok [] ];
  Mcp.script_set_resources "rb"
    [ Ok [ mkresource ~server:"rb" ~name:"mid" "db://mid" ] ];
  Mcp.script_set_templates "rb" [ Ok [] ];
  dump_catalog id "catalog_after_fail" (Mcp_wiring.resource_catalog registry);
  (match Mcp_wiring.resources registry ~server:"ra" with
   | Ok _ -> kv id "ra_fail" "ok"
   | Error e -> kv id "ra_fail.err" e);
  dump_local_logs id

let res03 () =
  let id = "res03" in
  let registry = res_setup () in
  Mcp.script_set_read "ra"
    [
      Mcp.SRead_ok
        (Some
           {
             server = "ra";
             uri = "file:///a";
             contents =
               [
                 Mcp.Resource_text
                   {
                     uri = "file:///a";
                     text = "file body";
                     mime_type = Some "text/plain";
                     meta = None;
                   };
                 Mcp.Resource_blob
                   {
                     uri = "file:///a";
                     blob = "aGk=";
                     mime_type = Some "application/octet-stream";
                     meta = Some (jparse {|{"x":1}|});
                   };
               ];
           });
      Mcp.SRead_ok None;
      Mcp.SRead_err "read exploded";
    ];
  (match Mcp_wiring.read_resource registry ~server:"ra" ~uri:"file:///a" with
   | Ok (Some c) -> dump_resource_content id "read" c
   | Ok None -> kv id "read" "none"
   | Error e -> kv id "read.err" e);
  (match Mcp_wiring.read_resource registry ~server:"ra" ~uri:"file:///none" with
   | Ok None -> kv id "read_none" "none"
   | Ok (Some _) -> kv id "read_none" "some"
   | Error e -> kv id "read_none.err" e);
  (match Mcp_wiring.read_resource registry ~server:"ra" ~uri:"file:///err" with
   | Ok _ -> kv id "read_err" "ok"
   | Error e -> kv id "read_err.err" e);
  (match Mcp_wiring.read_resource registry ~server:"ghost" ~uri:"x" with
   | Ok _ -> kv id "ghost" "ok"
   | Error e -> kv id "ghost.err" e);
  let registry2 =
    mk_registry ~version:"v-res03b" (fresh_store ()) [ ("ra", local_cfg [ "srv" ]) ]
  in
  (match Mcp_wiring.read_resource registry2 ~server:"ra" ~uri:"file:///a" with
   | Ok None -> kv id "unconnected" "none"
   | Ok (Some _) -> kv id "unconnected" "some"
   | Error e -> kv id "unconnected.err" e);
  dump_local_logs id

let res04 () =
  reset_all ();
  let id = "res04" in
  (* server without the resources capability: read resolves None *)
  Mcp.script_set_connect "nocap" [ local_ok ~caps:[] () ];
  Mcp.script_set_tools "nocap" [ Ok [] ];
  Mcp.script_set_prompts "nocap" [ Ok [] ];
  Mcp.script_set_skills "nocap" [ Ok [] ];
  Mcp.script_set_resources "nocap" [ Ok [ mkresource ~server:"nocap" ~name:"x" "file:///x" ] ];
  Mcp.script_set_templates "nocap" [ Ok [] ];
  let registry =
    mk_registry ~version:"v-res04" (fresh_store ()) [ ("nocap", local_cfg [ "srv" ]) ]
  in
  ignore (Mcp_wiring.connect_one registry "nocap");
  (match Mcp_wiring.read_resource registry ~server:"nocap" ~uri:"file:///x" with
   | Ok None -> kv id "read" "none"
   | Ok (Some _) -> kv id "read" "some"
   | Error e -> kv id "read.err" e);
  (match Mcp_wiring.resources registry ~server:"nocap" with
   | Ok c -> dump_catalog id "catalog" c
   | Error e -> kv id "catalog.err" e);
  dump_local_logs id

let res05 () =
  reset_all ();
  let id = "res05" in
  Mcp_remote.script_set_connect "rr" [ remote_ok () ];
  Mcp_remote.script_set_tools "rr" [ Ok [] ];
  Mcp_remote.script_set_prompts "rr" [ Ok [] ];
  Mcp_remote.script_set_skills "rr" [ Ok [] ];
  Mcp_remote.script_set_resources "rr"
    [ Ok [ mkresource ~server:"rr" ~name:"doc" "https://example.com/doc" ] ];
  Mcp_remote.script_set_templates "rr" [ Ok [] ];
  Mcp_remote.script_set_read "rr"
    [
      Mcp_remote.RRead_elicit
        ( form_req ~id:"frm-res05" (),
          Mcp_remote.RRead_ok
            (Some
               {
                 server = "rr";
                 uri = "https://example.com/doc";
                 contents =
                   [
                     Mcp.Resource_text
                       {
                         uri = "https://example.com/doc";
                         text = "remote body";
                         mime_type = None;
                         meta = None;
                       };
                   ];
               }) );
      Mcp_remote.RRead_err (Mcp_remote.Http { status = 403; message = "forbidden" });
    ];
  let registry =
    mk_registry ~version:"v-res05"
      ~elicitation_ask:(fun _ -> Mcp.Not_answered)
      (fresh_store ())
      [ ("rr", remote_cfg ~pool:false "https://example.com/rr") ]
  in
  ignore (Mcp_wiring.connect_one registry "rr");
  (match Mcp_wiring.read_resource registry ~server:"rr" ~uri:"https://example.com/doc" with
   | Ok (Some c) -> dump_resource_content id "read" c
   | Ok None -> kv id "read" "none"
   | Error e -> kv id "read.err" e);
  (match Mcp_wiring.read_resource registry ~server:"rr" ~uri:"https://example.com/doc" with
   | Ok _ -> kv id "read_err" "ok"
   | Error e -> kv id "read_err.err" e);
  dump_remote_logs id

(* ---------- apps ---------- *)

let app_authorize_recorder replies =
  let queue = ref replies in
  let seen = ref [] in
  let authorize ~action ~resources ~save ~metadata =
    seen := !seen @ [ (action, resources, save, metadata) ];
    match !queue with
    | r :: rest ->
        queue := rest;
        r
    | [] -> `Allow
  in
  (authorize, seen)

let dump_authorize_seen id key seen =
  list_lines id key !seen (fun k (action, resources, save, metadata) ->
      kv id (k ^ ".action") action;
      str_list id (k ^ ".resources") resources;
      str_list id (k ^ ".save") save;
      kvj id (k ^ ".metadata") metadata)

let app_setup () =
  reset_all ();
  Mcp.script_set_connect "app1" [ local_ok () ];
  Mcp.script_set_tools "app1"
    [
      Ok
        [
          mktool ~server:"app1"
            ~meta:(jparse {|{"ui":{"visibility":["app","model"],"resourceUri":"ui://app1/view"}}|})
            "both_tool";
          mktool ~server:"app1"
            ~meta:(jparse {|{"ui":{"visibility":["app"]}}|}) "app_tool";
          mktool ~server:"app1"
            ~meta:(jparse {|{"ui":{"visibility":["model"]}}|}) "model_tool";
        ];
    ];
  Mcp.script_set_prompts "app1" [ Ok [] ];
  Mcp.script_set_skills "app1" [ Ok [] ];
  Mcp.script_set_read "app1"
    [
      Mcp.SRead_ok
        (Some
           {
             server = "app1";
             uri = "ui://app1/view";
             contents =
               [
                 Mcp.Resource_text
                   {
                     uri = "ui://app1/view";
                     text = "<html>app</html>";
                     mime_type = Some "text/html;profile=mcp-app";
                     meta = None;
                   };
               ];
           });
      Mcp.SRead_ok
        (Some
           {
             server = "app1";
             uri = "file:///data";
             contents =
               [
                 Mcp.Resource_text
                   { uri = "file:///data"; text = "data"; mime_type = None; meta = None };
               ];
           });
      Mcp.SRead_ok None;
    ];
  let registry =
    mk_registry ~version:"v-app" (fresh_store ()) [ ("app1", local_cfg [ "srv" ]) ]
  in
  ignore (Mcp_wiring.connect_one registry "app1");
  registry

let app01 () =
  let id = "app01" in
  let registry = app_setup () in
  Mcp.script_set_call "app1"
    [
      Mcp.SCall_ok
        (call_ok
           ~blocks:[ text_block "app result" ]
           ~structured:(jparse {|{"v":2}|})
           ~meta:(jparse {|{"m":1}|})
           [ Mcp.Text "app result" ]);
      Mcp.SCall_ok (call_ok ~is_error:true [ Mcp.Text "app broke" ]);
      Mcp.SCall_err "transport down";
    ];
  let authorize, seen = app_authorize_recorder [ `Allow; `Allow; `Allow ] in
  kv_result id "call"
    (match
       Mcp_wiring.app_call registry ~authorize ~server:"app1" ~name:"app_tool"
         ~input:(jparse {|{"x":1}|})
     with
     | Ok v -> Ok (Json.to_string v)
     | Error e -> Error e);
  kv_result id "call_iserror"
    (match
       Mcp_wiring.app_call registry ~authorize ~server:"app1" ~name:"both_tool"
         ~input:Json.Null
     with
     | Ok v -> Ok (Json.to_string v)
     | Error e -> Error e);
  kv_result id "call_err"
    (match
       Mcp_wiring.app_call registry ~authorize ~server:"app1" ~name:"app_tool"
         ~input:Json.Null
     with
     | Ok v -> Ok (Json.to_string v)
     | Error e -> Error e);
  dump_authorize_seen id "authorize" seen;
  dump_local_logs id

let app02 () =
  let id = "app02" in
  let registry = app_setup () in
  let authorize, seen =
    app_authorize_recorder [ `Declined; `Blocked "policy says no" ]
  in
  kv_result id "declined"
    (match
       Mcp_wiring.app_call registry ~authorize ~server:"app1" ~name:"app_tool"
         ~input:Json.Null
     with
     | Ok v -> Ok (Json.to_string v)
     | Error e -> Error e);
  kv_result id "blocked"
    (match
       Mcp_wiring.app_call registry ~authorize ~server:"app1" ~name:"app_tool"
         ~input:Json.Null
     with
     | Ok v -> Ok (Json.to_string v)
     | Error e -> Error e);
  kv_result id "missing_tool"
    (match
       Mcp_wiring.app_call registry ~authorize ~server:"app1" ~name:"nope"
         ~input:Json.Null
     with
     | Ok v -> Ok (Json.to_string v)
     | Error e -> Error e);
  kv_result id "model_only"
    (match
       Mcp_wiring.app_call registry ~authorize ~server:"app1" ~name:"model_tool"
         ~input:Json.Null
     with
     | Ok v -> Ok (Json.to_string v)
     | Error e -> Error e);
  kv_result id "missing_server"
    (match
       Mcp_wiring.app_call registry ~authorize ~server:"ghost" ~name:"app_tool"
         ~input:Json.Null
     with
     | Ok v -> Ok (Json.to_string v)
     | Error e -> Error e);
  dump_authorize_seen id "authorize" seen;
  dump_local_logs id;
  (* apps disabled *)
  let registry2 =
    mk_registry ~version:"v-app02b" ~apps:false (fresh_store ())
      [ ("app1", local_cfg [ "srv" ]) ]
  in
  kv_result id "apps_off"
    (match
       Mcp_wiring.app_call registry2 ~authorize ~server:"app1" ~name:"app_tool"
         ~input:Json.Null
     with
     | Ok v -> Ok (Json.to_string v)
     | Error e -> Error e);
  dump_authorize_seen id "authorize2" seen

let app03 () =
  reset_all ();
  let id = "app03" in
  Mcp_remote.script_set_connect "rapp" [ remote_ok (); remote_ok () ];
  Mcp_remote.script_set_tools "rapp"
    [
      Ok
        [
          mktool ~server:"rapp"
            ~meta:(jparse {|{"ui":{"visibility":["app"]}}|}) "app_tool";
        ];
      Ok
        [
          mktool ~server:"rapp"
            ~meta:(jparse {|{"ui":{"visibility":["app"]}}|}) "app_tool";
        ];
    ];
  Mcp_remote.script_set_prompts "rapp" [ Ok []; Ok [] ];
  Mcp_remote.script_set_skills "rapp" [ Ok []; Ok [] ];
  Mcp_remote.script_set_call "rapp"
    [
      Mcp_remote.RCall_err (Mcp_remote.Session_expired { server = "rapp" });
      Mcp_remote.RCall_ok (call_ok [ Mcp.Text "recovered" ]);
      Mcp_remote.RCall_err
        (Mcp_remote.Needs_auth
           {
             server = "rapp";
             message = "login again";
             challenge = { resource_metadata_url = None; scope = None };
           });
    ];
  let registry =
    mk_registry ~version:"v-app03" (fresh_store ())
      [ ("rapp", remote_cfg ~pool:false "https://example.com/rapp") ]
  in
  ignore (Mcp_wiring.connect_one registry "rapp");
  let authorize, _seen = app_authorize_recorder [ `Allow; `Allow ] in
  kv_result id "recovered"
    (match
       Mcp_wiring.app_call registry ~authorize ~server:"rapp" ~name:"app_tool"
         ~input:Json.Null
     with
     | Ok v -> Ok (Json.to_string v)
     | Error e -> Error e);
  kv_result id "needs_auth"
    (match
       Mcp_wiring.app_call registry ~authorize ~server:"rapp" ~name:"app_tool"
         ~input:Json.Null
     with
     | Ok v -> Ok (Json.to_string v)
     | Error e -> Error e);
  dump_find id "server" registry "rapp";
  dump_remote_logs id

let app04 () =
  let id = "app04" in
  let registry = app_setup () in
  let authorize, seen =
    app_authorize_recorder [ `Allow; `Declined; `Blocked "no reads" ]
  in
  (match
     Mcp_wiring.app_resource registry ~authorize ~server:"app1"
       ~uri:"ui://app1/view"
   with
   | Ok c -> dump_resource_content id "ui" c
   | Error e -> kv id "ui.err" e);
  (match
     Mcp_wiring.app_resource registry ~authorize ~server:"app1"
       ~uri:"file:///data"
   with
   | Ok c -> dump_resource_content id "file" c
   | Error e -> kv id "file.err" e);
  (match
     Mcp_wiring.app_resource registry ~authorize ~server:"app1"
       ~uri:"file:///data"
   with
   | Ok c -> dump_resource_content id "declined" c
   | Error e -> kv id "declined.err" e);
  (match
     Mcp_wiring.app_resource registry ~authorize ~server:"app1"
       ~uri:"file:///data"
   with
   | Ok c -> dump_resource_content id "blocked" c
   | Error e -> kv id "blocked.err" e);
  (match
     Mcp_wiring.app_resource registry ~authorize ~server:"app1"
       ~uri:"file:///missing"
   with
   | Ok c -> dump_resource_content id "missing" c
   | Error e -> kv id "missing.err" e);
  (match
     Mcp_wiring.app_resource registry ~authorize ~server:"ghost" ~uri:"ui://x"
   with
   | Ok c -> dump_resource_content id "ghost" c
   | Error e -> kv id "ghost.err" e);
  dump_authorize_seen id "authorize" seen;
  dump_local_logs id

(* ---------- skills ---------- *)

let skill_setup () =
  reset_all ();
  let hello_text = "name: hello\ndescription: Say hello\nBody text\n" in
  let guide_text = "Guide body\n" in
  let skill =
    mkskill_files ~uri:"skill://sk/hello/SKILL.md" ~name:"hello"
      ~desc:"Say hello"
      [
        ("skill://sk/hello/SKILL.md", hello_text);
        ("skill://sk/hello/docs/guide.md", guide_text);
      ]
  in
  Mcp.script_set_connect "sk" [ local_ok () ];
  Mcp.script_set_tools "sk" [ Ok [] ];
  Mcp.script_set_prompts "sk" [ Ok [] ];
  Mcp.script_set_skills "sk"
    [
      Ok
        [
          skill;
          mkskill_dynamic ~uri:"skill://sk/dyn/SKILL.md" ~name:"dyn" ~desc:"Dynamic";
        ];
    ];
  Mcp.script_set_connect "nosk" [ local_ok ~caps:[] () ];
  Mcp.script_set_tools "nosk" [ Ok [] ];
  Mcp.script_set_prompts "nosk" [ Ok [] ];
  Mcp.script_set_skills "nosk" [ Ok [] ];
  let registry =
    mk_registry ~version:"v-skill" (fresh_store ())
      [ ("sk", local_cfg [ "srv" ]); ("nosk", local_cfg [ "srv" ]) ]
  in
  ignore (Mcp_wiring.connect_all registry);
  (registry, skill, hello_text, guide_text)

let skill01 () =
  let id = "skill01" in
  let registry, _skill, _h, _g = skill_setup () in
  list_lines id "skills" (Mcp_wiring.skills registry) (fun k (name, s) ->
      kv id (k ^ ".server") name;
      dump_skill id k s);
  dump_find id "nosk" registry "nosk";
  dump_local_logs id

let skill02 () =
  let id = "skill02" in
  let registry, skill, _h, _g = skill_setup () in
  Mcp.script_set_skills_get "sk" [ Ok skill; Error "no such skill" ];
  (match Mcp_wiring.get_skill registry ~server:"sk" ~uri:"skill://sk/hello/SKILL.md" with
   | Ok s -> dump_skill id "get" s
   | Error e -> kv id "get.err" e);
  (match Mcp_wiring.get_skill registry ~server:"sk" ~uri:"skill://sk/nope/SKILL.md" with
   | Ok s -> dump_skill id "get_err" s
   | Error e -> kv id "get_err.err" e);
  (match Mcp_wiring.get_skill registry ~server:"ghost" ~uri:"x" with
   | Ok _ -> kv id "ghost" "ok"
   | Error e -> kv id "ghost.err" e);
  (match Mcp_wiring.get_skill registry ~server:"nosk" ~uri:"x" with
   | Ok _ -> kv id "not_offered" "ok"
   | Error e -> kv id "not_offered.err" e);
  let registry2 =
    mk_registry ~version:"v-skill02b" (fresh_store ()) [ ("sk", local_cfg [ "srv" ]) ]
  in
  (match Mcp_wiring.get_skill registry2 ~server:"sk" ~uri:"x" with
   | Ok _ -> kv id "unconnected" "ok"
   | Error e -> kv id "unconnected.err" e);
  dump_local_logs id

let dump_skill_read id key = function
  | Ok (f : Mcp.skill_file) ->
      kv id (key ^ ".kind") "ok";
      kv id (key ^ ".uri") f.uri;
      kvopt id (key ^ ".text") f.text;
      kvopt id (key ^ ".blob") f.blob
  | Error (`Failed msg) ->
      kv id (key ^ ".kind") "failed";
      kv id (key ^ ".msg") msg
  | Error (`Mismatch (m : Mcp.skill_mismatch)) ->
      kv id (key ^ ".kind") "mismatch";
      kv id (key ^ ".uri") m.uri;
      kv id (key ^ ".check")
        (match m.check with
         | `Unlisted -> "unlisted"
         | `Size -> "size"
         | `Digest -> "digest"
         | `Frontmatter -> "frontmatter");
      kv id (key ^ ".msg") m.message

let skill03 () =
  let id = "skill03" in
  let registry, skill, hello_text, guide_text = skill_setup () in
  Mcp.script_set_skills_read "sk"
    [
      Ok { Mcp.uri = "skill://sk/hello/SKILL.md"; text = Some hello_text; blob = None };
      Ok { Mcp.uri = "skill://sk/hello/docs/guide.md"; text = Some guide_text; blob = None };
      Error (`Failed "read exploded");
      Error
        (`Mismatch
          {
            uri = "skill://sk/hello/SKILL.md";
            check = `Digest;
            message = "digest mismatch";
          });
      Error
        (`Mismatch
          {
            uri = "skill://sk/hello/docs/guide.md";
            check = `Size;
            message = "size mismatch";
          });
      Error
        (`Mismatch
          {
            uri = "skill://sk/hello/other.md";
            check = `Unlisted;
            message = "not listed";
          });
      Error
        (`Mismatch
          {
            uri = "skill://sk/hello/SKILL.md";
            check = `Frontmatter;
            message = "frontmatter mismatch";
          });
      Ok { Mcp.uri = "skill://sk/hello/SKILL.md"; text = None; blob = Some "aGk=" };
    ];
  dump_skill_read id "read_default"
    (Mcp_wiring.read_skill registry ~server:"sk" skill ());
  dump_skill_read id "read_ref"
    (Mcp_wiring.read_skill registry ~server:"sk" skill ~ref:"docs/guide.md" ());
  dump_skill_read id "read_failed"
    (Mcp_wiring.read_skill registry ~server:"sk" skill ());
  dump_skill_read id "mismatch_digest"
    (Mcp_wiring.read_skill registry ~server:"sk" skill ());
  dump_skill_read id "mismatch_size"
    (Mcp_wiring.read_skill registry ~server:"sk" skill ());
  dump_skill_read id "mismatch_unlisted"
    (Mcp_wiring.read_skill registry ~server:"sk" skill ());
  dump_skill_read id "mismatch_frontmatter"
    (Mcp_wiring.read_skill registry ~server:"sk" skill ());
  dump_skill_read id "read_blob"
    (Mcp_wiring.read_skill registry ~server:"sk" skill ());
  dump_skill_read id "ghost"
    (Mcp_wiring.read_skill registry ~server:"ghost" skill ());
  let registry2 =
    mk_registry ~version:"v-skill03b" (fresh_store ()) [ ("sk", local_cfg [ "srv" ]) ]
  in
  dump_skill_read id "unconnected"
    (Mcp_wiring.read_skill registry2 ~server:"sk" skill ());
  dump_local_logs id

let skill04 () =
  let id = "skill04" in
  let registry, _skill, _h, _g = skill_setup () in
  Mcp.script_set_skills "sk"
    [ Ok [ mkskill_dynamic ~uri:"skill://sk/new/SKILL.md" ~name:"new" ~desc:"New" ] ];
  Mcp.script_fire_resources_changed "sk";
  list_lines id "skills" (Mcp_wiring.skills registry) (fun k (name, s) ->
      kv id (k ^ ".server") name;
      dump_skill id k s);
  dump_changed id "changed" registry;
  dump_local_logs id

(* ---------- events ---------- *)

let dump_event_type id key (e : Mcp.event_type) =
  kv id (key ^ ".name") e.name;
  kvopt id (key ^ ".desc") e.description;
  str_list id (key ^ ".delivery") e.delivery;
  kvj id (key ^ ".input_schema") e.input_schema;
  kvj id (key ^ ".payload_schema") e.payload_schema

let dump_event_message id key = function
  | Mcp.Event_active { cursor; truncated } ->
      kv id (key ^ ".kind") "active";
      kvopt id (key ^ ".cursor") cursor;
      kvb id (key ^ ".truncated") truncated
  | Mcp.Event_event { event_id; name; timestamp; data; cursor } ->
      kv id (key ^ ".kind") "event";
      kv id (key ^ ".event_id") event_id;
      kv id (key ^ ".name") name;
      kv id (key ^ ".timestamp") timestamp;
      kvj id (key ^ ".data") data;
      kvopt id (key ^ ".cursor") cursor
  | Mcp.Event_heartbeat { cursor } ->
      kv id (key ^ ".kind") "heartbeat";
      kvopt id (key ^ ".cursor") cursor
  | Mcp.Event_error_message e ->
      kv id (key ^ ".kind") "error";
      kvi id (key ^ ".code") e.code;
      kv id (key ^ ".message") e.message;
      kvoptj id (key ^ ".data") e.data

let ev_setup () =
  reset_all ();
  Mcp.script_set_connect "ev" [ local_ok () ];
  Mcp.script_set_tools "ev" [ Ok [] ];
  Mcp.script_set_prompts "ev" [ Ok [] ];
  Mcp.script_set_skills "ev" [ Ok [] ];
  Mcp.script_set_connect "evleg" [ local_ok ~modern:false () ];
  Mcp.script_set_tools "evleg" [ Ok [] ];
  Mcp.script_set_prompts "evleg" [ Ok [] ];
  Mcp.script_set_skills "evleg" [ Ok [] ];
  let registry =
    mk_registry ~version:"v-ev" (fresh_store ())
      [ ("ev", local_cfg [ "srv" ]); ("evleg", local_cfg [ "srv" ]) ]
  in
  ignore (Mcp_wiring.connect_all registry);
  registry

let ev01 () =
  let id = "ev01" in
  let registry = ev_setup () in
  Mcp.script_set_events_list "ev"
    [
      Ok
        [
          {
            Mcp.name = "file.changed";
            description = Some "A file changed";
            delivery = [ "stream"; "poll" ];
            input_schema = jparse {|{"type":"object"}|};
            payload_schema = jparse {|{"type":"object","properties":{"path":{"type":"string"}}}|};
          };
          {
            Mcp.name = "ping";
            description = None;
            delivery = [];
            input_schema = Json.Null;
            payload_schema = Json.Null;
          };
        ];
      Error "events exploded";
    ];
  (match Mcp_wiring.events_list registry ~server:"ev" with
   | Ok types -> list_lines id "list" types (dump_event_type id)
   | Error e -> kv id "list.err" e);
  (match Mcp_wiring.events_list registry ~server:"ev" with
   | Ok _ -> kv id "list_err" "ok"
   | Error e -> kv id "list_err.err" e);
  (match Mcp_wiring.events_list registry ~server:"evleg" with
   | Ok _ -> kv id "legacy" "ok"
   | Error e -> kv id "legacy.err" e);
  (match Mcp_wiring.events_list registry ~server:"ghost" with
   | Ok _ -> kv id "ghost" "ok"
   | Error e -> kv id "ghost.err" e);
  let registry2 =
    mk_registry ~version:"v-ev01b" (fresh_store ()) [ ("ev", local_cfg [ "srv" ]) ]
  in
  (match Mcp_wiring.events_list registry2 ~server:"ev" with
   | Ok _ -> kv id "unconnected" "ok"
   | Error e -> kv id "unconnected.err" e);
  dump_local_logs id

let ev02 () =
  let id = "ev02" in
  let registry = ev_setup () in
  Mcp.script_set_events_stream "ev"
    [
      Mcp.SStream_ok
        [
          Mcp.Event_active { cursor = Some "c0"; truncated = false };
          Mcp.Event_event
            {
              event_id = "e1";
              name = "file.changed";
              timestamp = "2026-12-21T00:00:00Z";
              data = jparse {|{"path":"/tmp/x"}|};
              cursor = Some "c1";
            };
          Mcp.Event_heartbeat { cursor = None };
          Mcp.Event_error_message
            { code = -32000; message = "stream hiccup"; data = Some (Json.String "d") };
          Mcp.Event_active { cursor = None; truncated = true };
        ];
      Mcp.SStream_ok [];
      Mcp.SStream_err (Mcp.Event_rejected { code = -32602; message = "bad name" });
      Mcp.SStream_err
        (Mcp.Event_terminated { code = -32001; message = "terminated"; data = None });
      Mcp.SStream_err (Mcp.Event_failed "connection lost");
    ];
  let collected = ref [] in
  let run key ?arguments ?cursor ?max_age_ms () =
    collected := [];
    (match
       Mcp_wiring.events_stream registry ~server:"ev" ~name:"file.changed"
         ?arguments ?cursor ?max_age_ms
         ~on_message:(fun m -> collected := !collected @ [ m ])
         ()
     with
     | Ok () ->
         kv id (key ^ ".result") "ok";
         list_lines id (key ^ ".messages") !collected (dump_event_message id)
     | Error e ->
         kv id (key ^ ".result") "err";
         kv id (key ^ ".error") (Mcp.event_stream_error_to_string e);
         kv id (key ^ ".error_kind")
           (match e with
            | Mcp.Event_rejected { code; _ } -> "rejected:" ^ string_of_int code
            | Mcp.Event_terminated { code; _ } -> "terminated:" ^ string_of_int code
            | Mcp.Event_failed _ -> "failed"))
  in
  run "full" ~arguments:(jparse {|{"path":"/tmp"}|}) ~cursor:(Some "c9")
    ~max_age_ms:5000 ();
  run "empty" ~cursor:None ();
  run "rejected" ();
  run "terminated" ();
  run "failed" ();
  (match
     Mcp_wiring.events_stream registry ~server:"ghost" ~name:"x"
       ~on_message:(fun _ -> ()) ()
   with
   | Ok () -> kv id "ghost" "ok"
   | Error e -> kv id "ghost.err" (Mcp.event_stream_error_to_string e));
  let registry2 =
    mk_registry ~version:"v-ev02b" (fresh_store ()) [ ("ev", local_cfg [ "srv" ]) ]
  in
  (match
     Mcp_wiring.events_stream registry2 ~server:"ev" ~name:"x"
       ~on_message:(fun _ -> ()) ()
   with
   | Ok () -> kv id "unconnected" "ok"
   | Error e -> kv id "unconnected.err" (Mcp.event_stream_error_to_string e));
  dump_local_logs id

let ev03 () =
  reset_all ();
  let id = "ev03" in
  Mcp_remote.script_set_connect "rev" [ remote_ok (); remote_ok () ];
  Mcp_remote.script_set_tools "rev" [ Ok []; Ok [] ];
  Mcp_remote.script_set_prompts "rev" [ Ok []; Ok [] ];
  Mcp_remote.script_set_skills "rev" [ Ok []; Ok [] ];
  Mcp_remote.script_set_events_list "rev"
    [
      Error (Mcp_remote.Session_expired { server = "rev" });
      Ok
        [
          {
            Mcp.name = "remote.event";
            description = None;
            delivery = [ "stream" ];
            input_schema = Json.Null;
            payload_schema = Json.Null;
          };
        ];
    ];
  Mcp_remote.script_set_events_stream "rev"
    [
      Mcp_remote.RStream_ok
        [ Mcp.Event_heartbeat { cursor = Some "rc1" } ];
    ];
  let registry =
    mk_registry ~version:"v-ev03" (fresh_store ())
      [ ("rev", remote_cfg ~pool:false "https://example.com/rev") ]
  in
  ignore (Mcp_wiring.connect_one registry "rev");
  (match Mcp_wiring.events_list registry ~server:"rev" with
   | Ok types -> list_lines id "list" types (dump_event_type id)
   | Error e -> kv id "list.err" e);
  let collected = ref [] in
  (match
     Mcp_wiring.events_stream registry ~server:"rev" ~name:"remote.event"
       ~on_message:(fun m -> collected := !collected @ [ m ]) ()
   with
   | Ok () -> list_lines id "messages" !collected (dump_event_message id)
   | Error e -> kv id "stream.err" (Mcp.event_stream_error_to_string e));
  dump_remote_logs id

(* ---------- elicitation ---------- *)

let elicit01 () =
  reset_all ();
  let id = "elicit01" in
  let state = Session_deep.create_state () in
  Session_deep.script_set_polls state "frm-e1"
    [
      Json.Object [ ("status", Json.String "pending") ];
      Json.Object
        [
          ("status", Json.String "answered");
          ("answer", Json.Object [ ("name", Json.String "bob"); ("age", Json.Number "41") ]);
        ];
    ];
  Mcp.script_set_connect "el" [ local_ok () ];
  Mcp.script_set_tools "el" [ Ok [ mktool ~server:"el" "ask" ] ];
  Mcp.script_set_prompts "el" [ Ok [] ];
  Mcp.script_set_skills "el" [ Ok [] ];
  Mcp.script_set_call "el"
    [
      Mcp.SCall_elicit
        ( form_req ~id:"frm-e1" ~session_id:"ses_e1" ~title:"Who are you?"
            ~metadata:(jparse {|{"kind":"form"}|})
            ~fields:
              [
                ff ~key:"name" ~required:true "string";
                ff ~key:"age" ~minimum:0.0 ~maximum:150.0 "integer";
                ff ~key:"color" ~options:[ ("r", "Red"); ("g", "Green") ]
                  "string";
              ]
            (),
          Mcp.SCall_ok (call_ok [ Mcp.Text "got it" ]) );
    ];
  let registry =
    mk_registry ~version:"v-elicit01" ~form_state:state (fresh_store ())
      [ ("el", local_cfg [ "srv" ]) ]
  in
  ignore (Mcp_wiring.connect_one registry "el");
  let ctx = mk_ctx () in
  dump_exec id "execute" registry ctx (mk_call "c1" "el_ask" (Message.Object []));
  dump_session_log id "log" state;
  (match Hashtbl.find_opt state.forms "frm-e1" with
   | Some e ->
       kv id "form.title" e.title;
       kv id "form.session" e.session_id;
       kvoptj id "form.metadata" e.metadata;
       list_lines id "form.fields" e.fields (fun k v -> kvj id k v);
       kvj id "form.state" e.state
   | None -> kv id "form" "missing");
  dump_local_logs id

let elicit02 () =
  reset_all ();
  let id = "elicit02" in
  let state = Session_deep.create_state () in
  Session_deep.script_set_polls state "frm-e2"
    [ Json.Object [ ("status", Json.String "cancelled") ] ];
  Session_deep.script_create_error state "frm-e3" "schema invalid";
  Session_deep.script_reply_error state "frm-e4" "bad answer";
  Mcp.script_set_connect "el" [ local_ok () ];
  Mcp.script_set_tools "el" [ Ok [ mktool ~server:"el" "ask" ] ];
  Mcp.script_set_prompts "el" [ Ok [] ];
  Mcp.script_set_skills "el" [ Ok [] ];
  Mcp.script_set_call "el"
    [
      Mcp.SCall_elicit
        ( form_req ~id:"frm-e2" (),
          Mcp.SCall_ok (call_ok [ Mcp.Text "after cancel" ]) );
      Mcp.SCall_elicit
        ( form_req ~id:"frm-e3" (),
          Mcp.SCall_ok (call_ok [ Mcp.Text "after create error" ]) );
    ];
  let registry =
    mk_registry ~version:"v-elicit02" ~form_state:state (fresh_store ())
      [ ("el", local_cfg [ "srv" ]) ]
  in
  ignore (Mcp_wiring.connect_one registry "el");
  let ctx = mk_ctx () in
  dump_exec id "cancelled" registry ctx (mk_call "c1" "el_ask" (Message.Object []));
  dump_exec id "create_error" registry ctx (mk_call "c2" "el_ask" (Message.Object []));
  (* reply error surfaces through elicitation_reply_of as a no-op settle *)
  ignore
    (Session_deep.form_create state ~id:(Some "frm-e4") ~session_id:"ses"
       ~title:"T" ~metadata:None ~fields:[]);
  Mcp_wiring.elicitation_reply_of registry "frm-e4";
  (match Hashtbl.find_opt state.forms "frm-e4" with
   | Some e -> kvj id "reply_error_state" e.state
   | None -> kv id "reply_error_state" "missing");
  dump_session_log id "log" state;
  dump_local_logs id

let elicit03 () =
  reset_all ();
  let id = "elicit03" in
  (* URL elicitation completed synchronously from inside the ask *)
  let replies = ref [] in
  let registry_ref : Mcp_wiring.t option ref = ref None in
  let ask (req : Mcp.form_request) =
    (match req.id with
     | Some _ ->
         Mcp.script_elicit_complete "urlsrv" ~server:"urlsrv"
           ~elicitation_id:"elic-1"
     | None -> ());
    Mcp.Answered [ ("done", Json.Bool true) ]
  in
  Mcp.script_set_connect "urlsrv" [ local_ok () ];
  Mcp.script_set_tools "urlsrv" [ Ok [ mktool ~server:"urlsrv" "ask" ] ];
  Mcp.script_set_prompts "urlsrv" [ Ok [] ];
  Mcp.script_set_skills "urlsrv" [ Ok [] ];
  Mcp.script_set_call "urlsrv"
    [
      Mcp.SCall_elicit
        ( form_req ~id:"frm-url1"
            ~metadata:
              (Json.Object
                 [
                   ("elicitationID", Json.String "elic-1");
                   ("server", Json.String "urlsrv");
                 ])
            ~fields:[ ff ~key:"oauth" ~url:"https://example.com/auth" "external" ]
            (),
          Mcp.SCall_ok (call_ok [ Mcp.Text "url done" ]) );
    ];
  let registry =
    mk_registry ~version:"v-elicit03" ~elicitation_ask:ask
      ~elicitation_reply:(fun fid -> replies := !replies @ [ fid ])
      (fresh_store ()) [ ("urlsrv", local_cfg [ "srv" ]) ]
  in
  registry_ref := Some registry;
  ignore (Mcp_wiring.connect_one registry "urlsrv");
  let ctx = mk_ctx () in
  dump_exec id "execute" registry ctx (mk_call "c1" "urlsrv_ask" (Message.Object []));
  str_list id "replies" !replies;
  (* complete after the ask settled: map entry removed, no reply *)
  Mcp.script_elicit_complete "urlsrv" ~server:"urlsrv" ~elicitation_id:"elic-1";
  str_list id "replies_after" !replies;
  (* complete for an unknown elicitation: no-op *)
  Mcp.script_elicit_complete "urlsrv" ~server:"urlsrv" ~elicitation_id:"nope";
  str_list id "replies_final" !replies;
  dump_local_logs id

let elicit04 () =
  reset_all ();
  let id = "elicit04" in
  (* URL elicitation over the form state, completed by a helper
     thread while the ask polls *)
  let state = Session_deep.create_state () in
  Mcp.script_set_connect "urlst" [ local_ok () ];
  Mcp.script_set_tools "urlst" [ Ok [ mktool ~server:"urlst" "ask" ] ];
  Mcp.script_set_prompts "urlst" [ Ok [] ];
  Mcp.script_set_skills "urlst" [ Ok [] ];
  Mcp.script_set_call "urlst"
    [
      Mcp.SCall_elicit
        ( form_req ~id:"frm-url2"
            ~metadata:
              (Json.Object
                 [
                   ("elicitationID", Json.String "elic-2");
                   ("server", Json.String "urlst");
                 ])
            (),
          Mcp.SCall_ok (call_ok [ Mcp.Text "url state done" ]) );
    ];
  let registry =
    mk_registry ~version:"v-elicit04" ~form_state:state (fresh_store ())
      [ ("urlst", local_cfg [ "srv" ]) ]
  in
  ignore (Mcp_wiring.connect_one registry "urlst");
  ignore
    (Thread.create
       (fun () ->
         Thread.delay 0.2;
         Mcp.script_elicit_complete "urlst" ~server:"urlst"
           ~elicitation_id:"elic-2")
       ());
  let ctx = mk_ctx () in
  dump_exec id "execute" registry ctx (mk_call "c1" "urlst_ask" (Message.Object []));
  let log = Session_deep.script_log state in
  kvb id "log_has_create"
    (List.exists
       (fun l -> String.length l >= 12 && String.sub l 0 12 = "form_create|")
       log);
  kvb id "log_has_reply"
    (List.exists
       (fun l -> String.length l >= 11 && String.sub l 0 11 = "form_reply|")
       log);
  (match Hashtbl.find_opt state.forms "frm-url2" with
   | Some e -> kvj id "form_state" e.state
   | None -> kv id "form_state" "missing");
  dump_local_logs id

let elicit05 () =
  reset_all ();
  let id = "elicit05" in
  Mcp.script_set_connect "fid" [ local_ok () ];
  Mcp.script_set_tools "fid" [ Ok [ mktool ~server:"fid" "ask" ] ];
  Mcp.script_set_prompts "fid" [ Ok [] ];
  Mcp.script_set_skills "fid" [ Ok [] ];
  let registry =
    mk_registry ~version:"v-elicit05"
      ~elicitation_ask:(fun _ -> Mcp.Not_answered)
      (fresh_store ()) [ ("fid", local_cfg [ "srv" ]) ]
  in
  ignore (Mcp_wiring.connect_one registry "fid");
  kv id "form_id1" (Mcp.script_new_form_id "fid");
  kv id "form_id2" (Mcp.script_new_form_id "fid");
  dump_form_state id "direct_ask"
    (Mcp.script_elicit_ask "fid" (form_req ~id:"frm-direct" ()));
  let registry2 =
    mk_registry ~version:"v-elicit05b" (fresh_store ()) [ ("fid2", local_cfg [ "srv" ]) ]
  in
  Mcp.script_set_connect "fid2" [ local_ok () ];
  Mcp.script_set_tools "fid2" [ Ok [] ];
  Mcp.script_set_prompts "fid2" [ Ok [] ];
  Mcp.script_set_skills "fid2" [ Ok [] ];
  ignore (Mcp_wiring.connect_one registry2 "fid2");
  kv id "no_handler_form_id" (Mcp.script_new_form_id "fid2");
  dump_form_state id "no_handler_ask"
    (Mcp.script_elicit_ask "fid2" (form_req ()));
  dump_local_logs id

(* ---------- misc ---------- *)

let misc01 () =
  reset_all ();
  let id = "misc01" in
  Mcp.script_set_connect "ia" [ local_ok ~instructions:"Alpha instructions" () ];
  Mcp.script_set_tools "ia" [ Ok [ mktool ~server:"ia" "echo" ] ];
  Mcp.script_set_prompts "ia" [ Ok [] ];
  Mcp.script_set_skills "ia" [ Ok [] ];
  Mcp.script_set_connect "ib" [ local_ok () ];
  Mcp.script_set_tools "ib" [ Ok [ mktool ~server:"ib" "echo" ] ];
  Mcp.script_set_prompts "ib" [ Ok [] ];
  Mcp.script_set_skills "ib" [ Ok [] ];
  Mcp.script_set_connect "ic"
    [ local_ok ~instructions:"No tools here" () ];
  Mcp.script_set_tools "ic" [ Ok [] ];
  Mcp.script_set_prompts "ic" [ Ok [] ];
  Mcp.script_set_skills "ic" [ Ok [] ];
  Mcp.script_set_connect "id1"
    [ local_ok ~instructions:"Direct instructions" () ];
  Mcp.script_set_tools "id1" [ Ok [ mktool ~server:"id1" "echo" ] ];
  Mcp.script_set_prompts "id1" [ Ok [] ];
  Mcp.script_set_skills "id1" [ Ok [] ];
  let registry =
    mk_registry ~version:"v-misc01" (fresh_store ())
      [
        ("ia", local_cfg [ "srv" ]);
        ("ib", local_cfg [ "srv" ]);
        ("ic", local_cfg [ "srv" ]);
        ("id1", local_cfg ~codemode:false [ "srv" ]);
      ]
  in
  ignore (Mcp_wiring.connect_all registry);
  pair_list id "instructions" (Mcp_wiring.instructions registry);
  let dump_summaries key summaries =
    list_lines id key summaries (fun k (s : Instructions.mcp_summary) ->
        kv id (k ^ ".server") s.mcp_server;
        kv id (k ^ ".instructions") s.mcp_instructions;
        kvoptb id (k ^ ".codemode") s.mcp_codemode)
  in
  dump_summaries "guidance" (Mcp_wiring.guidance_summaries registry);
  dump_summaries "guidance_deny"
    (Mcp_wiring.guidance_summaries ~policy:deny_policy registry);
  let partial =
    Permission.from_rules
      [
        [
          { Permission.action = "ia_echo"; resource = "*"; effect = Permission.Deny };
          { Permission.action = "*"; resource = "*"; effect = Permission.Allow };
        ];
      ]
  in
  dump_summaries "guidance_partial"
    (Mcp_wiring.guidance_summaries ~policy:partial registry);
  let ask_only =
    Permission.from_rules
      [ [ { Permission.action = "*"; resource = "*"; effect = Permission.Ask } ] ]
  in
  dump_summaries "guidance_ask"
    (Mcp_wiring.guidance_summaries ~policy:ask_only registry);
  (match Mcp_wiring.find registry "ia" with
   | Some s -> Mcp_wiring.disconnect s
   | None -> ());
  pair_list id "instructions_after_disconnect" (Mcp_wiring.instructions registry);
  dump_summaries "guidance_after_disconnect" (Mcp_wiring.guidance_summaries registry)

let misc02 () =
  reset_all ();
  let id = "misc02" in
  (* credential watcher: switch reconnects a started registry *)
  let store = fresh_store () in
  let url = "https://example.com/misc02" in
  let intid = Mcp_wiring.integration_id ~name:"wweb" ~url in
  ignore
    (Credential.create store ~id:"cred_w_a" ~label:"a" ~integration_id:intid
       (oauth_cred "tok-a"));
  script_remote_connect_ok "wweb" [ mktool ~server:"wweb" "ping" ];
  let registry =
    mk_registry ~version:"v-misc02" store [ ("wweb", remote_cfg url) ]
  in
  ignore (Mcp_wiring.connect_one registry "wweb");
  dump_find id "before" registry "wweb";
  Mcp_remote.script_set_connect "wweb" [ remote_ok () ];
  Mcp_remote.script_set_tools "wweb" [ Ok [ mktool ~server:"wweb" "ping-b" ] ];
  Mcp_remote.script_set_prompts "wweb" [ Ok [] ];
  Mcp_remote.script_set_skills "wweb" [ Ok [] ];
  ignore
    (Credential.create store ~id:"cred_w_b" ~label:"b" ~integration_id:intid
       (oauth_cred "tok-b"));
  kvb id "switched"
    (poll_until (fun () ->
         match Mcp_wiring.find registry "wweb" with
         | Some s -> s.credential_id = Some "cred_w_b" && s.status = Mcp.Connected
         | None -> false));
  dump_find id "after_switch" registry "wweb";
  dump_remote_logs id;
  dump_close id [ "wweb" ]

let misc03 () =
  reset_all ();
  let id = "misc03" in
  (* watcher: removing the active credential falls back to needs_auth *)
  let store = fresh_store () in
  let url = "https://example.com/misc03" in
  let intid = Mcp_wiring.integration_id ~name:"rweb" ~url in
  ignore
    (Credential.create store ~id:"cred_r_a" ~label:"a" ~integration_id:intid
       (oauth_cred "tok-a"));
  script_remote_connect_ok "rweb" [ mktool ~server:"rweb" "ping" ];
  let registry =
    mk_registry ~version:"v-misc03" store [ ("rweb", remote_cfg url) ]
  in
  ignore (Mcp_wiring.connect_one registry "rweb");
  Mcp_remote.script_set_connect "rweb"
    [
      Mcp_remote.RConnect_unauthorized
        {
          challenge = { resource_metadata_url = None; scope = None };
          modern = true;
          title = None;
          instructions = None;
          caps = full_caps;
        };
    ];
  ignore (Credential.remove store "cred_r_a");
  kvb id "fell_back"
    (poll_until (fun () -> status_is registry "rweb" "needs_auth"));
  dump_find id "after_remove" registry "rweb";
  dump_remote_logs id;
  (* switch before started: no reconnect *)
  let store2 = fresh_store () in
  let url2 = "https://example.com/misc03b" in
  let intid2 = Mcp_wiring.integration_id ~name:"pweb" ~url:url2 in
  let registry2 =
    mk_registry ~version:"v-misc03b" store2 [ ("pweb", remote_cfg url2) ]
  in
  ignore
    (Credential.create store2 ~id:"cred_p_a" ~label:"a" ~integration_id:intid2
       (oauth_cred "tok-a"));
  Thread.delay 0.05;
  dump_find id "prestart" registry2 "pweb";
  script_remote_connect_ok "pweb" [ mktool ~server:"pweb" "ping" ];
  kv_result_u id "prestart_connect" (Mcp_wiring.connect_one registry2 "pweb");
  dump_find id "prestart_connected" registry2 "pweb"

let misc04 () =
  reset_all ();
  let id = "misc04" in
  let store = fresh_store () in
  (* latest credential ordering across kinds *)
  let intid = "mcp_misc04" in
  let registry =
    mk_registry ~version:"v-misc04" store [ ("loc", local_cfg [ "srv" ]) ]
  in
  ignore
    (Credential.create store ~id:"cred_m1" ~label:"one" ~integration_id:intid
       (Credential.External { method_id = "ext"; metadata = None }));
  ignore
    (Credential.create store ~id:"cred_m2" ~label:"two" ~activate:false
       ~integration_id:intid (oauth_cred "tok-2"));
  (match Mcp_wiring.latest_credential registry intid with
   | Some e -> dump_cred_entry id "latest" e
   | None -> kv id "latest" "none");
  dump_cred_rows id "rows" store intid;
  ignore (Credential.activate store "cred_m2");
  (match Mcp_wiring.latest_credential registry intid with
   | Some e -> dump_cred_entry id "latest2" e
   | None -> kv id "latest2" "none");
  ignore (Credential.update store "cred_m2" ~label:"two-renamed" ());
  (match Mcp_wiring.latest_credential registry intid with
   | Some e -> dump_cred_entry id "latest3" e
   | None -> kv id "latest3" "none");
  kv id "unique_label" (Credential.unique_label store ~integration_id:intid "two-renamed");
  kv id "unique_label_fresh" (Credential.unique_label store ~integration_id:intid "fresh")

let misc05 () =
  reset_all ();
  let id = "misc05" in
  (* disconnect/close_all on pending and disabled servers *)
  let store = fresh_store () in
  let registry =
    mk_registry ~version:"v-misc05" store
      [
        ("pend", local_cfg [ "srv" ]);
        ("off", local_cfg ~disabled:true [ "srv" ]);
      ]
  in
  Mcp_wiring.close_all registry;
  dump_statuses id "statuses" registry;
  (match Mcp_wiring.find registry "pend" with
   | Some s -> Mcp_wiring.disconnect s
   | None -> ());
  dump_statuses id "statuses2" registry;
  dump_close id [ "pend"; "off" ];
  (* execute_calls on an empty registry falls through to the loop *)
  let ctx = mk_ctx () in
  let settled =
    Mcp_wiring.execute_calls registry ctx
      [ mk_call "c1" "anything" (Message.Object []) ]
  in
  list_lines id "settled" settled (dump_settled id)

let misc06 () =
  reset_all ();
  let id = "misc06" in
  (* changed events accumulate in order across operations *)
  Mcp.script_set_connect "cev" [ local_ok () ];
  Mcp.script_set_tools "cev"
    [ Ok [ mktool ~server:"cev" "echo" ]; Ok [ mktool ~server:"cev" "echo" ] ];
  Mcp.script_set_prompts "cev" [ Ok []; Ok [] ];
  Mcp.script_set_skills "cev" [ Ok []; Ok [] ];
  let registry =
    mk_registry ~version:"v-misc06" (fresh_store ()) [ ("cev", local_cfg [ "srv" ]) ]
  in
  ignore (Mcp_wiring.connect_one registry "cev");
  Mcp.script_fire_tools_changed "cev";
  Mcp.script_fire_resources_changed "cev";
  Mcp.script_fire_prompts_changed "cev";
  ignore (Mcp_wiring.prompts registry);
  dump_changed id "changed" registry;
  dump_local_logs id

let misc07 () =
  reset_all ();
  let id = "misc07" in
  kv id "not_found" (Mcp_wiring.not_found "ghost");
  Mcp.script_set_connect "direct" [ local_ok (); local_ok () ];
  Mcp.script_set_tools "direct"
    [
      Ok [ mktool ~server:"direct" "echo" ];
      Ok [ mktool ~server:"direct" "echo"; mktool ~server:"direct" "new" ];
      Error "relist failed";
      Ok [ mktool ~server:"direct" "echo" ];
    ];
  Mcp.script_set_prompts "direct"
    [
      Ok [ mkprompt ~server:"direct" "greet" ];
      Ok [ mkprompt ~server:"direct" "greet"; mkprompt ~server:"direct" "bye" ];
      Ok [];
    ];
  Mcp.script_set_skills "direct" [ Ok []; Ok [] ];
  Mcp.script_set_resources "direct"
    [
      Ok [ mkresource ~server:"direct" ~name:"doc" "file:///doc" ];
      Error "resources failed";
    ];
  Mcp.script_set_templates "direct" [ Ok []; Ok [] ];
  let registry =
    mk_registry ~version:"v-misc07" (fresh_store ()) [ ("direct", local_cfg [ "srv" ]) ]
  in
  ignore (Mcp_wiring.connect_one registry "direct");
  (match Mcp_wiring.find registry "direct" with
   | None -> kv id "server" "none"
   | Some s ->
       Mcp_wiring.refresh_tools registry s;
       dump_find id "after_refresh_tools" registry "direct";
       Mcp_wiring.refresh_tools registry s;
       dump_find id "after_refresh_tools_err" registry "direct";
       s.prompts_stale <- true;
       Mcp_wiring.refresh_prompts registry s;
       dump_find id "after_refresh_prompts" registry "direct";
       (match s.connection with
        | Some conn -> (
            (match Mcp_wiring.catalog_of registry s conn with
             | Ok c -> dump_catalog id "catalog" c
             | Error e -> kv id "catalog.err" e);
            (match Mcp_wiring.catalog_of registry s conn with
             | Ok c -> dump_catalog id "catalog_err" c
             | Error e -> kv id "catalog_err.err" e))
        | None -> kv id "catalog" "no-connection");
       let calls = ref 0 in
       let operation _conn =
         incr calls;
         if !calls = 1 then
           Error (Mcp_remote.Session_expired { server = "direct" })
         else Ok "recovered-value"
       in
       kv_result id "recovering"
         (match Mcp_wiring.recovering registry s operation with
          | Ok v -> Ok v
          | Error e -> Error (Mcp_remote.error_to_string e));
       kvi id "recovering.calls" !calls;
       kv_result id "recovering_needs_auth"
         (match
            Mcp_wiring.recovering registry s (fun _ ->
                Error
                  (Mcp_remote.Needs_auth
                     {
                       server = "direct";
                       message = "login again";
                       challenge =
                         { resource_metadata_url = None; scope = None };
                     }))
          with
          | Ok v -> Ok v
          | Error e -> Error (Mcp_remote.error_to_string e));
       dump_find id "final" registry "direct");
  dump_local_logs id;
  dump_changed id "changed" registry

let () =
  reset_all ();
  pure01 ();
  pure02 ();
  pure03 ();
  pure04 ();
  pure05 ();
  pure06 ();
  pure07 ();
  pure08 ();
  pure09 ();
  pure10 ();
  pure11 ();
  pure12 ();
  pure13 ();
  pure14 ();
  pure15 ();
  pure16 ();
  pure17 ();
  pure18 ();
  pure19 ();
  pure20 ();
  pure21 ();
  pure22 ();
  pure23 ();
  cfg01 ();
  cfg02 ();
  cfg03 ();
  cfg04 ();
  cfg05 ();
  cfg06 ();
  conn01 ();
  conn02 ();
  conn03 ();
  conn04 ();
  conn05 ();
  conn06 ();
  conn07 ();
  conn08 ();
  conn09 ();
  conn10 ();
  conn11 ();
  conn12 ();
  conn13 ();
  conn14 ();
  conn15 ();
  conn16 ();
  conn17 ();
  conn18 ();
  conn19 ();
  conn20 ();
  conn21 ();
  conn22 ();
  conn23 ();
  conn24 ();
  conn25 ();
  pool01 ();
  pool02 ();
  pool03 ();
  pool04 ();
  pool05 ();
  pool06 ();
  pool07 ();
  pool08 ();
  pool09 ();
  pool10 ();
  pool11 ();
  saved01 ();
  saved02 ();
  saved03 ();
  saved04 ();
  saved05 ();
  saved06 ();
  saved07 ();
  saved08 ();
  saved09 ();
  tools01 ();
  tools02 ();
  tools03 ();
  exec01 ();
  exec02 ();
  exec03 ();
  exec04 ();
  exec05 ();
  exec06 ();
  exec07 ();
  exec08 ();
  exec09 ();
  exec10 ();
  exec11 ();
  exec12 ();
  exec13 ();
  exec14 ();
  exec15 ();
  exec16 ();
  auth01 ();
  auth02 ();
  auth03 ();
  auth04 ();
  auth05 ();
  auth06 ();
  auth07 ();
  auth08 ();
  prompt01 ();
  prompt02 ();
  prompt03 ();
  prompt04 ();
  prompt05 ();
  prompt06 ();
  res01 ();
  res02 ();
  res03 ();
  res04 ();
  res05 ();
  app01 ();
  app02 ();
  app03 ();
  app04 ();
  skill01 ();
  skill02 ();
  skill03 ();
  skill04 ();
  ev01 ();
  ev02 ();
  ev03 ();
  elicit01 ();
  elicit02 ();
  elicit03 ();
  elicit04 ();
  elicit05 ();
  misc01 ();
  misc02 ();
  misc03 ();
  misc04 ();
  misc05 ();
  misc06 ();
  misc07 ()
