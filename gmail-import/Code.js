/**
 * Gmail で `BudgetBridge/2026年度/科研費A` のようなラベルを付けたメールの添付を、Google Drive のその予算の、先頭の段階に案件として入れる。
 * ラベルは、段階の並ぶフォルダごとに、フォルダの場所と同じ並びで作る。ほかのラベルには触れない。
 * 入れ方と使い方は docs/gmail-import.md、決めたことは docs/decisions/0158-import-into-first-stage.md。
 *
 * 人が実行するのは `preview` (何も変えずに確かめる) と `setup` (ラベルを作り、5 分ごとの実行を始める) だけ。
 */

/** この下に、予算のラベルを作る */
const PARENT_LABEL = 'BudgetBridge';
/** 入れ終えたら、この下の、予算と同じ並びのラベルに替える */
const DONE_LABEL = PARENT_LABEL + '/済み';
const REVIEW_LABEL = PARENT_LABEL + '/要確認';

const MEMO_NAME = 'メモ.txt';
/** `_` で始まるフォルダはアプリの対象外なので、作りかけがカンバンに出ない */
const UNFINISHED_PREFIX = '_取込中 ';

/** まとまり・予算・流れ。これより深くは段階を探さない (Ledger.maxDepth と同じ) */
const MAX_DEPTH = 3;
const MAX_TITLE_LENGTH = 60;
const MAX_TRIES = 3;
/** 1 回の実行は 6 分で打ち切られるので、その前に次の回へ回す */
const TIME_LIMIT_MS = 4 * 60 * 1000;
/** メールが無いときに、予算が増えていないかを見る間隔 */
const SYNC_INTERVAL_MS = 15 * 60 * 1000;

/** 何も変えずに、次の実行で行うことをログに出す */
function preview() {
  const targets = findTargetsWithLog();
  const queue = queuedThreads();
  if (queue.length === 0) console.log('ラベルの付いたメールはありません');
  for (const thread of queue) {
    const plan = planFor(thread, targets);
    if (plan.problem) {
      console.log(`要確認: ${thread.getFirstMessageSubject()} (${plan.problem})`);
      continue;
    }
    for (const message of plan.messages) {
      const names = documentNames(attachmentsOf(message)).join('、');
      console.log(`入れる: ${caseTitle(message.getSubject())} → ${pathOf(plan.stage)} (${names})`);
    }
  }
}

/** ラベルを作り、5 分ごとの実行を始める。何度実行しても増えない */
function setup() {
  syncLabels(findTargetsWithLog());
  const isRunning = ScriptApp.getProjectTriggers().some((it) => it.getHandlerFunction() === 'importMail');
  if (!isRunning) ScriptApp.newTrigger('importMail').timeBased().everyMinutes(5).create();
  console.log('準備ができました。5 分ごとにメールを確かめます');
}

/** どこを調べて何が見つかったかをログに出す。`ROOT_FOLDER` の指し違いに気づけるように、フォルダの名前も出す */
function findTargetsWithLog() {
  const root = rootFolder();
  console.log(`調べたフォルダ: ${root.getName()}`);
  const targets = findTargets(root);
  if (targets.size === 0) console.warn('段階の並ぶ予算がありません。フォルダが違うなら、ROOT_FOLDER を直してください');
  for (const { label, stages } of targets.values()) {
    const state = existingLabel(label) ? '' : ' (ラベルを作ります)';
    for (const stage of stages) console.log(`対応: ${label} → ${pathOf(stage)}${state}`);
    if (stages.length > 1) console.warn(`要確認: 「${label}」に当たる予算が 2 つ以上あるので、どれにも入れません`);
  }
  return targets;
}

/** 定期的に実行される本体 */
function importMail() {
  const lock = LockService.getScriptLock();
  // 前の回がまだ動いていれば、同じメールを 2 回入れないように譲る
  if (!lock.tryLock(0)) return;
  try {
    const startedAt = Date.now();
    const queue = queuedThreads();
    // フォルダを探すのは時間がかかるので、要るときだけにする
    const syncedAt = Number(PropertiesService.getScriptProperties().getProperty('syncedAt') || 0);
    const needsSync = startedAt - syncedAt >= SYNC_INTERVAL_MS;
    if (queue.length === 0 && !needsSync) return;
    const targets = findTargets(rootFolder());
    syncLabels(targets);
    for (const thread of queue) {
      if (Date.now() - startedAt > TIME_LIMIT_MS) return;
      importThread(thread, targets);
    }
  } finally {
    lock.releaseLock();
  }
}

