import { CarePreferences, CareSource, CareTopic } from '../models/CareModels';
import { formatDate } from './DisplayFormat';
import { INK, LINE, MOSS, MUTED, NOTE, SAGE, WHITE } from './Theme';

@Component
export struct CareSettings {
  @Link prefs: CarePreferences;
  @Prop ready: boolean = false;
  @Prop configured: boolean = false;
  @Prop provider: string = '';
  @Prop used: number = 0;
  onOpen: (page: string) => void = () => {};
  onDisable: () => void = () => {};

  private mode(value: string): void {
    if (value === 'auto' && this.prefs.mode !== 'auto') {
      this.getUIContext().showAlertDialog({
        title: '开启自动搜索？',
        message: '开启后，打开 App 时伙伴会自动用卡片上显示的查询词联网搜索，并把搜索摘录发给你的对话服务整理成摘要。随记原文不会发给搜索服务。确定开启？',
        primaryButton: { value: '取消', action: () => {} },
        secondaryButton: { value: '开启', action: () => { this.prefs.mode = 'auto'; } }
      });
    } else {
      this.prefs.mode = value;
    }
  }

  @Builder
  option(label: string, key: string, hours: number = 0) {
    Text(label).id('care-option-' + key).fontSize(13).fontColor(MOSS).textAlign(TextAlign.Center)
      .backgroundColor((hours ? this.prefs.idleHours === hours : this.prefs.mode === key) ? WHITE : Color.Transparent)
      .fontWeight(FontWeight.Medium).height(36).layoutWeight(1).borderRadius(11)
      .onClick(() => {
        if (hours) {
          this.prefs.idleHours = hours;
        } else {
          this.mode(key);
        }
      })
  }

  @Builder
  link(title: string, label: string, key: string) {
    Row() {
      Text(title).fontSize(15).fontWeight(FontWeight.Medium).fontColor(INK)
      Blank()
      Text(label + '   ›').fontSize(14).fontColor(MOSS)
    }.id('care-open-' + key).width('100%').height(44).onClick(() => { this.onOpen(key); })
  }

  @Builder
  step(delta: number) {
    Button(delta < 0 ? '−' : '＋', { type: ButtonType.Circle }).id(delta < 0 ? 'care-minus' : 'care-plus')
      .width(36).height(36).fontSize(17).backgroundColor(SAGE).fontColor(MOSS)
      .enabled(this.prefs.dailyLimit + delta >= 1 && this.prefs.dailyLimit + delta <= 5)
      .onClick(() => { this.prefs.dailyLimit += delta; })
  }

