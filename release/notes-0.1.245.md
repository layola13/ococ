ococ 0.1.245 (linux-x64, GitHub Actions built)

OpenRouter token prices (user request 2026-12-31):
- Token usage price panel can fetch OpenRouter model prices
  automatically (public models endpoint, no API key): top 100
  across all providers by popularity approximation, with major
  vendors (OpenAI, Anthropic, Google, DeepSeek, Moonshot/Kimi,
  Z.AI/GLM, MiniMax, Meta, xAI, Qwen, Mistral) guaranteed
  included. Input/output/cache-read/cache-write per million
  tokens plus long-context tier prices are converted and stored.
- Fetched prices never overwrite manual prices; editing a price
  marks it manual. Session models matching by name apply
  automatically; other models can pick any fetched model from
  the apply list, then edit manually before saving.
- Prices auto-refresh in the background every 24h (failure
  backoff, last good cache kept offline); manual Fetch in the
  panel refreshes immediately.

Serve parity (excess-field strip, schema order):
- experimental.session.import user files/agents/skills item
  excess stripped at the import boundary.
- experimental.session.import assistant content/tool-state
  pinned; location-switched workspaceID excess stripped.
- experimental.session.import info nested-struct excess pinned;
  info.location workspaceID excess stripped.
- session.prompt PromptInput nested excess (files
  source/mention, skills mention) stripped before storage.

Lite16/lite10 bumped to 0.1.245 (version only; lite content
still synced at 0.1.214).

Known residuals: OpenRouter has no official popularity field,
top-100 ordering is a disclosed approximation; excess-strip
wording is schema-derived, not dual-serve captured; original
clone text 2.5.1 vs aligned 2.6.6 unchecked; browser/sidebar
real-device retest pending; project.list query-decode section
still held out.
