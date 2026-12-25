open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("test_config_hot_reload: " ^ name)

let write path text =
  let channel = open_out_bin path in
  output_string channel text;
  close_out channel

(* Config hot reload regression: editing an existing global
   opencode.json (what cxu sync does) must change the watcher
   snapshot. The walk once bound its else to the inner
   ignored-directory check, so regular files never entered the
   snapshot and the edit was invisible until restart. *)
let () =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "ococ-hot-reload-%d" (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error (Unix.EEXIST, _, _) -> ());
  let config_path = Filename.concat dir "opencode.json" in
  write config_path {|{"model":"opencode/iceman-free"}|};
  let sources : Config_discovery.sources =
    {
      system = None;
      global = Some dir;
      explicit = None;
      direct = [];
      project = [];
      claude = [];
      agents = [];
    }
  in
  let before = Config_watch.snapshot sources in
  check "snapshot includes existing config file"
    (List.exists (fun (path, _, size) -> path = config_path && size > 0) before);
  check "unchanged before edit" (Config_watch.unchanged before);
  (* Simulated cxu sync: same file, new cxu-* provider entry. *)
  write config_path
    {|{"model":"opencode/iceman-free","provider":{"cxu-myrelay-default":{"npm":"@ai-sdk/openai-compatible","name":"MyRelay / default","options":{"baseURL":"http://127.0.0.1:9/v1","apiKey":"test-key"},"models":{"relay-model-x":{"name":"relay-model-x","limit":{"context":100000}}}}}}|};
  check "edit detected" (not (Config_watch.unchanged before));
  let after = Config_watch.snapshot sources in
  check "snapshot changed" (after <> before);
  check "unchanged after edit" (Config_watch.unchanged after);
  (* Reload path: the reloaded document's provider reaches the
     catalog /model reads. *)
  let entry, diagnostics, _ =
    Config_load.load_file ~home:dir config_path
  in
  check "no diagnostics" (diagnostics = []);
  let info =
    match entry with
    | Some (Config_load.Document { info; _ }) -> info
    | _ -> failwith "test_config_hot_reload: document entry"
  in
  let catalog, _ = Models_catalog.apply_config [] info in
  check "catalog has cxu provider"
    (List.exists
       (fun (snap : Models_catalog.snapshot) ->
         snap.provider.id = "cxu-myrelay-default"
         && List.exists
              (fun (model : Models_catalog.model_info) ->
                model.id = "relay-model-x")
              snap.models)
       catalog);
  (* Deleting the entry is likewise observable. *)
  write config_path {|{"model":"opencode/iceman-free"}|};
  check "delete detected" (not (Config_watch.unchanged after));
  (* Malformed JSON yields the rejected-document diagnostic the
     reload uses to keep the previous catalog. *)
  write config_path "{bad json!!";
  let entry, diagnostics, _ =
    Config_load.load_file ~home:dir config_path
  in
  check "malformed has no entry" (entry = None);
  check "malformed diagnostic"
    (List.exists
       (fun (item : Config_load.sourced_diagnostic) ->
         item.diagnostic.Config.kind = Config.Invalid
         && item.diagnostic.Config.path = [ "$" ])
       diagnostics);
  Sys.remove config_path;
  Unix.rmdir dir;
  print_endline "test_config_hot_reload ok"
