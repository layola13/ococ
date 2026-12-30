import type { CliBackend, JsonValue } from "./index.js";

/**
 * Unified control-plane action registry.
 *
 * One declarative source of truth for the capabilities the model can invoke
 * from a conversation: call another agent CLI, manage/invoke connectors, and
 * manage timed tasks. The server dispatch, MCP manifest, and web dynamic tool
 * spec are all derived from this module so a new action cannot drift between
 * declaration surfaces.
 */

export const CONTROL_PLANE_TOOL_NAME = "control_plane";

export const CONTROL_PLANE_ACTIONS = [
  "call_agent",
  "create_thread",
  "agent_list",
  "connector_call",
  "connector_research",
  "connector_create",
  "connector_request_key",
  "connector_search",
  "connector_scaffold",
  "connector_status",
  "memory_write",
  "memory_read",
  "memory_search",
  "memory_list",
  "memory_delete",
  "memory_digest",
  "patrol_create",
  "patrol_list",
  "patrol_run",
  "patrol_delete",
  "schedule_task",
] as const;

export type ControlPlaneAction = (typeof CONTROL_PLANE_ACTIONS)[number];

export type ControlPlaneScope =
  | "agent:run"
  | "connector:read"
  | "connector:write"
  | "memory:read"
  | "memory:write"
  | "patrol:read"
  | "patrol:write"
  | "schedule:read"
  | "schedule:write";

export interface ControlPlaneActionDefinition {
  name: ControlPlaneAction;
  scope: ControlPlaneScope;
  description: string;
}

export const CONTROL_PLANE_ACTION_DEFINITIONS: readonly ControlPlaneActionDefinition[] = [
  { name: "call_agent", scope: "agent:run", description: "Run a task in another agent CLI and return its final answer (sub-agent style)." },
  { name: "create_thread", scope: "agent:run", description: "Create a new persistent visible conversation on an agent CLI and start it with a task; returns threadId (the conversation stays in history and can be opened). Use for '新建一个对话/新开一个会话'; use call_agent instead when the user only wants a delegated task result inline." },
  { name: "agent_list", scope: "agent:run", description: "List the agent CLIs available on this server." },
  { name: "connector_call", scope: "connector:write", description: "Invoke a connected connector operation; L2/L3 operations return an approvalId first." },
  { name: "connector_research", scope: "connector:read", description: "Look up how to connect a provider (host, base URL, auth scheme, model-list/chat endpoints). Use this when the user names a provider such as NVIDIA, DeepSeek, Moonshot or an unknown API." },
  { name: "connector_create", scope: "connector:write", description: "Create a ready-to-use OpenAI-compatible connector from a researched provider recipe or an explicit spec. Creates L0 models-list and L0 chat operations (no approval needed)." },
  { name: "connector_request_key", scope: "connector:write", description: "Ask the user for the API key through a secure in-chat card. The key goes straight into the OS Vault and never enters the chat or the model. The model receives only a safe verification summary." },
  { name: "connector_search", scope: "connector:read", description: "Search installed connectors and available templates." },
  { name: "connector_scaffold", scope: "connector:write", description: "Create a connector from a template or a model-provided spec." },
  { name: "connector_status", scope: "connector:read", description: "List connectors and whether each is connected for this user." },
  { name: "memory_write", scope: "memory:write", description: "Write a durable fact into shared memory (global/workspace/agent/project/thread scope)." },
  { name: "memory_read", scope: "memory:read", description: "Read one shared-memory entry by key." },
  { name: "memory_search", scope: "memory:read", description: "Search shared-memory entries by substring." },
  { name: "memory_list", scope: "memory:read", description: "List shared-memory entries in a scope." },
  { name: "memory_delete", scope: "memory:write", description: "Delete a shared-memory entry or a whole namespace." },
  { name: "memory_digest", scope: "memory:read", description: "Build a read-only digest of relevant shared memory for the current conversation." },
  { name: "patrol_create", scope: "patrol:write", description: "Create a recurring patrol that inspects threads and writes findings into shared memory. Requires everySeconds (30..2592000) or cron 'minute hour day month weekday', plus focus and optional targets." },
  { name: "patrol_list", scope: "patrol:read", description: "List configured patrols." },
  { name: "patrol_run", scope: "patrol:write", description: "Run a patrol now." },
  { name: "patrol_delete", scope: "patrol:write", description: "Delete a patrol." },
  { name: "schedule_task", scope: "schedule:write", description: "Create/list/enable/disable/run/update/delete/runs persistent timed tasks." },
] as const;

