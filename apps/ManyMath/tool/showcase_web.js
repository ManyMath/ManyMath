// Captures the web and phone screenshots for the site's showcase from the
// built web app. Run through tool/capture_showcase.sh, which builds and
// serves the app and seeds the documents.
//
//   NODE_PATH=<node_modules with playwright> \
//     node tool/showcase_web.js <base-url> <shots-dir> web|phone...
//
// Each shot starts in a fresh browser profile whose storage holds the
// invented documents from tool/showcase_seed.dart, so no shot depends on
// another. Controls are found by their accessibility labels (Flutter's
// semantics tree), never by fixed positions. Any request to another host
// fails the run.
const { chromium } = require("playwright");
const { execFileSync } = require("child_process");
const fs = require("fs");
const path = require("path");

const [BASE, OUT, ...PLATFORMS] = process.argv.slice(2);
const APP = path.resolve(__dirname, "..");
const DART = process.env.DART || "dart";

const VIEWPORTS = {
  web: { viewport: { width: 1152, height: 720 }, deviceScaleFactor: 2 },
  // The reduced user agent Chrome sends on Android, so the app lays out for
  // touch as it does on a phone.
  phone: {
    viewport: { width: 390, height: 844 },
    deviceScaleFactor: 2,
    isMobile: true,
    hasTouch: true,
    userAgent:
      "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) " +
      "Chrome/131.0.0.0 Mobile Safari/537.36",
  },
};

function seed(theme, open, split) {
  const args = ["tool/showcase_seed.dart", "--format", "web", "--theme", theme, "--open", open];
  if (split) args.push("--split", String(split));
  return JSON.parse(execFileSync(DART, args, { cwd: APP, encoding: "utf8" }));
}

async function nodes(page) {
  return page.evaluate(() => {
    const out = [];
    for (const el of document.querySelectorAll("flt-semantics, flt-semantics *")) {
      const label = el.getAttribute("aria-label");
      const own = [...el.childNodes]
        .filter((n) => n.nodeType === 3)
        .map((n) => n.textContent)
        .join("")
        .trim();
      const text = label || own;
      if (!text) continue;
      const r = el.getBoundingClientRect();
      if (r.width === 0 || r.height === 0) continue;
      out.push({ text, role: el.getAttribute("role") || "", x: r.x, y: r.y, w: r.width, h: r.height });
    }
    return out;
  });
}

async function find(page, pattern, timeout = 15000) {
  const start = Date.now();
  for (;;) {
    const hits = (await nodes(page)).filter((n) => pattern.test(n.text));
    hits.sort((a, b) => a.w * a.h - b.w * b.h);
    if (hits.length) return hits[0];
    if (Date.now() - start > timeout) throw new Error(`no control labelled ${pattern}`);
    await page.waitForTimeout(150);
  }
}

async function tap(page, pattern, touch) {
  const n = await find(page, pattern);
  const x = n.x + n.w / 2;
  const y = n.y + n.h / 2;
  if (touch) await page.touchscreen.tap(x, y);
  else await page.mouse.click(x, y);
  await page.waitForTimeout(700);
  return n;
}

// Opens the app in a fresh profile seeded for one shot and waits for the
// first render.
async function open(browser, platform, theme, doc, split) {
  const context = await browser.newContext({ ...VIEWPORTS[platform], colorScheme: "light" });
  const storage = seed(theme, doc, split);
  await context.addInitScript((items) => {
    if (sessionStorage.getItem("showcase-seeded")) return;
    for (const [key, value] of Object.entries(items)) localStorage.setItem(key, value);
    sessionStorage.setItem("showcase-seeded", "1");
  }, storage);
  const page = await context.newPage();
  page.on("request", (request) => {
    const origin = new URL(request.url()).origin;
    if (origin !== new URL(BASE).origin && !origin.startsWith("data:")) offHost.add(origin);
  });
  await page.goto(`${BASE}/edit/`, { waitUntil: "networkidle" });
  await page.waitForSelector("flt-semantics-placeholder", { state: "attached", timeout: 30000 });
  // Turn on the semantics tree. On a phone the engine waits for a pointer
  // sequence on the placeholder rather than a click.
  for (let i = 0; i < 20 && !(await nodes(page)).length; i++) {
    await page.evaluate(() => {
      const el = document.querySelector("flt-semantics-placeholder");
      if (!el) return;
      const r = el.getBoundingClientRect();
      const at = { bubbles: true, clientX: r.x + r.width / 2, clientY: r.y + r.height / 2 };
      for (const type of ["pointerdown", "pointerup"]) el.dispatchEvent(new PointerEvent(type, at));
      for (const type of ["mousedown", "mouseup", "click"]) el.dispatchEvent(new MouseEvent(type, at));
    });
    await page.waitForTimeout(500);
  }
  await find(page, /^ManyMath$/, 30000);
  await page.waitForTimeout(3500); // engine, fonts and the first render
  return { context, page };
}

// Leaves the pointer on the app title, which has no hover state.
async function park(page) {
  const title = await find(page, /^ManyMath$/);
  await page.mouse.move(title.x + title.w / 2, title.y + title.h / 2);
  await page.waitForTimeout(900);
}

const offHost = new Set();

const SHOTS = {
  // Find and replace in the linear algebra notes: renaming a variable.
  web: async (page) => {
    await tap(page, /^Find and replace$/);
    await page.keyboard.type("\\lambda");
    await page.keyboard.press("Control+h");
    await page.waitForTimeout(400);
    await page.keyboard.type("\\mu");
    await page.waitForTimeout(800);
    await park(page);
  },
  // The typeset lecture notes on a phone.
  phone: async (page) => {
    await tap(page, /^Preview$/, true);
    await page.waitForTimeout(1500);
  },
  // The document list on a phone.
  "phone-2": async (page) => {
    await tap(page, /^Open documents$/, true);
    await find(page, /^Open Seminar abstract, updated /);
    await page.waitForTimeout(800);
  },
};

const PLAN = {
  web: [["web", "algebra", 0.5]],
  phone: [
    ["phone", "lecture"],
    ["phone-2", "problems"],
  ],
};

(async () => {
  const browser = await chromium.launch({ channel: "chrome", headless: true });
  try {
    for (const platform of PLATFORMS) {
      for (const [shot, doc, split] of PLAN[platform]) {
        for (const theme of ["light", "dark"]) {
          const { context, page } = await open(browser, platform, theme, doc, split);
          await SHOTS[shot](page);
          if (process.env.SHOWCASE_DEBUG) {
            fs.writeFileSync(path.join(OUT, `${shot}-${theme}.nodes.json`), JSON.stringify(await nodes(page), null, 1));
          }
          const file = path.join(OUT, `${shot}-${theme}.png`);
          await page.screenshot({ path: file });
          console.log(`captured ${path.relative(process.cwd(), file)}`);
          await context.close();
        }
      }
    }
  } finally {
    await browser.close();
  }
  if (offHost.size) {
    console.error(`requests to other hosts: ${[...offHost].join(", ")}`);
    process.exit(1);
  }
})().catch((error) => {
  console.error(error);
  process.exit(1);
});
