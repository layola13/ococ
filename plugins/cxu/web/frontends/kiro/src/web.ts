/** Kiro — web side. */
import type { WebPlugin } from "@cxu/sdk-frontend/web";
import { KIRO_MANIFEST } from "./manifest.js";

export const kiroWebPlugin: WebPlugin = {
  manifest: KIRO_MANIFEST,
  descriptor: {
    id: "kiro",
    label: "Kiro",
    icon: "/icons/kiro.svg",
    labelKeys: { name: "cliBackend.kiro" },
    builtIn: false,
  },
  installationKind: "kiro",
  providerLinkage: { providerId: null, groupId: null, model: null, skipActivation: false },
  classification: { isBuiltInMini: false, family: "kiro" },
  waterfall: { compactionLabel: "Kiro" },
};

export default kiroWebPlugin;
