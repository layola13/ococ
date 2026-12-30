import { useEffect, useMemo, useRef, useState } from "react";
import {
  Alert,
  Avatar,
  Box,
  Button,
  Checkbox,
  Chip,
  CircularProgress,
  FormControlLabel,
  IconButton,
  MenuItem,
  MenuList,
  Paper,
  Select,
  Stack,
  TextField,
  Tooltip,
  Typography,
} from "@mui/material";
import AddIcon from "@mui/icons-material/Add";
import DeleteOutlineIcon from "@mui/icons-material/DeleteOutline";
import EditOutlinedIcon from "@mui/icons-material/EditOutlined";
import GroupsIcon from "@mui/icons-material/Groups";
import SendIcon from "@mui/icons-material/Send";
import { CliBackendIcon } from "./CliBackendIcon";
import { cliPlugin } from "../app/cli/cliPlugins";
import type { ThreadEntry } from "../state/codexClient";
import type { CommandCenterGroupState } from "../app/sidechat/useCommandCenterGroup";
import { applyGroupMention, groupMentionOptions, parseGroupMention, type GroupMentionOption } from "../app/sidechat/groupMention";
import type { TranslateFn } from "../i18n";

type Props = {
  group: CommandCenterGroupState;
  openThreads: ThreadEntry[];
  currentUserIsAdmin: boolean;
  /** 主窗口当前打开的对话 id：候选里标记「当前打开」，并提供一键拉入。 */
  activeThreadId?: string | null;
  activeMemberId?: string | null;
  t: TranslateFn;
  onOpenThread: (threadId: string) => void;
};

function statusColor(status: string): "success" | "error" | "warning" | "default" {
  if (status === "running" || status === "queued") return "warning";
  if (status === "completed" || status === "sent") return "success";
  if (status === "failed") return "error";
  return "default";
}

function memberInitial(name: string): string {
  return Array.from(name.trim())[0]?.toLocaleUpperCase() ?? "?";
}

