(* Host side of the plugin frontend-renderer protocol (see
   Plugin_sdk.serve_frontend). A plugin ships its own renderer
   executable; the host spawns it on mode entry, forwards state
   snapshots (settled entries incrementally, live entries and
   composer/footer state every paint) and renderer-claimed keys,
   and paints exactly the lines the renderer returns. Layout,
   transcript cells, composer, footer/status and keymap state
   are the plugin's; session engine, input editing and the tty
   stay host-side. No plugin-specific logic lives here. *)

type t = {
  name : string;
  exit_slashes : string list;
  keys : string list;
  session_id : string option;
  global_session : bool;
  title : string option;
  (* renderer draws question/permission blocker footers itself *)
  blockers : bool;
  mutex : Mutex.t;
  oc : out_channel;
  ic : in_channel;
  pid : int;
  mutable alive : bool;
  mutable modal : bool;
  mutable sent_settled : int;
  mutable sent_width : int;
}

type frame = {
  settled : string list;
  live : string list;
  footer : string list;
  cursor_row : int;
  cursor_col : int;
  (* generic renderer request riding the frame, e.g.
     "load-older-history" (see Plugin_sdk.fe_frame_action) *)
  action : string option;
}

let strings_field fields name =
  match List.assoc_opt name fields with
  | Some (Json.Array items) ->
      List.filter_map (function Json.String s -> Some s | _ -> None) items
  | _ -> []

let string_field fields name =
  match List.assoc_opt name fields with
  | Some (Json.String s) -> Some s
  | _ -> None

let int_field fields name =
  match List.assoc_opt name fields with
  | Some (Json.Number n) -> int_of_string_opt n |> Option.value ~default:0
  | _ -> 0

let spawn path =
  if not (Sys.file_exists path) then None
  else
    try
      let stdin_read, stdin_write = Unix.pipe ~cloexec:true () in
      let stdout_read, stdout_write = Unix.pipe ~cloexec:true () in
      let stderr_read, stderr_write = Unix.pipe ~cloexec:true () in
      let pid =
        Platform.Process.create_process_env path [| path |] (Unix.environment ())
          stdin_read stdout_write stderr_write
      in
      List.iter Unix.close [ stdin_read; stdout_write; stderr_write ];
      let ic = Unix.in_channel_of_descr stdout_read in
      let oc = Unix.out_channel_of_descr stdin_write in
      let ec = Unix.in_channel_of_descr stderr_read in
      ignore
        (Thread.create
           (fun () ->
             try
               while true do
                 ignore (input_line ec)
               done
             with End_of_file | Sys_error _ -> ())
           ());
      match input_line ic with
      | exception End_of_file ->
          (try ignore (Unix.waitpid [] pid) with Unix.Unix_error _ -> ());
          None
      | line -> (
          match Json.parse line with
          | Ok (Json.Object fields)
            when string_field fields "type" = Some "hello" ->
              Some
                {
                  name =
                    Option.value (string_field fields "name")
                      ~default:"frontend";
                  exit_slashes = strings_field fields "exitSlashes";
                  keys = strings_field fields "keys";
                  session_id = string_field fields "sessionId";
                  global_session =
                    List.assoc_opt "globalSession" fields
                    = Some (Json.Bool true);
                  title = string_field fields "title";
                  blockers =
                    List.assoc_opt "blockers" fields = Some (Json.Bool true);
                  mutex = Mutex.create ();
                  oc;
                  ic;
                  pid;
                  alive = true;
                  modal = false;
                  sent_settled = 0;
                  sent_width = 0;
                }
          | _ ->
              (try Platform.Process.kill pid Platform.Process.Term with Unix.Unix_error _ -> ());
              None)
    with Unix.Unix_error _ | Sys_error _ -> None

let close renderer =
  if renderer.alive then begin
    renderer.alive <- false;
    (try
       output_string renderer.oc "{\"type\":\"cleanup\"}\n";
       flush renderer.oc
     with Sys_error _ -> ());
    (try close_out renderer.oc with Sys_error _ -> ());
    (try ignore (Unix.waitpid [] renderer.pid)
     with Unix.Unix_error _ -> ())
  end

(* Serialized: paints (frame), turn context/tool calls and
   command dispatch may come from different threads; NDJSON
   request/reply pairs must never interleave. *)
