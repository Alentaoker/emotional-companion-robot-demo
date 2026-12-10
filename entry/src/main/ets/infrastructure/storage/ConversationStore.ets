import type { ConversationRecords } from '../../application/ConversationPorts';
import { util } from '@kit.ArkTS';
import { Message, Partner, Session } from '../../models/CompanionModels';
import { atomicWrite, ensureDirectory, readText } from './LocalFiles';

interface ChatState {
  schemaVersion: number;
  partners: Partner[];
  sessions: Session[];
  messages: Message[];
}

const DEFAULT_PARTNER: Partner = {
  id: 'he',
  petId: 0,
  name: '小禾',
  prompt: '你是小禾，一位温柔、真诚、有分寸的 AI 朋友。用简短自然的中文聊天。回应感受，也记得用户确实说过的事。没有可靠来源时请坦诚，不编造共同经历。'
};

function validPetId(value: number): boolean {
  return Number.isInteger(value) && value >= 0 && value < 6;
}

function defaultPetId(partnerId: string): number {
  return partnerId === DEFAULT_PARTNER.id ? DEFAULT_PARTNER.petId : 1;
}

function defaultState(): ChatState {
  return { schemaVersion: 1, partners: [DEFAULT_PARTNER], sessions: [], messages: [] };
}

export class ConversationStore implements ConversationRecords {
  private readonly root: string;
  private readonly chatFile: string;
  private state: ChatState = defaultState();

  constructor(root: string) {
    this.root = root;
    this.chatFile = `${root}/conversation.v1.json`;
  }

  init(): void {
    ensureDirectory(this.root);
    const raw = readText(this.chatFile);
    if (raw) {
      const state = JSON.parse(raw) as ChatState;
      if (state.schemaVersion !== 1 || !Array.isArray(state.partners) ||
        !Array.isArray(state.sessions) || !Array.isArray(state.messages)) {
        throw new Error('本地对话数据格式无法识别，已保留原始文件。');
      }
      // Older v1 records have no petId. Persist the default on the next regular write.
      for (const partner of state.partners) {
        if (!validPetId(partner.petId)) {
          partner.petId = defaultPetId(partner.id);
        }
      }
      this.state = state;
    } else {
      this.commitChat(defaultState());
    }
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

  getMessagesForPartner(partnerId: string): Message[] {
    const sessions = new Set<string>(this.getSessions(partnerId).map((session: Session): string => session.id));
    return this.state.messages.filter((message: Message): boolean => sessions.has(message.sessionId));
  }

  async savePartner(id: string, name: string, prompt: string, petId?: number): Promise<Partner> {
    const cleanName = name.trim();
    const cleanPrompt = prompt.trim();
    if (!cleanName || !cleanPrompt) {
      throw new Error('请填写伙伴名字和性格设定。');
    }
    if (petId !== undefined && !validPetId(petId)) {
      throw new Error('请选择有效的伙伴头像。');
    }
    const partners = this.state.partners.slice();
    const partnerId = id || util.generateRandomUUID();
    const existing = partners.findIndex((item: Partner): boolean => item.id === partnerId);
    const currentPet = existing >= 0 ? partners[existing].petId : defaultPetId(partnerId);
    const partner: Partner = {
      id: partnerId, name: cleanName, prompt: cleanPrompt, petId: petId ?? currentPet
    };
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
    sharedMemoryText?: string, careQuote?: string): Promise<Message> {
    const existing = this.state.sessions.find((item: Session): boolean => item.id === sessionId);
    if (!existing || !content.trim() || (role !== 'user' && role !== 'assistant')) {
      throw new Error('这条消息无法写入对话。');
    }
    const message: Message = {
      id: util.generateRandomUUID(), sessionId, role, content, createdAt: Date.now(), recallMomentId, sharedMemoryText,
      careQuote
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

  private commitChat(next: ChatState): void {
    atomicWrite(this.chatFile, JSON.stringify(next));
    this.state = next;
  }
}
