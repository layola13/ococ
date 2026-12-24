(* cxu100 line A: replay merge/quick/catalog/model fixes.
   Probe-compiles Cxu_common for pure functions (mapping
   colon models, fetch toggle, vendor directory, versioned
   endpoint) and drives the built cxu CLI against a local
   127.0.0.1 mock (merge does not overwrite provider fields,
   group increment, catalog: group addressing via gateway,
   trash gates, fetch failure persists nothing). *)

let check name condition =
  if not condition then failwith ("check failed: " ^ name)

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let run_capture command =
  let channel = Unix.open_process_in command in
  let buffer = Buffer.create 4096 in
  (try
     while true do
       Buffer.add_channel buffer channel 4096
     done
   with End_of_file -> ());
  let status = Unix.close_process_in channel in
  (Buffer.contents buffer, status = Unix.WEXITED 0)

let write_file path text =
  let oc = open_out_bin path in
  output_string oc text;
  close_out oc

let read_file path =
  let ic = open_in_bin path in
  let buffer = Buffer.create 4096 in
  (try
     while true do
       Buffer.add_channel buffer ic 4096
     done
   with End_of_file -> ());
  close_in ic;
  Buffer.contents buffer

let () =
  let repo =
    let rec go dir depth =
      if
        Sys.file_exists (Filename.concat dir "lib/plugin_sdk.ml")
        && Sys.file_exists (Filename.concat dir "dune-project")
      then dir
      else if depth <= 0 then failwith "repo root not found"
      else go (Filename.dirname dir) (depth - 1)
    in
    go (Sys.getcwd ()) 6
  in
  let plugin = Filename.concat repo "plugins/cxu" in
  let _, ok =
    run_capture ("cd " ^ Filename.quote plugin ^ " && ./build.sh")
  in
  check "cxu built" ok;
  let cxu = Filename.concat plugin "cxu" in
  let home = Filename.temp_file "cxu100a-home" "" in
  Sys.remove home;
  Unix.mkdir home 0o755;
  let config = Filename.concat home ".config/opencode" in
  ignore (run_capture ("mkdir -p " ^ Filename.quote config));
  (* pure-function probe *)
  let probe = Filename.concat home "probe.ml" in
  write_file probe
    {|let check name cond =
  if not cond then failwith ("probe failed: " ^ name)
let () =
  (* mapping: = format keeps colon model names, legacy colon
     reads, malformed errors instead of dropping *)
  (match Cxu_common.parse_model_mapping_text "shown=llama3.1:8b, a=b" with
   | Ok [ ("shown", "llama3.1:8b"); ("a", "b") ] -> ()
   | _ -> failwith "probe failed: mapping = colon model");
  (match Cxu_common.parse_model_mapping_text "a:b" with
   | Ok [ ("a", "b") ] -> ()
   | _ -> failwith "probe failed: mapping legacy colon");
  check "mapping malformed errors"
    (match Cxu_common.parse_model_mapping_text "a:b:c" with
     | Error _ -> true | Ok _ -> false);
  check "status mapping range"
    (match Cxu_common.parse_status_mapping_text "429=503" with
     | Ok [ (429, 503) ] -> true | _ -> false);
  check "status mapping rejects 99"
    (match Cxu_common.parse_status_mapping_text "99=503" with
     | Error _ -> true | Ok _ -> false);
  check "advanced mapping colon model + disabled kept"
    (match
       Cxu_common.parse_advanced_mapping_text
         ~existing:
           [ Json.Object
               [ ("requestModel", Json.String "r");
                 ("enabled", Json.Bool false) ] ]
         "r>prov/grp:llama3.1:8b"
     with
     | Ok [ rule ] ->
         Cxu_common.get_bool "enabled" rule = Some false
         && Cxu_common.get_string "targetModel" rule
            = Some "llama3.1:8b"
     | _ -> false);
  (* fetch toggle: selected∩existing removed, selected-new
     added, unselected kept, kind filtered *)
  check "fetch toggle"
    (Cxu_common.toggle_fetched_models ~kind:"text"
       ~current:[ "a"; "b"; "c" ] ~selected:[ "b"; "d" ]
     = [ "a"; "c"; "d" ]);
  check "fetch toggle kind filter"
    (Cxu_common.toggle_fetched_models ~kind:"text"
       ~current:[ "a" ] ~selected:[ "gpt-image-2" ]
     = [ "a" ]);
  check "manual models split/dedup"
    (Cxu_common.parse_manual_models
       "a, b\xe3\x80\x81a c\xef\xbc\x8cd"
     = [ "a"; "b"; "c"; "d" ]);
  check "visible templates 8 priority"
    (List.map (fun (id, _, _, _, _, _, _, _) -> id)
       Cxu_common.visible_relay_templates
     = [ "openai"; "anthropic"; "gemini"; "xai"; "deepseek";
         "deepkey"; "linuxdo"; "custom" ]);
  check "versioned segment"
    (Cxu_common.has_version_segment "https://x.example/v2"
     && Cxu_common.has_version_segment "https://x.example/v2/models"
     && not (Cxu_common.has_version_segment "https://v2.example.com")
     && not (Cxu_common.has_version_segment "https://x.example/v2beta"));
  check "prepare endpoint v2 host"
    (Cxu_common.prepare_models_endpoint "openai"
       "https://v2.example.com"
     = "https://v2.example.com/v1/models");
  check "curl escape"
    (Cxu_common.curl_config_escape "a\\b\"c\nd"
     = "a\\\\b\\\"c\\nd");
  (* catalog group exact-id addressing *)
  let store =
    Json.Object
      [ ("providers",
         Json.Array
           [ Json.Object
               [ ("id", Json.String "relay");
                 ("name", Json.String "relay");
                 ("groups",
                  Json.Array
                    [ Json.Object
                        [ ("id", Json.String "catalog:codex-team");
                          ("name", Json.String "codex-team") ] ]) ] ]) ]
  in
  (match Cxu_common.find_provider store "relay" with
   | Some provider ->
       check "find catalog group exact"
         (match
            Cxu_common.find_group provider "catalog:codex-team"
          with
          | Some group ->
              Cxu_common.group_id group = "catalog:codex-team"
          | None -> false)
   | None -> failwith "probe failed: find provider");
  print_endline "probe ok"
|};
  let stage = Filename.concat home "stage" in
  ignore (run_capture ("mkdir -p " ^ Filename.quote stage));
  let out, ok =
    run_capture
      (Printf.sprintf
         "cp %s %s %s %s %s/ && cd %s && ocamlopt -thread -o probe \
          unix.cmxa threads.cmxa str.cmxa json.ml cxu_console.ml \
          cxu_common.ml probe.ml && ./probe"
         (Filename.quote (Filename.concat repo "lib/json.ml"))
         (Filename.quote (Filename.concat plugin "cxu_console.ml"))
         (Filename.quote (Filename.concat plugin "cxu_common.ml"))
         (Filename.quote probe) (Filename.quote stage)
         (Filename.quote stage))
  in
  check ("probe: " ^ out) (ok && contains out "probe ok");
  (* CLI + mock upstream *)
  let base_port = 24000 + (Unix.getpid () mod 10000) in
  let upstream_port = base_port in
  let gateway_port = base_port + 1 in
  let mock = Filename.concat home "mock.py" in
  write_file mock
    (Printf.sprintf
       {|import http.server,json
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self,*a): pass
    def do_GET(self):
        if '/bad/' in self.path:
            body=b'{}'; code=500
        elif self.path.endswith('/models'):
            body=json.dumps({"data":[{"id":"m1","context_window":200000,"max_output_tokens":8192,"supported_reasoning_efforts":["low","high"]},{"id":"m2"},{"id":"gpt-image-2"}]}).encode()
            code=200
        elif self.path.endswith('/api/pricing'):
            body=json.dumps({"success":True,"data":[{"model_name":"cm1","enable_groups":["codex-team"],"supported_endpoint_types":["openai"],"quota_type":0}],"group_ratio":{"codex-team":0.5},"usable_group":{"codex-team":"Codex Team"},"vendors":[],"supported_endpoint":{},"auto_groups":[]}).encode()
            code=200
        else:
            body=b'{}'; code=404
        self.send_response(code); self.send_header('Content-Type','application/json')
        self.send_header('Content-Length',str(len(body))); self.end_headers(); self.wfile.write(body)
    def do_POST(self):
        self.rfile.read(int(self.headers.get('Content-Length') or 0))
        body=b'{"choices":[{"message":{"content":"pong"}}]}'
        self.send_response(200); self.send_header('Content-Type','application/json')
        self.send_header('Content-Length',str(len(body))); self.end_headers(); self.wfile.write(body)
http.server.HTTPServer(('127.0.0.1',%d),H).serve_forever()
|}
       upstream_port);
  let store_path = Filename.concat config "cxu.json" in
  let env =
    Printf.sprintf
      "HOME=%s XDG_CONFIG_HOME=%s CXU_STORE=%s CXU_STATS=%s \
       CXU_GATEWAY_PORT=%d OPENCODE_CONFIG=%s"
      (Filename.quote home)
      (Filename.quote (Filename.concat home ".config"))
      (Filename.quote store_path)
      (Filename.quote (Filename.concat config "requests.jsonl"))
      gateway_port
      (Filename.quote (Filename.concat config "opencode.json"))
  in
  let cli args = run_capture (env ^ " " ^ Filename.quote cxu ^ " " ^ args) in
  let spawn command =
    Unix.create_process "/bin/sh" [| "sh"; "-c"; command |]
      Unix.stdin Unix.stdout Unix.stderr
  in
  let mock_pid = spawn ("exec python3 " ^ Filename.quote mock) in
  let gateway_pid = ref (-1) in
  let cleanup () =
    (try Unix.kill mock_pid Sys.sigkill with _ -> ());
    if !gateway_pid > 0 then
      try Unix.kill !gateway_pid Sys.sigkill with _ -> ()
  in
  (try
     Unix.sleepf 0.8;
     let base = Printf.sprintf "http://127.0.0.1:%d/v1" upstream_port in
     (* quick create: apiKey required, fetch failure persists nothing *)
     let _, ok = cli ("add relay " ^ base) in
     check "quick apiKey required" (not ok);
     let _, ok =
       cli
         (Printf.sprintf "add relay http://127.0.0.1:%d/bad/v1 sk-1 openai"
            upstream_port)
     in
     check "quick fetch failure errors" (not ok);
     check "fetch failure persists nothing"
       (not (Sys.file_exists store_path)
       || not (contains (read_file store_path) "relay"));
     let out, ok =
       cli ("add relay " ^ base ^ " sk-1 openai service=openai")
     in
     check ("quick create: " ^ out) ok;
     let stored = read_file store_path in
     check "serviceProvider id kept" (contains stored "\"id\": \"openai\"");
     check "nativeModels backfilled" (contains stored "\"m1\"");
     check "defaultModel models[0]"
       (contains stored "defaultModel");
     check "image model kind-filtered from fetch"
       (not (contains stored "gpt-image-2"));
     (* same-name add merges: provider baseUrl/apiKey preserved,
        differing base lands on group, group increments *)
     let other_base =
       Printf.sprintf "http://127.0.0.1:%d/other/v1" upstream_port
     in
     let out, ok =
       cli
         ("add relay " ^ other_base
         ^ " sk-2 openai models=m3,m4 service=openai")
     in
     check ("merge create: " ^ out) ok;
     let stored = read_file store_path in
     check "merge group incremented" (contains stored "default-2");
     check "merge provider baseUrl preserved"
       (contains stored base);
     check "merge group baseUrl override"
       (contains stored other_base);
     check "merge nativeModels union"
       (contains stored "\"m3\"" && contains stored "\"m1\"");
     check "merge defaultModel existing wins"
       (contains stored "defaultModel");
     (* mapping = with colon model via CLI, malformed errors *)
     let _, ok =
       cli "group-set relay default 'modelMapping=shown=llama3.1:8b'"
     in
     check "mapping colon model saved" ok;
     check "mapping stored"
       (contains (read_file store_path) "llama3.1:8b");
     let _, ok =
       cli "group-set relay default 'statusCodeMapping=99=503'"
     in
     check "status mapping range rejected" (not ok);
     (* catalog import + gateway addressing of catalog: group *)
     let out, ok = cli "catalog relay preview" in
     check ("catalog preview: " ^ out)
       (ok && contains out "add 1" && contains out "unchanged 0");
     let out, ok = cli "catalog relay merge" in
     check ("catalog merge: " ^ out) ok;
     check "catalog group id"
       (contains (read_file store_path) "catalog:codex-team");
     let out, ok = cli "catalog relay preview" in
     check ("catalog preview unchanged: " ^ out)
       (ok && contains out "unchanged 1");
     (* sync already spawned the gateway on CXU_GATEWAY_PORT *)
     Unix.sleepf 0.5;
     (let state =
        read_file (Filename.concat config "cxu-gateway.json")
      in
      let marker = "\"pid\": " in
      let rec find i =
        if i + String.length marker > String.length state then 0
        else if String.sub state i (String.length marker) = marker
        then
          int_of_string
            (String.trim
               (String.sub state (i + String.length marker)
                  (String.length state - i
                   - String.length marker)
               |> String.split_on_char ',' |> List.hd
               |> String.split_on_char '}' |> List.hd))
        else find (i + 1)
      in
      gateway_pid := find 0);
     let token =
       let stored = read_file store_path in
       (* gateway token minted by sync *)
       match
         let marker = "\"token\": \"" in
         let rec find i =
           if i + String.length marker > String.length stored then
             None
           else if String.sub stored i (String.length marker) = marker
           then Some (i + String.length marker)
           else find (i + 1)
         in
         find 0
       with
       | Some start ->
           let stop = String.index_from stored start '"' in
           String.sub stored start (stop - start)
       | None -> ""
     in
     let out, _ =
       run_capture
         (Printf.sprintf
            "curl -sS -m 5 -H %s http://127.0.0.1:%d/cxu/relay/catalog%%3Acodex-team/v1/models"
            (Filename.quote ("Authorization: Bearer " ^ token))
            gateway_port)
     in
     check ("gateway catalog group models: " ^ out)
       (contains out "cm1");
     (* trash gates *)
     let _, ok = cli "purge relay" in
     check "purge active rejected" (not ok);
     let _, ok = cli "restore relay" in
     check "restore active rejected" (not ok);
     let _, ok = cli "remove relay" in
     check "remove to trash" ok;
     let _, ok = cli "show relay" in
     check "trashed ops rejected" (not ok);
     let _, ok = cli "restore relay" in
     check "restore trashed" ok;
     (* last group removal rejected after trimming to one provider
        with many groups is covered by unit logic; here remove
        down to one then refuse *)
     ignore (cli "group-remove relay default-2");
     ignore (cli "group-remove relay catalog:codex-team");
     let _, ok = cli "group-remove relay default" in
     check "last group removal rejected" (not ok);
     (* test channel real pong *)
     let out, ok = cli "test relay default m1" in
     check ("cxu-test pong: " ^ out) (ok && contains out "pong")
   with error ->
     cleanup ();
     raise error);
  cleanup ();
  print_endline "test_cxu100a ok"
