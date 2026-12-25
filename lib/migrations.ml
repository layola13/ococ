(* Known database migrations registry plus the live
   legacy helpers: auth.json credential import and media
   sniffing.  Phase 177 deleted the exec/query helpers
   and all 78 migration bodies (declarative SQL and the
   imperative workspace-name / session-metadata /
   loose_psylocke / blob / session_asset up functions):
   [apply] has been a no-op since phase 175, duck schema
   is current by construction, and legacy sqlite files
   are imported read-only instead of upgraded in place.
   The id registry stays: Store_wiring reports every
   known migration completed and probes a legacy file's
   journal for unknown ids. *)

type ctx = { db : Sqlite_store.t; data_dir : string }

let ( let* ) = Result.bind

let wellknown_sources_key = "wellknown:sources"

let read_file_opt path =
  try
    let ic = open_in_bin path in
    let content =
      Fun.protect
        ~finally:(fun () -> close_in_noerr ic)
        (fun () -> really_input_string ic (in_channel_length ic))
    in
    Some content
  with Sys_error _ | End_of_file -> None

(* Legacy auth.json value shapes (LegacyOAuth / LegacyKey /
   LegacyWellKnown in the migration file). Anything else is skipped. *)
type legacy_value =
  | Legacy_oauth of {
      refresh : string;
      access : string;
      expires : int;
      account_id : string option;
      enterprise_url : string option;
    }
  | Legacy_key of { key : string; metadata : (string * string) list option }
  | Legacy_wellknown of { key : string; token : string }

let legacy_value_of_json = function
  | Json.Object fields -> (
      let string_field name =
        match Json.find name (Json.Object fields) with
        | Some (Json.String value) -> Some value
        | _ -> None
      in
      let optional_string_field name =
        match Json.find name (Json.Object fields) with
        | None -> Some None
        | Some (Json.String value) -> Some (Some value)
        | Some _ -> None
      in
      match string_field "type" with
      | Some "oauth" -> (
          match
            ( string_field "refresh",
              string_field "access",
              Json.find "expires" (Json.Object fields),
              optional_string_field "accountId",
              optional_string_field "enterpriseUrl" )
          with
          | ( Some refresh,
              Some access,
              Some expires_json,
              Some account_id,
              Some enterprise_url ) -> (
              match Json.as_int expires_json with
              | Some expires when expires >= 0 ->
                  Some
                    (Legacy_oauth
                       { refresh; access; expires; account_id; enterprise_url })
              | _ -> None)
          | _ -> None)
      | Some "api" -> (
          let metadata =
            match Json.find "metadata" (Json.Object fields) with
            | None -> Some None
            | Some (Json.Object entries) ->
                let rec collect acc = function
                  | [] -> Some (Some (List.rev acc))
                  | (name, Json.String value) :: rest ->
                      collect ((name, value) :: acc) rest
                  | _ -> None
                in
                collect [] entries
            | Some _ -> None
          in
          match (string_field "key", metadata) with
          | Some key, Some metadata -> Some (Legacy_key { key; metadata })
          | _ -> None)
      | Some "wellknown" -> (
          match (string_field "key", string_field "token") with
          | Some key, Some token -> Some (Legacy_wellknown { key; token })
          | _ -> None)
      | _ -> None)
  | _ -> None

let legacy_method_id integration_id =
  if integration_id = "openai" then "chatgpt-browser"
  else if List.mem integration_id [ "github-copilot"; "opencode"; "xai" ]
  then "device"
  else "oauth"

let strip_trailing_slashes s =
  let rec go i = if i > 0 && s.[i - 1] = '/' then go (i - 1) else i in
  String.sub s 0 (go (String.length s))

