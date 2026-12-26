(* cxu relay export: /cxu-relay-<cli> on|off|status for
   every CLI the original cxu supports (codex claude
   codebuddy agy pi meta grok mini cline command-code
   copilot kilo kiro auggie; opencode is /cxu-replay
   itself). on writes the CLI config pointing at
   /api/relay-gateway/<provider>/<group> with a .bak of the
   original, off restores it byte-for-byte, unrelated
   fields survive, preview masks the gateway token. *)

let check name condition =
  if not condition then failwith ("check failed: " ^ name)

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let run_capture command =
  let channel = Unix.open_process_in (command ^ " 2>&1") in
  let buffer = Buffer.create 4096 in
  (try
     while true do
       Buffer.add_channel buffer channel 4096
     done
   with End_of_file -> ());
  let status = Unix.close_process_in channel in
  (Buffer.contents buffer, status = Unix.WEXITED 0)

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

let write_file path text =
  let oc = open_out_bin path in
  output_string oc text;
  close_out oc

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
  let tui = read_file (Filename.concat plugin "tui.ml") in
  check "per-client slash commands"
    (contains tui "cxu-relay-" && contains tui "relay_client_commands");
  let panels = read_file (Filename.concat plugin "cxu_panels.ml") in
  check "panel Export to client row"
    (contains panels "Export to client");
  check "info-bar relay icons" (contains panels "relay_indicator");
  let common = read_file (Filename.concat plugin "cxu_common.ml") in
  List.iter
    (fun id ->
      check ("client " ^ id) (contains common ("\"" ^ id ^ "\"")))
    [ "codex"; "claude"; "codebuddy"; "agy"; "pi"; "meta";
      "grok"; "mini"; "cline"; "command-code"; "copilot";
      "kilo"; "kiro"; "auggie" ];
  check "external gateway route"
    (contains common "\"api\" :: \"relay-gateway\"");
  let _, ok =
    run_capture ("cd " ^ Filename.quote plugin ^ " && ./build.sh")
  in
  check "cxu built" ok;
  let cxu = Filename.concat plugin "cxu" in
  let home = Filename.temp_file "cxu-export-home" "" in
  Sys.remove home;
  Unix.mkdir home 0o755;
  ignore
    (run_capture
       ("mkdir -p " ^ Filename.quote (home ^ "/.codex") ^ " "
       ^ Filename.quote (home ^ "/.claude")));
  let codex_orig =
    "model = \"gpt-orig\"\n\n[mcp_servers.keep]\ncommand = \"keepme\"\n"
  in
  let claude_orig =
    "{\"theme\":\"dark\",\"env\":{\"KEEP\":\"1\"}}\n"
  in
  write_file (home ^ "/.codex/config.toml") codex_orig;
  write_file (home ^ "/.claude/settings.json") claude_orig;
  let run args =
    run_capture
      ("HOME=" ^ Filename.quote home ^ " XDG_CONFIG_HOME="
      ^ Filename.quote (home ^ "/.config") ^ " "
      ^ Filename.quote cxu ^ " " ^ args)
  in
  let out, ok =
    run "add mock http://127.0.0.1:9/v1 sk-test123 openai models=m1"
  in
  check ("add: " ^ out) ok;
  let _, ok = run "use mock default m1" in
  check "use" ok;
  let out, ok = run "relay-client codex preview" in
  check ("preview: " ^ out) ok;
  check "preview gateway base"
    (contains out "/api/relay-gateway/mock/default");
  check "preview path" (contains out ".codex/config.toml");
  check "preview token masked"
    (contains out "…");
  let out, ok = run "relay-client codex on" in
  check ("codex on: " ^ out) ok;
  let codex = read_file (home ^ "/.codex/config.toml") in
  check "codex base_url"
    (contains codex "/api/relay-gateway/mock/default/v1");
  check "codex wire responses"
    (contains codex "wire_api = \"responses\"");
  check "codex unrelated kept" (contains codex "keepme");
  check "codex backup"
    (read_file (home ^ "/.codex/config.toml.bak") = codex_orig);
  let out, ok = run "relay-client claude on" in
  check ("claude on: " ^ out) ok;
  let claude = read_file (home ^ "/.claude/settings.json") in
  check "claude env base"
    (contains claude "ANTHROPIC_BASE_URL"
    && contains claude "/api/relay-gateway/mock/default");
  check "claude unrelated kept"
    (contains claude "\"KEEP\"" && contains claude "\"dark\"");
  let out, ok = run "relay-client codex status" in
  check ("status: " ^ out) ok;
  check "status on" (contains out "on: mock/default");
  let state =
    read_file (home ^ "/.config/opencode/cxu-relay-clients.json")
  in
  check "state for icons"
    (contains state "\"codex\"" && contains state "\"claude\"");
  (* second on must not overwrite the original backup *)
  let _, ok = run "relay-client codex on" in
  check "codex on again" ok;
  check "backup still original"
    (read_file (home ^ "/.codex/config.toml.bak") = codex_orig);
  let _, ok = run "relay-client codex off" in
  check "codex off" ok;
  check "codex restored"
    (read_file (home ^ "/.codex/config.toml") = codex_orig);
  let _, ok = run "relay-client claude off" in
  check "claude off" ok;
  check "claude restored"
    (read_file (home ^ "/.claude/settings.json") = claude_orig);
  (* env client: agy *)
  let out, ok = run "relay-client agy on" in
  check ("agy on: " ^ out) ok;
  let agy =
    read_file (home ^ "/.config/opencode/cxu-export/agy.env")
  in
  check "agy env"
    (contains agy "AGY_LLM_GATEWAY_URL"
    && contains agy "/api/relay-gateway/mock/default/v1");
  let _, ok = run "relay-client agy off" in
  check "agy off" ok;
  check "agy env removed"
    (not
       (Sys.file_exists
          (home ^ "/.config/opencode/cxu-export/agy.env")));
  (* setall: one shot over all 14, opencode excluded *)
  let out, ok = run "relay-client setall status" in
  check ("setall status: " ^ out) ok;
  check "setall status table"
    (contains out "0/14 on" && contains out "auggie"
    && contains out "opencode excluded");
  let out, ok = run "relay-client setall on" in
  check ("setall on: " ^ out) ok;
  check "setall on summary" (contains out "14 ok, 0 skipped, 0 failed");
  let out, ok = run "relay-client setall status" in
  check "setall all on" (ok && contains out "14/14 on");
  let out, ok = run "relay-client setall off" in
  check ("setall off: " ^ out) ok;
  check "setall off summary" (contains out "14 ok");
  let out, ok = run "relay-client setall off" in
  check "setall off skipped"
    (ok && contains out "0 ok, 14 skipped, 0 failed");
  (* kiro/auggie adapters: env points at gateway routes *)
  let out, ok = run "relay-client kiro on" in
  check ("kiro on: " ^ out) ok;
  let kiro =
    read_file (home ^ "/.config/opencode/cxu-export/kiro.env")
  in
  check "kiro env endpoint"
    (contains kiro "KIRO_KAS_ENDPOINT"
    && contains kiro "/api/relay-gateway/mock/default/kiro"
    && contains kiro "KIRO_API_KEY"
    && not (contains kiro "LIMITATION"));
  let out, ok = run "relay-client auggie on" in
  check ("auggie on: " ^ out) ok;
  let auggie =
    read_file (home ^ "/.config/opencode/cxu-export/auggie.env")
  in
  check "auggie env endpoint"
    (contains auggie "AUGMENT_API_URL"
    && contains auggie "/api/relay-gateway/mock/default/auggie"
    && contains auggie "AUGMENT_SESSION_AUTH"
    && contains auggie "tenantURL"
    && not (contains auggie "LIMITATION"));
  check "adapter routes in common"
    (contains common "handle_kiro_adapter"
    && contains common "handle_auggie_adapter"
    && contains common "aws_event_frame");
  let _, ok = run "relay-client kiro off" in
  check "kiro off" ok;
  let _, ok = run "relay-client auggie off" in
  check "auggie off" ok;
  let _, ok = run "gateway stop" in
  check "gateway stop" ok;
  print_endline "test_cxu_relay_export ok"
