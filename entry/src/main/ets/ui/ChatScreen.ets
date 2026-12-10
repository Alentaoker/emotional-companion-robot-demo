import type { Message, Moment } from '../models/CompanionModels';
import { recallPhotoExists } from '../infrastructure/media/RecallPhoto';
import { asPhotoUri, formatDate } from './DisplayFormat';
import { PartnerAvatar, PetScene } from './PetArt';
import { INK, LINE, MOSS, MUTED, NOTE, SAGE, WHITE } from './Theme';

@Component
export struct ChatScreen {
  @Prop messages: Message[] = [];
  @Prop moments: Moment[] = [];
  @Prop petId: number = 0;
  @Prop partner: string = '小禾';
  @Prop hasCare: boolean = false;
  @Prop ready: boolean = false;
  @Prop replying: boolean = false;
  @Prop replyText: string = '';
  @Prop canRetry: boolean = false;
  @Prop readingMessage: string = '';
  @Prop attachedRecallId: string = '';
  @Prop attachedSharedMemory: string = '';
  @Prop attachedCare: string = '';
  @State private expandedCare: string = '';
  @Prop draft: string = '';
  @Prop canSend: boolean = false;
  scrollController: Scroller = new Scroller();

  onAvatar: () => void = () => {};
  onClearRecall: () => void = () => {};
  onClearSharedMemory: () => void = () => {};
  onClearCare: () => void = () => {};
  onShowSharedMemory: (text: string) => void = () => {};
  onRemember: (item: Message) => void = () => {};
  onRead: (item: Message) => void = () => {};
  onRetry: () => void = () => {};
  onCapture: () => void = () => {};
  onDraftChange: (value: string) => void = () => {};
  onSend: () => void = () => {};
  onVoice: () => void = () => {};
  onStop: () => void = () => {};

  private findMoment(id: string): Moment | undefined {
    return this.moments.find((item: Moment): boolean => item.id === id);
  }

  @Builder
  dismissQuote(identifier: string, action: () => void) {
    Button({ type: ButtonType.Circle }) {
      Image($r('app.media.icon_close')).width(20).height(20).objectFit(ImageFit.Contain)
    }.id(identifier).width(44).height(44).accessibilityText('关闭').backgroundColor(Color.Transparent).onClick(action)
  }