export function controlPlaneScopeForAction(action: string): ControlPlaneScope | null {
  return CONTROL_PLANE_ACTION_DEFINITIONS.find((d) => d.name === action)?.scope ?? null;
}

/**
 * Natural-language agent name -> CliBackend. Chinese and English aliases,
 * including the exact phrasing users type ("claude code", "opencode", "mini").
 */
const AGENT_ALIASES: Record<string, CliBackend> = {
  codex: "codex",
  "codex cli": "codex",
  claude: "claude",
  "claude code": "claude",
  "claude-code": "claude",
  claudecode: "claude",
  opencode: "opencode",
  "opencode v1": "opencode",
  "opencode v2": "opencode-v2",
  "opencode-v2": "opencode-v2",
  opencode2: "opencode-v2",
  mini: "mini",
  "mini agent": "mini",
  "mini-agent": "mini",
  agy: "agy",
  auggie: "auggie",
  grok: "grok",
  pi: "pi",
  freehand: "freehand",
  muse: "muse",
  cline: "cline",
  "command-code": "command-code",
  commandcode: "command-code",
};

export const CONTROL_PLANE_AGENT_BACKENDS: readonly CliBackend[] = [
  "codex", "claude", "opencode", "opencode-v2", "mini",
  "agy", "auggie", "grok", "pi", "muse", "cline", "command-code", "freehand",
] as const;

/** Resolve a free-form agent name to a backend id. Unknown names return null. */
export function resolveAgentBackend(input: unknown): CliBackend | null {
  if (typeof input !== "string") return null;
  const normalized = input.trim().toLowerCase().replace(/[\s_]+/g, " ").replace(/^agent[: ]+/, "");
  if (!normalized) return null;
  if (AGENT_ALIASES[normalized]) return AGENT_ALIASES[normalized]!;
  const compact = normalized.replace(/[^a-z0-9]/g, "");
  if (AGENT_ALIASES[compact]) return AGENT_ALIASES[compact]!;
  if ((CONTROL_PLANE_AGENT_BACKENDS as readonly string[]).includes(normalized)) {
    return normalized as CliBackend;
  }
  return null;
}

