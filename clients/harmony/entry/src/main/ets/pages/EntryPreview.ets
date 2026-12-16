import { common } from '@kit.AbilityKit';
import { RemoteEntry, formatSize } from '../networking/RemoteTypes';
import { RemoteClipboard } from '../services/RemoteClipboard';
import { ClipboardAccess } from '../platform/ClipboardAccess';
import { Attachments, DownloadControl } from '../platform/Attachments';

@CustomDialog
export struct EntryPreview {
  controller?: CustomDialogController;
  onClose: () => void = () => {};
  entry: RemoteEntry = { id: '', userId: '', senderId: '', sourceDeviceId: '', kind: 'text', text: '', createdAt: 0 };
  previewHeight: number = 280;
  @State uri: string = '';
  @State loading: boolean = false;
  @State received: number = 0;
  @State total: number = 0;
  @State error: string = '';
  @State working: boolean = false;
  private closed: boolean = false;
  private transfer: DownloadControl = new DownloadControl();
  private available: () => boolean = () => false;

  aboutToAppear(): void {
    this.available = RemoteClipboard.entryAvailable(this.entry);
    if (this.entry.kind === 'image') { void this.load(); }
  }
  aboutToDisappear(): void { this.closed = true; this.transfer.cancel(); Attachments.release(this.uri); this.uri = ''; }

  private close(): void {
    this.onClose();
    this.closed = true;
  }

  private async load(): Promise<void> {
    if (this.closed || this.loading || this.working) { return; }
    this.loading = true;
    this.received = 0;
    this.total = this.entry.attachment?.size || 0;
    const reload = this.error.length > 0;
    this.error = '';
    try {
      const content = await RemoteClipboard.prepare(this.entry, (received: number, total: number) => {
        if (!this.closed) { this.received = received; this.total = total; }
      }, reload, this.transfer);
      if (!this.closed) {
        Attachments.release(this.uri);
        this.uri = content.uri;
        Attachments.retain(this.uri);
      }
    } catch (error) {
      if (!this.closed) { this.error = error.message || '图片加载失败，请重试'; }
    } finally { if (!this.closed) { this.loading = false; } }
  }

  private async act(action: string): Promise<void> {
    if (this.closed || this.working || this.loading) { return; }
    this.working = true;
    this.error = '';
    this.received = 0;
    this.total = this.entry.attachment?.size || 0;
    const available = this.available;
    let retained = '';
    try {
      if (!available()) { throw new Error('内容已失效'); }
      const content = await RemoteClipboard.prepare(this.entry, (received: number, total: number) => {
        if (!this.closed) { this.received = received; this.total = total; }
      }, false, this.transfer);
      if (this.closed || !available()) { return; }
      retained = content.uri;
      Attachments.retain(retained);
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      if (action === '下载') {
        if (!await ClipboardAccess.save(context, content.uri, this.entry.attachment?.name || 'file', () => !this.closed && available())) { return; }
      } else if (action === '分享') {
        await ClipboardAccess.share(context, content.text, content.uri, content.utd);
      } else if (this.entry.kind !== 'file') { await ClipboardAccess.copy(content.text, content.uri, () => !this.closed && available()); }
      if (this.closed) { return; }
      this.getUIContext().getPromptAction().showToast({ message: action === '分享' ? '已打开分享' : `已${action}`, duration: 2000 });
      this.close();
    } catch (_) { if (!this.closed) { this.error = '操作失败，请重试'; } }
    finally { Attachments.release(retained); this.working = false; }
  }

  build() {
    Column({ space: 16 }) {
      if (this.entry.kind === 'image') {
        Stack() {
          if (this.loading) {
            Column({ space: 12 }) {
              LoadingProgress().width(28).height(28).color('#245CDB')
              Text('正在加载图片…').fontSize(13).fontColor('#7C899D')
              Text(`${Math.floor(this.received / 1024)} / ${Math.ceil(this.total / 1024)} KiB`)
                .fontSize(12).fontColor('#7C899D')
            }
          } else if (this.uri) {
            Image(this.uri).width('100%').height('100%').objectFit(ImageFit.Contain)
              .draggable(false).onError(() => {
                if (!this.closed) {
                  Attachments.release(this.uri); this.uri = ''; this.error = '图片无法显示，请重试';
                }
              })
          } else {
            Button('重新加载').fontSize(14).enabled(!this.working).onClick(() => { void this.load(); })
          }
        }.width('100%').height(this.previewHeight).backgroundColor('#F4F6FA').borderRadius(12).clip(true)
      } else {
        Scroll() {
          Text(this.entry.kind === 'file' ? `${this.entry.attachment?.name}\n${formatSize(this.entry.attachment?.size || 0)}` : this.entry.text)
            .fontSize(15).lineHeight(23).fontColor('#34465F')
            .wordBreak(WordBreak.BREAK_ALL).width('100%').padding(14)
        }.width('100%').constraintSize({ maxHeight: this.previewHeight })
          .scrollBar(BarState.Auto).align(Alignment.TopStart).backgroundColor('#F4F6FA').borderRadius(12)
      }
      if (this.working && this.entry.kind === 'file') {
        Text(`${formatSize(this.received)} / ${formatSize(this.total)}`).fontSize(12).fontColor('#7C899D')
      }
      if (this.error) {
        Text(this.error).fontSize(12).fontColor('#B45353').width('100%')
      }
      Column({ space: 8 }) {
        Button('关闭').width('100%').height(40).backgroundColor(Color.Transparent).fontColor('#64738B')
          .onClick(() => { this.close(); })
        Button(this.entry.kind === 'file' ? '下载' : '复制').width('100%').height(40)
          .backgroundColor('#F4F6FA').fontColor('#34465F').enabled(!this.working && !this.loading)
          .onClick(() => { void this.act(this.entry.kind === 'file' ? '下载' : '复制'); })
        Button('分享').width('100%').height(40).backgroundColor('#F4F6FA').fontColor('#34465F')
          .enabled(!this.working && !this.loading).onClick(() => { void this.act('分享'); })
      }
    }.padding(24).width('100%')
  }
}
