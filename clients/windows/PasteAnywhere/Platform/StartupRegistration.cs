using System.IO;
using System.Runtime.InteropServices;
using Microsoft.Win32;
using Windows.ApplicationModel;
using Windows.ApplicationModel.Activation;

namespace PasteAnywhere.Platform;

public static class StartupRegistration
{
    public const string TrayArgument = "--tray";
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string ValueName = "PasteAnywhere";
    private const string TaskId = "PasteAnywhereStartup";
    private const int InsufficientBuffer = 122;
    private static readonly bool IsPackaged = HasPackageIdentity();

    public static bool IsStartupActivation() =>
        IsPackaged && AppInstance.GetActivatedEventArgs()?.Kind == ActivationKind.StartupTask;

    public static async Task<bool> IsEnabledAsync()
    {
        if (IsPackaged) return IsTaskEnabled((await StartupTask.GetAsync(TaskId)).State);

        using var key = Registry.CurrentUser.OpenSubKey(RunKey);
        return key?.GetValue(ValueName) is string command && !string.IsNullOrWhiteSpace(command);
    }

    public static async Task SetEnabledAsync(bool enabled)
    {
        if (!IsPackaged)
        {
            SetRunKeyEnabled(enabled);
            return;
        }

        var task = await StartupTask.GetAsync(TaskId);
        if (IsTaskEnabled(task.State) == enabled) return;
        if (enabled)
        {
            if (IsTaskEnabled(await task.RequestEnableAsync())) return;
        }
        else
        {
            task.Disable();
            if (!IsTaskEnabled(task.State)) return;
        }
        throw new InvalidOperationException("请在 Windows 的启动应用设置中更改开机自启状态。");
    }

    private static bool IsTaskEnabled(StartupTaskState state) =>
        state is StartupTaskState.Enabled or StartupTaskState.EnabledByPolicy;

    private static void SetRunKeyEnabled(bool enabled)
    {
        if (!enabled)
        {
            using var key = Registry.CurrentUser.OpenSubKey(RunKey, writable: true);
            key?.DeleteValue(ValueName, throwOnMissingValue: false);
            return;
        }
        var path = Environment.ProcessPath;
        if (string.IsNullOrEmpty(path) || !File.Exists(path) ||
            string.Equals(Path.GetFileNameWithoutExtension(path), "dotnet", StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("请通过 PasteAnywhere.exe 设置开机自启。");
        using var run = Registry.CurrentUser.CreateSubKey(RunKey, writable: true);
        run.SetValue(ValueName, $"\"{path}\" {TrayArgument}", RegistryValueKind.String);
    }

    private static bool HasPackageIdentity()
    {
        uint size = 0;
        return GetCurrentPackageId(ref size, IntPtr.Zero) == InsufficientBuffer;
    }

    [DllImport("kernel32.dll", ExactSpelling = true)]
    private static extern int GetCurrentPackageId(ref uint bufferLength, IntPtr buffer);
}
