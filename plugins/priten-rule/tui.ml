(* priten-rule tui part: auto-follow-up （自动追问， user
   2026-12-29). /priten-rule (alias /priten-auto) opens the
   panel: status, hand-typed custom provider/model with a
   test button (probe-gated enable, like /cxu-save),
   choose-from config models, interval (default 5 rounds),
   consecutive-auto cap (default 3), turn off, about/cost.
   Default off, per session, never persisted: the choice
   lives in this plugin process (mirror below, for the
   blue P indicator) and in the host's in-memory registry
   (dispatch_result pritenAuto), keyed by session id.
   Restart or a new session starts off. Counting,
   generation and sending are host-side; the generation
   model is the cheap custom model, the answer is a
   normal main-model turn -- the panel says so. *)
open Plugin_sdk

let opt ?description ?category ?(disabled = false) title =
  dialog_option ?description ?category ~disabled title

(* Model picker candidates, same component as /cxu-save:
   opencode.json models (cxu relay syncs there), then the
   host catalog's available enabled models (model.list,
   /model caliber), grouped by provider category. *)
let model_candidates () =
  let config =
    Priten_common.config_candidates ()
    |> List.map (fun (model, source) ->
           let provider =
             match String.index_opt model '/' with
             | Some at -> String.sub model 0 at
             | None -> model
           in
           (model, source, provider))
  in
  let catalog =
    match model_list () with
    | Ok json -> (
        match Json.find "models" json with
        | Some (Json.Array models) ->
            List.filter_map
              (fun entry ->
                match
                  ( Json.find "providerID" entry,
                    Json.find "modelID" entry )
                with
                | Some (Json.String provider), Some (Json.String model)
                  ->
                    let provider_name =
                      match Json.find "providerName" entry with
                      | Some (Json.String name) when name <> "" -> name
                      | _ -> provider
                    in
                    let name =
                      match Json.find "name" entry with
                      | Some (Json.String name) when name <> "" ->
                          name ^ " · catalog"
                      | _ -> "catalog"
                    in
                    Some (provider ^ "/" ^ model, name, provider_name)
                | _ -> None)
              models
        | _ -> [])
    | Error _ -> []
  in
  let seen = Hashtbl.create 256 in
  List.filter
    (fun (model, _, _) ->
      if Hashtbl.mem seen model then false
      else begin
        Hashtbl.replace seen model ();
        true
      end)
    (config @ catalog)

type mirror = {
  mutable enabled : bool;
  mutable model : string option;
  mutable interval : int;
  mutable count : int;
  mutable max_consecutive : int;
  mutable consecutive : int;
  mutable note : string;
  mutable sync_at : float;
}

let mirrors : (string, mirror) Hashtbl.t = Hashtbl.create 8

let mirror_of session_id =
  match Hashtbl.find_opt mirrors session_id with
  | Some mirror -> mirror
  | None ->
      let mirror =
        {
          enabled = false;
          model = None;
          interval = Priten_common.default_interval;
          count = 0;
          max_consecutive = Priten_common.default_max_consecutive;
          consecutive = 0;
          note = "";
          sync_at = 0.0;
        }
      in
      Hashtbl.replace mirrors session_id mirror;
      mirror

let current_mirror () = mirror_of (current_session_id ())

(* Refresh the mirror from host truth (throttled: the slot
   poll renders the indicator several times a second). *)
let sync ?(force = false) () =
  let session_id = current_session_id () in
  if session_id <> "" then begin
    let mirror = mirror_of session_id in
    let now = Unix.gettimeofday () in
    if force || now -. mirror.sync_at >= 0.5 then begin
      mirror.sync_at <- now;
      match priten_status ~session_id () with
      | Ok json ->
          let bool_field name =
            match Json.find name json with
            | Some (Json.Bool value) -> Some value
            | _ -> None
          in
          let int_field name =
            match Json.find name json with
            | Some (Json.Number raw) -> int_of_string_opt raw
            | _ -> None
          in
          Option.iter (fun v -> mirror.enabled <- v)
            (bool_field "enabled");
          mirror.model <-
            (match Json.find "model" json with
             | Some (Json.String model) -> Some model
             | _ -> None);
          Option.iter (fun v -> mirror.interval <- v)
            (int_field "interval");
          Option.iter (fun v -> mirror.count <- v) (int_field "count");
          Option.iter (fun v -> mirror.max_consecutive <- v)
            (int_field "maxConsecutive");
          Option.iter (fun v -> mirror.consecutive <- v)
            (int_field "consecutive");
          (match Json.find "note" json with
           | Some (Json.String note) -> mirror.note <- note
           | _ -> ())
      | Error _ -> ()
    end
  end

