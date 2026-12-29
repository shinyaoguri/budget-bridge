import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { test } from "node:test";
import { attach, comment, sort, upload } from "../shots/publish.mjs";

function folder(t, files) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "shots-"));
  t.after(() => fs.rmSync(dir, { recursive: true }));
  for (const [name, content] of Object.entries(files)) {
    fs.mkdirSync(path.dirname(path.join(dir, name)), { recursive: true });
    fs.writeFileSync(path.join(dir, name), typeof content === "string" ? content : JSON.stringify(content));
  }
  return dir;
}

const shot = (name) => ({ file: `${name}.png`, caption: `画面 ${name}` });
const gyazo = ({ post = 200, head = 200, url = "https://i.gyazo.com/abc.png" } = {}) => {
  const calls = [];
  const fetch = async (to, { method }) => {
    calls.push(`${method} ${to}`);
    return method === "POST" ? Response.json({ url }, { status: post }) : new Response(null, { status: head });
  };
  return { calls, fetch };
};

test("変わった画面・新しい画面・変わらない画面・無くなった画面に分ける", (t) => {
  const dir = folder(t, {
    "before/manifest.json": [shot("a"), shot("b"), shot("gone")],
    "after/manifest.json": [shot("a"), shot("b"), shot("new")],
    "after/unchanged.json": ["b.png"],
  });
  const { changed, unchanged, missing } = sort(dir);
  assert.deepEqual(changed.map((s) => [s.file, s.isNew]), [["a.png", false], ["new.png", true]]);
  assert.deepEqual(unchanged.map((s) => s.file), ["b.png"]);
  assert.deepEqual(missing.map((s) => s.file), ["gone.png"]);
});

test("変更前を撮れていなければ、すべて新しい画面として扱う", (t) => {
  const { changed } = sort(folder(t, { "after/manifest.json": [shot("a")] }));
  assert.equal(changed[0].isNew, true);
});

test("変更前と変更後の画像を並べ、説明の記号で表を崩さない", () => {
  const changed = [
    { file: "a.png", caption: "a|<b>@c", before: { url: "https://i.gyazo.com/1.png" }, after: { url: "https://i.gyazo.com/2.png" } },
  ];
  const body = comment({ changed, unchanged: [shot("b")], missing: [] }, "https://example.com/run");
  const row = body.split("\n").find((line) => line.startsWith("| <img"));
  assert.equal(row.split("|").length, 4);
  assert.ok(row.indexOf("1.png") < row.indexOf("2.png"));
  assert.ok(!body.includes("<b>") && !body.includes("@c"));
  assert.match(body, /変わらない画面 \(1\)/);
});

test("上げた画像を読めることを確かめてから URL を返す", async (t) => {
  const file = path.join(folder(t, { "a.png": "x" }), "a.png");
  const { calls, fetch } = gyazo();
  assert.equal(await upload(file, { title: "a", token: "t", fetch }), "https://i.gyazo.com/abc.png");
  assert.deepEqual(calls, ["POST https://upload.gyazo.com/api/upload", "HEAD https://i.gyazo.com/abc.png"]);
});

test("上げられない・読めない・知らない場所の URL なら失敗にする", async (t) => {
  const file = path.join(folder(t, { "a.png": "x" }), "a.png");
  for (const answer of [{ post: 429 }, { head: 404 }, { url: "https://example.com/a.png" }, { url: undefined, post: 500 }]) {
    await assert.rejects(upload(file, { title: "a", token: "t", fetch: gyazo(answer).fetch, wait: 0 }));
  }
});

test("1 枚を載せられなくても、ほかの画面は載せ、失敗を返す", async (t) => {
  const dir = folder(t, {
    "before/a.png": "x",
    "after/a.png": "x",
    "before/b.png": "x",
    "after/b.png": "x".repeat(4 * 1024 * 1024 + 1),
    "after/new.png": "x",
  });
  const changed = [{ ...shot("a") }, { ...shot("b") }, { ...shot("new"), isNew: true }];
  const { shots, failures } = await attach(changed, dir, async () => "https://i.gyazo.com/1.png");
  assert.deepEqual(shots[1].after, { reason: "載せられなかった" });
  assert.deepEqual(shots[2].before, { reason: "変更前は撮れない画面" });
  assert.equal(shots[2].after.url, "https://i.gyazo.com/1.png");
  assert.equal(failures.length, 1);
});
