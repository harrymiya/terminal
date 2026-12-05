import common from '@ohos.app.ability.common';
import pasteboard from '@ohos.pasteboard';
import util from '@ohos.util';
import { AccountSettings, AgentPreset, HostProfile, WechatFriendOpenIdMapping, defaultAccountSettings } from '../model/Models';
import { localStore } from '../storage/LocalStore';
import { syncCoordinator } from '../sync/SyncCoordinator';
import { AutoConfirmRecord } from '../settings/AutoConfirmPolicy';
import { autoConfirmEngine } from '../settings/AutoConfirmEngine';
import { SshNative } from '../ssh/SshNative';
import { appUpdateController, AppUpdateStatus } from '../update/AppUpdateController';
import { DARK_TEXT_INPUT } from '../components/DarkTextInputModifier';

export class SettingsPageCallbacks {
  onBack: () => void = (): void => {};
  onLayoutModeChanged: (mode: string) => void = (_mode: string): void => {};
  onQuotaIntervalChanged: (seconds: number) => void = (_seconds: number): void => {};
}

interface SettingsCategory {
  id: string;
  title: string;
  summary: string;
}

const SETTINGS_CATEGORIES: SettingsCategory[] = [
  { id: 'sync', title: '账号与同步', summary: '账号登录、服务地址、离线模式与自动同步' },
  { id: 'ssh', title: 'SSH 密钥', summary: '生成并复制本机公钥，配置服务器认证' },
  { id: 'terminal', title: '终端与显示', summary: '字号、输入行为与手机/Pad 布局模式' },
  { id: 'autoConfirm', title: '自动确认与配额', summary: '确认规则、倒计时记录和配额刷新' },
  { id: 'jarvis', title: 'Jarvis 与音频', summary: '模型、语音识别、播报与 API 密钥' },
  { id: 'monitor', title: '任务监控与会议', summary: '后台状态提醒、录音和持续任务' },
  { id: 'wechat', title: '微信好友映射', summary: '配置好友昵称与 OpenID' },
  { id: 'update', title: '应用更新', summary: '检查更新、下载和应用市场地址' }
];

@Component
export struct SettingsPage {
  @Prop hosts: HostProfile[] = [];
  @Prop agents: AgentPreset[] = [];
  @Prop callbacks: SettingsPageCallbacks = new SettingsPageCallbacks();
  @Prop returnToTerminal: boolean = false;
  @State private settings: AccountSettings = defaultAccountSettings();
  @State private syncUrlDraft: string = '';
  @State private updateUrlDraft: string = '';
  @State private appGalleryUrlDraft: string = '';
  @State private syncUsername: string = '';
  @State private syncPassword: string = '';
  @State private syncMessage: string = '';
  @State private busy: boolean = false;
  @State private publicKey: string = '';
  @State private keyMessage: string = '';
  @State private modelApiKey: string = '';
  @State private cloudAsrKey: string = '';
  @State private friendName: string = '';
  @State private friendOpenId: string = '';
  @State private mappings: WechatFriendOpenIdMapping[] = [];
  @State private decisionRecords: AutoConfirmRecord[] = [];
  @State private updateState: AppUpdateStatus = { checking: false, downloading: false, progress: 0,
    marketUpdateAvailable: false, message: '尚未检查更新', error: '' };
  @State private updateMessage: string = '';
  @State private selectedSection: string = '';
  private readonly ssh: SshNative = new SshNative(localStore);
  private context: common.UIAbilityContext | undefined = undefined;
  private unsubscribeUpdate: (() => void) | undefined = undefined;

  aboutToAppear(): void {
    this.context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    appUpdateController.configure(this.context);
    this.unsubscribeUpdate = appUpdateController.subscribe((state: AppUpdateStatus): void => { this.updateState = state; });
    void this.loadSettings();
  }

  aboutToDisappear(): void {
    this.unsubscribeUpdate?.();
    this.unsubscribeUpdate = undefined;
  }

