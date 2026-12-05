import { QuotaWindow } from '../model/Models';
import { codexQuotaLevels, quotaBatteryFillWidth } from '../settings/QuotaPolicy';

@Component
struct QuotaBatteryItem {
  @Prop label: string = '';
  @Prop percent: number = -1;
  @Prop compact: boolean = false;

  build() {
    Row({ space: 3 }) {
      Text(this.label).fontSize(this.compact ? 7 : 8).fontColor('#AAB7C9');
      Row({ space: 1 }) {
        Row() {
          Row() {
            Blank().width(quotaBatteryFillWidth(this.percent < 0 ? 0 : this.percent, 14)).height(5)
              .backgroundColor(this.levelColor()).borderRadius(1);
          }
          .width(18)
          .height(9)
          .padding({ left: 1, right: 1, top: 1, bottom: 1 })
          .border({ width: 1, color: this.levelColor(), radius: 2 });
        }
        Row().width(2).height(4).backgroundColor(this.levelColor()).borderRadius(1);
      }
      .alignItems(VerticalAlign.Center);
      Text(this.percent < 0 ? '—' : `${this.percent}%`)
        .fontSize(this.compact ? 7 : 8).fontColor(this.levelColor()).width(this.compact ? 20 : 24);
    }
    .alignItems(VerticalAlign.Center);
  }

  private levelColor(): string {
    if (this.percent < 0) return '#627189';
    if (this.percent <= 15) return '#E77979';
    if (this.percent <= 30) return '#E2B15F';
    return '#80DCC0';
  }
}

@Component
export struct AgentQuotaBatteries {
  @Prop windows: QuotaWindow[] = [];
  @Prop compact: boolean = false;

  build() {
    Row({ space: this.compact ? 7 : 12 }) {
      QuotaBatteryItem({ label: this.compact ? '5h' : '5小时',
        percent: codexQuotaLevels(this.windows).fiveHour ?? -1, compact: this.compact });
      QuotaBatteryItem({ label: '周', percent: codexQuotaLevels(this.windows).weekly ?? -1,
        compact: this.compact });
    }
    .alignItems(VerticalAlign.Center);
  }
}

@Component
export struct SessionQuotaBatteries {
  @Prop windows: QuotaWindow[] = [];
  @Prop compact: boolean = false;

  build() {
    Row({ space: this.compact ? 7 : 12 }) {
      QuotaBatteryItem({ label: this.compact ? '5h' : '5小时',
        percent: codexQuotaLevels(this.windows).fiveHour ?? -1, compact: this.compact });
      QuotaBatteryItem({ label: '周', percent: codexQuotaLevels(this.windows).weekly ?? -1,
        compact: this.compact });
    }
    .alignItems(VerticalAlign.Center);
  }
}
