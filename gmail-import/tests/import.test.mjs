import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { World } from './fakes.mjs';

const LABEL = '予算/科研費A';
const QUEUE = '取り込み';
const DONE = '取り込み/済み';
const REVIEW = '取り込み/要確認';
const MEMO = `Gmailラベル: ${LABEL}\n`;

function worldWithStage() {
  const world = new World();
  const stage = world.stage('2026年度/科研費A_120万円/10_(受信)', MEMO);
  return { world, stage };
}

const caseNames = (stage) => stage.children().map((it) => it.name);

test('添付を案件に入れ、合図だけを済みに替える', () => {
  const { world, stage } = worldWithStage();
  const thread = world.thread([QUEUE, LABEL, '仕事'], [world.message({ files: ['領収書.pdf', '明細.pdf'] })]);
  world.run('importMail');
  assert.deepEqual(caseNames(stage), ['領収書']);
  const [folder] = stage.children();
  assert.deepEqual(folder.fileNames(), ['領収書.pdf', '明細.pdf', 'メモ.txt']);
  assert.equal(
    folder.text('メモ.txt'),
    '受信日: 2026-12-23\n差出人: Acme <billing@example.com>\nメール: https://mail.google.com/mail/#all/t1\n');
  assert.deepEqual(thread.labels(), [LABEL, DONE, '仕事'].sort());
});

test('1 通ごとに案件を分け、同じ名前には番号を足す', () => {
  const { world, stage } = worldWithStage();
  world.thread([QUEUE, LABEL], [world.message(), world.message(), world.message({ files: [] })]);
  world.run('importMail');
  assert.deepEqual(caseNames(stage), ['領収書', '領収書 2']);
});

test('合図の無いメールには、予算のラベルがあっても触れない', () => {
  const { world, stage } = worldWithStage();
  const thread = world.thread([LABEL], [world.message()]);
  world.run('importMail');
  assert.deepEqual(caseNames(stage), []);
  assert.deepEqual(thread.labels(), [LABEL]);
});

test('合図を付け直すと、まだ入れていないメールだけを入れる', () => {
  const { world, stage } = worldWithStage();
  const thread = world.thread([QUEUE, LABEL], [world.message()]);
  world.run('importMail');
  // 取り込んだ後に、人が整理した
  const [first] = stage.children();
  first.name = '2026-12-22_電球_500円';
  first.parent = world.stage('2026年度/科研費A_120万円/20_発注済');
  thread.messages.push(world.message({ subject: '追加の領収書' }));
  thread.labelNames.add(QUEUE);
  world.run('importMail');
  assert.deepEqual(caseNames(stage), ['追加の領収書']);
  assert.equal(first.name, '2026-12-22_電球_500円');
  assert.deepEqual(thread.labels(), [DONE, LABEL].sort());
});

test('途中で失敗したら対象外の名前のまま残し、次の回に続きから入れる', () => {
  const { world, stage } = worldWithStage();
  const thread = world.thread([QUEUE, LABEL], [world.message({ files: ['領収書.pdf', '明細.pdf'] })]);
  world.failingWrites.add(2);
  world.run('importMail');
  assert.deepEqual(caseNames(stage), ['_取込中 m1']);
  assert.deepEqual(thread.labels(), [QUEUE, LABEL].sort());
  world.run('importMail');
  assert.deepEqual(caseNames(stage), ['領収書']);
  assert.deepEqual(stage.children()[0].fileNames(), ['領収書.pdf', '明細.pdf', 'メモ.txt']);
  assert.deepEqual(thread.labels(), [DONE, LABEL].sort());
});

test('作りかけを捨てられていたら、作り直す', () => {
  const { world, stage } = worldWithStage();
  world.thread([QUEUE, LABEL], [world.message()]);
  world.failingWrites.add(1);
  world.run('importMail');
  stage.children()[0].trashed = true;
  world.run('importMail');
  assert.deepEqual(stage.children().filter((it) => !it.trashed).map((it) => it.name), ['領収書']);
});

test('続けて失敗したら要確認にし、それ以上は試さない', () => {
  const { world } = worldWithStage();
  const thread = world.thread([QUEUE, LABEL], [world.message()]);
  [1, 2, 3].forEach((it) => world.failingWrites.add(it));
  world.run('importMail');
  world.run('importMail');
  assert.deepEqual(thread.labels(), [QUEUE, LABEL].sort());
  world.run('importMail');
  assert.deepEqual(thread.labels(), [QUEUE, LABEL, REVIEW].sort());
  world.run('importMail');
  assert.equal(world.writes, 3);
  // 要確認を外すと、もう一度試す
  thread.labelNames.delete(REVIEW);
  world.run('importMail');
  assert.deepEqual(thread.labels(), [DONE, LABEL].sort());
});

