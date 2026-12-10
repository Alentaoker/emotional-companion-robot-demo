import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { asset } from '@kit.AssetStoreKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { MemorySearchEntry, searchMemory } from './MemorySearch';
import { memoryTextFromMessage } from './ConversationContext';

export interface Partner {
  id: string;
  name: string;
  prompt: string;
}

export interface Session {
  id: string;
  partnerId: string;
  title: string;
  updatedAt: number;
}

export interface Message {
  id: string;
  sessionId: string;
  role: string;
  content: string;
  createdAt: number;
  recallMomentId?: string;
  sharedMemoryText?: string;
}

export interface Moment {
  id: string;
  text: string;
  photoPath: string;
  createdAt: number;
}

export interface RecallContext {
  // Each list is ordered newest first.
  currentMessages: string[];
  recentMessages: string[];
  explicitMemories: string[];
}

export interface Memory {
  id: string;
  text: string;
  sourceId: string;
  createdAt: number;
}

export interface ApiConfig {
  chatBaseUrl: string;
  chatKey: string;
  chatModel: string;
  asrBaseUrl: string;
  asrKey: string;
  asrModel: string;
  ttsBaseUrl: string;
  ttsKey: string;
  ttsModel: string;
  ttsVoice: string;
  ttsProvider?: string;
}

interface ChatState {
  schemaVersion: number;
  partners: Partner[];
  sessions: Session[];
  messages: Message[];
}

interface StoredConfig {
  version: string;
  chatBaseUrl: string;
  chatModel: string;
  chatHasKey: boolean;
  asrBaseUrl: string;
  asrModel: string;
  asrHasKey: boolean;
  ttsBaseUrl: string;
  ttsModel: string;
  ttsVoice: string;
  ttsHasKey: boolean;
  ttsProvider?: string;
}

interface MemoryRow {
  id: string;
  schemaVersion: number;
  vaultName: string;
  content: string;
  tags: string[];
  sourceSessionId: string | null;
  sourceId: string;
  createdAt: number;
  updatedAt: number;
  deletedAt: number | null;
}

const DEFAULT_PARTNER: Partner = {
  id: 'he',
  name: '小禾',
  prompt: '你是小禾，一位温柔、真诚、有分寸的 AI 朋友。用简短自然的中文聊天。回应感受，也记得用户确实说过的事。没有可靠来源时请坦诚，不编造共同经历。'
};

export const DEEPSEEK_BASE_URL: string = 'https://api.deepseek.com';
export const DEEPSEEK_MODEL: string = 'deepseek-flash';

export function emptyApiConfig(): ApiConfig {
  return {
    chatBaseUrl: DEEPSEEK_BASE_URL, chatKey: '', chatModel: DEEPSEEK_MODEL,
    asrBaseUrl: '', asrKey: '', asrModel: '',
    ttsBaseUrl: '', ttsKey: '', ttsModel: '', ttsVoice: '', ttsProvider: 'volcengine'
  };
}

function pathExists(path: string): boolean {
  try {
    return fs.accessSync(path);
  } catch (error) {
    if ((error as BusinessError).code === 13900002) {
      return false;
    }
    throw new Error('无法读取手机存储。');
  }
}

function ensureDirectory(path: string): void {
  if (!pathExists(path)) {
    fs.mkdirSync(path, true);
  }
}

function readText(path: string): string {
  return pathExists(path) ? fs.readTextSync(path) : '';
}

function removeLocalFile(path: string): void {
  try {
    if (pathExists(path)) {
      fs.unlinkSync(path);
    }
  } catch (_error) {
    // Cleanup is best effort. Never remove the committed destination.
  }
}

