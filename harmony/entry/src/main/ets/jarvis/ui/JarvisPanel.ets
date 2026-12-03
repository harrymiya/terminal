import { AgentPreset, HostProfile } from '../../model/Models';
import { TerminalSessionState } from '../../session/TerminalSessionState';
import { JarvisCoordinator } from '../JarvisCoordinator';
import { JarvisReply } from '../JarvisAgent';
import { JarvisRuntimeConfig } from '../JarvisConfig';

interface JarvisPanelMessage {
  id: string;
  role: string;
  text: string;
}

/** Tablet and phone share one responsive text/Jarvis control panel. */
@Component
export struct JarvisPanel {
  @Prop coordinator: JarvisCoordinator;
  @Prop hosts: HostProfile[] = [];
  @Prop agents: AgentPreset[] = [];
  @Prop sessions: TerminalSessionState[] = [];
  @State private inputText: string = '';
  @State private targetHostId: string = '';
  @State private targetAgentCommand: string = '';
  @State private targetWorkspacePath: string = '';
  @State private messages: JarvisPanelMessage[] = [];
  @State private statusText: string = '文字对话可用；语音与后台唤醒将在 Task 10 接入';
  @State private busy: boolean = false;
  @State private listening: boolean = false;

  aboutToAppear(): void {
    void this.loadConfiguration();
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        Column({ space: 4 }) {
          Text('Jarvis').fontSize(21).fontWeight(FontWeight.Bold).fontColor('#F3F6FC');
          Text(this.statusText).fontSize(11).fontColor('#8EA3C2');
        }.alignItems(HorizontalAlign.Start).layoutWeight(1);
        Button(this.listening ? '结束' : '启动')
          .backgroundColor(this.listening ? '#4A2730' : '#17394A')
          .onClick((): void => { void this.toggleListening(); });
        Button('手动唤醒').backgroundColor('#17394A').onClick((): void => {
          this.coordinator.manualWake();
          this.statusText = '已手动唤醒，可以输入本轮请求';
        });
      }.width('100%');

      Row({ space: 6 }) {
        Text('模型目标').fontSize(11).fontColor('#8EA3C2');
        Text(`${this.targetHostId || '未选主机'} / ${this.targetAgentCommand || '未选 Agent'}`)
          .fontSize(11).fontColor('#28D7D0').maxLines(1).layoutWeight(1);
      }.width('100%');

      Scroll() {
        Column({ space: 7 }) {
          ForEach(this.sessions, (state: TerminalSessionState) => {
            Button(`${state.task.host.name} · ${state.task.directory.path} · ${state.task.agent.name}`)
              .fontSize(10).fontColor('#C9D5E8').height(32).backgroundColor('#14263A')
              .onClick((): void => { void this.chooseTarget(state); });
          }, (state: TerminalSessionState): string => state.task.id);
          ForEach(this.messages, (message: JarvisPanelMessage) => {
            Column() {
              Text(message.role === 'user' ? '你' : message.role === 'assistant' ? 'Jarvis' : '状态')
                .fontSize(10).fontColor(message.role === 'user' ? '#28D7D0' : '#8EA3C2')
                .alignSelf(message.role === 'user' ? ItemAlign.End : ItemAlign.Start);
              Text(message.text).fontSize(13).fontColor('#E7ECF5').width('100%').textSelectable(TextSelectableMode.SELECTABLE_UNFOCUSABLE);
            }
            .padding(11)
            .width('100%')
            .borderRadius(10)
            .backgroundColor(message.role === 'user' ? '#142B3B' : '#131C2C');
          }, (message: JarvisPanelMessage): string => message.id);
          if (this.messages.length === 0) {
            Text('可以直接询问主机/会话状态，也可以让 Jarvis 在确认后执行终端、同步和文件操作。')
              .fontSize(12).fontColor('#8496B2').width('100%').padding(12);
          }
        }.width('100%').alignItems(HorizontalAlign.Start);
      }
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
      .width('100%');

      Row({ space: 8 }) {
        TextInput({ text: this.inputText, placeholder: '输入请求，例如：列出当前会话，继续上次任务…' })
          .layoutWeight(1)
          .height(44)
          .onChange((value: string): void => { this.inputText = value; })
          .onSubmit((): void => { void this.send(); });
        Button(this.busy ? '处理中' : '发送')
          .enabled(!this.busy && this.inputText.trim().length > 0)
          .backgroundColor('#126B75')
          .onClick((): void => { void this.send(); });
      }.width('100%');
    }
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .width('100%')
    .layoutWeight(1)
    .backgroundColor('#0B1020');
  }

  private async loadConfiguration(): Promise<void> {
    try {
      const config: JarvisRuntimeConfig = await this.coordinator.configuration();
      this.targetHostId = config.targetHostId;
      this.targetAgentCommand = config.targetAgentCommand;
      this.targetWorkspacePath = config.targetWorkspacePath;
      this.listening = this.coordinator.isStarted();
    } catch (error) {
      this.statusText = error instanceof Error ? error.message : String(error);
    }
  }

  private async chooseTarget(state: TerminalSessionState): Promise<void> {
    this.targetHostId = state.task.host.id;
    this.targetAgentCommand = state.task.agent.command;
    this.targetWorkspacePath = state.task.directory.path;
    await this.coordinator.setTarget(this.targetHostId, this.targetAgentCommand, this.targetWorkspacePath);
    this.statusText = `远端模型目标已设为 ${state.task.host.name} / ${state.task.directory.path} / ${state.task.agent.name}`;
  }

  private async toggleListening(): Promise<void> {
    if (this.listening) {
      this.coordinator.stop();
      this.listening = false;
      this.statusText = 'Jarvis 已停止';
    } else {
      await this.coordinator.start();
      this.listening = true;
      this.statusText = 'Jarvis 已启动；语音监听等待 Task 10 接入';
    }
  }

  private async send(): Promise<void> {
    const request: string = this.inputText.trim();
    if (request.length === 0 || this.busy) return;
    this.inputText = '';
    this.busy = true;
    const userMessage: JarvisPanelMessage = { id: `user-${Date.now()}`, role: 'user', text: request };
    this.messages = [...this.messages, userMessage];
    this.messages = this.messages.slice(-60);
    this.statusText = 'Jarvis 正在处理…';
    try {
      const reply: JarvisReply = await this.coordinator.respond(request);
      const suffix: string = reply.toolsExecuted.length > 0 ? `\n\n已调用：${reply.toolsExecuted.join('、')}` : '';
      const assistantMessage: JarvisPanelMessage = {
        id: `assistant-${Date.now()}`, role: 'assistant', text: `${reply.text}${suffix}`
      };
      this.messages = [...this.messages, assistantMessage].slice(-60);
      this.statusText = reply.modelError.length > 0 ? `模型回退/连接信息：${reply.modelError}` : '就绪';
    } catch (error) {
      const message: string = error instanceof Error ? error.message : String(error);
      const errorMessage: JarvisPanelMessage = { id: `error-${Date.now()}`, role: 'system', text: message };
      this.messages = [...this.messages, errorMessage].slice(-60);
      this.statusText = '本轮处理失败';
    } finally {
      this.busy = false;
    }
  }
}
