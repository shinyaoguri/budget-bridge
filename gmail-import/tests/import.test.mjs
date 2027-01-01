import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { World } from './fakes.mjs';

const PARENT = '💰';
const PERIOD = '💰/2026年度';
const LABEL = '💰/2026年度/科研費A';
const DONE_ROOT = '✅';
const DONE = '✅/2026年度/科研費A';
const REVIEW = '❓要確認';

function worldWithStage() {
  const world = new World();
  const stage = world.stage('2026年度/科研費A_120万円/10_検討中');
  return { world, stage };
}

const caseNames = (stage) => stage.children().map((it) => it.name);

test('添付を取引に入れ、予算のラベルだけを、その予算の済みに替える', () => {
  const { world, stage } = worldWithStage();
  const thread = world.thread([LABEL, '仕事', '予算/科研費A'], [world.message({ files: ['領収書.pdf', '明細.pdf'] })]);
  world.run('importMail');
  assert.deepEqual(caseNames(stage), ['領収書']);
  const [folder] = stage.children();
  assert.deepEqual(folder.fileNames(), ['領収書.pdf', '明細.pdf', 'メモ.txt']);
  assert.equal(
    folder.text('メモ.txt'),
    '受信日: 2026-12-23\n差出人: Acme <billing@example.com>\nメール: https://mail.google.com/mail/#all/t1\n');
  assert.deepEqual(thread.labels(), [DONE, '仕事', '予算/科研費A'].sort());
});

test('1 通ごとに取引を分け、同じ名前には番号を足す', () => {
  const { world, stage } = worldWithStage();
  world.thread([LABEL], [world.message(), world.message(), world.message({ files: [] })]);
  world.run('importMail');
  assert.deepEqual(caseNames(stage), ['領収書', '領収書 2']);
});

test('似た名前のほかのラベルには、触れない', () => {
  const { world, stage } = worldWithStage();
  const labels = ['予算/科研費A', '科研費A', '💰2/科研費A', 'BudgetBridge/科研費A', DONE_ROOT, DONE].sort();
  const thread = world.thread(labels, [world.message()]);
  world.run('importMail');
  assert.deepEqual(caseNames(stage), []);
  assert.deepEqual(thread.labels(), labels);
});

test('ラベルを付け直すと、まだ入れていないメールだけを入れる', () => {
  const { world, stage } = worldWithStage();
  const thread = world.thread([LABEL], [world.message()]);
  world.run('importMail');
  // 取り込んだ後に、人が整理した
  const [first] = stage.children();
  first.name = '2026-12-22_電球_500円';
  first.parent = world.stage('2026年度/科研費A_120万円/20_発注済');
  thread.messages.push(world.message({ subject: '追加の領収書' }));
  thread.labelNames.add(LABEL);
  world.run('importMail');
  assert.deepEqual(caseNames(stage), ['追加の領収書']);
  assert.equal(first.name, '2026-12-22_電球_500円');
  assert.deepEqual(thread.labels(), [DONE]);
});

test('途中で失敗したら対象外の名前のまま残し、次の回に続きから入れる', () => {
  const { world, stage } = worldWithStage();
  const thread = world.thread([LABEL], [world.message({ files: ['領収書.pdf', '明細.pdf'] })]);
  world.failingWrites.add(2);
  world.run('importMail');
  assert.deepEqual(caseNames(stage), ['_取込中 m1']);
  assert.deepEqual(thread.labels(), [LABEL]);
  world.run('importMail');
  assert.deepEqual(caseNames(stage), ['領収書']);
  assert.deepEqual(stage.children()[0].fileNames(), ['領収書.pdf', '明細.pdf', 'メモ.txt']);
  assert.deepEqual(thread.labels(), [DONE]);
});

test('作りかけを捨てられていたら、作り直す', () => {
  const { world, stage } = worldWithStage();
  world.thread([LABEL], [world.message()]);
  world.failingWrites.add(1);
  world.run('importMail');
  stage.children()[0].trashed = true;
  world.run('importMail');
  assert.deepEqual(stage.children().filter((it) => !it.trashed).map((it) => it.name), ['領収書']);
});

