using PasteAnywhere.Networking;

namespace PasteAnywhere.Views;

public record UserCard(RemoteUser User, bool IsSelf)
{
    public string Name => User.Name;
    public string Initial => Name.Length == 0 ? "?" : Name[..1].ToUpperInvariant();
}

public record ClipboardCard(Entry? Entry, int Position)
{
    public bool HasContent => Entry != null;
    public string Number => Position.ToString("00");
    public string Extension => Entry?.Kind == "file" ? System.IO.Path.GetExtension(Entry.Attachment?.Name) ?? "" : "";
    public string Preview => Entry?.Kind switch
    {
        null => "暂无内容",
        "image" => "<图片>",
        "file" => "<文件> " + System.IO.Path.GetFileNameWithoutExtension(Entry.Attachment?.Name),
        "text" => Entry.Text[..Math.Min(Entry.Text.Length, 240)].Replace('\r', ' ').Replace('\n', ' ').Replace('\t', ' '),
        _ => "<暂不支持的内容>"
    };
    public string Size => Entry == null ? "" : FormatSize(Entry.Size ?? Entry.Attachment?.Size ?? System.Text.Encoding.UTF8.GetByteCount(Entry.Text));
    public static string FormatSize(long size) => size < 1024 ? $"{size} B" : size < 1048576 ?
        FormattableString.Invariant($"{size / 1024m:0.##} KiB") : FormattableString.Invariant($"{size / 1048576m:0.##} MiB");
    public string Time => Entry == null ? "" : DateTimeOffset.FromUnixTimeMilliseconds(Entry.CreatedAt).ToLocalTime().ToString("MM/dd HH:mm");
}