  @Builder
  recallQuote(item: Moment | undefined, identifier: string, editing: boolean) {
    Row({ space: 9 }) {
      if (item?.photoPath && recallPhotoExists(item.photoPath)) {
        Image(asPhotoUri(item.photoPath)).id(`${identifier}-photo`).width(40).height(40)
          .objectFit(ImageFit.Cover).borderRadius(8)
      } else {
        Image($r('app.media.icon_note')).width(19).height(19).objectFit(ImageFit.Contain)
      }
      Column({ space: 2 }) {
        Text(item ? `${formatDate(item.createdAt)}的随记` : '原随记已不可用')
          .fontSize(12).lineHeight(17).fontColor(MOSS).maxLines(1)
        if (item) {
          Text(item.text || (recallPhotoExists(item.photoPath) ? (editing ? '照片将随消息发送' : '照片') : '原照片已不可用'))
            .fontSize(12).lineHeight(17).fontColor(MUTED).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      if (editing) {
        this.dismissQuote('recall-detach', () => { this.onClearRecall(); })
      }
    }.id(identifier).width('100%').constraintSize({ minHeight: 52 })
      .padding({ left: 10, right: editing ? 3 : 10, top: 5, bottom: 5 })
      .backgroundColor(NOTE).borderRadius(13)
  }

  @Builder
  sharedMemoryQuote(text: string, identifier: string, editing: boolean) {
    Row({ space: 9 }) {
      Image($r('app.media.icon_note')).width(19).height(19).objectFit(ImageFit.Contain)
      Text('共同回忆').fontSize(13).fontColor(MOSS).layoutWeight(1)
      if (editing) {
        this.dismissQuote('shared-memory-detach', () => { this.onClearSharedMemory(); })
      }
    }.id(identifier).width('100%').constraintSize({ minHeight: 46 })
      .padding({ left: 10, right: editing ? 3 : 10 }).backgroundColor(NOTE).borderRadius(13)
      .onClick(() => {
        if (!editing) {
          this.onShowSharedMemory(text);
        }
      })
  }

  @Builder
  careQuote(text: string, identifier: string, editing: boolean) {
    Row({ space: 9 }) {
      Image($r('app.media.icon_note')).width(19).height(19).objectFit(ImageFit.Contain)
      Column({ space: 2 }) {
        Text('关怀卡片').fontSize(12).lineHeight(17).fontColor(MOSS)
        if (!editing && this.expandedCare === identifier) {
          Text(text).fontSize(12).lineHeight(17).fontColor(MUTED).copyOption(CopyOptions.LocalDevice)
        } else {
          Text(text).fontSize(12).lineHeight(17).fontColor(MUTED)
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      if (editing) {
        this.dismissQuote('care-detach', () => { this.onClearCare(); })
      }
    }.id(identifier).width('100%').constraintSize({ minHeight: 52 })
      .padding({ left: 10, right: editing ? 3 : 10, top: 7, bottom: 7 })
      .backgroundColor(NOTE).borderRadius(13)
      .onClick(() => {
        if (!editing) {
          this.expandedCare = this.expandedCare === identifier ? '' : identifier;
        }
      })
  }

  @Builder
  petBanner() {
    Column() {
      PetScene({ petId: this.petId, sceneHeight: 174 })
    }.width('100%').id('chat-pet-scene').accessibilityText('更换头像')
      .onClick(() => { this.onAvatar(); })
  }

  @Builder
  chatAvatar() {
    Column() {
      PartnerAvatar({ diameter: 31, petId: this.petId })
    }.padding({ top: 4 }).accessibilityText('更换头像').onClick(() => { this.onAvatar(); })
  }

  @Builder
  bubble(item: Message) {
    Row({ space: 12 }) {
      if (item.role !== 'user') {
        this.chatAvatar()
      }
      Column({ space: 2 }) {
        if (item.recallMomentId) {
          this.recallQuote(this.findMoment(item.recallMomentId), `recall-quote-${item.id}`, false)
        } else if (item.sharedMemoryText) {
          this.sharedMemoryQuote(item.sharedMemoryText, `shared-memory-quote-${item.id}`, false)
        } else if (item.careQuote) {
          this.careQuote(item.careQuote, `care-quote-${item.id}`, false)
        }
        Text(item.content).fontSize(15).lineHeight(22).fontColor(INK).copyOption(CopyOptions.LocalDevice)
          .padding({ left: 14, right: 14, top: 10, bottom: 10 })
          .backgroundColor(item.role === 'user' ? SAGE : WHITE).borderRadius(17)
          .border({ width: item.role === 'user' ? 0 : 1, color: LINE })
        Text(item.role === 'user' ? '记住' : (this.readingMessage === item.id ? '停止朗读' : '朗读'))
          .id(item.role === 'user' ? `memory-save-${item.id}` : `chat-read-${item.id}`)
          .fontSize(11).fontColor(MUTED).padding({ left: 8, right: 8 }).height(24)
          .onClick(() => {
            if (item.role === 'user') {
              this.onRemember(item);
            } else {
              this.onRead(item);
            }
          })
      }.alignItems(item.role === 'user' ? HorizontalAlign.End : HorizontalAlign.Start)
        .constraintSize({ maxWidth: item.role === 'user' ? '74%' : '83%' })
    }.width('100%').justifyContent(item.role === 'user' ? FlexAlign.End : FlexAlign.Start).alignItems(VerticalAlign.Top)
  }

  build() {
    Column() {
      if (this.messages.length === 0 && !this.replying) {
        Scroll() {
          Column({ space: 22 }) {
            if (this.ready && !this.hasCare) {
              this.petBanner()
            }
            Text(this.ready ? '今天想聊点什么？' : '正在打开随身资料…')
              .fontSize(18).fontWeight(FontWeight.Medium).fontColor(INK).textAlign(TextAlign.Center)
          }.width('100%').constraintSize({ minHeight: '100%' }).justifyContent(FlexAlign.Center)
            .padding({ left: 21, right: 21, top: 8, bottom: this.hasCare ? 8 : 48 })
        }.layoutWeight(1).width('100%').scrollBar(BarState.Off)
      } else {
        Scroll(this.scrollController) {
          Column({ space: 12 }) {
            if (!this.hasCare) {
              this.petBanner()
            }
            ForEach(this.messages, (item: Message, index: number) => {
              if (index === 0 || formatDate(this.messages[index - 1].createdAt) !== formatDate(item.createdAt)) {
                Text(formatDate(item.createdAt) === formatDate(Date.now()) ? '今天' : formatDate(item.createdAt))
                  .width('100%').textAlign(TextAlign.Center).fontSize(11).fontColor(MUTED).margin({ top: 8, bottom: 2 })
              }
              this.bubble(item)
            }, (item: Message) => item.id)
            if (this.replying) {
              Row({ space: 12 }) {
                this.chatAvatar()
                Text(this.replyText !== '' ? this.replyText : '…').fontSize(15).lineHeight(22).fontColor(INK)
                  .backgroundColor(WHITE).borderRadius(17).padding(13).constraintSize({ maxWidth: '83%' })
              }.width('100%').alignItems(VerticalAlign.Top)
            }
            if (this.canRetry) {
              Text('重试回复').id('chat-retry').fontColor(MOSS).fontSize(14).padding(8)
                .onClick(() => { this.onRetry(); })
            }
          }.width('100%').padding({ top: 8, bottom: 16, left: 21, right: 21 })
        }.layoutWeight(1).width('100%').scrollBar(BarState.Off).align(Alignment.TopStart)
      }
      if (this.attachedRecallId !== '') {
        Column() {
          this.recallQuote(this.findMoment(this.attachedRecallId), 'recall-quote-draft', true)
        }.width('100%').padding({ left: 24, right: 24 })
      } else if (this.attachedSharedMemory !== '') {
        Column() {
          this.sharedMemoryQuote(this.attachedSharedMemory, 'shared-memory-draft', true)
        }.width('100%').padding({ left: 24, right: 24 })
      } else if (this.attachedCare !== '') {
        Column() {
          this.careQuote(this.attachedCare, 'care-quote-draft', true)
        }.width('100%').padding({ left: 24, right: 24 })
      }
      Column() {
        Row({ space: 1 }) {
          Button({ type: ButtonType.Circle }) {
            Image($r('app.media.icon_plus')).width(21).height(21).objectFit(ImageFit.Contain)
          }.id('chat-capture').accessibilityText('添加随记').width(44).height(44).backgroundColor(Color.Transparent)
            .onClick(() => { this.onCapture(); })
          TextInput({ text: this.draft, placeholder: `跟${this.partner}说句话…` }).id('chat-input').layoutWeight(1).height(43)
            .padding({ left: 3, right: 2 }).backgroundColor(Color.Transparent).fontColor(INK).placeholderColor(MUTED).fontSize(15)
            .onChange((value: string) => { this.onDraftChange(value); })
            .onSubmit(() => { this.onSend(); })
          Button({ type: ButtonType.Circle }) {
            Image($r('app.media.icon_mic')).width(19).height(19).objectFit(ImageFit.Contain)
          }.id('chat-mic').accessibilityText('语音转文字').width(38).height(44).backgroundColor(Color.Transparent)
            .onClick(() => { this.onVoice(); })
          Button({ type: ButtonType.Circle }) {
            if (this.replying) {
              Row().width(10).height(10).backgroundColor('#FFFFFF').borderRadius(2)
            } else {
              Image($r('app.media.icon_send')).width(17).height(17).objectFit(ImageFit.Contain)
            }
          }.id('chat-send').accessibilityText(this.replying ? '停止' : '发送')
            .width(41).height(41).backgroundColor(MOSS)
            .enabled(this.ready && (this.replying || this.canSend))
            .onClick(() => {
              if (this.replying) {
                this.onStop();
              } else {
                this.onSend();
              }
            })
        }.width('100%').height(51).padding({ left: 1, right: 5 }).backgroundColor(WHITE).borderRadius(24)
          .border({ width: 1, color: LINE })
      }.padding({ left: 21, right: 21, top: 7, bottom: 17 }).width('100%')
    }.height('100%').width('100%')
  }
}
