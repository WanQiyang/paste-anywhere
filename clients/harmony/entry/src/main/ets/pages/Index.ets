import { ClientMetadata } from '../networking/ClientMetadata';
import { EntryPreview } from './EntryPreview';
import { ClipboardAccess } from '../platform/ClipboardAccess';
import { RemoteClipboard } from '../services/RemoteClipboard';
import { RemoteUser, RemoteEntry, formatSize } from '../networking/RemoteTypes';
import { util } from '@kit.ArkTS';

const MIN_DASHBOARD_HEIGHT = 628;
const FULL_DASHBOARD_HEIGHT = 728;
const CARD_HEIGHT = 62;
const CARD_GAP = 9;
const CARD_SLOTS = [0, 1, 2, 3, 4];

@Entry
@Component
struct Index {
  @StorageLink('operationStatus') @Watch('statusChanged') status: string = '';
  @State busy: boolean = false;
  @StorageLink('uploading') uploading: boolean = false;
  @StorageLink('serverAddress') server: string = '';
  @StorageLink('deviceName') deviceName: string = '';
  @StorageLink('accountName') account: string = '';
  @StorageLink('accountId') accountId: string = '';
  @StorageLink('networkConnected') connected: boolean = false;
  @StorageLink('onlineDeviceCount') onlineDevices: number = -1;
  @StorageLink('remoteEntries') entries: RemoteEntry[] = [];
  @StorageLink('remoteUsers') users: RemoteUser[] = [];
  @State invite: string = '';
  @State dropUserId: string = '';
  @State loginError: string = '';
  @State focusedField: string = '';
  @State appVersion: string = '';
  @State dashboardHeight: number = FULL_DASHBOARD_HEIGHT;

  aboutToAppear(): void {
    this.appVersion = `v ${ClientMetadata.version()}`;
  }

  // Interpolate shared spacing within the dashboard viewport, excluding the footer and system bars.
  private fit(compact: number, regular: number): number {
    const ratio = (this.dashboardHeight - MIN_DASHBOARD_HEIGHT) / (FULL_DASHBOARD_HEIGHT - MIN_DASHBOARD_HEIGHT);
    return Math.round(compact + (regular - compact) * Math.max(0, Math.min(1, ratio)));
  }

  private userCardSize(): number { return this.fit(76, 86); }

  private statusChanged(): void {
    if (!this.account || !this.status || this.status.startsWith('正在') || this.status === '暂时无法刷新，请稍后重试') { return; }
    try { this.getUIContext().getPromptAction().showToast({ message: this.status, duration: 2000 }); }
    catch (_) { }
  }

  private canLogin(): boolean {
    return !this.busy && this.server.trim().length > 0 &&
      this.deviceName.trim().length > 0 && this.invite.trim().length > 0;
  }

  private async connect(): Promise<void> {
    if (!this.canLogin()) { return; }
    this.busy = true;
    this.loginError = '';
    try {
      await RemoteClipboard.connect(this.server.trim(), this.deviceName.trim(), this.invite.trim());
      this.invite = '';
    } catch (error) {
      const message: string = error.message || '';
      const description = /^[\u4e00-\u9fff]/.test(message) ? message : '配对未完成。';
      this.loginError = description.startsWith('配对失败') ? description : '配对失败：' + description;
    }
    finally { this.busy = false; }
  }

  private async logout(): Promise<void> {
    if (this.busy || this.uploading) { return; }
    this.busy = true;
    try {
      if (!await this.confirmOperation('确定登出当前设备？', '登出')) { return; }
      await RemoteClipboard.logout();
      this.invite = ''; this.loginError = ''; this.focusedField = ''; this.dropUserId = '';
    } catch (error) { this.status = '登出失败，请检查连接后重试'; }
    finally { this.busy = false; }
  }
  private async clearClipboard(): Promise<void> {
    if (this.busy || this.uploading || !this.connected || this.entries.length === 0) { return; }
    this.busy = true;
    try {
      if (!await this.confirmOperation('确定清空在线剪贴板？', '清空')) { return; }
      if (!this.connected || this.entries.length === 0) { return; }
      await RemoteClipboard.clearClipboard();
    }
    catch (_) { this.status = '清空失败，请重试'; }
    finally { this.busy = false; }
  }

  private async confirmOperation(message: string, action: string): Promise<boolean> {
    try {
      const result = await this.getUIContext().getPromptAction().showDialog({
        message: message,
        buttons: [{ text: '取消', color: '#64738B' }, { text: action, color: '#D14343' }]
      });
      return result.index === 1;
    } catch (_) { return false; }
  }

