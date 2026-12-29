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
      ^ Filename.quote (home ^ "/.config")
      ^ " SHELL=/bin/bash " ^ Filename.quote cxu ^ " " ^ args)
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
    (contains out "/api/relay-gateway/@current/@current");
  check "preview path" (contains out ".codex/config.toml");
  check "preview token masked"
    (contains out "…");
  let out, ok = run "relay-client codex on" in
  check ("codex on: " ^ out) ok;
  let codex = read_file (home ^ "/.codex/config.toml") in
  check "codex base_url"
    (contains codex "/api/relay-gateway/@current/@current/v1");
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
    && contains claude "/api/relay-gateway/@current/@current");
  (* non-claude-* relay model: real context env so Claude
     Code does not warn isn't-recognized / assume a window *)
  check "claude max context env"
    (contains claude "CLAUDE_CODE_MAX_CONTEXT_TOKENS"
    && contains claude "272000");
  let wrapper =
    read_file
      (home ^ "/.config/opencode/cxu-export/claude-launch")
  in
  check "claude launcher max context env"
    (contains wrapper "CLAUDE_CODE_MAX_CONTEXT_TOKENS='272000'");
  let out, ok = run "relay-current-env claude" in
  check ("relay-current-env claude: " ^ out) ok;
  check "claude follow max context env"
    (contains out "CLAUDE_CODE_MAX_CONTEXT_TOKENS='272000'");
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
  check "off removes config backups"
    (not (Sys.file_exists (home ^ "/.codex/config.toml.bak"))
     && not
          (Sys.file_exists (home ^ "/.claude/settings.json.bak")));
  (* env client: agy gateway mode (original cxu): four env
     vars + launcher + shell alias, so a new shell's bare
     agy authenticates via the gateway instead of Google
     OAuth / eligibility login *)
  let bashrc_orig = "# user bashrc\nexport KEEP_ME=1\n" in
  write_file (home ^ "/.bashrc") bashrc_orig;
  let out, ok = run "relay-client agy preview" in
  check ("agy preview: " ^ out)
    (ok && contains out "AGY_LLM_GATEWAY_MODELS"
     && contains out "agy-launch" && contains out "--model");
  let out, ok = run "relay-client agy on" in
  check ("agy on: " ^ out)
    (ok && contains out "agy-launch" && contains out "--model"
     && contains out "launcher function");
  let agy =
    read_file (home ^ "/.config/opencode/cxu-export/agy.env")
  in
  check "agy env four vars (original)"
    (contains agy "AGY_LLM_GATEWAY_URL"
    && contains agy "/api/relay-gateway/@current/@current/v1"
    && contains agy "AGY_LLM_GATEWAY_API_KEY"
    && contains agy "AGY_LLM_GATEWAY_WIRE_PROTOCOL='openai'"
    && contains agy "AGY_LLM_GATEWAY_MODELS='m1,gemini-3-pro-high"
    && contains agy "gemini-2.5-flash-lite"
    && contains agy "AGY_LLM_GATEWAY_TIER_PRO='m1'"
    && contains agy "AGY_LLM_GATEWAY_TIER_FLASH='m1'"
    && contains agy "AGY_LLM_GATEWAY_TIER_FLASH_LITE='m1'"
    && contains agy "AGY_LLM_GATEWAY_EXTRA_MODELS=''"
    && contains agy
         "unset CLOUD_CODE_URL GOOGLE_GEMINI_BASE_URL GEMINI_API_KEY"
    && not (contains agy "sk-test123"));
  let wrapper = home ^ "/.config/opencode/cxu-export/agy-launch" in
  check "agy launcher executable"
    (Sys.file_exists wrapper
    && (Unix.stat wrapper).Unix.st_perm land 0o100 <> 0);
  let bashrc = read_file (home ^ "/.bashrc") in
  check "agy launcher function in profile, user content kept"
    (contains bashrc "KEEP_ME" && contains bashrc "agy() {"
     && contains bashrc "command agy"
     && contains bashrc "cxu-relay-agy");
  check "profile backup is original"
    (read_file (home ^ "/.bashrc.cxu-bak") = bashrc_orig);
  (* second on must not back up our own alias block *)
  let _, ok = run "relay-client agy on" in
  check "agy on again" ok;
  check "profile backup still original"
    (read_file (home ^ "/.bashrc.cxu-bak") = bashrc_orig);
  (* fake agy through the launcher: env four vars, --model
     injected, conflicts cleared, gateway /v1/models *)
  let fake_bin = home ^ "/fakebin" in
  ignore (run_capture ("mkdir -p " ^ Filename.quote fake_bin));
  write_file (fake_bin ^ "/agy")
    "#!/bin/sh\necho \"ARGS: $*\"\necho \"WIRE=$AGY_LLM_GATEWAY_WIRE_PROTOCOL MODELS=$AGY_LLM_GATEWAY_MODELS CLOUD=${CLOUD_CODE_URL:-unset}\"\ncurl -s -H \"Authorization: Bearer $AGY_LLM_GATEWAY_API_KEY\" \"$AGY_LLM_GATEWAY_URL/models\"\n";
  Unix.chmod (fake_bin ^ "/agy") 0o755;
  let out, ok =
    run_capture
      ("HOME=" ^ Filename.quote home ^ " PATH="
      ^ Filename.quote fake_bin
      ^ ":$PATH CLOUD_CODE_URL=http://stale.example AGY_LLM_GATEWAY_MODELS=stale "
      ^ Filename.quote wrapper ^ " hello")
  in
  check ("agy launcher run: " ^ out)
    (ok && contains out "ARGS: --model m1 hello"
     && contains out "WIRE=openai MODELS=m1,gemini-3-pro-high"
     && contains out "CLOUD=unset"
     && contains out "\"id\":\"m1\""
     && contains out "\"maxMessageTokens\":272000");
  let out, ok = run "relay-client agy status" in
  check ("agy status: " ^ out)
    (ok && contains out "launch:" && contains out "models: m1"
     && contains out "alias");
  (* off under bash must also clean a block stranded in
     .zshrc by an earlier on under zsh *)
  write_file (home ^ "/.zshrc")
    "# user zshrc\n# >>> cxu-relay-agy (generated; /cxu-relay-agy off removes) >>>\nagy() { stale; }\n# <<< cxu-relay-agy <<<\n";
  let out, ok = run "relay-client agy off" in
  check ("agy off: " ^ out) ok;
  check "off cleans other profiles too"
    (read_file (home ^ "/.zshrc") = "# user zshrc\n");
  check "off leaves no binding state file"
    (not
       (Sys.file_exists
          (home ^ "/.config/opencode/cxu-relay-clients.json")));
  check "agy env removed"
    (not
       (Sys.file_exists
          (home ^ "/.config/opencode/cxu-export/agy.env")));
  check "agy launcher removed" (not (Sys.file_exists wrapper));
  check "profile restored byte-for-byte"
    (read_file (home ^ "/.bashrc") = bashrc_orig
    && not (Sys.file_exists (home ^ "/.bashrc.cxu-bak")));
  check "agy off prints current-shell cleanup"
    (contains out "unalias agy"
     && contains out "unset -f agy"
     && contains out "AGY_LLM_GATEWAY_URL"
     && contains out "AGY_LLM_GATEWAY_API_KEY"
     && contains out "AGY_LLM_GATEWAY_WIRE_PROTOCOL"
     && contains out "AGY_LLM_GATEWAY_MODELS"
     && contains out "AGY_LLM_GATEWAY_TIER_PRO"
     && contains out "AGY_LLM_GATEWAY_TIER_FLASH"
     && contains out "AGY_LLM_GATEWAY_TIER_FLASH_LITE"
     && contains out "AGY_LLM_GATEWAY_EXTRA_MODELS"
     && contains out "CLOUD_CODE_URL"
     && contains out "GOOGLE_GEMINI_BASE_URL"
     && contains out "GEMINI_API_KEY");
  (* tier mapping picks by capability class inside the
     group, extra carries the rest; profile function unsets
     every tier var after off *)
  let out, ok =
    run
      "add tiers http://127.0.0.1:9/v1 sk-tiers openai models=base-model,opus-x,flash-y,flash-lite-z,extra-w"
  in
  check ("add tiers: " ^ out) ok;
  let _, ok = run "use tiers default base-model" in
  check "use tiers" ok;
  let out, ok = run "relay-client agy on" in
  check ("agy tiers on: " ^ out) ok;
  let agy =
    read_file (home ^ "/.config/opencode/cxu-export/agy.env")
  in
  check "agy tier env mapped"
    (contains agy "AGY_LLM_GATEWAY_TIER_PRO='opus-x'"
    && contains agy "AGY_LLM_GATEWAY_TIER_FLASH='flash-y'"
    && contains agy
         "AGY_LLM_GATEWAY_TIER_FLASH_LITE='flash-lite-z'"
    && contains agy "AGY_LLM_GATEWAY_EXTRA_MODELS='extra-w'");
  let bashrc = read_file (home ^ "/.bashrc") in
  check "profile function unsets tier vars"
    (contains bashrc "AGY_LLM_GATEWAY_TIER_PRO"
    && contains bashrc "AGY_LLM_GATEWAY_EXTRA_MODELS");
  let out, ok = run "relay-client agy off" in
  check ("agy tiers off: " ^ out) ok;
  check "profile restored after tiers off"
    (read_file (home ^ "/.bashrc") = bashrc_orig);
  let _, ok = run "use mock default m1" in
  check "use mock again" ok;
  (* meta/muse: launcher args + gateway catalog endpoint.
     Mock upstream speaks responses; chat inbound must
     cross-translate instead of 400 *)
  let mock_port = 21000 + (Unix.getpid () mod 10000) in
  write_file (home ^ "/mock.py")
    (Printf.sprintf
       "import http.server,json\nclass H(http.server.BaseHTTPRequestHandler):\n def log_message(self,*a): pass\n def do_POST(self):\n  raw=self.rfile.read(int(self.headers.get('Content-Length') or 0))\n  body=json.dumps({'id':'r1','object':'response','status':'completed','model':'m1','output':[{'type':'message','id':'msg1','role':'assistant','status':'completed','content':[{'type':'output_text','text':'responses-pong','annotations':[]}]}],'usage':{'input_tokens':3,'output_tokens':2,'total_tokens':5}}).encode()\n  self.send_response(200);self.send_header('Content-Type','application/json');self.send_header('Content-Length',str(len(body)));self.end_headers();self.wfile.write(body)\nhttp.server.HTTPServer(('127.0.0.1',%d),H).serve_forever()\n"
       mock_port);
  let mock_pid, _ =
    run_capture
      ("nohup python3 " ^ Filename.quote (home ^ "/mock.py")
      ^ " >/dev/null 2>&1 & echo $!; sleep 1")
  in
  let out, ok =
    run
      (Printf.sprintf
         "add xproto http://127.0.0.1:%d/v1 sk-x openai-response models=m1"
         mock_port)
  in
  check ("add xproto: " ^ out) ok;
  let out, ok = run "relay-client meta on xproto default" in
  check ("meta on: " ^ out)
    (ok && contains out "meta-launch" && contains out "launcher function");
  let meta_env =
    read_file (home ^ "/.config/opencode/cxu-export/meta.env")
  in
  check "meta env launch command"
    (contains meta_env "META_API_KEY"
    && contains meta_env "--provider"
    && contains meta_env "--base-url"
    && contains meta_env "/api/relay-gateway/xproto/default/v1"
    && not (contains meta_env "sk-x"));
  write_file (fake_bin ^ "/muse")
    "#!/bin/sh\necho \"ARGS: $*\"\necho \"METAKEY=${META_API_KEY:+set}\"\n";
  Unix.chmod (fake_bin ^ "/muse") 0o755;
  let out, ok =
    run_capture
      ("HOME=" ^ Filename.quote home ^ " PATH="
      ^ Filename.quote fake_bin ^ ":$PATH "
      ^ Filename.quote
          (home ^ "/.config/opencode/cxu-export/meta-launch"))
  in
  check ("meta launcher run: " ^ out)
    (ok && contains out "--provider meta --model m1 --base-url"
     && contains out "/api/relay-gateway/xproto/default/v1"
     && contains out "METAKEY=set");
  (* muse catalog at origin root + chat->responses xproto,
     through the agy env of the same group *)
  let _, ok = run "relay-client agy on xproto default" in
  check "agy on xproto" ok;
  let out, ok =
    run_capture
      (". "
      ^ Filename.quote
          (home ^ "/.config/opencode/cxu-export/agy.env")
      ^ "; origin=$(echo $AGY_LLM_GATEWAY_URL | sed 's|/api/.*||'); "
      ^ "curl -s $origin/muse-code/models; echo; "
      ^ "curl -s -H \"Authorization: Bearer $AGY_LLM_GATEWAY_API_KEY\" "
      ^ "-H 'Content-Type: application/json' "
      ^ "-d '{\"model\":\"m1\",\"messages\":[{\"role\":\"user\",\"content\":\"ping\"}]}' "
      ^ "$AGY_LLM_GATEWAY_URL/chat/completions")
  in
  check ("muse catalog + xproto chat: " ^ out)
    (ok && contains out "\"owned_by\":\"codex-ultra\""
     && contains out "responses-pong"
     && contains out "chat.completion");
  let _, ok = run "relay-client agy off" in
  check "agy off xproto" ok;
  let _, ok = run "relay-client meta off" in
  check "meta off" ok;
  check "meta launcher removed"
    (not
       (Sys.file_exists
          (home ^ "/.config/opencode/cxu-export/meta-launch")));
  ignore (run_capture ("kill " ^ String.trim mock_pid));
  check "profile restored after meta/agy"
    (read_file (home ^ "/.bashrc") = bashrc_orig);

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
  List.iter
    (fun id ->
      check ("launcher " ^ id)
        (Sys.file_exists
           (home ^ "/.config/opencode/cxu-export/" ^ id
           ^ "-launch")))
    [ "codex"; "claude"; "codebuddy"; "agy"; "pi"; "meta";
      "grok"; "mini"; "cline"; "command-code"; "copilot";
      "kilo"; "kiro"; "auggie" ];
  let bashrc = read_file (home ^ "/.bashrc") in
  check "setall launcher functions in profile"
    (contains bashrc "codex() {" && contains bashrc "muse() {"
     && contains bashrc "kiro-cli() {"
     && contains bashrc "KEEP_ME");
  let out, ok = run "relay-client setall off" in
  check ("setall off: " ^ out) ok;
  check "setall off summary" (contains out "14 ok");
  let out, ok = run "relay-client setall off" in
  check "setall off skipped"
    (ok && contains out "0 ok, 14 skipped, 0 failed");
  check "profile restored after setall off"
    (read_file (home ^ "/.bashrc") = bashrc_orig
    && not (Sys.file_exists (home ^ "/.bashrc.cxu-bak")));
  check "launchers removed after setall off"
    (not
       (Sys.file_exists
          (home ^ "/.config/opencode/cxu-export/codex-launch")));
  (* kiro/auggie adapters: env points at gateway routes *)
  let out, ok = run "relay-client kiro on" in
  check ("kiro on: " ^ out) ok;
  let kiro =
    read_file (home ^ "/.config/opencode/cxu-export/kiro.env")
  in
  check "kiro env endpoint"
    (contains kiro "KIRO_KAS_ENDPOINT"
    && contains kiro "/api/relay-gateway/@current/@current/kiro"
    && contains kiro "KIRO_API_KEY"
    && not (contains kiro "LIMITATION"));
  let out, ok = run "relay-client auggie on" in
  check ("auggie on: " ^ out) ok;
  let auggie =
    read_file (home ^ "/.config/opencode/cxu-export/auggie.env")
  in
  check "auggie env endpoint"
    (contains auggie "AUGMENT_API_URL"
    && contains auggie "/api/relay-gateway/@current/@current/auggie"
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

  (* follow-current binding (user 2026-12-28: relay-agy on
     bound dead to one group, off/on could not switch):
     bare on writes the @current route; switching the cxu
     active group (recent selection) retargets status and
     gateway resolution without off/on; explicit on pins *)
  let out, ok =
    run "add other http://127.0.0.1:9/v1 sk-test456 openai models=m2"
  in
  check ("add other: " ^ out) ok;
  let _, ok = run "relay-client agy on" in
  check "agy follow on" ok;
  let agy =
    read_file (home ^ "/.config/opencode/cxu-export/agy.env")
  in
  check "agy env follow route"
    (contains agy "/api/relay-gateway/@current/@current/v1");
  let out, ok = run "relay-client agy status" in
  check ("agy status follows A: " ^ out)
    (ok && contains out "following cxu active group");
  (* switch active group via recent selection (what /model
     writes), config default still points at mock *)
  ignore
    (run_capture
       ("mkdir -p "
       ^ Filename.quote (home ^ "/.local/state/opencode")));
  write_file
    (home ^ "/.local/state/opencode/model.json")
    "{\"recent\":[{\"providerID\":\"cxu-5-other-default\",\"modelID\":\"m2\"}]}\n";
  let out, ok = run "relay-client agy status" in
  check ("agy status follows B after switch: " ^ out)
    (ok && contains out "other/default model m2");
  (* launcher resolves model env/args at launch time:
     after the switch the same launcher runs m2, not the
     on-time m1 (stale planner model missing from the
     @current catalog broke agy swarm budgeting) *)
  let out, ok =
    run_capture
      ("HOME=" ^ Filename.quote home ^ " PATH="
      ^ Filename.quote fake_bin ^ ":$PATH "
      ^ Filename.quote wrapper ^ " hello")
  in
  check ("agy launcher follows B: " ^ out)
    (ok && contains out "ARGS: --model m2 hello"
     && contains out "MODELS=m2,gemini-3-pro-high");
  (* /cxu-relay-restart: old gateway pid dies, gateway
     restarts, on relays rebind, catalog budget positive *)
  let gateway_state =
    read_file (home ^ "/.config/opencode/cxu-gateway.json")
  in
  let out, ok = run "relay-client restart" in
  check ("relay restart: " ^ out)
    (ok && contains out "gateway: restarted"
     && contains out "rebound:"
     && contains out "other/default"
     && contains out "catalog self-check"
     && contains out "maxInputTokens=256000");
  check "restart replaced gateway process"
    (read_file (home ^ "/.config/opencode/cxu-gateway.json")
     <> gateway_state);
  let _, ok = run "relay-client agy off" in
  check "agy follow off" ok;
  let out, ok = run "relay-client agy on" in
  check ("agy off/on rebinds current B: " ^ out)
    (ok && contains out "other/default");
  let _, ok = run "relay-client agy off" in
  check "agy follow off again" ok;
  let out, ok = run "relay-client agy on mock default" in
  check ("agy explicit pin: " ^ out)
    (ok && contains out "pinned");
  let agy =
    read_file (home ^ "/.config/opencode/cxu-export/agy.env")
  in
  check "agy env pinned route"
    (contains agy "/api/relay-gateway/mock/default/v1");
  let _, ok = run "relay-client agy off" in
  check "agy pin off" ok;

  (* inference scenarios (user 2026-12-26 screenshot:
     anyrouter/codex selected, agy on said no active cxu
     model): recent cxu entry, non-cxu same-name, multi
     group unselected, no relay, no key, unsynced *)
  let state_dir = home ^ "/.local/state/opencode" in
  ignore (run_capture ("mkdir -p " ^ Filename.quote state_dir));
  let write_recent provider_id model_id =
    write_file (state_dir ^ "/model.json")
      (Printf.sprintf
         "{\"recent\":[{\"providerID\":%S,\"modelID\":%S}],\"favorite\":[],\"variant\":{}}"
         provider_id model_id)
  in
  let out, ok =
    run "add anyrouter http://127.0.0.1:9/v1 sk-any openai models=gpt-6.1-sol"
  in
  check ("add anyrouter: " ^ out) ok;
  (* recent cxu entry, config model absent *)
  write_file (home ^ "/.config/opencode/opencode.json") "{}\n";
  write_recent "cxu-9-anyrouter-default" "gpt-6.1-sol";
  let out, ok = run "relay-client agy on" in
  check ("agy recent cxu: " ^ out)
    (ok && contains out "anyrouter/default"
     && contains out "gpt-6.1-sol");
  let _, ok = run "relay-client agy off" in
  check "agy off again" ok;
  (* non-cxu current model, same-named relay *)
  write_recent "anyrouter" "gpt-6.1-sol";
  let out, ok = run "relay-client pi on" in
  check ("pi same-name: " ^ out)
    (ok && contains out "anyrouter/default"
     && contains out "same-named relay");
  let _, ok = run "relay-client pi off" in
  check "pi off" ok;
  (* unselected + multi group: inferred, noted *)
  write_recent "openai" "unknown-model";
  let out, ok = run "relay-client grok on" in
  check ("grok inferred: " ^ out)
    (ok && contains out "inferred relay");
  let _, ok = run "relay-client grok off" in
  check "grok off" ok;
  (* unsynced group: explicit on syncs into config *)
  let config_path = home ^ "/.config/opencode/opencode.json" in
  write_file config_path "{}\n";
  let out, ok = run "relay-client kilo on mock default" in
  check ("kilo unsynced syncs: " ^ out)
    (ok && contains out "synced into /model"
     && contains (read_file config_path) "cxu-4-mock-default");
  let _, ok = run "relay-client kilo off" in
  check "kilo off" ok;
  (* fresh homes: no relay / no key guide, setall single *)
  let fresh_home label =
    let dir = Filename.temp_file label "" in
    Sys.remove dir;
    Unix.mkdir dir 0o755;
    dir
  in
  let run_in dir args =
    run_capture
      ("HOME=" ^ Filename.quote dir ^ " XDG_CONFIG_HOME="
      ^ Filename.quote (dir ^ "/.config") ^ " XDG_STATE_HOME="
      ^ Filename.quote (dir ^ "/.local/state") ^ " "
      ^ Filename.quote cxu ^ " " ^ args)
  in
  let empty_home = fresh_home "cxu-export-empty" in
  let out, ok = run_in empty_home "relay-client agy on" in
  check ("no relay guides: " ^ out)
    ((not ok) && contains out "cxu-guide: no relay yet");
  let out, ok = run_in empty_home "relay-client setall on" in
  check ("setall no relay single guide: " ^ out)
    ((not ok) && contains out "cxu-guide: no relay yet"
     && not (contains out "14 failed"));
  let nokey_home = fresh_home "cxu-export-nokey" in
  ignore
    (run_capture
       ("mkdir -p "
       ^ Filename.quote (nokey_home ^ "/.config/opencode")));
  write_file
    (nokey_home ^ "/.config/opencode/cxu.json")
    "{\"providers\":[{\"id\":\"nokey\",\"name\":\"nokey\",\"baseUrl\":\"http://127.0.0.1:9/v1\",\"apiKey\":\"\",\"groups\":[{\"id\":\"default\",\"status\":\"enabled\",\"keys\":[],\"models\":[\"m1\"]}]}]}\n";
  let out, ok = run_in nokey_home "relay-client claude on" in
  check ("no key guides: " ^ out)
    ((not ok) && contains out "has no key yet");
  let out, ok = run_in nokey_home "relay-client claude on nokey default" in
  check ("explicit no key guides: " ^ out)
    ((not ok) && contains out "has no key yet");
  (* caps propagation: group modelCapabilities reach the
     pi/kilo catalog exports; models without caps keep the
     reference defaults, never zero *)
  let caps_home = fresh_home "cxu-export-caps" in
  ignore
    (run_capture
       ("mkdir -p "
       ^ Filename.quote (caps_home ^ "/.config/opencode")));
  write_file
    (caps_home ^ "/.config/opencode/cxu.json")
    "{\"providers\":[{\"id\":\"caps\",\"name\":\"caps\",\"baseUrl\":\"http://127.0.0.1:9/v1\",\"apiKey\":\"sk-caps\",\"groups\":[{\"id\":\"default\",\"status\":\"enabled\",\"keys\":[\"sk-caps\"],\"models\":[\"m1\",\"m2\"],\"modelCapabilities\":{\"m1\":{\"contextWindow\":200000,\"maxOutputTokens\":64000}}}]}]}\n";
  let out, ok = run_in caps_home "relay-client pi on caps default" in
  check ("pi caps on: " ^ out) ok;
  let pi_models =
    read_file (caps_home ^ "/.pi/agent/models.json")
  in
  check "pi caps propagated"
    (contains pi_models "\"contextWindow\": 200000"
    && contains pi_models "\"maxTokens\": 64000");
  check "pi defaults for unknown model"
    (contains pi_models "\"contextWindow\": 128000"
    && contains pi_models "\"maxTokens\": 32768");
  let out, ok =
    run_in caps_home "relay-client kilo on caps default"
  in
  check ("kilo caps on: " ^ out) ok;
  let kilo_config =
    read_file (caps_home ^ "/.config/kilo/kilo.json")
  in
  check "kilo caps propagated"
    (contains kilo_config "\"context\": 200000"
    && contains kilo_config "\"output\": 64000");
  check "kilo defaults for unknown model"
    (contains kilo_config "\"context\": 128000"
    && contains kilo_config "\"output\": 8192");
  (* codex catalog: full ModelsResponse beside config.toml,
     caps context per model, defaults for unknown, off
     removes the generated catalog *)
  let out, ok =
    run_in caps_home "relay-client codex on caps default"
  in
  check ("codex caps on: " ^ out) ok;
  let codex_config =
    read_file (caps_home ^ "/.codex/config.toml")
  in
  check "codex catalog pointed"
    (contains codex_config "model_catalog_json = \""
    && contains codex_config "cxu-relay-catalog.json\"");
  check "codex context window from caps"
    (contains codex_config "model_context_window = 200000");
  let catalog =
    read_file (caps_home ^ "/.codex/cxu-relay-catalog.json")
  in
  check "catalog slug + caps context"
    (contains catalog "\"slug\": \"m1\""
    && contains catalog "\"context_window\": 200000"
    && contains catalog "\"max_context_window\": 200000");
  check "catalog default context + picker visibility"
    (contains catalog "\"slug\": \"m2\""
    && contains catalog "\"context_window\": 128000"
    && contains catalog "\"visibility\": \"list\""
    && contains catalog "\"shell_type\": \"shell_command\""
    && contains catalog "\"instructions_template\"");
  let _, ok = run_in caps_home "relay-client codex off" in
  check "codex caps off" ok;
  check "catalog removed on off"
    (not
       (Sys.file_exists
          (caps_home ^ "/.codex/cxu-relay-catalog.json")));
  (* a pre-existing user catalog is backed up and restored *)
  write_file
    (caps_home ^ "/.codex/cxu-relay-catalog.json")
    "{\"models\":[]} user catalog\n";
  let _, ok =
    run_in caps_home "relay-client codex on caps default"
  in
  check "codex on over user catalog" ok;
  check "user catalog backed up"
    (read_file
       (caps_home ^ "/.codex/cxu-relay-catalog.json.bak")
     = "{\"models\":[]} user catalog\n");
  let _, ok = run_in caps_home "relay-client codex off" in
  check "codex off restores user catalog" ok;
  check "user catalog restored"
    (read_file (caps_home ^ "/.codex/cxu-relay-catalog.json")
     = "{\"models\":[]} user catalog\n");
  (* cline isolated dataDir: on must not touch the real
     ~/.cline (neither data/settings nor settings), the
     generated providers.json lives in the cxu-owned
     cxu-export/cline-data dir and the launcher exports
     CLINE_DATA_DIR pointing there; off removes the
     generated file and the empty isolated dirs. A stale
     pre-isolation on-state (path under ~/.cline) is
     restored byte-for-byte on the next on instead of
     being orphaned. *)
  let cline_real =
    "{\"providers\":{\"cline\":{\"settings\":{\"apiKey\":\"user-keep\"}}}}\n"
  in
  ignore
    (run_capture
       ("mkdir -p "
       ^ Filename.quote (caps_home ^ "/.cline/data/settings")));
  write_file
    (caps_home ^ "/.cline/data/settings/providers.json")
    cline_real;
  let cline_isolated =
    caps_home
    ^ "/.config/opencode/cxu-export/cline-data/settings/providers.json"
  in
  let out, ok =
    run_in caps_home "relay-client cline preview caps default"
  in
  check ("cline preview: " ^ out) ok;
  check "cline preview isolated path"
    (contains out "cxu-export/cline-data/settings/providers.json"
    && not (contains out "/.cline/settings/providers.json"));
  let out, ok =
    run_in caps_home "relay-client cline on caps default"
  in
  check ("cline on: " ^ out) ok;
  check "cline real config untouched on on"
    (read_file
       (caps_home ^ "/.cline/data/settings/providers.json")
     = cline_real
    && not
         (Sys.file_exists
            (caps_home ^ "/.cline/settings/providers.json"))
    && not
         (Sys.file_exists
            (caps_home
           ^ "/.cline/data/settings/providers.json.bak")));
  let cline_generated = read_file cline_isolated in
  check "cline isolated providers entry"
    (contains cline_generated "\"openai-compatible\""
    && contains cline_generated "/api/relay-gateway/caps/default/v1"
    && contains cline_generated "\"model\": \"m1\""
    && contains cline_generated "\"lastUsedProvider\""
    && contains cline_generated "\"modes\"");
  let cline_wrapper =
    read_file
      (caps_home ^ "/.config/opencode/cxu-export/cline-launch")
  in
  check "cline launcher isolated CLINE_DATA_DIR"
    (contains cline_wrapper "CLINE_DATA_DIR="
    && contains cline_wrapper "cxu-export/cline-data"
    && not
         (contains cline_wrapper
            ("CLINE_DATA_DIR='" ^ caps_home ^ "/.cline'")));
  let out, ok = run_in caps_home "relay-client cline status" in
  check ("cline status: " ^ out) ok;
  check "cline status isolated path"
    (contains out "cxu-export/cline-data/settings/providers.json");
  let _, ok = run_in caps_home "relay-client cline off" in
  check "cline off" ok;
  check "cline off removes generated + empty isolated dirs"
    (not (Sys.file_exists cline_isolated)
    && not
         (Sys.file_exists
            (caps_home ^ "/.config/opencode/cxu-export/cline-data")));
  check "cline real config untouched on off"
    (read_file
       (caps_home ^ "/.cline/data/settings/providers.json")
     = cline_real);
  (* stale pre-isolation state: old on wrote
     ~/.cline/settings/providers.json over a user file
     (backup beside it); the next on must restore that
     user file byte-for-byte before binding isolated *)
  let cline_old_user = "{\"user\":\"old-cline\"}\n" in
  ignore
    (run_capture
       ("mkdir -p " ^ Filename.quote (caps_home ^ "/.cline/settings")));
  write_file
    (caps_home ^ "/.cline/settings/providers.json")
    "{\"generated\":\"stale\"}\n";
  write_file
    (caps_home ^ "/.cline/settings/providers.json.bak")
    cline_old_user;
  write_file
    (caps_home ^ "/.config/opencode/cxu-relay-clients.json")
    ("{\"cline\":{\"on\":true,\"path\":\"" ^ caps_home
   ^ "/.cline/settings/providers.json\",\"hadOriginal\":true}}\n");
  let out, ok =
    run_in caps_home "relay-client cline on caps default"
  in
  check ("cline migration on: " ^ out) ok;
  check "cline migration restores old user file"
    (read_file (caps_home ^ "/.cline/settings/providers.json")
     = cline_old_user
    && not
         (Sys.file_exists
            (caps_home ^ "/.cline/settings/providers.json.bak")));
  check "cline migration binds isolated"
    (Sys.file_exists cline_isolated);
  let _, ok = run_in caps_home "relay-client cline off" in
  check "cline migration off" ok;
  check "cline migration off leaves user files"
    (read_file (caps_home ^ "/.cline/settings/providers.json")
     = cline_old_user
    && read_file
         (caps_home ^ "/.cline/data/settings/providers.json")
       = cline_real
    && not (Sys.file_exists cline_isolated));
  (* follow mode: bare on binds @current in the isolated
     file, the launcher resolves the model at launch time,
     and cline's own runtime data under the isolated
     dataDir survives off (only empty dirs are removed) *)
  let out, ok = run_in caps_home "relay-client cline on" in
  check ("cline follow on: " ^ out) ok;
  check "cline follow isolated @current"
    (contains (read_file cline_isolated)
       "/api/relay-gateway/@current/@current/v1");
  check "cline follow launcher resolves model"
    (contains
       (read_file
          (caps_home ^ "/.config/opencode/cxu-export/cline-launch"))
       "relay-current-env cline");
  write_file
    (caps_home
   ^ "/.config/opencode/cxu-export/cline-data/session-keep")
    "cline runtime data\n";
  let _, ok = run_in caps_home "relay-client cline off" in
  check "cline follow off" ok;
  check "cline runtime data survives off"
    (read_file
       (caps_home
      ^ "/.config/opencode/cxu-export/cline-data/session-keep")
     = "cline runtime data\n"
    && not (Sys.file_exists cline_isolated));
  let _, ok = run_in caps_home "gateway stop" in
  check "caps gateway stop" ok;
  let _, ok = run "gateway stop" in
  check "gateway stop" ok;
  print_endline "test_cxu_relay_export ok"
