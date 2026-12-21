(* Narrow face of lib/tool_hooks.ml: Skill execute_typed,
   Cancel.execute and Env_secret helpers verbatim in behavior
   (prepare_files over the skill record only, no disk scan;
   redactor needles are the raw and trimmed secrets). *)

type permission_request = {
  action : string;
  resources : string list;
  save : string list option;
}

let trim = String.trim

module Skill = struct
  let name = "skill"

  let id = "opencode.tool.skill"

  let description =
    String.concat "\n"
      [
        "Load a specialized skill's instructions and resources into the \
         current conversation when the task at hand matches its description.";
        "";
        "The skill ID must match an available skill or a skill explicitly \
         referenced by the user.";
      ]

  type input = { id : string }

  type output = { directory : string; content : string }

  type result = { output : output; content : string; metadata : Json.t }

  let unable_to_load id = "Unable to load skill " ^ id

  let to_model_output ~name ~content ~directory files =
    String.concat "\n"
      ([
         Printf.sprintf "<skill_content name=\"%s\">" name;
         "# Skill: " ^ name;
         "";
         trim content;
         "";
         "Base directory for this skill: " ^ directory;
         "Relative paths in this skill (e.g., scripts/, reference/) are \
          relative to this base directory.";
         "Note: file list is sampled.";
         "";
         "<skill_files>";
       ]
      @ List.map (fun file -> "<file>" ^ file ^ "</file>") files
      @ [ "</skill_files>"; "</skill_content>" ])

  let prepare_files (skill : Instructions.skill) =
    if Instructions.is_uri skill.path then
      skill.files |> List.map fst
      |> List.filter (fun file -> file <> "SKILL.md")
      |> List.sort String.compare
      |> List.filteri (fun index _ -> index < 10)
      |> List.map (fun file -> Instructions.uri ~file skill.id)
    else if skill.files <> [] then
      skill.files |> List.map fst |> List.sort String.compare
      |> List.filteri (fun index _ -> index < 10)
      |> List.map (fun file -> Filename.dirname skill.path ^ "/" ^ file)
    else []

  let permission_request (skill : Instructions.skill) =
    match (skill.origin_server, Instructions.origin_version_of skill.id) with
    | Some _, Some version ->
        let versioned = skill.id ^ "@" ^ version in
        {
          action = name;
          resources = [ skill.id; versioned ];
          save = Some [ versioned ];
        }
    | _ -> { action = name; resources = [ skill.id ]; save = Some [ skill.id ] }

  let execute_typed ~authorize ~resolve input =
    match resolve input.id with
    | Error _ ->
        Error { Tool_task.message = unable_to_load input.id; type_ = "unknown" }
    | Ok None -> Error (Tool_task.failure (unable_to_load input.id))
    | Ok (Some skill) ->
        if not (authorize (permission_request skill)) then
          Error
            {
              Tool_task.message = unable_to_load input.id;
              type_ = "permission.rejected";
            }
        else
          let directory =
            if Instructions.is_uri skill.Instructions.path then
              Instructions.uri skill.id
            else Filename.dirname skill.Instructions.path
          in
          let content =
            to_model_output ~name:skill.name
              ~content:(Instructions.instructions_text skill)
              ~directory (prepare_files skill)
          in
          Ok
            {
              output = { directory; content };
              content;
              metadata =
                Json.Object
                  [
                    ("name", Json.String skill.name);
                    ("directory", Json.String directory);
                  ];
            }
end

module Wait = struct
  let name = "wait"

  let id = "opencode.tool.wait"

  let description =
    "Pause until a background job you started finishes. Call it only when \
     you have no other work. It returns as soon as a job finishes, with \
     that job's result, when a user message or automation arrives, or \
     right away if nothing is running. After about 4.5 minutes it returns \
     with the jobs still running and how long each has run; call it again \
     to keep waiting. A result returned here isn't sent again as a \
     <background-result>."
end

