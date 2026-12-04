import common from '@ohos.app.ability.common';
import { MeetingRecord, MeetingStore } from '../jarvis/meeting/MeetingStore';
import { MeetingRecorder, MeetingRecorderListener } from '../jarvis/meeting/MeetingRecorder';
import { VoicePerceptor, VoicePerceptorConfig } from '../jarvis/VoicePerceptor';
import { requestMicrophonePermission } from '../jarvis/AudioTaskService';
import { SherpaModelManager } from '../jarvis/SherpaModelManager';
import { JarvisCoordinator } from '../jarvis/JarvisCoordinator';
import { DARK_TEXT_INPUT } from '../components/DarkTextInputModifier';

class MeetingPageRecorderListener implements MeetingRecorderListener {
  private readonly changeHandler: (record: MeetingRecord) => void;
  private readonly errorHandler: (message: string) => void;

  constructor(changeHandler: (record: MeetingRecord) => void, errorHandler: (message: string) => void) {
    this.changeHandler = changeHandler;
    this.errorHandler = errorHandler;
  }

  onChange(record: MeetingRecord): void { this.changeHandler(record); }
  onError(message: string): void { this.errorHandler(message); }
}

@Component
export struct MeetingPage {
  @Prop context: common.UIAbilityContext;
  @Prop coordinator: JarvisCoordinator;
  @Prop store: MeetingStore;
  @Prop recorder: MeetingRecorder;
  @Prop perceptor: VoicePerceptor;
  @Prop modelManager: SherpaModelManager;
  @State private records: MeetingRecord[] = [];
  @State private selectedId: string = '';
  @State private titleInput: string = '';
  @State private renameInput: string = '';
  @State private statusText: string = '录音前台启动，文本加密保存在当前账号';
  @State private busy: boolean = false;
  @State private modelProgress: number = -1;
  @State private modelReady: boolean = false;
  @State private nowMillis: number = Date.now();
  private clockTimer: number = -1;

  aboutToAppear(): void {
    void this.refresh();
    this.clockTimer = setInterval((): void => { this.nowMillis = Date.now(); }, 1000);
  }

  aboutToDisappear(): void { if (this.clockTimer >= 0) clearInterval(this.clockTimer); this.clockTimer = -1; }

