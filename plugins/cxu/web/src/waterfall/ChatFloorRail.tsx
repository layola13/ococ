import { memo, useCallback, useEffect, useRef, useState, type PointerEvent as ReactPointerEvent } from "react";
import { Box, ButtonBase, CircularProgress, IconButton, Paper, Stack, TextField, Tooltip, Typography } from "@mui/material";
import { alpha } from "@mui/material/styles";
import DragIndicatorIcon from "@mui/icons-material/DragIndicator";
import FormatListBulletedIcon from "@mui/icons-material/FormatListBulleted";
import KeyboardArrowRightIcon from "@mui/icons-material/KeyboardArrowRight";
import ScheduleIcon from "@mui/icons-material/Schedule";
import { useVirtualizer } from "@tanstack/react-virtual";
import type { TranslateFn } from "../i18n";
import { deleteScheduledTask, listScheduledTasks, runScheduledTask, setScheduledTaskEnabled, updateScheduledTask, type ScheduledTaskRecord } from "../state/codexClient";

export type ChatFloorEntry = {
  rowIndex: number;
  index: number;
  label: string;
};

type Props = {
  floors: ChatFloorEntry[];
  activeFloorIndex: number | null;
  onJump: (rowIndex: number) => void;
  token?: string | null;
  t?: TranslateFn;
  refreshKey?: number;
};

type RailTab = "prompts" | "scheduled";

type DragSession = {
  pointerId: number;
  startY: number;
  startOffset: number;
  maxOffset: number;
  nextOffset: number;
  moved: boolean;
};

const DRAG_THRESHOLD_PX = 4;

const COLLAPSED_STORAGE_KEY = "codex-ultra:prompt-rail-collapsed";
const OFFSET_STORAGE_KEY = "codex-ultra:prompt-rail-offset";
const TAB_STORAGE_KEY = "codex-ultra:waterfall-rail-tab";

function scheduleLabel(task: ScheduledTaskRecord): string {
  const s = task.schedule;
  const when = s.kind === "every" ? `every ${s.seconds}s` : s.kind === "at" ? `once ${new Date(s.atMs).toLocaleString()}` : `${s.expression}${s.timezone ? ` (${s.timezone})` : ""}`;
  const kind = task.kind === "patrol" ? "巡航" : "任务";
  const focus = task.meta?.focus ? ` · ${task.meta.focus.slice(0, 40)}` : "";
  const state = task.enabled ? "" : " · 已停用";
  return `${kind} ${task.name} · ${when}${focus}${state}`;
}

function scheduleEditText(task: ScheduledTaskRecord): string {
  const s = task.schedule;
  return s.kind === "every" ? String(s.seconds) : s.kind === "at" ? String(s.atMs) : s.expression;
}

function fmtTime(ms: number | null | undefined): string {
  return ms ? new Date(ms).toLocaleString() : "—";
}

