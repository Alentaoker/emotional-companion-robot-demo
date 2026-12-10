import { INK, MOSS, PAPER } from './Theme';

const NAMES: string[] = ['橘猫', '垂耳兔', '柴犬', '小青蛙', '熊猫', '企鹅'];
const WASHES: string[] = ['#FFE9C8', '#FFE0E7', '#FFE3C3', '#E1F2C4', '#E0EBF8', '#E4E2FB'];
const FACES: Resource[] = [
  $r('app.media.pet_face_0'), $r('app.media.pet_face_1'), $r('app.media.pet_face_2'),
  $r('app.media.pet_face_3'), $r('app.media.pet_face_4'), $r('app.media.pet_face_5')
];
const BODIES: Resource[] = [
  $r('app.media.pet_body_0'), $r('app.media.pet_body_1'), $r('app.media.pet_body_2'),
  $r('app.media.pet_body_3'), $r('app.media.pet_body_4'), $r('app.media.pet_body_5')
];

@Component
export struct PartnerAvatar {
  @Prop diameter: number = 32;
  @Prop petId: number = 0;

  build() {
    Image(FACES[this.petId]).width(this.diameter * 1.23).height(this.diameter)
      .objectFit(ImageFit.Contain).interpolation(ImageInterpolation.None).accessibilityText(NAMES[this.petId])
  }
}

@Component
export struct PetScene {
  @Prop petId: number = 0;
  @Prop sceneHeight: number = 174;

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Image($r('app.media.pet_valley')).width('100%').height('100%').objectFit(ImageFit.Fill)
        .interpolation(ImageInterpolation.None)
      Image($r('app.media.pet_shadow')).width(this.sceneHeight * 0.5).height(this.sceneHeight * 0.07)
        .margin({ bottom: this.sceneHeight * 0.085 })
      Image(BODIES[this.petId]).width(this.sceneHeight * 0.78).height(this.sceneHeight * 0.78)
        .interpolation(ImageInterpolation.None).margin({ bottom: this.sceneHeight * 0.1 })
      Image($r('app.media.pet_heart')).width(this.sceneHeight * 0.1).height(this.sceneHeight * 0.095)
        .offset({ x: this.sceneHeight * 0.28, y: -this.sceneHeight * 0.78 })
    }.width('100%').height(this.sceneHeight).borderRadius(this.sceneHeight < 80 ? 12 : 18).clip(true)
      .accessibilityGroup(true).accessibilityText(NAMES[this.petId])
  }
}

@Component
export struct PetOptions {
  @Prop petId: number = 0;
  @Prop compact: boolean = false;
  onSelect: (index: number) => void = () => {};

  @Builder
  option(index: number) {
    Stack({ alignContent: Alignment.TopEnd }) {
      Column({ space: 6 }) {
        if (this.compact) {
          Image(FACES[index]).width('98%').height(39).objectFit(ImageFit.Contain)
        } else {
          Image(BODIES[index]).width('84%').height(86).objectFit(ImageFit.Contain)
          Text(NAMES[index]).fontSize(14).fontColor(INK)
            .fontWeight(this.petId === index ? FontWeight.Bold : FontWeight.Medium)
        }
      }.width('100%').height('100%').justifyContent(FlexAlign.Center)
      if (!this.compact && this.petId === index) {
        Text('✓').fontSize(13).fontColor(Color.White).textAlign(TextAlign.Center)
          .height(19).width(19).borderRadius(10).backgroundColor(MOSS).margin(4)
      }
    }.id('pet-option-' + index).layoutWeight(1).height(this.compact ? 62 : 136).backgroundColor(WASHES[index])
      .border({ width: 2, color: this.petId === index ? MOSS : Color.Transparent, radius: this.compact ? 14 : 20 })
      .accessibilityGroup(true).accessibilityText(NAMES[index] + (this.petId === index ? '，已选' : ''))
      .onClick(() => this.onSelect(index))
  }

  build() {
    Column({ space: 14 }) {
      Row({ space: this.compact ? 5 : 12 }) {
        this.option(0)
        this.option(1)
        this.option(2)
        if (this.compact) {
          this.option(3)
          this.option(4)
          this.option(5)
        }
      }.width('100%')
      if (!this.compact) {
        Row({ space: 12 }) {
          this.option(3)
          this.option(4)
          this.option(5)
        }.width('100%')
      }
    }.width('100%')
  }
}

@Component
export struct PetPicker {
  @Prop petId: number = 0;
  @Prop partner: string = '';
  @Prop saving: boolean = false;
  @Prop error: string = '';
  onClose: () => void = () => {};
  onSave: (index: number) => void = () => {};

  build() {
    Column({ space: 14 }) {
      Stack({ alignContent: Alignment.Start }) {
        Text('选择头像').fontSize(19).fontWeight(FontWeight.Bold).fontColor(INK).width('100%').textAlign(TextAlign.Center)
        Button('‹').id('pet-close').accessibilityText('返回').fontSize(30).fontColor(INK).backgroundColor(Color.Transparent)
          .width(44).height(44).enabled(!this.saving).onClick(() => this.onClose())
      }.width('100%').height(52)
      Scroll() {
        Column({ space: 20 }) {
          PetScene({ petId: this.petId })
          Row({ space: 8 }) {
            PartnerAvatar({ diameter: 40, petId: this.petId })
            Text(this.partner).fontColor(INK).fontSize(18).maxLines(1).constraintSize({ maxWidth: '70%' })
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }.height(52)
          PetOptions({ petId: this.petId, onSelect: (index: number) => { this.petId = index; } })
            .enabled(!this.saving)
        }.width('100%').padding({ bottom: 8 })
      }.layoutWeight(1).width('100%').align(Alignment.Top).scrollBar(BarState.Off)
      if (this.error) {
        Text(this.error).fontSize(14).fontColor(MOSS)
      }
      Button('用这个头像').width('100%').height(52).backgroundColor(MOSS).fontColor(Color.White).fontSize(16)
        .id('pet-confirm').enabled(!this.saving).onClick(() => this.onSave(this.petId))
    }.width('100%').height('100%').padding({ left: 20, right: 20, top: 8, bottom: 24 }).backgroundColor(PAPER)
  }
}
