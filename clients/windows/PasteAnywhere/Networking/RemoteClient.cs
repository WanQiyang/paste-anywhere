using System.IO;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Net.WebSockets;
using System.Text.Json;
using PasteAnywhere.Platform;

namespace PasteAnywhere.Networking;

public record RemoteUser(string Id, string Name, int? OnlineDevices = null);
public record RemoteDevice(string Id, string UserId, string Name);
public record Connection(RemoteDevice Device, RemoteUser User, string Token);
public record Attachment(string Id, string Name, string Mime, long Size, int Width, int Height);
public record Entry(string Id, string UserId, string SenderId, string SourceDeviceId, string Kind, string Text, long CreatedAt, Attachment? Attachment = null, long? Size = null);
public record RemoteEvent(string Type, string? ItemId, string? SourceDeviceId);
public record Settings(string Server, Connection Connection, string Shortcut);

public sealed class RemoteClient : IDisposable
{
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);
    private readonly HttpClient http;
    private readonly Uri address;
    private readonly string token;
    private readonly ImageDownloadCache images = new();

    public static Uri ValidateAddress(string server)
    {
        var uri = new Uri(server.TrimEnd('/') + "/", UriKind.Absolute);
        if (uri.Scheme != "https" && uri.Scheme != "http") throw new ArgumentException("服务器地址需要 http:// 或 https://");
        if (!string.IsNullOrEmpty(uri.UserInfo) || !string.IsNullOrEmpty(uri.Query) || !string.IsNullOrEmpty(uri.Fragment))
            throw new ArgumentException("服务器地址不能包含账号、查询参数或片段");
        return uri;
    }
    public RemoteClient(string server, string token)
    {
        address = ValidateAddress(server);
        this.token = token;
        http = new HttpClient { BaseAddress = address, Timeout = TimeSpan.FromSeconds(60) };
        http.DefaultRequestHeaders.Add("X-Paste-Platform", "Windows");
        http.DefaultRequestHeaders.Add("X-Paste-Version", AppVersion.Number);
        if (token.Length > 0) http.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", token);
    }
    private static async Task<T> Response<T>(HttpResponseMessage response, CancellationToken ct)
    {
        using (response)
        {
            if (!response.IsSuccessStatusCode)
                throw new HttpRequestException($"服务端返回 {(int)response.StatusCode}：{await response.Content.ReadAsStringAsync(ct)}", null, response.StatusCode);
            return await response.Content.ReadFromJsonAsync<T>(Json, ct) ?? throw new JsonException("Empty response");
        }
    }
    public async Task<Connection> Connect(string invite, string name, CancellationToken ct = default)
    {
        var connection = await Post<Connection>("v1/devices", new { invite, deviceName = name }, ct);
        if (connection.Device == null || connection.User == null ||
            string.IsNullOrWhiteSpace(connection.Device.Id) || string.IsNullOrWhiteSpace(connection.User.Id) ||
            string.IsNullOrWhiteSpace(connection.User.Name) || connection.Device.Name != name ||
            connection.Device.UserId != connection.User.Id || connection.Token?.Length != 64 ||
            !connection.Token.All(char.IsAsciiHexDigit))
            throw new JsonException("Invalid pairing response");
        return connection;
    }
    public Task<Entry> Upload(string text, CancellationToken ct = default) => Post<Entry>("v1/entries", new { text }, ct);
    public async Task<Entry> UploadFile(string name, byte[] bytes, CancellationToken ct)
    {
        if (bytes.Length > 16 * 1024 * 1024) throw new IOException("文件超过 16 MiB");
        using var body = new ByteArrayContent(bytes);
        body.Headers.ContentType = new MediaTypeHeaderValue("application/octet-stream");
        body.Headers.Add("X-Paste-Filename", Uri.EscapeDataString(name));
        return await Response<Entry>(await http.PostAsync("v1/entries", body, ct), ct);
    }
    public async Task<Entry> UploadImage(byte[] image, CancellationToken ct = default)
    {
        if (image.Length > 16 * 1024 * 1024) throw new IOException("图片超过客户端 16 MiB 上限");
        using var body = new ByteArrayContent(image);
        body.Headers.ContentType = new MediaTypeHeaderValue(image.Length >= 2 && image[0] == 0xFF && image[1] == 0xD8 ? "image/jpeg" : "image/png");
        return await Response<Entry>(await http.PostAsync("v1/entries", body, ct), ct);
    }
    public async Task<byte[]> DownloadImage(Entry entry, CancellationToken ct,
        IProgress<(long Received, long Total)>? progress = null, bool reload = false)
    {
        ct.ThrowIfCancellationRequested();
        if (entry.Attachment == null || entry.Attachment.Size <= 0 || entry.Attachment.Size > 16 * 1024 * 1024)
            throw new IOException("图片元数据无效或超过 16 MiB");
        var key = $"{entry.Id}:{entry.Attachment.Id}";
        if (reload) images.Forget(key);
        else if (images.Get(key, entry.Attachment.Size) is { } cached)
        {
            progress?.Report((cached.LongLength, entry.Attachment.Size));
            return cached;
        }
        using var output = new MemoryStream();
        await DownloadAttachment(entry, output, ct, progress);
        var bytes = output.ToArray();
        images.Put(key, bytes);
        return bytes;
    }
    public async Task DownloadAttachment(Entry entry, Stream output, CancellationToken ct,
        IProgress<(long Received, long Total)>? progress)
    {
        if (entry.Attachment == null || entry.Attachment.Size is < 0 or > 16777216) throw new IOException("附件大小无效");
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct);
        deadline.CancelAfter(TimeSpan.FromSeconds(75));
        var transfer = deadline.Token;
        try
        {
            progress?.Report((0, entry.Attachment.Size));
            using var response = await http.GetAsync($"v1/entries/{entry.Id}/content", HttpCompletionOption.ResponseHeadersRead, transfer);
            response.EnsureSuccessStatusCode();
            using var source = await response.Content.ReadAsStreamAsync(transfer);
            long received = 0;
            var buffer = new byte[81920];
            int count;
            while ((count = await source.ReadAsync(buffer, transfer)) > 0)
            {
                received += count;
                if (received > entry.Attachment.Size) throw new IOException("附件下载大小不符");
                await output.WriteAsync(buffer.AsMemory(0, count), transfer);
                progress?.Report((received, entry.Attachment.Size));
            }
            if (received != entry.Attachment.Size) throw new IOException("附件下载不完整");
            transfer.ThrowIfCancellationRequested();
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        {
            throw new IOException("附件下载超时，请重试");
        }
    }
    public Task<Entry> Send(string id, string userId, CancellationToken ct = default) => Post<Entry>("v1/transfers", new { entryId = id, userId }, ct);
    private async Task<T> Post<T>(string path, object body, CancellationToken ct) => await Response<T>(await http.PostAsJsonAsync(path, body, ct), ct);
    public async Task<Entry> Get(string id, CancellationToken ct) => await Response<Entry>(await http.GetAsync($"v1/entries/{id}", ct), ct);
    public async Task<List<RemoteUser>> Users(CancellationToken ct = default) => await Response<List<RemoteUser>>(await http.GetAsync("v1/users", ct), ct);
    public async Task<List<Entry>> History(CancellationToken ct = default) => await Response<List<Entry>>(await http.GetAsync("v1/entries?limit=5", ct), ct);
    public async Task<RemoteEvent> ClearClipboard(CancellationToken ct = default) => await Response<RemoteEvent>(await http.DeleteAsync("v1/entries", ct), ct);
    public async Task Logout(string deviceName, CancellationToken ct = default)
    {
        using var response = await http.DeleteAsync("v1/devices/" + Uri.EscapeDataString(deviceName), ct);
        if (response.StatusCode != System.Net.HttpStatusCode.Unauthorized) response.EnsureSuccessStatusCode();
    }

    public async Task Listen(Action<RemoteEvent> receive, Action<bool> connectionChanged, Action<string> status, CancellationToken ct)
    {
        while (!ct.IsCancellationRequested)
        {
            try
            {
                using var ws = new ClientWebSocket();
                ws.Options.KeepAliveInterval = TimeSpan.FromSeconds(15);
                ws.Options.KeepAliveTimeout = TimeSpan.FromSeconds(5);
                ws.Options.SetRequestHeader("Authorization", "Bearer " + token);
                ws.Options.SetRequestHeader("X-Paste-Platform", "Windows");
                ws.Options.SetRequestHeader("X-Paste-Version", AppVersion.Number);
                var uri = new UriBuilder(new Uri(address, "v1/events")) { Scheme = address.Scheme == "https" ? "wss" : "ws" };
                await ws.ConnectAsync(uri.Uri, ct);
                var buffer = new byte[4096];
                while (ws.State == WebSocketState.Open)
                {
                    using var message = new MemoryStream();
                    WebSocketReceiveResult part;
                    do
                    {
                        part = await ws.ReceiveAsync(buffer, ct);
                        if (part.MessageType == WebSocketMessageType.Close) throw new IOException("连接关闭");
                        message.Write(buffer, 0, part.Count);
                        if (message.Length > 65536) throw new IOException("通知过大");
                    } while (!part.EndOfMessage);
                    var item = JsonSerializer.Deserialize<RemoteEvent>(message.ToArray(), Json);
                    if (item?.Type == "ready") connectionChanged(true);
                    else if (item != null) receive(item);
                }
            }
            catch (OperationCanceledException) when (ct.IsCancellationRequested) { break; }
            catch (Exception) { connectionChanged(false); status("连接已断开，正在重连…"); }
            try { await Task.Delay(3000, ct); } catch (OperationCanceledException) { break; }
        }
        connectionChanged(false);
    }
    public void Dispose() { http.Dispose(); images.Clear(); }
}
