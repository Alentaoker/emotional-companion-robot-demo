import type { MomentLookup } from '../../application/ConversationPorts';
import { util } from '@kit.ArkTS';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { Moment } from '../../models/CompanionModels';
import { atomicWrite, ensureDirectory, pathExists, readText, removeLocalFile } from './LocalFiles';
import { localDate, localTime } from './StorageDate';

function validPhotoName(name: string): boolean {
  return /^[A-Za-z0-9_\u3400-\u9fff.()-]+\.(jpg|jpeg|png|webp|heic|heif|gif|bmp)$/i.test(name) &&
    !name.includes('..');
}

function photoFileUri(folder: string, name: string): string {
  if (!validPhotoName(name)) {
    return '';
  }
  const path = `${folder}/attachment/${name}`;
  return pathExists(path) ? fileUri.getUriFromPath(path) : '';
}

function copyPickedPhoto(sourceUri: string, destination: string): void {
  const source = fs.openSync(sourceUri, fs.OpenMode.READ_ONLY);
  try {
    const target = fs.openSync(destination, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    try {
      fs.copyFileSync(source.fd, target.fd);
      fs.fsyncSync(target.fd);
    } finally {
      fs.closeSync(target);
    }
  } finally {
    fs.closeSync(source);
  }
}

export class JournalStore implements MomentLookup {
  private readonly root: string;
  private moments: Moment[] = [];

  constructor(root: string) {
    this.root = root;
  }

  init(): void {
    this.moments = this.readMoments();
  }

  getMoments(): Moment[] {
    return this.moments.slice();
  }

  getMoment(id: string): Moment | undefined {
    return this.moments.find((item: Moment) => item.id === id);
  }

  async addMoment(text: string, photoSourceUri: string): Promise<Moment> {
    const note = text.trim().replace(/\r\n/g, '\n');
    if (!note && !photoSourceUri) {
      throw new Error('先添加照片或写点什么。');
    }
    const now = new Date();
    const createdAt = now.getTime();
    const day = localDate(now);
    const folder = `${this.root}/Journals/${day.substring(0, 4)}/${day.substring(5, 7)}`;
    const journal = `${folder}/${day}.md`;
    const id = util.generateRandomUUID();
    ensureDirectory(folder);
    let photo = '';
    let photoPath = '';
    let copiedFile = '';
    try {
      if (photoSourceUri) {
        const suffix = photoSourceUri.split('?')[0].match(/\.(jpg|jpeg|png|webp|heic|heif|gif|bmp)$/i);
        photo = `${id}.${suffix ? suffix[1].toLowerCase() : 'jpg'}`;
        ensureDirectory(`${folder}/attachment`);
        copiedFile = `${folder}/attachment/${photo}`;
        copyPickedPhoto(photoSourceUri, copiedFile);
        photoPath = fileUri.getUriFromPath(copiedFile);
      }
      const original = readText(journal);
      const header = original || `---\nid: ${createdAt}\ndate: ${day}\ncreated_at: ${now.toISOString()}\n---\n`;
      const photoMarkdown = photo ? `\n\n![照片](attachment/${photo})` : '';
      const block = `##### ${localTime(now)}\n<!-- harmony-moment:${id}:${createdAt}:${photo} -->\n` +
        `${note}${photoMarkdown}\n<!-- /harmony-moment:${id} -->`;
      atomicWrite(journal, `${header.trimEnd()}\n\n${block}\n`);
    } catch (_error) {
      if (copiedFile) {
        removeLocalFile(copiedFile);
      }
      throw new Error('随记保存失败，请确认照片可以读取后重试。');
    }
    const moment: Moment = { id, text: note, photoPath, createdAt };
    this.moments.unshift(moment);
    return moment;
  }

  private readMoments(): Moment[] {
    const result: Moment[] = [];
    const journals = `${this.root}/Journals`;
    if (!pathExists(journals)) {
      return result;
    }
    for (const year of fs.listFileSync(journals)) {
      if (!/^\d{4}$/.test(year)) {
        continue;
      }
      const yearDir = `${journals}/${year}`;
      if (!fs.statSync(yearDir).isDirectory()) {
        continue;
      }
      for (const month of fs.listFileSync(yearDir)) {
        if (!/^\d{2}$/.test(month)) {
          continue;
        }
        const folder = `${yearDir}/${month}`;
        if (!fs.statSync(folder).isDirectory()) {
          continue;
        }
        for (const name of fs.listFileSync(folder)) {
          if (/^\d{4}-\d{2}-\d{2}\.md$/.test(name)) {
            this.readJournal(result, folder, name.substring(0, 10));
          }
        }
      }
    }
    return result.sort((left: Moment, right: Moment): number => right.createdAt - left.createdAt);
  }

  private readJournal(result: Moment[], folder: string, day: string): void {
    const raw = readText(`${folder}/${day}.md`).replace(/\r\n/g, '\n');
    const blocks = /^##### \d{2}:\d{2}\n<!-- harmony-moment:([a-z0-9-]+):(\d+):([a-z0-9.-]*) -->\n([\s\S]*?)\n<!-- \/harmony-moment:\1 -->$/gm;
    let match = blocks.exec(raw);
    while (match) {
      const content = match[4];
      const imageLink = `\n\n![照片](attachment/${match[3]})`;
      const text = match[3] && content.endsWith(imageLink) ? content.substring(0, content.length - imageLink.length) : content;
      const photoPath = photoFileUri(folder, match[3]);
      if (text.trim() || photoPath) {
        result.push({ id: match[1], text: text.trim(), photoPath, createdAt: Number(match[2]) });
      }
      match = blocks.exec(raw);
    }
    const legacy = raw.replace(blocks, '').replace(/^---\n[\s\S]*?\n---(?:\n|$)/, '').trim();
    if (legacy) {
      const image = legacy.match(/!\[[^\]]*\]\((?:\.\/)?attachment\/([^()\/]+)\)/);
      const photoPath = image ? photoFileUri(folder, image[1]) : '';
      const text = photoPath && image ? legacy.replace(image[0], '').trim() : legacy;
      if (text || photoPath) {
        const date = new Date(`${day}T00:00:00`).getTime();
        result.push({ id: `journal-${day}`, text, photoPath, createdAt: date });
      }
    }
  }
}
