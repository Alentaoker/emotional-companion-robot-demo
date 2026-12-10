import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { errorText } from '../application/ConversationService';
import { PracticeModelClient } from '../application/PracticeModelClient';
import { PracticeStore } from '../infrastructure/storage/PracticeStore';
import {
  PracticePreset, PracticeReview, PracticeSession, PracticeTurn, PRACTICE_DEFAULT_INTENSITY,
  PRACTICE_EXAMPLE_GOAL, PRACTICE_EXAMPLE_SITUATION, PRACTICE_PRESETS, practiceHelp, practiceIntensityNote
} from '../models/PracticeModels';
import { ApiConfig, emptyApiConfig } from '../models/ProviderConfig';
import { INK, LINE, MOSS, MUTED, NOTE, PAPER, SAGE, WHITE } from './Theme';

type PracticePage = 'setup' | 'chat' | 'paused' | 'records' | 'review';
type PracticeOverlay = '' | 'replace' | 'rewind' | 'actions' | 'restart';
type PracticeModelAction = '' | 'reply' | 'help' | 'review';

const INTENSITIES: string[] = ['好商量', '有些坚持', '比较难说话'];

@Component
export struct PracticeScreen {
  @Prop @Watch('onBackRequested') backRequest: number = 0;
  onExit: () => void = () => {};
  getConfig: () => ApiConfig = emptyApiConfig;

  @State private page: PracticePage = 'setup';
  @State private activeSheet: PracticeOverlay = '';
  @State private records: PracticeSession[] = [];
  @State private notice: string = '';
  @State private situation: string = '';
  @State private goal: string = '';
  @State private partner: string = '';
  @State private intensity: string = PRACTICE_DEFAULT_INTENSITY;
  @State private draft: string = '';
  @State private modelAction: PracticeModelAction = '';
  @State private pendingUser: string = '';
  @State private replyText: string = '';
  @State private replyProblem: string = '';
  @State private helpProblem: string = '';
  @State private reviewProblem: string = '';
  @State private selectedExample: string = '';
  @State private session: PracticeSession = {
    id: '', situation: '', goal: '', partner: '', intensity: PRACTICE_DEFAULT_INTENSITY,
    status: 'active', draft: '', turns: []
  };

  private store: PracticeStore | undefined = undefined;
  private setupOrigin: 'exit' | 'paused' | 'records' = 'exit';
  private recordsOrigin: 'setup' | 'paused' = 'setup';
  private reviewFromRecords: boolean = false;
  private chatScroll: Scroller = new Scroller();
  private model: PracticeModelClient = new PracticeModelClient();
  private requestTicket: number = 0;

