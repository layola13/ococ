import { useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { Box, Button, IconButton, Popover, Snackbar, Stack, Tooltip, Typography } from "@mui/material";
import ContentCopyIcon from "@mui/icons-material/ContentCopy";
import CheckIcon from "@mui/icons-material/Check";

import type { CodexSocketClient } from "../state/codexClient";
import { getThreadTuiSession } from "../threadTuiRegistry";
import { getPtyTerminalHandle } from "../ptyTerminalRegistry";
import { bindTuiToolbar } from "../app/terminal/tuiToolbar";
import type { ReplyPosition } from "../app/terminal/tuiReplyPositions";
import { bindReplyHistory, copyText, setClipboardSource } from "../app/terminal/paneClipboard";
import { bindTuiNudge, configuredReview, reviewTuiReplies, saveTuiPreferences, tuiPreferences, type TuiReply, type TuiSnapshot } from "../app/terminal/tuiFeatures";

type Props = {
  threadId: string; terminalId: string; backend: string; supported: boolean; running: boolean;
  client: CodexSocketClient; sessionToken?: string | null; restart: () => void;
};

const labels = { unsupported: "当前 CLI 不支持", off: "关闭", waiting: "等待 CLI 确认", restart: "待重启", missing: "缺少配置", active: "已生效" };

export function TuiFeatureControls({ threadId, terminalId, backend, supported, running, client, sessionToken, restart }: Props) {
  const [prefs, setPrefs] = useState(() => tuiPreferences(threadId));
  const [configured, setConfigured] = useState(configuredReview);
  const [snapshot, setSnapshot] = useState<TuiSnapshot>();
  const [menu, setMenu] = useState<{ anchor: HTMLElement; kind: "sa" | "jev" | "replies" }>();
  const [error, setError] = useState("");
  const [offline, setOffline] = useState(false);
  const [copied, setCopied] = useState("");
  const toolHost = useRef<HTMLDivElement>(null);
  const [positions, setPositions] = useState<ReplyPosition[]>([]);
  const replies = snapshot?.replies;
  const jev = prefs.jev && configured;
  useEffect(() => {
    const update = () => { setConfigured(configuredReview()); setPrefs(tuiPreferences(threadId)); };
    window.addEventListener("cxu:jev-config", update);
    window.addEventListener("storage", update);
    return () => {
      window.removeEventListener("cxu:jev-config", update);
      window.removeEventListener("storage", update);
    };
  }, [threadId]);

  useEffect(() => {
    if (!running || !supported) return;
    let stopped = false;
    let timer: number;
    let after = 0;
    let history: TuiReply[] = [];
    let configure = true;
    const current = () => !stopped && getThreadTuiSession(threadId)?.terminalId === terminalId;
    const rpc = (op: string, extra: Record<string, string | boolean | number>) => client.rpc("thread/tui/features", { threadId, terminalId, op, ...extra });
    const unbind = bindTuiNudge(threadId, (id, message) => {
      if (!current() || !jev || !tuiPreferences(threadId).jev || !configuredReview()) return;
      void rpc("nudge", { id, message }).catch(() => setError("无法确认原终端状态，已跳过督促。"));
    });
    async function sync() {
      try {
        const result = await rpc(configure ? "configure" : "read", { after, sa: prefs.sa, jev }) as unknown as TuiSnapshot;
        if (stopped) return;
        configure = false;
        setOffline(false);
        if (result.replies.length) history = [...history, ...result.replies].slice(-100);
        after = result.sequence;
        setSnapshot((previous) => previous && previous.sequence === after && previous.ready === result.ready && previous.tools === result.tools
          ? previous : { ...result, replies: history });
        if (jev) await reviewTuiReplies(threadId, sessionToken, result.pending, history, current,
          async (id) => (await rpc("claim", { id }) as { claimed: boolean }).claimed);
        if (!result.repliesSupported && ["off", "unsupported", "active"].includes(result.tools)) return;
      } catch { if (!stopped) setOffline(true); }
      if (!stopped) timer = window.setTimeout(sync, 1300);
    }
    void sync();
    return () => { stopped = true; window.clearTimeout(timer); unbind(); };
  }, [client, threadId, terminalId, supported, running, prefs.sa, prefs.jev, jev, sessionToken]);

  useEffect(() => {
    if (!replies?.length) return;
    let stop: (() => void) | undefined;
    let timer: number;
    const attach = () => {
      stop = getPtyTerminalHandle(terminalId)?.trackReplies?.(replies, setPositions);
      if (!stop) timer = window.setTimeout(attach, 500);
    };
    attach();
    return () => { window.clearTimeout(timer); stop?.(); };
  }, [replies, terminalId]);
  useEffect(() => {
    if (!copied) return;
    const timer = window.setTimeout(() => setCopied(""), 1800);
    return () => window.clearTimeout(timer);
  }, [copied]);

  const status = (kind: "sa" | "jev") => {
    if (!running) return "终端已退出";
    if (!supported) return labels.unsupported;
    if (offline || !snapshot) return "未确认";
    if (kind === "sa") return labels[snapshot.tools];
    if (!snapshot.repliesSupported) return labels.unsupported;
    return !prefs.jev ? labels.off : !configured ? labels.missing : snapshot.ready ? labels.active : labels.waiting;
  };
  const toggle = (kind: "sa" | "jev") => {
    const next = { ...prefs, [kind]: !prefs[kind] };
    try {
      saveTuiPreferences(threadId, next);
      setPrefs(next);
      setSnapshot(undefined);
    } catch { setError("无法保存线程偏好，请检查浏览器存储权限。"); }
  };
  const copy = (reply: TuiReply) => {
    const success = copied === reply.id;
    const title = success ? "已复制" : "复制回复";
    return <Tooltip title={title}><IconButton size="small" aria-label={title} onMouseDown={(event) => event.preventDefault()}
      sx={{ width: 22, height: 22, bgcolor: "background.paper" }} onClick={() => {
        setCopied("");
        void copyText(reply.text).then(() => setCopied(reply.id)).catch((reason) => setError(reason.message));
      }}>{success ? <CheckIcon sx={{ fontSize: 15 }} /> : <ContentCopyIcon sx={{ fontSize: 15 }} />}</IconButton></Tooltip>;
  };
  const root = toolHost.current?.closest<HTMLElement>("[data-tui-terminal]");
  useEffect(() => {
    const screen = root?.querySelector<HTMLElement>(".xterm-screen");
    if (!screen || !positions.length) return;
    const capture = (event: MouseEvent) => {
      const y = event.clientY - root!.getBoundingClientRect().top;
      const match = positions.find(({ top, first, last }) => y >= top - (last - first) * (screen.querySelector(".xterm-rows > div")?.clientHeight ?? 0) && y <= top + 22);
      const reply = match && replies?.[match.index];
      if (reply) setClipboardSource(event, reply);
    };
    screen.addEventListener("contextmenu", capture, true);
    return () => screen.removeEventListener("contextmenu", capture, true);
  }, [positions, root, replies]);
  const kind = menu?.kind;
  const saStatus = status("sa");
  const jevStatus = status("jev");
  useEffect(() => {
    if (!toolHost.current) return;
    return bindTuiToolbar(threadId, {
      host: toolHost.current, sa: saStatus, jev: jevStatus,
      open: (kind, anchor) => setMenu({ kind, anchor })
    });
  }, [threadId, saStatus, jevStatus]);
  useEffect(() => {
    if (!snapshot?.repliesSupported) return;
    return bindReplyHistory(terminalId, () => {
      if (toolHost.current?.isConnected) setMenu({ anchor: toolHost.current, kind: "replies" });
    });
  }, [terminalId, snapshot?.repliesSupported]);
  return <>
    <Stack ref={toolHost} direction="row" alignItems="center" data-testid="tui-session-tools" sx={{
      gap: 0.75, p: 0.5, borderRadius: 5, flexWrap: "wrap", justifyContent: "flex-end", maxWidth: "100%",
      bgcolor: "background.paper", color: "text.primary", boxShadow: 2, "&:empty": { display: "none" },
      "@container tui (max-width: 760px)": { "& [data-testid='composer-git-branch-chip'] .MuiTypography-root": { display: "none" } },
      "@container tui (max-width: 510px)": { "& [data-testid='composer-context-usage'] .MuiTypography-root": { display: "none" } }
    }} />

    {root && positions.map(({ index, top, left }) => {
      const reply = replies?.[index];
      return reply && createPortal(<Box onContextMenu={(event) => setClipboardSource(event.nativeEvent, reply)}
        sx={{ position: "absolute", top, left, zIndex: 3 }}>{copy(reply)}</Box>, root, reply.id);
    })}
    <Popover open={!!menu} anchorEl={menu?.anchor} onClose={() => setMenu(undefined)} anchorOrigin={{ vertical: "bottom", horizontal: "right" }}
      transformOrigin={{ vertical: "top", horizontal: "right" }}>
      <Stack spacing={1} sx={{ p: 1.5, width: kind === "replies" ? 460 : 310, maxWidth: "82vw", maxHeight: "62vh", overflow: "auto" }}>
        {kind === "replies" ? <>
          <Typography variant="caption">{backend} · {snapshot?.repliesSupported ? "仅显示本终端确认完成的最近 100 条回复。" : "该后端尚不支持整条复制，请在终端中选择文字。"}</Typography>
          <Button onClick={() => {
            const text = getPtyTerminalHandle(terminalId)?.selection?.();
            if (!text) return setError("请先在终端中选择文字。");
            void copyText(text).then(() => setMenu(undefined)).catch((reason) => setError(reason.message));
          }}>复制所选文字</Button>
          {replies?.map((reply) => <Box key={reply.id} sx={{ borderTop: 1, borderColor: "divider", pt: 1 }}>
            <Typography component="pre" variant="body2" sx={{ whiteSpace: "pre-wrap", overflowWrap: "anywhere", userSelect: "text" }}>{reply.text}</Typography>
            {copy(reply)}
          </Box>)}
        </> : kind && <>
          <Typography variant="subtitle2">{kind === "sa" ? "SA VM Tool · 代码增强" : "JEV · 回合评审"}</Typography>
          <Typography variant="body2">{kind === "sa" ? "仅提供已授权的文件和代码工具，不限制 CLI 自带命令。" : `仅评审新完成的回合。需在 WEB 设置中开启评审并配置模型和渠道。主动 jev_* 工具需单独授权，本开关不启用工具或压缩。${snapshot?.autoNudge ? "督促沿用 WEB 设置。" : "此 CLI 无法确认输入区空闲，不自动督促。"}`}</Typography>
          <Button disabled={!running || !snapshot || status(kind) === labels.unsupported} onClick={() => toggle(kind)}>{prefs[kind] ? "关闭" : "开启"} · {status(kind)}</Button>
          {kind === "sa" && snapshot?.tools === "restart" && <Button color="warning" onClick={() => {
            if (window.confirm("重启将中断当前任务并清除未提交输入。确认重启此终端？")) { setMenu(undefined); restart(); }
          }}>确认重启以加载工具</Button>}
          <Button onClick={() => { setMenu(undefined); window.dispatchEvent(new CustomEvent("cxu:tui-settings", { detail: { threadId, kind } })); }}>打开 WEB 设置</Button>
        </>}
      </Stack>
    </Popover>
    <Snackbar open={!!error} message={error} onClose={() => setError("")} autoHideDuration={5000} />
  </>;
}
