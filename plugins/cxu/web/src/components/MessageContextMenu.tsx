import { Divider, Menu, MenuItem, Stack, Tooltip, Typography } from "@mui/material";
import ContentCopyIcon from "@mui/icons-material/ContentCopy";
import ReplyIcon from "@mui/icons-material/Reply";
import type { TranslateFn } from "../i18n";

export interface MessageContextMenuState {
  x: number;
  y: number;
  text: string;
  rowKey: string;
  author?: string;
}

type Props = {
  state: MessageContextMenuState | null;
  t: TranslateFn;
  onClose: () => void;
  onCopy: (text: string) => void;
  onReply: (text: string, author?: string) => void;
  onReact?: (emoji: string, text: string) => void;
};

// Emoji reaction choices. Currently a visual placeholder: clicking one does
// not persist a reaction (no reaction data model exists yet). The `+` opens
// nothing for now. Kept as real buttons so wiring storage later is trivial.
const EMOJIS = ["👍", "❤️", "😮", "😢", "🙏"];

/**
 * Context menu shown after selecting text inside a waterfall message and
 * right-clicking. Mirrors the reference design's emoji row + Reply + Copy,
 * deliberately WITHOUT the Share action.
 */
export function MessageContextMenu({ state, t, onClose, onCopy, onReply, onReact }: Props) {
  const open = Boolean(state);
  return (
    <Menu
      open={open}
      onClose={onClose}
      anchorReference="anchorPosition"
      anchorPosition={state ? { top: state.y, left: state.x } : undefined}
      slotProps={{ paper: { sx: { minWidth: 208, py: 0.5, borderRadius: 1.5 } } }}
      data-testid="message-context-menu"
    >
      <MessageReactions onReact={(emoji) => { if (state) onReact?.(emoji, state.text); }} />
      <Divider />
      <MenuItem
        data-testid="message-context-menu-reply"
        onClick={() => { if (state) onReply(state.text, state.author); onClose(); }}
      >
        <ReplyIcon fontSize="small" sx={{ mr: 1.25 }} />
        {t("messageMenu.reply")}
      </MenuItem>
      <MenuItem
        data-testid="message-context-menu-copy"
        onClick={() => { if (state) onCopy(state.text); onClose(); }}
      >
        <ContentCopyIcon fontSize="small" sx={{ mr: 1.25 }} />
        {t("messageMenu.copy")}
      </MenuItem>
    </Menu>
  );
}

export function MessageReactions({ onReact }: { onReact?: (emoji: string) => void }) {
  return <Stack direction="row" spacing={0.25} sx={{ px: 1.25, py: 0.75 }}>
        {EMOJIS.map((emoji) => (
          <Tooltip title={emoji} key={emoji}>
            <Typography
              component="span"
              role="button"
              aria-label={`react ${emoji}`}
              onClick={() => onReact?.(emoji)}
              sx={{ fontSize: 20, lineHeight: 1, cursor: "pointer", px: 0.5, userSelect: "none" }}
            >
              {emoji}
            </Typography>
          </Tooltip>
        ))}
        <Tooltip title="more">
          <Typography component="span" role="button" aria-label="more reactions" sx={{ fontSize: 18, lineHeight: 1, cursor: "pointer", px: 0.5, opacity: 0.7, userSelect: "none" }}>
            +
          </Typography>
        </Tooltip>
      </Stack>;
}
