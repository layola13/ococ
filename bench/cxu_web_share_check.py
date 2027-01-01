#!/usr/bin/env python3
"""cxu-web relay share receive/export real-browser flow
(user 2027-01-01: cxuweb 分享接收别人分享的 relay 也要做).

Original cxu web flow: the front-end encrypts/decrypts
cxu-niumao- itself (relayShare.ts, PBKDF2-HMAC-SHA256
150k + AES-256-GCM + base91, flag 1 deflate-raw);
export fetches the full provider from
GET /api/provider/details (admin surface) and encrypts
it; import decrypts, stamps sharedImport, renames a
same-id relay to a （分享） copy, and posts it as a
relay-config bundle which lands in cxu.json + sync.

This bench seeds an isolated HOME with one relay, mints
a share string for a second relay with node crypto
(flag 1, same format the web/TUI produce), then drives
real Chromium: Settings -> Relay -> 导入分享 -> wrong
password error -> correct password -> imported relay
visible; import again (same id -> copy); export the
seeded relay, read the generated share text out of the
dialog and decrypt it with node, asserting the group
key survived (details used to sanitize it away).
Share text / keys are never printed.

Usage: python3 bench/cxu_web_share_check.py <opencode> [cxu-cli]
"""
import json, os, shutil, socket, subprocess, sys, tempfile, time
import urllib.request, urllib.error

SHARE_JS = r"""
const crypto = require("crypto");
const zlib = require("zlib");
const ALPHABET = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz!#$%&'()*+,/:;<=>?@[\\]^_`{|}~";
function encodeBase91(bytes) {
  let out = "", acc = 0, bits = 0;
  for (const byte of bytes) {
    acc |= byte << bits; bits += 8;
    if (bits > 13) {
      const v = acc & 8191;
      if (v > 88) { out += ALPHABET[v % 91] + ALPHABET[Math.floor(v / 91)]; acc >>= 13; bits -= 13; }
      else { const v15 = acc & 16383; out += ALPHABET[v15 % 91] + ALPHABET[Math.floor(v15 / 91)]; acc >>= 14; bits -= 14; }
    }
  }
  if (bits > 0) { out += ALPHABET[acc % 91]; if (bits > 7 || acc > 90) out += ALPHABET[Math.floor(acc / 91)]; }
  return out;
}
function decodeBase91(text) {
  const values = new Map([...ALPHABET].map((c, i) => [c, i]));
  const out = []; let acc = 0, bits = 0, pending = -1;
  for (const c of text) {
    const v = values.get(c);
    if (v == null) throw new Error("bad base91");
    if (pending < 0) pending = v;
    else {
      const combined = pending + v * 91;
      acc |= combined << bits;
      bits += (combined & 8191) > 88 ? 13 : 14;
      while (bits >= 8) { out.push(acc & 255); acc >>= 8; bits -= 8; }
      pending = -1;
    }
  }
  if (pending >= 0) { acc |= pending << bits; bits += 7; while (bits >= 8) { out.push(acc & 255); acc >>= 8; bits -= 8; } }
  return Buffer.from(out);
}
const mode = process.argv[2];
if (mode === "encrypt") {
  const provider = JSON.parse(process.argv[3]);
  const password = process.argv[4];
  const plain = Buffer.from(JSON.stringify({ schema: "codex-ultra.relay-share.v1", provider }));
  const compressed = zlib.deflateRawSync(plain);
  const salt = crypto.randomBytes(16), iv = crypto.randomBytes(12);
  const key = crypto.pbkdf2Sync(password, salt, 150000, 32, "sha256");
  const cipher = crypto.createCipheriv("aes-256-gcm", key, iv);
  const ct = Buffer.concat([cipher.update(compressed), cipher.final(), cipher.getAuthTag()]);
  const packed = Buffer.concat([Buffer.from([1]), salt, iv, ct]);
  process.stdout.write("cxu-niumao-" + encodeBase91(packed));
} else {
  const text = process.argv[3].trim(), password = process.argv[4];
  const packed = decodeBase91(text.slice("cxu-niumao-".length));
  const flag = packed[0], salt = packed.subarray(1, 17), iv = packed.subarray(17, 29);
  const body = packed.subarray(29), tag = body.subarray(body.length - 16), ct = body.subarray(0, body.length - 16);
  const key = crypto.pbkdf2Sync(password, salt, 150000, 32, "sha256");
  const decipher = crypto.createDecipheriv("aes-256-gcm", key, iv);
  decipher.setAuthTag(tag);
  let plain = Buffer.concat([decipher.update(ct), decipher.final()]);
  if (flag === 1) plain = zlib.inflateRawSync(plain);
  const record = JSON.parse(plain.toString());
  if (record.schema !== "codex-ultra.relay-share.v1") throw new Error("bad schema");
  process.stdout.write(JSON.stringify(record.provider));
}
"""

