(* Oracle face for Session_deep forms: scripted form state.
   form_entry verbatim from lib/session_deep.ml; creation/reply
   validation is replaced by scripted errors and scripted poll
   states (the last scripted state repeats). *)

type form_entry = {
  form_id : string;
  session_id : string;
  title : string;
  metadata : Json.t option;
  fields : Json.t list;
  mutable state : Json.t;
}

type form_error =
  | Form_already_exists of string
  | Form_invalid of string
  | Form_not_found
  | Form_already_settled
  | Form_invalid_answer of string

type state = {
  forms : (string, form_entry) Hashtbl.t;
  mutable counter : int;
  polls : (string, Json.t list ref) Hashtbl.t;
  create_errors : (string, string) Hashtbl.t;
  reply_errors : (string, string) Hashtbl.t;
  mutable log : string list;
}

let create_state () =
  {
    forms = Hashtbl.create 16;
    counter = 0;
    polls = Hashtbl.create 8;
    create_errors = Hashtbl.create 4;
    reply_errors = Hashtbl.create 4;
    log = [];
  }

let make_state = create_state

let record state line = state.log <- state.log @ [ line ]

let script_log state = state.log

let script_set_polls state id states =
  Hashtbl.replace state.polls id (ref states)

let script_create_error state id message =
  Hashtbl.replace state.create_errors id message

let script_reply_error state id message =
  Hashtbl.replace state.reply_errors id message

let status_of entry =
  match Json.find "status" entry.state with
  | Some (Json.String status) -> status
  | _ -> ""

let form_create state ~id ~session_id ~title ~metadata ~fields =
  let id =
    match id with
    | Some id -> id
    | None ->
        state.counter <- state.counter + 1;
        "frm_sd" ^ string_of_int state.counter
  in
  record state ("form_create|" ^ id ^ "|" ^ session_id ^ "|" ^ title);
  match Hashtbl.find_opt state.create_errors id with
  | Some message -> Error (Form_invalid message)
  | None ->
      if Hashtbl.mem state.forms id then Error (Form_already_exists id)
      else
        let entry =
          {
            form_id = id;
            session_id;
            title;
            metadata;
            fields;
            state = Json.Object [ ("status", Json.String "pending") ];
          }
        in
        Hashtbl.replace state.forms id entry;
        Ok entry

let form_get state id =
  record state ("form_get|" ^ id);
  match Hashtbl.find_opt state.forms id with
  | None -> None
  | Some entry ->
      (match Hashtbl.find_opt state.polls id with
       | Some states -> (
           match !states with
           | next :: rest ->
               entry.state <- next;
               if rest <> [] then states := rest
           | [] -> ())
       | None -> ());
      Some entry

let form_reply state ~id ~answer =
  record state
    ("form_reply|" ^ id ^ "|" ^ Json.to_string (Json.Object answer));
  match Hashtbl.find_opt state.reply_errors id with
  | Some message -> Error (Form_invalid_answer message)
  | None -> (
      match Hashtbl.find_opt state.forms id with
      | None -> Error Form_not_found
      | Some entry ->
          if status_of entry <> "pending" then Error Form_already_settled
          else begin
            entry.state <-
              Json.Object
                [
                  ("status", Json.String "answered");
                  ("answer", Json.Object answer);
                ];
            Ok ()
          end)

let form_cancel state ~id ~message =
  record state
    ("form_cancel|" ^ id ^ "|"
    ^ (match message with Some message -> message | None -> "-"));
  match Hashtbl.find_opt state.forms id with
  | None -> Error Form_not_found
  | Some entry ->
      if status_of entry <> "pending" then Error Form_already_settled
      else begin
        entry.state <-
          Json.Object
            ([ ("status", Json.String "cancelled") ]
            @
            match message with
            | Some message -> [ ("message", Json.String message) ]
            | None -> []);
        Ok ()
      end
