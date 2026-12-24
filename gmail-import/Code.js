/**
 * Gmail で「取り込み」のラベルを付けたメールの添付を、Google Drive の予算のフォルダに案件として入れる。
 * どの予算かは、一緒に付いているラベルで決める。そのラベルは分類に使われているものなので、付け外ししない。
 * 入れ方と使い方は docs/gmail-import.md、決めたことは docs/decisions/0146-import-from-gmail.md。
 *
 * 人が実行するのは `preview` (何も変えずに確かめる) と `setup` (5 分ごとの実行を始める) だけ。
 */

/** 取り込みの合図。取り込むと外れる */
const QUEUE_LABEL = '取り込み';
const DONE_LABEL = QUEUE_LABEL + '/済み';
const REVIEW_LABEL = QUEUE_LABEL + '/要確認';

const MEMO_NAME = 'メモ.txt';
/** 段階の `メモ.txt` で、入れるメールに付いているラベルを書く項目 */
const MEMO_ITEM = 'Gmailラベル';
/** `_` で始まるフォルダはアプリの対象外なので、作りかけがカンバンに出ない */
const UNFINISHED_PREFIX = '_取込中 ';

/** まとまり・予算・流れ。これより深くは段階を探さない (Ledger.maxDepth と同じ) */
const MAX_DEPTH = 3;
const MAX_TITLE_LENGTH = 60;
const MAX_TRIES = 3;
/** 1 回の実行は 6 分で打ち切られるので、その前に次の回へ回す */
const TIME_LIMIT_MS = 4 * 60 * 1000;

/** 何も変えずに、次の実行で行うことをログに出す */
function preview() {
  const queue = queuedThreads();
  if (queue.length === 0) console.log(`「${QUEUE_LABEL}」のラベルが付いたメールはありません`);
  const stages = findStages(rootFolder());
  if (stages.size === 0) console.log(`「${MEMO_ITEM}」を書いた段階がありません`);
  for (const [label, folders] of stages) {
    for (const folder of folders) console.log(`対応: ${label} → ${pathOf(folder)}`);
  }
  for (const thread of queue) {
    const plan = planFor(thread, stages);
    const subject = thread.getFirstMessageSubject();
    if (plan.problem) {
      console.log(`要確認: ${subject} (${plan.problem})`);
      continue;
    }
    for (const message of plan.messages) {
      const names = documentNames(attachmentsOf(message)).join('、');
      console.log(`取り込む: ${caseTitle(message.getSubject())} → ${pathOf(plan.stage)} (${names})`);
    }
  }
}

/** 5 分ごとの実行を始める。何度実行しても増えない */
function setup() {
  rootFolder();
  [QUEUE_LABEL, DONE_LABEL, REVIEW_LABEL].forEach(labelNamed);
  const isRunning = ScriptApp.getProjectTriggers().some((it) => it.getHandlerFunction() === 'importMail');
  if (!isRunning) ScriptApp.newTrigger('importMail').timeBased().everyMinutes(5).create();
  console.log('5 分ごとに取り込みます');
}

/** 定期的に実行される本体 */
function importMail() {
  const lock = LockService.getScriptLock();
  // 前の回がまだ動いていれば、同じメールを 2 回入れないように譲る
  if (!lock.tryLock(0)) return;
  try {
    const startedAt = Date.now();
    const queue = queuedThreads();
    // フォルダを探すのは時間がかかるので、メールが無ければ探さない
    if (queue.length === 0) return;
    const stages = findStages(rootFolder());
    for (const thread of queue) {
      if (Date.now() - startedAt > TIME_LIMIT_MS) return;
      importThread(thread, stages);
    }
  } finally {
    lock.releaseLock();
  }
}

function importThread(thread, stages) {
  const properties = PropertiesService.getScriptProperties();
  const triesKey = 'tries:' + thread.getId();
  try {
    const plan = planFor(thread, stages);
    if (plan.problem) {
      sendToReview(thread, plan.problem);
      return;
    }
    for (const message of plan.messages) importMessage(message, thread, plan.stage);
    // 先に済みを付ける。逆だと、間で止まったときにどちらのラベルも残らない
    thread.addLabel(labelNamed(DONE_LABEL));
    thread.removeLabel(labelNamed(QUEUE_LABEL));
    properties.deleteProperty(triesKey);
  } catch (error) {
    // Drive の一時的な失敗は、次の回にやり直す
    const tries = Number(properties.getProperty(triesKey) || 0) + 1;
    console.error(`${tries} 回目の失敗: ${thread.getPermalink()} ${error}`);
    if (tries < MAX_TRIES) {
      properties.setProperty(triesKey, String(tries));
    } else {
      properties.deleteProperty(triesKey);
      sendToReview(thread, '続けて失敗しました');
    }
  }
}

