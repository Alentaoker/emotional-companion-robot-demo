import type { Message, Moment } from '../models/CompanionModels';
import { asPhotoUri, formatDate } from './DisplayFormat';
import { PartnerAvatar } from './PartnerDrawer';
import { INK, MOSS, MUTED, NOTE, SAGE, WHITE } from './Theme';

@Component
export struct ChatScreen {
  @Prop messages: Message[] = [];
  @Prop moments: Moment[] = [];
  @Prop coolAvatar: boolean = false;
  @Prop ready: boolean = false;
  @Prop replying: boolean = false;
  @Prop replyText: string = '';
  @Prop canRetry: boolean = false;
  @Prop readingMessage: string = '';
  @Prop attachedRecallId: string = '';
  @Prop attachedSharedMemory: string = '';
  @Prop draft: string = '';
  @Prop canSend: boolean = false;
  scrollController: Scroller = new Scroller();

  onClearRecall: () => void = () => {};
  onClearSharedMemory: () => void = () => {};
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
      if (item?.photoPath) {
        Image(asPhotoUri(item.photoPath)).id(`${identifier}-photo`).width(40).height(40)
          .objectFit(ImageFit.Cover).borderRadius(8)
      } else {
        Image($r('app.media.icon_note')).width(19).height(19).objectFit(ImageFit.Contain)
      }
      Column({ space: 2 }) {
        Text(item ? `${formatDate(item.createdAt)}的随记` : '原随记已不可用')
          .fontSize(12).lineHeight(17).fontColor(MOSS).maxLines(1)
        if (item) {
          Text(item.text || (editing ? '照片将随消息发送' : '照片'))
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
  bubble(item: Message) {
    Row({ space: 12 }) {
      if (item.role !== 'user') {
        Column() {
          PartnerAvatar({ diameter: 31, cool: this.coolAvatar })
        }.padding({ top: 4 })
      }
      Column({ space: 2 }) {
        if (item.recallMomentId) {
          this.recallQuote(this.findMoment(item.recallMomentId), `recall-quote-${item.id}`, false)
        } else if (item.sharedMemoryText) {
          this.sharedMemoryQuote(item.sharedMemoryText, `shared-memory-quote-${item.id}`, false)
        }
        Text(item.content).fontSize(15).lineHeight(22).fontColor(INK).copyOption(CopyOptions.LocalDevice)
          .padding({ left: 14, right: 14, top: 10, bottom: 10 })
          .backgroundColor(item.role === 'user' ? SAGE : WHITE).borderRadius(17)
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
        Column({ space: 22 }) {
          PartnerAvatar({ diameter: 66, cool: this.coolAvatar })
          Text(this.ready ? '想和我说点什么？' : '正在打开随身资料…')
            .fontSize(20).fontColor(INK).textAlign(TextAlign.Center)
        }.layoutWeight(1).width('100%').justifyContent(FlexAlign.Center).padding({ bottom: 75 })
      } else {
        Scroll(this.scrollController) {
          Column({ space: 12 }) {
            ForEach(this.messages, (item: Message, index: number) => {
              if (index === 0 || formatDate(this.messages[index - 1].createdAt) !== formatDate(item.createdAt)) {
                Text(formatDate(item.createdAt) === formatDate(Date.now()) ? '今天' : formatDate(item.createdAt))
                  .width('100%').textAlign(TextAlign.Center).fontSize(11).fontColor(MUTED).margin({ top: 8, bottom: 2 })
              }
              this.bubble(item)
            }, (item: Message) => item.id)
            if (this.replying) {
              Row({ space: 12 }) {
                PartnerAvatar({ diameter: 31, cool: this.coolAvatar })
                Text(this.replyText !== '' ? this.replyText : '…').fontSize(15).lineHeight(22).fontColor(INK)
                  .backgroundColor(WHITE).borderRadius(17).padding(13).constraintSize({ maxWidth: '83%' })
              }.width('100%').alignItems(VerticalAlign.Top)
            }
            if (this.canRetry) {
              Text('重试回复').id('chat-retry').fontColor(MOSS).fontSize(14).padding(8)
                .onClick(() => { this.onRetry(); })
            }
          }.width('100%').padding({ top: 8, bottom: 16, left: 22, right: 22 })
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
      }
      Column() {
        Row({ space: 1 }) {
          Button({ type: ButtonType.Circle }) {
            Image($r('app.media.icon_plus')).width(21).height(21).objectFit(ImageFit.Contain)
          }.id('chat-capture').accessibilityText('添加随记').width(44).height(44).backgroundColor(Color.Transparent)
            .onClick(() => { this.onCapture(); })
          TextInput({ text: this.draft, placeholder: '说点什么…' }).id('chat-input').layoutWeight(1).height(43)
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
      }.padding({ left: 21, right: 21, top: 7, bottom: 17 }).width('100%')
    }.height('100%').width('100%')
  }
}
