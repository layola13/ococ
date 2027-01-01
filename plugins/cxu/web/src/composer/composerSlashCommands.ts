import type { ImageGenerationProtocol, PermissionPresetId } from "@codex-ui/shared";
import type { ComposerImageAttachment, ComposerMention } from "../state/codexClient";
import type { SettingsSectionId } from "../settings/SettingsDrawer";
import type { CodexPluginSettingsTab } from "../components/CodexPluginSettingsPanel";
import type { RightWorkspaceTab } from "../components/RightWorkspacePanel";

export type ComposerSlashCommand =
  | { type: "fast"; enabled?: boolean }
  | { type: "stats"; scope: "status" | "stats" }
  | { type: "assistantTurn"; name: "recap"; prompt: string }
  | { type: "image"; mode: "generate" | "edit"; prompt: string; model?: string; protocol?: ImageGenerationProtocol }
  | { type: "plan"; action: "toggle" | "on" | "off" | "send"; prompt: string }
  | { type: "goal"; action: "show" | "set" | "clear" | "pause" | "resume" | "complete" | "edit"; objective: string }
  | { type: "rename"; name: string } | { type: "review"; value: string } | { type: "diff" } | { type: "compact" }
  | { type: "swarm"; task: string }
  | { type: "resumeThread"; threadId?: string } | { type: "newConversation"; permission?: PermissionPresetId }
  | { type: "openSettings"; section: SettingsSectionId; pluginTab?: CodexPluginSettingsTab }
  | { type: "openWorkspace"; tab: RightWorkspaceTab }
  | { type: "backend"; name: string; rest: string }
  | { type: "unsupported"; name: string };