function sendToReview(thread, problem) {
  console.warn(`要確認: ${problem} ${thread.getPermalink()}`);
  thread.addLabel(labelNamed(REVIEW_LABEL));
}

/** 合図が付いていて、要確認ではないスレッド */
function queuedThreads() {
  const label = GmailApp.getUserLabelByName(QUEUE_LABEL);
  if (!label) return [];
  return label.getThreads(0, 100).filter((thread) => !labelNamesOf(thread).includes(REVIEW_LABEL));
}

function labelNamesOf(thread) {
  return thread.getLabels().map((label) => label.getName());
}

/** どの段階に、どのメールを入れるか。決めきれなければ、推測せずに `problem` を返す */
function planFor(thread, stages) {
  const folders = new Map();
  for (const name of labelNamesOf(thread)) {
    for (const folder of stages.get(normalized(name)) || []) folders.set(folder.getId(), folder);
  }
  if (folders.size === 0) return { problem: 'ラベルに対応する段階がありません' };
  if (folders.size > 1) return { problem: 'ラベルに対応する段階が 2 つ以上あります' };
  const messages = thread.getMessages().filter(
    (message) => !message.isDraft() && !message.isInTrash() && attachmentsOf(message).length > 0);
  if (messages.length === 0) return { problem: '添付がありません' };
  return { stage: [...folders.values()][0], messages };
}

/** 1 通を 1 つの案件にする。途中で止まっていれば続きから行い、済んでいれば何もしない */
function importMessage(message, thread, stage) {
  const properties = PropertiesService.getScriptProperties();
  const key = 'message:' + message.getId();
  const unfinishedName = UNFINISHED_PREFIX + message.getId();

  let folder = null;
  const knownId = properties.getProperty(key);
  if (knownId) {
    folder = DriveApp.getFolderById(knownId);
    if (!folder.getName().startsWith(UNFINISHED_PREFIX)) return;
  }
  // ID を覚える前に止まったものと、作りかけのまま捨てられたものがありうる
  if (!folder || folder.isTrashed()) {
    folder = firstKept(stage.getFoldersByName(unfinishedName)) || stage.createFolder(unfinishedName);
    properties.setProperty(key, folder.getId());
  }

  const attachments = attachmentsOf(message);
  documentNames(attachments).forEach((name, index) => {
    if (firstKept(folder.getFilesByName(name))) return;
    folder.createFile(attachments[index].copyBlob().setName(name));
  });
  if (!firstKept(folder.getFilesByName(MEMO_NAME))) {
    folder.createFile(MEMO_NAME, memoText(message, thread), 'text/plain');
  }
  folder.setName(unusedName(caseTitle(message.getSubject())));
}

function memoText(message, thread) {
  const date = Utilities.formatDate(message.getDate(), Session.getScriptTimeZone(), 'yyyy-MM-dd');
  return [
    `受信日: ${date}`,
    `差出人: ${oneLine(message.getFrom())}`,
    `メール: ${thread.getPermalink()}`,
    '',
  ].join('\n');
}

/** 本文に埋め込まれた画像と、電子署名を除いた添付 */
function attachmentsOf(message) {
  return message.getAttachments({ includeInlineImages: false }).filter(
    (it) => !/^application\/(x-)?(pkcs7|pgp)-signature$/i.test(it.getContentType() || ''));
}

/**
 * 案件の名前にする件名。
 *
 * 金額・日付・ラベルと読まれうる件名は「」で囲み、件名として読ませる。確かめていない金額を残額に入れないため。
 * 読まれ方は tests/titles.json を通して、アプリの CaseName で確かめている。
 */