  private async pasteAndUpload(): Promise<void> {
    if (this.busy || this.uploading || !this.connected) { return; }
    this.busy = true;
    this.status = '正在读取系统剪贴板…';
    try {
      await ClipboardAccess.captureAndUpload();
    } catch (error) { this.status = `粘贴上传失败：${error.message}`; }
    finally { this.busy = false; }
  }

  private previewText(index: number): string {
    if (index >= this.entries.length) { return '暂无内容'; }
    const entry = this.entries[index];
    if (entry.kind === 'image') { return '<图片>'; }
    if (entry.kind === 'file') { return '<文件> ' + (entry.attachment?.name || ''); }
    return entry.kind === 'text' ? entry.text.slice(0, 240).replace(/[\r\n\t]/g, ' ') : '<暂不支持的内容>';
  }
  private entrySize(index: number): string {
    if (index >= this.entries.length) { return ''; }
    const entry = this.entries[index];
    return formatSize(entry.size ?? entry.attachment?.size ?? new util.TextEncoder().encodeInto(entry.text).byteLength);
  }
  private entryTime(index: number): string {
    if (index >= this.entries.length) { return ''; }
    const date = new Date(this.entries[index].createdAt);
    return `${String(date.getMonth() + 1).padStart(2, '0')}/${String(date.getDate()).padStart(2, '0')} ${String(date.getHours()).padStart(2, '0')}:${String(date.getMinutes()).padStart(2, '0')}`;
  }
  private entryActions(index: number): void {
    if (this.busy || index >= this.entries.length) { return; }
    const entry = this.entries[index];
    if (entry.kind !== 'text' && entry.kind !== 'image' && entry.kind !== 'file') { return; }
    const dialog = new CustomDialogController({
      builder: EntryPreview({ entry: entry, previewHeight: Math.max(60, Math.min(320, this.dashboardHeight - 288)),
        onClose: () => { dialog.close(); } }),
      alignment: DialogAlignment.Center,
      autoCancel: true
    });
    dialog.open();
  }

