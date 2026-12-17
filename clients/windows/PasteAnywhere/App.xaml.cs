using System.Windows;
using System.Windows.Interop;
using PasteAnywhere.Platform;
using PasteAnywhere.Views;

namespace PasteAnywhere;

public partial class App : System.Windows.Application
{
    private EventWaitHandle? activation;
    private RegisteredWaitHandle? activationWait;

    protected override void OnStartup(StartupEventArgs e)
    {
        var startInTray = StartupRegistration.StartInTray(e.Args);
        // The first launch owns the listener. A signal sent before the window is ready stays pending.
        activation = new EventWaitHandle(false, EventResetMode.AutoReset, "Ribo.PasteAnywhere.Activate",
            new NamedWaitHandleOptions { CurrentUserOnly = true, CurrentSessionOnly = true }, out var firstInstance);
        if (!firstInstance)
        {
            if (!startInTray) activation.Set();
            Shutdown();
            return;
        }

        base.OnStartup(e);
        var window = new MainWindow();
        MainWindow = window;
        if (startInTray)
        {
            // Create the HWND and initialize the tray/hotkey/session without
            // ever showing the window (Show followed by Hide would flash).
            new WindowInteropHelper(window).EnsureHandle();
        }
        else window.Show();

        activationWait = ThreadPool.RegisterWaitForSingleObject(activation,
            (_, _) => Dispatcher.InvokeAsync(window.ShowWindow), null, Timeout.Infinite, executeOnlyOnce: false);
    }

    protected override void OnExit(ExitEventArgs e)
    {
        activationWait?.Unregister(null);
        activation?.Dispose();
        base.OnExit(e);
    }
}
