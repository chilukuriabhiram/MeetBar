// Tiny launcher for MeetBar. Starts MeetBar.ps1 (which must sit in the
// same folder as MeetBar.exe) with no console window, then exits.
// Built by build_exe.bat using the C# compiler that ships with Windows.
using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Threading;
using System.Windows.Forms;

static class Program
{
    [STAThread]
    static void Main()
    {
        Mutex existing;
        if (Mutex.TryOpenExisting(@"Local\MeetBar.SingleInstance", out existing))
        {
            existing.Dispose();
            MessageBox.Show("MeetBar is already running. Look for its bar above the taskbar or its icon in the tray.",
                "MeetBar", MessageBoxButtons.OK, MessageBoxIcon.Information);
            return;
        }

        string dir = Path.GetDirectoryName(Assembly.GetExecutingAssembly().Location);
        string script = Path.Combine(dir, "MeetBar.ps1");

        if (!File.Exists(script))
        {
            MessageBox.Show("MeetBar.ps1 was not found next to MeetBar.exe:\n" + script,
                "MeetBar", MessageBoxButtons.OK, MessageBoxIcon.Warning);
            return;
        }

        try
        {
            ProcessStartInfo psi = new ProcessStartInfo();
            psi.FileName = "powershell.exe";
            psi.Arguments = "-NoProfile -STA -File \"" + script + "\"";
            psi.WorkingDirectory = dir;
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            Process.Start(psi);
        }
        catch (Exception ex)
        {
            MessageBox.Show("Could not start MeetBar:\n" + ex.Message,
                "MeetBar", MessageBoxButtons.OK, MessageBoxIcon.Error);
        }
    }
}