module Cancel = struct
  let name = "cancel"

  let id = "opencode.tool.cancel"

  let description =
    "Cancel background work by the id from its <background-result> tag or \
     the call that started it. A cancelled job sends no \
     <background-result>; this call's result is the last word on it."

  type outcome = Cancelled | Finished | Missing

  let line outcome id =
    match outcome with
    | Cancelled -> "Cancelled " ^ id ^ "."
    | Finished -> id ^ " had already finished."
    | Missing -> "No running background work with id " ^ id ^ "."

  let execute ~outcome ids =
    let seen = ref [] in
    ids
    |> List.filter (fun id ->
           if List.mem id !seen then false
           else (
             seen := id :: !seen;
             true))
    |> List.map (fun id -> line (outcome id) id)
    |> String.concat "\n"
end

module Env_secret = struct
  let name = "request_secret"

  let id = "opencode.tool.env-secret"

  let description =
    "Request a named environment secret (such as an API key) from the user \
     via a masked, write-only UI prompt.\n\
     Use this tool when a command or task requires an environment variable \
     secret (e.g. ELEVENLABS_API_KEY) that is not currently configured.\n\
     The user enters the secret directly into OpenCode's local secret \
     store; this tool returns only confirmation that it is set and injected \
     into shell commands (outputs are best-effort scrubbed)."

  let valid_name value =
    let length = String.length value in
    length >= 1 && length <= 128
    &&
    let first = value.[0] in
    (first = '_' || (first >= 'A' && first <= 'Z'))
    && String.for_all
         (fun c -> c = '_' || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9'))
         value

  type scope = Project | Global

  let scope_to_string = function Project -> "project" | Global -> "global"

  let scope_of_string = function
    | "project" -> Some Project
    | "global" -> Some Global
    | _ -> None

  type input = { name : string; reason : string option; scope : scope option }

  type output = { name : string; status : string; scope : scope }

  type result = { output : output; content : string; metadata : Json.t }

  let permission_request (input : input) =
    { action = name; resources = [ input.name ]; save = Some [ "*" ] }

  let form_tool : (string * string) option ref = ref None

  let last_error_metadata : Json.t option ref = ref None

  let min_secret_length = 6

  type redactor = {
    active : bool;
    max_needle_length : int;
    text : string -> string;
    value : Json.t -> Json.t;
  }

  let create_redactor secrets retired =
    let needles = ref [] in
    let register name raw =
      let replacement = "[REDACTED:" ^ name ^ "]" in
      let add candidate =
        if
          String.length candidate >= min_secret_length
          && not (List.mem_assoc candidate !needles)
        then needles := (candidate, replacement) :: !needles
      in
      add raw;
      let trimmed = trim raw in
      if trimmed <> raw then add trimmed
    in
    List.iter (fun (name, raw) -> register name raw) secrets;
    List.iter (fun (name, raw) -> register name raw) retired;
    if !needles = [] then
      {
        active = false;
        max_needle_length = 0;
        text = (fun input -> input);
        value = (fun input -> input);
      }
    else
      let ordered =
        List.sort
          (fun (a, _) (b, _) -> compare (String.length b) (String.length a))
          !needles
      in
      let max_needle_length =
        match ordered with [] -> 0 | (first, _) :: _ -> String.length first
      in
      let text input =
        if String.length input < min_secret_length then input
        else
          let buffer = Buffer.create (String.length input) in
          let rec go i =
            if i < String.length input then
              let matched =
                List.find_opt
                  (fun (needle, _) ->
                    i + String.length needle <= String.length input
                    && String.sub input i (String.length needle) = needle)
                  ordered
              in
              match matched with
              | Some (needle, replacement) ->
                  Buffer.add_string buffer replacement;
                  go (i + String.length needle)
              | None ->
                  Buffer.add_char buffer input.[i];
                  go (i + 1)
          in
          go 0;
          Buffer.contents buffer
      in
      let rec value = function
        | Json.String s -> Json.String (text s)
        | Json.Array items -> Json.Array (List.map value items)
        | Json.Object fields ->
            Json.Object (List.map (fun (k, v) -> (text k, value v)) fields)
        | other -> other
      in
      { active = true; max_needle_length; text; value }
end
