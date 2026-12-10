import type { Message, Moment, Session } from '../models/CompanionModels';
import type { ApiConfig, PromptMessage } from '../models/ProviderConfig';

export interface ChatGateway {
  checkImageSupport(config: ApiConfig): void;
  chat(config: ApiConfig, messages: PromptMessage[], onDelta: (delta: string) => void): Promise<string>;
  cancelChat(): void;
  testChat(config: ApiConfig): Promise<void>;
}

export interface ConversationRecords {
  addSession(partnerId: string): Promise<Session>;
  addMessage(sessionId: string, role: string, content: string, recallMomentId?: string,
    sharedMemoryText?: string, careQuote?: string): Promise<Message>;
  getMessages(sessionId: string): Message[];
}

export interface MomentLookup {
  getMoment(id: string): Moment | undefined;
}

export interface MemoryWriter {
  saveMemory(text: string, sourceId: string, sourceSessionId: string): Promise<void>;
}