  @Builder
  dashboard() {
    Scroll() {
      Column() {
        Row() {
          Column({ space: 11 }) {
            Text('Paste Anywhere').fontSize(26).fontWeight(FontWeight.Medium).fontColor('#1C2940')
              .maxLines(1).minFontSize(20).maxFontSize(26)
            Row({ space: 8 }) {
              Text('').width(8).height(8).borderRadius(4).backgroundColor(this.connected ? '#22A675' : '#DF6363')
                .accessibilityText(this.connected ? '已连接' : '未连接')
              Text(`${this.account}-${this.deviceName}${this.connected && this.onlineDevices >= 0 ? ` (${this.onlineDevices} 台在线)` : ''}`).fontSize(13).fontColor('#7C899D')
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
            }.width('100%')
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Button({ type: ButtonType.Normal }) {
            Image($r('app.media.logout')).width(22).height(22)
          }.width(40).height(40).borderRadius(10).backgroundColor(Color.Transparent)
            .margin({ left: 12 }).enabled(!this.busy && !this.uploading).accessibilityText('登出')
            .onClick(() => { void this.logout(); })
        }.width('100%').alignItems(VerticalAlign.Top)

        Text('信任域').fontSize(12).fontWeight(FontWeight.Medium).fontColor('#7C899D')
          .width('100%').margin({ top: this.fit(16, 24), bottom: 12 })
        Scroll() {
          Row({ space: 8 }) {
            ForEach(this.users, (user: RemoteUser) => {
              Column({ space: 6 }) {
                Text(user.name.slice(0, 1).toUpperCase()).fontSize(27).fontWeight(FontWeight.Medium).fontColor('#48658E')
                Text(user.name).fontSize(11).fontColor('#53677F').width('100%').textAlign(TextAlign.Center)
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              }.width(this.userCardSize()).aspectRatio(1)
                .justifyContent(FlexAlign.Center).padding(8).borderRadius(12)
                .backgroundColor(this.dropUserId === user.id ? '#DFEAFF' : user.id === this.accountId ? '#EDF3FF' : '#F6F8FC')
                .border({ width: this.dropUserId === user.id ? 2 : 1, color: this.dropUserId === user.id ? '#245CDB' : user.id === this.accountId ? '#D6E3FF' : '#F0F3F8' })
                .accessibilityText(user.name)
                .onDragEnter(() => { if (RemoteClipboard.dragId && this.connected) { this.dropUserId = user.id; } })
                .onDragMove(() => { if (RemoteClipboard.dragId && this.connected) { this.dropUserId = user.id; } })
                .onDragLeave(() => { this.dropUserId = ''; })
                .onDrop(() => { this.dropUserId = ''; if (this.connected) { void RemoteClipboard.send(user.id); } })
            }, (user: RemoteUser) => user.id)
          }
        }.width('100%').height(this.userCardSize() + 26)
          .scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).align(Alignment.Start)
          .padding(12).backgroundColor(Color.White).borderRadius(18).border({ width: 1, color: '#E7ECF4' })

        Row() {
          Text('在线剪贴板').fontSize(12).fontWeight(FontWeight.Medium).fontColor('#7C899D')
          Blank()
          PasteButton({ text: PasteDescription.PASTE, buttonType: ButtonType.Normal })
            .fontSize(14).fontColor('#245CDB').backgroundColor('#F4F6FA')
            .width(80).height(36).borderRadius(7)
            .padding({ left: 8, right: 8, top: 8, bottom: 8 })
            .enabled(this.connected && !this.busy && !this.uploading)
            .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
              if (result === PasteButtonOnClickResult.SUCCESS) {
                void this.pasteAndUpload();
              } else {
                this.status = '未获得剪贴板临时授权，请重新点击粘贴';
              }
            })
          Button('清空', { type: ButtonType.Normal }).fontSize(14).fontColor('#D14343')
            .backgroundColor('#F4F6FA').width(80).height(36).borderRadius(7).padding(8)
            .margin({ left: 8 })
            .enabled(this.connected && !this.busy && !this.uploading && this.entries.length > 0)
            .onClick(() => { void this.clearClipboard(); })
        }.width('100%').margin({ top: this.fit(18, 28), bottom: 12 })
        Column({ space: CARD_GAP }) {
          ForEach(CARD_SLOTS, (index: number) => {
            Row({ space: 12 }) {
              Text(`0${index + 1}`).fontSize(11).fontColor('#B1BDCE').width(20)
              Column({ space: 5 }) {
                Text(this.previewText(index)).fontSize(14).fontColor('#34465F').width('100%')
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  .ellipsisMode(this.entries[index]?.kind === 'file' ? EllipsisMode.CENTER : EllipsisMode.END)
                Row() {
                  Text(this.entrySize(index)).fontSize(10).fontColor('#A0ABBC')
                  Blank()
                  Text(this.entryTime(index)).fontSize(10).fontColor('#A0ABBC')
                }.width('100%')
              }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            }.width('100%').layoutWeight(1)
              .padding({ left: 16, right: 16 }).borderRadius(12)
              .backgroundColor(index < this.entries.length ? Color.White : '#F0F3F8')
              .border({ width: 1, color: index < this.entries.length ? '#E7ECF4' : '#E9EDF4' })
              .opacity(index < this.entries.length ? 1 : 0.6)
              .onClick(() => { this.entryActions(index); })
              .draggable(this.connected && !this.busy && index < this.entries.length)
              .dragPreviewOptions({
                mode: [DragPreviewMode.ENABLE_DEFAULT_SHADOW, DragPreviewMode.ENABLE_DEFAULT_RADIUS],
                numberBadge: false
              }, { defaultAnimationBeforeLifting: true })
              .onDragStart(() => {
                const id = index < this.entries.length ? this.entries[index].id : '';
                RemoteClipboard.dragId = id;
                return { extraInfo: id };
              })
              .onDragEnd(() => { RemoteClipboard.dragId = ''; this.dropUserId = ''; void RemoteClipboard.refresh(); })
          }, (index: number) => String(index))
        }.width('100%').layoutWeight(1)
          .constraintSize({ maxHeight: CARD_SLOTS.length * (CARD_HEIGHT + CARD_GAP) - CARD_GAP })
      }.width('100%').constraintSize({ maxWidth: 520 }).height(Math.max(MIN_DASHBOARD_HEIGHT, this.dashboardHeight))
        .padding({ left: 24, right: 24, top: this.fit(40, 64), bottom: 12 })
    }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Auto)
      .onAreaChange((_old: Area, area: Area) => {
        const height = Number(area.height);
        if (height > 0 && height !== this.dashboardHeight) { this.dashboardHeight = height; }
      })
  }

  @Builder
  pairing() {
    Column() {
      Scroll() {
        Column() {
          Column({ space: 20 }) {
            Image($r('app.media.app_icon')).width(64).height(64)
              .interpolation(ImageInterpolation.High).draggable(false)
            Text('Paste Anywhere').fontSize(32).fontWeight(FontWeight.Medium)
              .fontColor('#1C2940').width('100%').textAlign(TextAlign.Center)
          }.width('100%').margin({ bottom: 48 })

          Column() {
            Text('服务器地址').fontSize(13).fontWeight(FontWeight.Medium).fontColor('#64738B')
              .width('100%').margin({ bottom: 9 })
            TextInput({ text: this.server, placeholder: 'https://clip.example.com' })
              .height(48).fontSize(15).fontColor('#1C2940').placeholderColor('#A0ABBC')
              .padding({ left: 14, right: 14 }).backgroundColor('#F8FAFD').borderRadius(10)
              .border({ width: 1, color: this.focusedField === 'server' ? '#245CDB' : '#E4EAF3' })
              .caretColor('#245CDB').enabled(!this.busy)
              .onFocus(() => { this.focusedField = 'server'; })
              .onBlur(() => { this.focusedField = ''; })
              .onChange((value: string) => { this.server = value; })

            Text('设备名').fontSize(13).fontWeight(FontWeight.Medium).fontColor('#64738B')
              .width('100%').margin({ top: 22, bottom: 9 })
            TextInput({ text: this.deviceName, placeholder: '英文字母或数字' })
              .height(48).fontSize(15).fontColor('#1C2940').placeholderColor('#A0ABBC')
              .padding({ left: 14, right: 14 }).backgroundColor('#F8FAFD').borderRadius(10)
              .border({ width: 1, color: this.focusedField === 'device' ? '#245CDB' : '#E4EAF3' })
              .caretColor('#245CDB').enabled(!this.busy)
              .onFocus(() => { this.focusedField = 'device'; })
              .onBlur(() => { this.focusedField = ''; })
              .onChange((value: string) => { this.deviceName = value; })

            Text('配对码').fontSize(13).fontWeight(FontWeight.Medium).fontColor('#64738B')
              .width('100%').margin({ top: 22, bottom: 9 })
            TextInput({ text: this.invite, placeholder: '8 位配对码' }).type(InputType.Password)
              .height(48).fontSize(15).fontColor('#1C2940').placeholderColor('#A0ABBC')
              .padding({ left: 14, right: 14 }).backgroundColor('#F8FAFD').borderRadius(10)
              .border({ width: 1, color: this.focusedField === 'invite' ? '#245CDB' : '#E4EAF3' })
              .caretColor('#245CDB').enabled(!this.busy)
              .onFocus(() => { this.focusedField = 'invite'; })
              .onBlur(() => { this.focusedField = ''; })
              .onChange((value: string) => { this.invite = value; })

            Button(this.busy ? '配对中…' : '配对').width('100%').height(48).borderRadius(10)
              .fontSize(16).fontWeight(FontWeight.Medium)
              .margin({ top: 30 }).enabled(this.canLogin())
              .backgroundColor(this.canLogin() ? '#245CDB' : '#E9EEF6')
              .fontColor(this.canLogin() ? '#FFFFFF' : '#9AA6BA')
              .onClick(() => { void this.connect(); })
          }.width('100%').padding(26).backgroundColor(Color.White).borderRadius(20)
            .border({ width: 1, color: '#E7ECF4' })
            .shadow({ radius: 28, color: '#0A273F6A', offsetX: 0, offsetY: 8 })

          Text(this.loginError).fontSize(13).fontColor('#B45353').textAlign(TextAlign.Center)
            .width('100%').constraintSize({ minHeight: 20 }).margin({ top: 20 }).padding({ left: 8, right: 8 })
        }.width('100%').constraintSize({ maxWidth: 440 }).padding({ left: 24, right: 24, top: 40, bottom: 32 })
      }.width('100%').layoutWeight(1).align(Alignment.Center)
      Button('隐私政策').height(44).fontSize(14).fontColor('#245CDB').backgroundColor(Color.Transparent)
        .onClick(() => {
          const uiContext = this.getUIContext();
          uiContext.getRouter().pushUrl({ url: 'pages/PrivacyPolicy' }).catch(() => {
            uiContext.getPromptAction().showToast({ message: '暂时无法打开隐私政策' });
          });
        })
    }.width('100%').layoutWeight(1)
  }

  build() {
    Column() {
      if (this.account) {
        this.dashboard()
      } else {
        this.pairing()
      }
      Text(this.appVersion).fontSize(11).fontColor('#A1ACBC').height(16).width('100%')
        .textAlign(TextAlign.Center).margin({ top: 4, bottom: $r('app.float.navigation_clearance') })
    }.width('100%').height('100%').backgroundColor('#F4F6FA')
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