  build() {
    Column({ space: 12 }) {
      Row() {
        Text('主动关怀').fontColor(INK).fontSize(16).fontWeight(FontWeight.Medium)
        Blank()
        Toggle({ type: ToggleType.Switch, isOn: this.prefs.enabled }).id('care-enabled').selectedColor(MOSS)
          .onChange((value: boolean) => {
            this.prefs.enabled = value;
            if (!value) {
              this.onDisable();
            }
          })
      }.width('100%')
      Text('打开 App 时，伙伴可能递上一张关怀卡片。不会发系统通知。').fontSize(13).lineHeight(20).fontColor(MUTED)
      Divider().color(LINE)
      if (this.prefs.enabled) {
        Text('外部内容').fontColor(INK).fontSize(15).fontWeight(FontWeight.Medium)
        Row() {
          this.option('关闭', 'off')
          this.option('先问再搜', 'ask')
          this.option('自动搜索', 'auto')
        }.padding(4).borderRadius(14).width('100%').backgroundColor(NOTE).enabled(this.ready).opacity(this.ready ? 1 : 0.5)
        Text(!this.ready ? '摘要需要对话服务，请先在「对话」页签配置。' :
          (this.prefs.mode === 'auto' ? '打开 App 时直接搜索，搜索词和来源仍然可见。' :
            (this.prefs.mode === 'ask' ? '搜索词写在卡片上，你点了才联网。' : '只用本机记录问候你，不会联网搜索。')))
          .fontSize(13).fontColor(MUTED).lineHeight(20)
        this.link('搜索服务', !this.configured && this.prefs.mode !== 'off' ? '还差搜索服务配置' : this.provider, 'service')
        Divider().color(LINE)
        Row({ space: 10 }) {
          Column({ space: 5 }) {
            Text('每日外部内容上限').fontSize(15).fontColor(INK).fontWeight(FontWeight.Medium)
            Text('今天已搜索 ' + this.used + ' 次').fontSize(12).fontColor(MUTED)
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          this.step(-1)
          Text(this.prefs.dailyLimit.toString()).id('care-limit').fontSize(16).fontColor(INK)
          this.step(1)
        }.width('100%')
        Text('多久没聊，伙伴会主动问候').fontSize(15).fontColor(INK).fontWeight(FontWeight.Medium)
        Row() {
          this.option('12 小时', '12', 12)
          this.option('24 小时', '24', 24)
          this.option('48 小时', '48', 48)
        }.padding(4).borderRadius(14).width('100%').backgroundColor(NOTE)
      }
      this.link('话题管理', '查看与调整', 'topics')
    }.alignItems(HorizontalAlign.Start).width('100%')
  }
}

@Component
export struct TopicList {
  @Prop topics: CareTopic[] = [];
  onSource: (id: string) => void = () => {};
  onChangeTopic: (topic: CareTopic, remove: boolean) => void = () => {};

  build() {
    Column({ space: 16 }) {
      if (!this.topics.length) {
        Text('还没从你的记录里认出话题。多记几条随记，伙伴会慢慢认识你在意的事。')
          .id('care-topics-empty').fontColor(MUTED).lineHeight(24).fontSize(15).padding(20)
      }
      ForEach(this.topics, (topic: CareTopic) => {
        Column({ space: 10 }) {
          Row({ space: 9 }) {
            Text(topic.kind === 'event' ? '事件' : '兴趣').fontSize(12).fontColor(MOSS)
              .padding({ left: 9, right: 9, top: 4, bottom: 4 }).backgroundColor(SAGE).borderRadius(12)
            Text(topic.title).fontSize(16).fontColor(INK).fontWeight(FontWeight.Medium).layoutWeight(1)
            Text(topic.status).fontColor(MUTED).fontSize(12).constraintSize({ maxWidth: '44%' })
          }.width('100%')
          ForEach(topic.sources, (source: CareSource) => {
            Row({ space: 8 }) {
              Text(formatDate(source.createdAt) + (source.kind === 'journal' ? ' 随记 · ' : ' 记忆 · ') + source.text)
                .layoutWeight(1).fontSize(13).lineHeight(21).fontColor(MUTED).maxLines(3)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              if (source.kind === 'journal') {
                Text('›').fontSize(18).fontColor(MOSS)
              }
            }.width('100%').constraintSize({ minHeight: 36 }).onClick(() => {
              if (source.kind === 'journal') {
                this.onSource(source.id);
              }
            })
          }, (source: CareSource) => source.kind + source.id)
          Divider().color(LINE)
          Row({ space: 10 }) {
            Blank()
            Button(topic.disabled ? '恢复' : '停用').height(38).fontColor(MOSS).backgroundColor(SAGE).fontSize(14)
              .onClick(() => { this.onChangeTopic(topic, false); })
            Button('删除').height(38).fontColor(MUTED).backgroundColor(Color.Transparent).fontSize(14)
              .onClick(() => { this.onChangeTopic(topic, true); })
          }.width('100%')
        }.width('100%').padding(16).backgroundColor(WHITE).borderRadius(18)
      }, (topic: CareTopic) => topic.id + topic.status + String(topic.disabled))
    }.width('100%')
  }
}
