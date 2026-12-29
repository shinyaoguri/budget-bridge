#!/usr/bin/env node
// 撮った画面のうち変わったものを Gyazo に上げ、変更の前と後を並べて PR にコメントする (docs/decisions/0234)。
//
//   scripts/shots/publish.mjs <before と after の入ったフォルダ>
//
// 要る環境変数: GYAZO_ACCESS_TOKEN・GH_TOKEN・GITHUB_REPOSITORY・PR_NUMBER・RUN_URL
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const MARKER = "<!-- visual-evidence -->";
// GitHub は、外の画像が 5 MB を超えると表示せず、その手前でも途中で切ることがある
const MAX_BYTES = 4 * 1024 * 1024;

const escape = (text) =>
  text.replace(/[&<>"|@]/g, (character) => `&#${character.codePointAt(0)};`).replace(/\s+/g, " ");

function readJSON(file, fallback) {
  return fs.existsSync(file) ? JSON.parse(fs.readFileSync(file, "utf8")) : fallback;
}

/** 前と後の画面を、変わったもの・変わらないもの・後に無いものに分ける */
export function sort(dir) {
  const before = readJSON(path.join(dir, "before", "manifest.json"), []);
  const after = readJSON(path.join(dir, "after", "manifest.json"), []);
  const same = new Set(readJSON(path.join(dir, "after", "unchanged.json"), []));
  const has = (shots, file) => shots.some((shot) => shot.file === file);
  return {
    changed: after
      .filter((shot) => !same.has(shot.file))
      .map((shot) => ({ ...shot, isNew: !has(before, shot.file) })),
    unchanged: after.filter((shot) => same.has(shot.file)),
    missing: before.filter((shot) => !has(after, shot.file)),
  };
}

export function comment({ changed, unchanged, missing }, runURL) {
  const lines = [MARKER, "## 変更前と変更後の画面", ""];
  if (changed.length === 0) lines.push("撮った画面に、変わったものはありません。", "");
  for (const shot of changed) {
    const cell = (side, label) =>
      side.url
        ? `<img src="${side.url}" alt="${escape(shot.caption)} (${label})" width="420">`
        : `(${side.reason})`;
    lines.push(
      `### ${escape(shot.caption)}`,
      "",
      `\`${shot.file}\``,
      "",
      "| 変更前 | 変更後 |",
      "| --- | --- |",
      `| ${cell(shot.before, "変更前")} | ${cell(shot.after, "変更後")} |`,
      "",
    );
  }
  const names = (shots) => shots.map((shot) => `${escape(shot.caption)} (\`${shot.file}\`)`).join("、");
  if (missing.length > 0) lines.push(`変更後に無い画面: ${names(missing)}`, "");
  if (unchanged.length > 0) {
    lines.push("<details>", `<summary>変わらない画面 (${unchanged.length})</summary>`, "", names(unchanged), "", "</details>", "");
  }
  lines.push(`<sub>予算はすべて見本です。元の画像は[撮影の記録](${runURL})から 7 日間見られます。</sub>`);
  return lines.join("\n");
}

/** Gyazo に上げ、読めることまで確かめて URL を返す。障害のとき、上げられても読めないことがある */
export async function upload(file, { title, token, fetch = globalThis.fetch, wait = 2000 }) {
  const form = new FormData();
  form.append("access_token", token);
  form.append("imagedata", new Blob([fs.readFileSync(file)], { type: "image/png" }), path.basename(file));
  form.append("title", title);
  const response = await fetch("https://upload.gyazo.com/api/upload", { method: "POST", body: form });
  if (!response.ok) throw new Error(`Gyazo が HTTP ${response.status} を返した`);
  const { url } = await response.json();
  if (!/^https:\/\/i\.gyazo\.com\/[\w.-]+$/.test(url ?? "")) throw new Error("Gyazo が画像の URL を返さなかった");
  for (let attempt = 1; attempt <= 3; attempt++) {
    if ((await fetch(url, { method: "HEAD" })).status === 200) return url;
    await new Promise((resolve) => setTimeout(resolve, wait * attempt));
  }
  throw new Error("上げた画像を読めない");
}

/** 変わった画面の前と後に、URL か、載せられない理由を付ける。1 枚の失敗で、ほかの画面まで止めない */
export async function attach(changed, dir, send) {
  const failures = [];
  const side = async (shot, name) => {
    if (name === "before" && shot.isNew) return { reason: "変更前は撮れない画面" };
    const file = path.join(dir, name, path.basename(shot.file));
    try {
      if (fs.statSync(file).size > MAX_BYTES) throw new Error("4 MB を超える");
      return { url: await send(file, shot) };
    } catch (error) {
      failures.push(`${name}/${shot.file}: ${error.message}`);
      return { reason: "載せられなかった" };
    }
  };
  const shots = [];
  for (const shot of changed) {
    shots.push({ ...shot, before: await side(shot, "before"), after: await side(shot, "after") });
  }
  return { shots, failures };
}

async function github(method, route, body) {
  const response = await fetch(`https://api.github.com/repos/${process.env.GITHUB_REPOSITORY}/${route}`, {
    method,
    headers: { authorization: `Bearer ${process.env.GH_TOKEN}`, accept: "application/vnd.github+json" },
    body: body && JSON.stringify(body),
  });
  if (!response.ok) throw new Error(`GitHub が HTTP ${response.status} を返した: ${method} ${route}`);
  return response.json();
}

/** 前に付けたコメントを探す。push のたびに増やさず、書き換える */
async function findComment(number) {
  for (let page = 1; ; page++) {
    const comments = await github("GET", `issues/${number}/comments?per_page=100&page=${page}`);
    const found = comments.find((c) => c.user.login === "github-actions[bot]" && c.body.startsWith(MARKER));
    if (found || comments.length < 100) return found;
  }
}

async function main(dir) {
  const { GYAZO_ACCESS_TOKEN: token, PR_NUMBER: number, RUN_URL: runURL } = process.env;
  const sorted = sort(dir);
  const found = await findComment(number);
  // 画面に関わらない変更にまで、コメントを付けない
  if (sorted.changed.length === 0 && sorted.missing.length === 0 && !found) {
    console.log("::notice::撮った画面に変わったものが無いので、コメントしない");
    return;
  }
  if (sorted.changed.length > 0 && !token) {
    throw new Error("リポジトリのシークレット GYAZO_ACCESS_TOKEN が無いので、画像を上げられない");
  }
  const { shots, failures } = await attach(sorted.changed, dir, (file, shot) =>
    upload(file, { title: `BudgetBridge #${number} ${shot.caption}`, token }),
  );
  const body = comment({ ...sorted, changed: shots }, runURL);
  if (found) await github("PATCH", `issues/comments/${found.id}`, { body });
  else await github("POST", `issues/${number}/comments`, { body });
  if (failures.length > 0) throw new Error(`載せられなかった画像がある\n${failures.join("\n")}`);
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  main(process.argv[2]).catch((error) => {
    console.error(`::error::${error.message.replaceAll("\n", "%0A")}`);
    process.exit(1);
  });
}