// ococ slash catalog mirror (lib/cxu_web_api.ml slash_catalog):
// every existing command, for composer completion + parameter
// hints. Execution is the back-end's: exec commands run through
// ococ handlers, server commands through session.command, and
// TUI-panel commands answer with where they live. Unknown names
// also go to the back-end, which tries config/custom commands
// and only then reports unknown -- never to the model as text.
export type SlashCompletion = { name: string; usage: string; description: string };
export const SLASH_COMPLETIONS: readonly SlashCompletion[] = [
  { name: "help", usage: "[command]", description: "List slash commands" },
  { name: "models", usage: "[provider/model]", description: "Switch model" },
  { name: "model", usage: "[provider/model]", description: "Switch model" },
  { name: "agents", usage: "[name]", description: "Switch agent" },
  { name: "agent", usage: "[name]", description: "Switch agent" },
  { name: "variants", usage: "[name|default]", description: "Switch model variant" },
  { name: "sessions", usage: "", description: "List sessions" },
  { name: "new", usage: "", description: "New session" },
  { name: "clear", usage: "", description: "Clear session (new session)" },
  { name: "compact", usage: "", description: "Compact session" },
  { name: "rename", usage: "<title>", description: "Rename session" },
  { name: "fork", usage: "", description: "Fork session" },
  { name: "undo", usage: "", description: "Undo previous message" },
  { name: "redo", usage: "", description: "Redo (clear staged undo)" },
  { name: "cd", usage: "<directory>", description: "Change working directory" },
  { name: "diff", usage: "", description: "Show session diff" },
  { name: "export", usage: "", description: "Export session transcript" },
  { name: "usage", usage: "", description: "View usage" },
  { name: "stats", usage: "", description: "Usage statistics" },
  { name: "status", usage: "", description: "View status" },
  { name: "kill-currentsession", usage: "", description: "Stop the other terminal driving this session" },
  { name: "goal", usage: "[objective|pause|resume|clear]", description: "Keep working until an objective is met" },
  { name: "init", usage: "", description: "Guided AGENTS.md setup" },
  { name: "review", usage: "[commit|branch|pr]", description: "Review changes" },
  { name: "automation", usage: "[args]", description: "Create/list/update automations" },
  { name: "connect", usage: "", description: "Connect an integration (TUI panel)" },
  { name: "mcps", usage: "", description: "MCP servers (TUI panel)" },
  { name: "skills", usage: "", description: "Skills" },
  { name: "plugins", usage: "", description: "Plugins (TUI panel)" },
  { name: "themes", usage: "", description: "Switch theme (TUI panel)" },
  { name: "settings", usage: "", description: "Open settings" },
  { name: "editor", usage: "", description: "Open editor (TUI)" },
  { name: "timeline", usage: "", description: "Jump to message (TUI)" },
  { name: "find", usage: "", description: "Find in session (TUI)" },
  { name: "copy", usage: "", description: "Copy last assistant message" },
  { name: "terminal", usage: "", description: "New terminal" },
  { name: "worktrees", usage: "", description: "Manage workspaces (TUI panel)" },
  { name: "open", usage: "", description: "Open session or project" },
  { name: "automations", usage: "", description: "Automations (TUI dialog)" },
  { name: "highlights", usage: "", description: "Show release highlights" },
  { name: "update", usage: "", description: "Update OpenCode (TUI)" },
  { name: "pair", usage: "", description: "Pair device (TUI)" },
  { name: "restart", usage: "", description: "Restart service (TUI)" },
  { name: "reload", usage: "", description: "Reload configuration (TUI)" },
  { name: "debug", usage: "", description: "View debug info (TUI)" },
  { name: "exit", usage: "", description: "Exit the app (TUI)" },
  { name: "memory", usage: "on|off|status", description: "Global memory (TUI)" },
  { name: "fps", usage: "on|off|status", description: "Show FPS (TUI)" },
  { name: "icon-mean", usage: "", description: "Icon meanings (TUI)" },
  { name: "files", usage: "[path]", description: "Preview file" },
  { name: "btw", usage: "<question>", description: "Ask a side question" },
  { name: "cxu-replay", usage: "", description: "CxU relay panel (Settings > Relay here)" },
  { name: "cxu-git", usage: "", description: "CxU git panel (TUI)" },
  { name: "cxu-explorer", usage: "", description: "CxU explorer panel" },
  { name: "cxu-theme", usage: "", description: "CxU theme panel (TUI)" },
  { name: "cxu-lang", usage: "", description: "CxU language panel" },
  { name: "cxu-access", usage: "", description: "CxU permission presets (TUI)" },
  { name: "cxu-web", usage: "", description: "CxU web UI" },
  { name: "cxu-save", usage: "", description: "CxU cheap compaction (TUI)" },
  { name: "cxu-share", usage: "", description: "CxU relay share (Settings > Relay here)" },
  { name: "cxu-splitview", usage: "", description: "CxU split view (TUI)" },
  { name: "cxu-logo", usage: "", description: "CxU logo (TUI)" },
  { name: "cxu-tips", usage: "", description: "CxU tips (TUI)" },
  { name: "cxu-relay", usage: "<cli> on|off|status", description: "CxU relay for CLIs (TUI)" },
  { name: "swarm", usage: "<task>", description: "Swarm multi-agent (TUI)" },
  { name: "swarm-threads", usage: "", description: "Swarm threads (TUI)" },
  { name: "savmtool", usage: "", description: "AST tool (TUI)" },
  { name: "savm-safe", usage: "", description: "Safety shield (TUI)" },
  { name: "savm-safe-config", usage: "", description: "Safety shield config (TUI)" },
  { name: "priten-rule", usage: "", description: "Auto follow-up (TUI)" },
  { name: "opencode", usage: "", description: "Back to opencode TUI" },
  { name: "share", usage: "", description: "Share session (TUI)" },
  { name: "plan", usage: "[on|off|prompt]", description: "Plan mode" },
  { name: "permissions", usage: "", description: "Permission presets" }
];

export type ComposerSlashCommandMode = "local" | "turn" | "ui" | "unsupported";
export type ComposerSlashCommandDefinition = { name: string; mode: ComposerSlashCommandMode; aliases?: string[] };

