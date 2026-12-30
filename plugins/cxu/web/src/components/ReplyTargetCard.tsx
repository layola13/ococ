import { Box, IconButton, Tooltip, Typography } from "@mui/material";
import CloseIcon from "@mui/icons-material/Close";
import { alpha } from "@mui/material/styles";
import type { TranslateFn } from "../i18n";

type Props = {
  author?: string;
  text: string;
  t: TranslateFn;
  onClose: () => void;
};

/**
 * A "Replying to <backend>" card shown above the composer input. The quoted
 * text is displayed here as a preview; it is folded back into the outgoing
 * message as a `> quote` block at send time (see Composer.submitComposer).
 */
export function ReplyTargetCard({ author, text, t, onClose }: Props) {
  const label = t("composer.replyingTo", { name: author || "" });
  return (
    <Box
      data-testid="composer-reply-target"
      sx={{
        position: "relative",
        borderRadius: 1.5,
        border: "1px solid",
        borderColor: "divider",
        bgcolor: (theme) => alpha(theme.palette.action.hover, 0.35),
        px: 1.5,
        py: 1,
        pr: 5,
      }}
    >
      <Typography sx={{ fontSize: 12, fontWeight: 600, color: "text.secondary", lineHeight: 1.4 }}>
        {label}
      </Typography>
      <Typography
        component="div"
        sx={{
          fontSize: 13.5,
          color: "text.primary",
          lineHeight: 1.5,
          mt: 0.5,
          display: "-webkit-box",
          WebkitLineClamp: 1,
          WebkitBoxOrient: "vertical",
          overflow: "hidden",
          whiteSpace: "pre-wrap",
          wordBreak: "break-word",
        }}
      >
        {text}
      </Typography>
      <Tooltip title={t("composer.removeReply")}>
        <IconButton
          size="small"
          aria-label="Remove reply target"
          data-testid="composer-reply-target-close"
          onClick={onClose}
          sx={{ position: "absolute", top: 6, right: 6, color: "text.secondary" }}
        >
          <CloseIcon fontSize="small" />
        </IconButton>
      </Tooltip>
    </Box>
  );
}