/** 予算ごとのラベルを作る。予算の改名か別の予算かを見分けられないので、使わなくなったラベルは消さない */
function syncLabels(targets) {
  [DONE_LABEL, REVIEW_LABEL, ...[...targets.values()].map((target) => target.label)].forEach(labelNamed);
  PropertiesService.getScriptProperties().setProperty('syncedAt', String(Date.now()));
}

function importThread(thread, targets) {
  const properties = PropertiesService.getScriptProperties();
  const triesKey = 'tries:' + thread.getId();
  try {
    const plan = planFor(thread, targets);
    if (plan.problem) {
      sendToReview(thread, plan.problem);
      return;
    }
    const imported = plan.messages.filter((message) => importMessage(message, thread, plan.stage));
    const doneName = DONE_LABEL + plan.label.slice(PARENT_LABEL.length);
    const isDoneElsewhere = thread.getLabels().map((label) => label.getName())
      .some((name) => name.startsWith(DONE_LABEL + '/') && labelKey(name) !== labelKey(doneName));
    if (imported.length === 0 && isDoneElsewhere) {
      // 入れていない予算の名前で、済みにしない
      sendToReview(thread, 'もう別の予算に入れてあります');
      return;
    }
    // 先に済みを付ける。逆だと、間で止まったときにどちらのラベルも残らない
    thread.addLabel(labelNamed(doneName));
    thread.getLabels().filter(isBudgetLabel).forEach((label) => thread.removeLabel(label));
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

/** 予算のラベルが付いていて、要確認ではないスレッド */
function queuedThreads() {
  const threads = new Map();
  for (const label of GmailApp.getUserLabels().filter(isBudgetLabel)) {
    for (const thread of label.getThreads(0, 100)) threads.set(thread.getId(), thread);
  }
  return [...threads.values()].filter(
    (thread) => !thread.getLabels().some((label) => labelKey(label.getName()) === labelKey(REVIEW_LABEL)));
}

/** 途中のラベルだけを付けたメールも、黙って放っておかずに要確認にするため、ここに含める */
function isBudgetLabel(label) {
  const name = label.getName();
  return (name === PARENT_LABEL || name.startsWith(PARENT_LABEL + '/')) && !isStatusLabel(name);
}

function isStatusLabel(name) {
  const key = labelKey(name);
  return key === labelKey(REVIEW_LABEL) || (key + '/').startsWith(labelKey(DONE_LABEL) + '/');
}

/** どの段階に、どのメールを入れるか。決めきれなければ、推測せずに `problem` を返す */
function planFor(thread, targets) {
  const names = thread.getLabels().filter(isBudgetLabel).map((label) => label.getName());
  // 上のラベルも一緒に付いていれば、いちばん下のものだけを見る
  const lowest = names.filter((name) => !names.some((it) => it.startsWith(name + '/')));
  if (lowest.length > 1) return { problem: '予算のラベルが 2 つ以上あります' };
  const target = targets.get(labelKey(lowest[0]));
  if (!target) return { problem: 'ラベルと同じ場所に、段階の並ぶ予算がありません' };
  if (target.stages.length > 1) return { problem: 'ラベルに当たる予算が 2 つ以上あります' };
  const messages = thread.getMessages().filter(
    (message) => !message.isDraft() && !message.isInTrash() && attachmentsOf(message).length > 0);
  if (messages.length === 0) return { problem: '添付がありません' };
  return { label: target.label, stage: target.stages[0], messages };
}

/** 1 通を 1 つの案件にする。途中で止まっていれば続きから行い、済んでいれば何もせず `false` を返す。ゴミ箱へ移されていれば作り直す */
function importMessage(message, thread, stage) {
  const properties = PropertiesService.getScriptProperties();
  const key = 'message:' + message.getId();
  const unfinishedName = UNFINISHED_PREFIX + message.getId();

  let folder = null;
  const knownId = properties.getProperty(key);
  if (knownId) {
    folder = DriveApp.getFolderById(knownId);
    if (folder.isTrashed()) folder = null;
    else if (!folder.getName().startsWith(UNFINISHED_PREFIX)) return false;
  }
  if (!folder) {
    // ID を覚える前に止まったものがありうる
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
  return true;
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

/**
 * 段階の並ぶフォルダを探し、先頭の段階をラベルごとに集める。値は `{ label, stages }`。
 *
 * 段階が並んでいるとみなす条件は、アプリの LedgerReader と同じ。
 */
function findTargets(root) {
  const targets = new Map();
  const visit = (folder, parents) => {
    const children = all(folder.getFolders()).filter((child) => !/^[_＿]/.test(child.getName()));
    const stages = children.filter((child) => isStage(child.getName()));
    const name = budgetName(folder.getName());
    // ルートの名前は、段階がルートに並んでいるときだけ使う
    const path = [...parents, name.name.replace(/\//g, '／')];
    if (stages.length >= 2 || (stages.length === 1 && name.hasAmount)) {
      const label = [PARENT_LABEL, ...(path.length > 1 ? path.slice(1) : path)].join('/');
      if (isStatusLabel(label)) {
        console.warn(`「${label}」は印に使うので、この名前の予算には入れません`);
      } else {
        const target = targets.get(labelKey(label)) || { label, stages: [] };
        target.stages.push(firstStage(stages));
        targets.set(labelKey(label), target);
      }
    }
    if (parents.length < MAX_DEPTH) {
      children.filter((child) => !stages.includes(child)).forEach((child) => visit(child, path));
    }
  };
  visit(root, []);
  return targets;
}

/** 番号がいちばん小さい段階。段階の名前には意味を持たせない */
function firstStage(stages) {
  const key = (stage) => stage.getName().normalize('NFKC').trim();
  return stages.reduce((first, stage) => (key(stage) < key(first) ? stage : first));
}

/** 予算のフォルダの名前から金額を除く。アプリの BudgetName と同じに読むことを、tests/budgets.json で確かめている */
function budgetName(folderName) {
  const whole = normalized(folderName);
  const tokens = whole.split(/[_＿]/).map((it) => it.trim()).filter((it) => it);
  const last = tokens.pop() || '';
  if (tokens.length > 0 && isAmount(last)) return { name: tokens.join('_'), hasAmount: true };
  const words = last.match(/^(.*\S)\s+(\S+)$/);
  if (words && isAmount(words[2])) return { name: [...tokens, words[1]].join('_'), hasAmount: true };
  return { name: whole, hasAmount: false };
}

function isAmount(text) {
  return text.normalize('NFKC').split('+').every((term) => {
    const match = term.trim().match(
      /^約?(¥)?(?:[0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)(?:\.(?=[0-9])([0-9]*?)0*)?(万)?(円)?$/);
    // 小数は、`1.5万円` のように円に直すと割り切れるときだけ
    return match !== null && Boolean(match[1] || match[4]) && (match[2] || '').length <= (match[3] ? 4 : 0);
  });
}

/** 2 桁の番号と名前。`10月分` や `12-22` のような日付・数量は段階とみなさない。アプリの Stage と同じに読むことを、tests/stages.json で確かめている */
function isStage(folderName) {
  const name = folderName.normalize('NFKC').trim();
  return /^[1-9][0-9](?![0-9年月日円万個枚回本件%]|[-.][0-9])/.test(name)
    && name.slice(2).replace(/^(?:[a-z](?=_))?[_ .-]?/, '').trim() !== '';
}

function rootFolder() {
  const value = PropertiesService.getScriptProperties().getProperty('ROOT_FOLDER') || '';
  // フォルダを開いたときの URL を貼っても、ID だけを書いてもよい
  const id = (value.match(/\/folders\/([\w-]+)/) || [])[1] || value.trim();
  if (!id) throw new Error('スクリプト プロパティ ROOT_FOLDER に、ルートのフォルダの URL を入れてください');
  const root = DriveApp.getFolderById(id);
  if (root.isTrashed()) throw new Error(`ROOT_FOLDER の「${root.getName()}」は、ゴミ箱にあります`);
  return root;
}

/** 無ければ作る。Gmail で入れ子に見えるように、途中のラベルも作る */
function labelNamed(name) {
  const label = existingLabel(name);
  if (label) return label;
  const end = name.lastIndexOf('/');
  if (end > 0) labelNamed(name.slice(0, end));
  return GmailApp.createLabel(name);
}

/** 全角と半角、大文字と小文字だけが違うラベルは、同じものとみなす */
function existingLabel(name) {
  return GmailApp.getUserLabels().find((label) => labelKey(label.getName()) === labelKey(name)) || null;
}

function labelKey(name) {
  return name.normalize('NFKC').toLowerCase();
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
