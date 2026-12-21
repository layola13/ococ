(* oracle_src codemode_exec.ml  *)
type tool_entry = {
  path : string; (* dotted canonical path *)
  description : string;
  signature : string;
  freeform : bool;
  (* Searchable parameter names (tool-runtime inputProperties) *)
  parameters : string list;
  (* Enclosing namespace descriptions, outermost first *)
  namespace_description : string list;
  input_schema : Message.json option;
  output_schema : Message.json option;
  (* codemode:{pinned:true}: the catalog lists it with a signature
     (codemode/catalog.ts) *)
  pinned : bool;
}

(* Build an entry; the signature is generated from the input/output
   JSON Schemas (tool-schema describeTool) unless given. *)

let entry ~path ~description ?(signature = "") ?(freeform = false)
    ?parameters ?(namespace_description = []) ?input_schema ?output_schema
    ?(pinned = false) () =
  let parameters =
    match parameters with
    | Some parameters -> parameters
    | None -> (
        match input_schema with
        | Some schema ->
            List.map
              (fun (property : Codemode_schema.input_property) -> property.name)
              (Codemode_schema.input_properties schema)
        | None -> [])
  in
  let signature =
    if signature <> "" then signature
    else
      Codemode_schema.signature ~path ~freeform
        ~input:(Option.value input_schema ~default:(Message.Object []))
        ~output:output_schema
  in
  {
    path;
    description;
    signature;
    freeform;
    parameters;
    namespace_description;
    input_schema;
    output_schema;
    pinned;
  }

let catalog_inventory (entries : tool_entry list) : Codemode.entry list =
  let rec insert (nodes : Codemode.entry list) segments tool ns_desc =
    match segments with
    | [] -> nodes
    | [ name ] ->
        nodes
        @ [
            Codemode.Tool
              {
                Codemode.name;
                description = tool.description;
                signature = tool.signature;
                pinned = tool.pinned;
                order = 0;
              };
          ]
    | name :: rest ->
        let description =
          match ns_desc with
          | d :: _ when d <> "" -> Some d
          | _ -> None
        in
        let rec go = function
          | [] ->
              [
                Codemode.Namespace
                  {
                    name;
                    description;
                    tools =
                      insert [] rest tool
                        (match ns_desc with _ :: tl -> tl | [] -> []);
                  };
              ]
          | Codemode.Namespace ns :: tail when ns.name = name ->
              Codemode.Namespace
                {
                  ns with
                  description =
                    (match ns.description with
                    | Some _ -> ns.description
                    | None -> description);
                  tools =
                    insert ns.tools rest tool
                      (match ns_desc with _ :: tl -> tl | [] -> []);
                }
              :: tail
          | other :: tail -> other :: go tail
        in
        go nodes
  in
  List.fold_left
    (fun nodes (tool : tool_entry) ->
      insert nodes (String.split_on_char '.' tool.path) tool
        tool.namespace_description)
    [] entries

let tool_name = "execute"

let tool_id = "opencode.tool.execute"

(* The catalog is the core/codemode instructions entry
   (Codemode.instructions_source), never part of the execute
   description (codemode/tool.ts). [entries] is accepted for
   callers that already hold the inventory. *)

let definition ?(mode = Codemode.plain_mode) ?(wait = false) ?entries:_ () :
    Tool_loop.definition =
  {
    name = tool_name;
    id = tool_id;
    description =
      Codemode.execute_description_with_agents ~agents:mode.agents
        ~full:mode.full
        ~repl:mode.repl ~wait;
    codemode_description = None;
    permission_action = "execute";
    codemode = Tool_loop.Direct;
    namespace = None;
    leaf_name = tool_name;
    idempotent = false;
    pinned = false;
    async_ = None;
    native = None;
    freeform = None;
  }

let input_schema ?(mode = Codemode.plain_mode) () =
  Message.Object
    [
      ("type", Message.String "object");
      ( "properties",
        Message.Object
          ([
             ( "code",
               Message.Object
                 [
                   ("type", Message.String "string");
                   ( "description",
                     Message.String
                       "OCaml to run in the Code Mode runtime (confined OCaml subset; tool calls look like tools.ns.tool_name { field = value })." );
                 ] );
           ]
          @
          if mode.full then
            [
              ( "timeout",
                Message.Object
                  [
                    ("type", Message.String "number");
                    ( "description",
                      Message.String Codemode.full_input_timeout_description );
                  ] );
              ( "background",
                Message.Object
                  [
                    ("type", Message.String "boolean");
                    ( "description",
                      Message.String
                        Codemode.full_input_background_description );
                  ] );
            ]
          else []) );
      ("required", Message.Array [ Message.String "code" ]);
    ]

(* Default tool handler over Tool_loop's registry: inner calls run
   through execute_call so permissions/settlement match direct
   calls. *)
(* Entries for the built-in registry; input/output JSON Schemas
   (name -> schema) generate the exact signatures and searchable
   parameter names. Patch is freeform, as in the original. *)
(* JSON-schema property surgery for the shell Code Mode variants. *)

let schema_properties schema =
  match schema with
  | Message.Object fields -> (
      match List.assoc_opt "properties" fields with
      | Some (Message.Object properties) -> properties
      | _ -> [])
  | _ -> []