FLOW_MJS = r"""
import { chromium } from "playwright-core";
import { writeFileSync } from "fs";
const base = process.argv[2], shareText = process.argv[3], password = process.argv[4], shotDir = process.argv[5];
const browser = await chromium.launch({ args: ["--no-sandbox"] });
const page = await browser.newPage({ viewport: { width: 1440, height: 1000 } });
const errors = [];
page.on("pageerror", e => errors.push("pageerror: " + e.message));
const text = async () => await page.evaluate(() => {
  const root = document.body?.cloneNode(true);
  root?.querySelectorAll("script, style").forEach(e => e.remove());
  return (root?.textContent || "").replace(/\s+/g, " ");
});
const shot = async name => { await page.screenshot({ path: `${shotDir}/${name}.png` }); };
let fail = "";
await page.goto(`${base}/cxu-web`, { waitUntil: "domcontentloaded", timeout: 60000 });
await page.waitForFunction(() => (document.body?.textContent || "").includes("New Chat"), { timeout: 45000 }).catch(() => {});
await page.waitForTimeout(2500);
const skip = page.getByText("Skip guide", { exact: true }).first();
if (await skip.count()) { await skip.click(); await page.waitForTimeout(1000); }
// Settings -> Relay
const settingsBox = await page.evaluate(() => {
  const els = [...document.querySelectorAll("button, [role='button'], a")];
  const visible = els.filter(e => {
    const r = e.getBoundingClientRect();
    return r.width > 0 && r.height > 0 && r.x >= 0 && r.y >= 0 && (e.textContent || "").includes("Settings");
  });
  const el = visible[visible.length - 1];
  if (!el) return null;
  const r = el.getBoundingClientRect();
  return { x: r.x + r.width / 2, y: r.y + r.height / 2 };
});
if (!settingsBox) fail += "settings button not found\n";
else await page.mouse.click(settingsBox.x, settingsBox.y);
await page.waitForTimeout(2500);
console.log("AFTER SETTINGS:", (await text()).slice(0, 600));
await shot("00-settings");
await page.evaluate(() => {
  const els = [...document.querySelectorAll("button, [role='button'], a, li, div")];
  const el = els.filter(e => /^Relay( channels)?$/i.test((e.textContent || "").trim()))
    .find(e => { const r = e.getBoundingClientRect(); return r.width > 0 && r.height > 0; });
  if (el) el.click();
});
await page.waitForTimeout(2500);
let t = await text();
if (!t.includes("mine")) fail += "seeded relay mine not visible\n";
await shot("01-relay");
const clickText = async (label) => {
  const ok = await page.evaluate((label) => {
    const els = [...document.querySelectorAll("button")];
    const el = els.filter(e => (e.textContent || "").trim() === label)
      .find(e => { const r = e.getBoundingClientRect(); return r.width > 0 && r.height > 0; });
    if (!el) return false;
    el.click();
    return true;
  }, label);
  if (!ok) fail += `button not found: ${label}\n`;
  await page.waitForTimeout(1000);
};
const importShare = async (pw) => {
  for (let attempt = 0; attempt < 3; attempt++) {
    await clickText("导入分享");
    const opened = await page.waitForFunction(() =>
      [...document.querySelectorAll(".MuiDialog-root textarea")]
        .some(e => e.getBoundingClientRect().width > 0),
      { timeout: 5000 }).then(() => true).catch(() => false);
    if (opened) break;
  }
  const dialog = page.locator(".MuiDialog-root").last();
  await dialog.locator("textarea").first().fill(shareText);
  await dialog.locator("input[type='password']").first().fill(pw);
  await clickText("直接导入");
  await page.waitForTimeout(3000);
};
// wrong password first: explicit error, dialog stays
await importShare("wrong-password");
t = await text();
await shot("02-wrong-password");
if (!t.includes("分享内容或密码无效")) fail += "wrong password error not shown\n";
await clickText("取消");
await page.waitForTimeout(800);
// correct password: imported relay appears
await importShare(password);
await page.waitForFunction(() => (document.body?.textContent || "").includes("friend"), { timeout: 20000 }).catch(() => {});
t = await text();
await shot("03-imported");
if (!t.includes("friend")) fail += "imported relay friend not visible after import\n";
// same id again: original web renames to a （分享） copy
await importShare(password);
await page.waitForFunction(() => {
  const t = document.body?.textContent || "";
  return t.includes("（分享）") || t.includes("friend-shared-");
}, { timeout: 20000 }).catch(() => {});
t = await text();
await shot("04-copy");
if (!t.includes("（分享）") && !t.includes("friend-shared-")) fail += "same-id import did not become a copy\n";
// export seeded relay: share icon on its row
const shareClicked = await page.evaluate(() => {
  const el = [...document.querySelectorAll("[aria-label='分享中转站']")]
    .find(e => { const r = e.getBoundingClientRect(); return r.width > 0 && r.height > 0; });
  if (!el) return false;
  el.click();
  return true;
});
if (!shareClicked) fail += "share export button not found\n";
else {
  await page.waitForTimeout(1000);
  const dialog = page.locator(".MuiDialog-root").last();
  const pws = dialog.locator("input[type='password']");
  await pws.nth(0).fill(password);
  await pws.nth(1).fill(password);
  await clickText("生成分享内容");
  await page.waitForTimeout(4000);
  const exported = await dialog.locator("textarea").first().inputValue().catch(() => "");
  await shot("05-exported");
  if (!exported.startsWith("cxu-niumao-")) fail += "exported share text missing\n";
  else writeFileSync(`${shotDir}/exported-share.txt`, exported);
}
console.log("ERRORS:", errors.slice(0, 8).join(" | "));
if (fail) { console.log("SHARE FLOW FAIL\n" + fail); process.exit(1); }
console.log("SHARE FLOW OK (real chromium)");
await browser.close();
"""


sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from cxu_web_harness import spawn_backend, stop_backend

def free_port():
    s = socket.socket(); s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]; s.close(); return port


def provider(pid, model, key):
    return {
        "id": pid, "name": pid, "kind": "responsesRelay",
        "baseUrl": "https://example.invalid/v1",
        "defaultModel": model, "nativeModels": [model],
        "modelAliases": [],
        "groups": [{"id": "default", "name": "default", "kind": "text",
                    "status": "enabled", "groupRatio": 1,
                    "keys": [key], "models": [model],
                    "responseProtocol": "openai"}],
        "createdAt": 1, "updatedAt": 1}


def main():
    binary = os.path.abspath(sys.argv[1])
    cxu_cli = os.path.abspath(sys.argv[2]) if len(sys.argv) > 2 else None
    repo = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    asset = os.path.join(repo, "plugins/cxu/web/assets/index.html")
    cache = os.path.expanduser("~/.cache/cxu-flow")
    os.makedirs(cache, exist_ok=True)
    tmp = tempfile.mkdtemp(prefix="cxu-share-", dir=cache)
    home = os.path.join(tmp, "home")
    cfg = os.path.join(home, ".config/opencode")
    dest = os.path.join(cfg, "plugins/cxu/web/assets")
    os.makedirs(dest)
    proj = os.path.join(tmp, "proj"); os.makedirs(proj)
    shutil.copy(asset, os.path.join(dest, "index.html"))
    if cxu_cli and os.path.exists(cxu_cli):
        shutil.copy(cxu_cli, os.path.join(cfg, "plugins/cxu/cxu"))
        os.chmod(os.path.join(cfg, "plugins/cxu/cxu"), 0o755)
    port = free_port()
    token = "share-check-token"
    password = "share-check-password"
    with open(os.path.join(cfg, "cxu-web.json"), "w") as f:
        json.dump({"enabled": True, "port": port, "token": token}, f)
    with open(os.path.join(cfg, "cxu.json"), "w") as f:
        json.dump({"providers": [provider("mine", "mine-model-1",
                                          "sk-mine-seeded-key")]}, f)
    # share string for a friend's relay, web/TUI format
    share_js = os.path.join(tmp, "share.cjs")
    with open(share_js, "w") as f:
        f.write(SHARE_JS)
    friend = provider("friend", "friend-model-1", "sk-friend-shared-key")
    share_text = subprocess.run(
        ["node", share_js, "encrypt", json.dumps(friend), password],
        check=True, capture_output=True, text=True).stdout.strip()
    assert share_text.startswith("cxu-niumao-")
    env = dict(os.environ, HOME=home,
               OPENCODE_SERVER_PASSWORD="share-check-pw",
               XDG_CONFIG_HOME=os.path.join(home, ".config"),
               XDG_DATA_HOME=os.path.join(home, ".local", "share"),
               XDG_CACHE_HOME=os.path.join(home, ".cache"),
               XDG_STATE_HOME=os.path.join(home, ".local", "state"))
    # web-backend back end (0.1.253: core only proxies /api/*;
    # serve alone answers 401) -- spawn like /cxu-web on does.
    backend_proc = spawn_backend(repo, cfg, env, port, proj)
    if backend_proc is None:
        return 1
    proc = subprocess.Popen([binary, "serve", "--port", str(port)],
                            cwd=proj, env=env,
                            stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT)
    try:
        for _ in range(60):
            try:
                urllib.request.urlopen(
                    f"http://127.0.0.1:{port}/cxu-web", timeout=2)
                break
            except urllib.error.HTTPError:
                break
            except Exception:
                time.sleep(0.5)
        else:
            print("serve did not come up"); return 1

        def api(path):
            req = urllib.request.Request(
                f"http://127.0.0.1:{port}{path}",
                headers={"x-codex-ui-token": token})
            with urllib.request.urlopen(req, timeout=5) as r:
                return json.load(r)
        # details carries keys (share export), list masked
        details = api("/api/provider/details?providerId=mine")["data"]
        assert details["groups"][0]["keys"] == ["sk-mine-seeded-key"], \
            "details lost group keys"
        listing = api("/api/codex/relay-settings")
        assert "sk-mine-seeded" not in json.dumps(listing), \
            "key leaked in relay list"
        print("API OK details full, list masked")
        # shared playwright install: per-run npm+chromium
        # download dominates the bench wall time
        js = os.path.join(cache, "share-js"); os.makedirs(js, exist_ok=True)
        with open(os.path.join(js, "flow.mjs"), "w") as f:
            f.write(FLOW_MJS)
        benv = dict(os.environ,
                    PLAYWRIGHT_BROWSERS_PATH=os.path.join(cache, "browsers"))
        if not os.path.exists(os.path.join(
                js, "node_modules/playwright-core/package.json")):
            subprocess.run(["npm", "init", "-y"], cwd=js, check=True,
                           stdout=subprocess.DEVNULL)
            subprocess.run(["npm", "i", "playwright-core", "--no-audit",
                            "--no-fund"], cwd=js, check=True,
                           stdout=subprocess.DEVNULL)
        browsers = os.path.join(cache, "browsers")
        if not os.path.isdir(browsers) or not os.listdir(browsers):
            subprocess.run(["npx", "playwright-core", "install",
                            "chromium-headless-shell"], cwd=js, check=True,
                           env=benv, stdout=subprocess.DEVNULL)
        shots = os.path.join(tmp, "shots"); os.makedirs(shots)
        r = subprocess.run(
            ["node", "flow.mjs", f"http://127.0.0.1:{port}",
             share_text, password, shots],
            cwd=js, timeout=240, env=benv)
        print("shots:", shots)
        if r.returncode != 0:
            return r.returncode
        # store: friend + copy landed with keys, sharedImport
        with open(os.path.join(cfg, "cxu.json")) as f:
            store = json.load(f)
        ids = [p["id"] for p in store["providers"]]
        assert "friend" in ids, ids
        copies = [p for p in store["providers"]
                  if p["id"].startswith("friend-shared-")]
        assert copies, ids
        for entry in store["providers"]:
            if entry["id"].startswith("friend"):
                assert entry["groups"][0]["keys"] == \
                    ["sk-friend-shared-key"], entry["id"]
                assert entry["sharedImport"]["source"] == \
                    "codex-ultra-share", entry["id"]
        # composer surface: relay directory lists friend model
        relays = json.dumps(api("/api/codex/relays"))
        assert "friend" in relays, "friend not in relay directory"
        # exported share decrypts back with the seeded key
        with open(os.path.join(shots, "exported-share.txt")) as f:
            exported = f.read().strip()
        out = subprocess.run(
            ["node", share_js, "decrypt", exported, password],
            check=True, capture_output=True, text=True).stdout
        exported_provider = json.loads(out)
        assert exported_provider["id"] == "mine", exported_provider["id"]
        assert exported_provider["groups"][0]["keys"] == \
            ["sk-mine-seeded-key"], "exported share lost keys"
        print("STORE OK friend + copy + exported share keys intact")
        return 0
    finally:
        proc.terminate()
        stop_backend(backend_proc)
        try:
            proc.wait(timeout=5)
        except Exception:
            proc.kill()


if __name__ == "__main__":
    sys.exit(main())
