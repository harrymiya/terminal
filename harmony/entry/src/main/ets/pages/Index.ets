@Entry
@Component
struct Index {
  @State currentRoute: string = '工作区';

  build() {
    Column() {
      Row() {
        Column() {
          Text('REMOTE DEV')
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor('#28D7D0')
          Text('终端与开发工作区')
            .fontSize(11)
            .fontColor('#9AAAC4')
        }
        Blank()
        Text('HARMONYOS')
          .fontSize(10)
          .fontColor('#8FA4C7')
          .padding({ left: 12, right: 12, top: 7, bottom: 7 })
          .borderRadius(12)
          .backgroundColor('#17243A')
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 16, bottom: 16 })
      .backgroundColor('#10182A')

      Scroll() {
        Row({ space: 8 }) {
          Text('工作区')
            .fontColor(this.currentRoute === '工作区' ? '#28D7D0' : '#C4CEE0')
            .padding({ left: 14, right: 14, top: 10, bottom: 10 })
            .borderRadius(8)
            .backgroundColor(this.currentRoute === '工作区' ? '#172F43' : '#10182A')
            .onClick(() => { this.currentRoute = '工作区'; })
          Text('主机')
            .fontColor(this.currentRoute === '主机' ? '#28D7D0' : '#C4CEE0')
            .padding({ left: 14, right: 14, top: 10, bottom: 10 })
            .borderRadius(8)
            .backgroundColor(this.currentRoute === '主机' ? '#172F43' : '#10182A')
            .onClick(() => { this.currentRoute = '主机'; })
          Text('会话')
            .fontColor(this.currentRoute === '会话' ? '#28D7D0' : '#C4CEE0')
            .padding({ left: 14, right: 14, top: 10, bottom: 10 })
            .borderRadius(8)
            .backgroundColor(this.currentRoute === '会话' ? '#172F43' : '#10182A')
            .onClick(() => { this.currentRoute = '会话'; })
          Text('文件')
            .fontColor(this.currentRoute === '文件' ? '#28D7D0' : '#C4CEE0')
            .padding({ left: 14, right: 14, top: 10, bottom: 10 })
            .borderRadius(8)
            .backgroundColor(this.currentRoute === '文件' ? '#172F43' : '#10182A')
            .onClick(() => { this.currentRoute = '文件'; })
          Text('设置')
            .fontColor(this.currentRoute === '设置' ? '#28D7D0' : '#C4CEE0')
            .padding({ left: 14, right: 14, top: 10, bottom: 10 })
            .borderRadius(8)
            .backgroundColor(this.currentRoute === '设置' ? '#172F43' : '#10182A')
            .onClick(() => { this.currentRoute = '设置'; })
        }
        .padding({ left: 16, right: 16, top: 12, bottom: 12 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .backgroundColor('#0E1525')

      Column({ space: 12 }) {
        Text(this.currentRoute)
          .fontSize(26)
          .fontWeight(FontWeight.Bold)
          .fontColor('#F3F6FC')
        Text('连接远程主机，继续你的开发工作。')
          .fontSize(15)
          .fontColor('#A9B8CF')
        Row({ space: 8 }) {
          Text('HarmonyOS 原生应用')
            .fontSize(12)
            .fontColor('#28D7D0')
            .padding({ left: 10, right: 10, top: 7, bottom: 7 })
            .borderRadius(12)
            .backgroundColor('#15313C')
          Text('手机 · 平板')
            .fontSize(12)
            .fontColor('#AFC0D8')
            .padding({ left: 10, right: 10, top: 7, bottom: 7 })
            .borderRadius(12)
            .backgroundColor('#17243A')
        }
        Blank()
      }
      .alignItems(HorizontalAlign.Start)
      .padding(24)
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#0B1020')
  }
}