let schema_with_properties schema properties =
  match schema with
  | Message.Object fields ->
      Message.Object
        (List.map
           (fun (key, value) ->
             if key = "properties" then (key, Message.Object properties)
             else (key, value))
           fields)
  | other -> other

let registry_entries ?(mode = Codemode.plain_mode) ?(input_schemas = [])
    ?(output_schemas = []) ?(gates = Tool_namespace.all_gates)
    ?artifact_description ?(image = false) ?(video = false)
    ?(machines = false) ?(decision = false) ?(hidden = [])
    ?(denied_actions = []) ?(extra_entries = [])
    ?(subagent_join = false) ?(codemode_shell_timeout = false) ?shell_name
    ?(local = true) ?(local_id = true) () =
  (* shell.ts Code Mode registration: input drops background (and
     timeout unless codemode_shell_timeout, which re-describes it);
     persistent joins under subagent_join; output drops
     shellID/pid unless persistent can background it. *)
  let shell_input schema =
    let properties =
      schema_properties schema
      |> List.filter (fun (name, _) ->
             name <> "background"
             && (codemode_shell_timeout || name <> "timeout")
             && name <> "persistent")
      |> List.map (fun (name, value) ->
             if name = "timeout" then
               ( name,
                 Message.Object
                   [
                     ("type", Message.String "integer");
                     ("minimum", Message.Int 0);
                     ( "description",
                       Message.String
                         (Printf.sprintf
                            "Stops the command and throws after this many milliseconds (default %d, max %d)."
                            Tool_bash.codemode_timeout_ms
                            Tool_bash.codemode_max_timeout_ms) );
                   ] )
             else (name, value))
    in
    let properties =
      if subagent_join then
        properties
        @ [
            ( "persistent",
              Message.Object
                [
                  ("type", Message.String "boolean");
                  ( "description",
                    Message.String Tool_bash.persistent_marker );
                ] );
          ]
      else properties
    in
    schema_with_properties schema properties
  in
  let shell_output schema =
    if subagent_join then schema
    else
      schema_with_properties schema
        (List.filter
           (fun (name, _) -> name <> "shellID" && name <> "pid")
           (schema_properties schema))
  in
  (* tool.ts snapshot: hidden tools and whole-tool permission-denied
     actions never enter the Code Mode inventory, so they appear in
     neither the catalog instructions nor the runtime search. *)
  (List.filter
    (fun (d : Tool_loop.definition) ->
      (not (List.mem d.name hidden))
      && (not (List.mem d.permission_action denied_actions))
      &&
      (match d.codemode with
      | Tool_loop.Direct -> false
      | Tool_loop.Codemode -> true
      | Tool_loop.Full_codemode -> mode.full)
      && (d.name <> "generate_image" || image)
      && (d.name <> "generate_video" || video)
      && (d.name <> "cd" || machines)
      && (d.name <> "classify" || decision)
      &&
      match Tool_namespace.find_effective d.name with
      | Some definition ->
          Tool_namespace.enabled ~local ~local_id gates definition
      | None -> true)
    Tool_loop.registry
  |> List.map
    (fun (d : Tool_loop.definition) ->
      entry ~path:(Tool_loop.qualified_path d)
        ~description:
          (if d.name = "shell" then
             Tool_bash.codemode_description
               ~shell:
                 (Option.value shell_name
                    ~default:
                      (Shell_select.name (Tool_bash.select_shell ())))
               ~timeout:codemode_shell_timeout
               ~persistent:subagent_join ()
           else if d.name = "opencode_artifact_create" then
             Option.value artifact_description ~default:d.description
           else Option.value d.codemode_description ~default:d.description)
        ~namespace_description:
          (match d.namespace with
          | Some namespace ->
              List.filter_map
                (fun (name, description) ->
                  if
                    name = namespace
                    || String.starts_with ~prefix:(name ^ ".") namespace
                  then Some description
                  else None)
                Tool_namespace.namespace_descriptions
          | None -> [])
        ~freeform:(d.name = "patch")
        ?input_schema:
          (Option.map
             (fun schema ->
               if d.name = "shell" then shell_input schema else schema)
             (List.assoc_opt d.name input_schemas))
        ?output_schema:
          (Option.map
             (fun schema ->
               if d.name = "shell" then shell_output schema else schema)
             (List.assoc_opt d.name output_schemas))
        ~pinned:d.pinned ())) @ extra_entries

(* Entries from arbitrary tool schemas (MCP/plugin tools):
   (path, description, input schema, output schema, freeform) *)

let entries_of_schemas tools =
  List.map
    (fun (path, description, input_schema, output_schema, freeform) ->
      entry ~path ~description ~freeform ~input_schema ?output_schema ())
    tools

(* ---------- durable shell phases (tool/plugin/shell.ts) ----------

   The shell tool as a durable call: [start] spawns the command in
   the shell registry and returns the JSON data a suspended run
   saves ({shellID, command, timeout, background, automation,
   timeoutBackgrounds}); [wait] settles it in this process or, after
   a resume in another process, reconnects to the command by its
   shell ID, still running or already exited; [cancel] stops it on
   a real interrupt, never on suspend. *)
