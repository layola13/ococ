import { useCallback, useEffect, useRef, useState } from "react";
import {
  fetchCliBackendEnabledSettings,
  updateCodexCompatibleCliSettings,
  updateClaudeCompatibleCliSettings,
  updateCodebuddyCompatibleCliSettings,
  updateAgyCompatibleCliSettings,
  updateAuggieCompatibleCliSettings,
  updateClineCompatibleCliSettings,
  updateCommandCodeCompatibleCliSettings,
  updateGrokCompatibleCliSettings,
  updateMuseCompatibleCliSettings,
  updatePiCompatibleCliSettings,
  updateOpencodeCompatibleCliSettings,
  updateOpencodeV2CompatibleCliSettings,
  updateKiloCompatibleCliSettings,
  updateKiroCompatibleCliSettings,
  updateCopilotCompatibleCliSettings
} from "../../state/codexClient";

export type CliPluginBackend = "codex" | "claude" | "codebuddy" | "agy" | "auggie" | "cline" | "command-code" | "grok" | "muse" | "pi" | "opencode" | "opencode-v2" | "kilo" | "kiro" | "copilot";


export type CliBackendEnabledMap = Record<CliPluginBackend, boolean>;

export interface UseCliBackendPluginsResult {
  codexCliEnabled: boolean;
  claudeCliEnabled: boolean;
  codebuddyCliEnabled: boolean;
  agyCliEnabled: boolean;
  auggieCliEnabled: boolean;
  clineCliEnabled: boolean;
  commandCodeCliEnabled: boolean;
  grokCliEnabled: boolean;
  museCliEnabled: boolean;
  piCliEnabled: boolean;
  opencodeCliEnabled: boolean;
  opencodeV2CliEnabled: boolean;
  kiloCliEnabled: boolean;
  kiroCliEnabled: boolean;
  copilotCliEnabled: boolean;
  cliBackendEnabled: CliBackendEnabledMap;

  cliBackendToggleError: string | null;
  handleCliBackendToggle: (backend: CliPluginBackend, enabled: boolean) => Promise<void>;
}

const disabledBackends: CliBackendEnabledMap = {
  codex: false,
  claude: false,
  codebuddy: false,
  agy: false,
  auggie: false,
  cline: false,
  "command-code": false,
  grok: false,
  muse: false,
  pi: false,
  opencode: false,
  "opencode-v2": false,
  kilo: false,
  kiro: false,
  copilot: false
};


const updateSettings = {
  codex: updateCodexCompatibleCliSettings,
  claude: updateClaudeCompatibleCliSettings,
  codebuddy: updateCodebuddyCompatibleCliSettings,
  agy: updateAgyCompatibleCliSettings,
  auggie: updateAuggieCompatibleCliSettings,
  cline: updateClineCompatibleCliSettings,
  "command-code": updateCommandCodeCompatibleCliSettings,
  grok: updateGrokCompatibleCliSettings,
  muse: updateMuseCompatibleCliSettings,
  pi: updatePiCompatibleCliSettings,
  opencode: updateOpencodeCompatibleCliSettings,
  "opencode-v2": updateOpencodeV2CompatibleCliSettings,
  kilo: updateKiloCompatibleCliSettings,
  kiro: updateKiroCompatibleCliSettings,
  copilot: updateCopilotCompatibleCliSettings
};


export function useCliBackendPlugins(token: string | null): UseCliBackendPluginsResult {
  const [cliBackendEnabled, setCliBackendEnabled] = useState(disabledBackends);
  const [cliBackendToggleError, setCliBackendToggleError] = useState<string | null>(null);
  const sessionRef = useRef<{ token: string; revisions: Partial<Record<CliPluginBackend, number>>; enabled: CliBackendEnabledMap } | null>(null);

  useEffect(() => {
    const controller = new AbortController();
    const session = token ? { token, revisions: {} as Partial<Record<CliPluginBackend, number>>, enabled: { ...disabledBackends } } : null;
    sessionRef.current = session;
    setCliBackendEnabled(disabledBackends);
    setCliBackendToggleError(null);
    if (session) {
      void fetchCliBackendEnabledSettings(session.token, controller.signal).then((settings) => {
        if (controller.signal.aborted || sessionRef.current !== session) return;
        for (const backend of Object.keys(settings) as CliPluginBackend[]) {
          if (session.revisions[backend] === undefined) session.enabled[backend] = settings[backend]!;
        }
        setCliBackendEnabled({ ...session.enabled });
      });
    }
    return () => {
      controller.abort();
      if (sessionRef.current === session) sessionRef.current = null;
    };
  }, [token]);

  const handleCliBackendToggle = useCallback(
    async (backend: CliPluginBackend, enabled: boolean) => {
      const session = sessionRef.current;
      if (!token || session?.token !== token) return;
      const previous = session.enabled[backend];
      const revision = (session.revisions[backend] ?? 0) + 1;
      session.revisions[backend] = revision;
      session.enabled[backend] = enabled;
      setCliBackendEnabled({ ...session.enabled });
      setCliBackendToggleError(null);
      try {
        await updateSettings[backend](token, enabled);
      } catch (error) {
        if (sessionRef.current !== session || session.revisions[backend] !== revision) return;
        session.enabled[backend] = previous;
        setCliBackendEnabled({ ...session.enabled });
        const message = error instanceof Error ? error.message : String(error);
        setCliBackendToggleError(`CLI plugin ${backend} update: ${message}`);
      }
    },
    [token]
  );

  return {
    codexCliEnabled: cliBackendEnabled.codex,
    claudeCliEnabled: cliBackendEnabled.claude,
    codebuddyCliEnabled: cliBackendEnabled.codebuddy,
    agyCliEnabled: cliBackendEnabled.agy,
    auggieCliEnabled: cliBackendEnabled.auggie,
    clineCliEnabled: cliBackendEnabled.cline,
    commandCodeCliEnabled: cliBackendEnabled["command-code"],
    grokCliEnabled: cliBackendEnabled.grok,
    museCliEnabled: cliBackendEnabled.muse,
    piCliEnabled: cliBackendEnabled.pi,
    opencodeCliEnabled: cliBackendEnabled.opencode,
    opencodeV2CliEnabled: cliBackendEnabled["opencode-v2"],
    kiloCliEnabled: cliBackendEnabled.kilo,
    kiroCliEnabled: cliBackendEnabled.kiro,
    copilotCliEnabled: cliBackendEnabled.copilot,

    cliBackendEnabled,
    cliBackendToggleError,
    handleCliBackendToggle
  };
}
