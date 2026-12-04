import fs from '@ohos.file.fs';
import util from '@ohos.util';
import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import { AgentPreset, HostProfile } from '../model/Models';
import { normalizeHostProfile } from '../management/ManagementPolicy';
import { hostPrivateKeyPassphraseSecret, hostPrivateKeySecret } from '../ssh/HostCredentials';
import { localStore } from '../storage/LocalStore';
import { DARK_TEXT_INPUT } from './DarkTextInputModifier';

export class HostEditorCallbacks {
  onSave: (host: HostProfile, privateKey: string, privateKeyPassphrase: string) => void =
    (_host: HostProfile, _privateKey: string, _passphrase: string): void => {};
  onCancel: () => void = (): void => {};
}

@Component
export struct HostEditor {
  @Prop host: HostProfile | undefined = undefined;
  @Prop globalAgents: AgentPreset[] = [];
  @Prop callbacks: HostEditorCallbacks = new HostEditorCallbacks();
  @State private name: string = '';
  @State private icon: string = '⌘';
  @State private username: string = '';
  @State private password: string = '';
  @State private lanAddress: string = '';
  @State private lanPort: string = '22';
  @State private externalAddress: string = '';
  @State private externalPort: string = '22';
  @State private syncId: string = '';
  @State private syncFingerprint: string = '';
  @State private privateKey: string = '';
  @State private privateKeyPassphrase: string = '';
  @State private keyLoading: boolean = false;
  @State private selectedAgentIds: string[] = [];
  @State private errorText: string = '';

