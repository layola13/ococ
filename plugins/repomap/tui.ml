(* repomap tui part: /repomap panel. Ranked file list
   (PageRank score + signature count), Enter on a file
   shows its signatures; action rows export .repomap.md,
   copy the map, change the token budget, focus a path or
   symbol, show cache stats, invalidate the cache, and
   toggle on/off. The map builds behind dialog_loading
   (async, Esc cancels the wait), so opening the panel
   never freezes the TUI and the plugin process itself is
   lazy-loaded by the host behind the first frame.
   Indicator: 🗺 in the prompt footer while on, declared
   for /icon-mean. *)
open Plugin_sdk
open Repomap_common

let opt ?description title = dialog_option ?description title

let show_alert title lines =
  dialog_alert ~title ~message:(String.concat "\n" lines) ()

let build_async opts =
  dialog_loading ~title:(t "title") ~message:(t "building")
    (fun () -> build opts)

let rec panel opts =
  let cfg = load_config () in
  if not cfg.enabled then begin
    show_alert "repomap" [ t "disabled"; usage ];
    Ok []
  end
  else
    match build_async opts with
    | None -> Ok [] (* Esc while building *)
    | Some result ->
        let tokens =
          Option.value opts.tokens ~default:cfg.tokens
        in
        let shown_files =
          result.ranked
          |> List.filter (fun entry -> entry.info.defs <> [])
          |> List.filteri (fun index _ -> index < 100)
        in
        let file_rows =
          List.map
            (fun entry ->
              ( entry.info.path,
                Printf.sprintf "%s %.4f · %d %s" (t "rank")
                  entry.score
                  (List.length entry.info.defs)
                  (t "signatures") ))
            shown_files
        in
        let action_rows =
          [
            (t "export", ".repomap.md");
            (t "copy", "");
            ( t "tokens",
              string_of_int tokens ^ " (256-16384)" );
            ( t "focus",
              String.concat ", " opts.focus );
            ( t "focusSymbols",
              String.concat ", " opts.focus_symbols );
            (t "stats", "");
            (t "invalidate", "");
            ((if cfg.enabled then t "off" else t "on"), "");
            (t "back", "");
          ]
        in
        let rows = file_rows @ action_rows in
        (match
           dialog_select ~title:(t "title")
             ~placeholder:result.root
             (List.map
                (fun (title, desc) ->
                  opt
                    ~description:
                      (if desc = "" then title else desc)
                    title)
                rows)
         with
         | None -> Ok []
         | Some index when index < List.length shown_files ->
             let entry = List.nth shown_files index in
             show_alert entry.info.path
               (Printf.sprintf "%s %.4f" (t "rank") entry.score
                :: List.map snd entry.info.defs);
             panel opts
         | Some index -> (
             let action = index - List.length shown_files in
             match action with
             | 0 -> (
                 match export_map result ~tokens with
                 | Ok path ->
                     dialog_toast ~title:"repomap"
                       (t "exported" ^ ": " ^ path);
                     panel opts
                 | Error message ->
                     show_alert "repomap" [ message ];
                     panel opts)
             | 1 ->
                 if copy_to_clipboard (render result ~tokens) then
                   dialog_toast ~title:"repomap" (t "copied")
                 else
                   dialog_toast ~title:"repomap"
                     ~variant:"warning" (t "noClipboard");
                 panel opts
             | 2 -> (
                 match
                   dialog_prompt ~title:(t "tokens")
                     ~description:"256-16384"
                     ~value:(string_of_int tokens) ()
                 with
                 | None -> panel opts
                 | Some text -> (
                     match int_of_string_opt (String.trim text) with
                     | Some n when valid_tokens n ->
                         ignore
                           (save_config { cfg with tokens = n });
                         panel { opts with tokens = Some n }
                     | _ ->
                         show_alert "repomap"
                           [
                             Printf.sprintf
                               "--tokens expects a whole number \
                                between 256 and 16384 (got %S)"
                               text;
                           ];
                         panel opts))
             | 3 -> (
                 match
                   dialog_prompt ~title:(t "focus")
                     ~description:"src/tools/ (empty clears)" ()
                 with
                 | None -> panel opts
                 | Some text ->
                     let focus =
                       if String.trim text = "" then []
                       else [ String.trim text ]
                     in
                     panel { opts with focus })
             | 4 -> (
                 match
                   dialog_prompt ~title:(t "focusSymbols")
                     ~description:"buildTool (empty clears)" ()
                 with
                 | None -> panel opts
                 | Some text ->
                     let focus_symbols =
                       if String.trim text = "" then []
                       else [ String.trim text ]
                     in
                     panel { opts with focus_symbols })
             | 5 ->
                 show_alert (t "stats") (stats_lines result);
                 panel opts
             | 6 -> panel { opts with invalidate = true }
             | 7 -> (
                 match
                   save_config { cfg with enabled = false }
                 with
                 | Ok () -> Ok [ t "off" ]
                 | Error message -> Error message)
             | _ -> Ok []))

let command args =
  let cfg = load_config () in
  match String.trim (lower args) with
  | "on" -> (
      match save_config { cfg with enabled = true } with
      | Ok () -> Ok [ t "on" ]
      | Error message -> Error message)
  | "off" -> (
      match save_config { cfg with enabled = false } with
      | Ok () -> Ok [ t "off" ]
      | Error message -> Error message)
  | "status" ->
      show_alert "repomap"
        [
          (if cfg.enabled then t "on" else t "off");
          Printf.sprintf "tokens: %d" cfg.tokens;
          "config: " ^ config_path ();
          "cache: " ^ cache_dir ();
          usage;
        ];
      Ok []
  | _ -> (
      match parse_args args with
      | Error message -> Error message
      | Ok opts ->
          if opts.stats then begin
            if not cfg.enabled then Error (t "disabled")
            else
              match build_async opts with
              | None -> Ok []
              | Some result ->
                  show_alert (t "stats") (stats_lines result);
                  Ok []
          end
          else panel opts)

let indicator_slot_texts () =
  if (load_config_cached ()).enabled then
    [ ("append", "prompt.footer.indicator", "🗺") ]
  else []

let () =
  set_slot_texts_provider indicator_slot_texts;
  set_indicator_meta_provider (fun () ->
      [
        {
          icon = "🗺";
          name = "repomap";
          meaning = t "meaning";
          command = "/repomap";
          state =
            (if (load_config_cached ()).enabled then "on"
             else "off");
        };
      ]);
  serve_tui
    {
      id = "repomap";
      commands =
        [
          {
            (default_tui_command ~key:"repomap") with
            id = Some "repomap";
            title = Some "repomap";
            description =
              Some
                "Ranked repo map: PageRank over definitions/\
                 references [--tokens|--focus|--focus-symbols|\
                 --stats|--invalidate|on|off|status]";
            slash_name = Some "repomap";
            slash_arguments = true;
            run =
              (fun input ->
                try command (Option.value input ~default:"")
                with exn ->
                  dialog_alert ~title:"repomap failed"
                    ~message:(Printexc.to_string exn) ();
                  Ok []);
          };
        ];
      toasts = [];
      slots = [ "append:prompt.footer.indicator" ];
      slot_texts = indicator_slot_texts ();
      on_cleanup = (fun () -> ());
    }