export function CommandCenterGroupChat({ group, openThreads, currentUserIsAdmin, activeThreadId, activeMemberId, t, onOpenThread }: Props) {
  const [draft, setDraft] = useState("");
  const [selectedThreadId, setSelectedThreadId] = useState("");
  const [broadcast, setBroadcast] = useState(false);
  const [steer, setSteer] = useState(false);
  const [senderMemberId, setSenderMemberId] = useState("");
  const [renamingMemberId, setRenamingMemberId] = useState<string | null>(null);
  const [renameDraft, setRenameDraft] = useState("");
  const [dismissedError, setDismissedError] = useState<string | null>(null);
  const [hiddenFailedIds, setHiddenFailedIds] = useState<ReadonlySet<string>>(new Set());
  // @ 提及弹出层：光标前正在输入的 @ 片段（start/query）+ 高亮下标；Esc 关闭后同一片段不再弹出。
  const [mention, setMention] = useState<{ start: number; query: string; index: number } | null>(null);
  const [dismissedMentionKey, setDismissedMentionKey] = useState<string | null>(null);
  const inputRef = useRef<HTMLInputElement | HTMLTextAreaElement | null>(null);
  const mentionOptions = useMemo(
    () => (mention ? groupMentionOptions(group.members, mention.query) : []),
    [group.members, mention],
  );
  const syncMention = (value: string, caret: number) => {
    const parsed = parseGroupMention(value.slice(0, caret));
    if (!parsed || `${parsed.start}:${parsed.query}` === dismissedMentionKey) {
      setMention(null);
      return;
    }
    setMention((current) => ({
      start: parsed.start,
      query: parsed.query,
      index: current && current.start === parsed.start ? Math.min(current.index, Math.max(0, groupMentionOptions(group.members, parsed.query).length - 1)) : 0,
    }));
  };
  const selectMention = (option: GroupMentionOption) => {
    if (!mention) return;
    const caret = inputRef.current?.selectionStart ?? draft.length;
    const applied = applyGroupMention(draft, mention.start, caret, option.name);
    setDraft(applied.text);
    setMention(null);
    requestAnimationFrame(() => {
      inputRef.current?.focus();
      inputRef.current?.setSelectionRange(applied.caret, applied.caret);
    });
  };
  // 群固定同一工作区：选成员时先按工作区预过滤，选错工作区不必等服务端 400。
  // cwd 归一化比较（斜杠/大小写）；线程 cwd 缺失时无法证明不符，保持可选。
  const eligibleThreads = useMemo(() => {
    const groupCwd = group.members[0]?.cwd ? group.members[0].cwd.replace(/\\/g, "/").replace(/\/+$/, "").toLowerCase() : null;
    return openThreads.filter((thread) => {
      if (group.members.some((member) => member.threadId === thread.id)) return false;
      // SSH/自主远程线程服务端明确拒绝入群，前端直接不可选。
      if (thread.workspaceMode === "ssh" || thread.remoteExecutionMode === "autonomous") return false;
      if (!groupCwd || !thread.cwd) return true;
      return thread.cwd.replace(/\\/g, "/").replace(/\/+$/, "").toLowerCase() === groupCwd;
    });
  }, [group.members, openThreads]);
  // 发送者身份随成员删除而失效时立即回到协调者，避免残留 id 发送得 404。
  useEffect(() => {
    if (senderMemberId && !group.members.some((member) => member.id === senderMemberId)) setSenderMemberId("");
  }, [group.members, senderMemberId]);
  const scrollRef = useRef<HTMLDivElement | null>(null);
  const lastMessage = group.messages[group.messages.length - 1];
  // Stick to the newest message while the reader is already at (or near)
  // the bottom; reading history above must not be yanked down by polls.
  useEffect(() => {
    const el = scrollRef.current;
    if (!el) return;
    const nearBottom = el.scrollHeight - el.scrollTop - el.clientHeight < 160;
    if (nearBottom) el.scrollTop = el.scrollHeight;
  }, [lastMessage?.id, lastMessage?.text, lastMessage?.status]);

  const submit = async () => {
    if (!draft.trim() || group.busy || group.members.length === 0) return;
    const sent = await group.send(draft, { broadcast, steer, ...(senderMemberId ? { senderMemberId } : {}) });
    if (sent) setDraft("");
  };

  return (
    <Box data-testid="command-center-group-chat" sx={{ display: "grid", gridTemplateRows: "auto auto minmax(0, 1fr) auto", minHeight: 0, height: "100%" }}>
      <Stack direction="row" alignItems="center" spacing={1} sx={{ px: 1.5, py: 1, borderBottom: "1px solid", borderColor: "divider" }}>
        <GroupsIcon fontSize="small" color="primary" />
        <Typography variant="subtitle2" sx={{ flex: 1 }}>{t("sidechat.groupTitle")}</Typography>
        <Typography variant="caption" color="text.secondary">{t("sidechat.groupMemberCount", { count: group.members.length })}</Typography>
      </Stack>

      {/* 错误固定在滚动区外：放在可滚动列表顶部时，停留在底部读消息根本看不到入群失败原因。
          容器恒存在（无错误时为空行），保证下方 minmax(0,1fr) 滚动区行号不变。 */}
      <Box sx={{ px: { xs: 1, sm: 2 }, pt: group.error && group.error !== dismissedError ? 1 : 0 }}>
        {group.error && group.error !== dismissedError ? <Alert severity="error" onClose={() => setDismissedError(group.error)}>{group.error}</Alert> : null}
      </Box>

      <Box ref={scrollRef} sx={{ minHeight: 0, overflowY: "auto", px: { xs: 1, sm: 2 }, py: 1.5 }}>
        <Stack spacing={1.5} sx={{ width: "min(860px, 100%)", mx: "auto" }}>
          {group.loading && group.messages.length === 0 ? <Box sx={{ display: "grid", placeItems: "center", minHeight: 120 }}><CircularProgress size={24} /></Box> : null}
          {!group.loading && group.members.length === 0 ? (
            <Box sx={{ py: 5, textAlign: "center" }}>
              <GroupsIcon sx={{ color: "text.disabled", fontSize: 32, mb: 1 }} />
              <Typography variant="body2" color="text.secondary">{t("sidechat.groupEmpty")}</Typography>
            </Box>
          ) : null}

          {group.messages.filter((message) => !hiddenFailedIds.has(message.id)).map((message) => (
            <Box key={message.id} sx={{ display: "flex", justifyContent: message.senderType === "coordinator" ? "flex-end" : "flex-start", gap: 1 }}>
              {message.senderType === "member" ? (
                <Tooltip title={t("sidechat.groupOpenMember")}>
                  <Avatar
                    onClick={() => message.threadId && onOpenThread(message.threadId)}
                    sx={{ width: 30, height: 30, cursor: message.threadId ? "pointer" : "default", bgcolor: "action.selected" }}
                    data-testid={`group-message-avatar-${message.senderMemberId ?? message.id}`}
                  >
                    {(() => {
                      const author = group.members.find((member) => member.id === message.senderMemberId);
                      return author ? <CliBackendIcon cliBackend={author.cliBackend} size={18} /> : memberInitial(message.senderName);
                    })()}
                  </Avatar>
                </Tooltip>
              ) : null}
              <Box sx={{ maxWidth: "88%", minWidth: 0 }}>
                <Stack direction="row" spacing={0.75} alignItems="center" sx={{ mb: 0.35, justifyContent: message.senderType === "coordinator" ? "flex-end" : "flex-start" }}>
                  <Typography variant="caption" color="text.secondary">{message.senderName}</Typography>
                  <Typography variant="caption" color="text.disabled">{new Date(message.createdAt).toLocaleTimeString()}</Typography>
                </Stack>
                <Box
                  onClick={message.status === "failed" && message.senderType === "coordinator" ? () => {
                    // 失败气泡回收：文本回填输入框供修改重发，本地不再纠缠这条失败项。
                    setDraft((current) => current || message.text);
                    setHiddenFailedIds((current) => new Set(current).add(message.id));
                  } : undefined}
                  title={message.status === "failed" && message.senderType === "coordinator" ? t("sidechat.groupRetryHint") : undefined}
                  sx={{ px: 1.25, py: 0.85, bgcolor: message.senderType === "coordinator" ? "action.selected" : "background.paper", border: "1px solid", borderColor: "divider", borderRadius: 1, overflowWrap: "anywhere", cursor: message.status === "failed" && message.senderType === "coordinator" ? "pointer" : "default" }}
                >
                  <Typography variant="body2" sx={{ whiteSpace: "pre-wrap" }}>{message.text}</Typography>
                  {message.deliveries.length > 0 ? (
                    <Stack direction="row" spacing={0.5} flexWrap="wrap" useFlexGap sx={{ mt: 0.75 }}>
                      {message.deliveries.map((delivery) => {
                        const member = group.members.find((entry) => entry.id === delivery.memberId);
                        return <Chip key={delivery.memberId} size="small" color={statusColor(delivery.status)} variant="outlined" icon={<CliBackendIcon cliBackend={member?.cliBackend} size={14} />} label={`${member?.name ?? t("sidechat.groupMember")} · ${t(`sidechat.groupStatus.${delivery.status}`)}`} title={delivery.error ?? undefined} />;
                      })}
                    </Stack>
                  ) : message.senderType === "coordinator" ? (
                    <Chip size="small" color={statusColor(message.status)} variant="outlined" label={t(`sidechat.groupStatus.${message.status}`)} sx={{ mt: 0.75 }} />
                  ) : null}
                </Box>
              </Box>
            </Box>
          ))}
        </Stack>
      </Box>

      <Box sx={{ px: { xs: 1, sm: 2 }, py: 1, borderTop: "1px solid", borderColor: "divider" }}>
        <Box sx={{ width: "min(860px, 100%)", mx: "auto" }}>
          <Stack direction="row" spacing={0.75} alignItems="center" sx={{ mb: 0.75, overflowX: "auto" }} data-testid="command-center-group-members">
            {group.members.map((member) => {
              const active = activeMemberId === member.id;
              return (
                <Chip
                  key={member.id}
                  size="small"
                  clickable
                  onClick={() => onOpenThread(member.threadId)}
                  data-testid={`command-center-group-member-${member.id}`}
                  avatar={<Avatar><CliBackendIcon cliBackend={member.cliBackend} size={16} /></Avatar>}
                  label={`${member.name}${member.threadId === activeThreadId ? ` · ${t("sidechat.groupCurrentThread")}` : ""}${member.canBroadcast ? " · @all" : ""}`}
                  color={active ? "primary" : "default"}
                  variant={active ? "filled" : "outlined"}
                />
              );
            })}
            {eligibleThreads.length > 0 ? (
              <Stack direction="row" spacing={0.5} alignItems="center">
                {(() => {
                  const currentThread = activeThreadId ? eligibleThreads.find((entry) => entry.id === activeThreadId) : undefined;
                  return currentThread ? (
                    <Button size="small" variant="outlined" disabled={group.busy} data-testid="command-center-group-add-current" sx={{ whiteSpace: "nowrap" }} onClick={() => { void group.addMember(currentThread).catch(() => undefined); }}>
                      {t("sidechat.groupAddCurrentThread")}
                    </Button>
                  ) : null;
                })()}
                <Select size="small" displayEmpty value={selectedThreadId} onChange={(event) => setSelectedThreadId(String(event.target.value))} sx={{ minWidth: 170, maxWidth: 280 }} inputProps={{ "aria-label": t("sidechat.groupSelectThread") }}>
                  <MenuItem value=""><em>{t("sidechat.groupSelectThread")}</em></MenuItem>
                  {eligibleThreads.map((thread) => {
                    const primary = thread.name ?? thread.title ?? (thread.cliBackend ? cliPlugin(thread.cliBackend).label : t("sidechat.groupMember"));
                    const preview = thread.preview && thread.preview !== primary ? ` · ${thread.preview.slice(0, 24)}` : "";
                    const current = thread.id === activeThreadId ? `● ${t("sidechat.groupCurrentThread")} · ` : "";
                    return <MenuItem key={thread.id} value={thread.id}><Stack direction="row" spacing={0.75} alignItems="center"><CliBackendIcon cliBackend={thread.cliBackend} size={16} /><span>{`${current}${primary} · ${thread.model ?? thread.id.slice(0, 8)} · #${thread.id.slice(0, 8)}${preview}`}</span></Stack></MenuItem>;
                  })}
                </Select>
                <Tooltip title={t("sidechat.groupAddMember")}><span><IconButton size="small" disabled={!selectedThreadId || group.busy} onClick={() => { const thread = eligibleThreads.find((entry) => entry.id === selectedThreadId); if (!thread) return; void group.addMember(thread).then(() => setSelectedThreadId("")).catch(() => undefined); }}><AddIcon fontSize="small" /></IconButton></span></Tooltip>
              </Stack>
            ) : null}
          </Stack>
            {currentUserIsAdmin ? (
            <Stack direction="row" spacing={0.5} flexWrap="wrap" useFlexGap sx={{ mb: 0.75 }}>
              {group.members.map((member) => (
                <Stack key={`permissions-${member.id}`} direction="row" alignItems="center" spacing={0.25} sx={{ borderBottom: "1px solid", borderColor: "divider" }}>
                  {renamingMemberId === member.id ? (
                    <TextField
                      autoFocus size="small" variant="standard" value={renameDraft}
                      inputProps={{ "aria-label": t("sidechat.groupRenameMember") }}
                      onChange={(event) => setRenameDraft(event.target.value)}
                      onKeyDown={(event) => {
                        if (event.key === "Enter") {
                          event.preventDefault();
                          void group.renameMember(member.id, renameDraft).then(() => setRenamingMemberId(null)).catch(() => undefined);
                        }
                        if (event.key === "Escape") setRenamingMemberId(null);
                      }}
                    />
                  ) : <Typography variant="caption" color="text.secondary">{member.name}</Typography>}
                  <FormControlLabel control={<Checkbox size="small" checked={member.canBroadcast} disabled={group.busy} onChange={(event) => void group.setBroadcastAdmin(member.id, event.target.checked).catch(() => undefined)} />} label={<Typography variant="caption">{t("sidechat.groupCanBroadcast")}</Typography>} />
                  <Tooltip title={t("sidechat.groupRenameMember")}><IconButton size="small" onClick={() => { setRenamingMemberId(member.id); setRenameDraft(member.name); }}><EditOutlinedIcon sx={{ fontSize: 16 }} /></IconButton></Tooltip>
                  <Tooltip title={t("sidechat.groupRemoveMember")}><IconButton size="small" disabled={group.busy} onClick={() => void group.removeMember(member.id).catch(() => undefined)}><DeleteOutlineIcon sx={{ fontSize: 16 }} /></IconButton></Tooltip>
                </Stack>
              ))}
            </Stack>
          ) : null}
          <Stack direction="row" spacing={0.75} alignItems="flex-end">
            {currentUserIsAdmin ? (
              <Select size="small" value={senderMemberId} displayEmpty onChange={(event) => setSenderMemberId(String(event.target.value))} inputProps={{ "aria-label": t("sidechat.groupSpeaker") }} sx={{ minWidth: 145, maxWidth: 180 }}>
                <MenuItem value="">{t("sidechat.groupCoordinator")}</MenuItem>
                {group.members.filter((member) => member.canBroadcast).map((member) => <MenuItem key={member.id} value={member.id}>{member.name}</MenuItem>)}
              </Select>
            ) : null}
            <Box sx={{ position: "relative", flex: 1, minWidth: 0 }}>
              <TextField
                fullWidth multiline maxRows={5} size="small" value={draft}
                inputRef={inputRef}
                placeholder={group.members.length ? t("sidechat.groupPlaceholder") : t("sidechat.groupAddMemberFirst")}
                disabled={group.members.length === 0 || group.busy}
                inputProps={{ "aria-label": t("sidechat.groupInput"), "data-testid": "command-center-group-input" }}
                onChange={(event) => { setDraft(event.target.value); syncMention(event.target.value, event.currentTarget.selectionStart ?? event.target.value.length); }}
                onSelect={() => syncMention(draft, inputRef.current?.selectionStart ?? draft.length)}
                onKeyDown={(event) => {
                  if (mention && mentionOptions.length > 0) {
                    if (event.key === "ArrowDown" || event.key === "ArrowUp") {
                      event.preventDefault();
                      const delta = event.key === "ArrowDown" ? 1 : -1;
                      setMention((current) => current ? { ...current, index: (current.index + delta + mentionOptions.length) % mentionOptions.length } : current);
                      return;
                    }
                    if (event.key === "Enter" || event.key === "Tab") {
                      event.preventDefault();
                      const option = mentionOptions[Math.min(mention.index, mentionOptions.length - 1)];
                      if (option) selectMention(option);
                      return;
                    }
                    if (event.key === "Escape") {
                      event.preventDefault();
                      setDismissedMentionKey(`${mention.start}:${mention.query}`);
                      setMention(null);
                      return;
                    }
                  }
                  if (event.key === "Enter" && !event.shiftKey) { event.preventDefault(); void submit(); }
                }}
              />
              {mention && mentionOptions.length > 0 ? (
                <Paper elevation={6} data-testid="command-center-group-mentions" sx={{ position: "absolute", left: 0, bottom: "100%", mb: 0.5, zIndex: 1300, minWidth: 200, maxWidth: 320, maxHeight: 240, overflowY: "auto" }}>
                  <MenuList dense>
                    {mentionOptions.map((option, index) => {
                      const member = option.kind === "member" ? group.members.find((entry) => entry.name === option.name) : undefined;
                      return (
                        <MenuItem
                          key={`${option.kind}:${option.name}`}
                          selected={index === mention.index}
                          data-testid={`command-center-group-mention-${option.kind === "all" ? "all" : option.name}`}
                          onMouseEnter={() => setMention((current) => current ? { ...current, index } : current)}
                          onMouseDown={(event) => event.preventDefault()}
                          onClick={() => selectMention(option)}
                        >
                          {option.kind === "all" ? (
                            <Stack direction="row" spacing={0.75} alignItems="center">
                              <GroupsIcon fontSize="small" />
                              <span>@all</span>
                              <Typography variant="caption" color="text.secondary">{t("sidechat.groupMentionAll")}</Typography>
                            </Stack>
                          ) : (
                            <Stack direction="row" spacing={0.75} alignItems="center">
                              <CliBackendIcon cliBackend={member?.cliBackend} size={16} />
                              <span>@{option.name}</span>
                              {member?.canBroadcast ? <Typography variant="caption" color="text.secondary">@all</Typography> : null}
                            </Stack>
                          )}
                        </MenuItem>
                      );
                    })}
                  </MenuList>
                </Paper>
              ) : null}
            </Box>
            {currentUserIsAdmin ? <FormControlLabel control={<Checkbox size="small" checked={broadcast} onChange={(event) => setBroadcast(event.target.checked)} />} label={<Typography variant="caption">@all</Typography>} /> : null}
            {currentUserIsAdmin ? <FormControlLabel control={<Checkbox size="small" checked={steer} onChange={(event) => setSteer(event.target.checked)} />} label={<Typography variant="caption">{t("sidechat.groupSteer")}</Typography>} /> : null}
            <Tooltip title={t("sidechat.send")}><span><IconButton color="primary" disabled={!draft.trim() || group.busy || group.members.length === 0} onClick={() => void submit()} data-testid="command-center-group-send"><SendIcon /></IconButton></span></Tooltip>
          </Stack>
        </Box>
      </Box>
    </Box>
  );
}