test('入れた取引がゴミ箱にあれば、付け直したときにもう一度入れる', () => {
  const { world, stage } = worldWithStage();
  const thread = world.thread([LABEL], [world.message()]);
  world.run('importMail');
  const [first] = stage.children();
  first.trashed = true;
  thread.labelNames.add(LABEL);
  world.run('importMail');
  const kept = stage.children().filter((it) => !it.trashed);
  assert.deepEqual(kept.map((it) => it.name), ['領収書']);
  assert.deepEqual(kept[0].fileNames(), ['領収書.pdf', 'メモ.txt']);
  assert.deepEqual(thread.labels(), [DONE]);
});

test('済みのラベルを、途中のものも含めて作る', () => {
  const { world } = worldWithStage();
  world.thread([LABEL], [world.message()]);
  world.run('importMail');
  for (const name of [DONE_ROOT, `${DONE_ROOT}/2026年度`, DONE]) assert.ok(world.labels.has(name), name);
});

test('入れたメールに同じ予算のラベルを付け直しても、二重に入れず済みに戻す', () => {
  const { world, stage } = worldWithStage();
  const thread = world.thread([LABEL], [world.message()]);
  world.run('importMail');
  thread.labelNames.add(LABEL);
  world.run('importMail');
  assert.deepEqual(caseNames(stage), ['領収書']);
  assert.deepEqual(thread.labels(), [DONE]);
});

test('もう別の予算に入れてあるメールは、入れていない予算の済みにしない', () => {
  const { world, stage } = worldWithStage();
  const other = world.stage('2026年度/科研費B_10万円/10_検討中');
  const thread = world.thread([LABEL], [world.message()]);
  world.run('importMail');
  thread.labelNames.add('💰/2026年度/科研費B');
  world.label('💰/2026年度/科研費B');
  world.run('importMail');
  assert.deepEqual([caseNames(stage), caseNames(other)], [['領収書'], []]);
  assert.deepEqual(thread.labels(), [DONE, '💰/2026年度/科研費B', REVIEW].sort());
});

test('同じスレッドの次のメールを別の予算に入れたら、済みを両方残す', () => {
  const { world } = worldWithStage();
  const other = world.stage('2026年度/科研費B_10万円/10_検討中');
  const thread = world.thread([LABEL], [world.message()]);
  world.run('importMail');
  thread.messages.push(world.message({ subject: '次の領収書' }));
  world.label('💰/2026年度/科研費B');
  thread.labelNames.add('💰/2026年度/科研費B');
  world.run('importMail');
  assert.deepEqual(caseNames(other), ['次の領収書']);
  assert.deepEqual(thread.labels(), [DONE, `${DONE_ROOT}/2026年度/科研費B`].sort());
});

test('続けて失敗したら要確認にし、それ以上は試さない', () => {
  const { world } = worldWithStage();
  const thread = world.thread([LABEL], [world.message()]);
  [1, 2, 3].forEach((it) => world.failingWrites.add(it));
  world.run('importMail');
  world.run('importMail');
  assert.deepEqual(thread.labels(), [LABEL]);
  world.run('importMail');
  assert.deepEqual(thread.labels(), [LABEL, REVIEW].sort());
  world.run('importMail');
  assert.equal(world.writes, 3);
  // 要確認を外すと、もう一度試す
  thread.labelNames.delete(REVIEW);
  world.run('importMail');
  assert.deepEqual(thread.labels(), [DONE]);
});

test('1 通の失敗で、ほかのメールを止めない', () => {
  const { world, stage } = worldWithStage();
  world.thread([LABEL], [world.message({ subject: '失敗' })]);
  world.thread([LABEL], [world.message({ subject: '成功' })]);
  world.failingWrites.add(1);
  world.run('importMail');
  assert.deepEqual(caseNames(stage), ['_取込中 m1', '成功']);
});