let request renderer payload =
  Mutex.lock renderer.mutex;
  let result =
    if not renderer.alive then None
    else
      try
        output_string renderer.oc (Json.to_string payload ^ "\n");
        flush renderer.oc;
        match input_line renderer.ic with
        | exception End_of_file ->
            renderer.alive <- false;
            None
        | line -> (
            match Json.parse line with
            | Ok (Json.Object fields) -> Some fields
            | _ -> None)
      with Sys_error _ ->
        renderer.alive <- false;
        None
  in
  Mutex.unlock renderer.mutex;
  result

(* Generic capability requests (see Plugin_sdk.serve_frontend):
   context (per-turn tool injection), command (submitted line
   -> action), tool (model tool call -> result/error/action),
   header (initial entry text), layout (frame composition for
   a layout renderer). All plugin logic lives plugin-side. *)
let capability renderer kind fields =
  request renderer
    (Json.Object (("type", Json.String kind) :: fields))

(* One paint. [settled] is the full settled entry list; only the
   tail the renderer has not seen is sent (reset on shrink or
   width change, when its rendered scrollback is stale). *)
let frame renderer ~width ~height ~settled ~live ~state_fields =
  let total = List.length settled in
  let reset =
    total < renderer.sent_settled || width <> renderer.sent_width
  in
  let fresh =
    if reset then settled
    else List.filteri (fun i _ -> i >= renderer.sent_settled) settled
  in
  let entry_json (kind, text, detail) =
    Json.Object
      [
        ("kind", Json.String kind);
        ("text", Json.String text);
        ("detail", Json.String detail);
      ]
  in
  let payload =
    Json.Object
      ([
         ("type", Json.String "frame");
         ("width", Json.Number (string_of_int width));
         ("height", Json.Number (string_of_int height));
         ("reset", Json.Bool reset);
         ("settled", Json.Array (List.map entry_json fresh));
         ("live", Json.Array (List.map entry_json live));
       ]
      @ state_fields)
  in
  match request renderer payload with
  | Some fields
    when string_field fields "type" = Some "frame_result" ->
      renderer.sent_settled <- total;
      renderer.sent_width <- width;
      Some
        {
          settled = strings_field fields "settled";
          live = strings_field fields "live";
          footer = strings_field fields "footer";
          cursor_row = int_field fields "cursorRow";
          cursor_col = int_field fields "cursorCol";
          action = string_field fields "action";
        }
  | _ -> None

(* Key dispatch. The renderer may answer "modal" / "unmodal"
   to enter/leave a modal surface (e.g. a transcript pager):
   while modal, the host forwards navigation keys to it. *)
let key renderer name =
  match
    request renderer
      (Json.Object
         [ ("type", Json.String "key"); ("key", Json.String name) ])
  with
  | Some fields ->
      let action = string_field fields "action" in
      (match action with
       | Some "modal" -> renderer.modal <- true
       | Some "unmodal" -> renderer.modal <- false
       | _ -> ());
      action
  | None -> None

(* Discover an installed plugin frontend by mode name: scan the
   config and project plugin directories for a [frontend]
   executable whose hello name matches. Used when switching
   between plugin frontends from inside one (/mini-mode inside
   muse etc.), where no TUI dispatch carried the renderer path. *)
let discover ~name =
  let home = Option.value (Sys.getenv_opt "HOME") ~default:"." in
  let config =
    match Sys.getenv_opt "XDG_CONFIG_HOME" with
    | Some dir when dir <> "" -> dir
    | _ -> Filename.concat home ".config"
  in
  let roots =
    [
      Filename.concat (Filename.concat config "opencode") "plugin";
      Filename.concat (Filename.concat config "opencode") "plugins";
      Filename.concat (Filename.concat (Sys.getcwd ()) ".opencode") "plugin";
      Filename.concat (Filename.concat (Sys.getcwd ()) ".opencode") "plugins";
    ]
  in
  let candidates =
    List.concat_map
      (fun root ->
        match Sys.readdir root with
        | exception Sys_error _ -> []
        | entries ->
            Array.to_list entries
            |> List.map (fun entry ->
                   (* Win32 packages ship [frontend.exe] *)
                   Plugin_ocaml.sibling_executable
                     (Filename.concat root entry) "frontend")
            |> List.filter Sys.file_exists)
      roots
  in
  List.find_map
    (fun path ->
      match spawn path with
      | Some renderer when renderer.name = name -> Some (path, renderer)
      | Some renderer ->
          close renderer;
          None
      | None -> None)
    candidates
