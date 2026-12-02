using System.Runtime.InteropServices;
using System.Text;
using System.Windows;
using System.Windows.Controls;

namespace RemoteDevTerminal;

public partial class App : System.Windows.Application
{
    protected override void OnStartup(System.Windows.StartupEventArgs e)
    {
        var askpassPassword = Environment.GetEnvironmentVariable("RDT_ASKPASS_PASSWORD");
        if (e.Args.Any(arg => string.Equals(arg, "--ssh-askpass", StringComparison.OrdinalIgnoreCase)) ||
            askpassPassword is not null)
        {
            var prompt = e.Args.FirstOrDefault(arg => !string.Equals(arg, "--ssh-askpass", StringComparison.OrdinalIgnoreCase)) ?? "";
            var confirm = Environment.GetEnvironmentVariable("SSH_ASKPASS_PROMPT") == "confirm";
            if (confirm)
            {
                if (Environment.GetEnvironmentVariable("RDT_ASKPASS_ALLOW_CONFIRM") != "1" ||
                    !ConfirmSshHostKey(prompt))
                {
                    Shutdown(1);
                    return;
                }
                Shutdown(WriteAskPassAnswer("yes") ? 0 : 1);
                return;
            }
            if (string.IsNullOrEmpty(askpassPassword) || prompt.IndexOf("passphrase", StringComparison.OrdinalIgnoreCase) >= 0)
            {
                Shutdown(1);
                return;
            }
            Shutdown(WriteAskPassAnswer(askpassPassword) ? 0 : 1);
            return;
        }
        if (e.Args.Any(arg => string.Equals(arg, "--mcp-stdio", StringComparison.OrdinalIgnoreCase)))
        {
            Environment.ExitCode = McpStdioBridge.Run();
            Shutdown();
            return;
        }
        base.OnStartup(e);
        new MainWindow().Show();
    }

    private static bool ConfirmSshHostKey(string prompt)
    {
        var dialog = new Window
        {
            Title = "SSH 主机指纹确认",
            Width = 620,
            Height = 340,
            ResizeMode = ResizeMode.NoResize,
            WindowStartupLocation = WindowStartupLocation.CenterScreen,
            WindowStyle = WindowStyle.ToolWindow,
            ShowInTaskbar = true,
            ShowActivated = true,
            Topmost = true
        };
        var content = new StackPanel { Margin = new Thickness(18) };
        content.Children.Add(new TextBlock
        {
            Text = "这是首次连接或服务器密钥发生变化。请先核对下面的主机指纹与服务器控制台显示一致，再选择是否继续。",
            TextWrapping = TextWrapping.Wrap,
            Margin = new Thickness(0, 0, 0, 12)
        });
        content.Children.Add(new TextBox
        {
            Text = prompt,
            IsReadOnly = true,
            AcceptsReturn = true,
            TextWrapping = TextWrapping.Wrap,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            Height = 175,
            Margin = new Thickness(0, 0, 0, 16)
        });
        var buttons = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            HorizontalAlignment = HorizontalAlignment.Right
        };
        var reject = new Button { Content = "拒绝", Width = 92, IsCancel = true, Margin = new Thickness(0, 0, 8, 0) };
        var trust = new Button { Content = "信任并继续", Width = 108 };
        reject.Click += (_, _) => dialog.DialogResult = false;
        trust.Click += (_, _) => dialog.DialogResult = true;
        buttons.Children.Add(reject);
        buttons.Children.Add(trust);
        content.Children.Add(buttons);
        dialog.Content = content;
        dialog.Loaded += (_, _) =>
        {
            dialog.Activate();
            reject.Focus();
        };
        return dialog.ShowDialog() == true;
    }

    private static bool WriteAskPassAnswer(string answer)
    {
        var bytes = Encoding.UTF8.GetBytes(answer + "\n");
        try
        {
            var handle = GetStdHandle(-11);
            return handle != IntPtr.Zero && handle != new IntPtr(-1)
                && WriteFile(handle, bytes, (uint)bytes.Length, out var written, IntPtr.Zero) && written == bytes.Length;
        }
        finally { Array.Clear(bytes, 0, bytes.Length); }
    }

    [DllImport("kernel32.dll", SetLastError = true)] private static extern IntPtr GetStdHandle(int handle);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern bool WriteFile(IntPtr handle, byte[] bytes, uint count, out uint written, IntPtr overlapped);
}
