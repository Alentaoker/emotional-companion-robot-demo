import { common } from '@kit.AbilityKit';
import { KeyboardAvoidMode } from '@kit.ArkUI';
import { CompanionServices } from '../application/CompanionServices';
import { ChatDraft, errorText } from '../application/ConversationService';
import { pickJournalPhoto } from '../infrastructure/media/PhotoPicker';
import { Message, Moment, Partner, Session } from '../models/CompanionModels';
import { ApiConfig, DEEPSEEK_BASE_URL, DEEPSEEK_MODEL, emptyApiConfig, isOfficialDeepSeek } from '../models/ProviderConfig';
import { ChatScreen } from '../ui/ChatScreen';
import { JournalScreen, RecallScreen, SharedMemorySheet } from '../ui/MemoryScreens';
import { PartnerAvatar, PartnerDrawer } from '../ui/PartnerDrawer';
import { PracticeScreen } from '../ui/PracticeScreen';
import { PAPER, WHITE, INK, MOSS, SAGE, MUTED, LINE, NOTE } from '../ui/Theme';

const VOLC_TTS_RESOURCE: string = 'seed-tts-2.0';
const VOLC_TTS_VOICE: string = 'zh_female_vv_uranus_bigtts';

@Extend(Button)
function filledAction() {
  .fontColor('#FFFFFF').fontWeight(FontWeight.Medium).fontSize(15).backgroundColor(MOSS).height(46)
}

@Entry
@Component
struct Index {
  @State private tab: number = 0;
  @State private panel: string = '';
  @State private practiceVisible: boolean = false;
  @State private practiceBackRequest: number = 0;
  @State private partners: Partner[] = [];
  @State private sessions: Session[] = [];
  @State private messages: Message[] = [];
  @State private moments: Moment[] = [];
  @State private partnerId: string = '';
  @State private sessionId: string = '';
  @State private ready: boolean = false;
  @State private notice: string = '';
  @State private draft: string = '';
  @State private replying: boolean = false;
  @State private replyText: string = '';
  @State private canRetry: boolean = false;
  @State private readingMessage: string = '';
  @State private sessionSearch: string = '';
  @State private partnerEditId: string = '';
  @State private partnerName: string = '';
  @State private partnerPrompt: string = '';
  @State private settingsTab: number = 0;
  @State private chatBaseUrl: string = '';
  @State private chatKey: string = '';
  @State private chatModel: string = '';
  @State private asrBaseUrl: string = '';
  @State private asrKey: string = '';
  @State private asrModel: string = '';
  @State private ttsProvider: string = 'openai';
  @State private ttsBaseUrl: string = '';
  @State private ttsKey: string = '';
  @State private ttsModel: string = '';
  @State private ttsVoice: string = '';
  @State private settingsBusy: boolean = false;
  @State private testingProvider: boolean = false;
  @State private settingsResult: string = '';
  @State private recording: boolean = false;
  @State private speechBusy: boolean = false;
  @State private noteText: string = '';
  @State private notePhoto: string = '';
  @State private noteSaving: boolean = false;
  @State private recallItems: Moment[] = [];
  @State private attachedRecallId: string = '';
  @State private sharedMemoryPreview: string = '';
  @State private attachedSharedMemory: string = '';
  private app: CompanionServices | undefined = undefined;
  private config: ApiConfig = emptyApiConfig();
  private chatScroll: Scroller = new Scroller();
  private replyCancelled: boolean = false;

  aboutToAppear(): void {
    this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
    void this.initialize();
  }

  aboutToDisappear(): void {
    this.replyCancelled = true;
    this.app?.chat.cancelReply();
    this.app?.recognition.cancelRecording();
    this.app?.speech.stopSpeaking();
  }

  onBackPress(): boolean {
    if (this.practiceVisible) {
      this.practiceBackRequest += 1;
      return true;
    }
    if (this.panel !== '') {
      this.closePanel();
      return true;
    }
    if (this.tab !== 0) {
      this.selectTab(0);
      return true;
    }
    return false;
  }

