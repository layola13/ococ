import { useEffect, useState } from "react";
import type { CodexSocketClient } from "../../state/codexClient";

export type SwarmBoardSnapshot = {
  swarmId: string;
  title?: string;
  backend?: string;
  posts: Array<{ seq: number; agent: string; text: string; time?: string; kind?: string; channel?: string }>;
  members: Array<{ name: string; role?: string; model?: string; state?: string; wakeMode?: string; killed?: boolean; conversationId?: string }>;
};

const EMPTY: SwarmBoardSnapshot | null = null;

/**
 * Poll the agy swarm board for the active coordinator thread.
 *
 * The board lives in the agy engine's own files (`board.jsonl` + roster), so
 * it changes without any RPC notification reaching us. A slow poll while a
 * turn is live keeps the projection fresh; when nothing is running one read
 * is enough to discover a finished swarm.
 */
export function useSwarmBoard(
  client: CodexSocketClient | undefined,
  threadId: string | null,
  options: { enabled?: boolean; live?: boolean; intervalMs?: number } = {},
): SwarmBoardSnapshot | null {
  const enabled = options.enabled !== false;
  const live = options.live === true;
  const intervalMs = options.intervalMs ?? 5000;
  const [snapshot, setSnapshot] = useState<SwarmBoardSnapshot | null>(EMPTY);

  useEffect(() => {
    setSnapshot(EMPTY);
    if (!client || !threadId || !enabled) return undefined;
    let disposed = false;
    let timer: ReturnType<typeof setTimeout> | undefined;
    const read = async (): Promise<void> => {
      try {
        const result = await client.rpc("swarm/read", { threadId, limit: 200 });
        const record = result && typeof result === "object" && !Array.isArray(result)
          ? result as Record<string, unknown>
          : {};
        const swarm = record.swarm;
        if (!disposed) {
          setSnapshot(swarm && typeof swarm === "object" ? swarm as SwarmBoardSnapshot : EMPTY);
        }
      } catch {
        // A backend without swarm support simply has no board.
        if (!disposed) setSnapshot(EMPTY);
      }
      if (!disposed && live) timer = setTimeout(() => void read(), intervalMs);
    };
    void read();
    return () => {
      disposed = true;
      if (timer) clearTimeout(timer);
    };
  }, [client, enabled, intervalMs, live, threadId]);

  return snapshot;
}
