/** FreeHand — web side. Built-in TS runtime like Mini (no CLI binary to
 * discover), but not the default backend: installationKind stays null and
 * provider linkage keeps the user's current relay/group/model selection. */
import type { WebPlugin } from "@cxu/sdk-frontend/web";
import { FREEHAND_MANIFEST } from "./manifest.js";

export const freehandWebPlugin: WebPlugin = {
  manifest: FREEHAND_MANIFEST,
  descriptor: {
    id: "freehand",
    label: "FreeHand",
    icon: "/icons/freehand.svg",
    labelKeys: { name: "cliBackend.freehand", section: "app.cliSwitcherFreehandSection" },
    builtIn: false,
  },
  installationKind: null,
  providerLinkage: { providerId: null, groupId: null, model: null, skipActivation: false },
  classification: { isBuiltInMini: false, family: "freehand" },
  waterfall: { compactionLabel: "FreeHand" },
};

export default freehandWebPlugin;