export const ChatFloorRail = memo(function ChatFloorRail({ floors, activeFloorIndex, onJump, token, t, refreshKey = 0 }: Props) {
  const paperRef = useRef<HTMLDivElement | null>(null);
  const scrollRef = useRef<HTMLDivElement | null>(null);
  const dragSessionRef = useRef<DragSession | null>(null);
  const suppressClickRef = useRef(false);
  const suppressAutoFollowUntilRef = useRef(0);
  const [collapsed, setCollapsed] = useState(() => readStoredBoolean(COLLAPSED_STORAGE_KEY, false));
  const [verticalOffset, setVerticalOffset] = useState(() => readStoredNumber(OFFSET_STORAGE_KEY, 0));
  const [dragging, setDragging] = useState(false);
  const [activeTab, setActiveTab] = useState<RailTab>(() => {
    try {
      const stored = window.localStorage.getItem(TAB_STORAGE_KEY);
      if (stored === "prompts" || stored === "scheduled") return stored;
    } catch {}
    return floors.length >= 2 ? "prompts" : "scheduled";
  });
  const [tasks, setTasks] = useState<ScheduledTaskRecord[]>([]);
  const [tasksBusy, setTasksBusy] = useState(false);
  const [taskActionBusyId, setTaskActionBusyId] = useState<string | null>(null);
  const [taskActionError, setTaskActionError] = useState<string | null>(null);
  const [editingTaskId, setEditingTaskId] = useState<string | null>(null);
  const [editPrompt, setEditPrompt] = useState("");
  const [editSchedule, setEditSchedule] = useState("");
  const virtualizer = useVirtualizer({
    count: floors.length,
    getScrollElement: () => scrollRef.current,
    getItemKey: (index) => floors[index]?.index ?? index,
    estimateSize: () => 27,
    overscan: 6
  });
  const activeListIndex = activeFloorIndex == null ? -1 : floors.findIndex((floor) => floor.index === activeFloorIndex);
  const hasScheduledTab = Boolean(token);

  const loadTasks = useCallback(async () => {
    if (!token) return;
    setTasksBusy(true);
    try { setTasks(await listScheduledTasks(token)); }
    catch { setTasks([]); }
    finally { setTasksBusy(false); }
  }, [token]);

  useEffect(() => { void loadTasks(); }, [loadTasks, refreshKey]);

  useEffect(() => {
    if (!token) return;
    const timer = window.setInterval(() => { void loadTasks(); }, 30_000);
    return () => window.clearInterval(timer);
  }, [loadTasks, token]);

  useEffect(() => {
    if (collapsed || activeTab !== "prompts" || activeListIndex < 0 || performance.now() < suppressAutoFollowUntilRef.current) {
      return;
    }
    const timer = window.setTimeout(() => {
      virtualizer.scrollToIndex(activeListIndex, { align: "center" });
    }, 120);
    return () => window.clearTimeout(timer);
  }, [activeListIndex, activeTab, collapsed, virtualizer]);

  useEffect(() => {
    const clampOffset = () => {
      const paper = paperRef.current;
      const container = paper?.closest<HTMLElement>('[data-testid="chat-waterfall-scroll"]');
      if (!paper || !container) {
        return;
      }
      const nextOffset = clamp(verticalOffset, 0, Math.max(0, container.clientHeight - paper.offsetHeight - 24));
      if (nextOffset !== verticalOffset) {
        setVerticalOffset(nextOffset);
        storeNumber(OFFSET_STORAGE_KEY, nextOffset);
      }
    };
    clampOffset();
    window.addEventListener("resize", clampOffset);
    return () => window.removeEventListener("resize", clampOffset);
  }, [collapsed, verticalOffset]);

  useEffect(() => {
    const cancelDrag = () => {
      const session = dragSessionRef.current;
      if (!session) return;
      dragSessionRef.current = null;
      const handle = paperRef.current?.querySelector<HTMLElement>('[data-testid="chat-floor-drag-handle"]');
      if (handle?.hasPointerCapture(session.pointerId)) handle.releasePointerCapture(session.pointerId);
      if (paperRef.current) paperRef.current.style.transform = `translateY(${verticalOffset}px)`;
      setDragging(false);
    };
    const onVisibilityChange = () => { if (document.visibilityState !== "visible") cancelDrag(); };
    window.addEventListener("blur", cancelDrag);
    document.addEventListener("visibilitychange", onVisibilityChange);
    return () => {
      cancelDrag();
      window.removeEventListener("blur", cancelDrag);
      document.removeEventListener("visibilitychange", onVisibilityChange);
    };
  }, [verticalOffset]);

  if (floors.length < 2 && !hasScheduledTab) {
    return null;
  }

  const selectTab = (tab: RailTab) => {
    setActiveTab(tab);
    try { window.localStorage.setItem(TAB_STORAGE_KEY, tab); } catch {}
  };

  const toggleCollapsed = () => {
    const next = !collapsed;
    suppressAutoFollowUntilRef.current = performance.now() + 800;
    setCollapsed(next);
    storeBoolean(COLLAPSED_STORAGE_KEY, next);
  };

  const beginDrag = (event: ReactPointerEvent<HTMLDivElement>) => {
    if (event.button !== 0) {
      return;
    }
    const paper = paperRef.current;
    const container = paper?.closest<HTMLElement>('[data-testid="chat-waterfall-scroll"]');
    if (!paper || !container) {
      return;
    }
    const maxOffset = Math.max(0, container.clientHeight - paper.offsetHeight - 24);
    const startOffset = clamp(verticalOffset, 0, maxOffset);
    dragSessionRef.current = {
      pointerId: event.pointerId,
      startY: event.clientY,
      startOffset,
      maxOffset,
      nextOffset: startOffset,
      moved: false
    };
    suppressAutoFollowUntilRef.current = performance.now() + 1_200;
  };

  const moveDrag = (event: ReactPointerEvent<HTMLDivElement>) => {
    const session = dragSessionRef.current;
    const paper = paperRef.current;
    if (!session || session.pointerId !== event.pointerId || !paper) {
      return;
    }
    if (!session.moved) {
      if (Math.abs(event.clientY - session.startY) < DRAG_THRESHOLD_PX) {
        return;
      }
      session.moved = true;
      setDragging(true);
      event.currentTarget.setPointerCapture(event.pointerId);
    }
    session.nextOffset = clamp(session.startOffset + event.clientY - session.startY, 0, session.maxOffset);
    paper.style.transform = `translateY(${session.nextOffset}px)`;
    event.preventDefault();
  };

  const endDrag = (event: ReactPointerEvent<HTMLDivElement>) => {
    const session = dragSessionRef.current;
    if (!session || session.pointerId !== event.pointerId) {
      return;
    }
    dragSessionRef.current = null;
    if (!session.moved) {
      return;
    }
    if (event.currentTarget.hasPointerCapture(event.pointerId)) {
      event.currentTarget.releasePointerCapture(event.pointerId);
    }
    suppressClickRef.current = true;
    window.setTimeout(() => { suppressClickRef.current = false; }, 0);
    setDragging(false);
    setVerticalOffset(session.nextOffset);
    storeNumber(OFFSET_STORAGE_KEY, session.nextOffset);
  };

  const consumeClickSuppression = () => {
    if (!suppressClickRef.current) {
      return false;
    }
    suppressClickRef.current = false;
    return true;
  };

  const withTaskBusy = async (id: string, fn: () => Promise<void>) => {
    if (!token) return;
    setTaskActionBusyId(id);
    setTaskActionError(null);
    try { await fn(); }
    catch (error) { setTaskActionError(error instanceof Error ? error.message : String(error)); }
    finally { setTaskActionBusyId(null); await loadTasks(); }
  };
  const runNow = (id: string) => withTaskBusy(id, async () => { await runScheduledTask(token!, id); });
  const remove = (id: string) => {
    if (!window.confirm("删除这个定时任务？正在运行的任务会被中止。")) return;
    void withTaskBusy(id, async () => { await deleteScheduledTask(token!, id); });
  };
  const toggleEnabled = (task: ScheduledTaskRecord) => void withTaskBusy(task.id, async () => { await setScheduledTaskEnabled(token!, task.id, !task.enabled); });
  const beginEdit = (task: ScheduledTaskRecord) => {
    setEditingTaskId(task.id);
    setEditPrompt(task.prompt);
    setEditSchedule(scheduleEditText(task));
  };
  const saveEdit = (task: ScheduledTaskRecord) => void withTaskBusy(task.id, async () => {
    const text = editSchedule.trim();
    const patch: Parameters<typeof updateScheduledTask>[2] = { prompt: editPrompt };
    if (/^\d+$/.test(text)) {
      const n = Number(text);
      if (task.schedule.kind === "at" || n > 30 * 24 * 3600) patch.atMs = n;
      else patch.everySeconds = n;
    } else {
      patch.cron = text;
    }
    await updateScheduledTask(token!, task.id, patch);
    setEditingTaskId(null);
  });

  const tabSx = (selected: boolean) => ({
    px: 0.6,
    py: 0.15,
    borderRadius: 0.75,
    whiteSpace: "nowrap" as const,
    font: "inherit",
    fontSize: 11,
    fontWeight: 800,
    color: selected ? "primary.main" : "text.secondary",
    bgcolor: selected ? (theme: any) => alpha(theme.palette.primary.main, theme.palette.mode === "dark" ? 0.18 : 0.1) : "transparent",
    "&:hover": { bgcolor: "action.hover" }
  });

  return (
    <Paper
      ref={paperRef}
      data-testid="chat-floor-rail"
      data-collapsed={collapsed ? "true" : "false"}
      data-dragging={dragging ? "true" : "false"}
      variant="outlined"
      sx={{
        width: collapsed ? 46 : 280,
        maxHeight: collapsed ? 44 : "min(52vh, 420px)",
        overflow: "hidden",
        borderRadius: 1,
        bgcolor: "background.paper",
        boxShadow: (theme) => theme.customShadows?.z4,
        transform: `translateY(${verticalOffset}px)`,
        transition: dragging ? "none" : "width 140ms ease, max-height 140ms ease, background-color 140ms ease",
        willChange: dragging ? "transform" : "auto"
      }}
    >
      <Stack spacing={0.25} sx={{ p: 0.5 }}>
        <Stack
          direction="row"
          spacing={collapsed ? 0 : 0.5}
          alignItems="center"
          data-testid="chat-floor-drag-handle"
          onPointerDown={beginDrag}
          onPointerMove={moveDrag}
          onPointerUp={endDrag}
          onPointerCancel={endDrag}
          sx={{
            px: collapsed ? 0 : 0.25,
            minHeight: 32,
            cursor: dragging ? "grabbing" : "grab",
            userSelect: "none",
            touchAction: "none"
          }}
        >
          <DragIndicatorIcon
            data-testid="chat-floor-collapsed-drag-grip"
            sx={{
              width: collapsed ? 10 : 16,
              fontSize: collapsed ? 12 : 16,
              color: "text.disabled",
              flexShrink: 0
            }}
          />
          {!collapsed && <FormatListBulletedIcon sx={{ fontSize: 17, color: "text.secondary", flexShrink: 0 }} />}
          {!collapsed && (
            <Stack direction="row" spacing={0.25} alignItems="center" sx={{ flex: 1, minWidth: 0, overflow: "hidden" }}>
              <ButtonBase
                data-testid="waterfall-rail-tab-prompts"
                onClick={() => { if (!consumeClickSuppression()) selectTab("prompts"); }}
                sx={tabSx(activeTab === "prompts")}
              >
                Prompts
              </ButtonBase>
              {hasScheduledTab && (
                <ButtonBase
                  data-testid="waterfall-rail-tab-scheduled"
                  onClick={() => { if (!consumeClickSuppression()) selectTab("scheduled"); }}
                  sx={tabSx(activeTab === "scheduled")}
                >
                  <ScheduleIcon sx={{ fontSize: 13, mr: 0.35 }} />
                  {t ? t("scheduled.title") : "Scheduled"} ({tasks.length})
                </ButtonBase>
              )}
              {tasksBusy && activeTab === "scheduled" ? <CircularProgress size={12} /> : null}
            </Stack>
          )}
          <Tooltip title={collapsed ? "Expand prompts" : "Minimize prompts"}>
            <IconButton
              size="small"
              aria-label={collapsed ? "Expand prompts" : "Minimize prompts"}
              data-testid="chat-floor-collapse-toggle"
              onClick={() => { if (!consumeClickSuppression()) toggleCollapsed(); }}
              sx={{ width: collapsed ? 28 : 26, height: collapsed ? 28 : 26, ml: 0, flexShrink: 0 }}
            >
              {collapsed ? <FormatListBulletedIcon sx={{ fontSize: 17 }} /> : <KeyboardArrowRightIcon fontSize="small" />}
            </IconButton>
          </Tooltip>
        </Stack>
        {!collapsed && activeTab === "prompts" && (
          <Box
            ref={scrollRef}
            data-testid="chat-floor-scroll"
            onPointerDown={() => {
              suppressAutoFollowUntilRef.current = performance.now() + 1_200;
            }}
            sx={{
              height: "calc(min(52vh, 420px) - 40px)",
              overflowY: "auto",
              overflowX: "hidden",
              pr: 0.25,
              contain: "strict"
            }}
          >
            <Box sx={{ position: "relative", height: virtualizer.getTotalSize(), width: "100%" }}>
              {virtualizer.getVirtualItems().map((virtualFloor) => {
                const floor = floors[virtualFloor.index];
                if (!floor) {
                  return null;
                }
                const active = floor.index === activeFloorIndex;
                return (
                  <Box
                    key={`${floor.index}-${floor.rowIndex}`}
                    sx={{
                      position: "absolute",
                      top: 0,
                      left: 0,
                      width: "100%",
                      height: virtualFloor.size,
                      transform: `translateY(${virtualFloor.start}px)`
                    }}
                  >
                    <ButtonBase
                      aria-label={`Jump to prompt ${floor.index}: ${floor.label}`}
                      title={`Prompt ${floor.index}: ${floor.label}`}
                      onClick={() => {
                        suppressAutoFollowUntilRef.current = performance.now() + 1_200;
                        onJump(floor.rowIndex);
                      }}
                      sx={{
                        width: "100%",
                        minHeight: 26,
                        borderRadius: 0.75,
                        display: "flex",
                        alignItems: "center",
                        justifyContent: "flex-start",
                        gap: 0.75,
                        px: 0.5,
                        color: active ? "primary.main" : "text.secondary",
                        bgcolor: active ? (theme) => alpha(theme.palette.primary.main, theme.palette.mode === "dark" ? 0.18 : 0.1) : "transparent",
                        "&:hover": { bgcolor: "action.hover" }
                      }}
                    >
                      <Box
                        aria-hidden
                        sx={{
                          width: active ? 12 : 8,
                          height: active ? 12 : 8,
                          borderRadius: 999,
                          border: "1px solid",
                          borderColor: active ? "primary.main" : "divider",
                          bgcolor: active ? "primary.main" : "background.paper",
                          flexShrink: 0
                        }}
                      />
                      <Typography
                        variant="caption"
                        sx={{
                          minWidth: 0,
                          overflow: "hidden",
                          textOverflow: "ellipsis",
                          whiteSpace: "nowrap",
                          textAlign: "left"
                        }}
                      >
                        {floor.index}. {floor.label}
                      </Typography>
                    </ButtonBase>
                  </Box>
                );
              })}
            </Box>
          </Box>
        )}
        {!collapsed && activeTab === "scheduled" && (
          <Box data-testid="scheduled-rail-scroll" sx={{ height: "calc(min(52vh, 420px) - 40px)", overflowY: "auto", overflowX: "hidden", pr: 0.25 }}>
            {taskActionError && (
              <Typography variant="caption" color="error" sx={{ px: 1, py: 0.5, display: "block" }} data-testid="scheduled-action-error">
                {taskActionError}
              </Typography>
            )}
            {tasks.length === 0 ? (
              <Typography variant="caption" color="text.secondary" sx={{ px: 1, py: 0.75, display: "block" }}>
                {t ? t("scheduled.empty") : "暂无定时任务。可用一句话提醒：请在 1 小时后提醒我…（一次性）"}
              </Typography>
            ) : tasks.map((task, i) => {
              const active = task.enabled;
              const busy = taskActionBusyId === task.id;
              const editing = editingTaskId === task.id;
              return (
                <Box
                  key={task.id}
                  data-testid={`scheduled-row-${task.id}`}
                  data-kind={task.kind ?? "task"}
                  title={`${task.prompt}\n下次: ${fmtTime(task.nextRunAt)} · 上次: ${fmtTime(task.lastRunAt)} · ${task.runCount} 次${task.route?.model ? ` · ${task.route.model}` : ""}${task.lastError ? `\n错误: ${task.lastError}` : ""}`}
                  sx={{
                    width: "100%",
                    minHeight: 26,
                    borderRadius: 0.75,
                    display: "flex",
                    alignItems: "flex-start",
                    justifyContent: "flex-start",
                    gap: 0.5,
                    px: 0.5,
                    py: 0.4,
                    color: active ? "primary.main" : "text.secondary",
                    bgcolor: active ? (theme) => alpha(theme.palette.primary.main, theme.palette.mode === "dark" ? 0.18 : 0.1) : "transparent",
                    "&:hover": { bgcolor: "action.hover" }
                  }}
                >
                  <Box aria-hidden sx={{ mt: 0.55, width: active ? 12 : 8, height: active ? 12 : 8, borderRadius: 999, border: "1px solid", borderColor: active ? "primary.main" : "divider", bgcolor: active ? "primary.main" : "background.paper", flexShrink: 0 }} />
                  <Box sx={{ minWidth: 0, flex: 1 }}>
                    <Typography variant="caption" sx={{ display: "block", overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap", textAlign: "left" }}>
                      {i + 1}. {scheduleLabel(task)}
                    </Typography>
                    <Typography variant="caption" color="text.secondary" sx={{ display: "block", overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap", textAlign: "left" }}>
                      下次 {fmtTime(task.nextRunAt)} · {task.runCount} 次{task.lastStatus ? ` · ${task.lastStatus}` : ""}
                    </Typography>
                    {task.lastError && (
                      <Typography variant="caption" color="error" sx={{ display: "block", overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap", textAlign: "left" }}>
                        {task.lastError}
                      </Typography>
                    )}
                    {editing && (
                      <Stack spacing={0.5} sx={{ mt: 0.5 }}>
                        <TextField size="small" multiline minRows={2} value={editPrompt} onChange={(e) => setEditPrompt(e.target.value)} label="Prompt" fullWidth />
                        <TextField size="small" value={editSchedule} onChange={(e) => setEditSchedule(e.target.value)} label="间隔秒数 / cron / epoch毫秒" fullWidth />
                        <Stack direction="row" spacing={0.5}>
                          <Tooltip title="保存"><IconButton size="small" data-testid={`scheduled-save-${task.id}`} disabled={busy} onClick={() => saveEdit(task)}>✓</IconButton></Tooltip>
                          <Tooltip title="取消编辑"><IconButton size="small" onClick={() => setEditingTaskId(null)}>×</IconButton></Tooltip>
                        </Stack>
                      </Stack>
                    )}
                  </Box>
                  <Stack direction="row" spacing={0.15} sx={{ flexShrink: 0 }}>
                    <Tooltip title="立即运行">
                      <IconButton size="small" data-testid={`scheduled-run-${task.id}`} disabled={busy || !task.enabled} onClick={() => void runNow(task.id)} sx={{ width: 20, height: 20 }}>▶</IconButton>
                    </Tooltip>
                    <Tooltip title={task.enabled ? "停用" : "启用"}>
                      <IconButton size="small" data-testid={`scheduled-toggle-${task.id}`} disabled={busy} onClick={() => toggleEnabled(task)} sx={{ width: 20, height: 20 }}>{task.enabled ? "⏸" : "⏵"}</IconButton>
                    </Tooltip>
                    <Tooltip title="编辑">
                      <IconButton size="small" data-testid={`scheduled-edit-${task.id}`} disabled={busy} onClick={() => beginEdit(task)} sx={{ width: 20, height: 20 }}>✎</IconButton>
                    </Tooltip>
                    <Tooltip title={t ? t("scheduled.delete") : "删除任务"}>
                      <IconButton size="small" data-testid={`scheduled-delete-${task.id}`} disabled={busy} onClick={() => remove(task.id)} sx={{ width: 20, height: 20 }}>×</IconButton>
                    </Tooltip>
                  </Stack>
                </Box>
              );
            })}
          </Box>
        )}
      </Stack>
    </Paper>
  );
});

function clamp(value: number, min: number, max: number): number {
  return Math.min(max, Math.max(min, value));
}

function readStoredBoolean(key: string, fallback: boolean): boolean {
  try {
    const value = window.localStorage.getItem(key);
    return value === null ? fallback : value === "true";
  } catch {
    return fallback;
  }
}

function readStoredNumber(key: string, fallback: number): number {
  try {
    const value = Number(window.localStorage.getItem(key));
    return Number.isFinite(value) && value >= 0 ? value : fallback;
  } catch {
    return fallback;
  }
}

function storeBoolean(key: string, value: boolean): void {
  try {
    window.localStorage.setItem(key, String(value));
  } catch {
    // Storage can be unavailable in restricted browser contexts.
  }
}

function storeNumber(key: string, value: number): void {
  try {
    window.localStorage.setItem(key, String(Math.round(value)));
  } catch {
    // Storage can be unavailable in restricted browser contexts.
  }
}
