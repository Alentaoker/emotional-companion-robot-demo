import type { Memory, Message, Moment, RecallContext, Session } from '../models/CompanionModels';
import { memoryTextFromMessage } from './ConversationContext';
import { buildSharedMemory } from './MemoryChronicle';
import { MemorySearchEntry, MemorySearchSignals, searchMemory } from './MemorySearch';
import { RecallPicker } from './Recall';
import { recallRelationships } from './RelationshipGraph';
import { MemoryVectorIndex, SemanticMemoryVectors } from './VectorSearch';

export interface MemorySource {
  getSessions(partnerId: string): Session[];
  // Preserve the order in which messages were appended, oldest first.
  getMessagesForPartner(partnerId: string): Message[];
  getMoments(): Moment[];
  getMemories(): Memory[];
}

const RECENT_DAYS_MS = 30 * 24 * 60 * 60 * 1000;
const CURRENT_MESSAGES = 6;
const RECENT_MESSAGES = 8;
const RECENT_SESSIONS = 4;
const EXPLICIT_MEMORIES = 8;

export class MemoryService {
  private readonly source: MemorySource;
  private readonly picker: RecallPicker = new RecallPicker();
  private readonly vectorIndex: MemoryVectorIndex = new MemoryVectorIndex();

  constructor(source: MemorySource) {
    this.source = source;
  }

  private partnerSessionIds(partnerId: string): Set<string> {
    return new Set<string>(this.source.getSessions(partnerId)
      .filter((session: Session): boolean => session.partnerId === partnerId)
      .map((session: Session): string => session.id));
  }

  getRecallContext(partnerId: string, sessionId: string, now: number = Date.now()): RecallContext {
    const currentMessages: string[] = [];
    const recentMessages: string[] = [];
    const ownedSessions = this.partnerSessionIds(partnerId);
    const recentIds = new Set<string>();
    const cutoff = now - RECENT_DAYS_MS;
    const messages = this.source.getMessagesForPartner(partnerId);

    for (let index = messages.length - 1; index >= 0; index--) {
      const message = messages[index];
      if (message.role !== 'user' || message.createdAt < cutoff || !ownedSessions.has(message.sessionId)) {
        continue;
      }
      const belongsToCurrent = message.sessionId === sessionId;
      const destination = belongsToCurrent ? currentMessages : recentMessages;
      const limit = belongsToCurrent ? CURRENT_MESSAGES : RECENT_MESSAGES;
      if (destination.length >= limit ||
        (!belongsToCurrent && recentIds.size >= RECENT_SESSIONS && !recentIds.has(message.sessionId))) {
        continue;
      }
      const text = memoryTextFromMessage(message);
      if (text !== '' && !destination.includes(text)) {
        destination.push(text);
        if (!belongsToCurrent) {
          recentIds.add(message.sessionId);
        }
      }
      if (currentMessages.length >= CURRENT_MESSAGES && recentMessages.length >= RECENT_MESSAGES) {
        break;
      }
    }

    const explicitMemories = new Set<string>();
    for (const memory of this.source.getMemories()) {
      const text = memory.text.trim();
      if (text !== '') {
        explicitMemories.add(text);
      }
      if (explicitMemories.size >= EXPLICIT_MEMORIES) {
        break;
      }
    }
    return { currentMessages, recentMessages, explicitMemories: Array.from(explicitMemories) };
  }

  recommendRecall(partnerId: string, sessionId: string): Moment | undefined {
    return this.picker.pick(this.source.getMoments(), this.getRecallContext(partnerId, sessionId));
  }

  recallMemories(query: string, partnerId: string, sessionId: string, visibleMessages: Message[],
    limit: number): MemorySearchEntry[] {
    return this.rankRecall(query, this.recallCandidates(partnerId, sessionId, visibleMessages), limit);
  }

  recallCandidates(partnerId: string, sessionId: string, visibleMessages: Message[]): MemorySearchEntry[] {
    const candidates: MemorySearchEntry[] = [];
    const otherSessions = this.partnerSessionIds(partnerId);
    if (otherSessions.delete(sessionId)) {
      for (const message of this.source.getMessagesForPartner(partnerId)) {
        if (message.role === 'user' && otherSessions.has(message.sessionId)) {
          const text = memoryTextFromMessage(message);
          if (text !== '') {
            candidates.push({ id: message.id, text, sourceId: message.id, createdAt: message.createdAt, kind: 'chat' });
          }
        }
      }
    }
    const activeMessageIds = new Set<string>(visibleMessages.map((message: Message): string => message.id));
    for (const memory of this.source.getMemories()) {
      if (!activeMessageIds.has(memory.sourceId)) {
        candidates.push({ id: memory.id, text: memory.text, sourceId: memory.sourceId,
          createdAt: memory.createdAt, kind: 'explicit' });
      }
    }
    for (const moment of this.source.getMoments()) {
      if (moment.text.trim() !== '') {
        candidates.push({ id: moment.id, text: moment.text, sourceId: moment.id, createdAt: moment.createdAt, kind: 'journal' });
      }
    }
    return candidates;
  }

  rankRecall(query: string, candidates: MemorySearchEntry[], limit: number,
    semantic?: SemanticMemoryVectors): MemorySearchEntry[] {
    const related = recallRelationships(query, candidates, 2);
    const signals: MemorySearchSignals = { vectorIndex: this.vectorIndex, semantic,
      relatedIds: new Set<string>(related.map((item: MemorySearchEntry): string => item.id)) };
    const matches = searchMemory(query, candidates, limit, signals);
    if (matches.length < limit) {
      const sources = new Set<string>(matches.map((item: MemorySearchEntry): string => item.sourceId || item.id));
      const evidence = related.find((item: MemorySearchEntry): boolean => !sources.has(item.sourceId || item.id));
      if (evidence) {
        matches.push(evidence);
      }
    }
    return matches;
  }

  buildSharedMemory(now: number = Date.now()): string {
    return buildSharedMemory(this.source.getMoments(), now);
  }
}
