(* OCaml TUI plugins (packages/plugin/src/tui/{plugin,context}.ts,
   packages/tui/src/plugin/context.tsx semantics): an external TUI
   plugin is a compiled OCaml executable (the [tui] entry in the
   plugin directory; see docs/PLUGIN-OCAML.md) speaking NDJSON on
   stdin/stdout. It emits a ready line carrying its registrations
   (keymap layer commands palette/slash/bind, bindings, modes,
   toasts, slot claims with pre-rendered slot texts, router
   pages), then answers dispatch/slot_render/cleanup lines;
   toast/dialog/panel requests round-trip over the same pipe, so
   setup/run/cleanup side effects are real. There is no JS host:
   JS/TS TUI entries fail with an explicit migration error and
   Bun/Node is never spawned. (Module name kept from the legacy
   JS host this protocol replaced.) *)

type command = {
  key : string;
  (* owning TUI plugin id, tagged by the host when it
     flattens per-plugin command lists: slash completion
     gates on it so a toggled-off plugin's commands vanish
     even from a candidates snapshot built before the
     toggle landed *)
  owner : string option;
  id : string option;
  title : string option;
  description : string option;
  group : string option;
  slash_name : string option;
  slash_aliases : string list;
  slash_arguments : bool;
  prompt_prefix : string option;
  context_menu : string option;
  bind : string option;
  bind_disabled : bool; (* bind: false *)
  palette : bool;
  suggested : bool;
  enabled : bool;
  (* keymap layer fields (KeymapLayer): mode defaults to base,
     global opts out, priority resolves conflicts, target limits
     to a focused renderable *)
  layer_mode : string;
  layer_priority : int;
  layer_enabled : bool;
  layer_target : string option;
  layer_target_active : bool;
}

(* KeymapLayer.bindings: configured bindings for these command
   IDs are active in the layer *)
type layer_binding = {
  binding_id : string;
  binding_mode : string;
  binding_priority : int;
  binding_enabled : bool;
  binding_target_active : bool;
}

(* ui.toast.show options (plugin/tui/context.ts ToastOptions):
   variant defaults to info and duration to 5000 in the host
   (ui/toast.tsx); sessionID drives the title-default + Open
   action adaptation in plugin/api.tsx. *)
type toast = {
  title : string option;
  message : string;
  variant : string option;
  duration_ms : int option;
  session_id : string option;
}

(* ui.dialog request from the plugin: confirm/prompt/select/alert
   block the plugin until the TUI answers (dialog_result). *)
type dialog_option = {
  option_title : string;
  option_description : string option;
  option_footer : string option;
  option_category : string option;
  option_disabled : bool;
}

type dialog_action = {
  action_bind : string option;
  action_title : string;
  action_side : string option;
  action_selection : string; (* "required" | "none" *)
}

