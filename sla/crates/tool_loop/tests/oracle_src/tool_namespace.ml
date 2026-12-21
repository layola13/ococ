(* Narrow face of lib/tool_namespace.ml: a verbatim subset of
   the definitions (session.rename/move/interrupt,
   worktree_create/list/remove, models, artifact_create,
   read_mcp_resource, machine.copy) with the real decode,
   validate and permission_requests behavior for those paths.
   perm_target resolves lexically (machine prefix, local: strip,
   /ext external) instead of through FileAccess. *)

type definition = {
  namespace : string;
  name : string;
  id : string;
  description : string;
  permission_action : string;
  idempotent : bool;
  pinned : bool;
  async_ : bool option;
  native : Message.json option;
}

let effective_name definition =
  String.map (fun c -> if c = '.' then '_' else c) definition.namespace
  ^ "_" ^ definition.name

let qualified_path definition = definition.namespace ^ "." ^ definition.name

let def ~namespace ~name ~id ~description ?permission_action
    ?(idempotent = false) ?(pinned = false) ?async_ ?native () =
  let definition =
    {
      namespace;
      name;
      id;
      description;
      permission_action = "";
      idempotent;
      pinned;
      async_;
      native;
    }
  in
  {
    definition with
    permission_action =
      Option.value permission_action ~default:(effective_name definition);
  }

let definitions =
  [
    def ~namespace:"opencode.session" ~name:"rename" ~id:"opencode.tools"
      ~description:
        "Rename a session, or omit sessionID to rename the current session. \
         Use a short, specific title that summarizes the work being done."
      ();
    def ~namespace:"opencode.session" ~name:"move" ~id:"opencode.tools"
      ~description:
        "Move a session to another directory, or omit sessionID to move the \
         current session. The current session moves at the next safe boundary; \
         do not run destination-dependent tools in the same execute call."
      ~pinned:true ();
    def ~namespace:"opencode" ~name:"worktree_create" ~id:"opencode.tools"
      ~description:"Create a named worktree. Returns its directory."
      ~pinned:true ();
    def ~namespace:"opencode" ~name:"worktree_list" ~id:"opencode.tools"
      ~description:"List a repository's worktrees." ~pinned:true
      ~idempotent:true ();
    def ~namespace:"opencode" ~name:"worktree_remove" ~id:"opencode.tools"
      ~description:
        "Remove a worktree. The repository location selects configuration; \
         directory identifies the worktree to remove."
      ~permission_action:"edit" ~pinned:true ();
    def ~namespace:"opencode" ~name:"models" ~id:"opencode.tools"
      ~description:
        "Search the models available to use. Use this to turn a model name the \
         user mentions into an exact reference for a tool that takes a model. \
         Check your own provider first. Prefer the standard offering unless \
         the user explicitly requests another tier. Use the listed pricing to \
         compare costs when available; missing pricing does not mean free."
      ~idempotent:true ();
    def ~namespace:"opencode.session" ~name:"interrupt"
      ~id:"opencode.tool.session-interrupt"
      ~description:
        "Interrupt a session, and stop its background commands and subagents \
         too."
      ();
    def ~namespace:"opencode" ~name:"artifact_create"
      ~id:"opencode.tool.artifact"
      ~description:"Publish a new artifact to the default artifact provider or a named override."
      ();
    def ~namespace:"opencode" ~name:"read_mcp_resource"
      ~id:"opencode.tools.mcp-resources"
      ~description:
        "Read one MCP resource by server and URI. Not for local files. Always \
         return the full contents rather than slicing or filtering them; \
         oversized output is truncated automatically and the full content is \
         saved to a file you can read. Images and PDFs are shown to you \
         directly."
      ~idempotent:true ();
    def ~namespace:"machine" ~name:"copy" ~id:"opencode.tool.machine"
      ~description:
        "Copy one file between two machines, or between a machine and this \
         server. A path names a machine (`gpu:~/data.bin`) or this server \
         (`/tmp/data.bin`, `local:~/data.bin`); two machines transfer directly, \
         while a transfer with this server streams through the server. Only \
         single files, not directories."
      ();
  ]

