import { buildConversationContext, memoryTextFromMessage } from '../memory/ConversationContext';
import { MemoryService } from '../memory/MemoryService';
import type { RollingSummaryService } from '../memory/RollingSummary';
import type { SemanticMemory } from '../memory/SemanticMemory';
import { Message, Partner } from '../models/CompanionModels';
import { ApiConfig, isOfficialDeepSeek, PromptMessage } from '../models/ProviderConfig';
import { buildCompanionSystemPrompt, quoteData } from '../prompt/CompanionPromptComposer';
import { PromptMemoryItem } from '../prompt/PromptTypes';
import { ChatGateway, ConversationRecords, MemoryWriter, MomentLookup } from './ConversationPorts';

export interface ChatDraft {
  sessionId: string;
  partnerId: string;
  text: string;
  recallMomentId: string;
  sharedMemory: string;
  careQuote?: string;
}

export interface ReplyResult {
  saved: boolean;
  canRetry: boolean;
  notice: string;
}

export interface ConversationMemoryOptions {
  semantic?: SemanticMemory;
  rollingSummary?: RollingSummaryService;
  generateSummary?: (config: ApiConfig, messages: PromptMessage[]) => Promise<string>;
}

export function errorText(error: Object, fallback: string): string {
  return error instanceof Error && error.message.trim() !== '' ? error.message : fallback;
}

function referenceDate(value: number): string {
  const day = new Date(value);
  return `${day.getFullYear()}年${day.getMonth() + 1}月${day.getDate()}日`;
}

export class ConversationService {
  private readonly records: ConversationRecords;
  private readonly journals: MomentLookup;
  private readonly memoryWriter: MemoryWriter;
  private readonly memory: MemoryService;
  private readonly gateway: ChatGateway;
  private readonly readPhoto: (path: string) => Promise<string>;
  private readonly photoExists: (path: string) => boolean;
  private readonly memoryOptions?: ConversationMemoryOptions;

  constructor(records: ConversationRecords, journals: MomentLookup, memoryWriter: MemoryWriter,
    memory: MemoryService, gateway: ChatGateway, readPhoto: (path: string) => Promise<string>,
    photoExists: (path: string) => boolean = (path: string): boolean => path !== '', memoryOptions?: ConversationMemoryOptions) {
    this.records = records;
    this.journals = journals;
    this.memoryWriter = memoryWriter;
    this.memory = memory;
    this.gateway = gateway;
    this.readPhoto = readPhoto;
    this.photoExists = photoExists;
    this.memoryOptions = memoryOptions;
  }

  validateRecall(config: ApiConfig, recallMomentId: string): void {
    if (recallMomentId === '') {
      return;
    }
    const recall = this.journals.getMoment(recallMomentId);
    if (!recall) {
      throw new Error('这条回忆已找不到。可以移除引用后再发送。');
    }
    const hasPhoto = this.photoExists(recall.photoPath);
    if (!hasPhoto && !recall.text.trim()) {
      throw new Error('原照片已找不到。可以移除引用后再发送。');
    }
    if (hasPhoto && config.chatBaseUrl !== '' && config.chatModel !== '') {
      this.gateway.checkImageSupport(config);
    }
  }

  async saveDraft(draft: ChatDraft): Promise<Message> {
    const sessionId = draft.sessionId || (await this.records.addSession(draft.partnerId)).id;
    const sharedMemory = draft.recallMomentId ? undefined : draft.sharedMemory || undefined;
    const careQuote = draft.recallMomentId || sharedMemory ? undefined : draft.careQuote?.trim() || undefined;
    const content = draft.text.trim() || (careQuote ? '想聊聊这个。' :
      (sharedMemory ? '想聊聊这段时间的随记。' : '想聊聊这段随记。'));
    return this.records.addMessage(sessionId, 'user', content, draft.recallMomentId || undefined, sharedMemory, careQuote);
  }

  async remember(message: Message): Promise<boolean> {
    const text = memoryTextFromMessage(message);
    if (text === '') {
      return false;
    }
    await this.memoryWriter.saveMemory(text, message.id, message.sessionId);
    return true;
  }

  async rememberRequestedFact(text: string, message: Message): Promise<boolean> {
    const prefix = /^(请)?记住[：:\s]+/;
    if (!prefix.test(text)) {
      return false;
    }
    const fact = text.replace(prefix, '').trim();
    if (fact === '') {
      return false;
    }
    await this.memoryWriter.saveMemory(fact, message.id, message.sessionId);
    return true;
  }