  build() {
    Column({ space: 0 }) {
      Row({ space: 10 }) {
        if (this.selectedSection.length === 0) {
          Text('设置').fontSize(22).fontWeight(FontWeight.Bold).fontColor('#F3F6FC').layoutWeight(1);
          Button(this.returnToTerminal ? '‹ 终端' : '‹ 首页').fontSize(13).fontColor('#A3E7D0').height(38)
            .backgroundColor('#1D3A34').onClick((): void => this.callbacks.onBack());
        } else {
          Button('‹ 设置').fontSize(13).fontColor('#A3E7D0').height(38)
            .backgroundColor('#1D3A34').onClick((): void => { this.selectedSection = ''; });
          Text(this.selectedCategoryTitle()).fontSize(20).fontWeight(FontWeight.Bold)
            .fontColor('#F3F6FC').layoutWeight(1);
        }
      }
      .padding({ left: 14, right: 14, top: 12, bottom: 10 })
      .width('100%')
      .backgroundColor('#101827');

      if (this.selectedSection.length === 0) {
        Column({ space: 3 }) {
          Text(`当前账号：${localStore.activeAccountName()}`).fontSize(13).fontColor('#A8B6CC');
          Text('选择一个分类管理连接、终端和助手选项。').fontSize(13).fontColor('#8798B1');
        }
        .alignItems(HorizontalAlign.Start)
        .padding({ left: 16, right: 16, top: 12, bottom: 8 })
        .width('100%');
        Scroll() {
          Column({ space: 9 }) {
            ForEach(SETTINGS_CATEGORIES, (category: SettingsCategory) => {
              Column({ space: 5 }) {
                Row({ space: 8 }) {
                  Text(category.title).fontSize(16).fontWeight(FontWeight.Medium)
                    .fontColor('#EAF0F8').layoutWeight(1);
                  Text('›').fontSize(22).fontColor('#7F91AB');
                }
                Text(category.summary).fontSize(13).fontColor('#9BAAC0').maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis });
              }
              .alignItems(HorizontalAlign.Start)
              .padding({ left: 14, right: 12, top: 13, bottom: 13 })
              .width('100%')
              .backgroundColor('#121C2D')
              .border({ width: 1, color: '#26364D', radius: 10 })
              .onClick((): void => { this.selectedSection = category.id; });
            }, (category: SettingsCategory): string => category.id);
          }
          .padding({ left: 14, right: 14, top: 8, bottom: 20 })
          .width('100%');
        }
        .scrollBar(BarState.Auto)
        .layoutWeight(1)
        .width('100%');
      } else {
        Scroll() {
          Column({ space: 12 }) {
            if (this.selectedSection === 'sync') this.syncSection();
            else if (this.selectedSection === 'ssh') this.sshSection();
            else if (this.selectedSection === 'terminal') this.terminalSection();
            else if (this.selectedSection === 'autoConfirm') this.autoConfirmSection();
            else if (this.selectedSection === 'jarvis') this.jarvisSection();
            else if (this.selectedSection === 'monitor') this.monitorSection();
            else if (this.selectedSection === 'wechat') this.wechatSection();
            else if (this.selectedSection === 'update') this.updateSection();
          }
          .alignItems(HorizontalAlign.Start)
          .padding(14)
          .width('100%');
        }
        .scrollBar(BarState.Auto)
        .layoutWeight(1)
        .width('100%');
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#0B1020');
  }

  private selectedCategoryTitle(): string {
    return SETTINGS_CATEGORIES.find((category: SettingsCategory): boolean => category.id === this.selectedSection)?.title ?? '设置';
  }

  @Builder
  private syncSection() {
    Column({ space: 8 }) {
      this.sectionHeader('账号与同步', '手动同步、离线模式与跨设备配置');
      TextInput({ text: this.syncUrlDraft, placeholder: '同步服务 URL' }).attributeModifier(DARK_TEXT_INPUT).onChange((value: string): void => { this.syncUrlDraft = value; });
      Row({ space: 8 }) {
        Button('保存同步地址').fontSize(10).fontColor('#A3E7D0').backgroundColor('#1D3A34').onClick((): void => {
          const next: AccountSettings = copySettings(this.settings); next.syncUrl = this.syncUrlDraft.trim(); void this.saveSettings(next);
        });
        Button('立即同步').fontSize(10).fontColor('#A3E7D0').backgroundColor('#1D3A34')
          .enabled(!this.busy).onClick((): void => { void this.syncNow(); });
        Text(syncCoordinator.currentState().status).fontSize(10).fontColor('#28D7D0');
      }
      this.switchRow('离线模式', this.settings.offlineMode, (value: boolean): void => {
        const next: AccountSettings = copySettings(this.settings); next.offlineMode = value; void this.saveSettings(next);
      });
      this.switchRow('跨设备自动同步', this.settings.autoSyncEnabled, (value: boolean): void => {
        const next: AccountSettings = copySettings(this.settings); next.autoSyncEnabled = value; void this.saveSettings(next);
      });
      Row({ space: 8 }) {
        Text('同步间隔（秒）').fontSize(11).fontColor('#CBD5E5').layoutWeight(1);
        TextInput({ text: String(this.settings.syncIntervalSeconds), placeholder: '5–300' }).attributeModifier(DARK_TEXT_INPUT).type(InputType.Number).width(90)
          .onChange((value: string): void => { const next: AccountSettings = copySettings(this.settings); next.syncIntervalSeconds = clampNumber(value, 5, 300, 5); void this.saveSettings(next); });
      }
      Row({ space: 7 }) {
        TextInput({ text: this.syncUsername, placeholder: '同步账号' }).attributeModifier(DARK_TEXT_INPUT).layoutWeight(1).onChange((value: string): void => { this.syncUsername = value; });
        TextInput({ text: this.syncPassword, placeholder: '密码' }).attributeModifier(DARK_TEXT_INPUT).type(InputType.Password).layoutWeight(1)
          .onChange((value: string): void => { this.syncPassword = value; });
      }
      Row({ space: 8 }) {
        Button('登录').fontSize(10).fontColor('#A3E7D0').backgroundColor('#1D3A34')
          .enabled(!this.busy).onClick((): void => { void this.authenticate('login'); });
        Button('注册').fontSize(10).fontColor('#A3E7D0').backgroundColor('#1D3A34')
          .enabled(!this.busy).onClick((): void => { void this.authenticate('register'); });
      }
      if (this.syncMessage.length > 0) Text(this.syncMessage).fontSize(10).fontColor('#91A4C0');
    }
    .alignItems(HorizontalAlign.Start).padding(12).width('100%').backgroundColor('#121C2D')
    .border({ width: 1, color: '#26364D', radius: 10 });
  }