let find_effective name =
  List.find_opt (fun d -> effective_name d = name) definitions

let fields = function Message.Object fields -> fields | _ -> []

let string_field input name =
  match List.assoc_opt name (fields input) with
  | Some (Message.String value) -> Some value
  | _ -> None

let trim text =
  let strip_seq seq s =
    let rec go s =
      if
        String.length s >= String.length seq
        && String.sub s (String.length s - String.length seq)
             (String.length seq)
           = seq
      then go (String.sub s 0 (String.length s - String.length seq))
      else s
    in
    go s
  in
  text |> strip_seq "\xc2\xa0" |> strip_seq "\xe3\x80\x80" |> String.trim

let rename_title input =
  match string_field input "title" with
  | Some title when trim title <> "" -> Ok (trim title)
  | _ -> Error "Session title must not be empty"

let interrupt_self_error = "A session can't interrupt itself or a session above it"

let artifact_source input =
  let files_ok =
    match List.assoc_opt "files" (fields input) with
    | Some (Message.Object entries) ->
        List.for_all
          (fun (_, v) -> match v with Message.String _ -> true | _ -> false)
          entries
    | _ -> false
  in
  let has_files = List.mem_assoc "files" (fields input) in
  let directory = string_field input "directory" in
  if has_files && not files_ok then
    Error "Expected files to be a record of strings"
  else
    match (has_files, directory) with
  | true, None -> Ok `Files
  | false, Some directory -> Ok (`Directory directory)
  | _ -> Error "Pass either files or directory"