let import_legacy_credentials ctx filepath =
  match read_file_opt filepath with
  | None -> Ok ()
  | Some content -> (
      match Json.parse content with
      | Ok (Json.Object entries) ->
          let origins = ref [] in
          let* () =
            List.fold_left
              (fun acc (id, raw) ->
                let* () = acc in
                match legacy_value_of_json raw with
                | None -> Ok ()
                | Some value ->
                    let integration_id = strip_trailing_slashes id in
                    if integration_id = "" then Ok ()
                    else begin
                      (match value with
                       | Legacy_wellknown _ ->
                           origins := integration_id :: !origins
                       | _ -> ());
                      let* existing =
                        match
                          Sqlite_store.credential_list ctx.db
                            integration_id
                        with
                        | Ok entries -> Ok (entries <> [])
                        | Error _ as e -> e
                      in
                      if existing then Ok ()
                      else
                        let credential : Credential.value =
                          match value with
                          | Legacy_key { key; metadata } ->
                              Credential.Key
                                {
                                  key;
                                  metadata =
                                    Option.map
                                      (List.map (fun (name, value) ->
                                           (name, Json.String value)))
                                      metadata;
                                }
                          | Legacy_wellknown { token; _ } ->
                              Credential.Key { key = token; metadata = None }
                          | Legacy_oauth
                              {
                                refresh;
                                access;
                                expires;
                                account_id;
                                enterprise_url;
                              } ->
                              let metadata =
                                match (account_id, enterprise_url) with
                                | None, None -> None
                                | _ ->
                                    Some
                                      ((match account_id with
                                        | Some id ->
                                            [ ("accountID", Json.String id) ]
                                        | None -> [])
                                      @
                                      match enterprise_url with
                                      | Some url ->
                                          [ ("enterpriseUrl", Json.String url) ]
                                      | None -> [])
                              in
                              Credential.OAuth
                                {
                                  method_id =
                                    legacy_method_id integration_id;
                                  refresh;
                                  access;
                                  expires;
                                  metadata;
                                }
                        in
                        let label =
                          match credential with
                          | Credential.OAuth _ -> "OAuth"
                          | _ -> "API key"
                        in
                        (* phase 19: legacy credentials land in
                           the duck credential table *)
                        match
                          Sqlite_store.credential_create ctx.db
                            ~label ~activate:false ~integration_id
                            credential
                        with
                        | Ok _ -> Ok ()
                        | Error _ as e -> e
                    end)
              (Ok ()) entries
          in
          let origins = List.rev !origins in
          if origins = [] then Ok ()
          else
            let* current =
              Ok
                (match Kv.get ctx.db wellknown_sources_key with
                 | Some (Json.Array items) ->
                     List.filter_map
                       (function Json.String s -> Some s | _ -> None)
                       items
                 | _ -> [])
            in
            let merged =
              List.fold_left
                (fun acc item ->
                  if List.mem item acc then acc else acc @ [ item ])
                [] (current @ origins)
            in
            begin
              Kv.set ctx.db wellknown_sources_key
                (Json.Array
                   (List.map (fun s -> Json.String s) merged));
              Ok ()
            end
      | _ ->
          (* Not a JSON object: the original logs a warning and skips. *)
          Ok ())


