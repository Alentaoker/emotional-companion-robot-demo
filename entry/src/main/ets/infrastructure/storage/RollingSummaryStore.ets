// SPDX-License-Identifier: AGPL-3.0-or-later
import { isRollingSummaryRecord } from '../../memory/RollingSummary';
import type { RollingSummaryRecord, SummaryStore } from '../../memory/RollingSummary';
import { atomicWrite, ensureDirectory, readText } from './LocalFiles';

export class RollingSummaryStore implements SummaryStore {
  private readonly directory: string;

  constructor(library: string) {
    this.directory = `${library}/ConversationSummaries`;
  }

  read(sessionId: string): RollingSummaryRecord | undefined {
    const data = readText(this.path(sessionId));
    if (!data || data.length > 8192) {
      return undefined;
    }
    try {
      const summary = JSON.parse(data) as RollingSummaryRecord;
      return isRollingSummaryRecord(summary) && summary.sessionId === sessionId ? summary : undefined;
    } catch (_error) {
      return undefined;
    }
  }

  save(summary: RollingSummaryRecord): void {
    if (!isRollingSummaryRecord(summary)) {
      throw new Error('会话摘要格式无效。');
    }
    const path = this.path(summary.sessionId);
    ensureDirectory(this.directory);
    atomicWrite(path, JSON.stringify(summary));
  }

  private path(sessionId: string): string {
    if (!/^[a-zA-Z0-9_-]{1,128}$/.test(sessionId)) {
      throw new Error('会话摘要标识无效。');
    }
    return `${this.directory}/${sessionId}.v1.json`;
  }
}