type dialog_request = {
  seq : int; (* plugin dialog seq; 0 = none (JS show) *)
  kind : string;
  title : string;
  message : string option;
  description : string option;
  placeholder : string option;
  value : string option;
  secret : bool;
  multiline : bool;
  confirm_label : string option;
  cancel_label : string option;
  danger : bool; (* confirm defaults to Cancel unless false *)
  filter : string option; (* select: preset search text *)
  return_filter : bool; (* select: answer {index, filter} *)
  options : dialog_option list;
  current_index : int option;
  actions : dialog_action list;
  size : string; (* dialog.set size, medium default *)
  centered : bool;
  (* DialogSelectOptions.search round-trip to the plugin; None
     keeps the built-in fuzzy filter *)
  mutable search_fn : (string -> int list option) option;
  (* DialogSelectAction onTrigger round-trip: action index,
     selected option index *)
  mutable action_fn : (int -> int option -> unit) option;
  (* ui.dialog.clear/set arriving while the dialog is open
     (dialog.tsx clear/setCentered/setSize are live): polled by
     the presenting loop; Clear resolves the dialog undefined *)
  mutable clear_poll :
    unit -> [ `None | `Clear | `Set of string * bool ];
}

(* panel-host.tsx Slot input + focus/close/toggleFullscreen
   callbacks surfacing as events for the wiring loop. *)
type slot_input = {
  session_id : string;
  name : string;
  width : int;
  presentation : string;
  focused : bool;
}

type panel_event = Panel_focus | Panel_close | Panel_toggle of string

let default_slot_input =
  {
    session_id = "";
    name = "";
    width = 80;
    presentation = "panel";
    focused = false;
  }

type loaded = {
  plugin_id : string;
  entry : string;
  mutable commands : command list;
  mutable bindings : layer_binding list;
  mutable modes : string list;
  (* ui.dialog requests raised during setup, answered by the
     TUI after startup instead of blocking activation *)
  mutable pending_dialogs : (int * dialog_request) list;
  mutable dialog_size : string;
  mutable dialog_centered : bool;
  mutable panel_state : (string * string) option; (* name, presentation *)
  mutable panel_events : panel_event list;
  mutable pending_theme : Json.t option;
  mutable pending_layout : Json.t option;
  mutable pending_mode : string option;
  mutable pending_permission : string option;
  mutable pending_model : string option;
  mutable pending_compaction_model : string option;
  mutable pending_call_limit : string option;
  mutable pending_rotate_upstream : string option;
  mutable pending_priten_auto : string option;
  mutable pending_open_session : string option;
  mutable toasts : toast list; (* setup toasts, drained once by the host *)
  mutable pending_toasts : toast list; (* mid-dispatch ui.toast *)
  slots : string list; (* "placement:path" claims *)
  mutable slot_texts : (string * string * string) list;
  pages : string list;
  oc : out_channel;
  ic : in_channel;
  inbuf : string ref;
  pending_lines : string list ref;
  pid : int;
  mutable alive : bool;
  (* Reverse RPC handler (board.*/session.*/quota.query/...):
     a panel command's async work thread may call the host
     while a dialog (e.g. dialog_loading Working) is open.
     Serviced wherever plugin lines are read -- the request
     loop and the dialog clear_poll drain -- otherwise the
     reply never comes and the dialog sticks forever. *)
  on_reverse : (string -> Json.t -> (Json.t, string) result) option;
  request_mutex : Mutex.t;
  mutable next_request_id : int;
    (* reqId correlation: a timed-out request's late result
       has the same type as the next request's result
       (slot_render_result / dispatch_result), so type-only
       matching accepted the stale reply as fresh -- one
       cycle behind forever under a slow plugin, and a
       stale dispatch_result could carry the previous
       command's toasts/openSession. Native plugins echo
       reqId; a reply without one is accepted (compat). *)
  (* Serializes pipe writes only (not whole requests): a
     pending-dialog answer from the idle tick can land
     while a panel dispatch owns the request on another
     thread, and two output_string+flush pairs must never
     interleave bytes mid-line. *)
  write_mutex : Mutex.t;
  (* Serializes pipe reads (inbuf/pending_lines): the
     dialog clear_poll runs on the ticker thread while a
     mid-turn panel dispatch presents its dialog on the
     panel thread, and a dialog search/action round-trip
     reads on that thread -- two unguarded readers split
     lines between them and the round-trip never rechecks
     pending_lines, freezing search for its 120s deadline.
     clear_poll try-locks and skips while a reader waits. *)
  read_mutex : Mutex.t;
}

let write_line loaded text =
  Mutex.lock loaded.write_mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock loaded.write_mutex)
    (fun () ->
      output_string loaded.oc text;
      flush loaded.oc)


let string_field fields name =
  match List.assoc_opt name fields with
  | Some (Json.String value) -> Some value
  | _ -> None

let toasts_of_json = function
  | Json.Array items ->
      List.filter_map
        (function
          | Json.Object fields ->
              Option.map
                (fun message ->
                  {
                    title = string_field fields "title";
                    message;
                    variant = string_field fields "variant";
                    duration_ms =
                      (match List.assoc_opt "duration" fields with
                       | Some (Json.Number n) ->
                           Option.map int_of_float (float_of_string_opt n)
                       | _ -> None);
                    session_id = string_field fields "sessionID";
                  })
                (string_field fields "message")
          | _ -> None)
        items
  | _ -> []

let commands_of_json = function
  | Json.Array items ->
      List.filter_map
        (function
          | Json.Object fields ->
              Some
                {
                  owner = None;
                  key =
                    Option.value (string_field fields "key")
                      ~default:
                        (Option.value (string_field fields "id")
                           ~default:"");
                  id = string_field fields "id";
                  title = string_field fields "title";
                  description = string_field fields "description";
                  group = string_field fields "group";
                  slash_name = string_field fields "slash";
                  slash_aliases =
                    (match List.assoc_opt "aliases" fields with
                     | Some (Json.Array aliases) ->
                         List.filter_map
                           (function Json.String a -> Some a | _ -> None)
                           aliases
                     | _ -> []);
                  slash_arguments =
                    (match List.assoc_opt "arguments" fields with
                     | Some (Json.Bool b) -> b
                     | _ -> false);
                  prompt_prefix = string_field fields "promptPrefix";
                  context_menu = string_field fields "contextMenu";
                  bind = string_field fields "bind";
                  bind_disabled =
                    (match List.assoc_opt "bindDisabled" fields with
                     | Some (Json.Bool b) -> b
                     | _ -> false);
                  enabled =
                    (match List.assoc_opt "enabled" fields with
                     | Some (Json.Bool b) -> b
                     | _ -> true);
                  layer_mode =
                    Option.value (string_field fields "mode")
                      ~default:"base";
                  layer_priority =
                    (match List.assoc_opt "priority" fields with
                     | Some (Json.Number n) ->
                         int_of_string_opt n |> Option.value ~default:0
                     | _ -> 0);
                  layer_enabled =
                    (match List.assoc_opt "layerEnabled" fields with
                     | Some (Json.Bool b) -> b
                     | _ -> true);
                  layer_target = string_field fields "target";
                  layer_target_active =
                    (match List.assoc_opt "targetActive" fields with
                     | Some (Json.Bool b) -> b
                     | _ -> true);
                  palette =
                    (match List.assoc_opt "palette" fields with
                     | Some (Json.Bool b) -> b
                     | _ -> false);
                  suggested =
                    (match List.assoc_opt "suggested" fields with
                     | Some (Json.Bool b) -> b
                     | _ -> false);
                }
          | _ -> None)
        items
  | _ -> []

let bindings_of_json = function
  | Json.Array items ->
      List.filter_map
        (function
          | Json.Object fields ->
              Option.map
                (fun binding_id ->
                  {
                    binding_id;
                    binding_mode =
                      Option.value (string_field fields "mode")
                        ~default:"base";
                    binding_priority =
                      (match List.assoc_opt "priority" fields with
                       | Some (Json.Number n) ->
                           int_of_string_opt n |> Option.value ~default:0
                       | _ -> 0);
                    binding_enabled =
                      (match List.assoc_opt "enabled" fields with
                       | Some (Json.Bool b) -> b
                       | _ -> true);
                    binding_target_active =
                      (match List.assoc_opt "targetActive" fields with
                       | Some (Json.Bool b) -> b
                       | _ -> true);
                  })
                (string_field fields "id")
          | _ -> None)
        items
  | _ -> []

let slot_texts_of_json = function
  | Json.Array items ->
      List.filter_map
        (function
          | Json.Object fields -> (
              match
                ( string_field fields "placement",
                  string_field fields "path",
                  string_field fields "text" )
              with
              | Some placement, Some path, Some text when text <> "" ->
                  Some (placement, path, text)
              | _ -> None)
          | _ -> None)
        items
  | _ -> []

let dialog_request_of_fields ?(size = "medium") ?(centered = false)
    ?(seq = 0) fields =
  {
    seq;
    kind = Option.value (string_field fields "kind") ~default:"alert";
    title = Option.value (string_field fields "title") ~default:"";
    message = string_field fields "message";
    description = string_field fields "description";
    placeholder = string_field fields "placeholder";
    value = string_field fields "value";
    secret =
      (match List.assoc_opt "secret" fields with
       | Some (Json.Bool b) -> b
       | _ -> false);
    multiline =
      (match List.assoc_opt "multiline" fields with
       | Some (Json.Bool b) -> b
       | _ -> false);
    confirm_label = string_field fields "confirmLabel";
    cancel_label = string_field fields "cancelLabel";
    danger =
      (match List.assoc_opt "danger" fields with
       | Some (Json.Bool b) -> b
       | _ -> true);
    filter = string_field fields "filter";
    return_filter =
      (match List.assoc_opt "returnFilter" fields with
       | Some (Json.Bool b) -> b
       | _ -> false);
    current_index =
      (match List.assoc_opt "currentIndex" fields with
       | Some (Json.Number n) -> int_of_string_opt n
       | _ -> None);
    actions =
      (match List.assoc_opt "actions" fields with
       | Some (Json.Array items) ->
           List.filter_map
             (function
               | Json.Object action ->
                   Some
                     {
                       action_bind = string_field action "bind";
                       action_title =
                         Option.value (string_field action "title")
                           ~default:"";
                       action_side = string_field action "side";
                       action_selection =
                         Option.value (string_field action "selection")
                           ~default:"required";
                     }
               | _ -> None)
             items
       | _ -> []);
    size =
      (match string_field fields "size" with
       | Some ("large" | "xlarge" | "medium") as requested ->
           Option.value requested ~default:size
       | _ -> size);
    centered;
    search_fn = None;
    action_fn = None;
    clear_poll = (fun () -> `None);
    options =
      (match List.assoc_opt "options" fields with
       | Some (Json.Array items) ->
           List.filter_map
             (function
               | Json.Object option ->
                   Some
                     {
                       option_title =
                         Option.value (string_field option "title")
                           ~default:"";
                       option_description =
                         string_field option "description";
                       option_footer = string_field option "footer";
                       option_category = string_field option "category";
                       option_disabled =
                         (match List.assoc_opt "disabled" option with
                          | Some (Json.Bool b) -> b
                          | _ -> false);
                     }
               | _ -> None)
             items
       | _ -> []);
  }