  @Builder
  private sshSection() {
    Column({ space: 8 }) {
      this.sectionHeader('本机 SSH 密钥', 'RSA-3072 私钥仅加密保存在本机；将公钥添加到服务器 authorized_keys');
      if (this.publicKey.length === 0) {
        Button(this.busy ? '正在生成…' : '生成本机 SSH 密钥').fontSize(11).fontColor('#A3E7D0')
          .backgroundColor('#1D3A34').enabled(!this.busy)
          .onClick((): void => { void this.generateSshKey(); });
      } else {
        Text(this.publicKey).fontSize(10).fontColor('#EAF0F8').fontFamily('monospace').maxLines(5)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).padding(8).backgroundColor('#0B1020');
        Row({ space: 8 }) {
          Button('复制公钥').fontSize(10).fontColor('#A3E7D0').backgroundColor('#1D3A34')
            .onClick((): void => { void this.copyPublicKey(); });
          Text('SSH 认证会在主机未配置专用密钥时尝试该密钥。').fontSize(9).fontColor('#91A4C0').layoutWeight(1);
        }
      }
      if (this.keyMessage.length > 0) Text(this.keyMessage).fontSize(10).fontColor('#91A4C0');
    }
    .alignItems(HorizontalAlign.Start).padding(12).width('100%').backgroundColor('#121C2D')
    .border({ width: 1, color: '#26364D', radius: 10 });
  }

  @Builder
  private terminalSection() {
    Column({ space: 8 }) {
      this.sectionHeader('终端与布局', 'HarmonyOS 手机与平板均可使用；IME 回车按终端 Return 处理');
      Row({ space: 7 }) {
        Text('终端字号').fontSize(11).fontColor('#CBD5E5').layoutWeight(1);
        TextInput({ text: String(this.settings.terminalFontSize), placeholder: '8–28' }).attributeModifier(DARK_TEXT_INPUT).type(InputType.Number).width(80)
          .onChange((value: string): void => { const next: AccountSettings = copySettings(this.settings); next.terminalFontSize = clampNumber(value, 8, 28, 11); void this.saveSettings(next); });
      }
      this.switchRow('IME 回车发送 Return', this.settings.imeEnterSends, (value: boolean): void => {
        const next: AccountSettings = copySettings(this.settings); next.imeEnterSends = value; void this.saveSettings(next);
      });
      Row({ space: 7 }) {
        Text('布局模式').fontSize(11).fontColor('#CBD5E5'); Blank();
        Button('自动').fontSize(10)
          .fontColor(this.settings.deviceLayoutMode === 'auto' ? '#0B1715' : '#D8E1EF')
          .backgroundColor(this.settings.deviceLayoutMode === 'auto' ? '#80DCC0' : '#172236')
          .onClick((): void => { void this.setLayout('auto'); });
        Button('手机').fontSize(10)
          .fontColor(this.settings.deviceLayoutMode === 'phone' ? '#0B1715' : '#D8E1EF')
          .backgroundColor(this.settings.deviceLayoutMode === 'phone' ? '#80DCC0' : '#172236')
          .onClick((): void => { void this.setLayout('phone'); });
        Button('Pad').fontSize(10)
          .fontColor(this.settings.deviceLayoutMode === 'pad' ? '#0B1715' : '#D8E1EF')
          .backgroundColor(this.settings.deviceLayoutMode === 'pad' ? '#80DCC0' : '#172236')
          .onClick((): void => { void this.setLayout('pad'); });
      }
      Text(`当前：${this.settings.deviceLayoutMode} · 字号 ${this.settings.terminalFontSize}`).fontSize(10).fontColor('#91A4C0');
    }
    .alignItems(HorizontalAlign.Start).padding(12).width('100%').backgroundColor('#121C2D')
    .border({ width: 1, color: '#26364D', radius: 10 });
  }

  @Builder
  private autoConfirmSection() {
    Column({ space: 8 }) {
      this.sectionHeader('自动确认与配额', '自动确认和任务结束监测由远端 tmux 运行，需要 Python 3；鸿蒙与 Windows 共用主机账号设置。旧客户端和直接 SSH 输入不参与人工输入锁。');
      this.switchRow('自动确认', this.settings.autoEnterEnabled, (value: boolean): void => {
        void autoConfirmEngine.setEnabled(value, this.settings.autoEnterDelaySeconds).then((): void => { this.settings.autoEnterEnabled = value; });
      });
      Row({ space: 7 }) {
        Text('确认倒计时（秒）').fontSize(11).fontColor('#CBD5E5').layoutWeight(1);
        TextInput({ text: String(this.settings.autoEnterDelaySeconds), placeholder: '1–30' }).attributeModifier(DARK_TEXT_INPUT).type(InputType.Number).width(80)
          .onChange((value: string): void => { const next: AccountSettings = copySettings(this.settings); next.autoEnterDelaySeconds = clampNumber(value, 1, 30, 3); void this.saveAutoConfirmSettings(next); });
      }
      Row({ space: 7 }) {
        Text('Agent 配额刷新（秒）').fontSize(11).fontColor('#CBD5E5').layoutWeight(1);
        TextInput({ text: String(this.settings.quotaIntervalSeconds), placeholder: '15–300' }).attributeModifier(DARK_TEXT_INPUT).type(InputType.Number).width(80)
          .onChange((value: string): void => { const next: AccountSettings = copySettings(this.settings); next.quotaIntervalSeconds = clampNumber(value, 15, 300, 60); void this.saveSettings(next); });
      }
      if (this.decisionRecords.length === 0) Text('尚无自动确认记录').fontSize(10).fontColor('#71829D');
      ForEach(this.decisionRecords.slice(0, 8), (record: AutoConfirmRecord) => {
        Text(`${record.taskName} · ${record.promptType} · ${record.selection}`)
          .fontSize(9).fontColor('#A9B8CF').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis });
      }, (record: AutoConfirmRecord): string => record.id);
      if (this.decisionRecords.length > 0) Button('清空自动确认记录').fontSize(10).fontColor('#A3E7D0')
        .backgroundColor('#1D3A34').onClick((): void => { void this.clearAutoConfirmRecords(); });
    }
    .alignItems(HorizontalAlign.Start).padding(12).width('100%').backgroundColor('#121C2D')
    .border({ width: 1, color: '#26364D', radius: 10 });
  }

  @Builder
  private jarvisSection() {
    Column({ space: 8 }) {
      this.sectionHeader('Jarvis 与音频', '语音识别使用设备离线模型或你配置的 HTTPS 云端 ASR；唤醒录音由你从前台启动');
      this.switchRow('启用 Jarvis', this.settings.jarvisEnabled, (value: boolean): void => { const next = copySettings(this.settings); next.jarvisEnabled = value; void this.saveSettings(next); });
      TextInput({ text: this.settings.jarvisWakeWord, placeholder: '唤醒词' }).attributeModifier(DARK_TEXT_INPUT).onChange((value: string): void => { const next = copySettings(this.settings); next.jarvisWakeWord = value; void this.saveSettings(next); });
      this.switchRow('Jarvis 自动确认', this.settings.jarvisAutoConfirm, (value: boolean): void => { const next = copySettings(this.settings); next.jarvisAutoConfirm = value; void this.saveSettings(next); });
      this.switchRow('任务完成播报', this.settings.jarvisNotifyFinished, (value: boolean): void => { const next = copySettings(this.settings); next.jarvisNotifyFinished = value; void this.saveSettings(next); });
      this.switchRow('蓝牙 SCO 音频', this.settings.jarvisScoEnabled, (value: boolean): void => { const next = copySettings(this.settings); next.jarvisScoEnabled = value; void this.saveSettings(next); });
      this.switchRow('监控时语音播报', this.settings.jarvisWatchSpeakEnabled, (value: boolean): void => { const next = copySettings(this.settings); next.jarvisWatchSpeakEnabled = value; void this.saveSettings(next); });
      Row({ space: 7 }) {
        Button('离线识别').fontSize(10).fontColor('#A3E7D0').backgroundColor('#1D3A34')
          .onClick((): void => { const next = copySettings(this.settings); next.jarvisAsrMode = 'offline'; void this.saveSettings(next); });
        Button('云端识别').fontSize(10).fontColor('#A3E7D0').backgroundColor('#1D3A34')
          .onClick((): void => { const next = copySettings(this.settings); next.jarvisAsrMode = 'cloud'; void this.saveSettings(next); });
        Text(`识别：${this.settings.jarvisAsrMode}`).fontSize(9).fontColor('#91A4C0');
      }
      TextInput({ text: this.settings.jarvisTargetHostId, placeholder: 'Jarvis 目标主机 ID' }).attributeModifier(DARK_TEXT_INPUT).onChange((value: string): void => { const next = copySettings(this.settings); next.jarvisTargetHostId = value; void this.saveSettings(next); });
      TextInput({ text: this.settings.jarvisTargetAgentCommand, placeholder: 'Jarvis 目标 Agent 命令' }).attributeModifier(DARK_TEXT_INPUT).onChange((value: string): void => { const next = copySettings(this.settings); next.jarvisTargetAgentCommand = value; void this.saveSettings(next); });
      this.switchRow('使用 OpenAI 兼容模型 API', this.settings.jarvisModelApiEnabled, (value: boolean): void => { const next = copySettings(this.settings); next.jarvisModelApiEnabled = value; void this.saveSettings(next); });
      TextInput({ text: this.settings.jarvisModelApiUrl, placeholder: '模型 API URL' }).attributeModifier(DARK_TEXT_INPUT).onChange((value: string): void => { const next = copySettings(this.settings); next.jarvisModelApiUrl = value; void this.saveSettings(next); });
      TextInput({ text: this.settings.jarvisModelApiName, placeholder: '模型名称' }).attributeModifier(DARK_TEXT_INPUT).onChange((value: string): void => { const next = copySettings(this.settings); next.jarvisModelApiName = value; void this.saveSettings(next); });
      TextInput({ text: this.settings.jarvisModel, placeholder: '远端 CLI 模型' }).attributeModifier(DARK_TEXT_INPUT).onChange((value: string): void => { const next = copySettings(this.settings); next.jarvisModel = value; void this.saveSettings(next); });
      TextInput({ text: this.settings.jarvisEffort, placeholder: '模型推理强度' }).attributeModifier(DARK_TEXT_INPUT).onChange((value: string): void => { const next = copySettings(this.settings); next.jarvisEffort = value; void this.saveSettings(next); });
      TextInput({ text: this.modelApiKey, placeholder: '模型 API Key（设备加密存储）' }).attributeModifier(DARK_TEXT_INPUT).type(InputType.Password).onChange((value: string): void => { this.modelApiKey = value; });
      Button('保存模型 API Key').fontSize(10).fontColor('#A3E7D0').backgroundColor('#1D3A34')
        .onClick((): void => { void this.saveSecret('jarvis.model.apiKey', this.modelApiKey); });
      this.switchRow('启用云端 ASR', this.settings.jarvisCloudAsrEnabled, (value: boolean): void => { const next = copySettings(this.settings); next.jarvisCloudAsrEnabled = value; void this.saveSettings(next); });
      TextInput({ text: this.settings.jarvisCloudAsrUrl, placeholder: '云端 ASR URL' }).attributeModifier(DARK_TEXT_INPUT).onChange((value: string): void => { const next = copySettings(this.settings); next.jarvisCloudAsrUrl = value; void this.saveSettings(next); });
      TextInput({ text: this.settings.jarvisCloudAsrModel, placeholder: '云端 ASR 模型' }).attributeModifier(DARK_TEXT_INPUT).onChange((value: string): void => { const next = copySettings(this.settings); next.jarvisCloudAsrModel = value; void this.saveSettings(next); });
      TextInput({ text: this.cloudAsrKey, placeholder: '云端 ASR API Key（设备加密存储）' }).attributeModifier(DARK_TEXT_INPUT).type(InputType.Password).onChange((value: string): void => { this.cloudAsrKey = value; });
      Button('保存 ASR API Key').fontSize(10).fontColor('#A3E7D0').backgroundColor('#1D3A34')
        .onClick((): void => { void this.saveSecret('jarvis.cloudAsr.apiKey', this.cloudAsrKey); });
      TextInput({ text: this.settings.jarvisStallRingtoneUri, placeholder: '告警铃声 URI（后续由音频选择器接入）' }).attributeModifier(DARK_TEXT_INPUT)
        .onChange((value: string): void => { const next = copySettings(this.settings); next.jarvisStallRingtoneUri = value; void this.saveSettings(next); });
    }
    .alignItems(HorizontalAlign.Start).padding(12).width('100%').backgroundColor('#121C2D')
    .border({ width: 1, color: '#26364D', radius: 10 });
  }

  @Builder
  private monitorSection() {
    Column({ space: 8 }) {
      this.sectionHeader('任务监控与会议', '后台录音会按 HarmonyOS 后台任务规则运行并显示系统状态');
      this.switchRow('任务状态与审批提醒', this.settings.monitorAlertsEnabled, (value: boolean): void => {
        const next = copySettings(this.settings); next.monitorAlertsEnabled = value; void this.saveSettings(next);
      });
      this.switchRow('允许用户发起的会议录音继续后台运行', this.settings.meetingContinueInBackground, (value: boolean): void => {
        const next = copySettings(this.settings); next.meetingContinueInBackground = value; void this.saveSettings(next);
      });
      Text('首次录音会请求麦克风权限。只有从前台主动开始的录音才会继续后台运行，并显示系统持续任务状态；关闭此项后由系统管理应用切后台后的录音生命周期。')
        .fontSize(10).fontColor('#91A4C0');
    }
    .alignItems(HorizontalAlign.Start).padding(12).width('100%').backgroundColor('#121C2D')
    .border({ width: 1, color: '#26364D', radius: 10 });
  }

  @Builder
  private wechatSection() {
    Column({ space: 8 }) {
      this.sectionHeader('微信好友映射', 'OpenID 映射按当前账号加密保存在本机');
      TextInput({ text: this.friendName, placeholder: '好友昵称' }).attributeModifier(DARK_TEXT_INPUT).onChange((value: string): void => { this.friendName = value; });
      TextInput({ text: this.friendOpenId, placeholder: '好友 OpenID' }).attributeModifier(DARK_TEXT_INPUT).onChange((value: string): void => { this.friendOpenId = value; });
      Button('添加映射').fontSize(10).fontColor('#A3E7D0').backgroundColor('#1D3A34')
        .onClick((): void => { void this.addMapping(); });
      ForEach(this.mappings, (mapping: WechatFriendOpenIdMapping) => {
        Row({ space: 6 }) {
          Text(`${mapping.nickname} · ${mapping.openId}`).fontSize(10).fontColor('#CBD5E5').layoutWeight(1);
          Button('删除').fontSize(9).fontColor('#F2A3A3').backgroundColor('#3A2028')
            .onClick((): void => { void this.removeMapping(mapping.id); });
        }
      }, (mapping: WechatFriendOpenIdMapping): string => mapping.id);
    }
    .alignItems(HorizontalAlign.Start).padding(12).width('100%').backgroundColor('#121C2D')
    .border({ width: 1, color: '#26364D', radius: 10 });
  }

  @Builder
  private updateSection() {
    Column({ space: 8 }) {
      this.sectionHeader('HarmonyOS 应用更新', '正式版本通过 AppGallery 检查并由系统弹窗升级；私有 HAP 仅下载校验后交给 DevEco/hdc 安装');
      TextInput({ text: this.updateUrlDraft, placeholder: 'Harmony HAP 更新清单 HTTPS URL' }).attributeModifier(DARK_TEXT_INPUT).onChange((value: string): void => { this.updateUrlDraft = value; });
      TextInput({ text: this.appGalleryUrlDraft, placeholder: '应用市场版本页 HTTPS URL（可选）' }).attributeModifier(DARK_TEXT_INPUT).onChange((value: string): void => { this.appGalleryUrlDraft = value; });
      Button('保存更新来源').fontSize(10).fontColor('#A3E7D0').backgroundColor('#1D3A34').onClick((): void => {
        const next: AccountSettings = copySettings(this.settings);
        next.updateManifestUrl = this.updateUrlDraft.trim();
        next.appGalleryUrl = this.appGalleryUrlDraft.trim();
        void this.saveSettings(next);
      });
      Row({ space: 8 }) {
        Button(this.updateState.checking ? '检查中…' : '检查更新').fontSize(10).fontColor('#A3E7D0')
          .backgroundColor('#1D3A34').enabled(!this.updateState.checking && !this.updateState.downloading)
          .onClick((): void => { void appUpdateController.check(); });
        Button(this.updateState.checking ? '检查中…' : '检查 AppGallery').fontSize(10).fontColor('#A3E7D0')
          .backgroundColor('#1D3A34').enabled(!this.updateState.checking && !this.updateState.downloading)
          .onClick((): void => { void appUpdateController.checkAppGallery(); });
        if (this.updateState.marketUpdateAvailable) {
          Button('系统升级').fontSize(10).fontColor('#A3E7D0').backgroundColor('#1D3A34')
            .onClick((): void => { void appUpdateController.showAppGalleryUpdate(); });
        }
        if (this.updateState.offer !== undefined && !this.updateState.downloadedPath) {
          Button('下载 HAP').fontSize(10).fontColor('#A3E7D0').backgroundColor('#1D3A34')
            .enabled(!this.updateState.downloading).onClick((): void => { void appUpdateController.download(); });
        }
        if (this.updateState.downloading) {
          Button('暂停').fontSize(10).fontColor('#A3E7D0').backgroundColor('#1D3A34')
            .onClick((): void => { void appUpdateController.stop(); });
        }
        if (this.updateState.offer?.appGalleryUrl) {
          Button('打开应用市场').fontSize(10).fontColor('#A3E7D0').backgroundColor('#1D3A34')
            .onClick((): void => { void this.openAppGallery(); });
        }
      }
      if (this.updateState.downloading) Text(`下载进度 ${this.updateState.progress}%`).fontSize(10).fontColor('#28D7D0');
      Text(this.updateState.message).fontSize(10).fontColor('#CBD5E5').maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis });
      if (this.updateState.error.length > 0) Text(this.updateState.error).fontSize(10).fontColor('#F1A2A2');
      if (this.updateState.downloadedPath !== undefined) {
        Text('普通应用不能启动系统安装器安装下载目录中的 HAP。正式升级请使用上方 AppGallery 系统弹窗；私有测试包需在 DevEco Studio 或 hdc 上安装。')
          .fontSize(10).fontColor('#91A4C0');
      }
    }
    .alignItems(HorizontalAlign.Start).padding(12).width('100%').backgroundColor('#121C2D')
    .border({ width: 1, color: '#26364D', radius: 10 });
  }

  @Builder
  private sectionHeader(title: string, description: string) {
    Column({ space: 3 }) {
      Text(title).fontSize(14).fontWeight(FontWeight.Medium).fontColor('#EAF0F8');
      Text(description).fontSize(9).fontColor('#91A4C0');
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%');
  }

  @Builder
  private switchRow(title: string, value: boolean, onChange: (next: boolean) => void) {
    Row({ space: 8 }) {
      Text(title).fontSize(11).fontColor('#CBD5E5').layoutWeight(1);
      Toggle({ type: ToggleType.Switch, isOn: value }).onChange((next: boolean): void => onChange(next));
    }
    .width('100%');
  }

  private async loadSettings(): Promise<void> {
    try {
      const account: string = localStore.activeAccountName();
      this.settings = await localStore.loadAccountSettings(account);
      this.callbacks.onQuotaIntervalChanged(this.settings.quotaIntervalSeconds);
      this.syncUrlDraft = this.settings.syncUrl;
      this.updateUrlDraft = this.settings.updateManifestUrl;
      this.appGalleryUrlDraft = this.settings.appGalleryUrl;
      this.publicKey = await localStore.loadSecret(account, 'ssh.identity.publicKey') ?? '';
      this.modelApiKey = await localStore.loadSecret(account, 'jarvis.model.apiKey') ?? '';
      this.cloudAsrKey = await localStore.loadSecret(account, 'jarvis.cloudAsr.apiKey') ?? '';
      this.mappings = await localStore.loadWechatMappings();
      this.decisionRecords = await autoConfirmEngine.loadDecisionRecords();
      this.syncUsername = account === 'local' ? '' : account;
    } catch (error) {
      this.syncMessage = `设置读取失败：${errorText(error)}`;
    }
  }

  private async saveSettings(next: AccountSettings): Promise<void> {
    try {
      await syncCoordinator.updateSettings(next);
      this.settings = next;
      this.callbacks.onLayoutModeChanged(next.deviceLayoutMode);
      this.callbacks.onQuotaIntervalChanged(next.quotaIntervalSeconds);
    } catch (error) {
      this.syncMessage = `保存设置失败：${errorText(error)}`;
    }
  }

  private async saveAutoConfirmSettings(next: AccountSettings): Promise<void> {
    try {
      await autoConfirmEngine.setEnabled(next.autoEnterEnabled, next.autoEnterDelaySeconds);
      this.settings = next;
    } catch (error) {
      this.syncMessage = `保存自动确认设置失败：${errorText(error)}`;
    }
  }

  private async setLayout(mode: string): Promise<void> {
    const next: AccountSettings = copySettings(this.settings);
    next.deviceLayoutMode = mode;
    await this.saveSettings(next);
  }

  private async syncNow(): Promise<void> {
    this.busy = true;
    this.syncMessage = '正在同步';
    try {
      await syncCoordinator.syncNow();
      this.syncMessage = '同步完成';
    } catch (error) {
      this.syncMessage = `同步失败：${errorText(error)}`;
    } finally { this.busy = false; }
  }

  private async authenticate(action: string): Promise<void> {
    if (this.syncUsername.trim().length === 0 || this.syncPassword.length === 0) {
      this.syncMessage = '请输入账号和密码';
      return;
    }
    this.busy = true;
    try {
      const username: string = await syncCoordinator.authenticate(action, this.syncUsername, this.syncPassword);
      this.syncPassword = '';
      this.syncUsername = username;
      await this.loadSettings();
      this.syncMessage = `已登录并切换到账号 ${username}`;
    } catch (error) {
      this.syncMessage = `登录失败：${errorText(error)}`;
    } finally { this.busy = false; }
  }

  private async generateSshKey(): Promise<void> {
    this.busy = true;
    this.keyMessage = '正在使用系统 OpenSSL 生成 RSA-3072 密钥';
    try {
      const pair = await this.ssh.generateSshKeyPair();
      const account: string = localStore.activeAccountName();
      await localStore.saveSecret(account, 'ssh.identity.privateKey', pair.privateKey);
      await localStore.saveSecret(account, 'ssh.identity.publicKey', pair.publicKey);
      this.publicKey = pair.publicKey;
      this.keyMessage = '私钥已加密保存在本机；复制公钥并添加到服务器 ~/.ssh/authorized_keys';
    } catch (error) {
      this.keyMessage = `生成密钥失败：${errorText(error)}`;
    } finally { this.busy = false; }
  }

  private async copyPublicKey(): Promise<void> {
    if (this.publicKey.length === 0) return;
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.publicKey);
      await pasteboard.getSystemPasteboard().setData(data);
      this.keyMessage = 'SSH 公钥已复制';
    } catch (error) { this.keyMessage = `复制失败：${errorText(error)}`; }
  }

  private async saveSecret(key: string, value: string): Promise<void> {
    try {
      await localStore.saveSecret(localStore.activeAccountName(), key, value.trim());
      if (key === 'jarvis.model.apiKey') this.modelApiKey = '';
      if (key === 'jarvis.cloudAsr.apiKey') this.cloudAsrKey = '';
      this.syncMessage = '密钥已加密保存';
    } catch (error) { this.syncMessage = `密钥保存失败：${errorText(error)}`; }
  }

  private async addMapping(): Promise<void> {
    if (this.friendName.trim().length === 0 || this.friendOpenId.trim().length === 0) return;
    const mapping: WechatFriendOpenIdMapping = {
      id: util.generateRandomUUID(), nickname: this.friendName.trim(), openId: this.friendOpenId.trim()
    };
    this.mappings = [mapping, ...this.mappings];
    await localStore.saveWechatMappings(this.mappings);
    this.friendName = '';
    this.friendOpenId = '';
  }

  private async removeMapping(id: string): Promise<void> {
    this.mappings = this.mappings.filter((item: WechatFriendOpenIdMapping): boolean => item.id !== id);
    await localStore.saveWechatMappings(this.mappings);
  }

  private async clearAutoConfirmRecords(): Promise<void> {
    await autoConfirmEngine.clearDecisionRecords();
    this.decisionRecords = [];
  }

  private async openAppGallery(): Promise<void> {
    try { await appUpdateController.handoffToAppGallery(); }
    catch (error) { this.updateMessage = errorText(error); }
  }
}

