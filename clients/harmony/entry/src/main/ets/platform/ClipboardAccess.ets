import { common, Want } from '@kit.AbilityKit';
import { systemShare } from '@kit.ShareKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { fileIo as fs, fileUri, picker } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { RemoteClipboard } from '../services/RemoteClipboard';

// Explicit clipboard reads/writes and platform sharing.
export class ClipboardAccess {
  private static generation: number = 0;

  static async captureAndUpload(): Promise<void> {
    const available = RemoteClipboard.sessionAvailable();
    const generation = ++ClipboardAccess.generation;
    RemoteClipboard.incoming();
    // Called directly from a successful PasteButton callback using its temporary authorization.
    // Read one snapshot; later clipboard changes do not replace this upload.
    const data = await pasteboard.getSystemPasteboard().getData();
    if (generation !== ClipboardAccess.generation || !available()) { return; }
    if (data.getRecordCount() !== 1) {
      throw new Error('仅支持单条文本、单张图片或单个文件');
    }
    const record = data.getRecord(0);
    let text = '';
    let uri = '';
    let png: ArrayBuffer | undefined = undefined;
    if (record.uri && record.uri.startsWith('file://')) {
      uri = record.uri;
    } else if (record.pixelMap) {
      const pixels = record.pixelMap;
      try {
        const info = await pixels.getImageInfo();
        if (info.size.width * info.size.height > 40000000) { throw new Error('图片超过 4000 万像素'); }
        const packer = image.createImagePacker();
        try {
          png = await packer.packToData(pixels, { format: 'image/png', quality: 100 });
          if (png.byteLength > 16 * 1024 * 1024) { throw new Error('图片超过 16 MiB'); }
        } finally { await packer.release(); }
      } finally { await pixels.release(); }
    } else {
      text = data.getPrimaryText();
      if (!text) { throw new Error('剪贴板为空，或没有可读取的内容'); }
    }
    if (generation !== ClipboardAccess.generation || !available()) { return; }
    await RemoteClipboard.upload(text, uri, png);
  }

  static async receive(want: Want): Promise<void> {
    if (want.action !== 'ohos.want.action.sendData') {
      return;
    }
    const generation = ++ClipboardAccess.generation;
    const available = RemoteClipboard.sessionAvailable();
    RemoteClipboard.incoming();
    AppStorage.setOrCreate('operationStatus', '正在读取系统分享…');
    try {
      const shared = await systemShare.getSharedData(want);
      const records = shared.getRecords();
      if (records.length !== 1) {
        throw new Error('仅支持单条文本、单张图片或单个文件，请重新分享。');
      }
      const record = records[0];
      let text = '';
      let uri = '';
      if (record.uri && record.uri.startsWith('file://')) {
        uri = record.uri;
      } else if (record.content !== undefined &&
        (uniformTypeDescriptor.getTypeDescriptor(record.utd).belongsTo(uniformTypeDescriptor.UniformDataType.TEXT) ||
          record.utd === uniformTypeDescriptor.UniformDataType.HYPERLINK)) {
        text = record.content;
      } else {
        throw new Error(`暂不支持此分享类型：${record.utd}`);
      }
      if (generation !== ClipboardAccess.generation || !available()) {
        return;
      }
      try {
        AppStorage.setOrCreate('operationStatus', uri ? '正在上传附件…' : '正在上传文本…');
        await RemoteClipboard.upload(text, uri);
      } catch (error) {
        if (generation === ClipboardAccess.generation) {
          AppStorage.setOrCreate('operationStatus', `已接收，上传失败：${error.message}`);
        }
      }
    } catch (error) {
      if (generation === ClipboardAccess.generation) {
        AppStorage.setOrCreate('operationStatus', `接收失败：${error.message}`);
      }
    }
  }

  static async save(context: common.UIAbilityContext, uri: string, name: string, available: () => boolean): Promise<boolean> {
    const targets = await new picker.DocumentViewPicker(context).save({ newFileNames: [name] });
    if (!targets.length || !available()) { return false; }
    const source = await fs.open(uri, fs.OpenMode.READ_ONLY);
    try {
      if (!available()) { return false; }
      const target = await fs.open(targets[0], fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      try {
        if (!available()) { return false; }
        await fs.copyFile(source.fd, target.fd);
      } finally { await fs.close(target); }
    } finally { await fs.close(source); }
    return true;
  }

  static async copy(text: string, uri: string, available: () => boolean): Promise<void> {
    try {
      if (!uri) {
        if (!available()) { throw new Error('内容已清空或配对状态已改变'); }
        await pasteboard.getSystemPasteboard().setData(
          pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text));
        return;
      }
      const file = await fs.open(uri, fs.OpenMode.READ_ONLY);
      try {
        const source = image.createImageSource(file.fd);
        try {
          const pixels = await source.createPixelMap();
          try {
            if (!available()) { throw new Error('内容已清空或配对状态已改变'); }
            await pasteboard.getSystemPasteboard().setData(
              pasteboard.createData(pasteboard.MIMETYPE_PIXELMAP, pixels));
          } finally {
            await pixels.release();
          }
        } finally {
          await source.release();
        }
      } finally {
        await fs.close(file);
      }
    } catch (error) {
      throw new Error(`系统剪贴板操作失败 (${error.code}): ${error.message}`);
    }
  }

  static async share(context: common.UIAbilityContext, text: string, uri: string, utd: string): Promise<void> {
    try {
      if (utd === 'general.file') {
        const name = new fileUri.FileUri(uri).name;
        const dot = name.lastIndexOf('.');
        if (dot > 0) {
          try { utd = uniformTypeDescriptor.getUniformDataTypeByFilenameExtension(name.slice(dot).toLowerCase()) || utd; }
          catch (_) { /* Unknown extensions remain general files. */ }
        }
      }
      const record: systemShare.SharedRecord = uri ? { utd: utd, uri: uri } : {
        utd: uniformTypeDescriptor.UniformDataType.PLAIN_TEXT, content: text
      };
      const controller = new systemShare.ShareController(new systemShare.SharedData(record));
      await controller.show(context, {});
    } catch (error) {
      throw new Error(`系统分享操作失败 (${error.code}): ${error.message}`);
    }
  }
}
