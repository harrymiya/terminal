import { QuotaWindow } from '../model/Models';
import { CodexQuotaLevels, codexQuotaLevels, quotaBatteryFillWidth } from '../settings/QuotaPolicy';

@Component
export struct CodexQuotaBatteries {
  @Prop windows: QuotaWindow[] = [];
  @Prop connected: boolean = false;
  @Prop loading: boolean = false;
  @Prop compact: boolean = false;

  build() {
    Row({ space: this.compact ? 7 : 12 }) {
      this.quotaBattery(this.compact ? '5h' : '5小时', this.levels().fiveHour);
      this.quotaBattery('周', this.levels().weekly);
      if (this.levels().fiveHour === undefined && this.levels().weekly === undefined) {
        Text(this.loading && this.connected ? '读取中' : (this.connected ? '暂不可用' : '连接后读取'))
          .fontSize(this.compact ? 7 : 8).fontColor('#8292A9').maxLines(1);
      }
    }
    .alignItems(VerticalAlign.Center)
    .width('100%');
  }

  @Builder
  private quotaBattery(label: string, percent?: number) {
    Row({ space: 3 }) {
      Text(label).fontSize(this.compact ? 7 : 8).fontColor('#AAB7C9');
      this.batteryIcon(percent);
      Text(percent === undefined ? '—' : `${percent}%`)
        .fontSize(this.compact ? 7 : 8).fontColor(this.levelColor(percent)).width(this.compact ? 20 : 24);
    }
    .alignItems(VerticalAlign.Center);
  }

  @Builder
  private batteryIcon(percent?: number) {
    Row({ space: 1 }) {
      Row() {
        Row() {
          Blank().width(quotaBatteryFillWidth(percent ?? 0, 14)).height(5)
            .backgroundColor(this.levelColor(percent)).borderRadius(1);
        }
        .width(18)
        .height(9)
        .padding({ left: 1, right: 1, top: 1, bottom: 1 })
        .border({ width: 1, color: this.levelColor(percent), radius: 2 });
      }
      Row().width(2).height(4).backgroundColor(this.levelColor(percent)).borderRadius(1);
    }
    .alignItems(VerticalAlign.Center);
  }

  private levels(): CodexQuotaLevels {
    return codexQuotaLevels(this.windows);
  }

  private levelColor(percent?: number): string {
    if (percent === undefined) return '#627189';
    if (percent <= 15) return '#E77979';
    if (percent <= 30) return '#E2B15F';
    return '#80DCC0';
  }
}
