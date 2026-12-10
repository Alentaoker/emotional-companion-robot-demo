import { fileIo } from '@kit.CoreFileKit';

export const MAX_AUDIO_BYTES = 8 * 1024 * 1024;

export function closeFile(file: fileIo.File): void {
  try {
    fileIo.closeSync(file);
  } catch {
    // Cleanup may race with a system release.
  }
}

export function removeFile(path: string): void {
  try {
    fileIo.unlinkSync(path);
  } catch {
    // The app cache may already have been cleared.
  }
}