let machine_of_path path =
  match String.index_opt path ':' with
  | Some i when i > 0 ->
      let prefix = String.sub path 0 i in
      let rest = String.sub path (i + 1) (String.length path - i - 1) in
      let name_ok =
        String.length prefix >= 2 && String.length prefix <= 63
        && prefix.[0] >= 'a' && prefix.[0] <= 'z'
        && String.for_all
             (fun c ->
               (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c = '-')
             prefix
      in
      let rooted =
        rest <> "" && not (String.starts_with ~prefix:"//" rest)
        && (rest.[0] = '/' || rest.[0] = '~'
           || (String.length rest >= 3
              && ((rest.[0] >= 'A' && rest.[0] <= 'Z')
                 || (rest.[0] >= 'a' && rest.[0] <= 'z'))
              && rest.[1] = ':' && (rest.[2] = '/' || rest.[2] = '\\')))
      in
      if name_ok && rooted && prefix <> "local" then Some prefix else None
  | _ -> None

let transfer_check ~from ~to_ =
  let source = machine_of_path from in
  let target = machine_of_path to_ in
  if source = None && target = None then
    Error "At least one path must be on a machine, such as `gpu:~/file`."
  else if source = target then
    Error
      "Source and destination must be on different machines (or one on this \
       server); use the shell tool to copy or move files within one machine."
  else Ok ()

type permission_request = {
  action : string;
  resources : string list;
  save : string list option;
  metadata : (string * string) list;
}

type perm_target = {
  resource : string;
  always : string;
  external_resource : string option;
  external_save : string option;
}

let dirname path =
  match String.rindex_opt path '/' with
  | None -> "."
  | Some 0 -> "/"
  | Some i -> String.sub path 0 i

let starts_with s prefix =
  String.length s >= String.length prefix
  && String.sub s 0 (String.length prefix) = prefix

let perm_target ~cwd ~directory path =
  match machine_of_path path with
  | Some machine ->
      let rest =
        String.sub path (String.length machine + 1)
          (String.length path - String.length machine - 1)
      in
      let boundary =
        if directory then rest else dirname rest
      in
      let external_resource = machine ^ ":" ^ boundary ^ "/*" in
      {
        resource = machine ^ ":" ^ rest;
        always = machine ^ ":*";
        external_resource = Some external_resource;
        external_save = Some external_resource;
      }
  | None ->
      let path =
        if starts_with path "local:" then
          String.sub path 6 (String.length path - 6)
        else path
      in
      let absolute =
        if starts_with path "/" then path else cwd ^ "/" ^ path
      in
      let external_dir =
        if starts_with absolute "/ext" then Some "/ext" else None
      in
      {
        resource = path;
        always = "*";
        external_resource = external_dir;
        external_save = external_dir;
      }

let external_request targets =
  let pairs =
    List.filter_map
      (fun target ->
        Option.map
          (fun resource -> (resource, target.external_save))
          target.external_resource)
      targets
    |> List.fold_left
         (fun acc ((resource, _) as pair) ->
           if List.exists (fun (seen, _) -> seen = resource) acc then acc
           else acc @ [ pair ])
         []
  in
  match pairs with
  | [] -> []
  | _ ->
      [
        {
          action = "external_directory";
          resources = List.map fst pairs;
          save =
            (if List.for_all (fun (_, save) -> save <> None) pairs then
               Some (List.filter_map snd pairs)
             else None);
          metadata = [];
        };
      ]

let leaf_request action target =
  {
    action;
    resources = [ target.resource ];
    save = Some [ target.always ];
    metadata = [];
  }

let permission_requests ~cwd definition input =
  match qualified_path definition with
  | "opencode.session.move" -> (
      match string_field input "directory" with
      | Some directory ->
          external_request [ perm_target ~cwd ~directory:true directory ]
      | None -> [])
  | "opencode.worktree_remove" -> (
      match string_field input "directory" with
      | Some directory ->
          [ leaf_request "edit" (perm_target ~cwd ~directory:true directory) ]
      | None -> [])
  | "machine.copy" -> (
      match (string_field input "from", string_field input "to") with
      | Some from, Some to_ ->
          let source = perm_target ~cwd ~directory:false from in
          let target = perm_target ~cwd ~directory:false to_ in
          external_request [ source; target ]
          @ [ leaf_request "read" source; leaf_request "edit" target ]
      | _ -> [])
  | "opencode.artifact_create" -> (
      match string_field input "directory" with
      | Some directory ->
          let target = perm_target ~cwd ~directory:true directory in
          external_request [ target ] @ [ leaf_request "read" target ]
      | None -> [])
  | _ -> []

let decode definition input =
  let issues = ref [] in
  let issue path message = issues := !issues @ [ (path, message) ] in
  let field input name = List.assoc_opt name (fields input) in
  let req_string input path name =
    match field input name with
    | Some (Message.String value) -> Some value
    | Some _ ->
        issue path "Expected string";
        None
    | None ->
        issue path "Missing key";
        None
  in
  let opt_string input path name =
    match field input name with
    | None -> None
    | Some (Message.String value) -> Some value
    | Some _ ->
        issue path "Expected string";
        None
  in
  let non_empty path = function
    | Some value when value = "" ->
        issue path "Expected a length of at least 1"
    | _ -> ()
  in
  let req_non_empty input path name =
    let value = req_string input path name in
    non_empty path value;
    value
  in
  let starts_with_check path prefix = function
    | Some value when not (starts_with value prefix) ->
        issue path
          (Printf.sprintf "Expected a string starting with \"%s\"" prefix)
    | _ -> ()
  in
  let opt_bool input path name =
    match field input name with
    | None | Some (Message.Bool _) -> ()
    | Some _ -> issue path "Expected boolean"
  in
  let opt_int input path name ?min ?max () =
    let check value =
      (match min with
       | Some min when value < min ->
           issue path
             (Printf.sprintf "Expected a value greater than or equal to %d"
                min)
       | _ -> ());
      match max with
      | Some max when value > max ->
          issue path
            (Printf.sprintf "Expected a value less than or equal to %d" max)
      | _ -> ()
    in
    match field input name with
    | None -> ()
    | Some (Message.Int value) -> check value
    | Some (Message.Float value) when Float.is_integer value ->
        check (int_of_float value)
    | Some _ -> issue path "Expected integer"
  in
  let opt_enum input path name values =
    match opt_string input path name with
    | Some value when not (List.mem value values) ->
        issue path
          (Printf.sprintf "Expected %s"
             (String.concat " | "
                (List.map (fun value -> "\"" ^ value ^ "\"") values)))
    | _ -> ()
  in
  let session_id input path name ~required =
    let value =
      if required then req_string input path name
      else opt_string input path name
    in
    starts_with_check path "ses" value
  in
  let artifact_files input =
    match field input "files" with
    | None -> ()
    | Some (Message.Object entries) ->
        List.iter
          (fun (path, value) ->
            match value with
            | Message.String _ -> ()
            | _ -> issue ("files." ^ path) "Expected string")
          entries
    | Some _ -> issue "files" "Expected an object"
  in
  (match input with
   | Message.Object _ -> ()
   | _ -> issue "root" "Expected an object");
  if !issues = [] then
    (match qualified_path definition with
     | "opencode.session.rename" ->
         session_id input "sessionID" "sessionID" ~required:false;
         non_empty "title" (req_string input "title" "title")
     | "opencode.session.move" ->
         session_id input "sessionID" "sessionID" ~required:false;
         ignore (req_non_empty input "directory" "directory")
     | "opencode.worktree_create" ->
         (match req_string input "name" "name" with
          | Some name when trim name = "" ->
              issue "name" "Expected a length of at least 1"
          | _ -> ())
     | "opencode.worktree_list" -> ()
     | "opencode.worktree_remove" ->
         ignore (req_non_empty input "directory" "directory");
         opt_bool input "force" "force"
     | "opencode.models" ->
         ignore (opt_string input "query" "query");
         ignore (opt_string input "provider" "provider");
         opt_enum input "type" "type" [ "chat"; "image"; "video"; "decision" ];
         opt_bool input "all" "all";
         opt_int input "limit" "limit" ~min:1 ~max:100 ();
         opt_int input "offset" "offset" ~min:0 ()
     | "opencode.session.interrupt" ->
         session_id input "sessionID" "sessionID" ~required:true
     | "opencode.artifact_create" ->
         ignore (req_string input "title" "title");
         artifact_files input;
         ignore (opt_string input "directory" "directory");
         ignore (opt_string input "entry" "entry");
         ignore (opt_string input "provider" "provider");
         opt_enum input "visibility" "visibility"
           [ "local"; "private"; "public" ]
     | "opencode.read_mcp_resource" ->
         ignore (req_string input "server" "server");
         ignore (req_string input "uri" "uri")
     | "machine.copy" ->
         ignore (req_string input "from" "from");
         ignore (req_string input "to" "to")
     | _ -> ());
  match !issues with [] -> Ok () | issues -> Error issues

let validate ~session_id definition input =
  match qualified_path definition with
  | "opencode.session.rename" -> (
      match rename_title input with Ok _ -> Ok () | Error e -> Error e)
  | "opencode.artifact_create" -> (
      match artifact_source input with Ok _ -> Ok () | Error e -> Error e)
  | "machine.copy" -> (
      match (string_field input "from", string_field input "to") with
      | Some from, Some to_ -> transfer_check ~from ~to_
      | _ -> Ok ())
  | "opencode.session.interrupt" -> (
      match string_field input "sessionID" with
      | Some target when target = session_id -> Error interrupt_self_error
      | _ -> Ok ())
  | _ -> Ok ()

let unavailable definition =
  Printf.sprintf "Unable to run %s: no host service is available in this session."
    (qualified_path definition)
