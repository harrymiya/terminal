import { AgentPreset, HostProfile } from '../../model/Models';
import { TerminalSessionState } from '../../session/TerminalSessionState';
import { JarvisCoordinator } from '../JarvisCoordinator';
import { JarvisReply } from '../JarvisAgent';
import { JarvisRuntimeConfig } from '../JarvisConfig';
import common from '@ohos.app.ability.common';
import { SherpaModelManager } from '../SherpaModelManager';
import { VoicePerceptor, VoicePerceptorConfig, VoicePerceptorListenerAdapter } from '../VoicePerceptor';
import { requestMicrophonePermission } from '../AudioTaskService';
import { VoiceSynthesizer } from '../VoiceSynthesizer';
import { MeetingRecorder } from '../meeting/MeetingRecorder';
import { WatchController, WatchTransitionListener } from '../watcher/WatchController';
import { WorkspaceTaskObservation } from '../watcher/WorkspaceTaskTracker';
import { DARK_TEXT_INPUT } from '../../components/DarkTextInputModifier';

interface JarvisPanelMessage {
  id: string;
  role: string;
  text: string;
}

class JarvisPanelWatchListener implements WatchTransitionListener {
  private readonly transitionHandler: (kind: string, observation: WorkspaceTaskObservation) => void;
  private readonly statusHandler: (message: string) => void;

  constructor(transitionHandler: (kind: string, observation: WorkspaceTaskObservation) => void,
    statusHandler: (message: string) => void) {
    this.transitionHandler = transitionHandler;
    this.statusHandler = statusHandler;
  }

  onTransition(kind: string, observation: WorkspaceTaskObservation): void {
    this.transitionHandler(kind, observation);
  }

  onStatus(message: string): void { this.statusHandler(message); }
}

