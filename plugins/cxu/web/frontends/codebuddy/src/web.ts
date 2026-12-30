/** CodeBuddy Code (Tencent) — web side. */
import type { WebPlugin } from "@cxu/sdk-frontend/web";
import { CODEBUDDY_MANIFEST } from "./manifest.js";

export const codebuddyWebPlugin: WebPlugin = {
  manifest: CODEBUDDY_MANIFEST,
  descriptor: {
    id: "codebuddy",
    label: "CodeBuddy",
    icon: "/icons/codebuddy.svg",
    labelKeys: { name: "cliBackend.codebuddy" },
    builtIn: false,
  },
  installationKind: "codebuddy",
  providerLinkage: { providerId: null, groupId: null, model: null, skipActivation: false },
  classification: { isBuiltInMini: false, family: "claude" },
  waterfall: { compactionLabel: "CodeBuddy" },
};

export default codebuddyWebPlugin;