export const COMPOSER_SLASH_COMMANDS: readonly ComposerSlashCommandDefinition[] = [
  { name: "plan", mode: "turn" }, { name: "goal", mode: "local" }, { name: "compact", mode: "turn" },
  { name: "swarm", mode: "turn" },
  { name: "recap", mode: "turn" }, { name: "review", mode: "turn" }, { name: "status", mode: "local" },
  { name: "model", mode: "ui" }, { name: "permissions", mode: "ui" }, { name: "skills", mode: "ui" },
  { name: "mcp", mode: "ui" }, { name: "plugins", mode: "ui" }, { name: "apps", mode: "ui", aliases: ["app"] },
  { name: "hooks", mode: "ui" }, { name: "agents", mode: "ui", aliases: ["subagents"] },
  { name: "new", mode: "local", aliases: ["clear"] }, { name: "resume", mode: "local" },
  { name: "rename", mode: "local" }, { name: "diff", mode: "local" }, { name: "stats", mode: "ui" },
  { name: "side", mode: "ui", aliases: ["btw"] }, { name: "mention", mode: "ui" }, { name: "ps", mode: "ui" },
  { name: "archive", mode: "unsupported" }, { name: "delete", mode: "unsupported" }, { name: "fork", mode: "unsupported" },
  { name: "worktree", mode: "unsupported" }, { name: "export", mode: "unsupported" }, { name: "cd", mode: "unsupported" },
  { name: "pwd", mode: "unsupported" }, { name: "init", mode: "unsupported" }, { name: "copy", mode: "unsupported" },
  { name: "raw", mode: "unsupported" }, { name: "theme", mode: "unsupported" }, { name: "quit", mode: "unsupported" },
];

const WEB_TUI_ONLY_SLASH_COMMANDS = new Set([
  "agent", "app", "approve", "archive", "clean", "copy", "delete", "exit", "feedback", "fork", "ide", "import", "init",
  "keymap", "logout", "personality", "quit", "raw", "rollout", "sandbox-add-read-dir", "setup-default-sandbox", "statusline",
  "stop", "subagents", "test-approval", "theme", "title", "vim"
]);

export function parseComposerSlashCommand(text: string, images: ComposerImageAttachment[], mentions: ComposerMention[]): ComposerSlashCommand | null {
  const trimmed = text.trim();
  if (!trimmed.startsWith("/") || trimmed.startsWith("//")) return null;
  const match = /^\/([a-zA-Z][\w-]*)(?:\s+([\s\S]*))?$/.exec(trimmed);
  if (!match) return null;
  const name = match[1]?.toLowerCase() ?? "";
  const rest = match[2]?.trim() ?? "";
  const hasImageAttachments = images.some((image) => (image.kind ?? "image") === "image");
  if (mentions.length > 0 && !["image", "edit-image", "image-edit", "img-edit", "plan"].includes(name)) return null;
  const empty = () => images.length === 0 && mentions.length === 0;
  switch (name) {
    case "image": case "img": return { type: "image", mode: hasImageAttachments ? "edit" : "generate", ...parseImageCommandOptions(rest) };
    case "edit-image": case "image-edit": case "img-edit": return { type: "image", mode: "edit", ...parseImageCommandOptions(rest) };
    case "fast": return empty() ? { type: "fast", enabled: parseOptionalBoolean(rest) } : null;
    case "stats": return empty() ? { type: "stats", scope: "stats" } : null;
    case "status": return empty() ? { type: "stats", scope: "status" } : null;
    case "recap": return empty() ? { type: "assistantTurn", name: "recap", prompt: "Give a concise recap of the current conversation, completed work, open items, and next steps." } : null;
    case "plan": {
      const normalized = rest.toLowerCase();
      if (!rest && empty()) return { type: "plan", action: "toggle", prompt: "" };
      if (empty() && (normalized === "on" || normalized === "true")) return { type: "plan", action: "on", prompt: "" };
      if (empty() && (normalized === "off" || normalized === "false")) return { type: "plan", action: "off", prompt: "" };
      return { type: "plan", action: "send", prompt: rest };
    }
    case "goal": {
      if (!empty()) return null;
      const action = ({ clear: "clear", pause: "pause", resume: "resume", complete: "complete", done: "complete", edit: "edit" } as const)[rest.toLowerCase() as "clear"];
      if (!rest) return { type: "goal", action: "show", objective: "" };
      return action ? { type: "goal", action, objective: "" } : { type: "goal", action: "set", objective: rest };
    }
    case "rename": return empty() ? { type: "rename", name: rest } : null;
    case "review": return empty() ? { type: "review", value: rest } : null;
    case "diff": return empty() ? { type: "diff" } : null;
    case "compact": return empty() ? { type: "compact" } : null;
    case "swarm": return empty() && rest ? { type: "swarm", task: rest } : null;
    case "resume": return empty() ? { type: "resumeThread", threadId: rest || undefined } : null;
    case "new": case "clear": return empty() ? { type: "newConversation", permission: parseNewChatPermission(rest) } : null;
    case "usage": return empty() ? { type: "openSettings", section: "gateway" } : null;
    // With an argument these execute on the ococ back-end
    // (/model provider/model switches, /agent name switches);
    // bare, they open the web equivalent panel.
    case "model": return empty() ? (rest ? { type: "backend", name, rest } : { type: "openSettings", section: "session" }) : null;
    case "permissions": return empty() ? { type: "openSettings", section: "session" } : null;
    case "skills": return empty() ? { type: "openSettings", section: "skills" } : null;
    case "plugins": return empty() ? { type: "openSettings", section: "plugins", pluginTab: "marketplace" } : null;
    case "mcp": case "hooks": case "apps": case "app": return empty() ? { type: "openSettings", section: "plugins", pluginTab: name === "app" ? "apps" : name } : null;
    case "agents": case "agent": return empty() ? (rest ? { type: "backend", name, rest } : { type: "openSettings", section: "codex" }) : null;
    case "subagents": return empty() ? { type: "openSettings", section: "codex" } : null;
    case "pets": case "pet": return empty() ? { type: "openSettings", section: "pet" } : null;
    case "experimental": case "memories": case "debug-config": return empty() ? { type: "openSettings", section: "codex" } : null;
    case "side": case "btw": return empty() ? { type: "openWorkspace", tab: "sidechat" } : null;
    case "mention": return empty() ? { type: "openWorkspace", tab: "explorer" } : null;
    case "ps": return empty() ? { type: "openWorkspace", tab: "terminal" } : null;
    default:
      if (!empty()) return null;
      if (WEB_TUI_ONLY_SLASH_COMMANDS.has(name)) return { type: "unsupported", name };
      // Every other /name goes to the ococ back-end slash
      // dispatch (known commands execute, panel commands say
      // where they live, unknown names error explicitly).
      // A pasted path (/mnt/e/projects) has slashes in the
      // rest and stays a plain prompt.
      return rest.includes("/") && !SLASH_COMPLETIONS.some((c) => c.name === name)
        ? null
        : { type: "backend", name, rest };
  }
}

