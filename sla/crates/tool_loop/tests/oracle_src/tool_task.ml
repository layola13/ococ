(* Narrow face of lib/tool_task.ml: Subagent.validate, Question
   (validate/execute/form) and Todo (validate/execute/summarize)
   verbatim in behavior; registry descriptions verbatim. *)

type permission_request = {
  action : string;
  resources : string list;
  save : string list option;
}

type issue = string * string

type failure = { message : string; type_ : string }

let failure ?(type_ = "tool.execution") message = { message; type_ }

let validate_string issues fields path name =
  match List.assoc_opt name fields with
  | Some (Json.String value) -> Some value
  | Some _ ->
      issues := !issues @ [ (path, "Expected string") ];
      None
  | None ->
      issues := !issues @ [ (path, "Missing key") ];
      None

let validate_optional_string issues fields path name =
  match List.assoc_opt name fields with
  | None -> None
  | Some (Json.String value) -> Some value
  | Some _ ->
      issues := !issues @ [ (path, "Expected string") ];
      None

module Subagent = struct
  let name = "subagent"

  let id = "opencode.tool.subagent"

  let description ?(wait = false) ?(join = false) () =
    String.concat "\n"
      [
        "Spawns an agent in a child session to work on the specified task.";
        (if join then
           "Subagents always run in the background: the call returns \
            immediately with a sessionID, and you receive a \
            `<background-result kind=\"subagent\">` message when the child \
            goes idle."
         else
           "Subagents always run in the background: the call returns \
            immediately with a sessionID, and you receive a \
            `<background-result kind=\"subagent\">` message each time the \
            child goes idle, including after later work.");
        (if wait then
           "Keep working on non-overlapping tasks, or call `wait` when you \
            have nothing else to do. Do not sleep, poll, or proactively \
            check on the child's progress."
         else
           "Keep working on non-overlapping tasks, or briefly tell the user \
            what you launched and end your response. Do not sleep, poll, or \
            proactively check on the child's progress.");
        "New child sessions start with fresh context, so include all \
         relevant context and instructions when you don't pass a sessionID.";
        "Pass the returned sessionID to continue that specific child \
         conversation. A follow-up to a running child joins its current \
         run.";
      ]

  type input = {
    agent : string;
    description : string;
    prompt : string;
    model : string option;
    session_id : string option;
  }

  let validate json =
    match json with
    | Json.Object fields ->
        let issues = ref [] in
        let agent = validate_string issues fields "agent" "agent" in
        let description =
          validate_string issues fields "description" "description"
        in
        let prompt = validate_string issues fields "prompt" "prompt" in
        let model =
          match validate_optional_string issues fields "model" "model" with
          | Some "" -> None
          | model -> model
        in
        let session_id =
          match
            validate_optional_string issues fields "sessionID" "sessionID"
          with
          | Some "" -> None
          | Some id
            when not
                   (String.length id >= 3 && String.sub id 0 3 = "ses") ->
              issues :=
                !issues
                @ [ ("sessionID", "Expected a string starting with \"ses\"") ];
              None
          | session_id -> session_id
        in
        (match (!issues, agent, description, prompt) with
        | [], Some agent, Some description, Some prompt ->
            Ok { agent; description; prompt; model; session_id }
        | _ -> Error !issues)
    | _ -> Error [ ("root", "Expected an object") ]
end