for (const [name, arrange] of Object.entries({
  'ラベルと同じ場所に予算が無い': (world) => world.thread(['💰/知らない'], [world.message()]),
  '途中のラベルだけの': (world) => world.thread([PERIOD], [world.message()]),
  '予算のラベルが 2 つある': (world) => {
    world.stage('2026年度/科研費B_10万円/10_検討中');
    return world.thread([LABEL, '💰/2026年度/科研費B'], [world.message()]);
  },
  '予算のラベルが 2 つあり、片方の予算が無い': (world) =>
    world.thread([LABEL, '💰/改名前'], [world.message()]),
  '同じ名前の予算が 2 つある': (world) => {
    world.stage('2026年度/科研費A_100万円/10_検討中');
    return world.thread([LABEL], [world.message()]);
  },
  '添付が無い': (world) => world.thread([LABEL], [world.message({ files: [] })]),
  '添付のあるものが下書きとゴミ箱だけの': (world) =>
    world.thread([LABEL], [world.message({ draft: true }), world.message({ trashed: true })]),
  '添付が電子署名だけの': (world) => world.thread(
    [LABEL], [world.message({ files: [{ name: 'smime.p7s', type: 'application/pkcs7-signature' }] })]),
})) {
  test(`${name}ときは、何も作らず要確認にする`, () => {
    const { world } = worldWithStage();
    const thread = arrange(world);
    const before = [...thread.labels()];
    const folders = world.folders.size;
    world.run('importMail');
    assert.equal(world.folders.size, folders);
    assert.deepEqual(thread.labels(), [...before, REVIEW].sort());
  });
}

const targetsFor = (...paths) => {
  const world = new World();
  paths.forEach((path) => world.stage(path));
  return [...world.load().findTargets(world.root).values()].map(
    ({ label, stages }) => [label, ...stages.map((it) => it.name)].join(' → '));
};

test('段階の名前や並べた順によらず、番号がいちばん小さい段階に入れる', () => {
  const budget = '2026年度/科研費A_120万円';
  assert.deepEqual(
    targetsFor(`${budget}/20_発注済`, `${budget}/１０＿(とりあえず)`, `${budget}/90_見送り`, `${budget}/_10_控え`, `${budget}/書類`),
    [`${LABEL} → １０＿(とりあえず)`]);
  assert.deepEqual(targetsFor(`${budget}/10b_甲`, `${budget}/10a_乙`, `${budget}/20_丙`), [`${LABEL} → 10a_乙`]);
});

test('フォルダと同じ並びのラベルにし、対象外・段階の中・深すぎる場所は探さない', () => {
  assert.deepEqual(targetsFor(
    '2026年度/科研費A_120万円/10_検討中',
    '2027年度/科研費A_120万円/10_検討中',
    '2026年度/科研費B_10万円/出張/10_申請前',
    '2026年度/科研費B_10万円/出張/20_申請済',
    '科研費C_10万円/20_発注済/旅費_5000円/10_明細',
    '_控え/科研費D_120万円/10_検討中',
    'a/b/c/深い_1万円/10_検討中',
  ), [
    `${LABEL} → 10_検討中`,
    '💰/2026年度/科研費B/出張 → 10_申請前',
    '💰/2027年度/科研費A → 10_検討中',
    '💰/科研費C → 20_発注済',
  ]);
});

test('段階が 1 つだけなら、金額の付いたフォルダだけを予算とみなす', () => {
  assert.deepEqual(targetsFor('科研費A/10_検討中'), []);
  assert.deepEqual(targetsFor('科研費A/10_検討中', '科研費A/20_発注済'), ['💰/科研費A → 10_検討中']);
  assert.deepEqual(targetsFor('10_検討中', '20_発注済'), ['💰/研究費 → 10_検討中']);
});

test('段階のフォルダを見分ける (アプリでの読まれ方は GmailImportNameTests)', () => {
  const world = new World();
  const samples = JSON.parse(readFileSync(new URL('stages.json', import.meta.url), 'utf8'));
  for (const { folder, isStage } of samples) assert.equal(world.load().isStage(folder), isStage, folder);
});