function parseImageCommandOptions(value: string): { prompt: string; model?: string; protocol?: ImageGenerationProtocol } {
  const tokens = value.match(/"[^"]*"|'[^']*'|\S+/g) ?? [];
  let index = 0; let model: string | undefined; let protocol: ImageGenerationProtocol | undefined;
  const clean = (token?: string) => token?.replace(/^["']|["']$/g, "");
  while (index < tokens.length) {
    const token = tokens[index] ?? "";
    if (token === "--model" || token === "-m") { model = clean(tokens[index + 1]); if (!model) break; index += 2; continue; }
    if (token.startsWith("--model=")) { model = clean(token.slice(8)); index++; continue; }
    if (token === "--protocol" || token === "-p") { protocol = imageProtocolValue(clean(tokens[index + 1])); if (!protocol) break; index += 2; continue; }
    if (token.startsWith("--protocol=")) { protocol = imageProtocolValue(clean(token.slice(11))); index++; continue; }
    break;
  }
  return { prompt: tokens.slice(index).join(" " ).trim(), model, protocol };
}

function imageProtocolValue(value?: string): ImageGenerationProtocol | undefined {
  return value === "openaiImages" || value === "openaiImageEdits" || value === "geminiChatCompletions" || value === "geminiGenerateContent" || value === "deepkeyAsyncVideos" ? value : undefined;
}
function parseOptionalBoolean(value: string): boolean | undefined { const v = value.trim().toLowerCase(); return ["on", "true", "enable", "enabled"].includes(v) ? true : ["off", "false", "disable", "disabled"].includes(v) ? false : undefined; }
function parseNewChatPermission(value: string): PermissionPresetId | undefined {
  const v = value.trim().toLowerCase();
  return ["read", "readonly", "read-only", "safe"].includes(v) ? "readonlyAsk"
    : ["workspace", "default", "ask"].includes(v) ? "workspaceAsk"
      : ["full", "full-access", "fullask"].includes(v) ? "fullAsk"
        : ["danger", "bypass", "full-auto", "danger-bypass"].includes(v) ? "dangerBypass"
          : undefined;
}
