(* par764: serve experimental.flag.get UI flag list strip.
   Original (read-only text, ~/workspace/opencode clone HEAD
   8db90e87, ancestor of aligned v2.6.6; v2.5.1 tag text checked
   too): handlers/flag.ts answers Object.fromEntries over
   ConfigFlag.ui (schema/src/config/flag.ts), which at v2.6.6 is
   [full_codemode; mcp_apps; env_secrets; sidebar_multi_select;
   no_project] in that order; at v2.5.1 it was only the first
   three. Neither sidebar_multi_select nor no_project is
   optInOnly, so flag/resolve defaults them on in local/dev and
   off in releases, with OPENCODE_FLAGS / experimental.<key>
   overrides. ococ resolve_flags already carries both keys in
   its registry, but the flag.get projection (server_gap) and
   Server_seed.flag_ui still pin the v2.5.1 three-key list, so
   clients never see the two newer UI flags. Failures are
   collected so the red-probe count shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let () =
  let state = Server_gap.make_state ~directory:"/tmp" () in
  let call () =
    let request =
      match
        Http_server.parse_request
          "GET /api/experimental/flag HTTP/1.1\r\nhost: localhost\r\n\r\n"
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_gap.handler state) request
  in
  let data_of response =
    match Json.parse response.Http_server.body with
    | Ok json -> (
        match Json.find "data" json with
        | Some data -> data
        | None -> Json.Null)
    | Error e -> failwith (Json.error_to_string e)
  in
  let keys_of = function
    | Json.Object fields -> List.map fst fields
    | _ -> []
  in
  let bool_of key json =
    match Json.find key json with Some (Json.Bool value) -> Some value | _ -> None
  in
  let ui_keys =
    [ "full_codemode"; "mcp_apps"; "env_secrets"; "sidebar_multi_select";
      "no_project" ]
  in
  let seed_flags states =
    Server_gap.set_flags state
      (Json.Object
         (List.map
            (fun (key, flag_state) ->
              (key, Json.Bool flag_state.Server_seed.enabled))
            states))
  in
  (* unseeded state: the original resolve always produces every
     registry key, so flag.get still lists all five, all off. *)
  let data = data_of (call ()) in
  check "unseeded ui keys exact order" (keys_of data = ui_keys);
  check "unseeded all off"
    (List.for_all (fun key -> bool_of key data = Some false) ui_keys);
  (* dev channel, no env/config: non-opt-in UI flags on,
     env_secrets (opt-in-only) off, exactly the five ui keys. *)
  let dev =
    Server_seed.resolve_flags ~getenv:(fun _ -> None) ~channel:"dev" []
  in
  seed_flags dev;
  let response = call () in
  check "dev flag.get 200" (response.Http_server.status = 200);
  let data = data_of response in
  check "dev ui keys exact order" (keys_of data = ui_keys);
  check "dev full_codemode on" (bool_of "full_codemode" data = Some true);
  check "dev mcp_apps on" (bool_of "mcp_apps" data = Some true);
  check "dev env_secrets opt-in off" (bool_of "env_secrets" data = Some false);
  check "dev sidebar_multi_select on"
    (bool_of "sidebar_multi_select" data = Some true);
  check "dev no_project on" (bool_of "no_project" data = Some true);
  check "dev non-ui machines absent" (bool_of "machines" data = None);
  (* release channel with env overrides: sidebar on, no_project
     explicitly off, the rest default off. *)
  let release =
    Server_seed.resolve_flags
      ~getenv:(function
        | "OPENCODE_FLAGS" -> Some "sidebar_multi_select,-no_project"
        | _ -> None)
      ~channel:"latest" []
  in
  seed_flags release;
  let data = data_of (call ()) in
  check "release ui keys exact order" (keys_of data = ui_keys);
  check "release sidebar env on" (bool_of "sidebar_multi_select" data = Some true);
  check "release no_project env off" (bool_of "no_project" data = Some false);
  check "release full_codemode default off"
    (bool_of "full_codemode" data = Some false);
  (* config experimental.no_project on a release channel. *)
  let entries =
    [
      Config_load.Document
        {
          path = None;
          info =
            {
              Config.empty with
              extra =
                [
                  ( "experimental",
                    Json.Object [ ("no_project", Json.Bool true) ] );
                ];
            };
        };
    ]
  in
  seed_flags
    (Server_seed.resolve_flags ~getenv:(fun _ -> None) ~channel:"latest"
       entries);
  let data = data_of (call ()) in
  check "config no_project on" (bool_of "no_project" data = Some true);
  check "config sidebar still off"
    (bool_of "sidebar_multi_select" data = Some false);
  (* Server_seed.flag_ui_json projects the same five keys. *)
  let ui = Server_seed.flag_ui_json dev in
  check "flag_ui_json keys exact order" (keys_of ui = ui_keys);
  check "flag_ui_json sidebar on" (bool_of "sidebar_multi_select" ui = Some true);
  check "flag_ui_json no_project on" (bool_of "no_project" ui = Some true);
  if !failures <> [] then begin
    Printf.printf "test_par764 FAIL %d/%d: %s\n" (List.length !failures) !total
      (String.concat ", " (List.rev !failures));
    exit 1
  end;
  Printf.printf "test_par764 ok (%d checks)\n" !total