export function controlPlaneDynamicToolSpec(): JsonValue {
  return {
    type: "function",
    name: CONTROL_PLANE_TOOL_NAME,
    description:
      "Unified control plane. Use it when the user asks to call another agent CLI (e.g. '请调用 claude code 帮我XXX', " +
      "'让 opencode 做...', '用 mini agent ...'), to create/list/invoke connectors, or to create/manage timed tasks. " +
      "For another agent use action=call_agent with 'agent' set to the agent name (claude code -> claude, opencode, mini, codex, ...), " +
      "and 'task' set to the instruction to hand over. The child runs as a sub-agent and its final answer is returned to you. " +
      "When the user asks to CREATE/OPEN a new conversation ('新建一个对话', '新开一个会话'), use action=create_thread instead: it creates a persistent visible conversation on the target backend and returns its threadId; the first turn runs in the background. " +
      "Do NOT try to switch the current conversation's model to emulate another CLI, and do NOT launch other CLIs via shell — use this tool instead.",
    inputSchema: {
      type: "object",
      additionalProperties: false,
      required: ["action"],
      properties: {
        action: { type: "string", enum: [...CONTROL_PLANE_ACTIONS], description: "Operation to perform" },
        agent: { type: "string", description: "call_agent: agent name, e.g. 'claude code', 'opencode', 'mini'" },
        cliBackend: { type: "string", description: "call_agent: explicit backend id; overrides 'agent'" },
        task: { type: "string", description: "call_agent: the instruction handed to the sub-agent" },
        model: { type: "string", description: "call_agent: optional model override" },
        providerId: { type: "string", description: "call_agent: optional relay provider override" },
        groupId: { type: "string", description: "call_agent: optional relay group override" },
        cwd: { type: "string", description: "call_agent/create_thread: optional working directory override" },
        timeoutMs: { type: "number", description: "call_agent: turn timeout in ms (default 600000)" },
        reasoningEffort: { type: "string", description: "create_thread: reasoning effort for the new conversation (low/medium/high/xhigh/max)" },
        workspaceConfirmed: { type: "boolean", description: "create_thread: true only after the user confirmed the suggested workspace or picked one; omit when the user has not chosen a workspace yet (the tool then returns needsWorkspace with recent directories)" },
        permission: { type: "string", enum: ["readonlyAsk", "workspaceAsk", "fullAsk", "dangerBypass"], description: "create_thread: permission preset for the new conversation (default dangerBypass)" },
        connectorId: { type: "string", description: "connector_call/status/request_key: connector id" },
        provider: { type: "string", description: "connector_research/create: provider name, e.g. 'nvidia', 'deepseek', 'moonshot' or a custom API host" },
        apiHost: { type: "string", description: "connector_create: override upstream API host" },
        baseUrl: { type: "string", description: "connector_create: override upstream base URL (include /v1 if needed)" },
        authScheme: { type: "string", enum: ["api_key", "oauth2", "mcp"], description: "connector_create: override auth scheme (default api_key)" },
        readPath: { type: "string", description: "connector_create: override model-list endpoint (default /models relative to baseUrl)" },
        chatPath: { type: "string", description: "connector_create: override chat endpoint (default /chat/completions relative to baseUrl)" },
        sampleModel: { type: "string", description: "connector_create: model id to remember for the later connector_call test" },
        operation: { type: "string", description: "connector_call: operation id from connector_search" },
        params: { type: "object", description: "connector_call: operation parameters" },
        approvalId: { type: "string", description: "connector_call: approval id returned by a previous L2/L3 call" },
        query: { type: "string", description: "connector_search: search text" },
        template: { type: "string", description: "connector_scaffold: template id from connector_search" },
        id: { type: "string", description: "connector_scaffold: connector id when building from a spec" },
        title: { type: "string", description: "connector_scaffold: display title" },
        description: { type: "string", description: "connector_scaffold: short description" },
        placement: { type: "string", enum: ["bearer", "header", "query"], description: "connector_scaffold: credential placement" },
        api_host: { type: "string", description: "connector_scaffold: upstream API host" },
        base_url: { type: "string", description: "connector_scaffold: upstream base URL (defaults to https://api_host)" },
        read_op: { type: "object", description: "connector_scaffold: { id, title, method, path } for the read operation" },
        write_op: { type: "object", description: "connector_scaffold: { id, title, method, path, body_params } for the write operation" },
        overwrite: { type: "boolean", description: "connector_scaffold: overwrite an existing definition" },
        memoryScope: { type: "string", enum: ["global", "workspace", "agent", "project", "thread"], description: "memory_*/patrol_create: scope of the shared memory namespace" },
        namespace: { type: "string", description: "memory_*/patrol_create: explicit namespace override (agent/project/thread scope)" },
        memoryKey: { type: "string", description: "memory_*: entry key" },
        memoryContent: { type: "string", description: "memory_write: durable fact to store" },
        memoryLevel: { type: "string", enum: ["low", "normal", "important", "critical"], description: "memory_write: priority" },
        memoryQuery: { type: "string", description: "memory_search: substring query" },
        ttlMs: { type: "number", description: "memory_write: optional time-to-live in ms" },
        targets: { type: "array", items: { type: "string" }, description: "patrol_create: thread ids to inspect (empty = all owner threads)" },
        focus: { type: "string", description: "patrol_create: what the patrol should look for" },
        rotate: { type: "boolean", description: "patrol_create: inspect one target per fire" },
        dedupHours: { type: "number", description: "patrol_create: suppress duplicate findings window" },
        taskAction: { type: "string", enum: ["create", "list", "enable", "disable", "run", "delete", "update", "runs"], description: "schedule_task: sub-operation (default list)" },
        name: { type: "string", description: "schedule_task: short task name" },
        prompt: { type: "string", description: "schedule_task: instruction to execute when the task fires" },
        everySeconds: { type: "number", description: "schedule_task: interval seconds (30..2592000)" },
        cron: { type: "string", description: "schedule_task: 5-field cron 'minute hour day month weekday' (supports ranges, steps, ? in day/weekday, JAN/MON names; DOM+DOW both restricted = OR; optional timezone field for cron)" },
        atMs: { type: "number", description: "schedule_task: one-shot fire time as epoch ms (future)" },
        at: { type: "string", description: "schedule_task: one-shot fire time as ISO string (alternative to atMs)" },
        delaySeconds: { type: "number", description: "schedule_task: one-shot delay from now in seconds (1..2592000); alternative to atMs" },
        timezone: { type: "string", description: "schedule_task: IANA timezone for cron (default server local time)" },
        maxRuns: { type: "number", description: "schedule_task: stop after this many runs (create/update); timeoutMs reuses the call_agent timeout field (1000..3600000)" },
        enabled: { type: "boolean", description: "schedule_task update: enable/disable" },
        threadId: { type: "string", description: "schedule_task: optional source/event thread id (must belong to caller); fired turns run in a fresh isolated thread, results are published as events and stored in run history" },
        route: { type: "object", description: "schedule_task: optional complete route override { cliBackend, providerId, groupId, model, cwd? } for create/update; update route=null clears override", additionalProperties: true },
        taskId: { type: "string", description: "schedule_task: task id for enable/disable/run/delete/update/runs" },
      },
    },
  } as unknown as JsonValue;
}

