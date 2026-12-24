// Gmail と Drive の、Code.js が使うところだけを模したもの。
import { readFileSync } from 'node:fs';
import vm from 'node:vm';

const code = readFileSync(new URL('../Code.js', import.meta.url), 'utf8');

const iterator = (items) => {
  const rest = [...items];
  return { hasNext: () => rest.length > 0, next: () => rest.shift() };
};

export class World {
  constructor() {
    this.folders = new Map();
    this.threads = [];
    this.labels = new Map();
    this.properties = new Map();
    this.triggers = [];
    this.logs = [];
    /** n 回目に中身を書くときに失敗させる */
    this.failingWrites = new Set();
    this.writes = 0;
    this.walks = 0;
    this.isLocked = false;
    this.root = this.folder('研究費', null);
    this.properties.set('ROOT_FOLDER', `https://drive.google.com/drive/folders/${this.root.getId()}`);
    this.context = vm.createContext(this.globals());
    vm.runInContext(code, this.context);
  }

  folder(name, parent) {
    const world = this;
    const folder = {
      id: `folder-${this.folders.size + 1}`, name, parent, files: [], trashed: false,
      getId: () => folder.id,
      getName: () => folder.name,
      setName: (it) => { folder.name = it; },
      isTrashed: () => folder.trashed,
      getParents: () => iterator(folder.parent ? [folder.parent] : []),
      children: () => [...world.folders.values()].filter((it) => it.parent === folder),
      getFolders: () => { world.walks += 1; return iterator(folder.children().filter((it) => !it.trashed)); },
      getFoldersByName: (it) => iterator(folder.children().filter((child) => child.name === it)),
      createFolder: (it) => world.folder(it, folder),
      getFilesByName: (it) => iterator(folder.files.filter((file) => file.name === it)),
      createFile(first, content) {
        world.writes += 1;
        if (world.failingWrites.has(world.writes)) throw new Error('Drive の失敗');
        folder.put(typeof first === 'string' ? first : first.name, content ?? first.content);
      },
      put(fileName, content) {
        folder.files.push({
          name: fileName, content, isTrashed: () => false,
          getBlob: () => ({ getDataAsString: () => content }),
        });
      },
      text: (it) => folder.files.find((file) => file.name === it)?.content,
      fileNames: () => folder.files.map((file) => file.name),
    };
    this.folders.set(folder.id, folder);
    return folder;
  }

  /** `2026年度/科研費A_120万円/10_(受信)` のように、途中のフォルダごと作る */
  stage(path, memo) {
    const stage = path.split('/').reduce(
      (parent, name) => parent.children().find((it) => it.name === name) ?? this.folder(name, parent), this.root);
    if (memo !== undefined) stage.put('メモ.txt', memo);
    return stage;
  }

  label(name) {
    if (!this.labels.has(name)) {
      this.labels.set(name, {
        getName: () => name,
        getThreads: (start, max) =>
          this.threads.filter((it) => it.labelNames.has(name)).slice(start, start + max),
      });
    }
    return this.labels.get(name);
  }

  message({ subject = '領収書', files = ['領収書.pdf'], draft = false, trashed = false } = {}) {
    const id = `m${(this.messageCount = (this.messageCount ?? 0) + 1)}`;
    const attachments = files.map((file) => {
      const { name, type } = typeof file === 'string' ? { name: file, type: 'application/pdf' } : file;
      return {
        getName: () => name,
        getContentType: () => type,
        copyBlob: () => ({
          content: `${id} の ${name}`,
          setName(it) { this.name = it; return this; },
        }),
      };
    });
    return {
      getId: () => id,
      getSubject: () => subject,
      getFrom: () => 'Acme <billing@example.com>',
      // 日本では 12 月 23 日
      getDate: () => new Date('2026-12-22T16:00:00Z'),
      isDraft: () => draft,
      isInTrash: () => trashed,
      getAttachments: (options) => {
        if (options?.includeInlineImages !== false) throw new Error('埋め込み画像を除いていない');
        return attachments;
      },
    };
  }

  thread(labelNames, messages) {
    const id = `t${this.threads.length + 1}`;
    labelNames.forEach((name) => this.label(name));
    const thread = {
      labelNames: new Set(labelNames), messages,
      getId: () => id,
      getMessages: () => thread.messages,
      getLabels: () => [...thread.labelNames].map((name) => this.label(name)),
      getFirstMessageSubject: () => messages[0].getSubject(),
      getPermalink: () => `https://mail.google.com/mail/#all/${id}`,
      addLabel: (label) => thread.labelNames.add(label.getName()),
      removeLabel: (label) => thread.labelNames.delete(label.getName()),
      labels: () => [...thread.labelNames].sort(),
    };
    this.threads.push(thread);
    return thread;
  }

  run(name) { return this.context[name](); }

  globals() {
    const log = (...words) => this.logs.push(words.join(' '));
    return {
      console: { log, warn: log, error: log },
      GmailApp: {
        getUserLabels: () => [...this.labels.values()],
        getUserLabelByName: (name) => this.labels.get(name) ?? null,
        createLabel: (name) => this.label(name),
      },
      DriveApp: {
        getFolderById: (id) => {
          if (!this.folders.has(id)) throw new Error('フォルダが無い');
          return this.folders.get(id);
        },
        getFoldersByName: (name) => iterator([...this.folders.values()].filter((it) => it.name === name)),
      },
      PropertiesService: {
        getScriptProperties: () => ({
          getProperty: (key) => this.properties.get(key) ?? null,
          setProperty: (key, value) => this.properties.set(key, value),
          deleteProperty: (key) => this.properties.delete(key),
        }),
      },
      LockService: {
        getScriptLock: () => ({
          tryLock: () => !this.isLocked,
          releaseLock: () => {},
        }),
      },
      ScriptApp: {
        getProjectTriggers: () => this.triggers.map((name) => ({ getHandlerFunction: () => name })),
        newTrigger: (name) => ({
          timeBased: () => ({ everyMinutes: () => ({ create: () => this.triggers.push(name) }) }),
        }),
      },
      Session: { getScriptTimeZone: () => 'Asia/Tokyo' },
      Utilities: {
        formatDate: (date, timeZone) => new Intl.DateTimeFormat('sv-SE', { timeZone }).format(date),
      },
    };
  }
}