test('予算の名前の `/` で入れ子にせず、済みや要確認という名前の予算にも入れる', () => {
  const world = new World();
  world.folder('10_検討中', world.folder('A/B_1万円', world.root));
  world.stage('済み_1万円/10_検討中');
  world.stage('済み/科研費A_1万円/10_検討中');
  world.stage('要確認_1万円/10_検討中');
  assert.deepEqual(
    [...world.load().findTargets(world.root).values()].map((it) => it.label),
    ['💰/A／B', '💰/済み', '💰/済み/科研費A', '💰/要確認']);
});

test('途中のラベルが一緒に付いていても、予算に入れてどちらも外す', () => {
  const { world, stage } = worldWithStage();
  const thread = world.thread([PARENT, PERIOD, LABEL], [world.message()]);
  world.run('importMail');
  assert.deepEqual(caseNames(stage), ['領収書']);
  assert.deepEqual(thread.labels(), [DONE]);
});

test('予算の名前から金額を除く (アプリでの読まれ方は GmailImportNameTests)', () => {
  const world = new World();
  const samples = JSON.parse(readFileSync(new URL('budgets.json', import.meta.url), 'utf8'));
  for (const { folder, name, hasAmount } of samples) {
    assert.deepEqual({ ...world.load().budgetName(folder) }, { name, hasAmount }, folder);
  }
});

test('途中のものも含めて予算のラベルを作り、使わなくなったものも消さない', () => {
  const { world, stage } = worldWithStage();
  world.stage('2026年度/科研費B/検討中');
  world.run('setup');
  assert.deepEqual([...world.labels.keys()].sort(), [PARENT, PERIOD, LABEL, DONE_ROOT, REVIEW].sort());
  stage.parent.name = '科研費C_120万円';
  world.run('setup');
  assert.deepEqual([...world.labels.keys()].sort(), [PARENT, PERIOD, LABEL, '💰/2026年度/科研費C', DONE_ROOT, REVIEW].sort());
});

test('全角と半角だけが違うラベルを、2 つ作らない', () => {
  const world = new World();
  world.stage('科研費（直接）_10万円/10_検討中');
  world.label('💰/科研費(直接)');
  world.run('setup');
  assert.ok(!world.labels.has('💰/科研費（直接）'));
});

test('メールが無くても、15 分ごとに新しい予算のラベルを作る', () => {
  const { world } = worldWithStage();
  world.run('importMail');
  assert.ok(world.labels.has(LABEL));
  world.stage('2026年度/科研費B_10万円/10_検討中');
  world.run('importMail');
  assert.ok(!world.labels.has('💰/2026年度/科研費B'));
  world.properties.set('syncedAt', String(Date.now() - 15 * 60 * 1000));
  world.run('importMail');
  assert.ok(world.labels.has('💰/2026年度/科研費B'));
});

test('メールを処理するときは、間隔を待たずにラベルを作る', () => {
  const { world } = worldWithStage();
  world.run('setup');
  world.stage('2026年度/科研費B_10万円/10_検討中');
  world.thread([PARENT], [world.message()]);
  world.run('importMail');
  assert.ok(world.labels.has('💰/2026年度/科研費B'));
});

for (const name of ['preview', 'setup']) {
  test(`${name} は、調べたフォルダと対応を出す`, () => {
    const { world } = worldWithStage();
    world.run(name);
    assert.ok(world.logs.includes('調べたフォルダ: 研究費'));
    assert.ok(world.logs.some((it) => it.startsWith(`対応: ${LABEL} → 科研費A_120万円/10_検討中`)));
  });

  test(`${name} は、段階の並ぶ予算が無ければ知らせる`, () => {
    const world = new World();
    world.stage('2026年度/科研費A_120万円/検討中');
    world.run(name);
    assert.ok(world.logs.includes('調べたフォルダ: 研究費'));
    assert.ok(world.logs.some((it) => it.startsWith('段階の並ぶ予算がありません')));
  });
}

