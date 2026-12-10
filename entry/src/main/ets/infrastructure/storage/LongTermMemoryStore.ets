import type { MemoryWriter } from '../../application/ConversationPorts';
import { util } from '@kit.ArkTS';
import { fileIo as fs } from '@kit.CoreFileKit';
import { Memory } from '../../models/CompanionModels';
import { atomicWrite, ensureDirectory, pathExists, readText } from './LocalFiles';
import { localDate } from './StorageDate';

interface MemoryRow {
  id: string;
  schemaVersion: number;
  vaultName: string;
  content: string;
  tags: string[];
  sourceSessionId: string | null;
  sourceId: string;
  createdAt: number;
  updatedAt: number;
  deletedAt: number | null;
}

export class LongTermMemoryStore implements MemoryWriter {
  private readonly root: string;
  private memories: Memory[] = [];

  constructor(root: string) {
    this.root = root;
  }

  init(): void {
    this.memories = this.readMemories();
  }

  getMemories(): Memory[] {
    return this.memories.slice();
  }

  async saveMemory(text: string, sourceId: string, sourceSessionId: string): Promise<void> {
    const note = text.trim();
    if (!note || this.memories.some((memory: Memory): boolean => memory.text === note && memory.sourceId === sourceId)) {
      return;
    }
    const now = new Date();
    const createdAt = now.getTime();
    const memory: Memory = { id: util.generateRandomUUID(), text: note, sourceId, createdAt };
    const row: MemoryRow = {
      id: memory.id, schemaVersion: 1, vaultName: '默认', content: note, tags: [],
      sourceId, sourceSessionId,
      createdAt, updatedAt: createdAt, deletedAt: null
    };
    const folder = `${this.root}/Memory`;
    ensureDirectory(folder);
    const shard = `${folder}/${localDate(now).substring(0, 7)}.jsonl`;
    const original = readText(shard).trimEnd();
    atomicWrite(shard, `${original ? `${original}\n` : ''}${JSON.stringify(row)}\n`);
    this.memories.unshift(memory);
  }

  private readMemories(): Memory[] {
    const folder = `${this.root}/Memory`;
    const rows: Map<string, MemoryRow> = new Map<string, MemoryRow>();
    if (!pathExists(folder)) {
      return [];
    }
    for (const name of fs.listFileSync(folder)) {
      if (!/^\d{4}-\d{2}\.jsonl$/.test(name)) {
        continue;
      }
      for (const line of readText(`${folder}/${name}`).split('\n')) {
        if (!line.trim()) {
          continue;
        }
        try {
          const row = JSON.parse(line) as MemoryRow;
          if (row.id && typeof row.content === 'string' && Number.isFinite(row.createdAt)) {
            const old = rows.get(row.id);
            if (!old || row.updatedAt >= old.updatedAt) {
              rows.set(row.id, row);
            }
          }
        } catch (_error) {
          // Keep the source file intact, and let other valid records remain available.
        }
      }
    }
    const result: Memory[] = [];
    rows.forEach((row: MemoryRow): void => {
      if (!row.deletedAt) {
        result.push({ id: row.id, text: row.content, sourceId: row.sourceId || '', createdAt: row.createdAt });
      }
    });
    return result.sort((left: Memory, right: Memory): number => right.createdAt - left.createdAt);
  }
}
