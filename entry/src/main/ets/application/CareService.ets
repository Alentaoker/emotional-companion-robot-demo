import type { MemorySource } from '../memory/MemoryService';
import { CareCardData, CareHistory, CarePreferences, CareState, CareTopic } from '../models/CareModels';
import { careDay, careQuery, careSources, chooseCare, historyFor, recognizeTopics, recordSearch,
  refreshDay, rejectInterest, searchAllowed, validPreferences } from '../memory/CareTopics';
import { CareStore } from '../infrastructure/storage/CareStore';

export class CareService {
  private readonly source: MemorySource;
  private readonly store: CareStore;
  private state: CareState = new CareState();
  private available: boolean = false;

  constructor(source: MemorySource, library: string) {
    this.source = source;
    this.store = new CareStore(library);
  }

  init(): void {
    try {
      this.state = this.store.load();
      this.available = true;
    } catch (_error) {
      // An unreadable ledger must not reset spending limits or block normal chat.
      this.available = false;
      this.state.prefs.enabled = false;
    }
  }

  private snapshot(): CareState {
    const copy = JSON.parse(JSON.stringify(this.state)) as CareState;
    refreshDay(copy, Date.now());
    return copy;
  }

  private commit(next: CareState): void {
    if (!this.available) {
      throw new Error('关怀设置无法读取，已保留原文件。');
    }
    this.store.save(next);
    this.state = next;
  }

  preferences(): CarePreferences {
    return JSON.parse(JSON.stringify(this.state.prefs)) as CarePreferences;
  }

  savePreferences(prefs: CarePreferences): void {
    if (!validPreferences(prefs)) {
      throw new Error('请检查关怀设置。');
    }
    const next = this.snapshot();
    next.prefs = JSON.parse(JSON.stringify(prefs)) as CarePreferences;
    this.commit(next);
  }

  usedToday(): number {
    return this.state.day === careDay(Date.now()) ? this.state.searches : 0;
  }

  evaluate(partnerId: string, searchReady: boolean): CareCardData | undefined {
    if (!this.available || !this.state.prefs.enabled || !partnerId) {
      return undefined;
    }
    const now = Date.now();
    const next = this.snapshot();
    const moments = this.source.getMoments();
    const sources = careSources(moments, this.source.getMemories(), now);
    const messages = this.source.getMessagesForPartner(partnerId);
    const topics = recognizeTopics(sources, messages, next, now);
    let changed = false;
    for (const topic of topics) {
      if (topic.kind === 'event' && topic.completed) {
        const history = historyFor(next, topic.id);
        if (!history.completed) {
          history.completed = true;
          changed = true;
        }
      }
    }
    const card = chooseCare(next, partnerId, moments, sources, messages, topics, searchReady, now);
    if (card || changed) {
      this.commit(next);
    }
    return card;
  }

  topics(partnerId: string): CareTopic[] {
    const now = Date.now();
    const sources = careSources(this.source.getMoments(), this.source.getMemories(), now);
    return recognizeTopics(sources, this.source.getMessagesForPartner(partnerId), this.snapshot(), now);
  }

  setDisabled(id: string, disabled: boolean): void {
    const next = this.snapshot();
    const h = historyFor(next, id);
    h.disabled = disabled;
    if (!disabled) {
      h.declines = 0;
      h.until = 0;
      h.shownDay = '';
    }
    this.commit(next);
  }

  removeTopic(id: string): void {
    const next = this.snapshot();
    next.history = next.history.filter((h: CareHistory): boolean => h.id !== id);
    this.commit(next);
  }

  dismiss(card: CareCardData): void {
    if (card.kind !== 'interest' || card.day !== careDay(Date.now())) {
      return;
    }
    const next = this.snapshot();
    const h = historyFor(next, card.id);
    if (h.until <= Date.now()) {
      const end = new Date();
      end.setDate(end.getDate() + 7);
      h.until = end.getTime();
      this.commit(next);
    }
  }

  decline(card: CareCardData): void {
    if (card.kind === 'interest') {
      const next = this.snapshot();
      rejectInterest(next, card.id, Date.now());
      this.commit(next);
    }
  }

  saveQuery(card: CareCardData, query: string): string {
    const cleaned = careQuery(query);
    if (!cleaned || card.kind !== 'interest' || card.day !== careDay(Date.now())) {
      return '';
    }
    const next = this.snapshot();
    historyFor(next, card.id).query = cleaned;
    this.commit(next);
    return cleaned;
  }

  canSearch(card: CareCardData): boolean {
    return this.available && searchAllowed(this.state, card, Date.now());
  }

  finishSearch(card: CareCardData, outcome: string): void {
    const next = this.snapshot();
    recordSearch(next, card, outcome, Date.now());
    this.commit(next);
  }
}