function copySettings(settings: AccountSettings): AccountSettings {
  return {
    syncUrl: settings.syncUrl, autoSyncEnabled: settings.autoSyncEnabled, offlineMode: settings.offlineMode,
    syncIntervalSeconds: settings.syncIntervalSeconds, autoEnterEnabled: settings.autoEnterEnabled,
    autoEnterDelaySeconds: settings.autoEnterDelaySeconds, quotaIntervalSeconds: settings.quotaIntervalSeconds,
    deviceLayoutMode: settings.deviceLayoutMode, tiledMode: settings.tiledMode, jarvisEnabled: settings.jarvisEnabled,
    jarvisWakeWord: settings.jarvisWakeWord, jarvisAutoConfirm: settings.jarvisAutoConfirm,
    jarvisNotifyFinished: settings.jarvisNotifyFinished, jarvisScoEnabled: settings.jarvisScoEnabled,
    jarvisAsrMode: settings.jarvisAsrMode, jarvisTargetHostId: settings.jarvisTargetHostId,
    jarvisTargetAgentCommand: settings.jarvisTargetAgentCommand, jarvisModel: settings.jarvisModel,
    jarvisEffort: settings.jarvisEffort, jarvisModelApiEnabled: settings.jarvisModelApiEnabled,
    jarvisModelApiUrl: settings.jarvisModelApiUrl, jarvisModelApiName: settings.jarvisModelApiName,
    jarvisCloudAsrEnabled: settings.jarvisCloudAsrEnabled, jarvisCloudAsrUrl: settings.jarvisCloudAsrUrl,
    jarvisCloudAsrModel: settings.jarvisCloudAsrModel, jarvisWatchSpeakEnabled: settings.jarvisWatchSpeakEnabled,
    jarvisStallRingtoneUri: settings.jarvisStallRingtoneUri, terminalFontSize: settings.terminalFontSize,
    imeEnterSends: settings.imeEnterSends, monitorAlertsEnabled: settings.monitorAlertsEnabled,
    meetingContinueInBackground: settings.meetingContinueInBackground,
    updateManifestUrl: settings.updateManifestUrl, appGalleryUrl: settings.appGalleryUrl
  };
}

function clampNumber(value: string, minimum: number, maximum: number, fallback: number): number {
  const parsed: number = Number.parseInt(value, 10);
  return Number.isFinite(parsed) ? Math.min(maximum, Math.max(minimum, parsed)) : fallback;
}

function errorText(error: Object): string { return error instanceof Error ? error.message : String(error); }
