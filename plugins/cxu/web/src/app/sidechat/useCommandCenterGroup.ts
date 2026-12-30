import { useCallback, useEffect, useRef, useState } from "react";
import { mergeCommandCenterDelta, nextCommandCenterCursor, reconcileCommandCenterSnapshot } from "./commandCenterCursor";
import {
  addCommandCenterGroupMember,
  fetchCommandCenterGroup,
  removeCommandCenterGroupMember,
  sendCommandCenterGroupMessage,
  updateCommandCenterGroupMember,
  type CommandCenterGroupMember,
  type CommandCenterGroupMessage,
  type ThreadEntry,
} from "../../state/codexClient";

export type CommandCenterGroupState = {
  members: CommandCenterGroupMember[];
  messages: CommandCenterGroupMessage[];
  loading: boolean;
  busy: boolean;
  error: string | null;
  refresh: () => Promise<void>;
  addMember: (thread: ThreadEntry, name?: string) => Promise<void>;
  removeMember: (memberId: string) => Promise<void>;
  renameMember: (memberId: string, name: string) => Promise<void>;
  setBroadcastAdmin: (memberId: string, enabled: boolean) => Promise<void>;
  send: (text: string, options: { broadcast: boolean; steer?: boolean; senderMemberId?: string }) => Promise<boolean>;
};

