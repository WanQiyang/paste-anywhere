using System.IO;
using System.Windows;
using System.Windows.Media.Imaging;

namespace PasteAnywhere.Platform;

public sealed record ClipboardContent(string? Text, byte[]? Image, string? FileName = null, byte[]? FileBytes = null)
{
    public static Task<ClipboardContent> Capture(CancellationToken ct) => Capture(System.Windows.Clipboard.GetDataObject(), ct);

    internal static Task<ClipboardContent> Capture(System.Windows.IDataObject? data, CancellationToken ct)
    {
        var path = FilePath(data);
        return path == null ? Task.FromResult(ReadContent(data)) : Task.Run(() => ReadFile(path), ct);
    }

    private static string? FilePath(System.Windows.IDataObject? data)
    {
        if (data?.GetDataPresent(System.Windows.DataFormats.FileDrop) != true) return null;
        if (data.GetData(System.Windows.DataFormats.FileDrop) is not string[] { Length: 1 } files)
            throw new IOException("仅支持单个文件");
        return files[0];
    }

    private static ClipboardContent ReadFile(string path)
    {
        if (Directory.Exists(path)) throw new IOException("不支持文件夹");
        using var file = File.OpenRead(path);
        var length = file.Length;
        if (length > 16 * 1024 * 1024) throw new IOException("文件超过 16 MiB");
        var bytes = new byte[length];
        file.ReadExactly(bytes);
        if (Path.GetExtension(path).ToLowerInvariant() is not (".png" or ".jpg" or ".jpeg"))
            return new ClipboardContent(null, null, Path.GetFileName(path), bytes);
        Decode(bytes);
        return new ClipboardContent(null, bytes);
    }

    private static ClipboardContent ReadContent(System.Windows.IDataObject? data)
    {
        if (data == null) throw new IOException("当前剪贴板为空");
        // Screenshot tools may expose a DIB with an unused (all-zero) alpha channel.
        // Prefer their encoded PNG rather than converting that DIB into a transparent PNG.
        foreach (var format in new[] { "PNG", "image/png" })
        {
            if (!data.GetDataPresent(format, false)) continue;
            byte[]? bytes = null;
            var value = data.GetData(format, false);
            if (value is Stream source)
            {
                var position = source.CanSeek ? source.Position : 0;
                try
                {
                    if (source.CanSeek) source.Position = 0;
                    using var output = new MemoryStream();
                    var buffer = new byte[81920];
                    int count;
                    while ((count = source.Read(buffer, 0, buffer.Length)) > 0)
                    {
                        if (output.Length + count > 16 * 1024 * 1024) throw new IOException("图片超过 16 MiB");
                        output.Write(buffer, 0, count);
                    }
                    bytes = output.ToArray();
                }
                finally { if (source.CanSeek) source.Position = position; }
            }
            else if (value is byte[] encoded) bytes = encoded;
            if (bytes == null) continue;
            if (bytes.Length > 16 * 1024 * 1024) throw new IOException("图片超过 16 MiB");
            Decode(bytes);
            return new ClipboardContent(null, bytes);
        }
        if (data.GetDataPresent(System.Windows.DataFormats.Bitmap))
        {
            var bitmap = data.GetData(System.Windows.DataFormats.Bitmap) as BitmapSource ?? throw new IOException("无法读取剪贴板图片");
            CheckDimensions(bitmap);
            using var stream = new MemoryStream();
            var encoder = new PngBitmapEncoder();
            encoder.Frames.Add(BitmapFrame.Create(bitmap));
            encoder.Save(stream);
            if (stream.Length > 16 * 1024 * 1024) throw new IOException("编码后的图片超过 16 MiB");
            return new ClipboardContent(null, stream.ToArray());
        }
        if (data.GetDataPresent(System.Windows.DataFormats.UnicodeText))
        {
            var text = data.GetData(System.Windows.DataFormats.UnicodeText) as string ?? "";
            if (text.Length > 0) return new ClipboardContent(text, null);
        }
        throw new IOException("剪贴板为空，或不包含文本、单张图片或单个文件");
    }

    public static BitmapSource Decode(byte[] bytes)
    {
        using var stream = new MemoryStream(bytes);
        var decoder = BitmapDecoder.Create(stream, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad);
        if (decoder is not (PngBitmapDecoder or JpegBitmapDecoder)) throw new IOException("图片格式无效，请选择 PNG 或 JPEG");
        var bitmap = decoder.Frames[0];
        CheckDimensions(bitmap);
        bitmap.Freeze();
        return bitmap;
    }
    private static void CheckDimensions(BitmapSource bitmap)
    {
        if ((long)bitmap.PixelWidth * bitmap.PixelHeight > 40_000_000) throw new IOException("图片超过 4000 万像素");
    }
    public void Write(BitmapSource? decoded = null)
    {
        if (FileName != null) throw new InvalidOperationException("文件仅支持下载");
        if (Image == null) { System.Windows.Clipboard.SetText(Text ?? ""); return; }
        var data = new System.Windows.DataObject();
        decoded ??= Decode(Image);
        data.SetImage(decoded);
        // Preserve PNG representation alongside the standard bitmap format where possible.
        using var png = new MemoryStream();
        var encoder = new PngBitmapEncoder(); encoder.Frames.Add(BitmapFrame.Create(decoded)); encoder.Save(png);
        png.Position = 0;
        data.SetData("PNG", png);
        System.Windows.Clipboard.SetDataObject(data, true);
    }
}
