using System.Runtime.InteropServices;
using System.Text;

namespace RemoteDevTerminal;

public partial class App : System.Windows.Application
{
    protected override void OnStartup(System.Windows.StartupEventArgs e)
    {
        var askpassPassword = Environment.GetEnvironmentVariable("RDT_ASKPASS_PASSWORD");
        var allowHostKeyConfirmation = Environment.GetEnvironmentVariable("RDT_ASKPASS_ALLOW_CONFIRM") == "1";
        if (e.Args.Any(arg => string.Equals(arg, "--ssh-askpass", StringComparison.OrdinalIgnoreCase)) ||
            askpassPassword is not null || allowHostKeyConfirmation)
        {
            var prompt = string.Join(" ", e.Args.Where(arg => !string.Equals(arg, "--ssh-askpass", StringComparison.OrdinalIgnoreCase)));
            var confirm = Environment.GetEnvironmentVariable("SSH_ASKPASS_PROMPT") == "confirm" || IsHostKeyPrompt(prompt);
            if (confirm)
            {
                if (!allowHostKeyConfirmation ||
                    System.Windows.MessageBox.Show("请核对远端主机指纹，确认一致后选择“是”。\n\n" + prompt, "SSH 主机指纹",
                        System.Windows.MessageBoxButton.YesNo, System.Windows.MessageBoxImage.Question,
                        System.Windows.MessageBoxResult.No) != System.Windows.MessageBoxResult.Yes)
                {
                    Shutdown(1);
                    return;
                }
                Shutdown(WriteAskPassAnswer("yes") ? 0 : 1);
                return;
            }
            if (askpassPassword is not { Length: > 0 } || prompt.IndexOf("passphrase", StringComparison.OrdinalIgnoreCase) >= 0)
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

    private static bool IsHostKeyPrompt(string prompt)
    {
        // Win32 OpenSSH can omit SSH_ASKPASS_PROMPT when asking to trust a new host key.
        return prompt.StartsWith("The authenticity of host ", StringComparison.Ordinal)
            && prompt.Contains(" key fingerprint is ")
            && prompt.TrimEnd().EndsWith("Are you sure you want to continue connecting (yes/no/[fingerprint])?", StringComparison.Ordinal);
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
