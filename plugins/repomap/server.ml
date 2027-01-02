(* repomap server part: one direct tool [repomap]
   (codemode=false, normal whole-tool permission named
   "repomap"). Read-only: enumerates source files under
   the workspace root, ranks them by PageRank over
   definition/reference edges, returns signatures inside
   a token budget. It never rewrites the system prompt or
   tool descriptions and never auto-injects context
   (free-model gateway safe); with the plugin absent the
   tool surface is unchanged, and while off the tool
   refuses explicitly instead of pretending. *)
open Plugin_sdk
open Repomap_common

let string_prop description =
  Json.Object
    [
      ("type", Json.String "string");
      ("description", Json.String description);
    ]

let strings_of name input =
  match Json.find name input with
  | Some (Json.Array items) ->
      List.filter_map Json.as_string items
  | Some (Json.String value) -> [ value ]
  | _ -> []

let run_tool ~input ~context =
  let cfg = load_config_cached () in
  if not cfg.enabled then
    Error "repomap is off — the user can enable it with /repomap on"
  else
    let tokens =
      match Option.bind (Json.find "tokens" input) Json.as_int with
      | Some n when valid_tokens n -> Ok n
      | Some n ->
          Error
            (Printf.sprintf
               "tokens expects a whole number between 256 and \
                16384 (got %d)"
               n)
      | None -> Ok cfg.tokens
    in
    match tokens with
    | Error message -> Error message
    | Ok tokens ->
        let opts =
          {
            tokens = Some tokens;
            focus = strings_of "focus" input;
            focus_symbols = strings_of "focusSymbols" input;
            stats =
              Option.value
                (Option.bind (Json.find "stats" input) Json.as_bool)
                ~default:false;
            invalidate =
              Option.value
                (Option.bind (Json.find "invalidate" input)
                   Json.as_bool)
                ~default:false;
          }
        in
        let root =
          match
            Option.bind (Json.find "root" input) Json.as_string
          with
          | Some dir when String.trim dir <> "" -> Some dir
          | _ -> (
              match
                Option.bind (Json.find "directory" context)
                  Json.as_string
              with
              | Some dir when String.trim dir <> "" -> Some dir
              | _ -> None)
        in
        let result = build ?root opts in
        let output =
          if opts.stats then
            String.concat "\n" (stats_lines result)
          else render result ~tokens
        in
        Ok
          (Json.Object
             [
               ("title", Json.String "repomap");
               ("output", Json.String output);
               ( "metadata",
                 Json.Object
                   [
                     ("root", Json.String result.root);
                     ( "files",
                       Json.Number
                         (string_of_int
                            (List.length result.ranked)) );
                     ( "parsed",
                       Json.Number (string_of_int result.parsed) );
                     ( "cached",
                       Json.Number (string_of_int result.cached) );
                     ( "elapsedMs",
                       Json.Number
                         (string_of_int result.elapsed_ms) );
                     ( "estimatedTokens",
                       Json.Number
                         (string_of_int (estimate_tokens output)) );
                   ] );
             ])

let repomap_tool =
  {
    name = "repomap";
    description =
      "Ranked structural map of the current repository: source \
       files ordered by PageRank over cross-file \
       definition/reference edges, with definition signatures \
       only (read bodies with the normal file tools). Use it \
       before exploring an unfamiliar codebase, or with focus \
       paths/symbols to boost an area. Optional tokens budget \
       (256-16384, default from /repomap panel), focus (array \
       of path prefixes), focusSymbols (array of symbol \
       names), stats (cache/build stats instead of the map), \
       invalidate (clear the parse cache and rebuild), root \
       (directory override; default workspace root).";
    input =
      Some
        (Json.Object
           [
             ("type", Json.String "object");
             ( "properties",
               Json.Object
                 [
                   ( "tokens",
                     Json.Object
                       [
                         ("type", Json.String "integer");
                         ( "description",
                           Json.String
                             "Token budget 256-16384 for the \
                              rendered map" );
                       ] );
                   ( "focus",
                     Json.Object
                       [
                         ("type", Json.String "array");
                         ( "items",
                           Json.Object
                             [ ("type", Json.String "string") ] );
                         ( "description",
                           Json.String
                             "Path prefixes to boost in the \
                              ranking" );
                       ] );
                   ( "focusSymbols",
                     Json.Object
                       [
                         ("type", Json.String "array");
                         ( "items",
                           Json.Object
                             [ ("type", Json.String "string") ] );
                         ( "description",
                           Json.String
                             "Symbol names whose defining files \
                              get boosted" );
                       ] );
                   ( "stats",
                     Json.Object
                       [ ("type", Json.String "boolean") ] );
                   ( "invalidate",
                     Json.Object
                       [ ("type", Json.String "boolean") ] );
                   ( "root",
                     string_prop
                       "Directory override (default: workspace \
                        root)" );
                 ] );
             ("additionalProperties", Json.Bool false);
           ]);
    codemode = Some false;
    permission = None;
    run =
      (fun ~input ~context ->
        try run_tool ~input ~context
        with exn -> Error (Printexc.to_string exn));
  }

let () =
  serve_server
    {
      (default_server ~id:"repomap") with
      needs_state = false;
      tools = [ repomap_tool ];
    }
