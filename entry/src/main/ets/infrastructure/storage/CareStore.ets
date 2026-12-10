import { CareHistory, CareState } from '../../models/CareModels';
import { validPreferences } from '../../memory/CareTopics';
import { atomicWrite, readText } from './LocalFiles';

function validHistory(row: CareHistory): boolean {
  return !!row && typeof row.id === 'string' && typeof row.shownDay === 'string' && Number.isFinite(row.until) &&
    Number.isInteger(row.declines) && row.declines >= 0 && typeof row.disabled === 'boolean' &&
    typeof row.completed === 'boolean' && typeof row.query === 'string' && row.query.length <= 60;
}

export class CareStore {
  private readonly path: string;

  constructor(library: string) {
    this.path = library + '/care.v1.json';
  }

  load(): CareState {
    const raw = readText(this.path);
    if (!raw) {
      return new CareState();
    }
    const value = JSON.parse(raw) as CareState;
    if (!value || value.version !== 1 || !validPreferences(value.prefs) || typeof value.day !== 'string' ||
      !Number.isInteger(value.localCount) || value.localCount < 0 || !Number.isInteger(value.searches) ||
      value.searches < 0 || !Array.isArray(value.greeted) || !Array.isArray(value.history) ||
      typeof value.anniversaryShown !== 'boolean' || typeof value.quotaBlocked !== 'boolean' ||
      typeof value.notedSearch !== 'boolean' || !value.history.every(validHistory)) {
      throw new Error('关怀设置无法读取，已保留原文件。');
    }
    return value;
  }

  save(value: CareState): void {
    atomicWrite(this.path, JSON.stringify(value));
  }
}
