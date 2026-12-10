import { util } from '@kit.ArkTS';
import { asset } from '@kit.AssetStoreKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { ApiConfig, DEEPSEEK_BASE_URL, DEEPSEEK_MODEL, emptyApiConfig } from '../../models/ProviderConfig';
import { atomicWrite, readText } from './LocalFiles';

interface StoredConfig {
  version: string;
  chatBaseUrl: string;
  chatModel: string;
  chatHasKey: boolean;
  asrBaseUrl: string;
  asrModel: string;
  asrHasKey: boolean;
  ttsBaseUrl: string;
  ttsModel: string;
  ttsVoice: string;
  ttsHasKey: boolean;
  ttsProvider?: string;
}

export class ProviderSettingsStore {
  private readonly configFile: string;
  private configSaves: Promise<void> = Promise.resolve();

  constructor(configFile: string) {
    this.configFile = configFile;
  }

  async loadConfig(): Promise<ApiConfig> {
    const stored = this.readStoredConfig();
    if (!stored) {
      return emptyApiConfig();
    }
    const chatKey = stored.chatHasKey ? await this.readKey(stored.version, 'chat') : '';
    const asrKey = stored.asrHasKey ? await this.readKey(stored.version, 'asr') : '';
    const ttsKey = stored.ttsHasKey ? await this.readKey(stored.version, 'tts') : '';
    const defaultChat = !stored.chatBaseUrl && !stored.chatModel && !chatKey;
    return {
      chatBaseUrl: defaultChat ? DEEPSEEK_BASE_URL : stored.chatBaseUrl,
      chatModel: defaultChat ? DEEPSEEK_MODEL : stored.chatModel, chatKey,
      asrBaseUrl: stored.asrBaseUrl, asrModel: stored.asrModel, asrKey,
      ttsBaseUrl: stored.ttsBaseUrl, ttsModel: stored.ttsModel, ttsVoice: stored.ttsVoice, ttsKey,
      ttsProvider: stored.ttsProvider === 'volcengine' ? 'volcengine' : 'openai'
    };
  }

  saveConfig(config: ApiConfig): Promise<void> {
    const operation = this.configSaves.then((): Promise<void> => this.writeConfig(config));
    this.configSaves = operation.catch((): void => {});
    return operation;
  }

  private readStoredConfig(): StoredConfig | null {
    const raw = readText(this.configFile);
    return raw ? JSON.parse(raw) as StoredConfig : null;
  }

  private assetQuery(version: string, name: string): asset.AssetMap {
    const query: asset.AssetMap = new Map<asset.Tag, asset.Value>();
    query.set(asset.Tag.ALIAS, util.TextEncoder.create().encodeInto(`harmony-companion-${version}-${name}`));
    return query;
  }

  private async readKey(version: string, name: string): Promise<string> {
    const query = this.assetQuery(version, name);
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    try {
      const results = await asset.query(query);
      const secret = results.length ? results[0].get(asset.Tag.SECRET) : undefined;
      return secret instanceof Uint8Array ? util.TextDecoder.create('utf-8').decodeToString(secret) : '';
    } catch (error) {
      if ((error as BusinessError).code === 24000002) {
        return '';
      }
      throw new Error('无法读取安全存储，请解锁设备后再试。');
    }
  }

  private async storeKey(version: string, name: string, value: string): Promise<void> {
    if (!value) {
      return;
    }
    const data = this.assetQuery(version, name);
    data.set(asset.Tag.SECRET, util.TextEncoder.create().encodeInto(value));
    data.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER);
    await asset.add(data);
  }

  private async cleanupKey(version: string, name: string): Promise<void> {
    try {
      await asset.remove(this.assetQuery(version, name));
    } catch (_error) {
      // Never expose or log provider credentials during cleanup.
    }
  }

  private async writeConfig(config: ApiConfig): Promise<void> {
    const previous = this.readStoredConfig();
    const version = util.generateRandomUUID();
    const chatKey = config.chatKey.trim();
    const asrKey = config.asrKey.trim();
    const ttsKey = config.ttsKey.trim();
    const stored: StoredConfig = {
      version,
      chatBaseUrl: config.chatBaseUrl.trim(), chatModel: config.chatModel.trim(), chatHasKey: Boolean(chatKey),
      asrBaseUrl: config.asrBaseUrl.trim(), asrModel: config.asrModel.trim(), asrHasKey: Boolean(asrKey),
      ttsBaseUrl: config.ttsBaseUrl.trim(), ttsModel: config.ttsModel.trim(), ttsVoice: config.ttsVoice.trim(),
      ttsHasKey: Boolean(ttsKey),
      ttsProvider: config.ttsProvider === 'volcengine' ? 'volcengine' : 'openai'
    };
    try {
      await this.storeKey(version, 'chat', chatKey);
      await this.storeKey(version, 'asr', asrKey);
      await this.storeKey(version, 'tts', ttsKey);
      atomicWrite(this.configFile, JSON.stringify(stored));
    } catch (_error) {
      await this.cleanupKey(version, 'chat');
      await this.cleanupKey(version, 'asr');
      await this.cleanupKey(version, 'tts');
      throw new Error('接口设置未保存，请解锁设备后重试。');
    }
    if (previous) {
      if (previous.chatHasKey) {
        await this.cleanupKey(previous.version, 'chat');
      }
      if (previous.asrHasKey) {
        await this.cleanupKey(previous.version, 'asr');
      }
      if (previous.ttsHasKey) {
        await this.cleanupKey(previous.version, 'tts');
      }
    }
  }
}
