import { fileUri } from '@kit.CoreFileKit';

export function formatDate(value: number): string {
  const day = new Date(value);
  return `${day.getFullYear()}年${day.getMonth() + 1}月${day.getDate()}日`;
}

export function formatTime(value: number): string {
  const day = new Date(value);
  return `${day.getHours().toString().padStart(2, '0')}:${day.getMinutes().toString().padStart(2, '0')}`;
}

export function asPhotoUri(path: string): string {
  return path.startsWith('/') ? fileUri.getUriFromPath(path) : path;
}