let detect_media_type bytes = Mime.detect_media_type bytes
let is_blob_id name =
  let len = String.length name in
  len = 31
  && String.sub name 0 5 = "blob_"
  &&
  let hex i =
    let c = name.[i] in
    (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')
  in
  let alnum i =
    let c = name.[i] in
    (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
  in
  List.for_all hex (List.init 12 (fun i -> 5 + i))
  && List.for_all alnum (List.init 14 (fun i -> 17 + i))

(* The 78 known migration ids, migration.gen.ts order.
   Bodies deleted phase 177: apply is a no-op and legacy
   files are imported read-only, never replayed. *)
type migration = { id : string }

let all =
  [
    { id = "20260127222353_familiar_lady_ursula" };
    { id = "20260211171708_add_project_commands" };
    { id = "20260213144116_wakeful_the_professor" };
    { id = "20260225215848_workspace" };
    { id = "20260227213759_add_session_workspace_id" };
    { id = "20260228203230_blue_harpoon" };
    { id = "20260303231226_add_workspace_fields" };
    { id = "20260309230000_move_org_to_state" };
    { id = "20260312043431_session_message_cursor" };
    { id = "20260323234822_events" };
    { id = "20260410174513_workspace-name" };
    { id = "20260413175956_chief_energizer" };
    { id = "20260423070820_add_icon_url_override" };
    { id = "20260427172553_slow_nightmare" };
    { id = "20260428004200_add_session_path" };
    { id = "20260501142318_next_venus" };
    { id = "20260504145000_add_sync_owner" };
    { id = "20260507164347_add_workspace_time" };
    { id = "20260510033149_session_usage" };
    { id = "20260511000411_data_migration_state" };
    { id = "20260511173437_session-metadata" };
    { id = "20260601010001_normalize_storage_paths" };
    { id = "20260601202201_amazing_prowler" };
    { id = "20260602002951_lowly_union_jack" };
    { id = "20260602182828_add_project_directories" };
    { id = "20260603001617_session_message_projection_indexes" };
    { id = "20260603040000_session_message_projection_order" };
    { id = "20260603141458_session_input_inbox" };
    { id = "20260603160727_jittery_ezekiel_stane" };
    { id = "20260604172448_event_sourced_session_input" };
    { id = "20260605003541_add_session_context_snapshot" };
    { id = "20260605042240_add_context_epoch_agent" };
    { id = "20260611035744_credential" };
    { id = "20260611192811_lush_chimera" };
    { id = "20260612174303_project_dir_strategy" };
    { id = "20260622142730_simplify_session_context_epoch" };
    { id = "20260622170816_reset_v2_session_state" };
    { id = "20260622202450_simplify_session_input" };
    { id = "20260804233008_loose_psylocke" };
    { id = "20260805200742_import_legacy_credentials" };
    { id = "20260808023530_workspace_domain" };
    { id = "20260811161259_execution_claim_attempts" };
    { id = "20260812181746_session_inbox" };
    { id = "20260812213948_worktree" };
    { id = "20260819222447_session_viewed_state" };
    { id = "20260823191254_nullable_workspace_binding" };
    { id = "20260910120000_clear_v1_session_permission" };
    { id = "20260923013825_project_time_active" };
    { id = "20261007190000_azure_cli_external_credential" };
    { id = "20261010180456_project_time_archived" };
    { id = "20261024002554_session_allowance" };
    { id = "20261024175301_drop_session_allowance" };
    { id = "20261025123711_blob" };
    { id = "20261025154125_drop_session_pending" };
    { id = "20261026223005_schedule" };
    { id = "20261029002625_session_part" };
    { id = "20261029073502_session_time_busy" };
    { id = "20261029165540_schedule_checks" };
    { id = "20261030054400_job" };
    { id = "20261116043204_automation" };
    { id = "20261116181958_automation_event_position" };
    { id = "20261116213417_automation_active_index" };
    { id = "20261119211416_machine" };
    { id = "20261120004954_machine-key" };
    { id = "20261123115523_space" };
    { id = "20261125001949_artifact" };
    { id = "20261125002931_artifact-provider" };
    { id = "20261130201611_blob_catalog" };
    { id = "20261201211559_inbox_wake_on_restart" };
    { id = "20261202041631_blob_hash" };
    { id = "20261202051500_blob_hash_cleanup" };
    { id = "20261203211648_session_parent_time_updated" };
    { id = "20261206024613_codemode_repl" };
    { id = "20261206082423_codemode_repl_metadata" };
    { id = "20261209143635_add_env_secret" };
    { id = "20261209191917_session_media_blobs" };
    { id = "20261210063519_automation_timeout" };
    { id = "20261211112203_session_asset" };
  ]

let ids = List.map (fun migration -> migration.id) all

(* Phase 175: duck is the only backend and its schema is
   current by construction, so there is no migration
   replay left to run: [apply] is a no-op returning no
   applied ids.  The registry above stays as the record
   of the 78 known migrations (Store_wiring reports them
   completed and probes a legacy file's journal for
   unknown ids); legacy sqlite files are imported
   read-only by Sqlite_store.open_store, never upgraded
   in place. *)
let apply ?data_dir:_ _db = Ok []
