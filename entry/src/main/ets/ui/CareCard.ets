// SPDX-License-Identifier: AGPL-3.0-or-later
import { common } from '@kit.AbilityKit';
import { recallPhotoExists } from '../infrastructure/media/RecallPhoto';
import { CareCardData } from '../models/CareModels';
import { Moment } from '../models/CompanionModels';
import { safeSearchUrl, SearchSource } from '../models/SearchModels';
import { asPhotoUri, formatDate } from './DisplayFormat';
import { PartnerAvatar, PetScene } from './PetArt';
import { INK, LINE, MOSS, MUTED, NOTE, SAGE, WHITE } from './Theme';

export function careLead(card: CareCardData, stage: string): string {
  if (card.kind === 'interest' && stage === 'result') {
    return '你最近几次记录都提到了' + card.title + '。我帮你留意了一下。';
  }
  if (card.moment?.photoPath && !recallPhotoExists(card.moment.photoPath)) {
    return card.title + '，你记下了这段随记。现在读起来是什么感觉？';
  }
  return card.lead;
}

@Component
export struct CareCard {
  @Prop @Watch('resetCard') card: CareCardData = new CareCardData();
  @Prop partner: string = '小禾';
  @Prop petId: number = 0;
  @Prop folded: boolean = false;
  @Prop stage: string = '';
  @Prop summary: string = '';
  @Prop sources: SearchSource[] = [];
  @Prop searchAllowed: boolean = false;
  onAction: (action: string) => void = () => {};
  onEdit: (value: string) => boolean = () => false;
  @State private why: boolean = false;
  @State private editing: boolean = false;
  @State private query: string = '';
  @State private editError: string = '';
  @State private sourceError: string = '';
  private scroll: Scroller = new Scroller();

  private resetCard(): void {
    this.why = false;
    this.editing = false;
    this.query = '';
    this.editError = '';
    this.sourceError = '';
    if (!this.folded) {
      this.scroll.scrollEdge(Edge.Top);
    }
  }

  private beginEdit(): void {
    this.query = this.card.query;
    this.editError = '';
    this.editing = true;
  }

  private confirmEdit(): void {
    const value = this.query.trim();
    if (!value) {
      this.editError = '请先填写搜索词。';
    } else if (!this.onEdit(value)) {
      this.editError = '这个搜索词暂时不能用，请避开敏感内容或个人信息。';
    } else {
      this.editing = false;
      this.editError = '';
    }
  }

