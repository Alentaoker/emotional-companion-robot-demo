import { CareService } from './CareService';
import { common } from '@kit.AbilityKit';
import { fileUri } from '@kit.CoreFileKit';
import { ConversationService } from './ConversationService';
import { MemoryService, MemorySource } from '../memory/MemoryService';
import { RollingSummaryService } from '../memory/RollingSummary';
import { SemanticMemory } from '../memory/SemanticMemory';
import { Message, Memory, Moment, Session } from '../models/CompanionModels';
import { readRecallPhoto, recallPhotoExists } from '../infrastructure/media/RecallPhoto';
import { ChatClient } from '../infrastructure/providers/ChatClient';
import { EmbeddingClient } from '../infrastructure/providers/EmbeddingClient';
import { SpeechRecognitionService } from '../infrastructure/providers/SpeechRecognitionService';
import { SpeechSynthesisService } from '../infrastructure/providers/SpeechSynthesisService';
import { ConversationStore } from '../infrastructure/storage/ConversationStore';
import { EmbeddingIndexFile } from '../infrastructure/storage/EmbeddingIndexFile';
import { JournalStore } from '../infrastructure/storage/JournalStore';
import { LongTermMemoryStore } from '../infrastructure/storage/LongTermMemoryStore';
import { ProviderSettingsStore } from '../infrastructure/storage/ProviderSettingsStore';
import { RollingSummaryStore } from '../infrastructure/storage/RollingSummaryStore';
import type { ApiConfig, PromptMessage } from '../models/ProviderConfig';

export class CompanionServices implements MemorySource {
  readonly conversations: ConversationStore;
  readonly journals: JournalStore;
  readonly settings: ProviderSettingsStore;
  readonly memory: MemoryService;
  readonly care: CareService;
  readonly chat: ConversationService;
  readonly recognition: SpeechRecognitionService;
  readonly speech: SpeechSynthesisService;
  readonly embeddings: EmbeddingClient;
  private readonly longTermMemories: LongTermMemoryStore;

  constructor(context: common.UIAbilityContext) {
    const library = `${context.filesDir}/Library`;
    this.conversations = new ConversationStore(library);
    this.journals = new JournalStore(library);
    this.longTermMemories = new LongTermMemoryStore(library);
    this.settings = new ProviderSettingsStore(`${context.filesDir}/providers.v1.json`);
    this.memory = new MemoryService(this);
    this.care = new CareService(this, library);
    this.embeddings = new EmbeddingClient();
    const summaryGateway = new ChatClient();
    this.chat = new ConversationService(this.conversations, this.journals, this.longTermMemories, this.memory,
      new ChatClient(), (path: string): Promise<string> => readRecallPhoto(path.startsWith('/') ? fileUri.getUriFromPath(path) : path),
      recallPhotoExists, {
        semantic: new SemanticMemory(this.embeddings, new EmbeddingIndexFile(library)),
        rollingSummary: new RollingSummaryService(new RollingSummaryStore(library)),
        generateSummary: (config: ApiConfig, messages: PromptMessage[]): Promise<string> => summaryGateway.summarizeMemory(config, messages)
      });
    this.recognition = new SpeechRecognitionService(context);
    this.speech = new SpeechSynthesisService(context);
  }

  loadLocalData(): void {
    this.conversations.init();
    this.journals.init();
    this.longTermMemories.init();
    this.care.init();
  }

  getSessions(partnerId: string): Session[] {
    return this.conversations.getSessions(partnerId);
  }

  getMessagesForPartner(partnerId: string): Message[] {
    return this.conversations.getMessagesForPartner(partnerId);
  }

  getMoments(): Moment[] {
    return this.journals.getMoments();
  }

  getMemories(): Memory[] {
    return this.longTermMemories.getMemories();
  }
}
