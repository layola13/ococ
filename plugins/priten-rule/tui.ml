(* priten-rule tui part: one command /priten-rule
   (user spelling) on|off|status, no-arg panel carrying
   AGENTS.md generation and threshold, blue P info-bar
   indicator while on. *)
open Plugin_sdk

let opt ?description title = dialog_option ?description title

(* Multi-line results must go through dialog_alert: the host
   turns each Ok line into its own toast, so a status list
   showed only its last line (config path) and the actual
   threshold/model/on-off state was invisible (pty scan
   2026-12-26). Single-line confirmations stay toasts. *)
let show_status cfg =
  dialog_alert ~title:"priten-rule status"
    ~message:(String.concat "\n" (Priten_common.status_lines cfg))
    ();
  Ok []

let save cfg =
  match Priten_common.save_config cfg with
  | Ok () -> show_status cfg
  | Error message -> Error message

let word_arg word lower =
  lower = word
  || Priten_common.starts_with (word ^ " ") lower
  || Priten_common.starts_with (word ^ "\t") lower

let command args =
  let cfg = Priten_common.load_config () in
  let args = String.trim args in
  let lower = String.lowercase_ascii args in
  if lower = "" || lower = "status" then show_status cfg
  else if lower = "on" then save { cfg with enabled = true }
  else if lower = "off" then
    match Priten_common.save_config { cfg with enabled = false } with
    | Ok () -> Ok [ "priten-rule: off (zero impact)" ]
    | Error message -> Error message
  else if lower = "agents" then
    match Priten_common.generate_agents () with
    | Ok (lines, _source) ->
        dialog_alert ~title:"priten-rule AGENTS.md"
          ~message:(String.concat "\n" lines) ();
        Ok []
    | Error message -> Error message
  else if word_arg "threshold" lower then
    let rest =
      String.trim
        (String.sub args 9 (String.length args - 9))
    in
    match int_of_string_opt rest with
    | Some n ->
        save
          {
            cfg with
            threshold = Priten_common.clamp_threshold n;
          }
    | None -> Error "usage: /priten-rule threshold <10..95>"
  else if word_arg "model" lower then
    let rest =
      String.trim (String.sub args 5 (String.length args - 5))
    in
    if rest = "" || lower = "model clear" then
      save { cfg with model = None }
    else save { cfg with model = Some rest }
  else if lower = "auto-spawn on" then
    save { cfg with auto_spawn = true }
  else if lower = "auto-spawn off" then
    save { cfg with auto_spawn = false }
  else
    Error
      "usage: /priten-rule on|off|status|agents|threshold \
       <10..95>|model <provider/id>|model clear|auto-spawn \
       on|off"

let panel () =
  let rec loop ?current () =
    let cfg = Priten_common.load_config () in
    let rows =
      [
        ( (if cfg.enabled then "[x] " else "[ ] ")
          ^ "priten-rule enabled (blue P)",
          "count steps, handoff at threshold, auto new session" );
        ( "Generate AGENTS.md",
          "fetch pirten handoff rules into project root, \
           append + dedupe" );
        ( Printf.sprintf "Threshold: %d (hard cap %d)"
            cfg.threshold (Priten_common.hard_cap cfg),
          "official rule 78~80 of 100" );
        ( (if cfg.auto_spawn then "[x] " else "[ ] ")
          ^ "Auto-spawn new session",
          "off = only write HANDOFF.md, you open the session" );
        ("Status", Priten_common.config_path ());
        ("Back", "");
      ]
    in
    match
      dialog_select ?current ~title:"priten-rule"
        (List.map
           (fun (title, desc) -> opt ~description:desc title)
           rows)
    with
    | None -> Ok []
    | Some 0 ->
        ignore
          (Priten_common.save_config
             { cfg with enabled = not cfg.enabled });
        dialog_toast "saved";
        loop ~current:0 ()
    | Some 1 -> (
        match
          dialog_loading ~title:"priten-rule AGENTS.md"
            ~message:"fetching pirten handoff rules"
            (fun () -> Priten_common.generate_agents ())
        with
        | Some (Ok (lines, _source)) ->
            dialog_alert ~title:"priten-rule AGENTS.md"
              ~message:(String.concat "\n" lines) ();
            loop ~current:1 ()
        | Some (Error message) ->
            dialog_alert ~title:"priten-rule AGENTS.md failed"
              ~message ();
            loop ~current:1 ()
        | None -> loop ~current:1 ())
    | Some 2 -> (
        match
          dialog_prompt ~title:"priten-rule threshold"
            ~description:"handoff at this many model steps (10..95)"
            ~value:(string_of_int cfg.threshold) ()
        with
        | Some text -> (
            match int_of_string_opt (String.trim text) with
            | Some n ->
                ignore
                  (Priten_common.save_config
                     {
                       cfg with
                       threshold =
                         Priten_common.clamp_threshold n;
                     });
                dialog_toast "saved";
                loop ~current:2 ()
            | None ->
                dialog_alert ~title:"priten-rule threshold"
                  ~message:
                    "threshold must be an integer in 10..95"
                  ();
                loop ~current:2 ())
        | None -> loop ~current:2 ())
    | Some 3 ->
        ignore
          (Priten_common.save_config
             { cfg with auto_spawn = not cfg.auto_spawn });
        dialog_toast "saved";
        loop ~current:3 ()
    | Some 4 ->
        dialog_alert ~title:"priten-rule status"
          ~message:
            (String.concat "\n" (Priten_common.status_lines cfg))
          ();
        loop ~current:4 ()
    | Some _ -> Ok []
  in
  loop ()

(* blue P while on *)
let indicator_slot_texts () =
  if (Priten_common.load_config_cached ()).enabled then
    [ ("append", "prompt.footer.indicator", "\027[34;1mP\027[0m") ]
  else []

let () =
  set_slot_texts_provider indicator_slot_texts;
  set_indicator_meta_provider (fun () ->
      [
        {
          icon = "P";
          name = "priten-rule";
          meaning = "Pirten 100-call handoff rule is on (blue P)";
          command = "/priten-rule on|off|status";
          state =
            (if (Priten_common.load_config_cached ()).enabled then "on"
             else "off");
        };
      ]);
  serve_tui
    {
      id = "priten-rule";
      commands =
        [
          {
            (default_tui_command ~key:"priten-rule") with
            id = Some "priten-rule";
            title = Some "priten-rule";
            description =
              Some
                "Pirten 100-call handoff: on|off|status, panel \
                 for AGENTS.md/threshold";
            slash_name = Some "priten-rule";
            slash_arguments = true;
            run =
              (fun input ->
                try
                  match input with
                  | None | Some "" -> panel ()
                  | Some args -> command args
                with exn -> Error (Printexc.to_string exn));
          };
        ];
      toasts = [];
      slots = [ "append:prompt.footer.indicator" ];
      slot_texts = indicator_slot_texts ();
      on_cleanup = (fun () -> ());
    }