function caseTitle(subject) {
  let title = oneLine(subject || '');
  const reply = /^(re|fwd?|返信|転送)\s*[:：]\s*/i;
  while (reply.test(title)) title = title.replace(reply, '');
  title = title
    .replace(/[_＿]/g, ' ')
    // 囲んでも、空白の後の `#` はラベルと読まれる
    .replace(/(^|\s)[#＃]+/g, '$1No.');
  title = [...withUsableCharacters(title)].slice(0, MAX_TITLE_LENGTH).join('');
  title = oneLine(title);
  if (!title) return '件名なし';
  return mayBeMisread(title) ? `「${title}」` : title;
}

function mayBeMisread(title) {
  const text = title.normalize('NFKC');
  const lastWord = text.split(/\s/).pop();
  return /^[0-9@!=%&+~.]/.test(text) || text.includes('¥') || /[0-9]/.test(lastWord)
    || /(copy|コピー|\))$/.test(text);
}

/** Drive に同じ名前のフォルダがあれば、番号を足す。同じ名前の案件が並ぶと「確認が必要」に出る */
function unusedName(title) {
  let name = title;
  for (let number = 2; firstKept(DriveApp.getFoldersByName(name)); number += 1) name = `${title} ${number}`;
  return name;
}

/** 案件の中で重ならない、添付の名前。`メモ.txt` は案件のメモと読まれるので使わない */
function documentNames(attachments) {
  const used = new Set([normalized(MEMO_NAME).toLowerCase()]);
  return attachments.map((attachment) => {
    const original = withUsableCharacters(oneLine(attachment.getName() || '')).replace(/^\.+/, '') || '添付';
    const dot = original.lastIndexOf('.');
    const [stem, suffix] = dot > 0 ? [original.slice(0, dot), original.slice(dot)] : [original, ''];
    let name = original;
    for (let number = 2; used.has(normalized(name).toLowerCase()); number += 1) {
      name = `${stem} ${number}${suffix}`;
    }
    used.add(normalized(name).toLowerCase());
    return name;
  });
}

/** `メモ.txt` に書いてあるラベルから、段階のフォルダを引く表 */
function findStages(root) {
  const stages = new Map();
  const visit = (folder, depth) => {
    for (const child of all(folder.getFolders())) {
      const name = child.getName().normalize('NFKC').trim();
      if (name.startsWith('_')) continue;
      if (/^[1-9][0-9](?![0-9])/.test(name)) {
        for (const label of labelsIn(child)) stages.set(label, [...(stages.get(label) || []), child]);
      } else if (depth < MAX_DEPTH) {
        visit(child, depth + 1);
      }
    }
  };
  visit(root, 0);
  return stages;
}

function labelsIn(stage) {
  const memo = firstKept(stage.getFilesByName(MEMO_NAME));
  if (!memo) return [];
  const labels = [];
  for (const line of memo.getBlob().getDataAsString('UTF-8').replace(/^\uFEFF/, '').split(/\r\n|\r|\n/)) {
    // 項目は最初の空行まで (docs/folder-format.md の「メモ」)
    if (!line.trim()) break;
    const match = line.match(/^([^:：]+)[:：](.*)$/);
    if (match && match[1].normalize('NFKC').trim() === MEMO_ITEM && match[2].trim()) {
      labels.push(normalized(match[2]));
    }
  }
  return [...new Set(labels)];
}

function rootFolder() {
  const value = PropertiesService.getScriptProperties().getProperty('ROOT_FOLDER') || '';
  // フォルダを開いたときの URL を貼っても、ID だけを書いてもよい
  const id = (value.match(/\/folders\/([\w-]+)/) || [])[1] || value.trim();
  if (!id) throw new Error('スクリプト プロパティ ROOT_FOLDER に、ルートのフォルダの URL を入れてください');
  return DriveApp.getFolderById(id);
}

function labelNamed(name) {
  return GmailApp.getUserLabelByName(name) || GmailApp.createLabel(name);
}

function pathOf(folder) {
  const parents = folder.getParents();
  return (parents.hasNext() ? parents.next().getName() + '/' : '') + folder.getName();
}

function all(iterator) {
  const items = [];
  while (iterator.hasNext()) items.push(iterator.next());
  return items;
}

/** 名前で探すと、ゴミ箱の中のものも見つかる */
function firstKept(iterator) {
  return all(iterator).find((item) => !item.isTrashed()) || null;
}

function normalized(text) {
  return text.normalize('NFC').trim();
}

function oneLine(text) {
  return text.replace(/[\s\p{Cc}]+/gu, ' ').trim();
}

/** Mac のフォルダ名に使えないか、Finder で違って見える文字を、似た文字に替える */
function withUsableCharacters(text) {
  return text.replace(/[/:\\]/g, (it) => ({ '/': '／', ':': '：', '\\': '＼' })[it]);
}
