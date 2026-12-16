#if STORE_BUILD
using Windows.ApplicationModel;
using Windows.ApplicationModel.Activation;
#else
using System.IO;
using Microsoft.Win32;
#endif

namespace PasteAnywhere.Platform;

public static class StartupRegistration
{
    private const string TrayArgument = "--tray";

    public static bool StartInTray(string[] args)
    {
#if STORE_BUILD
        if (AppInstance.GetActivatedEventArgs()?.Kind == ActivationKind.StartupTask) return true;
#endif
        return args.Contains(TrayArgument, StringComparer.OrdinalIgnoreCase);
    }

#if STORE_BUILD
    private const string TaskId = "PasteAnywhereStartup";

    public static async Task<bool> IsEnabledAsync() => IsTaskEnabled((await StartupTask.GetAsync(TaskId)).State);

    public static async Task SetEnabledAsync(bool enabled)
    {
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

#else
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string ValueName = "PasteAnywhere";

    public static Task<bool> IsEnabledAsync()
    {
        using var key = Registry.CurrentUser.OpenSubKey(RunKey);
        return Task.FromResult(key?.GetValue(ValueName) is string command && !string.IsNullOrWhiteSpace(command));
    }

    public static Task SetEnabledAsync(bool enabled)
    {
        if (!enabled)
        {
            using var key = Registry.CurrentUser.OpenSubKey(RunKey, writable: true);
            key?.DeleteValue(ValueName, throwOnMissingValue: false);
            return Task.CompletedTask;
        }
        var path = Environment.ProcessPath;
        if (string.IsNullOrEmpty(path) || !File.Exists(path) ||
            string.Equals(Path.GetFileNameWithoutExtension(path), "dotnet", StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("请通过 PasteAnywhere.exe 设置开机自启。");
        using var run = Registry.CurrentUser.CreateSubKey(RunKey, writable: true);
        run.SetValue(ValueName, $"\"{path}\" {TrayArgument}", RegistryValueKind.String);
        return Task.CompletedTask;
    }
#endif
}