  build() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Column({ space: 3 }) {
          Text('会议记录').fontSize(21).fontWeight(FontWeight.Bold).fontColor('#F3F6FC');
          Text(this.statusText).fontSize(10).fontColor('#91A4C0');
        }.alignItems(HorizontalAlign.Start).layoutWeight(1);
        if (this.modelProgress >= 0) Text(`模型 ${this.modelProgress}%`).fontSize(10).fontColor('#28D7D0');
      }.width('100%');

      Row({ space: 7 }) {
        TextInput({ text: this.titleInput, placeholder: '会议标题（可留空自动命名）' }).attributeModifier(DARK_TEXT_INPUT)
          .layoutWeight(1).height(42).onChange((value: string): void => { this.titleInput = value; });
        Button(this.recorder.isRecording() ? '录音中' : '开始录音')
          .enabled(!this.busy && !this.recorder.isActive())
          .backgroundColor('#126B75').onClick((): void => { void this.startMeeting(); });
        if (this.recorder.isRecording()) {
          Button('暂停').backgroundColor('#4A2730').onClick((): void => { void this.pauseMeeting(); });
        } else if (this.recorder.currentRecord()?.status === 'paused') {
          Button('继续').backgroundColor('#17394A').onClick((): void => { void this.resumeMeeting(); });
        }
        if (this.recorder.isActive()) {
          Button('结束').backgroundColor('#4A2730').onClick((): void => { void this.stopMeeting(); });
        }
      }.width('100%');

      if (!this.modelReady) {
        Button(this.modelProgress >= 0 ? `下载离线中文模型 ${this.modelProgress}%` : '下载离线中文模型（约 82 MB）')
          .enabled(this.modelProgress < 0 && !this.busy)
          .width('100%').height(36).backgroundColor('#173344')
          .onClick((): void => { void this.downloadModel(); });
      }

      Row({ space: 10 }) {
        Scroll() {
          Column({ space: 7 }) {
            ForEach(this.records, (record: MeetingRecord) => {
              Button({ type: ButtonType.Normal, stateEffect: true }) {
                Column({ space: 4 }) {
                  Text(record.title).fontSize(12).fontColor('#E7ECF5').maxLines(2).width('100%');
                  Text(`${this.formatTime(record.startedAt)} · ${this.formatDuration(record.durationMillis)} · ${record.status}`)
                    .fontSize(9).fontColor('#8EA3C2').width('100%');
                }.alignItems(HorizontalAlign.Start).width('100%');
              }
              .padding(10).width('100%').backgroundColor(this.selectedId === record.id ? '#17384A' : '#121C2D')
              .onClick((): void => { this.selectedId = record.id; this.renameInput = record.title; });
            }, (record: MeetingRecord): string => record.id);
            if (this.records.length === 0) Text('尚无会议记录。').fontSize(11).fontColor('#91A4C0').padding(12);
          }.width('100%').alignItems(HorizontalAlign.Start);
        }
        .width('36%').height('100%').scrollBar(BarState.Auto);

        Scroll() {
          Column({ space: 9 }) {
            if (this.selectedRecord() !== undefined) {
              this.selectedMeetingDetails(this.selectedRecord() as MeetingRecord);
            } else {
              Text('从左侧打开会议，或开始一场新录音。').fontSize(12).fontColor('#91A4C0').width('100%').padding(12);
            }
          }.alignItems(HorizontalAlign.Start).width('100%');
        }
        .layoutWeight(1).height('100%').padding(10).backgroundColor('#101827').borderRadius(10);
      }.layoutWeight(1).width('100%').alignItems(VerticalAlign.Top);
    }
    .alignItems(HorizontalAlign.Start).padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .width('100%').layoutWeight(1).backgroundColor('#0B1020');
  }

  @Builder
  private selectedMeetingDetails(record: MeetingRecord) {
    Text(record.title).fontSize(17).fontWeight(FontWeight.Bold).fontColor('#F3F6FC').width('100%');
    Text(`${this.formatTime(record.startedAt)} · ${this.formatDuration(this.currentDuration(record))} · ${record.status}`)
      .fontSize(10).fontColor('#91A4C0').width('100%');
    Row({ space: 6 }) {
      TextInput({ text: this.renameInput, placeholder: '重命名' }).attributeModifier(DARK_TEXT_INPUT).layoutWeight(1).height(38)
        .onChange((value: string): void => { this.renameInput = value; });
      Button('保存标题').fontSize(10).onClick((): void => { void this.renameMeeting(record.id); });
      Button('删除').fontSize(10).backgroundColor('#4A2730').onClick((): void => { this.confirmDelete(record.id); });
    }.width('100%');
    Text('逐字稿').fontSize(12).fontWeight(FontWeight.Bold).fontColor('#28D7D0').width('100%');
    Text(record.transcript || '录音后识别到的内容会实时加密保存到本机。')
      .fontSize(12).fontColor('#E7ECF5').width('100%')
      .textSelectable(TextSelectableMode.SELECTABLE_UNFOCUSABLE);
    Row({ space: 6 }) {
      Button(this.busy ? '处理中…' : '生成会议纪要')
        .enabled(!this.busy && record.transcript.trim().length > 0 && !this.recorder.isActive())
        .onClick((): void => { void this.summarize(record); });
      if (record.summary !== undefined && record.summary.length > 0) {
        Text('纪要已保存').fontSize(10).fontColor('#28D7D0');
      }
    }.width('100%');
    if (record.summary !== undefined && record.summary.length > 0) {
      Text(record.summary).fontSize(12).fontColor('#E7ECF5').width('100%')
        .textSelectable(TextSelectableMode.SELECTABLE_UNFOCUSABLE);
    }
  }

  private selectedRecord(): MeetingRecord | undefined {
    const current: MeetingRecord | undefined = this.recorder.currentRecord();
    if (current !== undefined && current.id === this.selectedId) return current;
    return this.records.find((record: MeetingRecord): boolean => record.id === this.selectedId);
  }

  private async startMeeting(): Promise<void> {
    this.busy = true;
    try {
      const config = await this.coordinator.configuration();
      const microphonePermissionGranted: boolean = await requestMicrophonePermission(this.context);
      if (!microphonePermissionGranted) throw new Error('未授予麦克风权限，无法录制会议。');
      if (config.asrMode !== 'cloud' && !await this.modelManager.verifyInstalled()) {
        throw new Error('请先下载并校验离线语音模型，或在设置中配置云端 ASR。');
      }
      const voiceConfig: VoicePerceptorConfig = {
        asrMode: config.asrMode, wakeWord: config.wakeWord, cloudAsrEnabled: config.cloudAsrEnabled,
        cloudAsrUrl: config.cloudAsrUrl, cloudAsrModel: config.cloudAsrModel, cloudAsrApiKey: config.cloudAsrApiKey,
        alwaysTranscribe: true, microphonePermissionGranted: true, foregroundStart: true,
        continueInBackground: config.meetingContinueInBackground
      };
      const record: MeetingRecord = await this.recorder.start(this.titleInput, voiceConfig, new MeetingPageRecorderListener(
        (value: MeetingRecord): void => {
          this.selectedId = value.id;
          this.statusText = `录音中 · ${this.formatDuration(this.currentDuration(value))}`;
          this.records = [value, ...this.records.filter((item: MeetingRecord): boolean => item.id !== value.id)];
        },
        (message: string): void => { this.statusText = message; }
      ));
      this.selectedId = record.id;
      this.titleInput = '';
      this.statusText = '录音中；转写内容加密保存在本账号';
      await this.refresh();
    } catch (error) { this.statusText = error instanceof Error ? error.message : String(error); }
    finally { this.busy = false; }
  }

  private async pauseMeeting(): Promise<void> {
    try { await this.recorder.pause(); this.statusText = '录音已暂停'; await this.refresh(); }
    catch (error) { this.statusText = error instanceof Error ? error.message : String(error); }
  }

  private async resumeMeeting(): Promise<void> {
    try {
      if (!await requestMicrophonePermission(this.context)) throw new Error('未授予麦克风权限，无法继续录音。');
      await this.recorder.resume(); this.statusText = '录音已继续'; await this.refresh();
    }
    catch (error) { this.statusText = error instanceof Error ? error.message : String(error); }
  }

  private async stopMeeting(): Promise<void> {
    try { await this.recorder.stop(); this.statusText = '会议录音已保存'; await this.refresh(); }
    catch (error) { this.statusText = error instanceof Error ? error.message : String(error); }
  }

  private async downloadModel(): Promise<void> {
    try {
      this.modelProgress = 0;
      await this.modelManager.install((percent: number): void => { this.modelProgress = percent; });
      this.modelReady = true;
      this.statusText = '离线中文语音模型已校验';
    } catch (error) { this.statusText = error instanceof Error ? error.message : String(error); }
    finally { this.modelProgress = -1; }
  }

  private async summarize(record: MeetingRecord): Promise<void> {
    this.busy = true;
    try {
      const summary: string = await this.coordinator.summarizeMeeting(record.transcript);
      const updated: MeetingRecord = { id: record.id, title: record.title, startedAt: record.startedAt,
        endedAt: record.endedAt, durationMillis: record.durationMillis, transcript: record.transcript,
        segments: record.segments, summary, status: record.status, titleManuallyEdited: record.titleManuallyEdited };
      await this.store.save(updated);
      this.statusText = '会议纪要已生成并保存';
      await this.refresh();
    } catch (error) { this.statusText = error instanceof Error ? error.message : String(error); }
    finally { this.busy = false; }
  }

  private async renameMeeting(id: string): Promise<void> {
    await this.store.rename(id, this.renameInput);
    this.statusText = '会议标题已更新';
    await this.refresh();
  }

  private confirmDelete(id: string): void {
    AlertDialog.show({
      title: '删除会议记录', message: '这将删除该会议的逐字稿和纪要，无法恢复。',
      primaryButton: { value: '取消', action: (): void => {} },
      secondaryButton: { value: '删除', action: (): void => { void this.deleteMeeting(id); } }
    });
  }

  private async deleteMeeting(id: string): Promise<void> {
    await this.store.delete(id);
    if (this.selectedId === id) this.selectedId = '';
    this.statusText = '会议记录已删除';
    await this.refresh();
  }

  private async refresh(): Promise<void> {
    this.records = await this.store.list();
    this.modelReady = await this.modelManager.verifyInstalled();
    const current: MeetingRecord | undefined = this.recorder.currentRecord();
    if (current !== undefined && !this.records.some((record: MeetingRecord): boolean => record.id === current.id)) {
      this.records = [current, ...this.records];
    }
    if (this.selectedId.length === 0 && this.records.length > 0) this.selectedId = this.records[0].id;
  }

  private currentDuration(record: MeetingRecord): number {
    const current: MeetingRecord | undefined = this.recorder.currentRecord();
    if (current === undefined || current.id !== record.id) return record.durationMillis;
    return this.recorder.elapsedDurationMillis(this.nowMillis);
  }

  private formatTime(value: number): string { return new Date(value).toLocaleString(); }

  private formatDuration(value: number): string {
    const total: number = Math.floor(Math.max(0, value) / 1000);
    const hours: number = Math.floor(total / 3600);
    const minutes: number = Math.floor((total % 3600) / 60);
    const seconds: number = total % 60;
    return hours > 0 ? `${hours}:${String(minutes).padStart(2, '0')}:${String(seconds).padStart(2, '0')}` :
      `${minutes}:${String(seconds).padStart(2, '0')}`;
  }
}
