import { util } from '@kit.ArkTS';
import { rcp } from '@kit.RemoteCommunicationKit';

export const CONNECT_TIMEOUT = 15000;
export const READ_TIMEOUT = 90000;

export function endpoint(baseUrl: string, route: string, serviceName: string): string {
  const base = baseUrl.trim().replace(/\/+$/, '');
  if (!/^https?:\/\/[^/\\\s?#@]+(?:\/[^\\\s?#]*)?$/.test(base)) {
    throw new Error(`请在设置中填写有效的${serviceName} API 地址。`);
  }
  if (base.startsWith('http://') && !/^http:\/\/(?:localhost|\[::1\]|127\.\d+\.\d+\.\d+|10\.\d+\.\d+\.\d+|192\.168\.\d+\.\d+|172\.(?:1[6-9]|2\d|3[01])\.\d+\.\d+)(?::\d+)?(?:\/|$)/.test(base)) {
    throw new Error('外部服务请使用 HTTPS。HTTP 适用于本机或内网调试。');
  }
  return base.endsWith(route) ? base : `${base}${route}`;
}

export function headers(key: string, contentType: string, accept: string): Record<string, string> {
  const result: Record<string, string> = { 'Content-Type': contentType, 'Accept': accept };
  if (key.trim()) {
    result['Authorization'] = `Bearer ${key.trim()}`;
  }
  return result;
}

export function assertSuccess(code: number, serviceName: string): void {
  if (code >= 200 && code < 300) {
    return;
  }
  if (code === 401 || code === 403) {
    throw new Error(`${serviceName} API 鉴权失败（${code}），请检查密钥和权限。`);
  }
  if (code === 402) {
    throw new Error(`${serviceName} API 余额不足（402）。`);
  }
  if (code === 404) {
    throw new Error(`${serviceName} API 地址或模型不可用（404）。`);
  }
  if (code === 429) {
    throw new Error(`${serviceName} API 请求受限（429），请检查服务配额。`);
  }
  if (code >= 300 && code < 400) {
    throw new Error(`${serviceName} API 地址发生跳转（${code}），请填写服务的实际地址。`);
  }
  if (code === 400 || code === 422) {
    throw new Error(`${serviceName} API 请求参数无效（${code}），请检查模型和接口配置。`);
  }
  throw new Error(`${serviceName} API 返回错误（${code}）。`);
}

export function requireModel(model: string, serviceName: string): string {
  const cleaned = model.trim();
  if (!cleaned) {
    throw new Error(`请在设置中填写${serviceName}模型。`);
  }
  return cleaned;
}

export function createDirectSession(url: string, events?: rcp.HttpEventsHandler): rcp.Session {
  const requestConfiguration: rcp.Configuration = {
    transfer: { autoRedirect: false, timeout: { connectMs: CONNECT_TIMEOUT, transferMs: READ_TIMEOUT } },
    proxy: url.startsWith('http://') ? 'no-proxy' : 'system'
  };
  if (events) {
    requestConfiguration.tracing = { httpEventsHandler: events };
  }
  return rcp.createSession({ requestConfiguration });
}

export function decodeText(body: ArrayBuffer): string {
  return util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(body)).trim();
}

export function closeSession(session: rcp.Session): void {
  try {
    session.close();
  } catch {
    // A cancelled session may already be closed.
  }
}
