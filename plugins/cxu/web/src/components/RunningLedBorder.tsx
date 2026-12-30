import { Box } from "@mui/material";

/**
 * A small rectangular border with a single LED that chases around the edge.
 * Shown on a task tab while its turn is running (replaces the static status
 * dot). Pure CSS keyframes: the LED travels top -> right -> bottom -> left.
 * No per-frame React work, so hundreds of tabs cost nothing when idle.
 * The dot is moved with `transform` (compositor-only); animating `top`/`left`
 * would force per-frame layout + paint on every running tab.
 */
export function RunningLedBorder({ label }: { label?: string }) {
  return (
    <Box
      component="span"
      role="status"
      aria-label={label ?? "Running"}
      data-testid="running-led-border"
      sx={{
        position: "relative",
        width: 12,
        height: 10,
        flex: "0 0 12px",
        display: "inline-block",
        borderRadius: "2px",
        border: "1px solid",
        borderColor: "success.main",
        overflow: "hidden",
        "& .led-dot": {
          position: "absolute",
          top: 0,
          left: 0,
          width: 3,
          height: 3,
          borderRadius: "50%",
          bgcolor: "success.main",
          boxShadow: "0 0 4px 1px currentColor",
          color: "success.main",
          animation: "ledChase 1.8s linear infinite",
          willChange: "transform",
        },
        "@keyframes ledChase": {
          "0%": { transform: "translate3d(0, 0, 0)" },
          "25%": { transform: "translate3d(calc(100% - 3px), 0, 0)" },
          "50%": { transform: "translate3d(calc(100% - 3px), calc(100% - 3px), 0)" },
          "75%": { transform: "translate3d(0, calc(100% - 3px), 0)" },
          "100%": { transform: "translate3d(0, 0, 0)" },
        },
      }}
    >
      <Box component="span" className="led-dot" />
    </Box>
  );
}