  async reply(sent: Message, config: ApiConfig, partnerId: string, partner: Partner | undefined,
    onDelta: (delta: string) => void, isCancelled: () => boolean): Promise<ReplyResult> {
    if (config.chatBaseUrl === '' || config.chatModel === '' ||
      (isOfficialDeepSeek(config.chatBaseUrl) && config.chatKey === '')) {
      return { saved: false, canRetry: true, notice: '消息已保存。请在设置里配置对话 API。' };
    }
    const selectedRecall = sent.recallMomentId ? this.journals.getMoment(sent.recallMomentId) : undefined;
    if (sent.recallMomentId && !selectedRecall) {
      return { saved: false, canRetry: false, notice: '这条回忆已找不到，可以换一条再聊。' };
    }
    const explicitReference = selectedRecall !== undefined || Boolean(sent.sharedMemoryText) || Boolean(sent.careQuote);
    const storedMessages = this.records.getMessages(sent.sessionId);
    const context = buildConversationContext(storedMessages, sent.content);
    const history = context.recent;
    try {
      let imageDataUrl: string | undefined = undefined;
      if (selectedRecall?.photoPath && this.photoExists(selectedRecall.photoPath)) {
        this.gateway.checkImageSupport(config);
        try {
          imageDataUrl = await this.readPhoto(selectedRecall.photoPath);
        } catch (error) {
          if (!selectedRecall.text.trim() || this.photoExists(selectedRecall.photoPath)) {
            throw error as Error;
          }
        }
      } else if (selectedRecall && !selectedRecall.text.trim()) {
        return { saved: false, canRetry: false, notice: '原照片已找不到，可以换一条再聊。' };
      }
      if (isCancelled()) {
        return { saved: false, canRetry: true, notice: '已停止生成。' };
      }
      const candidates = explicitReference ? [] : this.memory.recallCandidates(partnerId, sent.sessionId, history);
      const semanticMemory = this.memoryOptions?.semantic;
      const semantic = config.embeddingsEnabled === true && semanticMemory && candidates.length > 0 ?
        await semanticMemory.vectors(config, sent.content, candidates) : undefined;
      if (isCancelled()) {
        return { saved: false, canRetry: true, notice: '已停止生成。' };
      }
      const recalled = explicitReference ? [] : this.memory.rankRecall(sent.content, candidates, 5, semantic);
      const summary = explicitReference || config.rollingSummaryEnabled !== true ? undefined : this.memoryOptions?.rollingSummary;
      const promptMemories = recalled.map((item): PromptMemoryItem => ({
        kind: item.kind,
        createdAt: item.createdAt,
        text: item.text
      }));
      const system = buildCompanionSystemPrompt({
        partnerName: partner?.name ?? '',
        partnerPrompt: partner?.prompt ?? '',
        hasRecallMoment: selectedRecall !== undefined,
        hasSharedMemory: Boolean(sent.sharedMemoryText),
        hasCareQuote: Boolean(sent.careQuote),
        hasImage: Boolean(imageDataUrl),
        hasHistoricalRecall: history.some((item: Message): boolean =>
          item.id !== sent.id && Boolean(item.recallMomentId)),
        hasHistoricalSharedMemory: history.some((item: Message): boolean =>
          item.id !== sent.id && Boolean(item.sharedMemoryText)),
        hasHistoricalCareQuote: history.some((item: Message): boolean =>
          item.id !== sent.id && Boolean(item.careQuote)),
        contextSummary: explicitReference ? '' : context.summary,
        rollingSummary: summary?.previous(sent.sessionId, storedMessages, history),
        recalledMemories: promptMemories,
        now: Date.now()
      });
      const prompt: PromptMessage[] = [{ role: 'system', content: system }];
      for (const item of history) {
        const reference = item.recallMomentId ? this.journals.getMoment(item.recallMomentId) : undefined;
        let content = reference ? `${item.content}\n\n【引用随记】${referenceDate(reference.createdAt)}\n${reference.text}` : item.content;
        if (item.sharedMemoryText) {
          content += `\n\n【共同回忆】\n${item.sharedMemoryText}`;
        }
        if (item.careQuote) {
          content += `\n\n【关怀卡片】\n${quoteData(item.careQuote)}`;
        }
        prompt.push({ role: item.role, content, imageDataUrl: item.id === sent.id ? imageDataUrl : undefined });
      }
      const answer = (await this.gateway.chat(config, prompt, onDelta)).trim();
      if (answer === '') {
        return { saved: false, canRetry: true, notice: '这次没有收到回复，稍后再试。' };
      }
      await this.records.addMessage(sent.sessionId, 'assistant', answer);
      const generateSummary = this.memoryOptions?.generateSummary;
      if (summary && generateSummary && !isCancelled()) {
        void summary.schedule(sent.sessionId, storedMessages, history,
          (messages: PromptMessage[]): Promise<string> => generateSummary(config, messages));
      }
      return { saved: true, canRetry: false, notice: '' };
    } catch (error) {
      return { saved: false, canRetry: true, notice: errorText(error as Error, '暂时无法回复，请检查对话设置。') };
    }
  }

  cancelReply(): void {
    this.gateway.cancelChat();
  }

  testChat(config: ApiConfig): Promise<void> {
    return this.gateway.testChat(config);
  }
}
