import type { ComponentProps } from "react";
import { Box, Tooltip, useTheme } from "@mui/material";
import { cliPlugin, cliPluginId } from "../app/cli/cliPlugins";
import { normalizeThreadCliBackend } from "../app/cli/cliBackendKind";
import type { CliBackend } from "@codex-ui/shared";

type Props = {
  cliBackend?: string | null;
  /** Optional tooltip describing which CLI the conversation uses. */
  label?: string;
  size?: number;
};

/**
 * Renders the CLI logo from the shared plugin registry so the top tab strip,
 * picker, and switcher stay in sync. An unregistered backend renders its
 * raw id as a monogram — never another backend's icon.
 */
/**
 * Single-colour near-black glyphs (verified by scanning the icon assets):
 * cline (#1C1C24 fill), grok/copilot/pi/auggie (currentColor, which resolves
 * to black inside an <img>), command-code (dark monochrome glyph). On dark
 * surfaces they vanish; inverting in dark mode turns them light while keeping
 * the glyph shape. Keyed by icon filename so handwritten <img> sites that
 * pick a src ternary can share the same treatment via CliIconImg.
 * Multi-tone brand icons (opencode, kiro, mini, ...) are left alone.
 */
const DARK_MODE_INVERT_ICON_FILES = new Set([
  "cline-color.svg", "grok.svg", "command-code.svg", "command-code.png",
  "copilot.svg", "pi.svg", "auggie-color.svg",
]);

function iconNeedsDarkInvert(src: string, dark: boolean): boolean {
  if (!dark) return false;
  const file = src.split("/").pop() ?? "";
  return DARK_MODE_INVERT_ICON_FILES.has(file);
}

type CliIconImgProps = Omit<ComponentProps<typeof Box>, "component" | "src"> & {
  src: string;
  alt?: string;
  size?: number;
};

/** <img> for CLI logos with automatic dark-mode inversion for monochrome-dark glyphs. */
export function CliIconImg({ src, size = 16, alt = "", sx, ...rest }: CliIconImgProps) {
  const theme = useTheme();
  const invert = iconNeedsDarkInvert(src, theme.palette.mode === "dark");
  return (
    <Box
      component="img"
      src={src}
      alt={alt}
      sx={{ width: size, height: size, flex: "0 0 auto", objectFit: "contain", display: "block", ...(invert ? { filter: "invert(1)" } : {}), ...sx }}
      {...rest}
    />
  );
}

export function CliBackendIcon({ cliBackend, label, size = 16 }: Props) {
  const theme = useTheme();
  const normalized = normalizeThreadCliBackend(cliBackend);
  const pluginId = cliPluginId(normalized as CliBackend);
  const plugin = cliPlugin(pluginId);
  if (!plugin.icon) {
    const monogram = (
      <Box
        component="span"
        aria-hidden={label ? undefined : true}
        sx={{ width: size, height: size, flex: "0 0 auto", display: "inline-flex", alignItems: "center", justifyContent: "center", fontSize: Math.max(8, size * 0.55), fontWeight: 700, lineHeight: 1 }}
      >
        {plugin.label.slice(0, 1).toUpperCase()}
      </Box>
    );
    return label ? <Tooltip title={label}>{monogram}</Tooltip> : monogram;
  }
  const img = (
    <Box
      component="img"
      src={plugin.icon}
      alt={`${plugin.label} CLI`}
      aria-hidden={label ? undefined : true}
      sx={{ width: size, height: size, flex: "0 0 auto", objectFit: "contain", display: "block", ...(iconNeedsDarkInvert(plugin.icon, theme.palette.mode === "dark") ? { filter: "invert(1)" } : {}) }}
    />
  );
  return label ? <Tooltip title={label}>{img}</Tooltip> : img;
}