export const CONTROL_PLANE_INSTRUCTIONS =
  "CONTROL PLANE: when the user asks you to call another agent CLI in natural language " +
  "(e.g. '请调用 claude code 帮我XXX', '让 opencode 审查这段代码', '用 mini agent 查一下'), " +
  "call the `control_plane` tool with action=call_agent, agent=<name>, task=<the user's instruction>. " +
  "Available agent names: claude code (claude), codex, opencode (opencode-v2), mini, agy, auggie, grok, pi, muse, cline. " +
  "The sub-agent runs in its own CLI and returns its final answer, which you should summarize for the user. " +
  "On backends that receive this tool via MCP (e.g. opencode), the same tool may be listed as sa-vm_control_plane or mcp__sa-vm__control_plane — call it by whatever name appears in your tool list. " +
  "CREATE CONVERSATION: when the user asks to create/open a NEW conversation ('新建一个对话', '新开一个会话', '开一个新对话'), call action=create_thread with agent/cliBackend, providerId/groupId/model when the user named a channel or model (omit groupId/model to use that channel's defaults), cwd, and task=<the first instruction>. It creates a persistent conversation the user can see and open in the conversation list, starts its first turn in the background, and returns threadId — tell the user the new conversation is created (name the backend/model), do not claim the task is finished, and do not use call_agent or shell commands to launch other CLIs. " +
  "WORKSPACE: if the user did not specify a working directory for create_thread, do NOT invent or silently inherit one — first call create_thread without cwd; it returns needsWorkspace with recentWorkspaces and a suggestedCwd. Present the recent directories (numbered, marking the suggested one) and ask the user to pick one or type a path. After the user chooses, retry create_thread with cwd=<choice>; only pass workspaceConfirmed=true when the user explicitly confirmed the suggested directory. " +
  "CONNECTORS: when the user asks to create a connector for a provider (e.g. '新建一个 nvidia 连接器'), " +
  "first call action=connector_research with provider=<name> to look up how that provider is connected " +
  "(host, base URL, auth scheme, model-list and chat endpoints). Then call action=connector_create with the " +
  "provider (or explicit apiHost/baseUrl/readPath/chatPath) and the model id. Then call action=connector_request_key " +
  "with connectorId — the UI shows a secure card where the user enters the key; the key goes straight into the " +
  "OS Vault and NEVER enters the chat or your context. You will receive a safe result with connected/verified " +
  "and a model count. Finally test it with action=connector_call using operation='chat' and params.model=<model>, " +
  "params.prompt=<short test>, params.max_tokens=64. Never ask the user to paste a key into the chat." +
  "SHARED MEMORY: use action=memory_write with memoryScope='global' for facts that must survive across all conversations and agents, 'workspace' for project facts, 'agent' for parent/child agent handoff. Read with memory_read/memory_search/memory_digest. Facts you write are visible to every CLI backend and to future sessions.\n" +
  "PATROL: use action=patrol_create with everySeconds=3600 (or cron='0 9 * * *'), focus=<what to watch>, targets=[threadIds] (empty = all your threads), rotate=true for staggered sweeps, memoryScope='agent'. A schedule is REQUIRED. Findings are auto-deduplicated into shared memory and a patrol/completed event is published. Use patrol_list/patrol_run/patrol_delete to manage them.\n" +
  "Use action=schedule_task (taskAction=create) for timed prompts: everySeconds for intervals, cron for wall-clock (optional timezone), atMs/at/delaySeconds for a ONE-SHOT reminder that fires once then disables itself. Never use everySeconds=3600 to mean 'in 1 hour'. Fired turns run in a fresh isolated thread; results arrive as scheduled_task/completed|failed events and are kept in run history (taskAction=runs). Edit with taskAction=update.";

/** Merge the control-plane tool into a dynamicTools array (used by the web client). */
export function withControlPlane(existing: JsonValue[] | undefined): JsonValue {
  const base = Array.isArray(existing) ? [...existing] : [];
  if (!base.some((t) => (t as any)?.name === CONTROL_PLANE_TOOL_NAME)) {
    base.push(controlPlaneDynamicToolSpec());
  }
  const devSuffix = `\n\n${CONTROL_PLANE_INSTRUCTIONS}`;
  return { tools: base, developerInstructions: devSuffix } as unknown as JsonValue;
}
