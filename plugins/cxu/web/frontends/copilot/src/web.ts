/** GitHub Copilot CLI — web side. */
import type { WebPlugin } from "@cxu/sdk-frontend/web";
import { COPILOT_MANIFEST } from "./manifest.js";

export const copilotWebPlugin: WebPlugin = {
  manifest: COPILOT_MANIFEST,
  descriptor: {
    id: "copilot",
    label: "GitHub Copilot",
    icon: "/icons/copilot.svg",
    labelKeys: { name: "cliBackend.copilot" },
    builtIn: false,
  },
  installationKind: "copilot",
  providerLinkage: { providerId: null, groupId: null, model: null, skipActivation: false },
  classification: { isBuiltInMini: false, family: "copilot" },
  waterfall: { compactionLabel: "Copilot" },
};

export default copilotWebPlugin;