module Question = struct
  let name = "question"

  let id = "opencode.tool.question"

  let description =
    {|Use this tool when you genuinely need a decision or clarification from the user, whether before starting, while working, or at the end of a turn. This allows you to:
1. Gather user preferences or requirements
2. Clarify ambiguous instructions
3. Get decisions on implementation or plan choices
4. Offer choices to the user about what direction or next step to take.

Usage notes:
- Only ask when the answer cannot be resolved from the codebase or context
- A "Type your own answer" option is added automatically; don't include a separate option for free form answers
- Set `multiple: true` to allow selecting more than one option
- If you recommend a specific option, make that the first option in the list and add "(Recommended)" at the end of the label|}

  type option_ = { label : string; description : string }

  type prompt = {
    question : string;
    header : string;
    options : option_ list;
    multiple : bool option;
  }

  type input = { questions : prompt list }

  type output = { answers : string list list }

  type result = { output : output; content : string; metadata : Json.t }

  exception Cancelled

  let permission_request =
    { action = "question"; resources = [ "*" ]; save = None }

  let to_model_content questions answers =
    let formatted =
      List.mapi
        (fun index (question : prompt) ->
          let answer =
            match List.nth_opt answers index with
            | Some (_ :: _ as values) -> String.concat ", " values
            | _ -> "Unanswered"
          in
          Printf.sprintf "\"%s\"=\"%s\"" question.question answer)
        questions
      |> String.concat ", "
    in
    "User has answered your questions: " ^ formatted
    ^ ". You can now continue with the user's answers in mind."

  type field = {
    key : string;
    title : string;
    description : string;
    type_ : string;
    options : (string * string * string) list;
    custom : bool;
  }

  let to_field (question : prompt) index =
    {
      key = "q" ^ string_of_int index;
      title = question.header;
      description = question.question;
      type_ =
        (if question.multiple = Some true then "multiselect" else "string");
      options =
        List.map
          (fun (option : option_) ->
            (option.label, option.label, option.description))
          question.options;
      custom = true;
    }

  type form_request = {
    session_id : string;
    title : string;
    metadata : Json.t;
    fields : field list;
  }

  type answer_value = Single of string | Multiple of string list

  type form_state =
    | Answered of (string * answer_value) list
    | Cancelled of string option

  let form_request ~session_id ?message_id ?parent_id ~call_id input =
    {
      session_id;
      title = "Questions";
      metadata =
        Json.Object
          [
            ("kind", Json.String "question");
            ( "tool",
              Json.Object
                (List.filter_map
                   (fun field -> field)
                   [
                     Option.map
                       (fun message_id ->
                         ("messageID", Json.String message_id))
                       message_id;
                     Some
                       ( "id",
                         Json.String
                           (Option.value parent_id ~default:call_id) );
                   ]) );
          ];
      fields = List.mapi (fun index q -> to_field q index) input.questions;
    }

  let execute ~authorize ~ask ~session_id ?message_id ?parent_id ~call_id
      input =
    if not (authorize permission_request) then
      Error "Permission denied: question"
    else
      match
        ask (form_request ~session_id ?message_id ?parent_id ~call_id input)
      with
      | Cancelled (Some message) -> Error message
      | Cancelled None -> raise Cancelled
      | Answered answers ->
          let output =
            {
              answers =
                List.mapi
                  (fun index _ ->
                    match List.assoc_opt ("q" ^ string_of_int index) answers with
                    | None -> []
                    | Some (Multiple values) -> values
                    | Some (Single value) -> [ value ])
                  input.questions;
            }
          in
          Ok
            {
              output;
              content = to_model_content input.questions output.answers;
              metadata =
                Json.Object
                  [
                    ( "answers",
                      Json.Array
                        (List.map
                           (fun values ->
                             Json.Array
                               (List.map (fun v -> Json.String v) values))
                           output.answers) );
                  ];
            }

  let validate json =
    match json with
    | Json.Object fields ->
        let issues = ref [] in
        let validate_option path json =
          match json with
          | Json.Object fields ->
              let label =
                validate_string issues fields (path ^ ".label") "label"
              in
              let description =
                validate_string issues fields (path ^ ".description")
                  "description"
              in
              (match (label, description) with
              | Some label, Some description -> Some { label; description }
              | _ -> None)
          | _ ->
              issues := !issues @ [ (path, "Expected an object") ];
              None
        in
        let validate_prompt index json =
          let path = Printf.sprintf "questions[%d]" index in
          match json with
          | Json.Object fields ->
              let question =
                validate_string issues fields (path ^ ".question") "question"
              in
              let header =
                validate_string issues fields (path ^ ".header") "header"
              in
              let options =
                match List.assoc_opt "options" fields with
                | None ->
                    issues :=
                      !issues @ [ (path ^ ".options", "Missing key") ];
                    None
                | Some (Json.Array items) ->
                    Some
                      (List.filter_map
                         (fun (index, item) ->
                           validate_option
                             (Printf.sprintf "%s.options[%d]" path index)
                             item)
                         (List.mapi (fun index item -> (index, item)) items))
                | Some _ ->
                    issues :=
                      !issues @ [ (path ^ ".options", "Expected an array") ];
                    None
              in
              let multiple =
                match List.assoc_opt "multiple" fields with
                | None -> None
                | Some (Json.Bool value) -> Some value
                | Some _ ->
                    issues :=
                      !issues
                      @ [ (path ^ ".multiple", "Expected boolean") ];
                    None
              in
              (match (question, header, options) with
              | Some question, Some header, Some options ->
                  Some { question; header; options; multiple }
              | _ -> None)
          | _ ->
              issues := !issues @ [ (path, "Expected an object") ];
              None
        in
        let questions =
          match List.assoc_opt "questions" fields with
          | None ->
              issues := !issues @ [ ("questions", "Missing key") ];
              None
          | Some (Json.Array []) ->
              issues :=
                !issues
                @ [
                    ( "questions",
                      "Expected a value with a length of at least 1" );
                  ];
              None
          | Some (Json.Array items) ->
              Some
                (List.filter_map
                   (fun (index, item) -> validate_prompt index item)
                   (List.mapi (fun index item -> (index, item)) items))
          | Some _ ->
              issues := !issues @ [ ("questions", "Expected an array") ];
              None
        in
        (match (!issues, questions) with
        | [], Some questions -> Ok { questions }
        | _ -> Error !issues)
    | _ -> Error [ ("root", "Expected an object") ]