export function useCommandCenterGroup(input: { token: string | null }): CommandCenterGroupState {
  const { token } = input;
  const [members, setMembers] = useState<CommandCenterGroupMember[]>([]);
  const [messages, setMessages] = useState<CommandCenterGroupMessage[]>([]);
  const [loading, setLoading] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const requestSequence = useRef(0);
  const inFlight = useRef(false);
  const refreshInFlightRef = useRef<Promise<void> | null>(null);
  const refreshRef = useRef<(() => Promise<void>) | null>(null);
  const pendingRefreshRef = useRef(false);
  const mutateInFlightRef = useRef<Promise<unknown> | null>(null);
  const refreshSeqRef = useRef(0);
  // 变更纪元：写操作（加/删成员、发送）完成时递增。在途轮询若在变更前发出、
  // 响应晚于本地乐观更新到达，其快照必然不含刚入群的成员——整份丢弃并触发尾随刷新，
  // 否则 setMembers(旧快照) 会把刚 visible 的新成员覆盖掉（「加入后又不见」）。
  const mutationEpochRef = useRef(0);
  const hasLoadedRef = useRef(false);
  // 增量游标：sequence 水位 + updated_at 水位（回拨 5s 防边界遗漏）；每 20 次轮询强制全量对账一次。
  const lastSequenceRef = useRef<number | null>(null);
  const lastUpdatedAtRef = useRef(0);
  const refreshCountRef = useRef(0);
  const tokenRef = useRef<string | null>(null);

  const refresh = useCallback((): Promise<void> => {
    if (!token) {
      setMembers([]);
      setMessages([]);
      lastSequenceRef.current = null;
      lastUpdatedAtRef.current = 0;
      hasLoadedRef.current = false;
      return Promise.resolve();
    }
    if (tokenRef.current !== token) {
      tokenRef.current = token;
      lastSequenceRef.current = null;
      lastUpdatedAtRef.current = 0;
      hasLoadedRef.current = false;
    }
    // 已经有请求在途时不直接丢弃：记一个尾随刷新，等它在途请求结束后立即重跑，
    // 否则事件通知（发送/成员变更/成员回复）要等到下一次 3.5s 轮询才可见。
    if (refreshInFlightRef.current) {
      pendingRefreshRef.current = true;
      return refreshInFlightRef.current;
    }
    const seq = ++refreshSeqRef.current;
    const epochAtStart = mutationEpochRef.current;
    refreshCountRef.current += 1;
    const forceFull = lastSequenceRef.current === null || refreshCountRef.current % 20 === 0;
    // loading 只在首屏出现：轮询刷新不再让 spinner 与空态来回跳变。
    if (!hasLoadedRef.current) setLoading(true);
    const run = (async () => {
      try {
        const snapshot = await fetchCommandCenterGroup(token, forceFull ? undefined : {
          afterSequence: lastSequenceRef.current!,
          updatedSinceMs: Math.max(0, lastUpdatedAtRef.current - 5_000),
        });
        if (seq !== refreshSeqRef.current) return;
        // 在途请求早于最近一次写操作发出：快照可能落后于刚落地的变更，整份丢弃，
        // 由 finally 的尾随刷新立刻按新游标重拉（游标不动，不会跳过中间消息）。
        if (epochAtStart !== mutationEpochRef.current) {
          pendingRefreshRef.current = true;
          return;
        }
        hasLoadedRef.current = true;
        setMembers(snapshot.members);
        if (!forceFull && typeof snapshot.latestSequence === "number") {
          setMessages((current) => mergeCommandCenterDelta(current, snapshot.messages));
        } else {
          setMessages((current) => reconcileCommandCenterSnapshot(current, snapshot));
        }
        const cursor = nextCommandCenterCursor({ updatedAt: lastUpdatedAtRef.current, sequence: lastSequenceRef.current ?? 0 }, snapshot);
        lastUpdatedAtRef.current = cursor.updatedAt;
        lastSequenceRef.current = cursor.sequence;
        setError(null);
      } catch (cause) {
        if (seq !== refreshSeqRef.current) return;
        setError(cause instanceof Error ? cause.message : String(cause));
      } finally {
        if (seq === refreshSeqRef.current) setLoading(false);
        refreshInFlightRef.current = null;
        if (pendingRefreshRef.current) {
          pendingRefreshRef.current = false;
          queueMicrotask(() => { void refreshRef.current?.(); });
        }
      }
    })();
    refreshInFlightRef.current = run;
    return run;
  }, [token]);

  useEffect(() => { refreshRef.current = refresh; void refresh(); }, [refresh]);
  useEffect(() => {
    const onGroupUpdated = () => { void refresh(); };
    window.addEventListener("cxu:command-center-group-updated", onGroupUpdated);
    return () => window.removeEventListener("cxu:command-center-group-updated", onGroupUpdated);
  }, [refresh]);
  useEffect(() => {
    if (!token) return;
    const timer = window.setInterval(() => {
      if (typeof document !== "undefined" && document.visibilityState === "hidden") return;
      void refresh();
    }, 3500);
    return () => window.clearInterval(timer);
  }, [refresh, token]);

  // 串行化变更：并发的第二个操作不再被静默丢弃（旧实现直接 return，UI 以为成功），
  // 而是排队等前一个结束再执行。
  const mutate = useCallback(async <T,>(work: () => Promise<T>, apply: (value: T) => void): Promise<void> => {
    const previous = mutateInFlightRef.current;
    const run = (async () => {
      if (previous) await previous.catch(() => undefined);
      setBusy(true);
      setError(null);
      try {
        const value = await work();
        mutationEpochRef.current += 1;
        apply(value);
        await refresh();
      } catch (cause) {
        setError(cause instanceof Error ? cause.message : String(cause));
        throw cause;
      } finally {
        setBusy(false);
      }
    })();
    const tracked = run.catch(() => undefined);
    mutateInFlightRef.current = tracked;
    try {
      await run;
    } finally {
      if (mutateInFlightRef.current === tracked) mutateInFlightRef.current = null;
    }
  }, [refresh]);

  const addMember = useCallback(async (thread: ThreadEntry, name?: string) => {
    if (!token) return;
    await mutate(
      () => addCommandCenterGroupMember(token, {
        threadId: thread.id,
        ...(name?.trim() ? { name: name.trim() } : {}),
        // 服务端运行时元数据对未发过回合的对话可能还没落盘：把列表已知的字段作提示兜底。
        ...(thread.cwd ? { cwd: thread.cwd } : {}),
        ...(thread.model ? { model: thread.model } : {}),
        ...(thread.cliBackend ? { cliBackend: thread.cliBackend } : {}),
      }),
      (member) => setMembers((current) => current.some((entry) => entry.id === member.id) ? current.map((entry) => entry.id === member.id ? member : entry) : [...current, member]),
    );
  }, [mutate, token]);

  const removeMember = useCallback(async (memberId: string) => {
    if (!token) return;
    await mutate(
      () => removeCommandCenterGroupMember(token, memberId),
      () => setMembers((current) => current.filter((member) => member.id !== memberId)),
    );
  }, [mutate, token]);

  const patchMember = useCallback(async (memberId: string, patch: { name?: string; canBroadcast?: boolean }) => {
    if (!token) return;
    await mutate(
      () => updateCommandCenterGroupMember(token, memberId, patch),
      (updated) => setMembers((current) => current.map((member) => member.id === updated.id ? updated : member)),
    );
  }, [mutate, token]);

  const send = useCallback(async (rawText: string, options: { broadcast: boolean; steer?: boolean; senderMemberId?: string }): Promise<boolean> => {
    const text = rawText.trim();
    if (!token || !text || inFlight.current || members.length === 0) return false;
    inFlight.current = true;
    setBusy(true);
    setError(null);
    const requestId = `group-${Date.now().toString(36)}-${(++requestSequence.current).toString(36)}`;
    const senderMember = options.senderMemberId ? members.find((member) => member.id === options.senderMemberId) ?? null : null;
    const optimistic: CommandCenterGroupMessage = {
      id: requestId,
      sequence: messages.at(-1)?.sequence ? messages.at(-1)!.sequence + 1 : 1,
      senderType: senderMember ? "member" : "coordinator",
      senderMemberId: senderMember?.id ?? null,
      senderName: senderMember?.name ?? "指挥中心",
      threadId: null,
      turnId: null,
      itemId: null,
      text,
      status: "sent",
      deliveries: [],
      createdAt: Date.now(),
      updatedAt: Date.now(),
    };
    setMessages((current) => [...current, optimistic]);
    try {
      const result = await sendCommandCenterGroupMessage(token, { requestId, text, ...options });
      mutationEpochRef.current += 1;
      setMessages((current) => {
        const withoutOptimistic = current.filter((entry) => entry.id !== requestId);
        return [...withoutOptimistic.filter((entry) => entry.id !== result.message.id), result.message].sort((a, b) => a.sequence - b.sequence);
      });
      await refresh();
      return true;
    } catch (cause) {
      setMessages((current) => current.map((entry) => entry.id === requestId ? { ...entry, status: "failed" } : entry));
      setError(cause instanceof Error ? cause.message : String(cause));
      return false;
    } finally {
      inFlight.current = false;
      setBusy(false);
    }
  }, [members, messages, refresh, token]);

  return {
    members, messages, loading, busy, error, refresh, addMember, removeMember,
    renameMember: (memberId, name) => patchMember(memberId, { name }),
    setBroadcastAdmin: (memberId, enabled) => patchMember(memberId, { canBroadcast: enabled }),
    send,
  };
}