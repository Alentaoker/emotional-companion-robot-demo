import { isPracticeReview, PracticeSession, PracticeTurn } from '../../models/PracticeModels';
import { atomicWrite, ensureDirectory, pathExists, readText } from './LocalFiles';

interface PracticeState {
  schemaVersion: number;
  records: PracticeSession[];
}

function validTurn(turn: PracticeTurn): boolean {
  return !!turn && typeof turn.user === 'string' && typeof turn.reply === 'string';
}

function validSession(record: PracticeSession): boolean {
  return !!record && typeof record.id === 'string' && record.id !== '' && typeof record.situation === 'string' &&
    typeof record.goal === 'string' && typeof record.partner === 'string' && typeof record.intensity === 'string' &&
    (record.status === 'active' || record.status === 'completed') && typeof record.draft === 'string' &&
    Array.isArray(record.turns) && record.turns.every(validTurn) &&
    (record.source === undefined || record.source === 'model') &&
    (record.review === undefined || isPracticeReview(record.review));
}

export class PracticeStore {
  private readonly root: string;
  private readonly file: string;
  private loaded: boolean = false;

  constructor(filesDir: string) {
    this.root = `${filesDir}/Library`;
    this.file = `${this.root}/practice.v1.json`;
  }

  load(): PracticeSession[] {
    this.loaded = false;
    const raw = readText(this.file);
    if (raw === '' && !pathExists(this.file)) {
      this.loaded = true;
      return [];
    }
    try {
      const state = JSON.parse(raw) as PracticeState;
      if (state && state.schemaVersion === 1 && Array.isArray(state.records) && state.records.every(validSession)) {
        this.loaded = true;
        return state.records;
      }
    } catch (_error) {
      // Leave unreadable records in place so that a later save cannot erase them.
    }
    throw new Error('无法读取练习记录，原文件已保留。');
  }

  save(records: PracticeSession[]): void {
    if (!this.loaded) {
      this.load();
    }
    if (!records.every(validSession)) {
      throw new Error('无法保存这次练习。');
    }
    ensureDirectory(this.root);
    const state: PracticeState = { schemaVersion: 1, records };
    atomicWrite(this.file, JSON.stringify(state));
  }
}
