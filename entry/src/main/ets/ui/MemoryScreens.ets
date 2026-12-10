import type { Moment } from '../models/CompanionModels';
import { asPhotoUri, formatDate, formatTime } from './DisplayFormat';
import { INK, LINE, MOSS, MUTED, NOTE, SAGE, WHITE } from './Theme';

@Extend(Button)
function memoryPrimaryAction() {
  .fontColor('#FFFFFF').fontWeight(FontWeight.Medium).fontSize(15).backgroundColor(MOSS).height(46)
}

@Component
export struct JournalScreen {
  @Prop targetId: string = '';
  private journalScroll: Scroller = new Scroller();
  @Prop moments: Moment[] = [];
  onAdd: () => void = () => {};

  build() {
    Scroll(this.journalScroll) {
      Column({ space: 18 }) {
        if (this.moments.length === 0) {
          Column({ space: 14 }) {
            Stack() {
              Image($r('app.media.icon_edit_active')).width(24).height(24).objectFit(ImageFit.Contain)
            }.width(52).height(52).backgroundColor(SAGE).borderRadius(26)
            Text('还没有随记').fontSize(17).fontColor(INK)
            Button('记一条', { type: ButtonType.Capsule }).id('journal-empty-add')
              .height(42).padding({ left: 23, right: 23 }).fontSize(14).fontColor(MOSS).backgroundColor(NOTE)
              .onClick(() => { this.onAdd(); })
          }.width('100%').padding({ top: 110, bottom: 28 })
        }
        ForEach(this.moments, (item: Moment, index: number) => {
          Column({ space: 9 }) {
            if (index === 0 || formatDate(this.moments[index - 1].createdAt) !== formatDate(item.createdAt)) {
              Text(formatDate(item.createdAt) === formatDate(Date.now()) ? '今天' : formatDate(item.createdAt))
                .fontSize(15).fontWeight(FontWeight.Medium).fontColor(INK).margin({ bottom: 6 })
            }
            Text(formatTime(item.createdAt)).fontColor(MUTED).fontSize(12)
            if (item.photoPath !== '') {
              Image(asPhotoUri(item.photoPath)).width('100%').aspectRatio(1.52).objectFit(ImageFit.Cover)
                .borderRadius(16).clip(true)
            }
            if (item.text !== '') {
              Text(item.text).fontSize(16).lineHeight(24).fontColor(INK).copyOption(CopyOptions.LocalDevice)
                .margin({ top: item.photoPath !== '' ? 7 : 0 })
            }
            if (index < this.moments.length - 1) {
              Divider().color(LINE).margin({ top: 13 })
            }
          }.id(`moment-${item.id}`).width('100%').alignItems(HorizontalAlign.Start)
        }, (item: Moment) => item.id)
      }.width('100%').padding({ left: 24, right: 24, top: 14, bottom: 24 })
    }.height('100%').width('100%').scrollBar(BarState.Off).align(Alignment.TopStart)
      .id('journal-scroll').onAppear(() => {
        if (this.targetId) {
          setTimeout(() => {
            try {
              const ui = this.getUIContext();
              const utils = ui.getComponentUtils();
              const target = utils.getRectangleById('moment-' + this.targetId);
              const viewport = utils.getRectangleById('journal-scroll');
              this.journalScroll.scrollTo({ xOffset: 0, yOffset: Math.max(0,
                ui.px2vp(target.windowOffset.y - viewport.windowOffset.y) - 12) });
            } catch (_) {
              // The journal may already have been closed.
            }
          }, 85);
        }
      })
  }
}

@Component
export struct RecallScreen {
  @Prop recallItems: Moment[] = [];
  @Prop canShuffle: boolean = false;
  onShuffle: () => void = () => {};
  onDiscuss: (item: Moment) => void = () => {};
  onOpenJournal: () => void = () => {};