let strings_of_json = function
  | Json.Array items ->
      List.filter_map (function Json.String s -> Some s | _ -> None) items
  | _ -> []

(* Plugin enable order (plugin/context.tsx registrations are an
   ordered record; slot claims compose in enable order, the
   first matching command host dispatches): sort [items] by
   their key's position in [order]; unknown keys keep their
   relative order after the known ones. *)
let in_enable_order order key items =
  let rank item =
    let rec go index = function
      | [] -> List.length order
      | id :: rest -> if id = key item then index else go (index + 1) rest
    in
    go 0 order
  in
  List.stable_sort (fun a b -> compare (rank a) (rank b)) items

(* Entry resolution: a directory plugin resolves its OCaml
   [tui] executable first; failing that, package.json
   exports["./tui"] / main, else index.{ts,js,mjs} / tui.{ts,js}
   are still resolved so a JS entry can be named in the
   migration error instead of silently skipped. A file entry is
   used as-is. *)
let resolve_entry path =
  if Sys.is_directory path then
    match Plugin_ocaml.resolve_tui_entry path with
    | Some _ as found -> found
    | None -> begin
    let manifest = Filename.concat path "package.json" in
    let from_manifest =
      try
        let ic = open_in manifest in
        let text = really_input_string ic (in_channel_length ic) in
        close_in ic;
        match Json.parse text with
        | Ok (Json.Object fields) -> (
            let exports_tui =
              match List.assoc_opt "exports" fields with
              | Some (Json.Object exports) -> (
                  match List.assoc_opt "./tui" exports with
                  | Some (Json.String entry) -> Some entry
                  | Some (Json.Object conditions) ->
                      List.find_map
                        (fun key -> string_field conditions key)
                        [ "import"; "default"; "bun"; "node" ]
                  | _ -> None)
              | _ -> None
            in
            match exports_tui with
            | Some _ as found -> found
            | None -> string_field fields "main")
        | _ -> None
      with _ -> None
    in
    match from_manifest with
    | Some entry -> Some (Filename.concat path entry)
    | None ->
        List.find_map
          (fun name ->
            let candidate = Filename.concat path name in
            if Sys.file_exists candidate then Some candidate else None)
          [ "index.ts"; "index.js"; "index.mjs"; "tui.ts"; "tui.js" ]
    end
  else if Sys.file_exists path then Some path
  else None


(* Buffered host line reader over the raw fd: input_line would
   pre-buffer bytes the dialog clear/set poll must see.
   Accumulate in a Buffer and scan only each fresh chunk for
   the newline: a large dialog line (13.5k git options,
   ~3MB) used to be re-concatenated and re-scanned whole on
   every 4K read -- O(n^2) copying that froze the TUI for
   seconds between the loading dialog clearing and the
   panel painting, with Esc queued behind it. *)
