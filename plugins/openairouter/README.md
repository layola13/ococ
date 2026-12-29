# openairouter plugin for opencode-fast (ococ)

Independent plugin (not part of the main program): ships as its own
package with a standalone `openairouter` executable. It is a local
**Responses router for occx** (the OCaml 1:1 codex replica): occx
sends Responses requests to the router, the router strips the occx
developer-message instructions and occx tool list, injects the
opencode system prompt and opencode tool list, and forwards to
either a **cxu relay group** or an **opencode free model** (via
sqrequest). Tool calls are mapped 1:1 semantically in both
directions and executed inside occx, under occx approval/sandbox.
The full mapping table is `docs/TOOL-MAPPING.md`; the occx-side
plugin contract (discovery, config.toml, on/off byte restore) is
`docs/OCCX-PLUGIN-SPEC.md`, implemented by 大雄 in the occx repo —
lion does not take occx code.

```
occx ──Responses──▶ openairouter ──▶ cxu relay group (cxu gateway translation)
   ◀─tool calls──        │        └─▶ opencode free model (sqrequest)
                         └─ strips occx prompt/tools, injects opencode prompt/tools
```

Model names: `relay:<provider>/<group>/<model>` for cxu groups,
`free:<model>` for opencode free models. Model names are never
restricted or hardcoded; upstream errors are passed through verbatim.

## Install / activate / disable / uninstall

- **Install**: unpack the plugin tarball next to the other ococ
  plugins (same layout as cxu/swarm: own directory, `VERSION` +
  `manifest.json`), or build from source with the plugin `build.sh`.
  The main program only gains generic hooks; no router code is
  embedded in the core, and lite builds have no plugin host.
- **Activate**: `openairouter serve` (below), then point occx at it
  via the occx-side plugin (`on`), which writes the
  `[model_providers.openairouter]` section into occx `config.toml`
  with `base_url`, `experimental_bearer_token`, and
  `requires_openai_auth = false`. Lazy loading applies: the router
  never blocks the ococ TUI first frame.
- **Disable**: occx-side plugin `off` restores `config.toml`
  byte-for-byte from its backup (no alias/env residue, original
  startup restored); stop the router with Ctrl-C / service stop.
- **Uninstall**: disable first, then delete the plugin directory.
  The router keeps no state outside its config/state directory;
  deleting it removes everything. cxu configuration is untouched.

## Subcommands

- `openairouter serve [--port <n>] [--host 127.0.0.1]`
  Run the router. Endpoints: `POST /v1/responses` (occx inference),
  `GET /v1/relays` (discovery per `docs/OCCX-PLUGIN-SPEC.md`:
  `relays[]` of `{provider, group, protocol, models:[{id,
  contextWindow, maxOutputTokens, maxMessageTokens}]}` plus
  `free[]` of the same model objects; legacy `providers[]` kept),
  `GET /v1/models` (OpenAI-shaped catalog, `relay:`/`free:` ids),
  `GET /v1/health` (`{status, routerVersion, relays, free}` counts),
  `GET /v1/tools?search=`. Also `mappings` and
  `tools` subcommands print the two mapping tables and the upstream
  tool catalog. Note: the router does not take over a stale router
  process from an older binary; stop the old process before upgrade
  so it cannot keep serving a stale catalog.
- `openairouter relays`
  Print the discovery document (same JSON as `GET /v1/relays`) for
  inspection and for the occx-side plugin's offline checks.
- `openairouter models`
  Print the model catalog (same JSON as `GET /v1/models`).
- `openairouter config`
  Print the occx `config.toml` snippet (`model`,
  `model_provider`, `[model_providers.openairouter]` with
  `base_url` / `experimental_bearer_token` /
  `requires_openai_auth = false` / `wire_api = "responses"`) and
  snippet for the occx-side plugin to write.

## Environment

- `OPENAIROUTER_PORT` — listen port (default: router config value;
  `--port` wins).
- `OPENAIROUTER_HOST` — bind address (default `127.0.0.1`;
  non-loopback requires an explicit token, see Security).