end

module Todo = struct
  let name = "todowrite"

  let id = "opencode.tool.todo"

  let description =
    {|Create and update a todo list for the current session. The user sees it as your working plan.

Use it proactively when a task has 3 or more distinct steps, or when the user gives several tasks or asks for a todo list. Skip it for a single simple task or a purely conversational request. When in doubt, use it.

- Send the full list on every call; it replaces the previous one.
- Mark items `in_progress` when you start them and `completed` as soon as they're actually done.
- Only call it when the list changes.
|}

  type status = Pending | In_progress | Completed | Cancelled

  let status_to_string = function
    | Pending -> "pending"
    | In_progress -> "in_progress"
    | Completed -> "completed"
    | Cancelled -> "cancelled"

  let status_of_string = function
    | "pending" -> Some Pending
    | "in_progress" -> Some In_progress
    | "completed" -> Some Completed
    | "cancelled" -> Some Cancelled
    | _ -> None

  type info = { content : string; status : status }

  type input = { todos : info list }

  type output = { todos : info list }

  type result = { output : output; content : string; metadata : Json.t }

  let permission_request =
    { action = name; resources = [ "*" ]; save = Some [ "*" ] }

  let summarize (todos : info list) =
    match todos with
    | [] -> "Todos cleared"
    | _ ->
        let count status =
          List.length (List.filter (fun (todo : info) -> todo.status = status) todos)
        in
        let counts =
          Printf.sprintf "%d/%d completed" (count Completed)
            (List.length todos)
          :: List.filter_map
               (fun status ->
                 let n = count status in
                 if n = 0 then None
                 else
                   Some
                     (Printf.sprintf "%d %s" n
                        (String.map
                           (fun c -> if c = '_' then ' ' else c)
                           (status_to_string status))))
               [ In_progress; Pending; Cancelled ]
          |> String.concat ", "
        in
        let active =
          List.filter (fun (todo : info) -> todo.status = In_progress) todos
          |> List.map (fun (todo : info) -> Json.to_string (Json.String todo.content))
        in
        "Todos updated: " ^ counts
        ^
        if active = [] then ""
        else ". In progress: " ^ String.concat ", " active

  let info_to_json (todo : info) =
    Json.Object
      [
        ("content", Json.String todo.content);
        ("status", Json.String (status_to_string todo.status));
      ]

  let todos_to_json (todos : info list) = Json.Array (List.map info_to_json todos)

  type state = { mutable current : info list }

  let create_state () = { current = [] }

  let execute ~authorize ?state input =
    if not (authorize permission_request) then
      Error "Unable to update todos"
    else begin
      (match state with Some state -> state.current <- input.todos | None -> ());
      let output = { todos = input.todos } in
      Ok
        {
          output;
          content = summarize input.todos;
          metadata = Json.Object [ ("todos", todos_to_json input.todos) ];
        }
    end

  let validate json =
    match json with
    | Json.Object fields ->
        let issues = ref [] in
        let validate_info index json =
          let path = Printf.sprintf "todos[%d]" index in
          match json with
          | Json.Object fields ->
              let content =
                validate_string issues fields (path ^ ".content") "content"
              in
              let status =
                match List.assoc_opt "status" fields with
                | None ->
                    issues :=
                      !issues @ [ (path ^ ".status", "Missing key") ];
                    None
                | Some (Json.String text) -> (
                    match status_of_string text with
                    | Some status -> Some status
                    | None ->
                        issues :=
                          !issues
                          @ [
                              ( path ^ ".status",
                                "Expected \"pending\" | \"in_progress\" | \
                                 \"completed\" | \"cancelled\"" );
                            ];
                        None)
                | Some _ ->
                    issues :=
                      !issues
                      @ [
                          ( path ^ ".status",
                            "Expected \"pending\" | \"in_progress\" | \
                             \"completed\" | \"cancelled\"" );
                        ];
                    None
              in
              (match (content, status) with
              | Some content, Some status -> Some { content; status }
              | _ -> None)
          | _ ->
              issues := !issues @ [ (path, "Expected an object") ];
              None
        in
        let todos =
          match List.assoc_opt "todos" fields with
          | None ->
              issues := !issues @ [ ("todos", "Missing key") ];
              None
          | Some (Json.Array items) ->
              Some
                (List.filter_map
                   (fun (index, item) -> validate_info index item)
                   (List.mapi (fun index item -> (index, item)) items))
          | Some _ ->
              issues := !issues @ [ ("todos", "Expected an array") ];
              None
        in
        (match (!issues, todos) with
        | [], Some todos -> Ok { todos }
        | _ -> Error !issues)
    | _ -> Error [ ("root", "Expected an object") ]
end