/** Tablet and phone share one responsive text/Jarvis control panel. */
@Component
export struct JarvisPanel {
  @Prop context: common.UIAbilityContext;
  @Prop coordinator: JarvisCoordinator;
  @Prop perceptor: VoicePerceptor;
  @Prop modelManager: SherpaModelManager;
  @Prop synthesizer: VoiceSynthesizer;
  @Prop meetingRecorder: MeetingRecorder;
  @Prop watcher: WatchController;
  @Prop hosts: HostProfile[] = [];
  @Prop agents: AgentPreset[] = [];
  @ObjectLink sessions: TerminalSessionState[];
  @State private inputText: string = '';
  @State private targetHostId: string = '';
  @State private targetAgentCommand: string = '';
  @State private targetWorkspacePath: string = '';
  @State private messages: JarvisPanelMessage[] = [];
  @State private statusText: string = '文字对话可用；首次语音使用前请下载离线模型或设置云端 ASR';
  @State private busy: boolean = false;
  @State private listening: boolean = false;
  @State private modelProgress: number = -1;
  @State private modelReady: boolean = false;
  @State private speakerProfileReady: boolean = false;
  @State private speakerModelReady: boolean = false;
  @State private speakerProgress: number = -1;
  @State private watchStatus: string = '监工未启动';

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
        Button(this.listening ? '停止监听' : '语音监听')
          .backgroundColor(this.listening ? '#4A2730' : '#17394A')
          .onClick((): void => { void this.toggleListening(); });
        Button('手动唤醒').backgroundColor('#17394A').onClick((): void => {
          this.coordinator.manualWake();
          this.perceptor.manualWake();
          this.statusText = '已手动唤醒，可以输入本轮请求';
        });
      }.width('100%');

      Row({ space: 7 }) {
        Button(this.watcher.isRunning() ? '停止监工' : '监工任务')
          .height(30).backgroundColor(this.watcher.isRunning() ? '#4A2730' : '#173344')
          .onClick((): void => { void this.toggleWatcher(); });
        Text(this.watchStatus).fontSize(10).fontColor('#91A4C0').layoutWeight(1).maxLines(1);
      }.width('100%');

      Row({ space: 7 }) {
        Text(this.speakerProfileReady ? '本人声纹辅助校验已启用' : '本人声纹辅助校验（可选）')
          .fontSize(10).fontColor(this.speakerProfileReady ? '#28D7D0' : '#91A4C0').layoutWeight(1);
        Button(this.speakerProgress >= 0 ? `模型 ${this.speakerProgress}%` :
          (this.speakerProfileReady ? '清除声纹' : (this.speakerModelReady ? '开始录入' : '下载模型并录入（28 MB）')))
          .enabled(this.speakerProgress < 0 && !this.busy)
          .height(30).backgroundColor(this.speakerProfileReady ? '#4A2730' : '#173344')
          .onClick((): void => { void this.configureSpeakerProfile(); });
      }.width('100%');

      if (!this.modelReady) {
        Button(this.modelProgress >= 0 ? `下载离线中文模型 ${this.modelProgress}%` : '下载离线中文模型（约 82 MB）')
          .enabled(this.modelProgress < 0 && !this.busy)
          .height(34).backgroundColor('#173344')
          .onClick((): void => { void this.downloadModel(); });
      }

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
        TextInput({ text: this.inputText, placeholder: '输入请求，例如：列出当前会话，继续上次任务…' }).attributeModifier(DARK_TEXT_INPUT)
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
      this.listening = this.perceptor.isRunning();
      this.modelReady = await this.modelManager.verifyInstalled();
      this.speakerProfileReady = await this.perceptor.hasSpeakerProfile();
      this.speakerModelReady = await this.modelManager.hasSpeakerModel();
      this.watchStatus = this.watcher.status();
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
      try { await this.perceptor.stop(); } catch (_) {}
      this.coordinator.stop();
      this.listening = false;
      this.statusText = 'Jarvis 语音监听已停止';
    } else {
      if (this.meetingRecorder.isActive()) {
        this.statusText = '会议录音正在使用麦克风，请先结束会议录音';
        return;
      }
      try {
        const granted: boolean = await requestMicrophonePermission(this.context);
        if (!granted) throw new Error('未授予麦克风权限。');
        const config: JarvisRuntimeConfig = await this.coordinator.configuration();
        if (config.asrMode !== 'cloud' && !await this.modelManager.verifyInstalled()) {
          throw new Error('请先下载并校验离线语音模型，或在设置中启用云端 ASR。');
        }
        await this.synthesizer.interrupt();
        const voiceConfig: VoicePerceptorConfig = {
          asrMode: config.asrMode, wakeWord: config.wakeWord, cloudAsrEnabled: config.cloudAsrEnabled,
          cloudAsrUrl: config.cloudAsrUrl, cloudAsrModel: config.cloudAsrModel, cloudAsrApiKey: config.cloudAsrApiKey,
          alwaysTranscribe: false, microphonePermissionGranted: true, foregroundStart: true,
          continueInBackground: true
        };
        await this.coordinator.start();
        await this.perceptor.start(voiceConfig, new VoicePerceptorListenerAdapter(
          (text: string): void => { this.statusText = `识别中：${text}`; },
          (text: string): void => { void this.processRequest(text); },
          (): void => { this.coordinator.manualWake(); this.statusText = '已唤醒，正在聆听请求'; },
          (message: string): void => { this.statusText = message; },
          (message: string): void => {
            this.statusText = message;
            void this.perceptor.hasSpeakerProfile().then((ready: boolean): void => { this.speakerProfileReady = ready; });
          }
        ));
        this.listening = true;
        this.statusText = 'Jarvis 正在监听唤醒词；系统会显示录音状态';
      } catch (error) {
        this.listening = false;
        this.statusText = error instanceof Error ? error.message : String(error);
      }
    }
  }

  private async send(): Promise<void> {
    const request: string = this.inputText.trim();
    this.inputText = '';
    await this.processRequest(request);
  }

  private async processRequest(request: string): Promise<void> {
    if (request.trim().length === 0 || this.busy) return;
    try { await this.synthesizer.interrupt(); } catch (_) {}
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
      if (this.listening) {
        const config: JarvisRuntimeConfig = await this.coordinator.configuration();
        try {
          await this.synthesizer.speak(reply.text, {
            speed: config.voiceRate, pitch: config.voicePitch, volume: config.voiceVolume, allowBackgroundPlayback: true
          });
        } catch (error) {
          this.statusText = `回复已生成，语音播报失败：${error instanceof Error ? error.message : String(error)}`;
        }
      }
    } catch (error) {
      const message: string = error instanceof Error ? error.message : String(error);
      const errorMessage: JarvisPanelMessage = { id: `error-${Date.now()}`, role: 'system', text: message };
      this.messages = [...this.messages, errorMessage].slice(-60);
      this.statusText = '本轮处理失败';
    } finally {
      this.busy = false;
    }
  }

  private async downloadModel(): Promise<void> {
    try {
      this.modelProgress = 0;
      await this.modelManager.install((percent: number): void => { this.modelProgress = percent; });
      this.modelReady = true;
      this.statusText = '离线中文模型已下载并校验';
    } catch (error) { this.statusText = error instanceof Error ? error.message : String(error); }
    finally { this.modelProgress = -1; }
  }

  private async configureSpeakerProfile(): Promise<void> {
    if (this.speakerProfileReady) {
      AlertDialog.show({
        title: '清除本人声纹', message: '将删除当前账号加密保存的声纹特征。',
        primaryButton: { value: '取消', action: (): void => {} },
        secondaryButton: { value: '清除', action: (): void => {
          void this.perceptor.clearSpeakerProfile().then((): void => {
            this.speakerProfileReady = false;
            this.statusText = '本人声纹已清除';
          });
        } }
      });
      return;
    }
    if (!this.listening) {
      this.statusText = '请先启动语音监听，再录入声纹';
      return;
    }
    try {
      if (this.meetingRecorder.isActive()) throw new Error('会议录音期间不能录入 Jarvis 声纹。');
      this.speakerProgress = 0;
      const message: string = await this.perceptor.startSpeakerEnrollment((percent: number): void => {
        this.speakerProgress = percent;
      });
      this.speakerModelReady = true;
      this.statusText = message;
    } catch (error) {
      this.statusText = error instanceof Error ? error.message : String(error);
    } finally {
      this.speakerProgress = -1;
    }
  }

  private async toggleWatcher(): Promise<void> {
    try {
      if (this.watcher.isRunning()) {
        this.watchStatus = this.watcher.stop();
        return;
      }
      const matching: TerminalSessionState[] = this.sessions.filter((state: TerminalSessionState): boolean =>
        (this.targetHostId.length === 0 || state.task.host.id === this.targetHostId) &&
        (this.targetWorkspacePath.length === 0 || state.task.directory.path === this.targetWorkspacePath) &&
        (this.targetAgentCommand.length === 0 || state.task.agent.command === this.targetAgentCommand));
      const sessionId: string = matching.length === 1 ? matching[0].task.id : '';
      const listener: WatchTransitionListener = new JarvisPanelWatchListener(
        (kind: string, observation: WorkspaceTaskObservation): void => {
          const event: string = `${observation.workspaceName}：${kind === 'needs_action' ? '需要处理' :
            kind === 'completed' ? '已完成' : kind === 'failed' ? '失败' : 'SSH 已断开'}`;
          this.statusText = event;
          void this.coordinator.configuration().then(async (config: JarvisRuntimeConfig): Promise<void> => {
            if (config.watchSpeakEnabled) await this.synthesizer.speak(event, {
              speed: config.voiceRate, pitch: config.voicePitch, volume: config.voiceVolume, allowBackgroundPlayback: true
            });
          }).catch((): void => {});
        },
        (message: string): void => { this.watchStatus = message; }
      );
      this.watchStatus = await this.watcher.start(sessionId, listener);
    } catch (error) { this.watchStatus = error instanceof Error ? error.message : String(error); }
  }
}