  aboutToAppear(): void {
    this.name = this.host?.name ?? '';
    this.icon = this.host?.icon ?? '⌘';
    this.username = this.host?.username ?? '';
    this.password = this.host?.password ?? '';
    this.lanAddress = this.host?.lanAddress ?? '';
    this.lanPort = String(this.host?.lanPort ?? 22);
    this.externalAddress = this.host?.externalAddress ?? this.host?.address ?? '';
    this.externalPort = String(this.host?.externalPort ?? this.host?.port ?? 22);
    this.syncId = this.host?.syncId ?? '';
    this.syncFingerprint = this.host?.syncFingerprint ?? '';
    const hostAgents: AgentPreset[] | undefined = this.host?.agents;
    this.selectedAgentIds = hostAgents === undefined ? [] : hostAgents.map((agent: AgentPreset): string => agent.id);
    if (this.host !== undefined) void this.loadPrivateKey();
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        Text(this.host === undefined ? '添加主机' : '编辑主机')
          .fontSize(20).fontWeight(FontWeight.Bold).fontColor('#F3F6FC');
        TextInput({ text: this.name, placeholder: '主机名称' }).attributeModifier(DARK_TEXT_INPUT).onChange((value: string): void => { this.name = value; });
        TextInput({ text: this.icon, placeholder: '主机图标' }).attributeModifier(DARK_TEXT_INPUT).onChange((value: string): void => { this.icon = value; });
        TextInput({ text: this.username, placeholder: 'SSH 用户名' }).attributeModifier(DARK_TEXT_INPUT).onChange((value: string): void => { this.username = value; });

        Text('内网 SSH 地址（可选）').fontSize(12).fontColor('#93A6C3');
        TextInput({ text: this.lanAddress, placeholder: '例如 192.168.1.10' }).attributeModifier(DARK_TEXT_INPUT)
          .onChange((value: string): void => { this.lanAddress = value; });
        TextInput({ text: this.lanPort, placeholder: '内网端口' }).attributeModifier(DARK_TEXT_INPUT).type(InputType.Number)
          .onChange((value: string): void => { this.lanPort = value; });

        Text('外网 SSH 地址（可选）').fontSize(12).fontColor('#93A6C3');
        TextInput({ text: this.externalAddress, placeholder: '域名或公网 IP' }).attributeModifier(DARK_TEXT_INPUT)
          .onChange((value: string): void => { this.externalAddress = value; });
        TextInput({ text: this.externalPort, placeholder: '外网端口' }).attributeModifier(DARK_TEXT_INPUT).type(InputType.Number)
          .onChange((value: string): void => { this.externalPort = value; });

        TextInput({ text: this.password, placeholder: 'SSH 密码（留空使用密钥）' }).attributeModifier(DARK_TEXT_INPUT).type(InputType.Password)
          .onChange((value: string): void => { this.password = value; });
        Row({ space: 8 }) {
          Text(this.keyLoading ? '正在读取 SSH 私钥…' :
            (this.privateKey.length > 0 ? '已配置 SSH 私钥' : '未配置 SSH 私钥'))
            .fontSize(12).fontColor('#B8C5D8').layoutWeight(1);
          Button('选择私钥文件').fontSize(11).onClick((): void => { void this.choosePrivateKey(); });
          if (this.privateKey.length > 0) {
            Button('移除').fontSize(11).onClick((): void => {
              this.privateKey = '';
              this.privateKeyPassphrase = '';
            });
          }
        }
        TextInput({ text: this.privateKeyPassphrase, placeholder: '私钥口令（如有）' }).attributeModifier(DARK_TEXT_INPUT).type(InputType.Password)
          .onChange((value: string): void => { this.privateKeyPassphrase = value; });

        TextInput({ text: this.syncId, placeholder: '同步身份标识（可选）' }).attributeModifier(DARK_TEXT_INPUT)
          .onChange((value: string): void => { this.syncId = value; });
        TextInput({ text: this.syncFingerprint, placeholder: '同步指纹（可选）' }).attributeModifier(DARK_TEXT_INPUT)
          .onChange((value: string): void => { this.syncFingerprint = value; });

        Text('此主机使用的 Agent').fontSize(13).fontColor('#D9E4F3');
        Text('不勾选时使用全局 Agent；密码、私钥和私钥口令均单独加密保存，不进入同步配置。')
          .fontSize(10).fontColor('#879BB6');
        ForEach(this.globalAgents, (agent: AgentPreset) => {
          Button(`${this.selectedAgentIds.includes(agent.id) ? '✓ ' : ''}${agent.icon} ${agent.name}`)
            .fontSize(11)
            .backgroundColor(this.selectedAgentIds.includes(agent.id) ? '#17394A' : '#151F31')
            .onClick((): void => this.toggleAgent(agent.id));
        }, (agent: AgentPreset): string => agent.id);

        if (this.errorText.length > 0) Text(this.errorText).fontSize(12).fontColor('#F0A1A1');
        Row({ space: 8 }) {
          Button('保存主机').enabled(!this.keyLoading).onClick((): void => this.save());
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

  private toggleAgent(id: string): void {
    this.selectedAgentIds = this.selectedAgentIds.includes(id) ?
      this.selectedAgentIds.filter((value: string): boolean => value !== id) : [...this.selectedAgentIds, id];
  }

  private async choosePrivateKey(): Promise<void> {
    try {
      const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      options.fileSuffixFilters = ['SSH 私钥|.pem,.key,.pub', '所有文件|.*'];
      const pickerView: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
      const results: string[] = await pickerView.select(options);
      if (results.length === 0) return;
      const file: fs.File = await fs.open(results[0], fs.OpenMode.READ_ONLY);
      try {
        const size: number = fs.statSync(file.fd).size;
        if (size <= 0 || size > 256 * 1024) throw new Error('私钥文件大小必须在 1 到 256 KiB 之间');
        const bytes: Uint8Array = new Uint8Array(size);
        let readBytes: number = 0;
        while (readBytes < size) {
          const count: number = fs.readSync(file.fd, bytes.buffer, { offset: readBytes, length: size - readBytes });
          if (count <= 0) break;
          readBytes += count;
        }
        if (readBytes !== size) throw new Error('无法完整读取私钥文件');
        this.privateKey = util.TextDecoder.create('utf-8').decodeToString(bytes);
      } finally {
        fs.closeSync(file.fd);
      }
      this.errorText = '';
    } catch (error) {
      this.errorText = error instanceof Error ? error.message : String(error);
    }
  }

  private async loadPrivateKey(): Promise<void> {
    if (this.host === undefined) return;
    this.keyLoading = true;
    try {
      const account: string = localStore.activeAccountName();
      this.privateKey = await localStore.loadSecret(account, hostPrivateKeySecret(this.host.id)) ?? '';
      this.privateKeyPassphrase = await localStore.loadSecret(account, hostPrivateKeyPassphraseSecret(this.host.id)) ?? '';
    } catch (error) {
      this.errorText = error instanceof Error ? error.message : String(error);
    } finally {
      this.keyLoading = false;
    }
  }

  private save(): void {
    try {
      const previous: HostProfile | undefined = this.host;
      const candidate: HostProfile = normalizeHostProfile({
        id: previous?.id ?? createId(),
        name: this.name,
        address: this.externalAddress.trim() || this.lanAddress.trim(),
        port: parsePort(this.externalPort, previous?.port ?? 22),
        username: this.username,
        password: this.password,
        icon: this.icon,
        directories: previous?.directories ?? [],
        syncFingerprint: this.syncFingerprint,
        syncId: this.syncId,
        lanAddress: this.lanAddress,
        externalAddress: this.externalAddress,
        legacyAddress: previous?.legacyAddress ?? '',
        lanPort: parsePort(this.lanPort, previous?.lanPort ?? 22),
        externalPort: parsePort(this.externalPort, previous?.externalPort ?? 22),
        agents: this.selectedAgentIds.length === 0 ? undefined : this.globalAgents.filter((agent: AgentPreset): boolean =>
          this.selectedAgentIds.includes(agent.id)),
        selectedAgent: previous?.selectedAgent,
        selectedAgentCommand: previous?.selectedAgentCommand,
        legacyKeys: previous?.legacyKeys,
        syncDeleted: previous?.syncDeleted,
        syncCanonicalId: previous?.syncCanonicalId
      });
      this.errorText = '';
      this.callbacks.onSave(candidate, this.privateKey, this.privateKeyPassphrase);
    } catch (error) {
      this.errorText = error instanceof Error ? error.message : String(error);
    }
  }
}

function parsePort(value: string, fallback: number): number {
  if (value.trim().length === 0) return fallback;
  const parsed: number = Number.parseInt(value, 10);
  return Number.isFinite(parsed) ? parsed : 0;
}

function createId(): string {
  return `${Date.now()}_${Math.floor(Math.random() * 1000000)}`;
}