function atomicWrite(path: string, text: string): void {
  const temp = `${path}.${util.generateRandomUUID()}.tmp`;
  try {
    const file = fs.openSync(temp, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    try {
      const expectedBytes = util.TextEncoder.create().encodeInto(text).byteLength;
      if (fs.writeSync(file.fd, text) !== expectedBytes) {
        throw new Error('存储空间不足，内容没有保存。');
      }
      fs.fsyncSync(file.fd);
    } finally {
      fs.closeSync(file);
    }
    fs.renameSync(temp, path);
  } catch (_error) {
    removeLocalFile(temp);
    throw new Error('写入手机存储失败，请检查存储空间后重试。');
  }
}

function twoDigits(value: number): string {
  return value < 10 ? `0${value}` : String(value);
}

function localDate(date: Date): string {
  return `${date.getFullYear()}-${twoDigits(date.getMonth() + 1)}-${twoDigits(date.getDate())}`;
}

function localTime(date: Date): string {
  return `${twoDigits(date.getHours())}:${twoDigits(date.getMinutes())}`;
}

function validPhotoName(name: string): boolean {
  return /^[A-Za-z0-9_\u3400-\u9fff.()-]+\.(jpg|jpeg|png|webp|heic|heif|gif|bmp)$/i.test(name) &&
    !name.includes('..');
}

function photoFileUri(folder: string, name: string): string {
  if (!validPhotoName(name)) {
    return '';
  }
  const path = `${folder}/attachment/${name}`;
  return pathExists(path) ? fileUri.getUriFromPath(path) : '';
}

function copyPickedPhoto(sourceUri: string, destination: string): void {
  const source = fs.openSync(sourceUri, fs.OpenMode.READ_ONLY);
  try {
    const target = fs.openSync(destination, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    try {
      fs.copyFileSync(source.fd, target.fd);
      fs.fsyncSync(target.fd);
    } finally {
      fs.closeSync(target);
    }
  } finally {
    fs.closeSync(source);
  }
}

function defaultState(): ChatState {
  return { schemaVersion: 1, partners: [DEFAULT_PARTNER], sessions: [], messages: [] };
}

export class AppStore {
  private readonly root: string;
  private readonly chatFile: string;
  private readonly configFile: string;
  private state: ChatState = defaultState();
  private moments: Moment[] = [];
  private memories: Memory[] = [];
  private configSaves: Promise<void> = Promise.resolve();

  constructor(context: common.UIAbilityContext) {
    this.root = `${context.filesDir}/Library`;
    this.chatFile = `${this.root}/conversation.v1.json`;
    this.configFile = `${context.filesDir}/providers.v1.json`;
  }

  async init(): Promise<void> {
    ensureDirectory(this.root);
    const raw = readText(this.chatFile);
    if (raw) {
      const state = JSON.parse(raw) as ChatState;
      if (state.schemaVersion !== 1 || !Array.isArray(state.partners) ||
        !Array.isArray(state.sessions) || !Array.isArray(state.messages)) {
        throw new Error('本地对话数据格式无法识别，已保留原始文件。');
      }
      this.state = state;
    } else {
      this.commitChat(defaultState());
    }
    this.moments = this.readMoments();
    this.memories = this.readMemories();
  }

  getPartners(): Partner[] {
    return this.state.partners.slice();
  }

  getSessions(partnerId: string): Session[] {
    return this.state.sessions.filter((item: Session): boolean => item.partnerId === partnerId)
      .sort((left: Session, right: Session): number => right.updatedAt - left.updatedAt);
  }

  getMessages(sessionId: string): Message[] {
    return this.state.messages.filter((item: Message): boolean => item.sessionId === sessionId);
  }

  getMoments(): Moment[] {
    return this.moments.slice();
  }

  getMoment(id: string): Moment | undefined {
    return this.moments.find((item: Moment) => item.id === id);
  }

  getRecallContext(partnerId: string, sessionId: string): RecallContext {
    const currentMessages: string[] = [];
    const recentMessages: string[] = [];
    const partnerSessionIds = new Set<string>(this.getSessions(partnerId).map((item: Session): string => item.id));
    const recentIds = new Set<string>();
    const cutoff = Date.now() - 30 * 24 * 60 * 60 * 1000;

    // Chat history is append-ordered. Keep recently sent user text and strip the generated recall quote.
    for (let index = this.state.messages.length - 1; index >= 0; index--) {
      const message = this.state.messages[index];
      if (message.role !== 'user' || message.createdAt < cutoff || !partnerSessionIds.has(message.sessionId)) {
        continue;
      }
      const belongsToCurrent = message.sessionId === sessionId;
      const destination = belongsToCurrent ? currentMessages : recentMessages;
      const limit = belongsToCurrent ? 6 : 8;
      if (destination.length >= limit || (!belongsToCurrent && recentIds.size >= 4 && !recentIds.has(message.sessionId))) {
        continue;
      }
      const text = memoryTextFromMessage(message);
      if (text !== '' && !destination.includes(text)) {
        destination.push(text);
        if (!belongsToCurrent) {
          recentIds.add(message.sessionId);
        }
      }
      if (currentMessages.length >= 6 && recentMessages.length >= 8) {
        break;
      }
    }

    const explicitMemories = new Set<string>();
    for (const memory of this.memories) {
      const text = memory.text.trim();
      if (text !== '') {
        explicitMemories.add(text);
      }
      if (explicitMemories.size >= 8) {
        break;
      }
    }
    return { currentMessages, recentMessages, explicitMemories: Array.from(explicitMemories) };
  }

  async savePartner(id: string, name: string, prompt: string): Promise<Partner> {
    const cleanName = name.trim();
    const cleanPrompt = prompt.trim();
    if (!cleanName || !cleanPrompt) {
      throw new Error('请填写伙伴名字和性格设定。');
    }
    const partner: Partner = { id: id || util.generateRandomUUID(), name: cleanName, prompt: cleanPrompt };
    const partners = this.state.partners.slice();
    const existing = partners.findIndex((item: Partner): boolean => item.id === partner.id);
    if (existing >= 0) {
      partners[existing] = partner;
    } else {
      partners.push(partner);
    }
    const next: ChatState = {
      schemaVersion: this.state.schemaVersion,
      partners,
      sessions: this.state.sessions,
      messages: this.state.messages
    };
    this.commitChat(next);
    return partner;
  }

  async addSession(partnerId: string): Promise<Session> {
    if (!this.state.partners.some((item: Partner): boolean => item.id === partnerId)) {
      throw new Error('找不到这个伙伴。');
    }
    const session: Session = { id: util.generateRandomUUID(), partnerId, title: '新对话', updatedAt: Date.now() };
    const sessions = this.state.sessions.slice();
    sessions.push(session);
    const next: ChatState = {
      schemaVersion: this.state.schemaVersion,
      partners: this.state.partners,
      sessions,
      messages: this.state.messages
    };
    this.commitChat(next);
    return session;
  }

  async addMessage(sessionId: string, role: string, content: string, recallMomentId?: string,
    sharedMemoryText?: string): Promise<Message> {
    const existing = this.state.sessions.find((item: Session): boolean => item.id === sessionId);
    if (!existing || !content.trim() || (role !== 'user' && role !== 'assistant')) {
      throw new Error('这条消息无法写入对话。');
    }
    const message: Message = {
      id: util.generateRandomUUID(), sessionId, role, content, createdAt: Date.now(), recallMomentId, sharedMemoryText
    };
    const firstUser = role === 'user' && !this.state.messages.some((item: Message): boolean =>
      item.sessionId === sessionId && item.role === 'user');
    const updated: Session = {
      id: existing.id,
      partnerId: existing.partnerId,
      title: firstUser ? content.trim().replace(/\s+/g, ' ').substring(0, 24) : existing.title,
      updatedAt: message.createdAt
    };
    const sessions = this.state.sessions.map((item: Session): Session => item.id === sessionId ? updated : item);
    const messages = this.state.messages.slice();
    messages.push(message);
    const next: ChatState = { schemaVersion: this.state.schemaVersion, partners: this.state.partners, sessions, messages };
    this.commitChat(next);
    return message;
  }

  async addMoment(text: string, photoSourceUri: string): Promise<Moment> {
    const note = text.trim().replace(/\r\n/g, '\n');
    if (!note && !photoSourceUri) {
      throw new Error('先添加照片或写点什么。');
    }
    const now = new Date();
    const createdAt = now.getTime();
    const day = localDate(now);
    const folder = `${this.root}/Journals/${day.substring(0, 4)}/${day.substring(5, 7)}`;
    const journal = `${folder}/${day}.md`;
    const id = util.generateRandomUUID();
    ensureDirectory(folder);
    let photo = '';
    let photoPath = '';
    let copiedFile = '';
    try {
      if (photoSourceUri) {
        const suffix = photoSourceUri.split('?')[0].match(/\.(jpg|jpeg|png|webp|heic|heif|gif|bmp)$/i);
        photo = `${id}.${suffix ? suffix[1].toLowerCase() : 'jpg'}`;
        ensureDirectory(`${folder}/attachment`);
        copiedFile = `${folder}/attachment/${photo}`;
        copyPickedPhoto(photoSourceUri, copiedFile);
        photoPath = fileUri.getUriFromPath(copiedFile);
      }
      const original = readText(journal);
      const header = original || `---\nid: ${createdAt}\ndate: ${day}\ncreated_at: ${now.toISOString()}\n---\n`;
      const photoMarkdown = photo ? `\n\n![照片](attachment/${photo})` : '';
      const block = `##### ${localTime(now)}\n<!-- harmony-moment:${id}:${createdAt}:${photo} -->\n` +
        `${note}${photoMarkdown}\n<!-- /harmony-moment:${id} -->`;
      atomicWrite(journal, `${header.trimEnd()}\n\n${block}\n`);
    } catch (_error) {
      if (copiedFile) {
        removeLocalFile(copiedFile);
      }
      throw new Error('随记保存失败，请确认照片可以读取后重试。');
    }
    const moment: Moment = { id, text: note, photoPath, createdAt };
    this.moments.unshift(moment);
    return moment;
  }

  async saveMemory(text: string, sourceId: string): Promise<void> {
    const note = text.trim();
    if (!note || this.memories.some((memory: Memory): boolean => memory.text === note && memory.sourceId === sourceId)) {
      return;
    }
    const now = new Date();
    const createdAt = now.getTime();
    const sourceMessage = this.state.messages.find((item: Message): boolean => item.id === sourceId);
    const memory: Memory = { id: util.generateRandomUUID(), text: note, sourceId, createdAt };
    const row: MemoryRow = {
      id: memory.id, schemaVersion: 1, vaultName: '默认', content: note, tags: [],
      sourceId, sourceSessionId: sourceMessage ? sourceMessage.sessionId : null,
      createdAt, updatedAt: createdAt, deletedAt: null
    };
    const folder = `${this.root}/Memory`;
    ensureDirectory(folder);
    const shard = `${folder}/${localDate(now).substring(0, 7)}.jsonl`;
    const original = readText(shard).trimEnd();
    atomicWrite(shard, `${original ? `${original}\n` : ''}${JSON.stringify(row)}\n`);
    this.memories.unshift(memory);
  }

  recallMemories(query: string, sessionId: string, visibleMessages: Message[], limit: number): MemorySearchEntry[] {
    const current = this.state.sessions.find((item: Session) => item.id === sessionId);
    const otherSessions = new Set<string>();
    for (const item of this.state.sessions) {
      if (current && item.partnerId === current.partnerId && item.id !== sessionId) {
        otherSessions.add(item.id);
      }
    }
    const activeMessageIds = new Set<string>(visibleMessages.map((message: Message): string => message.id));
    const candidates: MemorySearchEntry[] = [];
    for (const message of this.state.messages) {
      if (message.role === 'user' && otherSessions.has(message.sessionId)) {
        const text = memoryTextFromMessage(message);
        if (text !== '') {
          candidates.push({ id: message.id, text, sourceId: message.id, createdAt: message.createdAt, kind: 'chat' });
        }
      }
    }
    for (const memory of this.memories) {
      if (!activeMessageIds.has(memory.sourceId)) {
        candidates.push({ id: memory.id, text: memory.text, sourceId: memory.sourceId,
          createdAt: memory.createdAt, kind: 'explicit' });
      }
    }
    for (const moment of this.moments) {
      if (moment.text.trim() !== '') {
        candidates.push({ id: moment.id, text: moment.text, sourceId: moment.id, createdAt: moment.createdAt, kind: 'journal' });
      }
    }
    return searchMemory(query, candidates, limit);
  }

  async loadConfig(): Promise<ApiConfig> {
    const stored = this.readStoredConfig();
    if (!stored) {
      return emptyApiConfig();
    }
    const chatKey = stored.chatHasKey ? await this.readKey(stored.version, 'chat') : '';
    const asrKey = stored.asrHasKey ? await this.readKey(stored.version, 'asr') : '';
    const ttsKey = stored.ttsHasKey ? await this.readKey(stored.version, 'tts') : '';
    const defaultChat = !stored.chatBaseUrl && !stored.chatModel && !chatKey;
    return {
      chatBaseUrl: defaultChat ? DEEPSEEK_BASE_URL : stored.chatBaseUrl,
      chatModel: defaultChat ? DEEPSEEK_MODEL : stored.chatModel, chatKey,
      asrBaseUrl: stored.asrBaseUrl, asrModel: stored.asrModel, asrKey,
      ttsBaseUrl: stored.ttsBaseUrl, ttsModel: stored.ttsModel, ttsVoice: stored.ttsVoice, ttsKey,
      ttsProvider: stored.ttsProvider === 'volcengine' ? 'volcengine' : 'openai'
    };
  }

  saveConfig(config: ApiConfig): Promise<void> {
    const operation = this.configSaves.then((): Promise<void> => this.writeConfig(config));
    this.configSaves = operation.catch((): void => {});
    return operation;
  }

  private commitChat(next: ChatState): void {
    atomicWrite(this.chatFile, JSON.stringify(next));
    this.state = next;
  }

  private readMoments(): Moment[] {
    const result: Moment[] = [];
    const journals = `${this.root}/Journals`;
    if (!pathExists(journals)) {
      return result;
    }
    for (const year of fs.listFileSync(journals)) {
      if (!/^\d{4}$/.test(year)) {
        continue;
      }
      const yearDir = `${journals}/${year}`;
      if (!fs.statSync(yearDir).isDirectory()) {
        continue;
      }
      for (const month of fs.listFileSync(yearDir)) {
        if (!/^\d{2}$/.test(month)) {
          continue;
        }
        const folder = `${yearDir}/${month}`;
        if (!fs.statSync(folder).isDirectory()) {
          continue;
        }
        for (const name of fs.listFileSync(folder)) {
          if (/^\d{4}-\d{2}-\d{2}\.md$/.test(name)) {
            this.readJournal(result, folder, name.substring(0, 10));
          }
        }
      }
    }
    return result.sort((left: Moment, right: Moment): number => right.createdAt - left.createdAt);
  }

  private readJournal(result: Moment[], folder: string, day: string): void {
    const raw = readText(`${folder}/${day}.md`).replace(/\r\n/g, '\n');
    const blocks = /^##### \d{2}:\d{2}\n<!-- harmony-moment:([a-z0-9-]+):(\d+):([a-z0-9.-]*) -->\n([\s\S]*?)\n<!-- \/harmony-moment:\1 -->$/gm;
    let match = blocks.exec(raw);
    while (match) {
      const content = match[4];
      const imageLink = `\n\n![照片](attachment/${match[3]})`;
      const text = match[3] && content.endsWith(imageLink) ? content.substring(0, content.length - imageLink.length) : content;
      const photoPath = photoFileUri(folder, match[3]);
      if (text.trim() || photoPath) {
        result.push({ id: match[1], text: text.trim(), photoPath, createdAt: Number(match[2]) });
      }
      match = blocks.exec(raw);
    }
    const legacy = raw.replace(blocks, '').replace(/^---\n[\s\S]*?\n---(?:\n|$)/, '').trim();
    if (legacy) {
      const image = legacy.match(/!\[[^\]]*\]\((?:\.\/)?attachment\/([^()\/]+)\)/);
      const photoPath = image ? photoFileUri(folder, image[1]) : '';
      const text = photoPath && image ? legacy.replace(image[0], '').trim() : legacy;
      if (text || photoPath) {
        const date = new Date(`${day}T00:00:00`).getTime();
        result.push({ id: `journal-${day}`, text, photoPath, createdAt: date });
      }
    }
  }

  private readMemories(): Memory[] {
    const folder = `${this.root}/Memory`;
    const rows: Map<string, MemoryRow> = new Map<string, MemoryRow>();
    if (!pathExists(folder)) {
      return [];
    }
    for (const name of fs.listFileSync(folder)) {
      if (!/^\d{4}-\d{2}\.jsonl$/.test(name)) {
        continue;
      }
      for (const line of readText(`${folder}/${name}`).split('\n')) {
        if (!line.trim()) {
          continue;
        }
        try {
          const row = JSON.parse(line) as MemoryRow;
          if (row.id && typeof row.content === 'string' && Number.isFinite(row.createdAt)) {
            const old = rows.get(row.id);
            if (!old || row.updatedAt >= old.updatedAt) {
              rows.set(row.id, row);
            }
          }
        } catch (_error) {
          // Keep the source file intact, and let other valid records remain available.
        }
      }
    }
    const result: Memory[] = [];
    rows.forEach((row: MemoryRow): void => {
      if (!row.deletedAt) {
        result.push({ id: row.id, text: row.content, sourceId: row.sourceId || '', createdAt: row.createdAt });
      }
    });
    return result.sort((left: Memory, right: Memory): number => right.createdAt - left.createdAt);
  }

  private readStoredConfig(): StoredConfig | null {
    const raw = readText(this.configFile);
    return raw ? JSON.parse(raw) as StoredConfig : null;
  }

  private assetQuery(version: string, name: string): asset.AssetMap {
    const query: asset.AssetMap = new Map<asset.Tag, asset.Value>();
    query.set(asset.Tag.ALIAS, util.TextEncoder.create().encodeInto(`harmony-companion-${version}-${name}`));
    return query;
  }

  private async readKey(version: string, name: string): Promise<string> {
    const query = this.assetQuery(version, name);
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    try {
      const results = await asset.query(query);
      const secret = results.length ? results[0].get(asset.Tag.SECRET) : undefined;
      return secret instanceof Uint8Array ? util.TextDecoder.create('utf-8').decodeToString(secret) : '';
    } catch (error) {
      if ((error as BusinessError).code === 24000002) {
        return '';
      }
      throw new Error('无法读取安全存储，请解锁设备后再试。');
    }
  }

  private async storeKey(version: string, name: string, value: string): Promise<void> {
    if (!value) {
      return;
    }
    const data = this.assetQuery(version, name);
    data.set(asset.Tag.SECRET, util.TextEncoder.create().encodeInto(value));
    data.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER);
    await asset.add(data);
  }

  private async cleanupKey(version: string, name: string): Promise<void> {
    try {
      await asset.remove(this.assetQuery(version, name));
    } catch (_error) {
      // Never expose or log provider credentials during cleanup.
    }
  }

  private async writeConfig(config: ApiConfig): Promise<void> {
    const previous = this.readStoredConfig();
    const version = util.generateRandomUUID();
    const chatKey = config.chatKey.trim();
    const asrKey = config.asrKey.trim();
    const ttsKey = config.ttsKey.trim();
    const stored: StoredConfig = {
      version,
      chatBaseUrl: config.chatBaseUrl.trim(), chatModel: config.chatModel.trim(), chatHasKey: Boolean(chatKey),
      asrBaseUrl: config.asrBaseUrl.trim(), asrModel: config.asrModel.trim(), asrHasKey: Boolean(asrKey),
      ttsBaseUrl: config.ttsBaseUrl.trim(), ttsModel: config.ttsModel.trim(), ttsVoice: config.ttsVoice.trim(),
      ttsHasKey: Boolean(ttsKey),
      ttsProvider: config.ttsProvider === 'volcengine' ? 'volcengine' : 'openai'
    };
    try {
      await this.storeKey(version, 'chat', chatKey);
      await this.storeKey(version, 'asr', asrKey);
      await this.storeKey(version, 'tts', ttsKey);
      atomicWrite(this.configFile, JSON.stringify(stored));
    } catch (_error) {
      await this.cleanupKey(version, 'chat');
      await this.cleanupKey(version, 'asr');
      await this.cleanupKey(version, 'tts');
      throw new Error('接口设置未保存，请解锁设备后重试。');
    }
    if (previous) {
      if (previous.chatHasKey) {
        await this.cleanupKey(previous.version, 'chat');
      }
      if (previous.asrHasKey) {
        await this.cleanupKey(previous.version, 'asr');
      }
      if (previous.ttsHasKey) {
        await this.cleanupKey(previous.version, 'tts');
      }
    }
  }
}
