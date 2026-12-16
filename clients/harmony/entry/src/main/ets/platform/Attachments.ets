import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { http } from '@kit.NetworkKit';
import { RemoteEntry, Settings } from '../networking/RemoteTypes';
import { ClientMetadata } from '../networking/ClientMetadata';

const MAX_BYTES: number = 16 * 1024 * 1024;

export class DownloadControl {
  cancel: () => void = () => {};
}

interface UploadSnapshot { name: string; bytes: ArrayBuffer; }

export class Attachments {
  private static sequence: number = 0;
  private static pruning: boolean = false;
  private static downloads: Map<string, string> = new Map();
  private static references: Map<string, number> = new Map();

  static retain(uri: string): void {
    if (uri) { Attachments.references.set(uri, (Attachments.references.get(uri) || 0) + 1); }
  }
  static release(uri: string): void {
    const count = Attachments.references.get(uri) || 0;
    if (count <= 1) { Attachments.references.delete(uri); }
    else { Attachments.references.set(uri, count - 1); }
  }

  static async snapshot(uri: string): Promise<UploadSnapshot> {
    try {
      const file = await fs.open(uri, fs.OpenMode.READ_ONLY);
      try {
        const stat = await fs.stat(file.fd);
        if (!stat.isFile() || !file.name) { throw new Error('仅支持可读取的单个文件'); }
        if (stat.size > MAX_BYTES) { throw new Error('附件超过 16 MiB'); }
        const name = /\.(png|jpe?g)$/i.test(file.name) ? '' : file.name;
        const bytes = new ArrayBuffer(stat.size);
        const chunk = new ArrayBuffer(Math.min(65536, stat.size));
        const output = new Uint8Array(bytes);
        let offset = 0;
        while (offset < bytes.byteLength) {
          const count = await fs.read(file.fd, chunk, { offset: offset, length: Math.min(chunk.byteLength, stat.size - offset) });
          if (count <= 0) { throw new Error('附件读取不完整'); }
          output.set(new Uint8Array(chunk, 0, count), offset);
          offset += count;
        }
        if ((await fs.stat(file.fd)).size !== stat.size) { throw new Error('文件大小已改变'); }
        if (!name) {
          const source = image.createImageSource(bytes);
          try {
            const info = await source.getImageInfo();
            if (info.size.width * info.size.height > 40000000) { throw new Error('图片超过 4000 万像素'); }
            if (info.mimeType !== 'image/png' && info.mimeType !== 'image/jpeg') { throw new Error('图片格式无效'); }
          } finally { await source.release(); }
        }
        return { name: name, bytes: bytes };
      } finally { await fs.close(file); }
    } catch (error) { throw new Error(`附件处理失败：${error.message}`); }
  }

