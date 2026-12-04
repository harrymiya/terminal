import { AgentPreset } from '../model/Models';
import { validateAgent } from '../management/ManagementPolicy';
import { DARK_TEXT_INPUT } from './DarkTextInputModifier';

export class AgentEditorCallbacks {
  onSave: (agent: AgentPreset) => void = (_agent: AgentPreset): void => {};
  onCancel: () => void = (): void => {};
}

@Component
export struct AgentEditor {
  @Prop agent: AgentPreset | undefined = undefined;
  @Prop callbacks: AgentEditorCallbacks = new AgentEditorCallbacks();
  @State private name: string = '';
  @State private command: string = '';
  @State private icon: string = '✳';
  @State private errorText: string = '';

  aboutToAppear(): void {
    this.name = this.agent?.name ?? '';
    this.command = this.agent?.command ?? '';
    this.icon = this.agent?.icon ?? '✳';
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        Text(this.agent === undefined ? '添加 Agent' : '编辑 Agent')
          .fontSize(20).fontWeight(FontWeight.Bold).fontColor('#F3F6FC');
        TextInput({ text: this.name, placeholder: '显示名称，例如 Codex' }).attributeModifier(DARK_TEXT_INPUT)
          .onChange((value: string): void => { this.name = value; });
        TextInput({ text: this.command, placeholder: '启动命令，例如 codex --full-auto' }).attributeModifier(DARK_TEXT_INPUT)
          .onChange((value: string): void => { this.command = value; });
        TextInput({ text: this.icon, placeholder: '图标或 emoji' }).attributeModifier(DARK_TEXT_INPUT)
          .onChange((value: string): void => { this.icon = value; });
        if (this.errorText.length > 0) Text(this.errorText).fontSize(12).fontColor('#F0A1A1');
        Row({ space: 8 }) {
          Button('保存').onClick((): void => this.save());
          Button('取消').onClick((): void => this.callbacks.onCancel());
        }
      }
      .alignItems(HorizontalAlign.Start)
      .padding(18)
      .width('100%');
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#0B1020');
  }

  private save(): void {
    try {
      const candidate: AgentPreset = validateAgent({
        id: this.agent?.id ?? createId(), name: this.name, command: this.command, icon: this.icon
      });
      this.errorText = '';
      this.callbacks.onSave(candidate);
    } catch (error) {
      this.errorText = error instanceof Error ? error.message : String(error);
    }
  }
}

function createId(): string {
  return `${Date.now()}_${Math.floor(Math.random() * 1000000)}`;
}