  private async openSource(url: string): Promise<void> {
    if (!safeSearchUrl(url)) {
      this.sourceError = '这个来源地址无法打开。';
      return;
    }
    this.sourceError = '';
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await context.startAbility({ action: 'ohos.want.action.viewData', entities: ['entity.system.browsable'], uri: url });
    } catch (_error) {
      this.sourceError = '没能打开浏览器，稍后再试。';
    }
  }

  private failure(): string {
    switch (this.stage) {
      case 'network': return '没连上网。这条先放一放，稍后可以重试。';
      case 'auth': return '搜索服务鉴权失败，去设置检查一下 API Key？';
      case 'config': return '服务还没配置好，去设置检查一下？';
      case 'quota': return '搜索服务配额不足，今天先不搜了。';
      case 'length': return '百度搜索最多支持 36 个汉字，请缩短搜索词。';
      case 'empty': return '没找到相关内容。换个搜索词试试？';
      case 'digest': return '整理没成功，稍后再试。';
      case 'storage': return '没能保存本次关怀状态，请检查手机存储空间。';
      default: return '';
    }
  }

  @Builder
  heading() {
    Row({ space: 8 }) {
      PartnerAvatar({ diameter: 24, petId: this.petId })
      Text(this.partner).fontSize(14).fontWeight(FontWeight.Medium).fontColor(INK)
        .constraintSize({ maxWidth: '30%' }).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      Text('关怀').fontSize(11).fontColor(MOSS).fontWeight(FontWeight.Medium)
        .padding({ left: 10, right: 10, top: 3, bottom: 3 }).backgroundColor(SAGE).borderRadius(12)
      Blank()
      if (this.card.kind === 'interest') {
        Column() {
          PetScene({ petId: this.petId, sceneHeight: 49 })
        }.width('35%').constraintSize({ maxWidth: 110 }).height(49).flexShrink(1).borderRadius(12).clip(true)
      }
      Button({ type: ButtonType.Circle }) {
        Image($r('app.media.icon_close')).width(19).height(19).objectFit(ImageFit.Contain)
      }.width(44).height(44).backgroundColor(Color.Transparent).margin({ right: -12 })
        .accessibilityText('收起关怀').id('care-dismiss').onClick(() => { this.onAction('dismiss'); })
    }.width('100%').padding({ top: 5, bottom: 6 })
  }

  @Builder
  anniversary(item: Moment) {
    Row({ space: 12 }) {
      if (recallPhotoExists(item.photoPath)) {
        Image(asPhotoUri(item.photoPath)).id('care-photo').width(62).height(62).borderRadius(11).objectFit(ImageFit.Cover)
      }
      Column({ space: 4 }) {
        Text(formatDate(item.createdAt)).fontSize(12).fontColor(MUTED)
        if (item.text.trim() !== '') {
          Text(item.text).fontSize(14).lineHeight(21).fontColor(INK).copyOption(CopyOptions.LocalDevice)
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }.width('100%').margin({ top: 12 })
  }

  @Builder
  primary(label: string, action: string) {
    Button(label, { type: ButtonType.Capsule }).id('care-' + action)
      .fontColor(WHITE).fontSize(14).fontWeight(FontWeight.Medium).backgroundColor(MOSS)
      .constraintSize({ minWidth: 114 }).height(40)
      .onClick(() => { this.onAction(action === 'close' ? 'dismiss' : action); })
  }

  @Builder
  secondary(label: string, action: string) {
    Button(label, { type: ButtonType.Capsule }).id('care-' + action).fontSize(14)
      .fontColor(MUTED).height(40).backgroundColor(Color.Transparent)
      .onClick(() => { this.onAction(action); })
  }

  @Builder
  actions() {
    Row({ space: 9 }) {
      if (this.card.kind !== 'interest' || this.stage === 'result') {
        this.primary('聊聊这段', 'discuss')
        if (this.card.kind === 'interest') {
          this.secondary('不感兴趣', 'decline')
        }
      } else if (this.stage === 'searching' || this.stage === 'sorting') {
        LoadingProgress().width(20).height(20).color(MOSS)
        Text(this.stage === 'searching' ? '正在帮你留意…' : '搜到了，正在整理…')
          .id('care-progress').layoutWeight(1).fontSize(14).fontColor(MOSS)
        this.secondary('取消', 'cancel')
      } else if (this.stage === 'config') {
        this.primary('去设置', 'settings')
      } else if (this.stage === 'auth') {
        this.primary('去设置', 'service')
        if (this.searchAllowed) {
          this.secondary('重试', 'retry')
        }
      } else if (this.stage === 'digest') {
        this.primary('重试', 'retry')
      } else if (this.stage === 'quota' || this.stage === 'storage' || !this.searchAllowed) {
        this.primary('收起', 'close')
      } else if (this.stage === 'empty' || this.stage === 'length') {
        Button('修改搜索词', { type: ButtonType.Capsule }).id('care-change-query')
          .fontColor(WHITE).fontSize(14).backgroundColor(MOSS).height(40)
          .onClick(() => { this.beginEdit(); })
      } else if (this.stage !== '') {
        this.primary('重试', 'retry')
      } else {
        this.primary('搜一下', 'search')
        this.secondary('不感兴趣', 'decline')
      }
    }.width('100%').margin({ top: 14 })
  }

  @Builder
  queryEditor() {
    Row({ space: 6 }) {
      TextInput({ text: this.query, placeholder: '搜索词' }).id('care-query-input').layoutWeight(1).maxLength(60)
        .backgroundColor(Color.Transparent).fontColor(INK).fontSize(14).padding({ left: 10, right: 2 })
        .onChange((value: string) => { this.query = value; this.editError = ''; })
        .onSubmit(() => { this.confirmEdit(); })
      Text(this.query.length + ' / 60').fontSize(12).fontColor(MUTED).margin({ right: 10 })
    }.width('100%').borderRadius(12).border({ width: 1, color: MOSS }).margin({ top: 10 })
    if (this.editError !== '') {
      Text(this.editError).fontColor('#914737').fontSize(12).lineHeight(18).margin({ top: 6 })
    }
    Row({ space: 10 }) {
      Button('确认').id('care-query-confirm').width(108).height(40).backgroundColor(MOSS).fontColor(WHITE)
        .fontSize(14).onClick(() => { this.confirmEdit(); })
      Button('取消').id('care-query-cancel').height(40).backgroundColor(Color.Transparent).fontColor(MOSS)
        .fontSize(14).onClick(() => { this.editing = false; })
    }.width('100%').margin({ top: 12 })
  }

  @Builder
  queryInfo() {
    Row({ space: 8 }) {
      Text('搜索词').fontColor(MUTED).fontSize(12)
      Text(this.card.query).id('care-query').fontSize(14).lineHeight(21).fontColor(INK)
        .copyOption(CopyOptions.LocalDevice).layoutWeight(1).padding({ top: 9, bottom: 9 })
      if (this.stage === '' && this.searchAllowed) {
        Text('修改').fontSize(13).fontColor(MOSS).fontWeight(FontWeight.Medium)
          .id('care-edit-query').width(44).height(42).textAlign(TextAlign.Center)
          .onClick(() => { this.beginEdit(); })
      }
    }.width('100%').padding({ left: 12, right: 8 }).backgroundColor(NOTE).borderRadius(11).margin({ top: 8 })
    if (this.failure() !== '') {
      Text(this.failure()).id('care-failure').fontColor(MUTED).fontSize(13).lineHeight(20).margin({ top: 12 })
    }
  }

  @Builder
  results() {
    Text(this.summary).id('care-summary').fontColor(INK).fontSize(14).lineHeight(23)
      .copyOption(CopyOptions.LocalDevice).margin({ top: 10, bottom: 5 })
    ForEach(this.sources.slice(0, 3), (source: SearchSource, index: number) => {
      if (safeSearchUrl(source.url)) {
        Row({ space: 8 }) {
          Text(index === 0 ? '来源' : '').width(30).fontSize(12).fontColor(MUTED)
          Column({ space: 2 }) {
            Text(source.title + '  ↗').fontColor(MOSS).fontSize(13).lineHeight(20)
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            if (source.date) {
              Text('信息日期 ' + source.date).fontSize(11).fontColor(MUTED)
            }
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        }.width('100%').id('care-source-' + index).constraintSize({ minHeight: 40 })
          .padding({ top: 5, bottom: 5 }).onClick(() => { void this.openSource(source.url); })
      }
    }, (source: SearchSource) => source.url)
    if (this.sourceError !== '') {
      Text(this.sourceError).fontSize(12).fontColor(MUTED)
    }
    Text('搜索词   ' + this.card.query).fontColor(MUTED).fontSize(12).lineHeight(19)
      .copyOption(CopyOptions.LocalDevice).id('care-result-query')
  }

  @Builder
  reason() {
    if (this.why) {
      Divider().color(LINE).margin({ top: 10, bottom: 10 })
      Text(this.card.reason).fontSize(13).fontColor(MUTED).lineHeight(21).copyOption(CopyOptions.LocalDevice)
    }
    Row() {
      Text(this.why ? '收起说明  ︿' : '为什么看到这条  ›').id('care-why')
        .fontSize(12).height(38).fontColor(MUTED).onClick(() => {
          this.why = !this.why;
        })
      Blank()
      if (this.why) {
        Text('去设置  ›').id('care-why-settings').fontSize(13).height(38).fontColor(MOSS)
          .onClick(() => { this.onAction('settings'); })
      }
    }.width('100%')
  }

  build() {
    Column() {
      if (this.folded) {
        Row({ space: 10 }) {
          PartnerAvatar({ diameter: 25, petId: this.petId })
          Text(careLead(this.card, this.stage).slice(0, 20)).fontColor(MOSS).fontSize(13).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          Text('﹀').fontColor(MOSS).fontSize(15)
        }.id('care-expand').width('100%').height(51).padding({ left: 14, right: 14 }).backgroundColor(WHITE)
          .borderRadius(18).onClick(() => { this.onAction('expand'); })
      } else {
        Scroll(this.scroll) {
          Column() {
            this.heading()
            Text(careLead(this.card, this.stage)).id('care-lead').fontColor(INK).fontSize(15).lineHeight(24)
              .fontWeight(FontWeight.Medium).copyOption(CopyOptions.LocalDevice)
            if (this.card.moment) {
              this.anniversary(this.card.moment)
            }
            if (this.card.kind === 'interest') {
              if (this.stage === 'result') {
                this.results()
              } else if (this.editing) {
                this.queryEditor()
              } else {
                this.queryInfo()
              }
            }
            if (!this.editing) {
              this.actions()
              if (this.card.firstSearch && this.stage === '') {
                Text('点击后才会联网，搜索词就是上面这行字。').fontSize(12).lineHeight(18)
                  .fontColor(MUTED).margin({ top: 10 })
              }
            }
            this.reason()
          }.width('100%').padding({ left: 17, right: 17, bottom: 3 }).alignItems(HorizontalAlign.Start)
            .onAreaChange((oldArea: Area, newArea: Area) => {
              if (this.why && Number(newArea.height) > Number(oldArea.height)) {
                this.scroll.scrollEdge(Edge.Bottom);
              }
            })
        }.width('100%').constraintSize({ maxHeight: '48%' }).id('care-card').backgroundColor(WHITE)
          .borderRadius(22).border({ width: 1, color: LINE }).clip(true).scrollBar(BarState.Auto)
      }
    }.width('100%').padding({ left: 20, right: 20, top: 5, bottom: 6 })
  }
}