  @Builder
  recallMoment(item: Moment) {
    Column() {
      Scroll() {
        Column({ space: 12 }) {
          if (item.photoPath !== '') {
            Image(asPhotoUri(item.photoPath)).id('recall-photo').width('100%').aspectRatio(0.8)
              .objectFit(ImageFit.Cover).borderRadius(18).clip(true)
            Text(formatDate(item.createdAt)).fontColor(MUTED).fontSize(13).lineHeight(19).margin({ top: 8 })
            if (item.text !== '') {
              Text(item.text).id('recall-content').fontColor(INK).fontSize(22).lineHeight(31)
                .copyOption(CopyOptions.LocalDevice)
            }
          } else {
            Column({ space: 15 }) {
              Text(formatDate(item.createdAt)).fontSize(13).lineHeight(19).fontColor(MUTED)
              Text(item.text).id('recall-content').fontSize(23).lineHeight(34).fontColor(INK)
                .copyOption(CopyOptions.LocalDevice)
            }.width('100%').constraintSize({ minHeight: 315 }).justifyContent(FlexAlign.Center)
              .alignItems(HorizontalAlign.Start).padding({ left: 26, right: 26, top: 42, bottom: 42 })
              .backgroundColor(NOTE).borderRadius(18).margin({ top: 35 })
          }
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: 14 })
      }.layoutWeight(1).width('100%').scrollBar(BarState.Off).align(Alignment.TopStart)
      Row({ space: 16 }) {
        Button('换一个', { type: ButtonType.Capsule }).id('recall-next').memoryPrimaryAction()
          .enabled(this.canShuffle).onClick(() => { this.onShuffle(); })
          .height(49).layoutWeight(1)
        Button('聊聊这段', { type: ButtonType.Capsule }).id('recall-chat').fontColor(MOSS).fontSize(15).height(49)
          .backgroundColor(NOTE).layoutWeight(1).onClick(() => { this.onDiscuss(item); })
      }.width('100%').padding({ top: 11, bottom: 18 })
    }.width('100%').height('100%').alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      if (this.recallItems.length > 0) {
        ForEach(this.recallItems, (item: Moment) => { this.recallMoment(item); }, (item: Moment) => item.id)
      } else {
        Column({ space: 14 }) {
          Stack() {
            Image($r('app.media.icon_photo')).width(24).height(24).objectFit(ImageFit.Contain)
          }.width(52).height(52).backgroundColor(NOTE).borderRadius(26)
          Text('还没有回忆').fontSize(17).fontColor(INK)
          Button('去写随记', { type: ButtonType.Capsule }).id('recall-empty-journal').height(42)
            .padding({ left: 23, right: 23 }).fontColor(MOSS).fontSize(14).backgroundColor(NOTE)
            .onClick(() => { this.onOpenJournal(); })
        }.width('100%').padding({ top: 110 })
      }
    }.height('100%').width('100%').padding({ left: 24, right: 24, top: 14, bottom: 1 })
  }
}

@Component
export struct SharedMemorySheet {
  @Prop preview: string = '';
  onClose: () => void = () => {};
  onUseMemory: () => void = () => {};

  build() {
    Column({ space: 12 }) {
      Row() {
        Text('共同回忆').fontSize(23).fontColor(INK).fontWeight(FontWeight.Medium).layoutWeight(1)
        Button({ type: ButtonType.Circle }) {
          Image($r('app.media.icon_close')).width(20).height(20).objectFit(ImageFit.Contain)
        }.id('panel-close').width(44).height(44).accessibilityText('关闭').backgroundColor(Color.Transparent)
          .onClick(() => { this.onClose(); })
      }.width('100%')
      if (this.preview === '') {
        Text('最近还没有随记。').fontSize(15).fontColor(MUTED).layoutWeight(1)
      } else {
        Scroll() {
          Column({ space: 8 }) {
            ForEach(this.preview.split('\n').filter((line: string) => line !== '' && !line.startsWith('# ')),
              (line: string) => {
                Text(line.replace(/^#{2,3} /, '').replace(/^- /, ''))
                  .fontSize(line.startsWith('## ') ? 17 : 14).lineHeight(line.startsWith('## ') ? 24 : 21)
                  .fontWeight(line.startsWith('#') ? FontWeight.Medium : FontWeight.Normal)
                  .fontColor(line.startsWith('#') ? MOSS : INK).width('100%')
              }, (line: string, index: number) => `${index}-${line}`)
          }.id('shared-memory-preview').width('100%').alignItems(HorizontalAlign.Start)
        }.layoutWeight(1).width('100%').align(Alignment.TopStart).scrollBar(BarState.Off)
        Button('带进对话', { type: ButtonType.Capsule }).id('shared-memory-attach').memoryPrimaryAction().width('100%')
          .onClick(() => { this.onUseMemory(); })
      }
    }.width('100%').height('100%').padding({ left: 24, right: 24, top: 10, bottom: 24 }).backgroundColor(WHITE)
      .borderRadius({ topLeft: 24, topRight: 24 })
  }
}