test('1 通の失敗で、ほかのメールを止めない', () => {
  const { world, stage } = worldWithStage();
  world.thread([QUEUE, LABEL], [world.message({ subject: '失敗' })]);
  world.thread([QUEUE, LABEL], [world.message({ subject: '成功' })]);
  world.failingWrites.add(1);
  world.run('importMail');
  assert.deepEqual(caseNames(stage), ['_取込中 m1', '成功']);
});

for (const [name, arrange] of Object.entries({
  '対応する段階が無い': (world) => world.thread([QUEUE, '予算/知らない'], [world.message()]),
  '予算のラベルが無い': (world) => world.thread([QUEUE], [world.message()]),
  '対応する段階が 2 つある': (world) => {
    world.stage('2026年度/科研費B_10万円/10_(受信)', 'Gmailラベル: 予算/科研費B');
    return world.thread([QUEUE, LABEL, '予算/科研費B'], [world.message()]);
  },
  '添付が無い': (world) => world.thread([QUEUE, LABEL], [world.message({ files: [] })]),
  '添付のあるものが下書きとゴミ箱だけの': (world) =>
    world.thread([QUEUE, LABEL], [world.message({ draft: true }), world.message({ trashed: true })]),
  '添付が電子署名だけの': (world) => world.thread(
    [QUEUE, LABEL], [world.message({ files: [{ name: 'smime.p7s', type: 'application/pkcs7-signature' }] })]),
  '同じラベルの段階が 2 つある': (world) => {
    world.stage('2027年度/科研費A_100万円/10_(受信)', MEMO);
    return world.thread([QUEUE, LABEL], [world.message()]);
  },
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

test('メモの項目を、アプリと同じ規則で読む', () => {
  const read = (memo) => {
    const world = new World();
    world.stage('科研費A_120万円/10_(受信)', memo);
    return [...world.context.findStages(world.root).keys()];
  };
  assert.deepEqual(read('\uFEFF担当: 事務\r\nＧｍａｉｌラベル： 予算/A \r\nGmailラベル:予算/B'), ['予算/A', '予算/B']);
  assert.deepEqual(read('担当: 事務\n\nGmailラベル: 予算/A'), []);
  assert.deepEqual(read('Gmailラベル:'), []);
  assert.deepEqual(read(undefined), []);
});

test('流れの中の段階まで探し、対象外と案件の中は探さない', () => {
  const world = new World();
  world.stage('2026年度/科研費A_120万円/出張/10_(受信)', 'Gmailラベル: 予算/出張');
  world.stage('_控え/科研費A_120万円/10_(受信)', 'Gmailラベル: 予算/控え');
  world.stage('科研費B_10万円/20_発注済/10_案件', 'Gmailラベル: 予算/案件');
  world.stage('科研費B_10万円', 'Gmailラベル: 予算/B');
  assert.deepEqual([...world.context.findStages(world.root).keys()], ['予算/出張']);
});

test('添付の名前を重ねず、メモとも取り違えない', () => {
  const world = new World();
  const message = world.message({ files: ['請求書.pdf', '請求書.PDF', 'メモ.txt', 'a/b:c.pdf', '.隠し', ''] });
  assert.deepEqual([...world.context.documentNames(message.getAttachments({ includeInlineImages: false }))], [
    '請求書.pdf', '請求書 2.PDF', 'メモ 2.txt', 'a／b：c.pdf', '隠し', '添付']);
});

test('長い件名を、文字の途中で切らない', () => {
  const world = new World();
  assert.equal(world.context.caseTitle('😀'.repeat(80)), '😀'.repeat(60));
});

test('件名を案件の名前にする (アプリでの読まれ方は GmailImportTitleTests)', () => {
  const world = new World();
  const samples = JSON.parse(readFileSync(new URL('titles.json', import.meta.url), 'utf8'));
  for (const { subject, title } of samples) assert.equal(world.context.caseTitle(subject), title);
});

test('確かめるだけのときは、何も変えない', () => {
  const { world } = worldWithStage();
  const thread = world.thread([QUEUE, LABEL], [world.message()]);
  world.thread([QUEUE, '予算/知らない'], [world.message({ subject: '不明' })]);
  const folders = world.folders.size;
  const properties = new Map(world.properties);
  world.run('preview');
  assert.equal(world.folders.size, folders);
  assert.equal(world.writes, 0);
  assert.deepEqual(world.properties, properties);
  assert.deepEqual(thread.labels(), [QUEUE, LABEL].sort());
  assert.ok(world.logs.includes('取り込む: 領収書 → 科研費A_120万円/10_(受信) (領収書.pdf)'));
  assert.ok(world.logs.some((it) => it.startsWith('要確認: 不明')));
});

test('メールが無いか、前の回が動いていれば、フォルダを探さない', () => {
  const { world } = worldWithStage();
  world.run('importMail');
  world.thread([QUEUE, LABEL], [world.message()]);
  world.isLocked = true;
  world.run('importMail');
  assert.equal(world.walks, 0);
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
