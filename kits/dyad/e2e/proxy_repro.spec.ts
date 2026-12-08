// proxy_repro.spec.ts: copied into Dyad's e2e-tests/ by the workflow. Drives the real Dyad UI:
// add the test provider (its base URL is PROXY_REPRO_BASE, a non-loopback address so proxies apply),
// send "hi", then save a screenshot, the visible chat text and Dyad's main log for analysis.
// It asserts nothing on purpose: the workflow compares scenarios (no proxy / dead proxy / logger).
//
// Env set by the workflow:
//   PROXY_REPRO_OUT            folder for results
//   PROXY_REPRO_WAIT_PREVIEW   "1" = also wait for the app preview (the #3513 install path)

import fs from "fs";
import path from "path";
import { expect } from "@playwright/test";
import { test, Timeout } from "./helpers/test_helper";

test("proxy repro scenario", async ({ po }) => {
  // the #3513 scenario waits up to 6 min for a cold pnpm install; CI default is 3 min
  test.setTimeout(15 * 60_000);
  const outDir = process.env.PROXY_REPRO_OUT!;
  fs.mkdirSync(outDir, { recursive: true });
  const result: Record<string, unknown> = {
    base: process.env.PROXY_REPRO_BASE,
    tmp: process.env.TEMP,
    userDataDir: po.userDataDir,
  };

  try {
    await po.setUp();
    await po.page.screenshot({ path: path.join(outDir, "01-setup.png") });

    try {
      await po.sendPrompt("hi", { timeout: 120_000 });
      result.sendPrompt = "completed";
    } catch (error) {
      result.sendPrompt = `threw: ${String(error).slice(0, 1500)}`;
    }
    await po.page.waitForTimeout(3_000);
    await po.page.screenshot({ path: path.join(outDir, "02-after-hi.png") });

    if (process.env.PROXY_REPRO_WAIT_PREVIEW === "1") {
      try {
        await expect(po.previewPanel.getPreviewIframeElement()).toBeVisible({
          timeout: Timeout.EXTRA_LONG * 3,
        });
        result.preview = "visible";
      } catch (error) {
        result.preview = `not visible: ${String(error).slice(0, 800)}`;
      }
      await po.page.screenshot({ path: path.join(outDir, "03-preview.png") });
    }

    const text = await po.page.locator("body").innerText();
    fs.writeFileSync(path.join(outDir, "page-text.txt"), text);
    result.errorLike =
      /error|failed|cannot connect|ERR_|ECONN|UND_ERR|proxy/i.test(text);
  } catch (error) {
    result.fatal = String(error).slice(0, 2000);
    await po.page
      .screenshot({ path: path.join(outDir, "99-fatal.png") })
      .catch(() => {});
  } finally {
    fs.writeFileSync(
      path.join(outDir, "result.json"),
      JSON.stringify(result, null, 2),
    );
    // Dyad's own logs live in the temp user-data dir, which the fixture deletes after the test.
    // Copied file by file on purpose: fs.cpSync (C++ in Node 24) killed the worker with
    // 0xC0000409 when this path contained Cyrillic, so the harness avoids it.
    const logs = path.join(po.userDataDir, "logs");
    try {
      if (fs.existsSync(logs)) {
        fs.mkdirSync(path.join(outDir, "dyad-logs"), { recursive: true });
        for (const name of fs.readdirSync(logs)) {
          fs.copyFileSync(path.join(logs, name), path.join(outDir, "dyad-logs", name));
        }
      }
    } catch (error) {
      fs.writeFileSync(path.join(outDir, "log-copy-error.txt"), String(error));
    }
  }
});
