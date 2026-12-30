import type { MouseEvent } from "react";
import { ToggleButton, ToggleButtonGroup, Tooltip } from "@mui/material";
import type { ThreadDisplayMode } from "@codex-ui/shared";
import type { TranslateFn } from "../i18n";

export interface DisplayModeToggleProps {
  value: ThreadDisplayMode;
  onChange: (mode: ThreadDisplayMode) => void;
  tuiDisabled?: boolean;
  terminalDisabled?: boolean;
  t: TranslateFn;
  size?: "small" | "medium";
}

export function DisplayModeToggle({ value, onChange, tuiDisabled = false, terminalDisabled = false, t, size = "small" }: DisplayModeToggleProps) {
  return (
    <ToggleButtonGroup
      size={size}
      exclusive
      value={value}
      onChange={(_event: MouseEvent<HTMLElement>, next: ThreadDisplayMode | null) => {
        if (next === "web" || next === "tui" || next === "terminal") onChange(next);
      }}
      aria-label={t("newChat.displayMode")}
      data-testid="display-mode-toggle"
    >
      <ToggleButton value="web" aria-label={t("newChat.displayWeb")}>
        {t("newChat.displayWeb")}
      </ToggleButton>
      <Tooltip title={tuiDisabled ? t("newChat.displayTuiUnavailable") : t("newChat.displayTuiHint")} placement="top">
        <span>
          <ToggleButton value="tui" disabled={tuiDisabled} aria-label={t("newChat.displayTui")}>
            {t("newChat.displayTui")}
          </ToggleButton>
        </span>
      </Tooltip>
      <Tooltip title={terminalDisabled ? t("newChat.displayTerminalUnavailable") : t("newChat.displayTerminalHint")} placement="top">
        <span>
          <ToggleButton value="terminal" disabled={terminalDisabled} aria-label={t("newChat.displayTerminal")}>
            {t("newChat.displayTerminal")}
          </ToggleButton>
        </span>
      </Tooltip>
    </ToggleButtonGroup>
  );
}