test('添付の名前を重ねず、メモとも取り違えない', () => {
  const world = new World();
  const message = world.message({ files: ['請求書.pdf', '請求書.PDF', 'メモ.txt', 'a/b:c.pdf', '.隠し', ''] });
  assert.deepEqual([...world.load().documentNames(message.getAttachments({ includeInlineImages: false }))], [
    '請求書.pdf', '請求書 2.PDF', 'メモ 2.txt', 'a／b：c.pdf', '隠し', '添付']);
});

test('長い件名を、文字の途中で切らない', () => {
  const world = new World();
  assert.equal(world.load().caseTitle('😀'.repeat(80)), '😀'.repeat(60));
});

test('件名を取引の名前にする (アプリでの読まれ方は GmailImportNameTests)', () => {
  const world = new World();
  const samples = JSON.parse(readFileSync(new URL('titles.json', import.meta.url), 'utf8'));
  for (const { subject, title } of samples) assert.equal(world.load().caseTitle(subject), title);
});

test('確かめるだけのときは、何も変えない', () => {
  const { world } = worldWithStage();
  const thread = world.thread([LABEL], [world.message()]);
  world.thread(['💰/知らない'], [world.message({ subject: '不明' })]);
  const folders = world.folders.size;
  const properties = new Map(world.properties);
  world.run('preview');
  assert.equal(world.folders.size, folders);
  assert.equal(world.writes, 0);
  assert.deepEqual(world.properties, properties);
  assert.deepEqual(thread.labels(), [LABEL]);
  assert.ok(world.logs.includes('入れる: 領収書 → 科研費A_120万円/10_検討中 (領収書.pdf)'));
  assert.ok(world.logs.some((it) => it.startsWith('要確認: 不明')));
});

test('メールが無いか、前の回が動いていれば、フォルダを探さない', () => {
  const { world } = worldWithStage();
  world.run('setup');
  const { walks } = world;
  world.run('importMail');
  assert.equal(world.walks, walks);
  world.thread([LABEL], [world.message()]);
  world.isLocked = true;
  world.run('importMail');
  assert.equal(world.walks, walks);
});

test('予算が増えても、ラベルの一覧を取るのは 1 回の実行で 1 度だけ', () => {
  const { world } = worldWithStage();
  for (let number = 1; number <= 20; number += 1) world.stage(`2026年度/予算${number}_10万円/10_検討中`);
  // 半分は、全角と半角だけが違うラベルがすでにある
  for (let number = 1; number <= 10; number += 1) world.label(`💰/２０２６年度/予算${number}`);
  const thread = world.thread([LABEL], [world.message()]);
  world.run('importMail');
  assert.equal(world.labelReads, 1);
  assert.deepEqual(thread.labels(), [DONE]);
  // 💰、💰/2026年度、残り 10 の予算、✅、✅/2026年度、✅/2026年度/科研費A、❓要確認
  assert.equal(world.createdLabels.length, 16);
  assert.equal(new Set(world.createdLabels).size, 16);
  for (const name of ['setup', 'preview']) {
    world.labelReads = 0;
    world.run(name);
    assert.equal(world.labelReads, 1, name);
  }
});

test('準備を 2 回しても、定期実行は 1 つ', () => {
  const { world } = worldWithStage();
  world.run('setup');
  world.run('setup');
  assert.deepEqual(world.triggers, ['importMail']);
});

test('ルートを指定していなければ、理由を示して止まる', () => {
  const world = new World();
  world.properties.delete('ROOT_FOLDER');
  assert.throws(() => world.run('setup'), /ROOT_FOLDER/);
  assert.deepEqual(world.triggers, []);
});

test('ルートがゴミ箱にあれば、理由を示して止まる', () => {
  const { world } = worldWithStage();
  world.root.trashed = true;
  for (const name of ['preview', 'setup', 'importMail']) assert.throws(() => world.run(name), /ゴミ箱/, name);
  assert.deepEqual(world.triggers, []);
});