- `OPENAIROUTER_TOKEN` — optional local bearer token occx presents
  as `experimental_bearer_token`. Unset, loopback requests need no
  token; non-loopback bind requires it.
- `OPENAIROUTER_CXU_CONFIG` — cxu store path
  (default `~/.config/opencode/cxu.json`, read-only for the router).
- `OPENAIROUTER_SQREQUEST` — sqrequest executable path for the free
  channel (default: discovery beside the executable / in `PATH`,
  including platform-suffixed names like `sqrequest-linux-x64`).
- `OPENAIROUTER_UPSTREAM_URL` / `OPENAIROUTER_UPSTREAM_KEY` /
  `OPENAIROUTER_UPSTREAM_MODEL` — upstream override (mock/testing;
  when set it overrides all routing).
- `OPENAIROUTER_FREE_MODELS` — comma-separated free model ids for
  discovery (model names are never hardcoded in the router).
- Host-only tools (browser 44, machine/automation/artifact/
  console_watch, session search/read) run through router state
  synthesis executed in occx; the parts with no real backend return
  structured `unsupported` errors — see the residual list in
  `docs/TOOL-MAPPING.md`.

## Relationship to cxu and sqrequest

- **cxu** owns relay configuration: providers, groups, keys,
  protocols, model lists. The router reads the cxu store and sends
  relay traffic through the cxu gateway, which does cross-protocol
  translation (Anthropic/Responses/Chat inbound, Gemini outbound).
  The router adds no second relay configuration and never copies
  cxu keys into its own files.
- **sqrequest** is the standalone transport for the free channel
  (TLS/HTTP shape the free gateway accepts). It stays a separate
  program, never embedded. Free models must never have their system
  prompt or tool descriptions changed, so the free channel injects
  exactly opencode's prompt/tool set and no bridge tools; occx-only
  capabilities are reachable there only through opencode equivalents
  (documented residual in `docs/TOOL-MAPPING.md`).
- **Free-channel shape** mirrors the core free chain per model
  protocol from the bundled catalog: most free models are
  chat-completions, so the router posts `messages` (system first,
  core parts joined as the core joins them), nested function tools,
  `stream_options.include_usage` and `max_completion_tokens` to
  `/inference/openai/v1/chat/completions`, with companion headers in
  core order plus `b3`/`traceparent`, and converts chat replies
  (streamed or not) back to Responses items. Responses-native free
  models keep `/responses` with the system parts as a leading
  developer input message. Known residuals: Anthropic-messages and
  systemone free models still take the Responses path; the codemode
  catalog/skills system parts are not reproduced; upstream tool
  descriptions/schemas are the router's catalog rendering, not the
  core's verbatim tool definitions; no catalog companion fetch is
  made. Real-upstream acceptance is unverified (mock-verified only).
- Protocol selection uses opencode's existing protocol
  implementations; the router does not reinvent LLM protocols.

## Security

- **Loopback by default**: binds `127.0.0.1`; binding elsewhere
  requires `OPENAIROUTER_TOKEN` to be set explicitly and is warned
  about at startup.
- **Token**: when `OPENAIROUTER_TOKEN` is set, endpoints require
  `Authorization: Bearer <token>`; wrong/missing token → `401`.
  The token is a local capability, not an upstream credential.
- **Keys never land on disk here**: cxu relay keys stay in the cxu
  store (0600) and are used in memory for upstream calls only;
  the router writes no key material to its config, state, or logs,
  and displays keys/tokens masked. Secrets obtained via
  `request_secret` synthesis live only in the model context.
- **Approval/sandbox stay in occx**: file/command tools execute in
  occx under its policy; synthesized calls carry a justification
  naming the original opencode tool. The router never pre-approves
  and never executes file/command actions itself. Host-executed
  tools (webfetch/websearch/image/classify) are the documented
  exception, with SSRF guards on fetched URLs.
- **No silent degradation**: unsupported tools, missing backends,
  and upstream failures return structured errors verbatim; nothing
  is faked, dropped, or rerouted to a default model.