  aboutToAppear(): void {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const store = new PracticeStore(context.filesDir);
      this.records = store.load();
      this.store = store;
      this.openPaused();
    } catch (_error) {
      this.feedback('暂时无法读取练习记录。');
    }
  }

  aboutToDisappear(): void {
    this.stopModel();
  }

  private beginModel(action: PracticeModelAction): number {
    this.modelAction = action;
    this.requestTicket += 1;
    return this.requestTicket;
  }

  private isCurrent(ticket: number, sessionId: string): boolean {
    return this.requestTicket === ticket && this.session.id === sessionId;
  }

  private clearModelState(): void {
    this.modelAction = '';
    this.pendingUser = '';
    this.replyText = '';
  }

  private stopModel(): void {
    if (this.modelAction !== '') {
      this.requestTicket += 1;
      this.clearModelState();
      this.model.cancel();
    }
  }

  private feedback(message: string): void {
    this.notice = message;
    try {
      this.getUIContext().getPromptAction().showToast({ message, duration: 2400 });
    } catch (_error) {
      // Keep the message visible in the page when a toast cannot be shown.
    }
  }

  private onBackRequested(): void {
    this.goBack();
  }

  private goBack(): void {
    if (this.activeSheet !== '') {
      this.dismissOverlay();
      return;
    }
    switch (this.page) {
      case 'chat':
        this.pause();
        break;
      case 'review':
        this.stopModel();
        if (this.reviewFromRecords) {
          this.page = 'records';
        } else {
          this.onExit();
        }
        break;
      case 'records':
        if (this.recordsOrigin === 'paused') {
          this.openPaused();
        } else {
          this.page = 'setup';
        }
        break;
      case 'setup':
        if (this.setupOrigin === 'paused') {
          this.openPaused();
        } else if (this.setupOrigin === 'records') {
          this.page = 'records';
        } else {
          this.onExit();
        }
        break;
      case 'paused':
        this.onExit();
        break;
    }
  }

  private dismissOverlay(): void {
    this.activeSheet = '';
  }

  private canStart(): boolean {
    return this.situation.trim() !== '' && this.goal.trim() !== '';
  }

  private applyPreset(preset: PracticePreset): void {
    this.getUIContext().getFocusController().clearFocus();
    this.situation = preset.situation;
    this.goal = preset.goal;
    this.partner = preset.partner;
  }

  private isPresetSelected(preset: PracticePreset): boolean {
    return this.situation === preset.situation && this.goal === preset.goal && this.partner === preset.partner;
  }

  private openNew(origin: 'paused' | 'records'): void {
    this.setupOrigin = origin;
    this.situation = '';
    this.goal = '';
    this.partner = '';
    this.intensity = PRACTICE_DEFAULT_INTENSITY;
    this.page = 'setup';
  }

  private openRecords(origin: 'setup' | 'paused'): void {
    this.recordsOrigin = origin;
    this.page = 'records';
  }

  private selectSession(item: PracticeSession): void {
    this.session = item;
    this.draft = item.draft;
  }

  private persist(item: PracticeSession, preserved?: PracticeSession): boolean {
    if (!this.store) {
      this.feedback('练习记录暂时不可用，请退出后重试。');
      return false;
    }
    const priorId = preserved?.id ?? '';
    const remaining = this.records.filter((record: PracticeSession): boolean =>
      record.id !== item.id && record.id !== priorId);
    const next = preserved ? [item, preserved].concat(remaining) : [item].concat(remaining);
    try {
      this.store.save(next);
    } catch (_error) {
      this.feedback('暂时无法保存练习，请重试。');
      return false;
    }
    this.records = next;
    this.selectSession(item);
    this.notice = '';
    return true;
  }

  private saveCurrent(status: string, draft: string, turns: PracticeTurn[], review?: PracticeReview): boolean {
    return this.persist(this.currentProgress(status, draft, turns, review));
  }

  private currentProgress(status: string, draft: string, turns: PracticeTurn[], review?: PracticeReview): PracticeSession {
    return {
      id: this.session.id, situation: this.session.situation, goal: this.session.goal,
      partner: this.session.partner, intensity: this.session.intensity, status, draft, turns,
      source: this.session.source, review: review ?? this.session.review
    };
  }

  private start(situation: string, goal: string, partner: string, intensity: string, draft: string = '',
    preserved?: PracticeSession): void {
    if (situation.trim() === '' || goal.trim() === '') {
      return;
    }
    const item: PracticeSession = {
      id: util.generateRandomUUID(), situation: situation.trim(), goal: goal.trim(), partner: partner.trim(),
      intensity, status: 'active', draft, turns: [], source: 'model'
    };
    if (this.persist(item, preserved)) {
      this.stopModel();
      this.activeSheet = '';
      this.replyProblem = '';
      this.helpProblem = '';
      this.page = 'chat';
      this.scrollToLatest();
    }
  }

  private restart(): void {
    if (this.page !== 'chat' || this.activeSheet !== 'restart') {
      return;
    }
    const previous = this.currentProgress('active', this.draft, this.session.turns);
    this.start(previous.situation, previous.goal, previous.partner, previous.intensity, '', previous);
  }

  private openRecord(item: PracticeSession): void {
    this.selectSession(item);
    if (item.status === 'completed') {
      this.reviewProblem = '';
      this.reviewFromRecords = true;
      this.page = 'review';
    } else {
      this.resume();
    }
  }

  private scrollToLatest(): void {
    setTimeout(() => {
      if (this.page === 'chat') {
        this.chatScroll.scrollEdge(Edge.Bottom);
      }
    }, 50);
  }

  private resume(): void {
    if (this.session.status !== 'active') {
      return;
    }
    if (this.session.source !== 'model') {
      this.start(this.session.situation, this.session.goal, this.session.partner, this.session.intensity,
        this.session.draft);
      return;
    }
    this.replyProblem = '';
    this.helpProblem = '';
    this.page = 'chat';
    this.scrollToLatest();
  }

  private openPaused(): void {
    const active = this.records.find((item: PracticeSession): boolean =>
      item.status === 'active' && item.source === 'model') ??
      this.records.find((item: PracticeSession): boolean => item.status === 'active');
    if (active) {
      this.selectSession(active);
      this.page = 'paused';
    } else {
      this.page = 'setup';
    }
  }

  private pause(): void {
    this.getUIContext().getFocusController().clearFocus();
    this.stopModel();
    if (this.saveCurrent('active', this.draft, this.session.turns)) {
      this.activeSheet = '';
      this.page = 'paused';
    }
  }

  private async send(): Promise<void> {
    const user = this.draft.trim();
    if (user === '' || this.activeSheet !== '' || this.modelAction !== '' || this.page !== 'chat') {
      return;
    }
    if (!this.saveCurrent('active', this.draft, this.session.turns)) {
      return;
    }
    this.getUIContext().getFocusController().clearFocus();
    this.replyProblem = '';
    this.helpProblem = '';
    const session = this.session;
    const ticket = this.beginModel('reply');
    this.pendingUser = user;
    this.scrollToLatest();
    try {
      const reply = (await this.model.reply(this.getConfig(), session, user, (delta: string) => {
        if (this.isCurrent(ticket, session.id)) {
          this.replyText += delta;
          this.scrollToLatest();
        }
      })).trim();
      if (!this.isCurrent(ticket, session.id)) {
        return;
      }
      if (reply === '') {
        throw new Error('这次没有收到回复，请重试。');
      }
      const turn: PracticeTurn = { user, reply };
      if (!this.saveCurrent('active', '', session.turns.concat([turn]))) {
        this.replyProblem = '这轮没有保存，你可以重试。';
      }
    } catch (error) {
      if (this.isCurrent(ticket, session.id)) {
        this.replyProblem = errorText(error as Error, '这次没有收到回复，请重试。');
      }
    } finally {
      if (this.isCurrent(ticket, session.id)) {
        this.clearModelState();
        this.scrollToLatest();
      }
    }
  }

  private finish(): void {
    if (this.modelAction === '' && this.session.turns.length > 0 &&
      this.saveCurrent('completed', this.draft, this.session.turns)) {
      this.getUIContext().getFocusController().clearFocus();
      this.reviewProblem = '';
      this.reviewFromRecords = false;
      this.page = 'review';
      void this.generateReview();
    }
  }

  private async generateReview(): Promise<void> {
    if (this.modelAction !== '' || this.page !== 'review' ||
      this.session.source !== 'model' || this.session.review) {
      return;
    }
    const session = this.session;
    this.reviewProblem = '';
    const ticket = this.beginModel('review');
    try {
      const review = await this.model.review(this.getConfig(), session);
      if (this.isCurrent(ticket, session.id) && !this.saveCurrent('completed', session.draft, session.turns, review)) {
        this.reviewProblem = '复盘暂时无法保存，请重试。';
      }
    } catch (error) {
      if (this.isCurrent(ticket, session.id)) {
        this.reviewProblem = errorText(error as Error, '暂时无法生成复盘，请重试。');
      }
    } finally {
      if (this.isCurrent(ticket, session.id)) {
        this.clearModelState();
      }
    }
  }

  private async requestHelp(): Promise<void> {
    if (this.modelAction !== '' || this.activeSheet !== '' || this.page !== 'chat') {
      return;
    }
    this.getUIContext().getFocusController().clearFocus();
    const session = this.session;
    this.helpProblem = '';
    const ticket = this.beginModel('help');
    try {
      const help = await this.model.help(this.getConfig(), session);
      if (!this.isCurrent(ticket, session.id)) {
        return;
      }
      const example = help.examples[0];
      if (example === undefined || example.trim() === '') {
        throw new Error('这次没有收到参考说法，请重试。');
      }
      this.useHelp(example);
    } catch (error) {
      if (this.isCurrent(ticket, session.id)) {
        this.helpProblem = errorText(error as Error, '暂时无法获取参考说法，请重试。');
      }
    } finally {
      if (this.isCurrent(ticket, session.id)) {
        this.clearModelState();
      }
    }
  }

  private useHelp(example: string): void {
    if (example === '') {
      return;
    }
    this.selectedExample = example;
    if (this.draft.trim() !== '' && this.draft.trim() !== example.trim()) {
      this.activeSheet = 'replace';
    } else {
      this.replaceDraft();
    }
  }

  private replaceDraft(): void {
    if (this.saveCurrent('active', this.selectedExample, this.session.turns)) {
      this.replyProblem = '';
      this.helpProblem = '';
      this.activeSheet = '';
      this.scrollToLatest();
    } else {
      this.helpProblem = '这次没有保存参考说法，请重试。';
    }
  }

  private requestRewind(): void {
    if (this.modelAction !== '' || this.session.turns.length === 0) {
      return;
    }
    this.getUIContext().getFocusController().clearFocus();
    if (this.draft.trim() !== '') {
      this.activeSheet = 'rewind';
    } else {
      this.rewind();
    }
  }

  private rewind(): void {
    const turns = this.session.turns;
    if (turns.length > 0 && this.saveCurrent('active', turns[turns.length - 1].user, turns.slice(0, -1))) {
      this.replyProblem = '';
      this.helpProblem = '';
      this.activeSheet = '';
      this.scrollToLatest();
    }
  }

  private reviewQuote(): string {
    const turns = this.session.turns;
    return turns.length > 0 ? turns[turns.length - 1].user : '';
  }

  private nextPhrase(): string {
    if (this.session.review) {
      return this.session.review.nextPhrase;
    }
    if (this.session.situation === PRACTICE_EXAMPLE_SITUATION && this.session.goal === PRACTICE_EXAMPLE_GOAL) {
      const followup = '如果十二点前来不及，我们能提前商量个不影响休息的安排吗？';
      if (this.reviewQuote() !== followup) {
        return followup;
      }
    }
    return practiceHelp(this.session).examples.find((item: string): boolean => item !== this.reviewQuote()) ??
      '你愿意说说你的顾虑吗？我们可以一起想个办法。';
  }

  private recordTitle(item: PracticeSession): string {
    if (item.situation === PRACTICE_EXAMPLE_SITUATION && item.goal === PRACTICE_EXAMPLE_GOAL) {
      return '和室友商量洗澡时间';
    }
    const preset = PRACTICE_PRESETS.find((candidate: PracticePreset): boolean =>
      item.situation === candidate.situation && item.goal === candidate.goal && item.partner === candidate.partner);
    if (preset) {
      return preset.title;
    }
    return item.partner !== '' ? `和${item.partner}沟通` : item.situation;
  }

  @Builder
  backButton() {
    Button({ type: ButtonType.Normal }) {
      Text('‹').fontSize(31).lineHeight(34).fontColor(INK)
    }.id('practice-back').accessibilityText('返回').width(44).height(44)
      .backgroundColor(Color.Transparent).onClick(() => { this.goBack(); })
  }

  @Builder
  header(title: string, showRecords: boolean, origin: 'setup' | 'paused') {
    Row() {
      this.backButton()
      Text(title).fontColor(INK).fontWeight(FontWeight.Medium).fontSize(18).textAlign(TextAlign.Center)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
      if (showRecords) {
        Button('练习记录', { type: ButtonType.Normal }).id('practice-records').fontSize(13).fontColor(MOSS)
          .padding({ left: 8, right: 8 }).height(44).backgroundColor(Color.Transparent)
          .onClick(() => { this.openRecords(origin); })
      } else {
        Blank().width(44)
      }
    }.width('100%').height(60).padding({ left: 10, right: 10 })
  }

  @Builder
  primary(label: string, id: string, action: () => void) {
    Button(label, { type: ButtonType.Capsule }).id(id).width('100%').height(49)
      .fontSize(15).fontWeight(FontWeight.Medium).fontColor(Color.White).backgroundColor(MOSS).onClick(action)
  }

  @Builder
  setup() {
    Column() {
      this.header('沟通练习', this.records.length > 0, 'setup')
      Scroll() {
        Column({ space: 14 }) {
          Text('准备练习').fontColor(INK).fontSize(25).fontWeight(FontWeight.Medium)
          Row({ space: 7 }) {
            ForEach(PRACTICE_PRESETS, (preset: PracticePreset, index: number) => {
              Button(preset.title, { type: ButtonType.Capsule })
                .id(index === 0 ? 'practice-example' : `practice-preset-${preset.id}`)
                .layoutWeight(1).height(44).padding({ left: 0, right: 0 }).fontSize(13).fontColor(MOSS)
                .fontWeight(this.isPresetSelected(preset) ? FontWeight.Medium : FontWeight.Normal)
                .backgroundColor(this.isPresetSelected(preset) ? SAGE : NOTE)
                .onClick(() => { this.applyPreset(preset); })
            }, (preset: PracticePreset): string => preset.id)
          }.width('100%')
          Column({ space: 8 }) {
            Text('发生了什么？').fontColor(INK).fontWeight(FontWeight.Medium).fontSize(15)
            TextArea({ text: this.situation, placeholder: '说一说你想练习的情境' }).id('practice-situation')
              .accessibilityText('发生了什么').width('100%').height(88).backgroundColor(WHITE)
              .fontSize(15).fontColor(INK).placeholderColor(MUTED).borderRadius(14).maxLength(500)
              .onChange((value: string) => { this.situation = value; })
          }.width('100%').alignItems(HorizontalAlign.Start)
          Column({ space: 8 }) {
            Text('你想说清楚什么？').fontColor(INK).fontWeight(FontWeight.Medium).fontSize(15)
            TextArea({ text: this.goal, placeholder: '写下你想表达或达成的事' }).id('practice-goal')
              .accessibilityText('你想说清楚什么').width('100%').height(78).backgroundColor(WHITE)
              .fontSize(15).fontColor(INK).placeholderColor(MUTED).borderRadius(14).maxLength(240)
              .onChange((value: string) => { this.goal = value; })
          }.width('100%').alignItems(HorizontalAlign.Start)
          Column({ space: 8 }) {
            Text('你想和谁说？').fontColor(INK).fontWeight(FontWeight.Medium).fontSize(15)
            TextInput({ text: this.partner, placeholder: '例如室友（选填）' }).id('practice-partner')
              .accessibilityText('你想和谁说').width('100%').height(48).backgroundColor(WHITE)
              .fontSize(15).fontColor(INK).placeholderColor(MUTED).borderRadius(14).maxLength(30)
              .onChange((value: string) => { this.partner = value; })
          }.width('100%').alignItems(HorizontalAlign.Start)
          Column({ space: 7 }) {
            Text('对方有多好商量？').fontColor(INK).fontWeight(FontWeight.Medium).fontSize(15)
            Row({ space: 7 }) {
              ForEach(INTENSITIES, (choice: string, index: number) => {
                Button(choice, { type: ButtonType.Capsule }).id(`practice-intensity-${index}`)
                  .layoutWeight(1).height(44).padding({ left: 0, right: 0 }).fontSize(13)
                  .fontColor(this.intensity === choice ? MOSS : MUTED)
                  .fontWeight(this.intensity === choice ? FontWeight.Medium : FontWeight.Normal)
                  .backgroundColor(this.intensity === choice ? SAGE : NOTE)
                  .onClick(() => { this.intensity = choice; })
              }, (choice: string): string => choice)
            }.width('100%')
            Text(practiceIntensityNote(this.intensity)).id('practice-intensity-note')
              .fontSize(13).lineHeight(19).fontColor(MUTED).width('100%')
          }.width('100%').alignItems(HorizontalAlign.Start)
        }.width('100%').padding({ left: 22, right: 22, top: 10, bottom: 16 }).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).scrollBar(BarState.Off).align(Alignment.TopStart)
      Column() {
        Button('开始练习', { type: ButtonType.Capsule }).id('practice-start').width('100%').height(49)
          .fontSize(15).fontWeight(FontWeight.Medium).fontColor(this.canStart() ? Color.White : MUTED)
          .backgroundColor(this.canStart() ? MOSS : SAGE).enabled(this.canStart())
          .onClick(() => { this.start(this.situation, this.goal, this.partner, this.intensity); })
      }.width('100%').padding({ left: 22, right: 22, top: 8, bottom: 20 })
    }.id('practice-setup').height('100%').width('100%')
  }

  @Builder
  bubble(content: string, own: boolean) {
    Row() {
      Text(content).fontSize(15).lineHeight(23).fontColor(INK).copyOption(CopyOptions.LocalDevice)
        .padding({ left: 14, right: 14, top: 12, bottom: 12 })
        .backgroundColor(own ? SAGE : WHITE).borderRadius(17).constraintSize({ maxWidth: '84%' })
    }.width('100%').justifyContent(own ? FlexAlign.End : FlexAlign.Start)
  }

  @Builder
  chat() {
    Column() {
      Row() {
        this.backButton()
        Text(this.session.partner !== '' ? `模拟对象 · ${this.session.partner}` : '模拟对话')
          .fontColor(INK).fontSize(17).fontWeight(FontWeight.Medium).textAlign(TextAlign.Center)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        Button({ type: ButtonType.Circle }) {
          Image($r('app.media.icon_more')).width(21).height(21).objectFit(ImageFit.Contain)
        }.id('practice-actions').accessibilityText('练习选项').width(44).height(44)
          .backgroundColor(Color.Transparent).onClick(() => {
            this.getUIContext().getFocusController().clearFocus();
            if (this.modelAction === 'help') {
              this.stopModel();
            }
            this.activeSheet = 'actions';
          })
      }.height(60).width('100%').padding({ left: 10, right: 10 })
      Column() {
        Text(`目标 · ${this.session.goal}`).fontSize(14).lineHeight(20).fontColor(MOSS)
          .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          .padding({ left: 14, right: 14, top: 12, bottom: 12 }).backgroundColor(SAGE).borderRadius(13)
      }.width('100%').padding({ left: 22, right: 22, top: 4, bottom: 10 })
      Scroll(this.chatScroll) {
        Column({ space: 12 }) {
          if (this.session.turns.length === 0 && this.modelAction !== 'reply') {
            Text('你想怎么开口？').fontSize(14).fontColor(MUTED).width('100%').textAlign(TextAlign.Center)
              .padding({ top: 12, bottom: 10 })
          }
          ForEach(this.session.turns, (turn: PracticeTurn, index: number) => {
            Column({ space: 12 }) {
              this.bubble(turn.user, true)
              this.bubble(turn.reply, false)
            }.width('100%').id(`practice-turn-${index}`)
          }, (turn: PracticeTurn, index: number): string => `${index}-${turn.user}`)
          if (this.modelAction === 'reply') {
            this.bubble(this.pendingUser, true)
            Row() {
              Text(this.replyText === '' ? '对方正在回复…' : this.replyText)
                .id('practice-reply-pending').fontSize(15).lineHeight(23).fontColor(INK)
                .padding({ left: 14, right: 14, top: 12, bottom: 12 })
                .backgroundColor(WHITE).borderRadius(17).constraintSize({ maxWidth: '84%' })
            }.width('100%')
          } else if (this.replyProblem !== '') {
            Column({ space: 5 }) {
              Text(this.replyProblem).id('practice-reply-error').fontSize(13).lineHeight(19)
                .fontColor(MUTED).width('100%')
              Button('重试回复', { type: ButtonType.Capsule }).id('practice-reply-retry').height(44)
                .fontSize(13).fontColor(MOSS).backgroundColor(SAGE).enabled(this.draft.trim() !== '')
                .onClick(() => { void this.send(); })
            }.width('100%').alignItems(HorizontalAlign.Start)
          }
        }.width('100%').padding({ left: 22, right: 22, top: 10, bottom: 16 })
      }.width('100%').layoutWeight(1).scrollBar(BarState.Off).align(Alignment.TopStart)
      Column({ space: 8 }) {
        if (this.modelAction === 'help') {
          Row({ space: 8 }) {
            Text('正在整理参考说法…').id('practice-help-pending')
              .layoutWeight(1).fontSize(13).fontColor(MUTED)
            Button('取消', { type: ButtonType.Normal }).id('practice-help-cancel').height(44)
              .fontColor(MOSS).fontSize(13).padding({ left: 12, right: 12 }).backgroundColor(Color.Transparent)
              .onClick(() => { this.stopModel(); })
          }.width('100%')
        } else if (this.helpProblem !== '') {
          Row({ space: 8 }) {
            Text(this.helpProblem).id('practice-help-error').layoutWeight(1)
              .fontSize(13).lineHeight(19).fontColor(MUTED)
            Button('重试', { type: ButtonType.Normal }).id('practice-help-retry').height(44)
              .fontColor(MOSS).fontSize(13).padding({ left: 12, right: 12 }).backgroundColor(Color.Transparent)
              .onClick(() => { void this.requestHelp(); })
          }.width('100%')
        }
        Row({ space: 3 }) {
          Button('不知道怎么回', { type: ButtonType.Capsule }).id('practice-help').height(44)
            .fontColor(MOSS).fontSize(13).backgroundColor(SAGE).padding({ left: 12, right: 12 })
            .enabled(this.modelAction === '')
            .onClick(() => { void this.requestHelp(); })
          Blank()
          if (this.session.turns.length > 0) {
            Button('改上一轮', { type: ButtonType.Normal }).id('practice-rewind').height(44)
              .fontColor(MOSS).fontSize(13).backgroundColor(Color.Transparent).padding({ left: 8, right: 8 })
              .enabled(this.modelAction === '').onClick(() => { this.requestRewind(); })
          }
          Button('结束并复盘', { type: ButtonType.Normal }).id('practice-finish').height(44)
            .fontColor(MOSS).fontSize(13).backgroundColor(Color.Transparent).padding({ left: 8, right: 2 })
            .enabled(this.modelAction === '' && this.session.turns.length > 0).onClick(() => { this.finish(); })
        }.width('100%')
        Row({ space: 5 }) {
          TextArea({ text: this.draft, placeholder: '说点什么…' }).id('practice-input').layoutWeight(1)
            .constraintSize({ minHeight: 62, maxHeight: 138 })
            .padding({ left: 13, right: 4, top: 8, bottom: 8 }).fontSize(15).fontColor(INK).placeholderColor(MUTED)
            .backgroundColor(Color.Transparent).maxLength(500).enabled(this.modelAction === '')
            .onChange((value: string) => { this.draft = value; })
          if (this.modelAction === 'reply') {
            Button({ type: ButtonType.Circle }) {
              Row().width(12).height(12).borderRadius(2).backgroundColor(Color.White)
            }.id('practice-stop').accessibilityText('停止回复').width(44).height(44).backgroundColor(MOSS)
              .onClick(() => { this.stopModel(); })
          } else {
            Button({ type: ButtonType.Circle }) {
              Image($r('app.media.icon_send')).width(17).height(17).objectFit(ImageFit.Contain)
            }.id('practice-send').accessibilityText('发送').width(44).height(44).backgroundColor(MOSS)
              .enabled(this.modelAction === '' && this.draft.trim() !== '').onClick(() => { void this.send(); })
          }
        }.width('100%').padding({ right: 7, top: 2, bottom: 2 }).backgroundColor(WHITE).borderRadius(22)
      }.width('100%').padding({ left: 20, right: 20, top: 8, bottom: 16 })
    }.id('practice-chat').height('100%').width('100%')
  }

  @Builder
  practiceActions() {
    Column({ space: 9 }) {
      Row() {
        Text('练习选项').fontSize(20).fontColor(INK).fontWeight(FontWeight.Medium).layoutWeight(1)
        Button({ type: ButtonType.Circle }) {
          Image($r('app.media.icon_close')).width(18).height(18).objectFit(ImageFit.Contain)
        }.id('practice-actions-close').accessibilityText('关闭').width(44).height(44)
          .backgroundColor(Color.Transparent).onClick(() => { this.dismissOverlay(); })
      }.width('100%')
      Button('暂停练习', { type: ButtonType.Capsule }).id('practice-pause').width('100%').height(46)
        .fontSize(15).fontColor(MOSS).backgroundColor(SAGE).onClick(() => { this.pause(); })
      Button('重新演练', { type: ButtonType.Capsule }).id('practice-restart').width('100%').height(46)
        .fontSize(15).fontColor(MOSS).backgroundColor(NOTE).onClick(() => { this.activeSheet = 'restart'; })
    }.width('100%').constraintSize({ maxWidth: 600 })
      .padding({ left: 22, right: 22, top: 13, bottom: 22 }).backgroundColor(WHITE)
      .borderRadius({ topLeft: 24, topRight: 24 })
  }

  @Builder
  restartConfirmation() {
    Column({ space: 13 }) {
      Text('重新演练？').fontColor(INK).fontSize(20).fontWeight(FontWeight.Medium).width('100%')
      Text('当前进度和草稿会保存在练习记录里。新一遍用相同设置，从第一句话开始。')
        .fontColor(MUTED).fontSize(15).lineHeight(23).width('100%')
      Row({ space: 12 }) {
        Button('取消', { type: ButtonType.Capsule }).id('practice-restart-cancel')
          .layoutWeight(1).height(46).fontSize(15).fontColor(MOSS).backgroundColor(SAGE)
          .onClick(() => { this.dismissOverlay(); })
        Button('重新演练', { type: ButtonType.Capsule }).id('practice-restart-confirm')
          .layoutWeight(1).height(46).fontSize(15).fontColor(Color.White).backgroundColor(MOSS)
          .onClick(() => { this.restart(); })
      }.width('100%')
    }.width('100%').constraintSize({ maxWidth: 600 })
      .padding({ left: 22, right: 22, top: 22, bottom: 22 }).backgroundColor(WHITE)
      .borderRadius({ topLeft: 24, topRight: 24 })
  }

  @Builder
  confirmation() {
    Column({ space: 13 }) {
      Text(this.activeSheet === 'rewind' ? '改写上一轮？' : '替换输入框里的文字？')
        .fontColor(INK).fontSize(20).fontWeight(FontWeight.Medium).width('100%')
      Text(this.activeSheet === 'rewind' ? '上一轮的消息会收回，当前输入会换成你刚才发的话。' :
        '参考说法会替换当前输入，你可以修改后再发送。')
        .fontColor(MUTED).fontSize(15).lineHeight(23).width('100%')
      if (this.activeSheet === 'replace') {
        Scroll() {
          Text(this.selectedExample).id('practice-replace-preview').fontSize(15).lineHeight(23).fontColor(INK)
            .width('100%').padding(13)
        }.width('100%').constraintSize({ maxHeight: 126 }).backgroundColor(SAGE).borderRadius(13)
      }
      Row({ space: 12 }) {
        Button('取消', { type: ButtonType.Capsule })
          .id(this.activeSheet === 'rewind' ? 'practice-rewind-cancel' : 'practice-replace-cancel')
          .layoutWeight(1).height(46).fontSize(15).fontColor(MOSS).backgroundColor(SAGE)
          .onClick(() => { this.dismissOverlay(); })
        Button(this.activeSheet === 'rewind' ? '改上一轮' : '替换', { type: ButtonType.Capsule })
          .id(this.activeSheet === 'rewind' ? 'practice-rewind-confirm' : 'practice-replace-confirm')
          .layoutWeight(1).height(46).fontSize(15).fontColor(Color.White).backgroundColor(MOSS)
          .onClick(() => {
            if (this.activeSheet === 'rewind') {
              this.rewind();
            } else {
              this.replaceDraft();
            }
          })
      }.width('100%')
    }.width('100%').constraintSize({ maxWidth: 600 })
      .padding({ left: 22, right: 22, top: 22, bottom: 22 }).backgroundColor(WHITE)
      .borderRadius({ topLeft: 24, topRight: 24 })
  }

  @Builder
  paused() {
    Column() {
      this.header('沟通练习', true, 'paused')
      Scroll() {
        Column({ space: 16 }) {
          Text('上次练到这里').fontSize(25).fontColor(INK).fontWeight(FontWeight.Medium).width('100%')
          Column({ space: 12 }) {
            Text(this.recordTitle(this.session)).fontSize(20).fontColor(INK).fontWeight(FontWeight.Medium)
              .width('100%').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.session.goal).fontSize(15).lineHeight(22).fontColor(MUTED).width('100%')
              .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
            Divider().color(LINE)
            Text(`已完成 ${this.session.turns.length} 轮${this.session.draft.trim() !== '' ? ' · 有未发送草稿' : ''}`)
              .fontSize(13).fontColor(MUTED).width('100%')
            this.primary(this.session.source === 'model' ? '继续上次练习' : '用模型重新练习', 'practice-resume',
              () => { this.resume(); })
          }.width('100%').padding(18).backgroundColor(WHITE).borderRadius(20)
          Button('新建练习', { type: ButtonType.Normal }).id('practice-new').width('100%').height(46)
            .fontSize(15).fontColor(MOSS).backgroundColor(Color.Transparent)
            .onClick(() => { this.openNew('paused'); })
        }.width('100%').padding({ left: 22, right: 22, top: 24, bottom: 18 })
      }.width('100%').layoutWeight(1).scrollBar(BarState.Off).align(Alignment.TopStart)
    }.id('practice-paused').width('100%').height('100%')
  }

  @Builder
  history() {
    Column() {
      this.header('练习记录', false, 'setup')
      Scroll() {
        Column({ space: 10 }) {
          ForEach(this.records, (item: PracticeSession) => {
            Button({ type: ButtonType.Normal }) {
              Row({ space: 12 }) {
                Column({ space: 5 }) {
                  Text(this.recordTitle(item)).fontWeight(FontWeight.Medium).fontSize(16).fontColor(INK)
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(item.goal).fontSize(14).fontColor(MUTED).maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  if (item.status === 'active') {
                    Text(`${item.turns.length} 轮${item.draft.trim() !== '' ? ' · 有草稿' : ''}`)
                      .fontSize(12).fontColor(MUTED)
                  }
                }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                Text(item.status === 'completed' ? '复盘 ›' : (item.source === 'model' ? '继续 ›' : '重新练 ›'))
                  .fontSize(13).fontColor(MOSS)
              }.width('100%')
            }.id(`practice-record-${item.id}`).width('100%').constraintSize({ minHeight: 70 })
              .padding(15).backgroundColor(WHITE).borderRadius(14).onClick(() => { this.openRecord(item); })
          }, (item: PracticeSession): string => item.id)
        }.width('100%').padding({ left: 22, right: 22, top: 10, bottom: 16 })
      }.width('100%').layoutWeight(1).scrollBar(BarState.Off).align(Alignment.TopStart)
      Column() {
        this.primary('新建练习', 'practice-new', () => { this.openNew('records'); })
      }.width('100%').padding({ left: 22, right: 22, top: 8, bottom: 20 })
    }.id('practice-history').width('100%').height('100%')
  }

  @Builder
  review() {
    Column() {
      this.header(this.session.source === 'model' ? '练习复盘' : '示例复盘', false, 'setup')
      Scroll() {
        Column({ space: 14 }) {
          Text(this.recordTitle(this.session)).fontSize(24).fontColor(INK).fontWeight(FontWeight.Medium)
            .width('100%').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          Column({ space: 10 }) {
            Text('你练习了这句话').fontSize(16).fontColor(MOSS).fontWeight(FontWeight.Medium).width('100%')
            Text(`“${this.reviewQuote()}”`).fontSize(16).fontColor(INK).lineHeight(25).width('100%')
              .id('practice-review-quote')
          }.width('100%').padding(18).backgroundColor(WHITE).borderRadius(18)
          if (this.session.review) {
            Text(this.session.review.observation).id('practice-review-observation')
              .fontSize(16).fontColor(INK).lineHeight(24).width('100%')
          }
          if (this.session.source !== 'model' || this.session.review) {
            Column({ space: 10 }) {
              Text('下次可以试试').fontSize(16).fontColor(MOSS).fontWeight(FontWeight.Medium).width('100%')
              Text(`“${this.nextPhrase()}”`).id('practice-review-suggestion')
                .fontSize(16).fontColor(INK).lineHeight(25).width('100%')
            }.width('100%').padding(18).backgroundColor(SAGE).borderRadius(18)
          } else if (this.modelAction === 'review') {
            Text('正在整理复盘…').id('practice-review-pending').fontSize(15).fontColor(MUTED).width('100%')
          } else {
            if (this.reviewProblem !== '') {
              Text(this.reviewProblem).id('practice-review-error').fontSize(15).lineHeight(22)
                .fontColor(MUTED).width('100%')
            }
            this.primary(this.reviewProblem === '' ? '生成复盘' : '重试复盘', 'practice-review-retry', () => {
              void this.generateReview();
            })
          }
        }.width('100%').padding({ left: 22, right: 22, top: 23, bottom: 16 })
      }.width('100%').layoutWeight(1).scrollBar(BarState.Off).align(Alignment.TopStart)
      Column({ space: 5 }) {
        this.primary('再练一次', 'practice-retry', () => {
          this.start(this.session.situation, this.session.goal, this.session.partner, this.session.intensity);
        })
        Button('返回伙伴侧栏', { type: ButtonType.Normal }).id('practice-done').width('100%').height(44)
          .fontSize(15).fontColor(MOSS).backgroundColor(Color.Transparent)
          .onClick(() => { this.stopModel(); this.onExit(); })
      }.width('100%').padding({ left: 22, right: 22, top: 8, bottom: 16 })
    }.id('practice-review').width('100%').height('100%')
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column() {
        Column() {
          if (this.page === 'setup') {
            this.setup()
          } else if (this.page === 'chat') {
            this.chat()
          } else if (this.page === 'paused') {
            this.paused()
          } else if (this.page === 'records') {
            this.history()
          } else {
            this.review()
          }
        }.width('100%').layoutWeight(1)
        if (this.notice !== '') {
          Text(this.notice).fontSize(12).fontColor(MUTED).textAlign(TextAlign.Center).width('100%')
            .padding({ left: 12, right: 12, bottom: 10 })
        }
      }.width('100%').height('100%')
      if (this.activeSheet !== '') {
        Column().width('100%').height('100%').backgroundColor('#5C26322B')
          .onClick(() => { this.dismissOverlay(); })
        if (this.activeSheet === 'actions') {
          this.practiceActions()
        } else if (this.activeSheet === 'restart') {
          this.restartConfirmation()
        } else {
          this.confirmation()
        }
      }
    }.width('100%').height('100%').backgroundColor(PAPER)
  }
}
