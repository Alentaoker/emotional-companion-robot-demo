import { util } from '@kit.ArkTS';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';

const MAX_SIDE = 1024;
const MAX_JPEG_BYTES = 512 * 1024;
const UNREADABLE_PHOTO = '这张照片无法发送，请换一张照片。';

export function recallPhotoExists(uri: string): boolean {
  if (!uri) {
    return false;
  }
  try {
    const path = uri.startsWith('file://') ? new fileUri.FileUri(uri).path : uri;
    return path.startsWith('/') && fileIo.accessSync(path);
  } catch (_error) {
    return false;
  }
}

async function correctOrientation(source: image.ImageSource, thumbnail: image.PixelMap): Promise<void> {
  const orientation = await source.getImageProperty(image.PropertyKey.ORIENTATION).catch(() => '');
  switch (orientation) {
    case '2':
    case 'Top-right':
      await thumbnail.flip(true, false);
      break;
    case '3':
    case 'Bottom-right':
      await thumbnail.rotate(180);
      break;
    case '4':
    case 'Bottom-left':
      await thumbnail.flip(false, true);
      break;
    case '5':
    case 'Left-top':
      await thumbnail.flip(true, false);
      await thumbnail.rotate(270);
      break;
    case '6':
    case 'Right-top':
      await thumbnail.rotate(90);
      break;
    case '7':
    case 'Right-bottom':
      await thumbnail.flip(true, false);
      await thumbnail.rotate(90);
      break;
    case '8':
    case 'Left-bottom':
      await thumbnail.rotate(270);
      break;
  }
}

async function encodeThumbnail(thumbnail: image.PixelMap): Promise<string> {
  const packer = image.createImagePacker();
  try {
    const options: image.PackingOption = {
      format: 'image/jpeg',
      quality: 82,
      bufferSize: 4 * 1024 * 1024,
      desiredDynamicRange: image.PackingDynamicRange.SDR,
      needsPackProperties: false
    };
    let jpeg = await packer.packToData(thumbnail, options);
    if (jpeg.byteLength > MAX_JPEG_BYTES) {
      options.quality = 60;
      jpeg = await packer.packToData(thumbnail, options);
    }
    if (jpeg.byteLength === 0 || jpeg.byteLength > MAX_JPEG_BYTES) {
      throw new Error(UNREADABLE_PHOTO);
    }
    const base64 = await new util.Base64Helper().encodeToString(new Uint8Array(jpeg));
    return `data:image/jpeg;base64,${base64}`;
  } finally {
    await packer.release();
  }
}

async function readPhotoJpeg(source: image.ImageSource): Promise<string> {
  const size = (await source.getImageInfo(0)).size;
  if (size.width < 1 || size.height < 1) {
    throw new Error(UNREADABLE_PHOTO);
  }
  const ratio = Math.min(1, MAX_SIDE / Math.max(size.width, size.height));
  const thumbnail = await source.createPixelMap({
    index: 0,
    editable: true,
    desiredSize: {
      width: Math.max(1, Math.round(size.width * ratio)),
      height: Math.max(1, Math.round(size.height * ratio))
    },
    desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
    desiredDynamicRange: image.DecodingDynamicRange.SDR
  });
  try {
    await correctOrientation(source, thumbnail);
    return await encodeThumbnail(thumbnail);
  } finally {
    await thumbnail.release();
  }
}

export async function readRecallPhoto(uri: string): Promise<string> {
  if (!uri.startsWith('file://') && !uri.startsWith('/')) {
    throw new Error(UNREADABLE_PHOTO);
  }
  try {
    const file = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
    try {
      const source = image.createImageSource(file.fd);
      try {
        return await readPhotoJpeg(source);
      } finally {
        await source.release();
      }
    } finally {
      await fileIo.close(file);
    }
  } catch (_error) {
    throw new Error(UNREADABLE_PHOTO);
  }
}
