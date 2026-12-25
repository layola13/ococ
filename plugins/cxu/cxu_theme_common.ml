(* cxu-theme plugin core: the cxu (codex-react-ui, freehand
   branch) theme pack as a standalone opencode plugin.

   Semantics copied from cxu source:
   - apps/web/src/theme/theme-config.ts: the themePlugins
     catalogue (id, name, description, source,
     installedByDefault, preview primary/secondary/background,
     dark flag) -- all 19 themes, in catalogue order;
   - apps/web/src/theme/core/palette.ts: themePalette, the
     exact per-theme palette (primary/secondary + light/dark
     variants, defaultBg, paper, panel, textPrimary,
     textSecondary, dividerBase, contrastText) and the mix()
     colour blender;
   - apps/web/src/theme/create-theme.ts: semantic colours
     info/success/warning/error, with the cursor-minimal
     overrides;
   - apps/web/src/components/ThemeQuickSwitcher.tsx: the
     quick switcher list (check mark + "Current" on the
     active theme, preview dots primary/secondary/background
     otherwise, name + description), and the terminal toggle
     "CLI default" / "Follow WEB";
   - apps/web/src/app/terminal/terminalTheme.tsx: terminal
     mode cli|web persisted, cli = the CLI's own default
     colours, web = follow the cxu theme palette;
   - apps/web/src/theme/theme-provider.tsx: system mode
     resolves to official-black when dark is preferred,
     official-light otherwise (unknown preference = light),
     and "system" itself persists as the theme mode;
   - useThemePluginActions.ts: installedThemePluginIds
     (defaults always installed), install switches to the
     theme, uninstalling the current theme falls back to
     official-light, defaults cannot be uninstalled;
   - SettingsDrawer normalizeImportedThemePlugin: import
     regenerates the id (user-<slug>-import), forces
     source user-defined, validates asset URLs, and
     assets/layout pass through verbatim.

   Each cxu palette is mapped onto an opencode v1 theme
   document (the shape the host registers/applies for plugin
   theme requests and discovers under themes/*.json):
   primary/secondary/accent, text/textMuted,
   background/backgroundPanel/backgroundElement, borders,
   diff, markdown and syntax tokens all derive from the
   palette fields above; diff backgrounds are mix() blends
   toward defaultBg, as cxu blends its surfaces.

   Applying a theme (/cxu-theme <id>) does three things:
   1. returns the host theme request {name, document} so the
      running TUI repaints immediately (run_theme);
   2. installs themes/cxu-<id>.json under the config dir so
      the native /themes dialog lists it and later sessions
      discover it;
   3. persists theme.name/theme.mode in cli.json (the host
      settings store) plus this plugin's own store
      (current theme, terminal mode, previous theme for
      restore). Only the theme entry of cli.json is touched;
      the rest of the file is preserved.

   No hooks: the system prompt and tool surface are never
   touched. *)

type palette = {
  dark : bool;
  primary : string;
  primary_light : string;
  primary_dark : string;
  secondary : string;
  secondary_light : string;
  secondary_dark : string;
  default_bg : string;
  paper : string;
  panel : string;
  text_primary : string;
  text_secondary : string;
  divider_base : string;
  contrast_text : string;
}

type theme = {
  id : string;
  name : string;
  description : string;
  source : string; (* official | local-plugin | customer-slot *)
  installed_by_default : bool;
  preview_primary : string;
  preview_secondary : string;
  preview_background : string;
  palette : palette;
  (* ThemePlugin assets/layout (theme/types.ts), kept as raw
     JSON so custom themes round-trip without losing fields
     this TUI does not render (background media, tuning). *)
  assets : Json.t option;
  layout : Json.t option;
}

let pal dark primary primary_light primary_dark secondary
    secondary_light secondary_dark default_bg paper panel
    text_primary text_secondary divider_base contrast_text =
  {
    dark;
    primary;
    primary_light;
    primary_dark;
    secondary;
    secondary_light;
    secondary_dark;
    default_bg;
    paper;
    panel;
    text_primary;
    text_secondary;
    divider_base;
    contrast_text;
  }

(* theme-config.ts catalogue order; palettes from
   core/palette.ts themePalette verbatim. *)
let themes =
  [
    {
      id = "official-light";
      name = "Official Light";
      description =
        "Clean Minimal/MUI-inspired default for daily work.";
      source = "official";
      installed_by_default = true;
      assets = None;
      layout = None;
      preview_primary = "#1877F2";
      preview_secondary = "#8E33FF";
      preview_background = "#F4F6F8";
      palette =
        pal false "#1877F2" "#73BAFB" "#0C44AE" "#8E33FF"
          "#C684FF" "#5119B7" "#F4F6F8" "#FFFFFF" "#FFFFFF"
          "#1C252E" "#637381" "#919EAB" "#FFFFFF";
    };
    {
      id = "codex";
      name = "Codex";
      description =
        "Crisp black-and-white workspace with cool gray \
         navigation and restrained Codex blue accents.";
      source = "official";
      installed_by_default = true;
      assets = None;
      layout = None;
      preview_primary = "#339CFF";
      preview_secondary = "#5F6368";
      preview_background = "#FFFFFF";
      palette =
        pal false "#339CFF" "#8CC8FF" "#1677D2" "#5F6368"
          "#A9ADB2" "#35383C" "#FFFFFF" "#FFFFFF" "#F1F5F9"
          "#1A1C1F" "#62676D" "#B8BEC5" "#FFFFFF";
    };
    {
      id = "codex-light";
      name = "Codex Light";
      description =
        "Codex light theme with a white canvas, blue \
         controls, and compact neutral surfaces.";
      source = "official";
      installed_by_default = true;
      assets = None;
      layout = None;
      preview_primary = "#339CFF";
      preview_secondary = "#5F6368";
      preview_background = "#FFFFFF";
      palette =
        pal false "#339CFF" "#8CC8FF" "#1677D2" "#5F6368"
          "#A9ADB2" "#35383C" "#FFFFFF" "#FFFFFF" "#F5F5F5"
          "#1A1C1F" "#62676D" "#D8D8D8" "#FFFFFF";
    };
    {
      id = "codex-dark";
      name = "Codex Dark";
      description =
        "Codex dark theme with graphite surfaces, white \
         text, and the same focused blue accent.";
      source = "official";
      installed_by_default = true;
      assets = None;
      layout = None;
      preview_primary = "#339CFF";
      preview_secondary = "#A6ADB5";
      preview_background = "#181818";
      palette =
        pal true "#339CFF" "#80BFFF" "#1677D2" "#A6ADB5"
          "#D6D9DE" "#717982" "#181818" "#202020" "#242424"
          "#FFFFFF" "#A6A6A6" "#3A3A3A" "#FFFFFF";
    };
    {
      id = "official-black";
      name = "Official Black";
      description =
        "Dark workbench with cyan accents and high contrast \
         code surfaces.";
      source = "official";
      installed_by_default = true;
      assets = None;
      layout = None;
      preview_primary = "#61F3F3";
      preview_secondary = "#FFAB00";
      preview_background = "#070A0E";
      palette =
        pal true "#61F3F3" "#CAFDF5" "#00B8D9" "#FFAB00"
          "#FFD666" "#B76E00" "#070A0E" "#10161D" "#0D1218"
          "#F9FAFB" "#A8B3BF" "#FFFFFF" "#06202A";
    };
    {
      id = "claude-warm";
      name = "Claude Warm";
      description =
        "Warm ivory surfaces, earthen orange accents, and \
         restrained contrast inspired by Claude.";
      source = "official";
      installed_by_default = true;
      assets = None;
      layout = None;
      preview_primary = "#C15F3C";
      preview_secondary = "#75675E";
      preview_background = "#F7F6F2";
      palette =
        pal false "#C15F3C" "#D99076" "#914329" "#75675E"
          "#B7AAA0" "#4E433C" "#F7F6F2" "#FEFDFB" "#F0EEE9"
          "#2F2925" "#756B63" "#9A8E84" "#FFFFFF";
    };
    {
      id = "cursor-minimal";
      name = "Cursor Minimal";
      description =
        "Warm paper surfaces, hairline borders, compact \
         contrast, and restrained amber and green accents \
         inspired by Cursor.";
      source = "official";
      installed_by_default = true;
      assets = None;
      layout = None;
      preview_primary = "#C58A2A";
      preview_secondary = "#6F6A63";
      preview_background = "#F3F2EE";
      palette =
        pal false "#C58A2A" "#E8C98E" "#8D5D16" "#6F6A63"
          "#B9B5AE" "#44413D" "#F3F2EE" "#FAFAF8" "#F7F6F2"
          "#1E1D1A" "#817B73" "#B8B3AB" "#FFFFFF";
    };
    {
      id = "atmospheric-codex";
      name = "Atmospheric Codex";
      description =
        "Mint green Soccer Stadium brand direction with \
         glassmorphic layers.";
      source = "official";
      installed_by_default = true;
      assets = None;
      layout = None;
      preview_primary = "#00361a";
      preview_secondary = "#5a605d";
      preview_background = "#f8faf5";
      palette =
        pal false "#00361a" "#9dd3aa" "#00210e" "#5a605d"
          "#dfe4e1" "#171d1b" "#f8faf5" "#ffffff" "#f3f4ef"
          "#191c19" "#414942" "#c1c9bf" "#ffffff";
    };
    {
      id = "dollar-green";
      name = "Dollar Green";
      description =
        "Soft sage-green canvas with deep dollar-green \
         controls, inspired by the Junction Lab \
         traffic-console palette.";
      source = "official";
      installed_by_default = true;
      assets = None;
      layout = None;
      preview_primary = "#35704A";
      preview_secondary = "#6E8461";
      preview_background = "#E9EEE5";
      palette =
        pal false "#35704A" "#8CC39C" "#24573A" "#6E8461"
          "#BCCAB2" "#47573F" "#E9EEE5" "#FAFBF6" "#F2F4EC"
          "#22301F" "#5F6F60" "#BCC8B4" "#FFFFFF";
    };
    {
      id = "sakura-pink";
      name = "Sakura Pink";
      description =
        "Serene cherry blossom theme featuring soft rose \
         surfaces and shadows.";
      source = "official";
      installed_by_default = true;
      assets = None;
      layout = None;
      preview_primary = "#d46b7a";
      preview_secondary = "#8e5e6e";
      preview_background = "#fbf2f4";
      palette =
        pal false "#d46b7a" "#ffb2bb" "#380b15" "#8e5e6e"
          "#fcecee" "#6d3748" "#fbf2f4" "#ffffff" "#faf0f2"
          "#3d2b2d" "#414942" "#c1c9bf" "#ffffff";
    };
    {
      id = "developer-leaf";
      name = "Developer (Hidden Leaf)";
      description =
        "Charcoal workspace with vibrant Fox Spirit orange \
         accents.";
      source = "official";
      installed_by_default = true;
      assets = None;
      layout = None;
      preview_primary = "#d97736";
      preview_secondary = "#5a605d";
      preview_background = "#12100e";
      palette =
        pal true "#d97736" "#f09e6c" "#ab5118" "#5a605d"
          "#dfe4e1" "#171d1b" "#12100e" "#1a1715" "#24201c"
          "#e4e4e4" "#9ca3af" "#4b5563" "#ffffff";
    };
    {
      id = "violet-night";
      name = "Violet Night";
      description =
        "Low-light workspace with violet controls and calm \
         neutral surfaces.";
      source = "official";
      installed_by_default = true;
      assets = None;
      layout = None;
      preview_primary = "#8B5CF6";
      preview_secondary = "#C4B5FD";
      preview_background = "#121215";
      palette =
        pal true "#8B5CF6" "#C4B5FD" "#6D28D9" "#C4B5FD"
          "#DDD6FE" "#8B5CF6" "#121215" "#1A1A20" "#22222A"
          "#F2F2F7" "#B9B9CD" "#4A4A58" "#FFFFFF";
    };
    {
      id = "midnight-cyan";
      name = "Midnight Cyan";
      description =
        "Deep blue-gray workbench with a clean cyan emphasis.";
      source = "official";
      installed_by_default = true;
      assets = None;
      layout = None;
      preview_primary = "#38BDF8";
      preview_secondary = "#A5F3FC";
      preview_background = "#161B22";
      palette =
        pal true "#38BDF8" "#A5F3FC" "#0284C7" "#A5F3FC"
          "#CFFAFE" "#0891B2" "#161B22" "#1C212A" "#252B36"
          "#DCE5F1" "#A8B2C2" "#3D4654" "#082F49";
    };
    {
      id = "neon-terminal";
      name = "Neon Terminal";
      description =
        "High-contrast dark terminal palette with magenta \
         and cyan accents.";
      source = "official";
      installed_by_default = true;
      assets = None;
      layout = None;
      preview_primary = "#FF0080";
      preview_secondary = "#22D3EE";
      preview_background = "#030305";
      palette =
        pal true "#FF0080" "#FF66B3" "#BE185D" "#22D3EE"
          "#A5F3FC" "#0891B2" "#030305" "#0A0A10" "#141420"
          "#FFFFFF" "#B8B8CE" "#3C1A4D" "#FFFFFF";
    };
    {
      id = "clean-dawn";
      name = "Clean Dawn";
      description =
        "Bright neutral workspace with focused blue \
         controls for daily work.";
      source = "official";
      installed_by_default = true;
      assets = None;
      layout = None;
      preview_primary = "#2563EB";
      preview_secondary = "#64748B";
      preview_background = "#FFFFFF";
      palette =
        pal false "#2563EB" "#93C5FD" "#1D4ED8" "#64748B"
          "#CBD5E1" "#475569" "#FFFFFF" "#FFFFFF" "#F8FAFC"
          "#212529" "#495057" "#DEE2E6" "#FFFFFF";
    };
    {
      id = "dream-rose";
      name = "Dream Rose";
      description =
        "Soft rose skin plugin inspired by local Dream Skin \
         concepts.";
      source = "local-plugin";
      installed_by_default = false;
      assets = None;
      layout = None;
      preview_primary = "#D84F7A";
      preview_secondary = "#B76E79";
      preview_background = "#FFF7F8";
      palette =
        pal false "#D84F7A" "#F7B9C8" "#9E2F55" "#8E5E6E"
          "#D9A4B4" "#6D3748" "#FFF7F8" "#FFFFFF" "#FFFDFD"
          "#2F2028" "#7B5F68" "#D9A4B4" "#FFFFFF";
    };
    {
      id = "studio-black-gold";
      name = "Studio Black Gold";
      description =
        "Warm studio skin for low-light work with gold \
         controls.";
      source = "local-plugin";
      installed_by_default = false;
      assets = None;
      layout = None;
      preview_primary = "#D6A85D";
      preview_secondary = "#8D6A3F";
      preview_background = "#080706";
      palette =
        pal true "#D6A85D" "#F1D29A" "#8D6A3F" "#8B5E34"
          "#C99A64" "#5C391D" "#080706" "#15110D" "#1B1510"
          "#FFF7E8" "#C8B89C" "#F1D29A" "#15110D";
    };
    {
      id = "glass-blue";
      name = "Glass Blue";
      description =
        "Cool translucent blue direction reserved for \
         customer themes.";
      source = "customer-slot";
      installed_by_default = false;
      assets = None;
      layout = None;
      preview_primary = "#38BDF8";
      preview_secondary = "#7DD3FC";
      preview_background = "#EEF8FF";
      palette =
        pal false "#0284C7" "#7DD3FC" "#075985" "#2563EB"
          "#93C5FD" "#1D4ED8" "#EEF8FF" "#FFFFFF" "#F8FCFF"
          "#102033" "#52677D" "#93C5FD" "#FFFFFF";
    };
    {
      id = "chatgpt";
      name = "ChatGPT";
      description =
        "Official ChatGPT-style centered chat with streaming \
         assistant prose + reasoning + tool runs \
         (reverse-engineered from the Codex desktop app).";
      source = "official";
      installed_by_default = true;
      assets = None;
      layout = None;
      preview_primary = "#10a37f";
      preview_secondary = "#6e6f80";
      preview_background = "#ffffff";
      palette =
        pal false "#10a37f" "#3ecdb0" "#0b7c5f" "#6e6f80"
          "#9d9eac" "#4f505e" "#ffffff" "#ffffff" "#f7f7f8"
          "#0d0d0d" "#6e6f80" "#e3e3e3" "#ffffff";
    };
  ]

(* theme-config.ts layout blocks for the builtins that carry
   one, verbatim, so export/import round-trips them too. *)
let themes =
  let layout_of text =
    match Json.parse text with Ok json -> Some json | Error _ -> None
  in
  let flat tone =
    layout_of
      (Printf.sprintf
         {|{"decorationIntensity":"none","backgroundLayerOpacity":0,"backgroundOverlayOpacity":0,"effectsLayerOpacity":0,"workspaceSurfaceOpacity":1,"heroOverlayOpacity":1,"panelSurfaceOpacity":1,"blurStrength":0,"toneColor":"%s","toneOpacity":0}|}
         tone)
  in
  let soft tone opacity =
    layout_of
      (Printf.sprintf
         {|{"backgroundOverlayOpacity":0,"effectsLayerOpacity":0,"workspaceSurfaceOpacity":0.96,"heroOverlayOpacity":0.92,"panelSurfaceOpacity":0.98,"blurStrength":2,"toneColor":"%s","toneOpacity":%s}|}
         tone opacity)
  in
  List.map
    (fun theme ->
      let layout =
        match theme.id with
        | "codex" | "codex-light" | "codex-dark" ->
            flat "#339CFF"
        | "cursor-minimal" -> flat "#C58A2A"
        | "violet-night" -> flat "#8B5CF6"
        | "midnight-cyan" -> flat "#38BDF8"
        | "neon-terminal" -> flat "#FF0080"
        | "clean-dawn" -> flat "#2563EB"
        | "chatgpt" -> flat "#10a37f"
        | "claude-warm" -> soft "#C15F3C" "0.025"
        | "dollar-green" -> soft "#35704A" "0.03"
        | _ -> theme.layout
      in
      { theme with layout })
    themes

let host_name theme = "cxu-" ^ theme.id

(* create-theme.ts semantic colours; cursor-minimal has its
   own info/success/warning/error. *)
let semantic theme =
  if theme.id = "cursor-minimal" then
    ("#4389C7", "#16956B", "#C58A2A", "#C6534C")
  else ("#00B8D9", "#22C55E", "#FFAB00", "#FF5630")

(* core/palette.ts mix(): blend [color] toward [target]. *)
let parse_hex value =
  let raw =
    let text = String.trim value in
    if String.length text > 0 && text.[0] = '#' then
      String.sub text 1 (String.length text - 1)
    else text
  in
  let hex text =
    try Some (int_of_string ("0x" ^ text)) with _ -> None
  in
  if String.length raw = 3 then
    match
      ( hex (String.make 2 raw.[0]),
        hex (String.make 2 raw.[1]),
        hex (String.make 2 raw.[2]) )
    with
    | Some r, Some g, Some b -> Some (r, g, b)
    | _ -> None
  else if String.length raw = 6 then
    match
      ( hex (String.sub raw 0 2),
        hex (String.sub raw 2 2),
        hex (String.sub raw 4 2) )
    with
    | Some r, Some g, Some b -> Some (r, g, b)
    | _ -> None
  else None

let mix color target amount =
  match (parse_hex color, parse_hex target) with
  | Some (r1, g1, b1), Some (r2, g2, b2) ->
      let channel a b =
        int_of_float
          (Float.round
             (float_of_int a
             +. ((float_of_int b -. float_of_int a) *. amount)))
      in
      Printf.sprintf "#%02x%02x%02x" (channel r1 r2)
        (channel g1 g2) (channel b1 b2)
  | _ -> color

(* core/palette.ts themePaletteFromPlugin: a user-defined
   ThemePlugin carries only preview colours + dark flag; the
   full palette is derived with these exact blends. *)
let palette_from_preview ~dark ~primary ~secondary ~background =
  {
    dark;
    primary;
    primary_light = mix primary "#FFFFFF" 0.35;
    primary_dark = mix primary "#000000" 0.28;
    secondary;
    secondary_light = mix secondary "#FFFFFF" 0.32;
    secondary_dark = mix secondary "#000000" 0.28;
    default_bg = background;
    paper =
      (if dark then mix background "#FFFFFF" 0.08 else "#FFFFFF");
    panel =
      (if dark then mix background "#FFFFFF" 0.05
       else mix background "#FFFFFF" 0.55);
    text_primary = (if dark then "#F9FAFB" else "#1C252E");
    text_secondary = (if dark then "#A8B3BF" else "#637381");
    divider_base = (if dark then "#FFFFFF" else "#919EAB");
    contrast_text = (if dark then "#0B1220" else "#FFFFFF");
  }

(* cxu palette -> opencode v1 theme document. *)
let document theme =
  let p = theme.palette in
  let info, success, warning, error = semantic theme in
  let str value = Json.String value in
  let border =
    (* create-theme.ts: divider = alpha(dividerBase,
       dark ? 0.14 : 0.24); pre-blend it over the
       background at exactly that ratio. *)
    mix p.default_bg p.divider_base (if p.dark then 0.14 else 0.24)
  in
  Json.Object
    [
      ("$schema", str "https://opencode.ai/theme.json");
      ( "theme",
        Json.Object
          [
            ("primary", str p.primary);
            ("secondary", str p.secondary);
            ("accent", str p.primary);
            ("error", str error);
            ("warning", str warning);
            ("success", str success);
            ("info", str info);
            ("text", str p.text_primary);
            ("textMuted", str p.text_secondary);
            ("background", str p.default_bg);
            ("backgroundPanel", str p.panel);
            ("backgroundElement", str p.paper);
            ("backgroundMenu", str p.paper);
            ("border", str border);
            ("borderActive", str p.primary);
            ("borderSubtle", str p.panel);
            ("diffAdded", str success);
            ("diffRemoved", str error);
            ("diffContext", str p.text_secondary);
            ("diffHunkHeader", str info);
            ("diffHighlightAdded", str success);
            ("diffHighlightRemoved", str error);
            ("diffAddedBg", str (mix p.default_bg success 0.18));
            ("diffRemovedBg", str (mix p.default_bg error 0.18));
            ("diffContextBg", str p.panel);
            ("diffLineNumber", str p.text_secondary);
            ( "diffAddedLineNumberBg",
              str (mix p.default_bg success 0.28) );
            ( "diffRemovedLineNumberBg",
              str (mix p.default_bg error 0.28) );
            ("markdownText", str p.text_primary);
            ("markdownHeading", str p.primary);
            ("markdownLink", str p.primary);
            ("markdownLinkText", str info);
            ("markdownCode", str success);
            ("markdownBlockQuote", str p.text_secondary);
            ("markdownEmph", str warning);
            ("markdownStrong", str p.primary_dark);
            ("markdownHorizontalRule", str border);
            ("markdownListItem", str p.primary);
            ("markdownListEnumeration", str info);
            ("markdownImage", str p.primary);
            ("markdownImageText", str info);
            ("markdownCodeBlock", str p.text_primary);
            ("syntaxComment", str p.text_secondary);
            ("syntaxKeyword", str p.secondary);
            ("syntaxFunction", str p.primary);
            ("syntaxVariable", str p.text_primary);
            ("syntaxString", str success);
            ("syntaxNumber", str warning);
            ("syntaxType", str info);
            ("syntaxOperator", str p.secondary_light);
            ("syntaxPunctuation", str p.text_secondary);
            ("selectedListItemText", str p.contrast_text);
          ] );
    ]

(* ---- paths / store ---- *)

(* Same resolution as the host (lib/platform.ml Paths.config
   + lib/i18n.ml): OPENCODE_CONFIG_DIR wins, then
   $XDG_CONFIG_HOME/opencode, then $HOME/.config/opencode,
   and with no HOME at all a cwd-relative .config/opencode
   instead of crashing on Sys.getenv. *)
let config_dir () =
  (* Unified host/plugin resolution (lib/platform.ml
     Paths.config): OPENCODE_CONFIG_DIR, then
     $XDG_CONFIG_HOME/opencode, then on Win32
     %APPDATA%\opencode (roaming; USERPROFILE\AppData\Roaming
     when APPDATA is unset), then $HOME/.config/opencode,
     and with no home at all a cwd-relative
     .config/opencode instead of crashing. *)
  let env name =
    match Sys.getenv_opt name with
    | Some value when value <> "" -> Some value
    | _ -> None
  in
  match env "OPENCODE_CONFIG_DIR" with
  | Some dir -> dir
  | None -> (
      match env "XDG_CONFIG_HOME" with
      | Some dir -> Filename.concat dir "opencode"
      | None ->
          if Sys.os_type = "Win32" then
            match env "APPDATA" with
            | Some dir -> Filename.concat dir "opencode"
            | None -> (
                match env "USERPROFILE" with
                | Some home ->
                    Filename.concat
                      (Filename.concat
                         (Filename.concat home "AppData")
                         "Roaming")
                      "opencode"
                | None -> (
                    match env "HOME" with
                    | Some home ->
                        Filename.concat
                          (Filename.concat home ".config")
                          "opencode"
                    | None -> ".config/opencode"))
          else
            match env "HOME" with
            | Some home ->
                Filename.concat
                  (Filename.concat home ".config") "opencode"
            | None -> ".config/opencode")

let store_path () =
  match Sys.getenv_opt "CXU_THEME_STORE" with
  | Some path when path <> "" -> path
  | _ -> Filename.concat (config_dir ()) "cxu-theme.json"

let cli_config_path () =
  Filename.concat (config_dir ()) "cli.json"

let themes_dir () = Filename.concat (config_dir ()) "themes"

let theme_file theme =
  Filename.concat (themes_dir ()) (host_name theme ^ ".json")

let mkdir_p dir =
  let rec go path =
    if path <> "" && path <> "/" && not (Sys.file_exists path)
    then begin
      go (Filename.dirname path);
      try Unix.mkdir path 0o755 with Unix.Unix_error _ -> ()
    end
  in
  go dir

let read_file_opt path =
  try
    let ic = open_in_bin path in
    let buf = Buffer.create 4096 in
    (try
       while true do
         Buffer.add_channel buf ic 4096
       done
     with End_of_file -> ());
    close_in ic;
    Some (Buffer.contents buf)
  with Sys_error _ -> None

let write_file path text =
  mkdir_p (Filename.dirname path);
  let tmp = path ^ ".tmp" in
  let oc = open_out_bin tmp in
  output_string oc text;
  close_out oc;
  Unix.rename tmp path

(* Hand-typed panel/CLI paths: ~ and ~/... expand against
   HOME (USERPROFILE on Win32); ~user is left alone. *)
let expand_home path =
  let path = String.trim path in
  let home =
    match Sys.getenv_opt "HOME" with
    | Some home when home <> "" -> Some home
    | _ -> (
        match Sys.getenv_opt "USERPROFILE" with
        | Some home when home <> "" -> Some home
        | _ -> None)
  in
  match home with
  | None -> path
  | Some home ->
      if path = "~" then home
      else if
        String.length path > 2
        && path.[0] = '~'
        && (path.[1] = '/' || path.[1] = '\\')
      then
        Filename.concat home
          (String.sub path 2 (String.length path - 2))
      else path

let fields_of = function Json.Object fields -> fields | _ -> []

let get_string name json =
  match List.assoc_opt name (fields_of json) with
  | Some (Json.String text) -> Some text
  | _ -> None

type store = {
  current : string option; (* resolved theme id *)
  theme_mode : string option;
      (* cxu ThemeMode: a theme id, or "system" (persisted;
         resolved against the dark/light preference) *)
  terminal_mode : string;
      (* cli | web, independent of the applied theme:
         terminalTheme.tsx keeps its own storage key *)
  previous : string option; (* host theme name before cxu *)
  previous_mode : string option; (* its dark|light mode *)
  installed_ids : string list;
      (* installedThemePluginIds: defaults always present *)
  custom : theme list; (* user-defined ThemePlugins *)
}

let get_bool name json =
  match List.assoc_opt name (fields_of json) with
  | Some (Json.Bool value) -> Some value
  | _ -> None

(* installedThemePluginDefaults(): catalogue entries with
   installedByDefault, in catalogue order. *)
let default_installed_ids =
  themes
  |> List.filter (fun theme -> theme.installed_by_default)
  |> List.map (fun theme -> theme.id)

(* readInstalledThemes(): defaults first, then stored ids
   that are not defaults (user-defined ids are kept even
   when unknown to the catalogue); absent/corrupt storage
   is exactly the defaults. *)
let normalize_installed_ids stored =
  let seen = ref [] in
  let keep id =
    if id = "" || List.mem id !seen then false
    else begin
      seen := id :: !seen;
      true
    end
  in
  List.filter keep
    (default_installed_ids
    @ List.filter
        (fun id -> not (List.mem id default_installed_ids))
        stored)

(* SettingsDrawer isSafeThemeImageUrl/isSafeThemeVideoUrl:
   http(s), blob:, data:image/ (data:video/ for video),
   and no quotes/parens/backslash; whitespace/control
   characters are rejected too. *)
let safe_asset_url ~video value =
  let text = String.trim value in
  let bad_char c =
    c = '"' || c = '\'' || c = '(' || c = ')' || c = '\\'
    || c <= ' ' || c = '\127'
  in
  let starts prefix =
    String.length text >= String.length prefix
    && String.sub text 0 (String.length prefix) = prefix
  in
  text <> ""
  && (not (String.exists bad_char text))
  && (starts "https://" || starts "http://" || starts "blob:"
      || starts (if video then "data:video/" else "data:image/"))

let asset_image_fields =
  [
    "appBackgroundImage";
    "composerBackgroundImage";
    "welcomeBackgroundImage";
    "historyBackgroundImage";
    "heroImage";
    "cornerImage";
    "petImage";
  ]

(* First unsafe asset field in a ThemePlugin JSON, if any.
   Known fields plus any *Image/*Video field are checked;
   the assets/layout objects themselves are otherwise kept
   verbatim (unknown fields round-trip). *)
let unsafe_asset_field json =
  match List.assoc_opt "assets" (fields_of json) with
  | Some (Json.Object fields) ->
      List.find_map
        (fun (name, value) ->
          let video =
            name = "appBackgroundVideo"
            || (String.length name > 5
                && String.sub name (String.length name - 5) 5
                   = "Video")
          in
          let image =
            List.mem name asset_image_fields
            || (String.length name > 5
                && String.sub name (String.length name - 5) 5
                   = "Image")
          in
          if not (video || image) then None
          else
            match value with
            | Json.String text when String.trim text = "" -> None
            | Json.String text ->
                if safe_asset_url ~video text then None
                else Some name
            | Json.Null -> None
            | _ -> Some name)
        fields
  | Some Json.Null | None -> None
  | Some _ -> Some "assets"


(* isHexColor (visual-tuning.ts): #rgb or #rrggbb, trimmed.
   A bare "FF00AA" without the # is NOT a hex colour. *)
let is_hex_color value =
  let text = String.trim value in
  String.length text > 0 && text.[0] = '#' && parse_hex text <> None

let asset_fields =
  asset_image_fields @ [ "appBackgroundVideo" ]

(* normalizeImportedThemePlugin assets: whitelist of the
   eight ThemePlugin asset fields, trimmed, empties dropped;
   unknown fields never reach the store. *)
let normalize_assets json =
  match List.assoc_opt "assets" (fields_of json) with
  | Some (Json.Object fields) ->
      let kept =
        List.filter_map
          (fun name ->
            match List.assoc_opt name fields with
            | Some (Json.String text) ->
                let text = String.trim text in
                if text = "" then None else Some (name, Json.String text)
            | _ -> None)
          asset_fields
      in
      if kept = [] then None else Some (Json.Object kept)
  | _ -> None

let json_number = function
  | Json.Number text -> float_of_string_opt text
  | Json.String text -> float_of_string_opt (String.trim text)
  | _ -> None

let clamp_number value fallback low high =
  let value =
    match value with
    | Some number when Float.is_finite number -> number
    | _ -> fallback
  in
  Float.min high (Float.max low value)

let number_json value =
  if value = Float.floor value && Float.abs value < 1e15 then
    Json.Number (string_of_int (int_of_float value))
  else Json.Number (Printf.sprintf "%g" value)

(* normalizeThemeBackgroundScene: renderer/preset enums are
   required, colours fall back to the preview pair, speed
   clamps 0.1..3, density/opacity 0..1. *)
let normalize_scene ~primary ~secondary value =
  match value with
  | Json.Object fields -> (
      let get name = List.assoc_opt name fields in
      let renderer =
        match get "renderer" with
        | Some (Json.String ("canvas" | "three" as value)) -> Some value
        | _ -> None
      in
      let preset =
        match get "preset" with
        | Some (Json.String ("aurora" | "particles" | "orbit" as value)) ->
            Some value
        | _ -> None
      in
      match (renderer, preset) with
      | Some renderer, Some preset ->
          let color name fallback =
            match get name with
            | Some (Json.String text) when is_hex_color text ->
                String.trim text
            | _ -> fallback
          in
          Some
            (Json.Object
               [
                 ("renderer", Json.String renderer);
                 ("preset", Json.String preset);
                 ("color", Json.String (color "color" primary));
                 ( "secondaryColor",
                   Json.String (color "secondaryColor" secondary) );
                 ( "speed",
                   number_json
                     (clamp_number
                        (Option.bind (get "speed") json_number)
                        0.65 0.1 3.) );
                 ( "density",
                   number_json
                     (clamp_number
                        (Option.bind (get "density") json_number)
                        0.55 0. 1.) );
                 ( "opacity",
                   number_json
                     (clamp_number
                        (Option.bind (get "opacity") json_number)
                        0.54 0. 1.) );
               ])
      | _ -> None)
  | _ -> None

(* Layout whitelist/clamp (theme/types.ts + visual-tuning):
   unknown fields dropped, decorationIntensity enum,
   opacities 0..1, blur 0..40, toneColor #hex only.
   [fill] (import) also writes the reference defaults for
   absent fields, exactly normalizeImportedThemePlugin;
   store read-back only sanitizes what is present. *)
let normalize_layout ~primary ~secondary ~fill json =
  let fields =
    match List.assoc_opt "layout" (fields_of json) with
    | Some (Json.Object fields) -> fields
    | _ -> []
  in
  let get name = List.assoc_opt name fields in
  let bool_field name =
    match get name with
    | Some (Json.Bool value) -> Some (name, Json.Bool value)
    | _ -> if fill then Some (name, Json.Bool true) else None
  in
  let opacity name fallback =
    match get name with
    | Some value -> (
        match json_number value with
        | Some _ ->
            Some
              ( name,
                number_json
                  (clamp_number (json_number value) fallback 0. 1.) )
        | None ->
            if fill then Some (name, number_json fallback) else None)
    | None -> if fill then Some (name, number_json fallback) else None
  in
  let decoration =
    match get "decorationIntensity" with
    | Some (Json.String ("none" | "subtle" | "rich" as value)) ->
        Some ("decorationIntensity", Json.String value)
    | _ ->
        if fill then
          Some ("decorationIntensity", Json.String "subtle")
        else None
  in
  let blur =
    match get "blurStrength" with
    | Some value -> (
        match json_number value with
        | Some _ ->
            Some
              ( "blurStrength",
                number_json
                  (Float.round
                     (clamp_number (json_number value) 22. 0. 40.)) )
        | None -> if fill then Some ("blurStrength", number_json 22.) else None)
    | None -> if fill then Some ("blurStrength", number_json 22.) else None
  in
  let tone =
    match get "toneColor" with
    | Some (Json.String text) when is_hex_color text ->
        Some ("toneColor", Json.String (String.trim text))
    | _ -> if fill then Some ("toneColor", Json.String primary) else None
  in
  let scene =
    match get "backgroundScene" with
    | Some value -> (
        match normalize_scene ~primary ~secondary value with
        | Some scene -> Some ("backgroundScene", scene)
        | None -> None)
    | None -> None
  in
  let kept =
    List.filter_map
      (fun field -> field)
      [
        bool_field "heroEnabled";
        bool_field "petEnabled";
        decoration;
        opacity "backgroundLayerOpacity" 1.;
        opacity "backgroundOverlayOpacity" 0.45;
        opacity "effectsLayerOpacity" 0.;
        opacity "workspaceSurfaceOpacity" 0.72;
        opacity "heroOverlayOpacity" 0.64;
        opacity "panelSurfaceOpacity" 0.82;
        blur;
        tone;
        opacity "toneOpacity" 0.08;
        scene;
      ]
  in
  if kept = [] then None else Some (Json.Object kept)

(* ThemePlugin JSON (theme/types.ts) -> theme, palette
   derived from preview, assets/layout kept verbatim.
   None when id/preview is invalid or an asset URL is
   unsafe. *)
let theme_of_plugin_json json =
  let preview =
    match List.assoc_opt "preview" (fields_of json) with
    | Some preview -> preview
    | None -> Json.Object []
  in
  match
    ( get_string "id" json,
      get_string "primary" preview,
      get_string "secondary" preview,
      get_string "background" preview )
  with
  | Some id, Some primary, Some secondary, Some background
    when String.trim id <> ""
         && is_hex_color primary
         && is_hex_color secondary
         && is_hex_color background
         && unsafe_asset_field json = None ->
      let primary = String.trim primary in
      let secondary = String.trim secondary in
      let background = String.trim background in
      let dark =
        Option.value (get_bool "dark" json) ~default:false
      in
      Some
        {
          id = String.trim id;
          name =
            (match get_string "name" json with
             | Some name when String.trim name <> "" ->
                 String.trim name
             | _ -> String.trim id);
          description =
            (match get_string "description" json with
             | Some text when String.trim text <> "" ->
                 String.trim text
             | _ -> "Imported user theme plugin.");
          source =
            Option.value (get_string "source" json)
              ~default:"user-defined";
          installed_by_default =
            Option.value
              (get_bool "installedByDefault" json)
              ~default:false;
          preview_primary = primary;
          preview_secondary = secondary;
          preview_background = background;
          palette =
            palette_from_preview ~dark ~primary ~secondary
              ~background;
          assets = normalize_assets json;
          layout =
            normalize_layout ~primary ~secondary ~fill:false json;
        }
  | _ -> None

let plugin_json_of_theme theme =
  Json.Object
    ([
       ("id", Json.String theme.id);
       ("name", Json.String theme.name);
       ("description", Json.String theme.description);
       ("source", Json.String theme.source);
       ( "installedByDefault",
         Json.Bool theme.installed_by_default );
       ( "preview",
         Json.Object
           [
             ("primary", Json.String theme.preview_primary);
             ("secondary", Json.String theme.preview_secondary);
             ("background", Json.String theme.preview_background);
           ] );
       ("dark", Json.Bool theme.palette.dark);
     ]
    @ (match theme.assets with
       | Some assets -> [ ("assets", assets) ]
       | None -> [])
    @
    match theme.layout with
    | Some layout -> [ ("layout", layout) ]
    | None -> [])

let load_store () =
  let json =
    match read_file_opt (store_path ()) with
    | Some text -> (
        match Json.parse text with
        | Ok json -> json
        | Error _ -> Json.Object [])
    | None -> Json.Object []
  in
  {
    current = get_string "current" json;
    theme_mode = get_string "themeMode" json;
    terminal_mode =
      (match get_string "terminalMode" json with
       | Some "web" -> "web"
       | _ -> "cli");
    previous = get_string "previous" json;
    previous_mode =
      (match get_string "previousMode" json with
       | Some ("dark" | "light") as mode -> mode
       | _ -> None);
    installed_ids =
      normalize_installed_ids
        (match List.assoc_opt "installedIds" (fields_of json) with
         | Some (Json.Array items) ->
             List.filter_map
               (function
                 | Json.String id when id <> "" -> Some id
                 | _ -> None)
               items
         | _ -> []);
    custom =
      (match List.assoc_opt "customThemes" (fields_of json) with
       | Some (Json.Array items) ->
           List.filter_map theme_of_plugin_json items
       | _ -> []);
  }

let save_store store =
  let opt = function
    | Some text -> Json.String text
    | None -> Json.Null
  in
  write_file (store_path ())
    (Json.to_string_pretty
       (Json.Object
          [
            ("current", opt store.current);
            ("themeMode", opt store.theme_mode);
            ("terminalMode", Json.String store.terminal_mode);
            ("previous", opt store.previous);
            ("previousMode", opt store.previous_mode);
            ( "installedIds",
              Json.Array
                (List.map
                   (fun id -> Json.String id)
                   (normalize_installed_ids store.installed_ids)) );
            ( "customThemes",
              Json.Array
                (List.map plugin_json_of_theme store.custom) );
          ])
    ^ "\n")

(* cli.json theme entry: only theme.name/theme.mode are
   touched, everything else preserved. *)
let load_cli_config () =
  match read_file_opt (cli_config_path ()) with
  | Some text -> (
      match Json.parse text with
      | Ok (Json.Object _ as json) -> json
      | _ -> Json.Object [])
  | None -> Json.Object []

let cli_theme_name () =
  match List.assoc_opt "theme" (fields_of (load_cli_config ())) with
  | Some theme -> get_string "name" theme
  | None -> None

let cli_theme_mode () =
  match List.assoc_opt "theme" (fields_of (load_cli_config ())) with
  | Some theme -> (
      match get_string "mode" theme with
      | Some ("dark" | "light") as mode -> mode
      | _ -> None)
  | None -> None

let set_cli_theme name mode =
  let fields = fields_of (load_cli_config ()) in
  let theme_fields =
    match List.assoc_opt "theme" fields with
    | Some theme -> fields_of theme
    | None -> []
  in
  let theme_fields =
    ("name", Json.String name)
    :: ("mode", Json.String mode)
    :: List.filter
         (fun (key, _) -> key <> "name" && key <> "mode")
         theme_fields
  in
  let fields =
    ("theme", Json.Object theme_fields)
    :: List.remove_assoc "theme" fields
  in
  write_file (cli_config_path ())
    (Json.to_string_pretty (Json.Object fields) ^ "\n")

(* ---- lookup ---- *)

let normalize text =
  let buf = Buffer.create (String.length text) in
  String.iter
    (fun c ->
      let c = Char.lowercase_ascii c in
      if c = ' ' || c = '_' || c = '(' || c = ')' then
        Buffer.add_char buf '-'
      else Buffer.add_char buf c)
    (String.trim text);
  let text = Buffer.contents buf in
  (* collapse repeated '-' *)
  let buf = Buffer.create (String.length text) in
  let last_dash = ref true in
  String.iter
    (fun c ->
      if c = '-' then begin
        if not !last_dash then Buffer.add_char buf c;
        last_dash := true
      end
      else begin
        Buffer.add_char buf c;
        last_dash := false
      end)
    text;
  let text = Buffer.contents buf in
  let len = String.length text in
  if len > 0 && text.[len - 1] = '-' then String.sub text 0 (len - 1)
  else text

let all_themes () = themes @ (load_store ()).custom

let find_theme query =
  let query = normalize query in
  let query =
    if
      String.length query > 4
      && String.sub query 0 4 = "cxu-"
    then String.sub query 4 (String.length query - 4)
    else query
  in
  match
    List.find_opt
      (fun theme ->
        theme.id = query || normalize theme.name = query)
      (all_themes ())
  with
  | Some _ as found -> found
  | None ->
      (* unique prefix, e.g. "sakura", "developer" *)
      let matches =
        List.filter
          (fun theme ->
            String.length theme.id >= String.length query
            && String.sub theme.id 0 (String.length query) = query)
          (all_themes ())
      in
      (match matches with [ theme ] -> Some theme | _ -> None)

(* The host theme entry (cli.json theme.name) is the single
   source of truth for which theme is active: /cxu-theme writes
   cxu-<id> there, the host /theme picker writes its own pick
   there, and startup renders whatever it says. The plugin
   store's current only records the last cxu pick; when the
   user later chooses a host theme, no cxu theme is current
   (last selection wins, neither side locks the other out). *)
let active_theme_id () =
  match cli_theme_name () with
  | Some name ->
      List.find_map
        (fun theme ->
          if host_name theme = name then Some theme.id else None)
        (all_themes ())
  | None -> None

(* theme-provider.tsx: system -> official-black (dark
   preferred) / official-light. *)
let system_theme dark_preferred =
  find_theme (if dark_preferred then "official-black" else "official-light")

(* ---- actions ---- *)

let install_theme_file theme =
  write_file (theme_file theme)
    (Json.to_string_pretty (document theme) ^ "\n")

let is_installed store theme =
  List.mem theme.id store.installed_ids

let add_installed store id =
  if List.mem id store.installed_ids then store
  else
    {
      store with
      installed_ids =
        normalize_installed_ids (store.installed_ids @ [ id ]);
    }

(* Applying a theme never touches terminal_mode: the
   terminal cli|web choice is a separate persisted setting
   (terminalTheme.tsx), not a side effect of applying. *)
let apply_theme ?theme_mode theme =
  install_theme_file theme;
  let store = load_store () in
  (* previous = the host theme to restore to: capture a
     non-cxu cli theme (with its mode); applying another
     cxu theme does not overwrite it. A cxu cli theme is
     captured only when nothing was recorded yet. *)
  let is_cxu_host name =
    match find_theme name with
    | Some known -> host_name known = name
    | None -> false
  in
  let previous, previous_mode =
    match cli_theme_name () with
    | Some name
      when name <> host_name theme
           && (store.previous = None || not (is_cxu_host name)) ->
        (Some name, cli_theme_mode ())
    | _ -> (store.previous, store.previous_mode)
  in
  set_cli_theme (host_name theme)
    (if theme.palette.dark then "dark" else "light");
  let store = add_installed store theme.id in
  save_store
    {
      store with
      current = Some theme.id;
      theme_mode =
        Some (Option.value theme_mode ~default:theme.id);
      previous;
      previous_mode;
    };
  [
    Printf.sprintf "cxu theme: %s (%s) applied"
      theme.name (host_name theme);
    Printf.sprintf "installed %s" (theme_file theme);
  ]

(* useThemePluginActions installThemePlugin: add to the
   installed set AND switch to it. *)
let install_theme theme =
  Printf.sprintf "cxu theme: %s installed" theme.id
  :: apply_theme theme

let official_light () = find_theme "official-light"

(* uninstallThemePlugin / removeCustomThemePlugin: the
   installedByDefault set can never be uninstalled; when
   the uninstalled theme is current, fall back to
   official-light. *)
let uninstall_theme theme =
  if List.mem theme.id default_installed_ids then
    Error
      (Printf.sprintf
         "%s is installed by default and cannot be uninstalled"
         theme.id)
  else
    let store = load_store () in
    if not (is_installed store theme) then
      Ok [ Printf.sprintf "cxu theme: %s is not installed" theme.id ]
    else begin
      let was_current = active_theme_id () = Some theme.id in
      save_store
        {
          store with
          installed_ids =
            normalize_installed_ids
              (List.filter
                 (fun id -> id <> theme.id)
                 store.installed_ids);
        };
      (try Sys.remove (theme_file theme) with Sys_error _ -> ());
      if was_current then
        match official_light () with
        | Some fallback ->
            Ok
              (Printf.sprintf "cxu theme: %s uninstalled" theme.id
               :: apply_theme fallback)
        | None ->
            Ok
              [ Printf.sprintf "cxu theme: %s uninstalled" theme.id ]
      else
        Ok [ Printf.sprintf "cxu theme: %s uninstalled" theme.id ]
    end

(* Back to the host theme that was active before cxu, with
   ITS dark/light mode (captured at apply time, or derived
   when the previous theme is itself a cxu theme).
   Terminal mode is left alone. *)
let restore () =
  let store = load_store () in
  match store.previous with
  | None ->
      Error
        "no previous theme recorded; nothing to restore \
         (cli.json left unchanged)"
  | Some previous ->
  let mode =
    match store.previous_mode with
    | Some mode -> mode
    | None -> (
        let id =
          if
            String.length previous > 4
            && String.sub previous 0 4 = "cxu-"
          then
            String.sub previous 4 (String.length previous - 4)
          else previous
        in
        match find_theme id with
        | Some theme when host_name theme = previous ->
            if theme.palette.dark then "dark" else "light"
        | _ -> "dark")
  in
  set_cli_theme previous mode;
  let current, theme_mode =
    match find_theme previous with
    | Some theme when host_name theme = previous ->
        (Some theme.id, Some theme.id)
    | _ -> (None, None)
  in
  save_store { store with current; theme_mode };
  Ok
    [ Printf.sprintf "cxu theme: restored %s (%s)" previous mode ]

(* Terminal cli|web only: no theme switch either way. *)
let set_terminal_mode mode =
  let store = load_store () in
  save_store { store with terminal_mode = mode };
  [
    Printf.sprintf "cxu terminal theme: %s (%s)" mode
      (if mode = "web" then "Follow WEB" else "CLI default");
  ]

let list_lines () =
  let store = load_store () in
  let active_id = active_theme_id () in
  ("Quick theme switcher"
   :: (match active_id with
       | None ->
           "Theme mode: host theme "
           ^ Option.value (cli_theme_name ()) ~default:"(unset)"
           ^ " via /theme (cxu theme not active)"
       | Some _ when store.theme_mode = Some "system" ->
           "Theme mode: system (resolved: "
           ^ Option.value active_id ~default:"official-light"
           ^ ")"
       | Some id -> "Theme mode: " ^ id)
   :: Printf.sprintf "Terminal: %s"
        (if store.terminal_mode = "web" then "Follow WEB"
         else "CLI default")
   :: List.map
        (fun theme ->
          let active = active_id = Some theme.id in
          let marker =
            if active then "✓"
            else
              Printf.sprintf "●%s ●%s ●%s"
                theme.preview_primary theme.preview_secondary
                theme.preview_background
          in
          Printf.sprintf "%s %s%s — %s" marker theme.name
            (if active then " (Current)"
             else if not (is_installed store theme) then
               " [not installed]"
             else "")
            theme.description)
        (all_themes ()))
  @ [ "use: /cxu-theme <id>   e.g. /cxu-theme sakura-pink" ]

let show_lines theme =
  let store = load_store () in
  let p = theme.palette in
  [
    Printf.sprintf "%s (%s) — %s" theme.name theme.id
      theme.description;
    Printf.sprintf
      "source %s, installedByDefault %b, installed %b, %s"
      theme.source theme.installed_by_default
      (is_installed store theme)
      (if p.dark then "dark" else "light");
    Printf.sprintf "preview primary %s secondary %s background %s"
      theme.preview_primary theme.preview_secondary
      theme.preview_background;
    Printf.sprintf
      "palette primary %s/%s/%s secondary %s/%s/%s bg %s paper %s panel %s"
      p.primary p.primary_light p.primary_dark p.secondary
      p.secondary_light p.secondary_dark p.default_bg p.paper
      p.panel;
    Printf.sprintf "text %s / %s, divider %s, contrast %s"
      p.text_primary p.text_secondary p.divider_base
      p.contrast_text;
    Printf.sprintf "assets %s, layout %s"
      (if theme.assets = None then "none" else "present")
      (if theme.layout = None then "none" else "present");
    Printf.sprintf "host theme %s, file %s" (host_name theme)
      (theme_file theme);
  ]

let status_lines () =
  let store = load_store () in
  [
    Printf.sprintf "cxu theme current: %s"
      (match active_theme_id () with
       | Some id -> id
       | None ->
           "(none; host theme "
           ^ Option.value (cli_theme_name ()) ~default:"(unset)"
           ^ " via /theme)");
    Printf.sprintf "last cxu pick: %s"
      (Option.value store.current ~default:"(none)");
    Printf.sprintf "theme mode: %s"
      (Option.value store.theme_mode ~default:"(none)");
    Printf.sprintf "terminal mode: %s (%s)" store.terminal_mode
      (if store.terminal_mode = "web" then "Follow WEB"
       else "CLI default");
    Printf.sprintf "installed ids (%d): %s"
      (List.length store.installed_ids)
      (String.concat ", " store.installed_ids);
    Printf.sprintf "cli.json theme: %s"
      (Option.value (cli_theme_name ()) ~default:"(unset)");
    Printf.sprintf "themes in pack: %d builtin + %d user-defined"
      (List.length themes) (List.length store.custom);
  ]

let help_lines () =
  [
    "/cxu-theme [id]  list themes, or apply one";
    "/cxu-theme-list  quick theme switcher list";
    "/cxu-theme-show <id>  palette details";
    "/cxu-theme-use <id>  apply a theme";
    "/cxu-theme-install [id|all]  install (and apply) a theme";
    "/cxu-theme-remove [id|all]  uninstall (defaults stay; \
     current falls back to official-light)";
    "/cxu-theme-restore  back to previous host theme";
    "/cxu-theme-mode cli|web  terminal only: CLI default / \
     Follow WEB";
    "/cxu-theme-status  current theme, mode, installed ids";
    "/cxu-theme-system [dark|light]  system mode (persisted; \
     unknown preference = light)";
    "/cxu-theme-import <path>  import ThemePlugin JSON \
     (new id, applied immediately)";
    "/cxu-theme-export <id|all> <path>  export ThemePlugin JSON";
    "/cxu-theme-delete <id>  delete a user-defined theme";
    "ids: "
    ^ String.concat ", "
        (List.map (fun t -> t.id) (all_themes ()));
  ]

let command_names =
  [
    ("cxu-theme", "cxu theme pack: list or apply a theme");
    ("cxu-theme-list", "List cxu themes (quick switcher)");
    ("cxu-theme-show", "Show a cxu theme palette");
    ("cxu-theme-use", "Apply a cxu theme");
    ("cxu-theme-install", "Install and apply a cxu theme");
    ("cxu-theme-remove", "Uninstall a cxu theme");
    ("cxu-theme-restore", "Restore previous theme");
    ("cxu-theme-mode", "Terminal theme mode cli|web");
    ("cxu-theme-status", "cxu theme status");
    ("cxu-theme-system", "System theme (dark/light preference)");
    ("cxu-theme-import", "Import user-defined cxu theme JSON");
    ("cxu-theme-export", "Export cxu theme JSON");
    ("cxu-theme-delete", "Delete a user-defined cxu theme");
    ("cxu-theme-help", "cxu theme help");
  ]

let with_theme input f =
  let input = String.trim input in
  if input = "" then Error "usage: /cxu-theme <id> (see /cxu-theme)"
  else
    match find_theme input with
    | Some theme -> Ok (f theme)
    | None ->
        Error
          (Printf.sprintf
             "unknown cxu theme %S (see /cxu-theme)" input)

(* theme-provider.tsx useResolvedThemeMode: "system" ->
   official-black when dark is preferred, else
   official-light; an unknown preference is light (the
   matchMedia default is false). Preference order:
   explicit argument, CXU_THEME_SYSTEM=dark|light,
   COLORFGBG background index (0-6/8 = dark background). *)
let prefers_dark input =
  match normalize input with
  | "dark" -> Some true
  | "light" -> Some false
  | _ -> (
      match Sys.getenv_opt "CXU_THEME_SYSTEM" with
      | Some "dark" -> Some true
      | Some "light" -> Some false
      | _ -> (
          match Sys.getenv_opt "COLORFGBG" with
          | Some value -> (
              match
                List.rev (String.split_on_char ';' value)
              with
              | bg :: _ -> (
                  match int_of_string_opt (String.trim bg) with
                  | Some index -> Some (index <= 6 || index = 8)
                  | None -> None)
              | [] -> None)
          | None -> None))

let system_resolved input =
  system_theme (Option.value (prefers_dark input) ~default:false)

(* System mode persists as themeMode="system"; the
   resolved theme is applied now and re-resolved on the
   next system command / restart check. *)
let apply_system input =
  let input = String.trim input in
  if input <> "" && normalize input <> "dark" && normalize input <> "light"
  then
    Error
      (Printf.sprintf
         "usage: /cxu-theme-system [dark|light] (got %S)" input)
  else
  match system_resolved input with
  | Some theme ->
      Ok
        (Printf.sprintf
           "system mode -> %s (%s preference)" theme.id
           (if theme.palette.dark then "dark" else "light")
         :: apply_theme ~theme_mode:"system" theme)
  | None -> Error "system theme unavailable"

(* normalizeImportedThemePlugin: the imported id is never
   trusted; a fresh user-<slug>-import id is generated
   from the name, source is forced to user-defined and
   installedByDefault to false. Assets/layout pass
   through verbatim after the safe-URL check. *)
let imported_theme json =
  let bad_object_field =
    List.find_opt
      (fun name ->
        match List.assoc_opt name (fields_of json) with
        | Some (Json.Object _) | Some Json.Null | None -> false
        | Some _ -> true)
      [ "assets"; "layout" ]
  in
  match bad_object_field with
  | Some name -> Error ("theme " ^ name ^ " must be an object")
  | None -> (
      match unsafe_asset_field json with
      | Some field ->
      Error
        (Printf.sprintf
           "unsafe theme asset URL in %s (http(s), blob: or \
            data:image/ / data:video/ only)"
           field)
      | None -> (
      (* give theme_of_plugin_json a placeholder id when the
         file omits one; it is replaced below either way *)
      let json =
        match get_string "id" json with
        | Some id when id <> "" -> json
        | _ ->
            Json.Object
              (("id", Json.String "imported")
               :: List.remove_assoc "id" (fields_of json))
      in
      match get_string "name" json with
      | Some name when String.trim name <> "" -> (
      match theme_of_plugin_json json with
      | None ->
          Error
            "invalid ThemePlugin entry (need name + \
             preview.primary/secondary/background #hex)"
      | Some theme ->
          let slug =
            (* slug: lowercase, [^a-z0-9]+ -> "-", trimmed *)
            let buf = Buffer.create (String.length theme.name) in
            let last_dash = ref true in
            String.iter
              (fun c ->
                let c = Char.lowercase_ascii c in
                if
                  (c >= 'a' && c <= 'z')
                  || (c >= '0' && c <= '9')
                then begin
                  Buffer.add_char buf c;
                  last_dash := false
                end
                else if not !last_dash then begin
                  Buffer.add_char buf '-';
                  last_dash := true
                end)
              theme.name;
            let raw = Buffer.contents buf in
            let raw =
              if String.length raw > 28 then
                String.sub raw 0 28
              else raw
            in
            let raw =
              if
                String.length raw > 0
                && raw.[String.length raw - 1] = '-'
              then String.sub raw 0 (String.length raw - 1)
              else raw
            in
            if raw = "" then "theme" else raw
          in
          Ok
            {
              theme with
              id = "user-" ^ slug ^ "-import";
              source = "user-defined";
              installed_by_default = false;
              layout =
                normalize_layout
                  ~primary:theme.preview_primary
                  ~secondary:theme.preview_secondary ~fill:true json;
            })
      | _ ->
          Error
            "Theme plugin JSON requires a name (and preview \
             #hex colors)"))

let max_import_bytes = 16 * 1024 * 1024

let read_import_file path =
  let path = expand_home path in
  let oversize =
    try (Unix.stat path).Unix.st_size > max_import_bytes
    with Unix.Unix_error _ -> false
  in
  if oversize then
    Error
      (Printf.sprintf
         "%s is larger than 16 MiB; theme plugin JSON must be \
          smaller than 16 MiB"
         path)
  else
  match read_file_opt path with
  | None -> Error ("cannot read " ^ path)
  | Some text -> (
      match Json.parse text with
      | Error error ->
          Error
            (path ^ " parse failed: "
            ^ Json.error_to_string error)
      | Ok json ->
          let items =
            match json with
            | Json.Array items -> items
            | Json.Object _ -> [ json ]
            | _ -> []
          in
          if items = [] then
            Error "no ThemePlugin entries in file"
          else
            let rec collect acc = function
              | [] -> Ok (List.rev acc)
              | item :: rest -> (
                  match imported_theme item with
                  | Ok theme -> collect (theme :: acc) rest
                  | Error _ as error -> error)
            in
            collect [] items)

(* saveCustomThemePlugin semantics: importing installs
   the theme(s) and applies the last one immediately. *)
let import_themes path =
  match read_import_file path with
  | Error _ as error -> error
  | Ok accepted ->
      let store = load_store () in
      let custom =
        List.fold_left
          (fun acc theme ->
            theme
            :: List.filter (fun old -> old.id <> theme.id) acc)
          store.custom accepted
      in
      let store =
        List.fold_left
          (fun acc theme -> add_installed acc theme.id)
          { store with custom } accepted
      in
      save_store store;
      List.iter install_theme_file accepted;
      let last = List.nth accepted (List.length accepted - 1) in
      Ok
        (List.map
           (fun theme ->
             Printf.sprintf
               "imported user-defined theme %s (%s), installed %s"
               theme.name theme.id (theme_file theme))
           accepted
        @ apply_theme last
        @ [
            "imported theme is now the current theme; use \
             Restore previous theme to go back";
          ])

(* First word + the rest of the string verbatim, so paths
   containing spaces survive (import takes the whole
   input as its path). *)
let split_first input =
  let input = String.trim input in
  match String.index_opt input ' ' with
  | None -> (input, "")
  | Some index ->
      ( String.sub input 0 index,
        String.trim
          (String.sub input (index + 1)
             (String.length input - index - 1)) )

let exec name input =
  let input = String.trim input in
  match name with
  | "cxu-theme" ->
      if input = "" then Ok (list_lines ())
      else if normalize input = "system" then apply_system ""
      else with_theme input apply_theme
  | "cxu-theme-system" -> apply_system input
  | "cxu-theme-import" ->
      if input = "" then
        Error "usage: /cxu-theme-import <path>"
      else import_themes input
  | "cxu-theme-export" -> (
      let id, path = split_first input in
      let path, force =
        let suffix = " --force" in
        if
          String.length path > String.length suffix
          && String.sub path
               (String.length path - String.length suffix)
               (String.length suffix)
             = suffix
        then
          ( String.trim
              (String.sub path 0
                 (String.length path - String.length suffix)),
            true )
        else (path, false)
      in
      let path = expand_home path in
      if id = "" || path = "" then
        Error "usage: /cxu-theme-export <id|all> <path> [--force]"
      else if Sys.file_exists path && not force then
        Error
          (path
           ^ " already exists; re-run with --force to overwrite")
      else if normalize id = "all" then begin
        let all = all_themes () in
        write_file path
          (Json.to_string_pretty
             (Json.Array (List.map plugin_json_of_theme all))
          ^ "\n");
        Ok
          [
            Printf.sprintf "exported %d themes to %s"
              (List.length all) path;
          ]
      end
      else
        with_theme id (fun theme ->
            write_file path
              (Json.to_string_pretty
                 (plugin_json_of_theme theme)
              ^ "\n");
            [ Printf.sprintf "exported %s to %s" theme.id path ]))
  | "cxu-theme-delete" ->
      let store = load_store () in
      (match
         List.find_opt
           (fun theme ->
             theme.id = normalize input
             || normalize theme.name = normalize input)
           store.custom
       with
       | None ->
           Error
             ("no user-defined theme: " ^ input
            ^ " (builtin themes cannot be deleted)")
       | Some theme ->
           let was_current =
             active_theme_id () = Some theme.id
           in
           save_store
             {
               store with
               custom =
                 List.filter
                   (fun old -> old.id <> theme.id)
                   store.custom;
               installed_ids =
                 normalize_installed_ids
                   (List.filter
                      (fun id -> id <> theme.id)
                      store.installed_ids);
             };
           (try Sys.remove (theme_file theme)
            with Sys_error _ -> ());
           if was_current then
             match official_light () with
             | Some fallback ->
                 Ok
                   (Printf.sprintf
                      "deleted user-defined theme %s" theme.id
                    :: apply_theme fallback)
             | None ->
                 Ok
                   [
                     Printf.sprintf
                       "deleted user-defined theme %s" theme.id;
                   ]
           else
             Ok
               [
                 Printf.sprintf "deleted user-defined theme %s"
                   theme.id;
               ])
  | "cxu-theme-list" -> Ok (list_lines ())
  | "cxu-theme-show" -> with_theme input show_lines
  | "cxu-theme-use" -> with_theme input apply_theme
  | "cxu-theme-install" ->
      if input = "" || normalize input = "all" then begin
        (* bulk file install for the panel action: every
           theme joins the installed set, current theme and
           terminal mode are untouched *)
        let all = all_themes () in
        List.iter install_theme_file all;
        let store = load_store () in
        save_store
          (List.fold_left
             (fun acc theme -> add_installed acc theme.id)
             store all);
        Ok
          [
            Printf.sprintf "installed %d cxu themes into %s"
              (List.length all) (themes_dir ());
          ]
      end
      else with_theme input install_theme
  | "cxu-theme-remove" ->
      if input = "" || normalize input = "all" then begin
        (* uninstall everything removable; defaults stay *)
        let store = load_store () in
        let removable =
          List.filter
            (fun theme ->
              is_installed store theme
              && not
                   (List.mem theme.id default_installed_ids))
            (all_themes ())
        in
        let results =
          List.map
            (fun theme ->
              match uninstall_theme theme with
              | Ok lines -> lines
              | Error message -> [ message ])
            removable
        in
        Ok
          (List.concat results
          @ [
              Printf.sprintf
                "kept %d installed-by-default themes"
                (List.length default_installed_ids);
            ])
      end
      else (
        match find_theme input with
        | Some theme -> uninstall_theme theme
        | None ->
            Error
              (Printf.sprintf
                 "unknown cxu theme %S (see /cxu-theme)" input))
  | "cxu-theme-restore" -> restore ()
  | "cxu-theme-mode" -> (
      match normalize input with
      | "cli" -> Ok (set_terminal_mode "cli")
      | "web" -> Ok (set_terminal_mode "web")
      | _ -> Error "usage: /cxu-theme-mode cli|web")
  | "cxu-theme-status" -> Ok (status_lines ())
  | "cxu-theme-help" -> Ok (help_lines ())
  | _ -> Error ("unknown cxu-theme command: " ^ name)

(* Host theme request for the TUI dispatch_result: apply /
   install / import paint immediately, uninstalling or
   deleting the current theme paints official-light,
   restore returns to the pre-cxu theme. Terminal mode
   changes paint nothing (decoupled). *)
let theme_request name input =
  let input = String.trim input in
  let apply theme =
    Some
      (Json.Object
         [
           ("name", Json.String (host_name theme));
           ("document", document theme);
         ])
  in
  let fallback_if_current theme =
    if active_theme_id () = Some theme.id then
      match official_light () with
      | Some fallback -> apply fallback
      | None -> None
    else None
  in
  match name with
  | "cxu-theme-system" -> (
      match system_resolved input with
      | Some theme -> apply theme
      | None -> None)
  | "cxu-theme" when normalize input = "system" -> (
      match system_resolved "" with
      | Some theme -> apply theme
      | None -> None)
  | "cxu-theme" | "cxu-theme-use" | "cxu-theme-install" -> (
      match find_theme input with
      | Some theme -> apply theme
      | None -> None)
  | "cxu-theme-import" -> (
      match read_import_file input with
      | Ok accepted ->
          apply
            (List.nth accepted (List.length accepted - 1))
      | Error _ -> None)
  | "cxu-theme-remove" | "cxu-theme-delete" -> (
      match find_theme input with
      | Some theme -> fallback_if_current theme
      | None -> None)
  | "cxu-theme-restore" -> (
      (* carry the exact target: the host must paint the same
         theme exec persists in cli.json, even when this
         process never applied a plugin theme itself *)
      match (load_store ()).previous with
      | None -> None
      | Some previous ->
          let document_fields =
            match find_theme previous with
            | Some theme when host_name theme = previous ->
                [ ("document", document theme) ]
            | _ -> []
          in
          Some
            (Json.Object
               ([
                  ("restore", Json.Bool true);
                  ("name", Json.String previous);
                ]
               @ document_fields)))
  | "cxu-theme-mode" -> (
      match normalize input with
      | ("cli" | "web") as mode ->
          Some
            (Json.Object [ ("terminalMode", Json.String mode) ])
      | _ -> None)
  | _ -> None

(* argv form: export's path keeps its spaces (id is argv[0],
   the rest is the path, optional trailing --force). *)
let exec_args name args =
  match (name, args) with
  | "cxu-theme-export", id :: rest ->
      exec name (id ^ " " ^ String.concat " " rest)
  | _ -> exec name (String.concat " " args)
