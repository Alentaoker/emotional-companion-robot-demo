import { CareCardData } from '../models/CareModels';
import { ApiConfig } from '../models/ProviderConfig';
import { chatConfigured, searchConfigured, SearchSource } from '../models/SearchModels';
import { SearchClient, searchFailure } from '../infrastructure/providers/SearchClient';
import { careDay } from '../memory/CareTopics';
import { CareModelClient } from './CareModelClient';
import { CareService } from './CareService';

export class CareView {
  card: CareCardData = new CareCardData();
  stage: string = '';
  summary: string = '';
  sources: SearchSource[] = [];
  searchAllowed: boolean = false;
}

// One foreground request per card. The search and summary clients are isolated from chat.
export class CareFlow {
  private readonly service: CareService;
  private readonly update: (view: CareView) => void;
  private view: CareView = new CareView();
  private ticket: number = 0;
  private search: SearchClient = new SearchClient();
  private model: CareModelClient = new CareModelClient();
  private retrySources: SearchSource[] = [];

  constructor(service: CareService, update: (view: CareView) => void) {
    this.service = service;
    this.update = update;
  }

  private publish(stage: string, summary: string = '', sources: SearchSource[] = []): void {
    const next = new CareView();
    next.card = this.view.card;
    next.stage = stage;
    next.summary = summary;
    next.sources = sources;
    next.searchAllowed = next.card.kind === 'interest' && this.service.canSearch(next.card);
    this.view = next;
    this.update(next);
  }

  cancel(): void {
    this.ticket++;
    this.search.cancel();
    this.model.cancel();
    if (this.view.stage === 'searching' || this.view.stage === 'sorting') {
      this.publish(this.retrySources.length ? 'digest' : '');
    }
  }

  clear(): void {
    this.cancel();
    this.retrySources = [];
    this.view = new CareView();
    this.update(this.view);
  }

  refresh(partnerId: string, config: ApiConfig): void {
    const prefs = this.service.preferences();
    const ready = chatConfigured(config) && searchConfigured(config) && prefs.mode !== 'off';
    const shown = this.view.card;
    if (shown.kind && (shown.day !== careDay(Date.now()) || shown.partnerId !== partnerId ||
      !prefs.enabled || (shown.kind === 'interest' && !ready))) {
      this.clear();
    }
    if (!prefs.enabled || this.view.card.kind || !partnerId) {
      return;
    }
    const next = this.service.evaluate(partnerId, ready);
    if (next) {
      this.view.card = next;
      this.publish('');
      if (next.kind === 'interest' && prefs.mode === 'auto') {
        void this.run(config);
      }
    }
  }

  edit(value: string): boolean {
    const card = this.view.card;
    const query = this.service.saveQuery(card, value);
    if (!query) {
      return false;
    }
    card.query = query;
    this.retrySources = [];
    this.publish('');
    return true;
  }

  private active(ticket: number): boolean {
    if (ticket !== this.ticket) {
      return false;
    }
    if (this.view.card.day !== careDay(Date.now())) {
      this.clear();
      return false;
    }
    return true;
  }

  async run(config: ApiConfig): Promise<void> {
    const card = this.view.card;
    const retry = this.retrySources.length > 0;
    if (card.kind !== 'interest' || this.view.stage === 'searching' || this.view.stage === 'sorting' ||
      !this.service.preferences().enabled || this.service.preferences().mode === 'off' ||
      (!retry && !this.service.canSearch(card))) {
      return;
    }
    if (!searchConfigured(config) || !chatConfigured(config)) {
      this.publish('config');
      return;
    }
    const ticket = ++this.ticket;
    if (!this.active(ticket)) {
      return;
    }
    let results = this.retrySources;
    try {
      if (!retry) {
        this.publish('searching');
        try {
          results = await this.search.search(config, card.query);
        } catch (error) {
          if (!this.active(ticket)) {
            return;
          }
          const kind = searchFailure(error as Error);
          if (kind !== 'cancel') {
            this.service.finishSearch(card, kind === 'quota' ? 'quota' : 'failure');
          }
          this.publish(kind === 'cancel' ? '' : kind);
          return;
        }
        if (!this.active(ticket)) {
          return;
        }
        if (!results.length) {
          this.service.finishSearch(card, 'empty');
          this.publish('empty');
          return;
        }
      }
      this.publish('sorting');
      try {
        const answer = await this.model.summarize(config, card.query, results);
        if (!this.active(ticket)) {
          return;
        }
        this.service.finishSearch(card, retry ? 'recovered' : 'success');
        this.retrySources = [];
        this.publish('result', answer.digest, answer.sources);
      } catch (_) {
        if (this.active(ticket)) {
          if (!retry) {
            this.service.finishSearch(card, 'digest');
          }
          this.retrySources = results;
          this.publish('digest');
        }
      }
    } catch (_) {
      if (this.active(ticket)) {
        this.publish('storage');
      }
    }
  }
}
