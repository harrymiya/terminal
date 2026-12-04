@Component
export struct AgentMark {
  @Prop icon: string = '';
  @Prop iconSize: number = 22;

  build() {
    if (this.brandName() === 'codex') {
      Text('✳').fontSize(this.iconSize * 0.72).fontColor('#6846E8')
        .width(this.iconSize).height(this.iconSize).textAlign(TextAlign.Center)
        .backgroundColor('#F4F1FF').borderRadius(this.iconSize * 0.24);
    } else if (this.brandName() === 'opencode') {
      Text('▣').fontSize(this.iconSize * 0.72).fontColor('#17202C')
        .width(this.iconSize).height(this.iconSize).textAlign(TextAlign.Center)
        .backgroundColor('#F2F5F7').borderRadius(this.iconSize * 0.24);
    } else if (this.brandName() === 'deepseek') {
      Text('◈').fontSize(this.iconSize * 0.72).fontColor('#18202B')
        .width(this.iconSize).height(this.iconSize).textAlign(TextAlign.Center)
        .backgroundColor('#F2F5F7').borderRadius(this.iconSize * 0.24);
    } else if (this.brandName() === 'shell') {
      Text('›_').fontSize(this.iconSize * 0.62).fontColor('#83DCC2')
        .width(this.iconSize).height(this.iconSize).textAlign(TextAlign.Center)
        .backgroundColor('#15202A').border({ width: 1, color: '#8190A5', radius: this.iconSize * 0.24 });
    } else {
      Text(this.displayIcon()).fontSize(this.iconSize * 0.82).fontColor('#9DAEC2')
        .width(this.iconSize).height(this.iconSize).textAlign(TextAlign.Center);
    }
  }

  private displayIcon(): string {
    if (this.icon.trim().toLowerCase().startsWith('brand:')) return '◈';
    return this.icon.length > 0 ? this.icon : '⌘';
  }

  private brandName(): string {
    const value: string = this.icon.toLowerCase();
    if (value.includes('codex')) return 'codex';
    if (value.includes('opencode')) return 'opencode';
    if (value.includes('deepseek')) return 'deepseek';
    if (value.includes('shell')) return 'shell';
    return '';
  }
}
