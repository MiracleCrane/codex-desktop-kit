using System;
using System.Diagnostics;
using System.IO;

internal static class ConsoleFreeWorker
{
    private static int Main(string[] args)
    {
        try
        {
            string root = AppDomain.CurrentDomain.BaseDirectory;
            string input;
            if (args.Length == 2 && args[0] == "--package")
            {
                Convert.FromBase64String(args[1]);
                input = "-EncodedCommand " + args[1];
            }
            else if (args.Length == 2 && args[0] == "--daily")
            {
                root = Path.GetFullPath(args[1]);
                string daily = Path.Combine(root, "Start-Daily.ps1");
                if (!File.Exists(daily)) return 2;
                input = "-ExecutionPolicy Bypass -File \"" + daily + "\"";
            }
            else return 2;

            var start = new ProcessStartInfo {
                FileName = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows),
                    @"System32\WindowsPowerShell\v1.0\powershell.exe"),
                WorkingDirectory = root,
                Arguments = "-NoProfile -NonInteractive -WindowStyle Hidden " + input,
                UseShellExecute = false,
                CreateNoWindow = true
            };
            using (var child = Process.Start(start))
            {
                child.WaitForExit();
                return child.ExitCode;
            }
        }
        catch (Exception) { return 1; }
    }
}
