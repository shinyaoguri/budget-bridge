#!/usr/bin/env node
// 案内のページを、節ごとにパソコンとスマートフォンの幅で撮る (docs/decisions/0234)。
//
//   scripts/shots/site.cjs <site のフォルダ> <出力先>
//
// 節ごとに分けるので、変わった所だけが PR に並ぶ。Playwright が要る。
const fs = require("node:fs");
const path = require("node:path");
const { pathToFileURL } = require("node:url");
const { chromium } = require("playwright");

const WIDTHS = [
  { name: "wide", label: "パソコン", width: 1280, height: 800 },
  { name: "phone", label: "スマートフォン", width: 390, height: 844 },
];

async function main([site, out]) {
  fs.mkdirSync(out, { recursive: true });
  // CI では Playwright のブラウザを落とさず、入っている Chrome を使う
  // GPU で描くと、縮めた画像の縁が撮るたびに変わる
  const browser = await chromium.launch({
    channel: process.env.SHOTS_BROWSER || undefined,
    args: ["--disable-gpu", "--disable-checker-imaging"],
  });
  const manifest = [];
  for (const { name, label, width, height } of WIDTHS) {
    const page = await browser.newPage({ viewport: { width, height }, locale: "ja-JP", reducedMotion: "reduce" });
    await page.goto(pathToFileURL(path.resolve(site, "index.html")).href);
    // loading="lazy" の画像は、近くまで送らないと読み込まれない
    await page.evaluate(async () => {
      for (const image of document.images) image.loading = "eager";
      await Promise.all([...document.images].map((image) => image.decode().catch(() => {})));
      await document.fonts.ready;
    });
    const seen = new Set();
    for (const part of await page.locator("body > header, main > section, body > footer").all()) {
      // class を先に見る。id は後から付くことがあり、前後で名前が変わると並べられない
      const { key, heading } = await part.evaluate((element) => ({
        key: element.classList[0] || element.id || element.localName,
        heading: element.querySelector("h1, h2")?.textContent.trim() || element.localName,
      }));
      const file = `site-${key.replace(/[^\w-]/g, "")}-${name}.png`;
      if (seen.has(file)) throw new Error(`同じ名前の節が 2 つある: ${key}`);
      seen.add(file);
      await part.screenshot({ path: path.join(out, file) });
      manifest.push({ file, caption: `案内のページ「${heading}」(${label})` });
    }
    await page.close();
  }
  await browser.close();
  fs.writeFileSync(path.join(out, "manifest.json"), JSON.stringify(manifest));
}

main(process.argv.slice(2)).catch((error) => {
  console.error(error);
  process.exit(1);
});
