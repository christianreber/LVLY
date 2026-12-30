// Run with Playwright and either Chrome or WebKit. No server required.
const { chromium, webkit, devices } = require("playwright");
const { pathToFileURL } = require("node:url");
const { resolve } = require("node:path");
const assert = require("node:assert/strict");

(async () => {
  const web = process.argv.includes("web");
  const browser = await (web ? webkit : chromium).launch(web ? {} : { channel: "chrome", chromiumSandbox: true });
  try {
    const page = await browser.newPage();
    const errors = [];
    page.on("pageerror", error => errors.push(error.message));
    const home = pathToFileURL(resolve("website/lvly/index.html")).href;
    await page.goto(home);
    assert.equal(await page.locator("#source").getAttribute("href"), "https://github.com/christianreber/LVLY");
    const storeLive = await page.evaluate(() => appStoreLive);
    const phone = await browser.newPage({
      ...devices["iPhone 13"], viewport: { width: 844, height: 390 }, locale: "de-DE"
    });
    const images = [];
    phone.on("request", request => images.push(request.url()));
    await phone.goto(home);
    const shot = phone.locator('.display img[aria-hidden="false"]');
    assert.equal(await shot.getAttribute("src"), "images/de-phone-library.webp");
    assert.ok(await shot.getAttribute("alt"));
    assert.ok(!images.some(url => url.endsWith("/en-mac-library.webp")));
    assert.equal(await phone.locator("#download").getAttribute("href"), "https://apps.apple.com/app/id6848721925");
    assert.equal(await phone.locator("#download").isVisible(), storeLive);
    await phone.goto(home + "?device=mac");
    assert.equal(await shot.getAttribute("src"), "images/de-mac-library.webp");
    await phone.close();
    for (const [width, height] of [[320, 568], [390, 844], [760, 920], [761, 570], [1280, 720], [1440, 900]]) {
      await page.setViewportSize({ width, height });
      for (const lang of ["en", "de", "fr", "es"]) {
        await page.selectOption("select", lang);
        assert.match(await page.locator("#source").getAttribute("aria-label"), /GitHub/);
        assert.ok(await page.locator(".links").evaluate(el => el.scrollWidth <= el.clientWidth + 1));
        for (const [index, view] of ["library", "pick", "edit"].entries()) {
          await page.locator(".modes button").nth(index).click();
          let baseline;
          for (const device of ["mac", "phone", "duo"]) {
            await page.click('[data-device="' + device + '"]');
            const state = await page.evaluate(async () => {
              const image = document.querySelector('.display img[aria-hidden="false"]');
              await image.decode();
              const headings = [...document.querySelectorAll("#kicker, h1 span, h1 em")];
              return {
                path: image.dataset.path,
                links: ["support", "privacy"].map(id => document.getElementById(id).href),
                download: !!document.querySelector("#download").offsetWidth,
                url: document.querySelector("#download").href,
                direct: document.querySelector("#download").hasAttribute("download"),
                headlines: headings.map(el => {
                  const { x, y, width, height } = el.getBoundingClientRect();
                  return [x, y, width, height];
                }),
              };
            });
            assert.equal(state.path, `images/${lang}-${device}-${view}.webp`);
            for (const [i, info] of ["support", "privacy"].entries()) {
              const params = new URL(state.links[i]).searchParams;
              assert.equal(params.get("info"), info);
              assert.equal(params.get("device"), device);
              assert.equal(params.get("lang"), lang);
            }
            assert.equal(state.download, device === "mac" || storeLive);
            assert.equal(state.direct, device === "mac");
            if (device === "mac") assert.match(state.url, /\/updates\/LVLY-Mac-.*\.zip$/);
            else assert.equal(state.url, "https://apps.apple.com/app/id6848721925");
            baseline ??= state.headlines;
            assert.deepEqual(state.headlines, baseline, `${width} × ${height} / ${lang} / ${device} / ${view}`);
          }
        }
      }
    }
    for (const lang of ["en", "de", "fr", "es"]) {
      for (const info of ["support", "privacy"]) {
        await page.goto(home + `?device=phone&info=${info}&lang=${lang}`);
        assert.equal(await page.locator("html").getAttribute("lang"), lang);
        assert.ok(await page.locator("dialog").isVisible());
        const text = await page.locator("#policy").innerText();
        assert.match(text, /iPhone/);
        if (info === "support") assert.doesNotMatch(text, /Mac/);
        assert.equal(await page.locator("dialog a").getAttribute("href"), "mailto:lvly@christianreber.com");
      }
    }
    assert.deepEqual(errors, []);
    console.log("Website device switches passed");
  } finally {
    await browser.close();
  }
})();
