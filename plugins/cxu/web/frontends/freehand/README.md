# FreeHand (web plugin)

Web side of the FreeHand backend plugin (`backends/freehand/`).
Declares the descriptor the host renders from: label, icon
(`/icons/freehand.svg`, served from `apps/web/public/icons/`), and
switcher section. The runtime is built into the server like Mini,
so there is no installation to discover (`installationKind: null`).