let host_read_line_status ?(timeout_s = 120.) ~read_mutex ic inbuf
    pending_lines =
  Mutex.lock read_mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock read_mutex)
    (fun () ->
      let deadline = Unix.gettimeofday () +. timeout_s in
  match !pending_lines with
  | line :: rest ->
      pending_lines := rest;
      `Line line
  | [] -> (
      match String.index_opt !inbuf '\n' with
      | Some at ->
          let line = String.sub !inbuf 0 at in
          inbuf :=
            String.sub !inbuf (at + 1)
              (String.length !inbuf - at - 1);
          `Line line
      | None ->
          let buf = Buffer.create 8192 in
          Buffer.add_string buf !inbuf;
          inbuf := "";
          let chunk = Bytes.create 65536 in
          let fd = Unix.descr_of_in_channel ic in
          let rec go () =
            let remaining = deadline -. Unix.gettimeofday () in
            if remaining <= 0. then begin
              inbuf := Buffer.contents buf;
              `Timeout
            end
            else
              match Platform.Process.select [ fd ] [] [] remaining with
              | [], _, _ ->
                  inbuf := Buffer.contents buf;
                  `Timeout
              | _ -> (
                  match Unix.read fd chunk 0 65536 with
                  | 0 ->
                      inbuf := Buffer.contents buf;
                      `Eof
                  | count -> (
                      match Bytes.index_opt chunk '\n' with
                      | Some at when at < count ->
                          Buffer.add_subbytes buf chunk 0 at;
                          inbuf :=
                            Bytes.sub_string chunk (at + 1)
                              (count - at - 1);
                          `Line (Buffer.contents buf)
                      | _ ->
                          Buffer.add_subbytes buf chunk 0 count;
                          go ())
                  | exception Unix.Unix_error _ ->
                      inbuf := Buffer.contents buf;
                      `Eof)
          in
          go ()))

let host_read_line ?timeout_s ~read_mutex ic inbuf pending_lines =
  match
    host_read_line_status ?timeout_s ~read_mutex ic inbuf pending_lines
  with
  | `Line line -> Some line
  | `Timeout | `Eof -> None

(* Service one reverse-RPC line {reverse_id, method, params}
   from the plugin, replying on the same pipe. True when the
   line was a reverse request (handled, never queued). *)
let service_reverse_line ~oc ~on_reverse ?write_mutex line =
  match Json.parse line with
  | Ok (Json.Object fields) -> (
      let reverse_key, reverse_id =
        match List.assoc_opt "reverse_id" fields with
        | Some _ as found -> ("reverse_id", found)
        | None -> ("reverseId", List.assoc_opt "reverseId" fields)
      in
      match (reverse_id, string_field fields "method") with
      | Some reverse_id, Some method_name ->
          let params =
            Option.value (List.assoc_opt "params" fields)
              ~default:(Json.Object [])
          in
          let outcome =
            match on_reverse with
            | Some handler -> (
                match
                  (try handler method_name params
                   with exn -> Error (Printexc.to_string exn))
                with
                | Ok result ->
                    Json.Object
                      [ (reverse_key, reverse_id); ("result", result) ]
                | Error text ->
                    Json.Object
                      [
                        (reverse_key, reverse_id);
                        ("error", Json.String text);
                      ])
            | None ->
                Json.Object
                  [
                    (reverse_key, reverse_id);
                    ( "error",
                      Json.String
                        ("Reverse RPC is not available: " ^ method_name) );
                  ]
          in
          (try
             match write_mutex with
             | Some mutex ->
                 Mutex.lock mutex;
                 Fun.protect
                   ~finally:(fun () -> Mutex.unlock mutex)
                   (fun () ->
                     output_string oc (Json.to_string outcome ^ "\n");
                     flush oc)
             | None ->
                 output_string oc (Json.to_string outcome ^ "\n");
                 flush oc
           with Sys_error _ -> ());
          true
      | _ -> false)
  | _ -> false

(* Non-blocking drain of host lines while a dialog is open:
   dialog_clear/dialog_set are consumed live, anything else
   queues for the request loop. Host EOF clears (PluginBoundary
   onCrash dialog.clear). *)
let host_poll_dialog ?(seq = 0) loaded =
  if not (Mutex.try_lock loaded.read_mutex) then `None
  else
    Fun.protect
      ~finally:(fun () -> Mutex.unlock loaded.read_mutex)
      (fun () ->
        (* a clear/set consumed by a search/action
           round-trip reader is queued in pending_lines;
           honor it before draining the fd *)
        let rec take_pending kept = function
          | [] -> (None, kept)
          | line :: rest -> (
              match Json.parse line with
              | Ok (Json.Object fields)
                when string_field fields "type"
                     = Some "dialog_clear" -> (
                  match List.assoc_opt "seq" fields with
                  | Some (Json.Number n)
                    when seq <> 0
                         && int_of_string_opt n <> Some seq ->
                      (* stale clear: drop it, keep scanning *)
                      take_pending kept rest
                  | _ ->
                      loaded.pending_lines :=
                        List.rev kept @ rest;
                      (Some `Clear, kept))
              | Ok (Json.Object fields)
                when string_field fields "type"
                     = Some "dialog_set" ->
                  let size =
                    Option.value (string_field fields "size")
                      ~default:"medium"
                  in
                  let centered =
                    match List.assoc_opt "centered" fields with
                    | Some (Json.Bool b) -> b
                    | _ -> false
                  in
                  loaded.dialog_size <- size;
                  loaded.dialog_centered <- centered;
                  loaded.pending_lines := List.rev kept @ rest;
                  (Some (`Set (size, centered)), kept)
              | _ -> take_pending (line :: kept) rest)
        in
        match take_pending [] !(loaded.pending_lines) with
        | Some outcome, _ -> outcome
        | None, kept ->
            (* persist the stale-clear drops even when no
               clear/set matched: leaving them queued made
               every clear_poll re-parse the whole pending
               list past the same stale clear forever *)
            loaded.pending_lines := List.rev kept;
  let fd = Unix.descr_of_in_channel loaded.ic in
  (* buffered complete lines first: an action round-trip can
     read result+clear in one chunk, leaving the clear in
     inbuf with the fd empty -- select alone would never
     see it and the dialog would never close *)
  let rec lines () =
    match String.index_opt !(loaded.inbuf) '\n' with
    | None -> drain ()
    | Some at ->
        let line = String.sub !(loaded.inbuf) 0 at in
        loaded.inbuf :=
          String.sub !(loaded.inbuf) (at + 1)
            (String.length !(loaded.inbuf) - at - 1);
        (match Json.parse line with
         | Ok (Json.Object fields)
           when string_field fields "type" = Some "dialog_clear" -> (
             match List.assoc_opt "seq" fields with
             | Some (Json.Number n)
               when seq <> 0 && int_of_string_opt n <> Some seq ->
                 lines ()
             | _ -> `Clear)
         | Ok (Json.Object fields)
           when string_field fields "type" = Some "dialog_set" ->
             let size =
               Option.value (string_field fields "size") ~default:"medium"
             in
             let centered =
               match List.assoc_opt "centered" fields with
               | Some (Json.Bool b) -> b
               | _ -> false
             in
             loaded.dialog_size <- size;
             loaded.dialog_centered <- centered;
             `Set (size, centered)
         | _ ->
             if
               service_reverse_line ~oc:loaded.oc
                 ~on_reverse:loaded.on_reverse
                 ~write_mutex:loaded.write_mutex line
             then lines ()
             else begin
               loaded.pending_lines := !(loaded.pending_lines) @ [ line ];
               lines ()
             end)
  and drain () =
    if String.contains !(loaded.inbuf) '\n' then lines ()
    else
      match Platform.Process.select [ fd ] [] [] 0. with
      | [], _, _ -> `None
      | _ ->
          let chunk = Bytes.create 4096 in
          (match Unix.read fd chunk 0 4096 with
           | 0 ->
               loaded.alive <- false;
               `Clear
           | count ->
               loaded.inbuf :=
                 !(loaded.inbuf) ^ Bytes.sub_string chunk 0 count;
               lines ()
           | exception Unix.Unix_error _ -> `None)
  in
  try drain () with Unix.Unix_error _ -> `None)

let load ?(version = "2.6.6") ?on_reverse entry =
  match resolve_entry entry with
  | None -> Error ("TUI plugin entry not found: " ^ entry)
  | Some resolved -> (
      (* OCaml TUI plugin: the executable itself speaks the
         ready/dispatch/slot_render/cleanup NDJSON protocol.
         JS/TS (and any other non-executable) entries fail with
         an explicit migration error: never a silent skip and
         never a Bun/Node spawn, with no legacy opt-in. *)
      let program_args =
        if not (Sys.file_exists resolved) then
          Error ("TUI plugin entry not found: " ^ resolved)
        else
          match Plugin_ocaml.classify resolved with
          | Plugin_ocaml.Ocaml_executable ->
              Ok (resolved, [| resolved; version |])
          | Plugin_ocaml.Ocaml_source ->
              Error (Plugin_ocaml.source_error resolved)
          | Plugin_ocaml.Js_entry | Plugin_ocaml.Other ->
              Error (Plugin_ocaml.tui_migration_error resolved)
      in
      match program_args with
      | Error _ as error -> error
      | Ok (runtime, argv) ->
      (* Not open_process_args_full: its parent ends are not
         close-on-exec, so the long-lived host (and any concurrent
         spawn) inherits the stdin write end and host stdin never
         reaches EOF. Cloexec pipes dup onto stdio in the child. *)
      let stdin_read, stdin_write = Unix.pipe ~cloexec:true () in
      let stdout_read, stdout_write = Unix.pipe ~cloexec:true () in
      let stderr_read, stderr_write = Unix.pipe ~cloexec:true () in
      let pid =
        Platform.Process.create_process_env runtime argv
          (* hand plugins the host binary path: a plugin that
             spawns serve (cxu-web on) must not guess from PATH
             or a fixed install name -- install.sh puts the
             binary at ~/.local/bin/opencode, which may not be
             on PATH at all (user 2026-12-30: /cxu-web on
             silently rolled back to off) *)
          (Array.append (Unix.environment ())
             [| "OCOC_BIN=" ^ Sys.executable_name |])
          stdin_read stdout_write stderr_write
      in
      List.iter Unix.close [ stdin_read; stdout_write; stderr_write ];
      let ic = Unix.in_channel_of_descr stdout_read in
      let oc = Unix.out_channel_of_descr stdin_write in
      let _ec = Unix.in_channel_of_descr stderr_read in
      (* drain stderr so a chatty/crashing host cannot block on a
         full pipe while we wait for its stdout protocol lines *)
      ignore
        (Thread.create
           (fun () ->
             try
               while true do
                 ignore (input_line _ec)
               done
             with End_of_file | Sys_error _ -> ())
           ());
      (* setup may ui.dialog.show before the TUI exists: queue
         the fire-and-forget show for the TUI to present after
         startup (the original shows it during activation).
         Awaited alert/confirm/prompt/select during setup would
         block host activation before ready, so answer undefined
         at once instead of deadlocking; dialog.set records
         presentation *)
      let pending_dialogs = ref [] in
      let panel_state = ref None in
      let panel_events = ref [] in
      let inbuf = ref "" in
      let pending_lines = ref [] in
      let read_mutex = Mutex.create () in
      let dialog_size = ref "medium" in
      let dialog_centered = ref false in
      let rec read_ready () =
        match host_read_line ~read_mutex ic inbuf pending_lines with
        | Some line -> (
            match Json.parse line with
            | Ok (Json.Object fields)
              when string_field fields "type" = Some "dialog" ->
                let seq =
                  match List.assoc_opt "seq" fields with
                  | Some (Json.Number n) ->
                      int_of_string_opt n |> Option.value ~default:0
                  | _ -> 0
                in
                let request =
                  dialog_request_of_fields ~size:!dialog_size
                    ~centered:!dialog_centered fields
                in
                if request.kind = "show" then
                  pending_dialogs :=
                    !pending_dialogs @ [ (seq, request) ]
                else begin
                  output_string oc
                    (Json.to_string
                       (Json.Object
                          [
                            ("type", Json.String "dialog_result");
                            ("seq", Json.Number (string_of_int seq));
                            ("value", Json.Null);
                          ])
                    ^ "\n");
                  flush oc
                end;
                read_ready ()
            | Ok (Json.Object fields)
              when string_field fields "type" = Some "panel_open" ->
                (* ui.panel.open during setup: record it like the
                   mid-run path instead of dropping it *)
                panel_state :=
                  Some
                    ( Option.value (string_field fields "name")
                        ~default:"",
                      Option.value
                        (string_field fields "presentation")
                        ~default:"panel" );
                read_ready ()
            | Ok (Json.Object fields)
              when string_field fields "type" = Some "panel_close" ->
                panel_state := None;
                panel_events := !panel_events @ [ Panel_close ];
                read_ready ()
            | Ok (Json.Object fields)
              when string_field fields "type" = Some "panel_focus" ->
                panel_events := !panel_events @ [ Panel_focus ];
                read_ready ()
            | Ok (Json.Object fields)
              when string_field fields "type" = Some "panel_toggle" ->
                let presentation =
                  Option.value (string_field fields "presentation")
                    ~default:"panel"
                in
                (match !panel_state with
                 | Some (name, _) ->
                     panel_state := Some (name, presentation)
                 | None -> ());
                panel_events :=
                  !panel_events @ [ Panel_toggle presentation ];
                read_ready ()
            | Ok (Json.Object fields)
              when string_field fields "type" = Some "dialog_set" ->
                dialog_size :=
                  Option.value (string_field fields "size")
                    ~default:"medium";
                dialog_centered :=
                  (match List.assoc_opt "centered" fields with
                   | Some (Json.Bool b) -> b
                   | _ -> false);
                read_ready ()
            | Ok (Json.Object fields)
              when string_field fields "type" = Some "dialog_clear" ->
                (* clear during setup closes the queued show *)
                (match List.rev !pending_dialogs with
                 | (seq, _) :: rest ->
                     pending_dialogs := List.rev rest;
                     output_string oc
                       (Json.to_string
                          (Json.Object
                             [
                               ("type", Json.String "dialog_result");
                               ("seq", Json.Number (string_of_int seq));
                               ("value", Json.Null);
                             ])
                       ^ "\n");
                     flush oc
                 | [] -> ());
                read_ready ()
            | _ ->
                if service_reverse_line ~oc ~on_reverse line then
                  read_ready ()
                else Some line)
        | None -> None
      in
      (match read_ready () with
       | None ->
           Error ("TUI plugin exited loading " ^ entry)
       | Some line -> (
           match Json.parse line with
           | Ok (Json.Object fields) -> (
               match string_field fields "type" with
               | Some "ready" ->
                   Ok
                     {
                       plugin_id =
                         Option.value (string_field fields "id")
                           ~default:entry;
                       entry;
                       commands =
                         commands_of_json
                           (Option.value
                              (List.assoc_opt "commands" fields)
                              ~default:Json.Null);
                       bindings =
                         bindings_of_json
                           (Option.value
                              (List.assoc_opt "bindings" fields)
                              ~default:Json.Null);
                       modes =
                         strings_of_json
                           (Option.value
                              (List.assoc_opt "modes" fields)
                              ~default:Json.Null);
                       pending_dialogs = !pending_dialogs;
                       dialog_size = !dialog_size;
                       dialog_centered = !dialog_centered;
                       panel_state = !panel_state;
                       panel_events = !panel_events;
                       pending_toasts = [];
                       pending_theme = None;
                       pending_layout = None;
                       pending_mode = None;
                       pending_permission = None;
                       pending_model = None;
                       pending_compaction_model = None;
                       pending_call_limit = None;
                       pending_rotate_upstream = None;
                       pending_priten_auto = None;
                       pending_open_session = None;
                       toasts =
                         toasts_of_json
                           (Option.value
                              (List.assoc_opt "toasts" fields)
                              ~default:Json.Null);
                       slots =
                         strings_of_json
                           (Option.value
                              (List.assoc_opt "slots" fields)
                              ~default:Json.Null);
                       slot_texts =
                         slot_texts_of_json
                           (Option.value
                              (List.assoc_opt "slotTexts" fields)
                              ~default:Json.Null);
                       pages =
                         strings_of_json
                           (Option.value
                              (List.assoc_opt "pages" fields)
                              ~default:Json.Null);
                       oc;
                       ic;
                       inbuf;
                       pending_lines;
                       pid;
                       alive = true;
                       on_reverse;
                       request_mutex = Mutex.create ();
                       next_request_id = 1;
                       write_mutex = Mutex.create ();
                       read_mutex;
                     }
               | _ ->
                   Error
                     (Option.value (string_field fields "message")
                        ~default:("TUI plugin failed to load: " ^ entry)))
           | _ -> Error ("TUI plugin protocol error: " ^ entry))))

(* One plugin round-trip; ui.dialog requests arriving mid-run are
   answered through [on_dialog] (None answers undefined) and the
   run continues until its result line. *)
let send_dialog_result loaded seq answer =
  write_line loaded
    (Json.to_string
       (Json.Object
          [
            ("type", Json.String "dialog_result");
            ("seq", Json.Number (string_of_int seq));
            ("value", answer);
          ])
    ^ "\n")

(* Present one dialog and answer it. If the presenter
   raises (draw/step bug, terminal teardown), still answer
   Null before re-raising: the plugin is parked in
   dialog_await for this seq, and an unanswered dialog
   wedges every later dispatch/slot poll behind it until
   the 120s deadline. The command then finishes and its
   late dispatch_result is dropped as stale by reqId. *)
let present_dialog loaded on_dialog seq request =
  let answer =
    match on_dialog with
    | None -> Json.Null
    | Some handler -> (
        try handler request
        with exn ->
          (try send_dialog_result loaded seq Json.Null with _ -> ());
          raise exn)
  in
  send_dialog_result loaded seq answer

(* Answer a setup-time dialog queued in [pending_dialogs]. *)
let answer_pending_dialog loaded seq answer =
  loaded.pending_dialogs <-
    List.filter (fun (pending, _) -> pending <> seq) loaded.pending_dialogs;
  if loaded.alive then
    try send_dialog_result loaded seq answer with Sys_error _ -> ()

(* [timeout_s] bounds one read wait (the slot poll passes a
   short bound: it runs serially over every loaded plugin on
   the UI thread, so one hung plugin must not freeze the TUI
   for the 120s panel deadline, times the plugin count).
   A timeout keeps the plugin alive; its late reply is a
   stale [*_result] line the next request skips via [expect]
   instead of mistaking it for its own result. *)
let request_unlocked ?on_dialog ?on_toast ?timeout_s ?expect loaded payload =
  if not loaded.alive then Error "TUI plugin is not running"
  else
    try
      let request_id = loaded.next_request_id in
      loaded.next_request_id <- request_id + 1;
      let payload =
        match payload with
        | Json.Object fields ->
            Json.Object
              (("reqId", Json.Number (string_of_int request_id)) :: fields)
        | other -> other
      in
      write_line loaded (Json.to_string payload ^ "\n");
      let seq_of fields =
        match List.assoc_opt "seq" fields with
        | Some (Json.Number n) ->
            int_of_string_opt n |> Option.value ~default:0
        | _ -> 0
      in
      let rec read () =
        match
          host_read_line_status ?timeout_s
            ~read_mutex:loaded.read_mutex loaded.ic loaded.inbuf
            loaded.pending_lines
        with
        | `Timeout -> Error "TUI plugin request timed out"
        | `Eof ->
            loaded.alive <- false;
            Error "TUI plugin exited"
        | `Line line
          when service_reverse_line ~oc:loaded.oc
                 ~on_reverse:loaded.on_reverse
                 ~write_mutex:loaded.write_mutex line ->
            read ()
        | `Line line -> (
            match Json.parse line with
            | Ok (Json.Object fields) -> (
                match string_field fields "type" with
                | Some result_type
                  when String.ends_with ~suffix:"_result" result_type
                       && ((match expect with
                            | Some wanted -> result_type <> wanted
                            | None -> false)
                          ||
                          match List.assoc_opt "reqId" fields with
                          | Some (Json.Number n) ->
                              int_of_string_opt n <> Some request_id
                          | Some _ -> true
                          | None -> false) ->
                    (* stale reply to an earlier timed-out
                       request (slot poll): drop, keep waiting
                       for this request's own result *)
                    read ()
                | Some "heartbeat" ->
                    (* plugin command still running (long
                       fetch/git): each heartbeat resets the
                       120s read deadline, so the panel is
                       not killed mid-operation *)
                    read ()
                | Some "toast" ->
                    let toasts =
                      toasts_of_json (Json.Array [ Json.Object fields ])
                    in
                    (match on_toast with
                     | Some show ->
                         (* present now, while the panel loop
                            is still open; do not also queue
                            it for after dispatch *)
                         List.iter show toasts
                     | None ->
                         loaded.pending_toasts <-
                           loaded.pending_toasts @ toasts);
                    read ()
                | Some "panel_open" ->
                    loaded.panel_state <-
                      Some
                        ( Option.value (string_field fields "name")
                            ~default:"",
                          Option.value
                            (string_field fields "presentation")
                            ~default:"panel" );
                    read ()
                | Some "panel_close" ->
                    loaded.panel_state <- None;
                    loaded.panel_events <-
                      loaded.panel_events @ [ Panel_close ];
                    read ()
                | Some "panel_focus" ->
                    loaded.panel_events <-
                      loaded.panel_events @ [ Panel_focus ];
                    read ()
                | Some "panel_toggle" ->
                    let presentation =
                      Option.value (string_field fields "presentation")
                        ~default:"panel"
                    in
                    (match loaded.panel_state with
                     | Some (name, _) ->
                         loaded.panel_state <- Some (name, presentation)
                     | None -> ());
                    loaded.panel_events <-
                      loaded.panel_events @ [ Panel_toggle presentation ];
                    read ()
                | Some "dialog_set" ->
                    loaded.dialog_size <-
                      Option.value (string_field fields "size")
                        ~default:"medium";
                    loaded.dialog_centered <-
                      (match List.assoc_opt "centered" fields with
                       | Some (Json.Bool b) -> b
                       | _ -> false);
                    read ()
                | Some "dialog_clear" ->
                    (* clear with no dialog presenting closes a
                       queued dialog.show (dialog.tsx clear); a
                       seq-scoped clear (async loading settled
                       after Esc) only closes its own pending
                       dialog, never an unrelated queued show *)
                    (match List.assoc_opt "seq" fields with
                     | Some (Json.Number n) -> (
                         match int_of_string_opt n with
                         | Some target
                           when List.mem_assoc target
                                  loaded.pending_dialogs ->
                             loaded.pending_dialogs <-
                               List.remove_assoc target
                                 loaded.pending_dialogs;
                             send_dialog_result loaded target
                               Json.Null
                         | _ -> ())
                     | _ -> (
                         match List.rev loaded.pending_dialogs with
                         | (seq, _) :: rest ->
                             loaded.pending_dialogs <-
                               List.rev rest;
                             send_dialog_result loaded seq Json.Null
                         | [] -> ()));
                    read ()
                | Some "dialog"
                  when string_field fields "kind" = Some "show" ->
                    (* ui.dialog.show is fire-and-forget
                       (plugin/api.tsx): queue it for the TUI to
                       present after this round-trip instead of
                       blocking the command on dismissal *)
                    let seq = seq_of fields in
                    let request =
                      dialog_request_of_fields ~size:loaded.dialog_size
                        ~centered:loaded.dialog_centered ~seq fields
                    in
                    loaded.pending_dialogs <-
                      loaded.pending_dialogs @ [ (seq, request) ];
                    read ()
                | Some "dialog" ->
                    let seq = seq_of fields in
                    let request =
                      dialog_request_of_fields ~size:loaded.dialog_size
                        ~centered:loaded.dialog_centered ~seq fields
                    in
                    (* DialogSelect search/action round-trips run
                       while the dialog is open: the host answers
                       on the same pipe before dialog_result *)
                    let round_trip payload result_type =
                      write_line loaded
                        (Json.to_string payload ^ "\n");
                      (* Lines that are not this round-trip's
                         result (dialog_clear/set for the outer
                         dialog, toasts, panel events, a queued
                         ui.dialog.show) are deferred locally
                         and only queued into pending_lines
                         once the round-trip ends: queueing
                         them straight into pending_lines made
                         the next await() read the same line
                         back out of pending (host_read_line
                         drains pending first) and re-queue it
                         forever -- a busy loop that never
                         reached the fd or the search result. *)
                      let deferred = ref [] in
                      let finish outcome =
                        (* deferred lines were read before
                           everything still in pending_lines
                           (host_read_line drains pending in
                           order, and clear_poll appends later
                           arrivals behind them): they go back
                           in front, or a dialog_set/toast/
                           panel event pair straddling the
                           result replays in reverse order *)
                        loaded.pending_lines :=
                          List.rev !deferred @ !(loaded.pending_lines);
                        outcome
                      in
                      let rec await () =
                        match
                          host_read_line
                            ~read_mutex:loaded.read_mutex loaded.ic
                            loaded.inbuf loaded.pending_lines
                        with
                        | None -> finish None
                        | Some line
                          when service_reverse_line ~oc:loaded.oc
                                 ~on_reverse:loaded.on_reverse
                                 ~write_mutex:loaded.write_mutex line ->
                            await ()
                        | Some line -> (
                            match Json.parse line with
                            | Ok (Json.Object reply)
                              when string_field reply "type"
                                   = Some result_type ->
                                finish (Some reply)
                            | Ok (Json.Object reply)
                              when string_field reply "type"
                                   = Some "dialog"
                                   && string_field reply "kind"
                                      <> Some "show" ->
                                (* an action opened another dialog *)
                                let nested_seq = seq_of reply in
                                let nested =
                                  dialog_request_of_fields
                                    ~size:loaded.dialog_size
                                    ~centered:loaded.dialog_centered
                                    ~seq:nested_seq reply
                                in
                                nested.clear_poll <-
                                  (fun () ->
                                    host_poll_dialog ~seq:nested_seq
                                      loaded);
                                present_dialog loaded on_dialog
                                  nested_seq nested;
                                await ()
                            | Ok (Json.Object reply)
                              when List.mem (string_field reply "type")
                                     [
                                       Some "dialog_clear";
                                       Some "dialog_set";
                                       Some "toast";
                                       Some "panel_open";
                                       Some "panel_close";
                                       Some "panel_focus";
                                       Some "panel_toggle";
                                       Some "dialog";
                                     ] ->
                                (* honor after the round-trip:
                                   clear_poll / the request loop
                                   drain pending *)
                                deferred := line :: !deferred;
                                await ()
                            | _ -> await ())
                      in
                      (* a nested presenter / reverse-RPC raise
                         must not drop the deferred lines with
                         it: the outer dialog_clear, toasts and
                         panel events queued behind this
                         round-trip still have to replay *)
                      (try await ()
                       with exn ->
                         ignore (finish ());
                         raise exn)
                    in
                    if
                      match List.assoc_opt "hasSearch" fields with
                      | Some (Json.Bool b) -> b
                      | _ -> false
                    then
                      request.search_fn <-
                        Some
                          (fun query ->
                            match
                              round_trip
                                (Json.Object
                                   [
                                     ("type", Json.String "dialog_search");
                                     ( "seq",
                                       Json.Number (string_of_int seq) );
                                     ("query", Json.String query);
                                   ])
                                "dialog_search_result"
                            with
                            | Some reply -> (
                                match List.assoc_opt "indices" reply with
                                | Some (Json.Array indices) ->
                                    Some
                                      (List.filter_map
                                         (function
                                           | Json.Number n ->
                                               int_of_string_opt n
                                           | _ -> None)
                                         indices)
                                | _ -> None)
                            | None -> None);
                    if request.actions <> [] then
                      request.action_fn <-
                        Some
                          (fun index selected ->
                            ignore
                              (round_trip
                                 (Json.Object
                                    ([
                                       ( "type",
                                         Json.String "dialog_action" );
                                       ( "seq",
                                         Json.Number (string_of_int seq) );
                                       ( "index",
                                         Json.Number
                                           (string_of_int index) );
                                     ]
                                    @
                                    match selected with
                                    | Some selected ->
                                        [
                                          ( "selected",
                                            Json.Number
                                              (string_of_int selected) );
                                        ]
                                    | None -> []))
                                 "dialog_action_result"));
                    request.clear_poll <-
                      (fun () -> host_poll_dialog ~seq loaded);
                    present_dialog loaded on_dialog seq request;
                    read ()
                | _ -> Ok fields)
            | _ -> Error "TUI plugin protocol error")
      in
      read ()
    with Sys_error message -> Error message

(* One in-flight request per plugin host: a panel dispatch
   running on its own thread (mid-turn /swarm) must not
   interleave pipe lines with the slot poll. Slot renders
   try-lock and serve cached texts while a panel is open. *)
let request ?on_dialog ?on_toast ?timeout_s ?expect loaded payload =
  Mutex.lock loaded.request_mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock loaded.request_mutex)
    (fun () ->
      request_unlocked ?on_dialog ?on_toast ?timeout_s ?expect loaded
        payload)

(* A dispatch (panel) is in flight on another thread: callers
   that would write the pipe outside [request] (pending-dialog
   answers) must wait for a later tick instead of interleaving
   lines with the dispatch thread's dialog round-trips. *)
let request_in_flight loaded =
  if Mutex.try_lock loaded.request_mutex then begin
    Mutex.unlock loaded.request_mutex;
    false
  end
  else true

(* Re-render slot claims with the real panel-host input
   (name/sessionID/width/presentation/focused): the plugin
   re-renders its slots for the new input and replies with
   fresh texts plus focus/close/toggle events raised during
   render. *)
let render_slots loaded (input : slot_input) =
  if not (Mutex.try_lock loaded.request_mutex) then
    (loaded.slot_texts, [])
  else
  Fun.protect
    ~finally:(fun () -> Mutex.unlock loaded.request_mutex)
    (fun () ->
  let payload =
    Json.Object
      [
        ("type", Json.String "slot_render");
        ( "input",
          Json.Object
            [
              ("sessionID", Json.String input.session_id);
              ("name", Json.String input.name);
              ("width", Json.Number (string_of_int input.width));
              ("presentation", Json.String input.presentation);
              ("focused", Json.Bool input.focused);
            ] );
      ]
  in
  match
    request_unlocked ~timeout_s:0.05 ~expect:"slot_render_result" loaded payload
  with
  | Error _ -> (loaded.slot_texts, [])
  | Ok fields ->
      (match List.assoc_opt "slotTexts" fields with
       | Some texts -> loaded.slot_texts <- slot_texts_of_json texts
       | None -> ());
      (match List.assoc_opt "commands" fields with
       | Some commands -> loaded.commands <- commands_of_json commands
       | None -> ());
      let events = loaded.panel_events in
      loaded.panel_events <- [];
      (loaded.slot_texts, events))

(* keymap.dispatch: run a registered command in the plugin,
   returning toasts it showed and any error. *)
let dispatch ?on_dialog ?on_toast loaded ~id ?input ?session_id () =
  (* Clear the previous dispatch's requests up front: if this
     dispatch raises (dialog presenter) or errors, a stale
     pending_open_session/theme/model must not be read as this
     command's result by a later caller. *)
  loaded.pending_theme <- None;
  loaded.pending_layout <- None;
  loaded.pending_mode <- None;
  loaded.pending_permission <- None;
  loaded.pending_model <- None;
  loaded.pending_compaction_model <- None;
  loaded.pending_call_limit <- None;
  loaded.pending_rotate_upstream <- None;
  loaded.pending_priten_auto <- None;
  loaded.pending_open_session <- None;
  let payload =
    Json.Object
      ([ ("type", Json.String "dispatch"); ("id", Json.String id) ]
      @ (match input with
         | Some input -> [ ("input", Json.String input) ]
         | None -> [])
      @
      (* generic hook: the coordinator session the command was
         invoked from, so session-scoped plugins (swarm pool)
         can bind/filter by it; absent on older hosts *)
      match session_id with
      | Some id when id <> "" -> [ ("sessionID", Json.String id) ]
      | _ -> [])
  in
  match
    request ?on_dialog ?on_toast ~expect:"dispatch_result" loaded payload
  with
  | Error _ as error -> error
  | Ok fields ->
      (match List.assoc_opt "slotTexts" fields with
       | Some texts -> loaded.slot_texts <- slot_texts_of_json texts
       | None -> ());
      (match List.assoc_opt "commands" fields with
       | Some commands -> loaded.commands <- commands_of_json commands
       | None -> ());
      (match List.assoc_opt "bindings" fields with
       | Some bindings -> loaded.bindings <- bindings_of_json bindings
       | None -> ());
      (match List.assoc_opt "modes" fields with
       | Some modes -> loaded.modes <- strings_of_json modes
       | None -> ());
      loaded.pending_theme <- List.assoc_opt "theme" fields;
      loaded.pending_layout <- List.assoc_opt "layout" fields;
      loaded.pending_mode <-
        (match List.assoc_opt "mode" fields with
         | Some (Json.String mode) -> Some mode
         | _ -> None);
      loaded.pending_permission <-
        (match List.assoc_opt "permission" fields with
         | Some (Json.String permission) -> Some permission
         | _ -> None);
      loaded.pending_model <-
        (match List.assoc_opt "model" fields with
         | Some (Json.String model) -> Some model
         | _ -> None);
      loaded.pending_compaction_model <-
        (match List.assoc_opt "compactionModel" fields with
         | Some (Json.String model) -> Some model
         | _ -> None);
      loaded.pending_call_limit <-
        (match List.assoc_opt "callLimit" fields with
         | Some (Json.String limit) -> Some limit
         | _ -> None);
      loaded.pending_rotate_upstream <-
        (match List.assoc_opt "rotateUpstream" fields with
         | Some (Json.String rotate) -> Some rotate
         | _ -> None);
      loaded.pending_priten_auto <-
        (match List.assoc_opt "pritenAuto" fields with
         | Some (Json.String request) -> Some request
         | _ -> None);
      loaded.pending_open_session <-
        (match List.assoc_opt "openSession" fields with
         | Some (Json.String id) when id <> "" -> Some id
         | _ -> None);
      let collected = loaded.pending_toasts in
      loaded.pending_toasts <- [];
      let toasts =
        collected
        @ toasts_of_json
            (Option.value (List.assoc_opt "toasts" fields)
               ~default:Json.Null)
      in
      (match string_field fields "error" with
       | Some message -> Error message
       | None -> Ok toasts)

(* deactivate: run the setup cleanup in the plugin, then reap it. *)
let deactivate loaded =
  if loaded.alive then begin
    ignore
      (request ~timeout_s:5. ~expect:"cleanup_result" loaded
         (Json.Object [ ("type", Json.String "cleanup") ]));
    loaded.alive <- false;
    (* A plugin that ignores cleanup (hung command, broken
       loop) must not wedge toggle-off in waitpid forever:
       grace, SIGTERM, grace, SIGKILL, then reap. *)
    let reap_grace seconds =
      let deadline = Unix.gettimeofday () +. seconds in
      let rec poll () =
        match Unix.waitpid [ Unix.WNOHANG ] loaded.pid with
        | 0, _ ->
            if Unix.gettimeofday () >= deadline then false
            else begin
              Thread.delay 0.05;
              poll ()
            end
        | _, _ -> true
        | exception Unix.Unix_error _ -> true
      in
      poll ()
    in
    if not (reap_grace 1.0) then begin
      (try Unix.kill loaded.pid Sys.sigterm with _ -> ());
      if not (reap_grace 1.0) then begin
        (try Unix.kill loaded.pid Sys.sigkill with _ -> ());
        ignore (reap_grace 2.0)
      end
    end
  end
