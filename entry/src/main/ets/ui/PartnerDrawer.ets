import type { Partner, Session } from '../models/CompanionModels';
import { INK, MOSS, MUTED, NOTE, PAPER, SAGE } from './Theme';

@Component
export struct PartnerAvatar {
  @Prop diameter: number = 36;
  @Prop cool: boolean = false;

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Row().width(this.diameter * 0.32).height(this.diameter * 0.56).borderRadius(this.diameter * 0.05)
        .backgroundColor('#59FFFDFA').rotate({ angle: 17 })
        .translate({ y: -this.diameter * 0.06 })
      Row().width(this.diameter * 0.83).height(this.diameter * 0.10).borderRadius(this.diameter * 0.03)
        .backgroundColor('#293F6553').rotate({ angle: -16 })
    }.width(this.diameter).height(this.diameter).borderRadius(this.diameter / 2).clip(true)
      .linearGradient({ angle: 122, colors: this.cool ?
        [['#B1C8CE', 0.118], ['#EAF0EA', 0.535], ['#8CA3AD', 0.906]] :
        [['#91A48A', 0.118], ['#F5E1AC', 0.535], ['#C7B091', 0.906]] })
  }
}

@Component
export struct PartnerDrawer {
  @Prop partners: Partner[] = [];
  @Prop sessions: Session[] = [];
  @Prop activePartnerId: string = '';
  @Prop activeSessionId: string = '';
  @Prop search: string = '';
  @Prop canCreateSession: boolean = false;
  onClose: () => void = () => {};
  onSelectPartner: (id: string) => void = () => {};
  onEditPartner: (id: string) => void = () => {};
  onCreateSession: () => void = () => {};
  onOpenPractice: () => void = () => {};
  onSearchChange: (value: string) => void = () => {};
  onSelectSession: (id: string) => void = () => {};

  build() {
    Column({ space: 13 }) {
      Row() {
        Text('伙伴').fontSize(21).fontWeight(FontWeight.Medium).fontColor(INK).layoutWeight(1)
        Button({ type: ButtonType.Circle }) {
          Image($r('app.media.icon_close')).width(20).height(20).objectFit(ImageFit.Contain)
        }.id('drawer-close').width(44).height(44).accessibilityText('关闭').backgroundColor(Color.Transparent)
          .onClick(() => { this.onClose(); })
      }.width('100%')
      Scroll() {
        Row({ space: 10 }) {
          ForEach(this.partners, (item: Partner) => {
            Column({ space: 8 }) {
              PartnerAvatar({ diameter: 36, cool: item.id !== 'he' })
              Text(item.name).fontSize(12).fontColor(INK).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            }.id(`partner-select-${item.id}`).width(72).height(78).justifyContent(FlexAlign.Center)
              .borderRadius(12).backgroundColor(this.activePartnerId === item.id ? SAGE : Color.Transparent)
              .onClick(() => { this.onSelectPartner(item.id); })
          }, (item: Partner) => `${item.id}-${item.name}`)
          Column({ space: 8 }) {
            Stack() {
              Image($r('app.media.icon_add_partner')).width(18).height(18).objectFit(ImageFit.Contain)
            }.width(36).height(36).borderRadius(18).backgroundColor(NOTE)
            Text('创建伙伴').fontSize(12).fontColor(INK)
          }.id('partner-add').height(78).width(75).justifyContent(FlexAlign.Center)
            .onClick(() => { this.onEditPartner(''); })
        }.height(78)
      }.width('100%').height(78).scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
      Button('＋ 新对话', { type: ButtonType.Capsule }).id('session-add')
        .fontColor('#FFFFFF').fontWeight(FontWeight.Medium).fontSize(15).backgroundColor(MOSS)
        .height(44).width('100%').margin({ top: 9 })
        .enabled(this.canCreateSession).onClick(() => { this.onCreateSession(); })
      Button({ type: ButtonType.Normal }) {
        Text('沟通练习').fontSize(14).fontColor(INK).fontWeight(FontWeight.Medium).width('100%')
      }.id('practice-open').accessibilityText('沟通练习').width('100%').height(44)
        .backgroundColor(NOTE).borderRadius(12).padding({ left: 13, right: 13 })
        .onClick(() => { this.onOpenPractice(); })
      Row({ space: 8 }) {
        Image($r('app.media.icon_search')).width(16).height(16).objectFit(ImageFit.Contain)
        TextInput({ text: this.search, placeholder: '搜索对话' }).id('session-search').height(42).layoutWeight(1)
          .padding({ left: 3, right: 5 }).fontSize(13).backgroundColor(Color.Transparent).fontColor(INK)
          .placeholderColor(MUTED).onChange((value: string) => { this.onSearchChange(value); })
      }.width('100%').height(42).backgroundColor(NOTE).borderRadius(12).padding({ left: 13, right: 7 })
      Text('最近对话').fontWeight(FontWeight.Medium).fontSize(13).fontColor(MUTED).margin({ top: 12 })
      Scroll() {
        Column({ space: 5 }) {
          ForEach(this.sessions, (item: Session) => {
            Text(item.title !== '' ? item.title : '新对话').id(`session-${item.id}`).fontSize(14).fontColor(INK)
              .padding({ left: 12, right: 12 }).height(45).width('100%').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              .backgroundColor(this.activeSessionId === item.id ? SAGE : Color.Transparent).borderRadius(10)
              .onClick(() => { this.onSelectSession(item.id); })
          }, (item: Session) => `${item.id}-${item.title}`)
          Button('编辑伙伴', { type: ButtonType.Capsule }).id('partner-edit').fontColor(MOSS).fontSize(14).height(44)
            .backgroundColor(Color.Transparent).margin({ top: 15 })
            .onClick(() => { this.onEditPartner(this.activePartnerId); })
        }.width('100%')
      }.layoutWeight(1).width('100%').scrollBar(BarState.Off).align(Alignment.TopStart)
    }.width('100%').height('100%').alignItems(HorizontalAlign.Start).backgroundColor(PAPER)
      .padding({ left: 22, right: 22, top: 10, bottom: 20 })
  }
}
