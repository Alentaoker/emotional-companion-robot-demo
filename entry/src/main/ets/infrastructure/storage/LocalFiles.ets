import { util } from '@kit.ArkTS';
import { fileIo as fs } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';

export function pathExists(path: string): boolean {
  try {
    return fs.accessSync(path);
  } catch (error) {
    if ((error as BusinessError).code === 13900002) {
      return false;
    }
    throw new Error('无法读取手机存储。');
  }
}

export function ensureDirectory(path: string): void {
  if (!pathExists(path)) {
    fs.mkdirSync(path, true);
  }
}

export function readText(path: string): string {
  return pathExists(path) ? fs.readTextSync(path) : '';
}

export function removeLocalFile(path: string): void {
  try {
    if (pathExists(path)) {
      fs.unlinkSync(path);
    }
  } catch (_error) {
    // Cleanup is best effort. Never remove the committed destination.
  }
}

export function atomicWrite(path: string, text: string): void {
  const temp = `${path}.${util.generateRandomUUID()}.tmp`;
  try {
    const file = fs.openSync(temp, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    try {
      const expectedBytes = util.TextEncoder.create().encodeInto(text).byteLength;
      if (fs.writeSync(file.fd, text) !== expectedBytes) {
        throw new Error('存储空间不足，内容没有保存。');
      }
      fs.fsyncSync(file.fd);
    } finally {
      fs.closeSync(file);
    }
    fs.renameSync(temp, path);
  } catch (_error) {
    removeLocalFile(temp);
    throw new Error('写入手机存储失败，请检查存储空间后重试。');
  }
}