  private async initialize(): Promise<void> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const app = new CompanionServices(context);
    this.app = app;
    try {
      app.loadLocalData();
      this.partners = app.conversations.getPartners();
      this.moments = app.journals.getMoments();
      if (this.partners.length > 0) {
        this.partnerId = this.partners[0].id;
        this.refreshSessions();
      }
      this.ready = true;
    } catch (_error) {
      this.feedback('打开本地资料失败，请重启应用。');
      return;
    }
    try {
      this.config = await app.settings.loadConfig();
    } catch (_error) {
      this.feedback('暂时无法读取接口设置，可以先使用本地随记和回忆。');
    }
  }

  private feedback(message: string): void {
    this.notice = message;
    try {
      this.getUIContext().getPromptAction().showToast({ message, duration: 2400 });
    } catch (error) {
      // The status line remains visible before the window can show a toast.
    }
  }

  private partnerTitle(): string {
    const partner = this.partners.find((item: Partner) => item.id === this.partnerId);
    return partner ? partner.name : '小禾';
  }

  private sessionList(): Session[] {
    const search = this.sessionSearch.trim().toLowerCase();
    if (search === '') {
      return this.sessions;
    }
    return this.sessions.filter((item: Session) => {
      if (item.title.toLowerCase().includes(search) || !this.app) {
        return item.title.toLowerCase().includes(search);
      }
      return this.app.conversations.getMessages(item.id).some((message: Message) => message.content.toLowerCase().includes(search));
    });
  }

  private refreshSessions(preferredId: string = ''): void {
    if (!this.app) {
      return;
    }
    this.sessions = this.app.conversations.getSessions(this.partnerId);
    const preferred = this.sessions.find((item: Session) => item.id === preferredId);
    this.sessionId = preferred ? preferred.id : (this.sessions.length > 0 ? this.sessions[0].id : '');
    this.messages = this.sessionId !== '' ? this.app.conversations.getMessages(this.sessionId) : [];
    this.scrollToLatest();
  }

  private scrollToLatest(): void {
    if (this.tab === 0) {
      setTimeout(() => {
        this.chatScroll.scrollEdge(Edge.Bottom);
      }, 45);
    }
  }

  private selectTab(next: number): void {
    const previous = this.tab;
    this.tab = next;
    this.closePanel();
    this.notice = '';
    if (next === 0) {
      this.scrollToLatest();
    } else if (next === 2 && previous !== 2) {
      this.nextRecall();
    }
  }

  private closePanel(): void {
    if (this.isVoicePanel() && (this.recording || this.speechBusy)) {
      this.app?.recognition.cancelRecording();
      this.recording = false;
    }
    if (this.panel === 'settings' && this.testingProvider && this.settingsTab === 2) {
      this.app?.speech.stopSpeaking();
    }
    this.panel = '';
  }

  private choosePartner(id: string): void {
    if (this.replying) {
      this.feedback('等回复结束或点暂停后再切换伙伴。');
      return;
    }
    this.partnerId = id;
    this.sessionSearch = '';
    this.canRetry = false;
    this.draft = '';
    this.attachedRecallId = '';
    this.attachedSharedMemory = '';
    this.refreshSessions();
  }

  private chooseSession(id: string): void {
    if (this.replying) {
      this.feedback('等回复结束或点暂停后再切换会话。');
      return;
    }
    this.canRetry = false;
    this.draft = '';
    this.attachedRecallId = '';
    this.attachedSharedMemory = '';
    this.refreshSessions(id);
    this.selectTab(0);
  }

  private async newSession(): Promise<void> {
    if (!this.app || !this.ready || this.replying) {
      return;
    }
    try {
      const session = await this.app.conversations.addSession(this.partnerId);
      this.chooseSession(session.id);
    } catch (error) {
      this.feedback('新对话创建失败。');
    }
  }

  private openPartnerEditor(id: string): void {
    const partner = this.partners.find((item: Partner) => item.id === id);
    this.partnerEditId = partner ? partner.id : '';
    this.partnerName = partner ? partner.name : '';
    this.partnerPrompt = partner ? partner.prompt : '';
    this.panel = 'partner';
  }

  private async savePartner(): Promise<void> {
    if (!this.app || this.partnerName.trim() === '' || this.replying) {
      return;
    }
    try {
      const partner = await this.app.conversations.savePartner(this.partnerEditId, this.partnerName.trim(), this.partnerPrompt.trim());
      this.partners = this.app.conversations.getPartners();
      this.choosePartner(partner.id);
      this.panel = 'drawer';
      this.feedback('已保存伙伴');
    } catch (error) {
      this.feedback('伙伴保存失败。');
    }
  }

  private async remember(message: Message): Promise<void> {
    if (!this.app) {
      return;
    }
    try {
      const saved = await this.app.chat.remember(message);
      this.feedback(saved ? '已记住这条消息' : '写下一件想让伙伴记住的事。');
    } catch (_error) {
      this.feedback('这条消息没能记住，请重试。');
    }
  }

  private async sendChat(): Promise<void> {
    const app = this.app;
    if (!app || !this.ready || this.replying || !this.hasChatInput()) {
      return;
    }
    try {
      app.chat.validateRecall(this.config, this.attachedRecallId);
    } catch (error) {
      this.feedback(errorText(error as Error, '当前模型无法接收照片。'));
      return;
    }
    this.replying = true;
    this.replyCancelled = false;
    this.notice = '';
    this.canRetry = false;
    const draft: ChatDraft = {
      sessionId: this.sessionId, partnerId: this.partnerId, text: this.draft.trim(),
      recallMomentId: this.attachedRecallId, sharedMemory: this.attachedSharedMemory
    };
    try {
      const sent = await app.chat.saveDraft(draft);
      this.draft = '';
      this.attachedRecallId = '';
      this.attachedSharedMemory = '';
      this.refreshSessions(sent.sessionId);
      if (await app.chat.rememberRequestedFact(draft.text, sent)) {
        this.feedback('已保存到本机记忆');
      }
      await this.generateReply(sent);
    } catch (error) {
      this.feedback(errorText(error as Error, '消息未能保存，请重试。'));
    } finally {
      this.replying = false;
      this.replyText = '';
    }
  }

  private hasChatInput(): boolean {
    return this.draft.trim() !== '' || this.attachedRecallId !== '' || this.attachedSharedMemory !== '';
  }

  private async generateReply(sent: Message): Promise<void> {
    if (!this.app || this.sessionId === '') {
      return;
    }
    this.replyText = '';
    const partner = this.partners.find((item: Partner) => item.id === this.partnerId);
    const result = await this.app.chat.reply(sent, this.config, this.partnerId, partner, (delta: string) => {
      this.replyText += delta;
      this.scrollToLatest();
    }, (): boolean => this.replyCancelled);
    this.canRetry = result.canRetry;
    if (result.saved) {
      this.replyText = '';
      this.refreshSessions(sent.sessionId);
    }
    if (result.notice !== '') {
      this.feedback(result.notice);
    }
  }

  private async retryChat(): Promise<void> {
    if (this.replying || !this.canRetry || this.messages.length === 0) {
      return;
    }
    this.replying = true;
    this.replyCancelled = false;
    this.canRetry = false;
    this.notice = '';
    try {
      await this.generateReply(this.messages[this.messages.length - 1]);
    } finally {
      this.replying = false;
      this.replyText = '';
    }
  }

  private async readMessage(item: Message): Promise<void> {
    const volc = this.config.ttsProvider === 'volcengine';
    const missingEndpoint = volc ? this.config.ttsKey === '' : this.config.ttsBaseUrl === '';
    if (!this.app || missingEndpoint || this.config.ttsModel === '' || this.config.ttsVoice === '') {
      this.feedback(volc ? '请先填写豆包语音 API Key、资源 ID 和音色 ID。' : '请先在设置里填写朗读 API、模型和音色。');
      return;
    }
    if (this.readingMessage !== '') {
      const current = this.readingMessage;
      this.readingMessage = '';
      await this.app.speech.stopSpeaking();
      if (current === item.id) {
        return;
      }
    }
    this.readingMessage = item.id;
    try {
      await this.app.speech.speak(this.config, item.content);
    } catch (error) {
      if (this.readingMessage === item.id) {
        this.feedback(errorText(error as Error, '这条回复暂时无法朗读。'));
      }
    } finally {
      if (this.readingMessage === item.id) {
        this.readingMessage = '';
      }
    }
  }

  private openSettings(): void {
    this.settingsResult = '';
    this.chatBaseUrl = this.config.chatBaseUrl;
    this.chatKey = this.config.chatKey;
    this.chatModel = this.config.chatModel;
    this.asrBaseUrl = this.config.asrBaseUrl;
    this.asrKey = this.config.asrKey;
    this.asrModel = this.config.asrModel;
    this.loadTtsFields(this.savedTtsProvider());
    this.settingsTab = 0;
    this.panel = 'settings';
  }

  private savedTtsProvider(): string {
    return this.config.ttsProvider === 'volcengine' ? 'volcengine' : 'openai';
  }

  private loadTtsFields(provider: string): void {
    const volc = provider === 'volcengine';
    const sameProvider = this.savedTtsProvider() === provider;
    this.ttsProvider = provider;
    this.ttsBaseUrl = sameProvider ? this.config.ttsBaseUrl : '';
    this.ttsKey = sameProvider ? this.config.ttsKey : '';
    this.ttsModel = (sameProvider ? this.config.ttsModel : '') || (volc ? VOLC_TTS_RESOURCE : '');
    this.ttsVoice = (sameProvider ? this.config.ttsVoice : '') || (volc ? VOLC_TTS_VOICE : '');
  }

  private urlValid(url: string): boolean {
    return url === '' || /^https?:\/\/[^\s/]+/i.test(url);
  }

  private applyDeepSeekPreset(): void {
    if (!isOfficialDeepSeek(this.chatBaseUrl)) {
      this.chatKey = '';
    }
    this.chatBaseUrl = DEEPSEEK_BASE_URL;
    this.chatModel = DEEPSEEK_MODEL;
  }

  private editedConfig(): ApiConfig {
    const volc = this.ttsProvider === 'volcengine';
    return {
      chatBaseUrl: this.chatBaseUrl.trim(), chatKey: this.chatKey.trim(), chatModel: this.chatModel.trim(),
      asrBaseUrl: this.asrBaseUrl.trim(), asrKey: this.asrKey.trim(), asrModel: this.asrModel.trim(),
      ttsBaseUrl: this.ttsBaseUrl.trim(), ttsKey: this.ttsKey.trim(),
      ttsModel: this.ttsModel.trim() || (volc ? VOLC_TTS_RESOURCE : ''),
      ttsVoice: this.ttsVoice.trim() || (volc ? VOLC_TTS_VOICE : ''),
      ttsProvider: this.ttsProvider
    };
  }

  private async testEditedProvider(): Promise<void> {
    if (!this.app || this.testingProvider || this.replying || this.settingsTab === 1) {
      return;
    }
    const isChat = this.settingsTab === 0;
    const config = this.editedConfig();
    this.settingsResult = '';
    if (isChat && (!config.chatBaseUrl || !config.chatModel || (isOfficialDeepSeek(config.chatBaseUrl) && !config.chatKey))) {
      this.settingsResult = '请先填写对话地址、模型和 API Key。';
      return;
    }
    this.testingProvider = true;
    try {
      if (isChat) {
        await this.app.chat.testChat(config);
      } else {
        await this.app.speech.speak(config, '你好，我是随伴。');
      }
      if (this.panel === 'settings') {
        this.settingsResult = isChat ? '对话连接成功' : '朗读试听完成';
      }
    } catch (error) {
      if (this.panel === 'settings') {
        this.settingsResult = errorText(error as Error, isChat ? '对话连接失败。' : '朗读试听失败。');
      }
    } finally {
      this.testingProvider = false;
    }
  }

  private async saveSettings(): Promise<void> {
    if (!this.app || this.settingsBusy || this.testingProvider) {
      return;
    }
    const config = this.editedConfig();
    if (!this.urlValid(config.chatBaseUrl) || !this.urlValid(config.asrBaseUrl) || !this.urlValid(config.ttsBaseUrl)) {
      this.feedback('API 地址需填写完整的 HTTPS 或 HTTP 地址。');
      return;
    }
    this.settingsBusy = true;
    try {
      await this.app.settings.saveConfig(config);
      this.config = config;
      this.panel = '';
      this.feedback('已保存接口设置');
    } catch (error) {
      this.feedback('设置保存失败，请重试。');
    } finally {
      this.settingsBusy = false;
    }
  }

  private openCapture(): void {
    this.notePhoto = '';
    this.noteText = '';
    this.panel = 'capture';
  }

  private isVoicePanel(): boolean {
    return this.panel === 'voice' || this.panel === 'chat-voice';
  }

  private openChatVoice(): void {
    if (!this.ready || this.speechBusy) {
      return;
    }
    this.notePhoto = '';
    this.noteText = '';
    this.panel = 'chat-voice';
  }

  private async choosePhoto(): Promise<void> {
    try {
      const photoUri = await pickJournalPhoto();
      if (photoUri !== '') {
        this.notePhoto = photoUri;
        this.panel = 'moment';
      }
    } catch (_error) {
      this.feedback('未能打开照片选择器。');
    }
  }

  private async toggleRecording(): Promise<void> {
    const recognition = this.app?.recognition;
    if (!recognition || this.speechBusy) {
      return;
    }
    if (this.config.asrBaseUrl === '' || this.config.asrModel === '') {
      this.feedback('请先在设置里填写语音转文字 API 和模型。');
      return;
    }
    this.speechBusy = true;
    try {
      if (this.recording) {
        this.recording = false;
        const result = (await recognition.stopAndTranscribe(this.config)).trim();
        if (this.isVoicePanel() && result !== '') {
          this.noteText = result;
        } else if (this.isVoicePanel()) {
          this.feedback('没识别到文字，可以再说一次。');
        }
      } else {
        await recognition.startRecording();
        if (this.isVoicePanel()) {
          this.recording = true;
        } else {
          recognition.cancelRecording();
        }
      }
    } catch (error) {
      this.recording = false;
      recognition.cancelRecording();
      if (this.isVoicePanel()) {
        this.feedback(errorText(error as Error, '语音转写失败，请重试。'));
      }
    } finally {
      this.speechBusy = false;
    }
  }

  private async saveMoment(): Promise<void> {
    if (!this.app || this.noteSaving || this.recording || this.speechBusy ||
      (this.notePhoto === '' && this.noteText.trim() === '')) {
      return;
    }
    if (this.panel === 'chat-voice') {
      const text = this.noteText.trim();
      this.draft = this.draft.trim() ? `${this.draft.trim()}\n${text}` : text;
      this.noteText = '';
      this.panel = '';
      return;
    }
    this.noteSaving = true;
    try {
      await this.app.journals.addMoment(this.noteText.trim(), this.notePhoto);
      this.moments = this.app.journals.getMoments();
      this.noteText = '';
      this.notePhoto = '';
      this.panel = '';
      this.feedback('已保存随记');
    } catch (error) {
      this.feedback(errorText(error as Error, '随记保存失败。'));
    } finally {
      this.noteSaving = false;
    }
  }

  private nextRecall(): void {
    const selected = this.app?.memory.recommendRecall(this.partnerId, this.sessionId);
    this.recallItems = selected ? [selected] : [];
  }

  private chatAbout(item: Moment): void {
    this.attachedSharedMemory = '';
    this.attachedRecallId = item.id;
    this.selectTab(0);
  }

  private openSharedMemory(): void {
    this.sharedMemoryPreview = this.app?.memory.buildSharedMemory() ?? '';
    this.panel = 'shared-memory';
  }

  private attachSharedMemory(): void {
    if (this.sharedMemoryPreview !== '') {
      this.attachedRecallId = '';
      this.attachedSharedMemory = this.sharedMemoryPreview;
      this.selectTab(0);
    }
  }

  @Builder
  disc(diameter: number, cool: boolean = false) {
    PartnerAvatar({ diameter, cool })
  }

  @Builder
  topButton(label: string, id: string, action: () => void) {
    Button({ type: ButtonType.Circle }) {
      Image(label === '≡' ? $r('app.media.icon_menu') : label === '···' ? $r('app.media.icon_more') :
        label === '＋' ? $r('app.media.icon_plus_light') : $r('app.media.icon_close'))
        .width(label === '＋' ? 22 : 20).height(label === '＋' ? 22 : 20).objectFit(ImageFit.Contain)
    }.id(id).width(44).height(44)
      .accessibilityText(label === '≡' ? '打开伙伴侧栏' : label === '···' ? '设置' : label === '＋' ? '添加随记' : '关闭')
      .backgroundColor(label === '＋' ? MOSS : Color.Transparent)
      .onClick(action);
  }

  @Builder
  header() {
    if (this.tab === 0) {
      Row() {
        this.topButton('≡', 'drawer-open', () => { this.panel = 'drawer'; })
        Row({ space: 8 }) {
          this.disc(35, this.partnerId !== '' && this.partnerId !== 'he')
          Text(this.partnerTitle()).fontSize(17).lineHeight(25).fontColor(INK).fontWeight(FontWeight.Medium)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.layoutWeight(1).justifyContent(FlexAlign.Center)
        this.topButton('···', 'settings-open', () => { this.openSettings(); })
      }.height(68).padding({ left: 14, right: 14 }).width('100%')
    } else {
      Row() {
        Text(this.tab === 1 ? '随记' : '回忆').fontSize(27).fontColor(INK).fontWeight(FontWeight.Medium).layoutWeight(1)
        if (this.tab === 1) {
          this.topButton('＋', 'moment-add', () => { this.openCapture(); })
          } else {
            Button('共同回忆', { type: ButtonType.Capsule }).id('shared-memory-open')
              .height(40).fontSize(13).fontColor(MOSS).backgroundColor(NOTE)
              .enabled(this.ready).onClick(() => { this.openSharedMemory(); })
        }
      }.height(70).padding({ left: 24, right: 24 }).width('100%')
    }
  }

  @Builder
  tabItem(label: string, icon: Resource, selectedIcon: Resource, index: number, id: string) {
    Column({ space: 4 }) {
      Stack() {
        Image(this.tab === index ? selectedIcon : icon).width(20).height(20).objectFit(ImageFit.Contain)
      }.width(52).height(29).backgroundColor(this.tab === index ? SAGE : Color.Transparent).borderRadius(15)
      Text(label).fontSize(11).lineHeight(16).fontColor(this.tab === index ? MOSS : MUTED)
    }.id(id).height(63).layoutWeight(1).justifyContent(FlexAlign.Center)
      .onClick(() => { this.selectTab(index); })
  }

  @Builder
  tabs() {
    Column() {
      Divider().color(LINE)
      Row() {
        this.tabItem('陪伴', $r('app.media.icon_chat'), $r('app.media.icon_chat_active'), 0, 'tab-chat')
        this.tabItem('随记', $r('app.media.icon_edit'), $r('app.media.icon_edit_active'), 1, 'tab-journal')
        this.tabItem('回忆', $r('app.media.icon_photo'), $r('app.media.icon_photo'), 2, 'tab-recall')
      }.width('100%').padding({ top: 3 })
    }.width('100%').backgroundColor(PAPER)
  }

  @Builder
  panelTitle(label: string, close: () => void) {
    Row() {
      Text(label).fontSize(23).fontColor(INK).fontWeight(FontWeight.Medium).layoutWeight(1)
      this.topButton('×', 'panel-close', close)
    }.width('100%')
  }

  @Builder
  field(label: string, hint: string, value: string, id: string, change: (text: string) => void, password: boolean) {
    Column({ space: 5 }) {
      Text(label).fontColor(MUTED).fontSize(13).padding({ left: 3 })
      TextInput({ text: value, placeholder: hint }).id(id).type(password ? InputType.Password : InputType.Normal)
        .backgroundColor(NOTE).fontColor(INK).fontSize(15).height(43).onChange(change)
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  settingsChoice(label: string, target: number, id: string) {
    Text(label).id(id).fontColor(this.settingsTab === target ? INK : MUTED).height(39).fontSize(13).layoutWeight(1)
      .textAlign(TextAlign.Center).backgroundColor(this.settingsTab === target ? SAGE : Color.Transparent).borderRadius(12)
      .onClick(() => {
        if (!this.testingProvider) {
          this.settingsResult = '';
          this.settingsTab = target;
        }
      })
  }

  @Builder
  ttsProviderChoice(label: string, provider: string, id: string) {
    Text(label).id(id).fontColor(this.ttsProvider === provider ? INK : MUTED).height(39).fontSize(14)
      .layoutWeight(1).textAlign(TextAlign.Center)
      .backgroundColor(this.ttsProvider === provider ? SAGE : NOTE).borderRadius(12)
      .onClick(() => {
        if (!this.testingProvider && this.ttsProvider !== provider) {
          this.settingsResult = '';
          this.loadTtsFields(provider);
        }
      })
  }

  @Builder
  settings() {
    Column({ space: 12 }) {
      this.panelTitle('设置', () => { this.closePanel(); })
      Row({ space: 6 }) {
        this.settingsChoice('对话', 0, 'settings-chat')
        this.settingsChoice('语音转文字', 1, 'settings-asr')
        this.settingsChoice('朗读', 2, 'settings-tts')
      }.width('100%')
      Scroll() {
        Column({ space: 13 }) {
          if (this.settingsTab === 0) {
            Button('用 DeepSeek', { type: ButtonType.Capsule }).id('chat-preset-deepseek')
              .height(34).fontSize(13).fontColor(MOSS).backgroundColor(SAGE)
              .onClick(() => { this.applyDeepSeekPreset(); })
            this.field('API 地址', 'https://…/v1', this.chatBaseUrl, 'api-chat-base', (value: string) => { this.chatBaseUrl = value; }, false)
            this.field('API Key', '服务凭据', this.chatKey, 'api-chat-key', (value: string) => { this.chatKey = value; }, true)
            this.field('模型', '填写服务商提供的模型名', this.chatModel, 'api-chat-model', (value: string) => { this.chatModel = value; }, false)
          } else if (this.settingsTab === 1) {
            this.field('API 地址', 'https://…/v1', this.asrBaseUrl, 'api-asr-base', (value: string) => { this.asrBaseUrl = value; }, false)
            this.field('API Key', '服务凭据', this.asrKey, 'api-asr-key', (value: string) => { this.asrKey = value; }, true)
            this.field('转写模型', '填写服务商提供的模型名', this.asrModel, 'api-asr-model', (value: string) => { this.asrModel = value; }, false)
          } else {
            Row({ space: 6 }) {
              this.ttsProviderChoice('OpenAI 兼容', 'openai', 'tts-provider-openai')
              this.ttsProviderChoice('火山引擎', 'volcengine', 'tts-provider-volc')
            }.width('100%')
            if (this.ttsProvider === 'volcengine') {
              this.field('API 地址（可选）', '留空使用豆包语音官方地址', this.ttsBaseUrl, 'api-tts-base', (value: string) => { this.ttsBaseUrl = value; }, false)
              this.field('豆包语音 API Key', '填写火山引擎的 API Key', this.ttsKey, 'api-tts-key', (value: string) => { this.ttsKey = value; }, true)
              this.field('资源 ID', VOLC_TTS_RESOURCE, this.ttsModel, 'api-tts-model', (value: string) => { this.ttsModel = value; }, false)
              this.field('音色 ID', VOLC_TTS_VOICE, this.ttsVoice, 'api-tts-voice', (value: string) => { this.ttsVoice = value; }, false)
            } else {
              this.field('API 地址', 'https://…/v1', this.ttsBaseUrl, 'api-tts-base', (value: string) => { this.ttsBaseUrl = value; }, false)
              this.field('API Key', '服务凭据', this.ttsKey, 'api-tts-key', (value: string) => { this.ttsKey = value; }, true)
              this.field('语音模型', '填写服务商提供的模型名', this.ttsModel, 'api-tts-model', (value: string) => { this.ttsModel = value; }, false)
              this.field('音色', '填写服务商提供的音色名', this.ttsVoice, 'api-tts-voice', (value: string) => { this.ttsVoice = value; }, false)
            }
          }
          Text(this.settingsTab === 1 ? '语音发送给转写服务，随记只保存文字。' :
            (this.settingsTab === 0 ? '对话会把相关记忆一起发给模型。记忆保存在本机。' :
              '朗读时将当前回复发给语音服务。'))
            .fontSize(12).lineHeight(18).fontColor(MUTED).padding({ top: 3, bottom: 4 })
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: 8 })
      }.layoutWeight(1).width('100%').scrollBar(BarState.Off).align(Alignment.TopStart)
      if (this.settingsResult !== '') {
        Text(this.settingsResult).id('settings-result').fontSize(13).fontColor(MOSS).maxLines(2)
          .width('100%').textAlign(TextAlign.Center)
      }
      Row({ space: 10 }) {
        if (this.settingsTab !== 1) {
          Button(this.testingProvider ? '请稍候…' : (this.settingsTab === 0 ? '测试连接' : '试听'),
            { type: ButtonType.Capsule }).id('settings-test').height(46).fontSize(15)
            .fontColor(MOSS).backgroundColor(SAGE).layoutWeight(1)
            .enabled(this.ready && !this.settingsBusy && !this.testingProvider && !this.replying)
            .onClick(() => { void this.testEditedProvider(); })
        }
        Blank()
        Button('保存设置', { type: ButtonType.Capsule }).id('settings-save').filledAction()
          .enabled(this.ready && !this.settingsBusy && !this.testingProvider).onClick(() => { void this.saveSettings(); })
      }.width('100%')
    }.width('100%').height('76%').alignItems(HorizontalAlign.Start).padding({ left: 21, right: 21, top: 12, bottom: 16 })
      .backgroundColor(WHITE).borderRadius({ topLeft: 24, topRight: 24 })
  }

  @Builder
  editorPartner() {
    Column({ space: 15 }) {
      Row({ space: 6 }) {
        this.topButton('×', 'panel-close', () => { this.panel = 'drawer'; })
        Text(this.partnerEditId === '' ? '创建伙伴' : '编辑伙伴').fontSize(23).fontWeight(FontWeight.Medium).fontColor(INK)
      }.width('100%').height(52).margin({ left: -8 })
      Scroll() {
        Column({ space: 19 }) {
          Row() {
            this.disc(74, this.partnerEditId !== 'he')
          }.width('100%').justifyContent(FlexAlign.Center).padding({ top: 11, bottom: 12 })
          this.field('名字', '给伙伴取个名字', this.partnerName, 'partner-name', (value: string) => { this.partnerName = value; }, false)
          Column({ space: 7 }) {
            Text('说话风格').fontColor(MUTED).fontSize(13).margin({ left: 3 })
            TextArea({ text: this.partnerPrompt, placeholder: '写下伙伴的性格和说话方式' })
              .id('partner-prompt').fontSize(15).fontColor(INK).backgroundColor(WHITE).height(116).borderRadius(12)
              .onChange((value: string) => { this.partnerPrompt = value; })
          }.width('100%').alignItems(HorizontalAlign.Start)
        }.width('100%').padding({ bottom: 20 })
      }.layoutWeight(1).width('100%').align(Alignment.TopStart).scrollBar(BarState.Off)
      Button('保存伙伴', { type: ButtonType.Capsule }).id('partner-save').filledAction().width('100%').height(49)
        .enabled(this.ready && this.partnerName.trim() !== '' && this.partnerPrompt.trim() !== '' && !this.replying)
        .onClick(() => { void this.savePartner(); })
    }.width('100%').height('100%').alignItems(HorizontalAlign.Start).padding({ left: 24, right: 24, top: 12, bottom: 25 })
      .backgroundColor(PAPER)
  }

  @Builder
  captureChoice(label: string, mark: Resource, id: string, action: () => void) {
    Column({ space: 10 }) {
      Image(mark).width(21).height(21).objectFit(ImageFit.Contain)
      Text(label).fontSize(13).fontWeight(FontWeight.Medium).fontColor(INK).maxLines(1)
    }.id(id).height(86).layoutWeight(1).justifyContent(FlexAlign.Center).backgroundColor(NOTE).borderRadius(15).onClick(action)
  }

  @Builder
  capture() {
    Column({ space: 26 }) {
      Row().width(34).height(4).borderRadius(2).backgroundColor(LINE)
      Row({ space: 12 }) {
        this.captureChoice('照片', $r('app.media.icon_capture_photo'), 'moment-photo', () => { void this.choosePhoto(); })
        this.captureChoice('语音转文字', $r('app.media.icon_capture_voice'), 'moment-voice', () => { this.panel = 'voice'; })
        this.captureChoice('文字', $r('app.media.icon_capture_text'), 'moment-text', () => { this.panel = 'moment'; })
      }.width('100%')
    }.width('100%').padding({ left: 24, right: 24, top: 10, bottom: 23 })
      .backgroundColor(WHITE).borderRadius({ topLeft: 24, topRight: 24 })
  }

  @Builder
  momentEditor() {
    Column({ space: 15 }) {
      Row() {
        Row().width(34).height(4).borderRadius(2).backgroundColor(LINE)
      }.width('100%').justifyContent(FlexAlign.Center)
      this.panelTitle(this.panel === 'voice' || this.panel === 'chat-voice' ? '语音转文字' : '随记',
        () => { this.closePanel(); })
      if (this.notePhoto !== '') {
        Image(this.notePhoto).height(132).width('100%').objectFit(ImageFit.Cover).borderRadius(15).clip(true)
      }
      TextArea({ text: this.noteText,
        placeholder: this.panel === 'voice' || this.panel === 'chat-voice' ? '识别的文字可以在这里修改' : '记下这一刻…' })
        .id('moment-input').height(this.notePhoto !== '' ? 96 : 148).backgroundColor(NOTE).borderRadius(14)
        .fontColor(INK).placeholderColor(MUTED).fontSize(16)
        .onChange((value: string) => { this.noteText = value; })
      Row({ space: 15 }) {
        if (this.panel === 'voice' || this.panel === 'chat-voice') {
          Button(this.speechBusy ? '转写中…' : (this.recording ? '转成文字' : (this.noteText === '' ? '开始说话' : '重说')))
            .id('moment-record').fontColor(MOSS).fontSize(14).backgroundColor(NOTE).height(48).layoutWeight(1)
            .enabled(!this.speechBusy)
            .onClick(() => { void this.toggleRecording(); })
        }
        Button(this.panel === 'chat-voice' ? '使用文字' : '保存', { type: ButtonType.Capsule })
          .id('moment-save').filledAction().height(48).layoutWeight(1)
          .enabled(this.ready && !this.recording && !this.speechBusy && !this.noteSaving &&
            (this.noteText.trim() !== '' || this.notePhoto !== '')).onClick(() => { void this.saveMoment(); })
      }.width('100%').margin({ top: 4 })
    }.width('100%').padding({ left: 24, right: 24, top: 10, bottom: 24 }).backgroundColor(WHITE)
      .borderRadius({ topLeft: 24, topRight: 24 })
  }

  build() {
    Stack() {
      Column() {
        this.header()
        if (this.tab === 0) {
          ChatScreen({
            messages: this.messages, moments: this.moments, coolAvatar: this.partnerId !== '' && this.partnerId !== 'he',
            ready: this.ready, replying: this.replying, replyText: this.replyText, canRetry: this.canRetry,
            readingMessage: this.readingMessage, attachedRecallId: this.attachedRecallId,
            attachedSharedMemory: this.attachedSharedMemory, draft: this.draft, canSend: this.hasChatInput(),
            scrollController: this.chatScroll,
            onClearRecall: () => { this.attachedRecallId = ''; },
            onClearSharedMemory: () => { this.attachedSharedMemory = ''; },
            onShowSharedMemory: (text: string) => { this.sharedMemoryPreview = text; this.panel = 'shared-memory'; },
            onRemember: (item: Message) => { void this.remember(item); },
            onRead: (item: Message) => { void this.readMessage(item); },
            onRetry: () => { void this.retryChat(); },
            onCapture: () => { this.selectTab(1); this.openCapture(); },
            onDraftChange: (text: string) => { this.draft = text; },
            onSend: () => { void this.sendChat(); },
            onVoice: () => { this.openChatVoice(); },
            onStop: () => { this.replyCancelled = true; this.app?.chat.cancelReply(); }
          }).layoutWeight(1).width('100%')
        } else if (this.tab === 1) {
          JournalScreen({ moments: this.moments, onAdd: () => { this.openCapture(); } }).layoutWeight(1).width('100%')
        } else {
          RecallScreen({
            recallItems: this.recallItems, canShuffle: this.moments.length > 1,
            onShuffle: () => { this.nextRecall(); },
            onDiscuss: (item: Moment) => { this.chatAbout(item); },
            onOpenJournal: () => { this.selectTab(1); }
          }).layoutWeight(1).width('100%')
        }
        if (this.notice !== '') {
          Text(this.notice).id('status').fontColor(MUTED).fontSize(12).maxLines(2).textAlign(TextAlign.Center)
            .width('100%').padding({ left: 18, right: 18, bottom: 6 })
        }
        this.tabs()
      }.height('100%').width('100%').backgroundColor(PAPER)
        .visibility(this.practiceVisible ? Visibility.Hidden : Visibility.Visible)
      if (this.panel !== '') {
        Stack({ alignContent: this.panel === 'drawer' ? Alignment.TopStart : Alignment.Bottom }) {
          Column().width('100%').height('100%').backgroundColor('#420B1C13')
            .onClick(() => { this.closePanel(); })
          if (this.panel === 'drawer') {
            PartnerDrawer({
              partners: this.partners, sessions: this.sessionList(), activePartnerId: this.partnerId,
              activeSessionId: this.sessionId, search: this.sessionSearch, canCreateSession: this.ready && !this.replying,
              onClose: () => { this.closePanel(); },
              onSelectPartner: (id: string) => { this.choosePartner(id); if (this.partnerId === id) { this.closePanel(); } },
              onEditPartner: (id: string) => { this.openPartnerEditor(id); },
              onCreateSession: () => { void this.newSession(); },
              onOpenPractice: () => {
                this.getUIContext().getFocusController().clearFocus();
                this.panel = '';
                this.practiceVisible = true;
              },
              onSearchChange: (text: string) => { this.sessionSearch = text; },
              onSelectSession: (id: string) => { this.chooseSession(id); }
            }).width('78%').constraintSize({ maxWidth: 330 }).height('100%')
          } else if (this.panel === 'settings') {
            this.settings()
          } else if (this.panel === 'partner') {
            this.editorPartner()
          } else if (this.panel === 'capture') {
            this.capture()
          } else if (this.panel === 'shared-memory') {
            SharedMemorySheet({
              preview: this.sharedMemoryPreview, onClose: () => { this.closePanel(); },
              onUseMemory: () => { this.attachSharedMemory(); }
            }).width('100%').height('72%')
          } else {
            this.momentEditor()
          }
        }.height('100%').width('100%')
      }
      if (this.practiceVisible) {
        PracticeScreen({
          backRequest: this.practiceBackRequest,
          getConfig: () => this.config,
          onExit: () => { this.practiceVisible = false; this.panel = 'drawer'; }
        }).width('100%').height('100%')
      }
    }.height('100%').width('100%').backgroundColor(PAPER)
  }
}