(* dispatch_result pritenAuto request, consumed by the host
   into the dispatching session's in-memory registry. *)
let pending_request : string option ref = ref None

let request_json fields = Json.to_string (Json.Object fields)

let status_text () =
  sync ~force:true ();
  let mirror = current_mirror () in
  let note =
    if mirror.note = "" then "" else " · " ^ mirror.note
  in
  if mirror.enabled then
    Printf.sprintf
      "priten auto: on · %s · %d/%d rounds · consecutive %d/%d%s \
       (this session, not persisted; /priten-rule off to disable)"
      (Option.value mirror.model ~default:"?")
      mirror.count mirror.interval mirror.consecutive
      mirror.max_consecutive note
  else
    Printf.sprintf
      "priten auto: off · interval %d · max consecutive %d \
       (default off; /priten-rule to enable for this session)"
      mirror.interval mirror.max_consecutive
    ^ note

(* Blue P while on, with count/interval progress. Meaning
   registered with /icon-mean below. *)
let indicator () =
  sync ();
  let mirror = current_mirror () in
  if mirror.enabled && current_session_id () <> "" then
    Printf.sprintf "\027[34;1mP\027[0m %d/%d" mirror.count
      mirror.interval
  else ""

(* ---------- probe (reused /cxu-save logic) ---------- *)

type probe_result = Probe_ok of int | Probe_failed of string

let probe model_text =
  match Priten_common.parse_model model_text with
  | None ->
      Probe_failed
        ("expected provider/model (got '" ^ model_text ^ "')")
  | Some (provider, model) -> (
      let provider_known =
        List.exists
          (fun (candidate, _) ->
            match Priten_common.parse_model candidate with
            | Some (candidate_provider, _) ->
                candidate_provider = provider
            | None -> false)
          (Priten_common.config_candidates ())
        ||
        match provider_exists ~provider_id:provider () with
        | Ok json -> (
            match Json.find "exists" json with
            | Some (Json.Bool true) -> true
            | _ -> false)
        | Error _ -> false
      in
      if not provider_known then
        Probe_failed
          (Printf.sprintf
             "provider '%s' not found in opencode.json or the \
              host catalog/config; refusing to enable auto \
              follow-up with %s. Check the provider id (the \
              model name itself is unrestricted; cxu relay \
              groups sync into opencode.json)."
             provider model_text)
      else
        match
          model_probe ~provider_id:provider ~model_id:model
            ~session_id:(current_session_id ()) ()
        with
        | Error message -> Probe_failed ("probe failed: " ^ message)
        | Ok json -> (
            let latency =
              match Json.find "latencyMs" json with
              | Some (Json.Number raw) ->
                  Option.value (int_of_string_opt raw) ~default:0
              | _ -> 0
            in
            match Json.find "ok" json with
            | Some (Json.Bool true) -> Probe_ok latency
            | _ ->
                let error =
                  match Json.find "error" json with
                  | Some (Json.String message) -> message
                  | _ -> "probe failed without an error message"
                in
                Probe_failed
                  (Printf.sprintf "probe to %s failed after %dms:\n%s"
                     model_text latency error)))

let probe_loading model_text =
  dialog_loading ~title:"priten auto · testing model"
    ~message:
      ("Probing " ^ model_text
       ^ " with a minimal real call…\nEsc to cancel")
    (fun () -> probe model_text)

let test_only model_text =
  match probe_loading model_text with
  | None -> Ok [ "priten auto: test cancelled" ]
  | Some (Probe_ok latency) ->
      dialog_alert ~title:"priten auto · test passed"
        ~message:
          (Printf.sprintf
             "%s answered the probe in %dms. Enabling will use \
              it only to generate the follow-up question (cheap \
              side call); the main model answers. This session \
              only, not persisted."
             model_text latency)
        ();
      Ok []
  | Some (Probe_failed message) ->
      dialog_alert ~title:"priten auto · test failed" ~message ();
      Ok []

(* Enable is probe-gated: failure refuses, verbatim, and
   leaves any previous state unchanged. *)
let enable model_text =
  if current_session_id () = "" then begin
    dialog_alert ~title:"priten auto"
      ~message:
        "Open a session first: auto follow-up is set per \
         session and is never persisted."
      ();
    Ok []
  end
  else
    match Priten_common.parse_model model_text with
    | None ->
        Error
          ("usage: /priten-rule on provider/model (got '"
           ^ model_text ^ "')")
    | Some (provider, model) -> (
        match probe_loading model_text with
        | None -> Ok [ "priten auto: cancelled (not enabled)" ]
        | Some (Probe_failed message) ->
            dialog_alert ~title:"priten auto · not enabled"
              ~message:
                (message
                 ^ "\n\nAuto follow-up stays as it was: a \
                    generation model that cannot answer would \
                    fail silently every interval. Fix the \
                    model/provider and test again.")
              ();
            Ok []
        | Some (Probe_ok latency) ->
            let mirror = current_mirror () in
            mirror.enabled <- true;
            mirror.model <- Some model_text;
            mirror.count <- 0;
            mirror.consecutive <- 0;
            mirror.note <- "";
            pending_request :=
              Some
                (request_json
                   [
                     ("action", Json.String "on");
                     ("provider", Json.String provider);
                     ("model", Json.String model);
                     ( "interval",
                       Json.Number (string_of_int mirror.interval) );
                     ( "maxConsecutive",
                       Json.Number
                         (string_of_int mirror.max_consecutive) );
                   ]);
            Ok
              [
                Printf.sprintf
                  "priten auto: on · %s every %d rounds (probe \
                   %dms; generation cheap model, answer main \
                   model, this session, not persisted)"
                  model_text mirror.interval latency;
              ])

let disable () =
  let mirror = current_mirror () in
  mirror.enabled <- false;
  mirror.model <- None;
  mirror.count <- 0;
  mirror.consecutive <- 0;
  mirror.note <- "";
  pending_request :=
    Some (request_json [ ("action", Json.String "off") ]);
  Ok [ "priten auto: off (no auto follow-up in this session)" ]

let set_interval n =
  if not (Priten_common.valid_interval n) then
    Error
      (Printf.sprintf
         "interval must be between 1 and 100 rounds (got %d)" n)
  else begin
    let mirror = current_mirror () in
    mirror.interval <- n;
    if mirror.count > n then mirror.count <- n;
    pending_request :=
      Some
        (request_json
           [
             ("action", Json.String "config");
             ("interval", Json.Number (string_of_int n));
             ( "maxConsecutive",
               Json.Number (string_of_int mirror.max_consecutive) );
           ]);
    Ok
      [
        Printf.sprintf
          "priten auto: interval %d (one auto follow-up every %d \
           completed rounds, this session)"
          n n;
      ]
  end

let set_max n =
  if not (Priten_common.valid_max_consecutive n) then
    Error
      (Printf.sprintf
         "max consecutive must be between 1 and 20 (got %d)" n)
  else begin
    let mirror = current_mirror () in
    mirror.max_consecutive <- n;
    pending_request :=
      Some
        (request_json
           [
             ("action", Json.String "config");
             ("interval", Json.Number (string_of_int mirror.interval));
             ("maxConsecutive", Json.Number (string_of_int n));
           ]);
    Ok
      [
        Printf.sprintf
          "priten auto: max consecutive %d (auto follow-ups \
           without a manual round, this session)"
          n;
      ]
  end

(* ---------- panel ---------- *)

let rec model_actions model_text =
  match
    dialog_select
      ~title:("priten auto · " ^ model_text)
      [
        opt
          ~description:
            "probe first; a failed probe refuses. Generation: \
             this cheap model · answer: main model"
          "▶ Test & enable";
        opt ~description:"probe only, change nothing" "Test only";
        opt "Back";
      ]
  with
  | Some 0 -> enable model_text
  | Some 1 ->
      ignore (test_only model_text);
      model_actions model_text
  | _ -> panel ()

and number_panel ~title ~description ~current ~apply =
  (* No ~value prefill: the host prompt appends typed text
     to the prefilled value, so typing 3 over a prefilled 5
     silently set interval 53 (and 5 -> 55) -- the user set
     3/5 and the trigger never came (2026-12-30). Show the
     current value in the placeholder/description and start
     empty; empty submit keeps the current value. *)
  match
    dialog_prompt ~title
      ~description:
        (description
        ^ Printf.sprintf
            " Current: %d. Type the new number (empty = keep \
             %d)."
            current current)
      ~placeholder:(Printf.sprintf "new number (current %d)" current)
      ()
    |> Option.map String.trim
  with
  | Some "" -> panel ()
  | Some text -> (
      match int_of_string_opt text with
      | Some n -> (
          match apply n with
          | Ok _ as ok -> ok
          | Error message ->
              dialog_alert ~title:"priten auto" ~message ();
              panel ())
      | None ->
          dialog_alert ~title:"priten auto"
            ~message:("expected a number (got '" ^ text ^ "')")
            ();
          panel ())
  | None -> panel ()

and choose_model () =
  (* /priten-rule on with no model yet goes straight to the
     picker: landing on the panel whose first row reads
     "Status: off" read as "on did nothing" (user 2026-12-30) *)
  let mirror = current_mirror () in
(* List first (user 2026-12-29), same picker as
   /cxu-save: existing models grouped by provider with
   filter search; custom entry is the first row. *)
let candidates = model_candidates () in
match
  dialog_select
    ~title:(Priten_common.tr "chooseTitle" "priten auto · choose model")
    ~placeholder:(Priten_common.tr "filter" "filter models")
    (opt
       ~category:(Priten_common.tr "customCategory" "Custom")
       ~description:
         (Priten_common.tr "customDesc"
            "any provider/model, unrestricted name")
       (Priten_common.tr "custom" "✎ Custom provider/model…")
     :: List.map
          (fun (model, source, category) ->
            opt ~category ~description:source model)
          candidates)
with
| Some 0 -> (
    match
      dialog_prompt ~title:"Custom provider/model"
        ~description:
          ("Any provider/model for generating the follow-up \
            question (cheap model recommended). The provider \
            must exist in opencode.json or the host \
            catalog/config; the model name is unrestricted. \
            Enabling probes it first. The main model answers."
           ^ match mirror.model with
             | Some model -> " Current: " ^ model ^ "."
             | None -> "")
        (* no ~value prefill: typed text would append to it *)
        ~placeholder:"provider/model" ()
      |> Option.map String.trim
    with
    | Some text when text <> "" -> (
        match Priten_common.parse_model text with
        | Some _ -> model_actions text
        | None ->
            dialog_alert ~title:"priten auto"
              ~message:
                ("expected provider/model (got '" ^ text ^ "')")
              ();
            panel ())
    | _ -> panel ())
| Some index ->
    model_actions
      (let model, _, _ = List.nth candidates (index - 1) in
       model)
| None -> panel ()

and panel () =
  sync ~force:true ();
  let mirror = current_mirror () in
  let status =
    if mirror.enabled then
      Printf.sprintf "Status: on · %s · %d/%d"
        (Option.value mirror.model ~default:"?")
        mirror.count mirror.interval
    else Priten_common.tr "statusOff" "Status: off"
  in
  match
    dialog_select ~current:1
      ~title:(Priten_common.tr "title" "priten auto · auto follow-up")
      [
        opt
          ~description:
            (if mirror.enabled then
               "成本 cost: generation = cheap custom model side call · answer = main model turn · this session, not persisted"
             else
               "未开启：选下方 Choose model 设置模型，再 Test & enable · not on: choose a model below, then Test & enable")
          status;
        opt
          ~description:
            (Priten_common.tr "chooseDesc"
               "catalog enabled + opencode.json (cxu relay), \
                or custom provider/model")
          (Priten_common.tr "chooseModel" "Choose model…");
        opt
          ~description:
            (match mirror.model with
             | Some model -> "probe " ^ model ^ " again"
             | None -> "未设置模型：先 Choose model · no model set yet")
          (Priten_common.tr "testCurrent" "Test current model");
        opt
          ~description:
            (Printf.sprintf
               "间隔：每 %d 个完成回合自动追问一次 (every %d \
                completed assistant rounds, default %d; \
                compaction/error/interrupted rounds do not \
                count)"
               mirror.interval mirror.interval
               Priten_common.default_interval)
          (Printf.sprintf "Interval: %d rounds…" mirror.interval);
        opt
          ~description:
            "连续上限：无手动回合时最多连续自动追问几次 \
             (max auto follow-ups in a row without a manual \
             round, default 3; a manual round resets the \
             streak)"
          (Printf.sprintf "Max consecutive: %d…"
             mirror.max_consecutive);
        opt
          ~description:
            (Priten_common.tr "turnOffDesc"
               "stop auto follow-up in this session")
          (Priten_common.tr "turnOff" "Turn off auto follow-up");
        opt (Priten_common.tr "about" "About auto follow-up");
      ]
  with
  | Some 0 | Some 1 -> choose_model ()
  | Some 2 -> (
      match mirror.model with
      | Some model ->
          ignore (test_only model);
          panel ()
      | None ->
          dialog_toast ~title:"priten auto" ~variant:"warning"
            "未设置模型：先 Choose model (no model set yet)";
          choose_model ())
  | Some 3 ->
      number_panel ~title:"Interval （间隔轮数）"
        ~description:
          "间隔 = 每 N 个完成回合自动追问一次。只数成功完成 \
           的 assistant 回合：压缩/错误/打断轮不计数；自动追问 \
           的回答本身计入下一周期。到期时若有手动输入排队/steer \
           或被打断，本轮暂停且计数清零，下一周期重新数满 N；\
           生成失败/重复问题不发、同样清零。改间隔不清当前计数 \
           （超过新值时钳到新值，下一回合到期）；重新 Test & \
           enable 清零计数。Interval = one auto follow-up every \
           N completed assistant rounds (default 5, 1-100). \
           Smaller = more generation + answer cost."
        ~current:mirror.interval ~apply:set_interval
  | Some 4 ->
      number_panel ~title:"Max consecutive （连续上限）"
        ~description:
          "连续上限 = 没有手动回合介入时，最多连续自动追问几 \
           次（默认 3，1-20）。手动发一轮即清零连续计数；达上限 \
           后不再自动追问，等手动回合。Max consecutive = most \
           auto follow-ups in a row without a manual round."
        ~current:mirror.max_consecutive ~apply:set_max
  | Some 5 -> disable ()
  | Some 6 ->
      dialog_alert ~title:"priten auto · about"
        ~message:Priten_common.about_text ();
      panel ()
  | _ -> Ok []

(* ---------- slash ---------- *)

let removed_words = [ "agents"; "threshold"; "model"; "auto-spawn" ]

let command input =
  let raw = String.trim (Option.value input ~default:"") in
  let word, rest =
    match String.index_opt raw ' ' with
    | Some at ->
        ( String.lowercase_ascii (String.sub raw 0 at),
          String.trim
            (String.sub raw (at + 1) (String.length raw - at - 1)) )
    | None -> (String.lowercase_ascii raw, "")
  in
  match word with
  | "" -> panel ()
  | "on" when rest = "" -> (
      sync ~force:true ();
      match (current_mirror ()).model with
      | Some model -> enable model
      | None ->
          dialog_toast ~title:"priten auto" ~variant:"warning"
            "未开启：先设置模型，再 Test & enable (not on yet: choose a model first)";
          choose_model ())
  | "on" -> enable rest
  | "off" -> disable ()
  | "status" -> Ok [ status_text () ]
  | "interval" -> (
      match int_of_string_opt rest with
      | Some n -> set_interval n
      | None ->
          Error
            ("usage: /priten-rule interval <1-100> (got '" ^ rest
             ^ "')"))
  | "max" -> (
      match int_of_string_opt rest with
      | Some n -> set_max n
      | None ->
          Error
            ("usage: /priten-rule max <1-20> (got '" ^ rest ^ "')"))
  | "test" when rest <> "" -> test_only rest
  | _ when List.mem word removed_words ->
      Error (Priten_common.removed_message word)
  | _ -> (
      match Priten_common.parse_model raw with
      | Some _ -> enable raw
      | None -> Error Priten_common.usage)

let make_command slash =
  {
    (default_tui_command ~key:slash) with
    id = Some slash;
    title = Some "priten auto";
    description =
      Some
        "自动追问 auto-follow-up: every N rounds a custom cheap \
         model generates a follow-up question, main model \
         answers (on|off|status|interval|max|test, per session)";
    slash_name = Some slash;
    slash_arguments = true;
    run =
      (fun input ->
        try command input
        with exn ->
          dialog_alert ~title:"priten auto failed"
            ~message:(Printexc.to_string exn) ();
          Ok []);
    run_priten_auto =
      (fun _ ->
        let request = !pending_request in
        pending_request := None;
        request);
  }

let () =
  set_slot_texts_provider (fun () ->
      [ ("append", "prompt.footer.indicator", indicator ()) ]);
  set_indicator_meta_provider (fun () ->
      sync ();
      let mirror = current_mirror () in
      [
        {
          icon = "P";
          name = "priten auto-follow-up";
          meaning =
            "Blue P: auto follow-up （自动追问） is on for this \
             session -- every N completed rounds a custom cheap \
             model generates a follow-up question (labelled \
             [priten 自动追问]) and the main model answers. \
             Default off, per session, not persisted.";
          command = "/priten-rule";
          state =
            (if mirror.enabled then
               Printf.sprintf "on · %s · %d/%d · consecutive %d/%d"
                 (Option.value mirror.model ~default:"?")
                 mirror.count mirror.interval mirror.consecutive
                 mirror.max_consecutive
             else "off");
        };
      ]);
  serve_tui
    {
      id = "priten-rule";
      commands = [ make_command "priten-rule"; make_command "priten-auto" ];
      toasts = [];
      slots = [ "append:prompt.footer.indicator" ];
      slot_texts =
        [ ("append", "prompt.footer.indicator", indicator ()) ];
      on_cleanup = (fun () -> ());
    }