  static async download(settings: Settings, entry: RemoteEntry, cacheDir: string,
    progress: (received: number, total: number) => void = () => {}, reload: boolean = false,
    control?: DownloadControl): Promise<string> {
    const attachment = entry.attachment;
    const isFile = entry.kind === 'file';
    if (!attachment || !Number.isInteger(attachment.size) || attachment.size < 0 || attachment.size > MAX_BYTES || !/^\d+$/.test(entry.id)) {
      throw new Error('附件信息无效或超过限制');
    }
    if (isFile) {
      if (!attachment.name || attachment.name === '.' || attachment.name === '..' || /[\/\\\x00-\x1f]/.test(attachment.name)) {
        throw new Error('文件名无效');
      }
    } else if (!attachment.size || attachment.width * attachment.height > 40000000 ||
      (attachment.mime !== 'image/png' && attachment.mime !== 'image/jpeg')) {
      throw new Error('图片信息无效');
    }
    const key = `${settings.server}\n${settings.connection.token}\n${entry.id}`;
    const cached = Attachments.downloads.get(key);
    if (cached && !reload) {
      try {
        const stat = await fs.stat(cached);
        if (stat.size === attachment.size && Date.now() / 1000 - stat.mtime <= 7 * 86400) {
          Attachments.downloads.delete(key);
          Attachments.downloads.set(key, cached);
          progress(attachment.size, attachment.size);
          return fileUri.getUriFromPath(cached);
        }
      } catch (_) { }
    }
    Attachments.downloads.delete(key);
    const request = http.createHttp();
    let timer: number = -1;
    let incomplete: string = '';
    try {
      const bytes = new ArrayBuffer(attachment.size);
      let received = 0;
      let overflow = false;
      request.on('dataReceive', (chunk: ArrayBuffer) => {
        if (overflow) { return; }
        if (received + chunk.byteLength > bytes.byteLength) { overflow = true; return; }
        new Uint8Array(bytes).set(new Uint8Array(chunk), received);
        received += chunk.byteLength;
        progress(received, attachment.size);
      });
      const ended = new Promise<void>((resolve) => { request.on('dataEnd', () => { resolve(); }); });
      const timeout = new Promise<never>((_resolve, reject) => {
        if (control) { control.cancel = () => { reject(new Error('已取消下载')); }; }
        timer = setTimeout(() => { reject(new Error('附件下载超时，请重试')); }, 75000);
      });
      const response = request.requestInStream(`${settings.server}/v1/entries/${entry.id}/content`, {
        method: http.RequestMethod.GET,
        header: { 'Authorization': `Bearer ${settings.connection.token}`,
          'X-Paste-Platform': 'HarmonyOS', 'X-Paste-Version': ClientMetadata.version() },
        maxLimit: MAX_BYTES,
        connectTimeout: 10000,
        readTimeout: 60000
      });
      const status = await Promise.race([response, timeout]);
      if (status !== 200) { throw new Error(`附件下载 HTTP ${status}`); }
      await Promise.race([ended, timeout]);
      if (overflow || received !== attachment.size) { throw new Error('附件下载大小不符'); }
      const extension = attachment.mime === 'image/png' ? '.png' : '.jpg';
      const base = `${cacheDir}/remote-${Date.now()}-${++Attachments.sequence}`;
      if (isFile) { await fs.mkdir(base); }
      const path = isFile ? `${base}/${attachment.name}` : `${base}${extension}`;
      const file = await fs.open(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      incomplete = path;
      try {
        let offset = 0;
        while (offset < bytes.byteLength) {
          const count = await fs.write(file.fd, offset === 0 ? bytes : bytes.slice(offset));
          if (count <= 0) { throw new Error('附件缓存写入失败'); }
          offset += count;
        }
      } finally { await fs.close(file); }
      incomplete = '';
      Attachments.downloads.set(key, path);
      if (Attachments.downloads.size > 20) {
        for (const oldest of Attachments.downloads.keys()) {
          Attachments.downloads.delete(oldest);
          break;
        }
      }
      return fileUri.getUriFromPath(path);
    } catch (error) { throw new Error(`附件下载失败：${error.message}`); }
    finally {
      if (control) { control.cancel = () => {}; }
      if (timer !== -1) { clearTimeout(timer); }
      request.destroy();
      if (incomplete) { try { await fs.unlink(incomplete); } catch (_) { } }
    }
  }

  static async prune(cacheDir: string): Promise<void> {
    if (!cacheDir || Attachments.pruning) { return; }
    Attachments.pruning = true;
    try {
      const names = await fs.listFile(cacheDir);
      interface CachedFile { path: string; modified: number; }
      const files: CachedFile[] = [];
      for (const name of names) {
        if (/^remote-\d+-\d+$/.test(name)) {
          const directory = `${cacheDir}/${name}`;
          const children = await fs.listFile(directory);
          if (!children.length && Date.now() / 1000 - (await fs.stat(directory)).mtime > 300) { await fs.rmdir(directory); }
          for (const child of children) {
            const path = `${directory}/${child}`;
            files.push({ path: path, modified: (await fs.stat(path)).mtime });
          }
          continue;
        }
        if (!/^(remote|incoming)-[0-9-]+\.[a-zA-Z0-9]+$/.test(name)) { continue; }
        const path = `${cacheDir}/${name}`;
        const stat = await fs.stat(path);
        files.push({ path: path, modified: stat.mtime });
      }
      files.sort((a: CachedFile, b: CachedFile) => b.modified - a.modified);
      for (let i = 0; i < files.length; i++) {
        const file = files[i];
        // A short grace period protects shares and concurrent downloads.
        if (Attachments.references.has(fileUri.getUriFromPath(file.path)) || Date.now() / 1000 - file.modified < 300) { continue; }
        if (i >= 20 || Date.now() / 1000 - file.modified > 7 * 86400) { await fs.unlink(file.path); }
      }
    } catch (_) { console.warn('Attachment cache cleanup failed'); }
    finally { Attachments.pruning = false; }
  }
}
