/** Kilo — web side. OpenCode-derived CLI: same runtime family. */
import type { WebPlugin } from "@cxu/sdk-frontend/web";
import { KILO_MANIFEST } from "./manifest.js";

export const kiloWebPlugin: WebPlugin = {
  manifest: KILO_MANIFEST,
  descriptor: {
    id: "kilo",
    label: "Kilo",
    icon: "/icons/kilo.svg",
    labelKeys: { name: "cliBackend.kilo" },
    builtIn: false,
  },
  installationKind: "kilo",
  providerLinkage: { providerId: null, groupId: null, model: null, skipActivation: false },
  classification: { isBuiltInMini: false, family: "opencode" },
  waterfall: { compactionLabel: "Kilo" },
};

export default kiloWebPlugin;
