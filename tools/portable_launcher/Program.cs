using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Windows.Forms;

[assembly: AssemblyTitle("Luna Player")]
[assembly: AssemblyDescription("Portable launcher for Luna Player")]
[assembly: AssemblyProduct("Luna Player")]
[assembly: AssemblyVersion("1.0.0.0")]
[assembly: AssemblyFileVersion("1.0.0.0")]

internal static class Program
{
    private const string PayloadResource = "LunaPlayer.Payload.zip";
    private const string ApplicationExecutable = "luna_player.exe";

    [STAThread]
    private static int Main(string[] args)
    {
        try
        {
            using (Stream payload = Assembly.GetExecutingAssembly()
                       .GetManifestResourceStream(PayloadResource))
            {
                if (payload == null)
                {
                    throw new InvalidOperationException(
                        "The embedded application payload is missing.");
                }

                payload.Position = 0;
                string fingerprint = GetPayloadFingerprint(payload);
                string runtimeDirectory = GetRuntimeDirectory(
                    Environment.GetFolderPath(
                        Environment.SpecialFolder.LocalApplicationData),
                    fingerprint);
                string executablePath = Path.Combine(
                    runtimeDirectory,
                    ApplicationExecutable);

                if (!File.Exists(executablePath))
                {
                    try
                    {
                        ExtractPayload(payload, runtimeDirectory);
                    }
                    catch (UnauthorizedAccessException)
                    {
                        runtimeDirectory = GetRuntimeDirectory(
                            Path.GetTempPath(),
                            fingerprint);
                        executablePath = Path.Combine(
                            runtimeDirectory,
                            ApplicationExecutable);
                        if (!File.Exists(executablePath))
                        {
                            ExtractPayload(payload, runtimeDirectory);
                        }
                    }
                }

                var startInfo = new ProcessStartInfo
                {
                    FileName = executablePath,
                    Arguments = JoinArguments(args),
                    WorkingDirectory = Environment.CurrentDirectory,
                    UseShellExecute = false
                };
                startInfo.EnvironmentVariables["LUNA_PLAYER_LAUNCHER_PATH"] =
                    Assembly.GetExecutingAssembly().Location;
                Process.Start(startInfo);
                CleanupOldRuntimes(runtimeDirectory);
                return 0;
            }
        }
        catch (Exception exception)
        {
            TryWriteErrorLog(exception);
            MessageBox.Show(
                "Luna Player could not start.\n\n" + exception.Message,
                "Luna Player",
                MessageBoxButtons.OK,
                MessageBoxIcon.Error);
            return 1;
        }
    }

    private static string GetPayloadFingerprint(Stream payload)
    {
        using (SHA256 sha256 = SHA256.Create())
        {
            byte[] hash = sha256.ComputeHash(payload);
            var fingerprint = new StringBuilder(12);
            for (int i = 0; i < 6; i++)
            {
                fingerprint.Append(hash[i].ToString("x2"));
            }

            return fingerprint.ToString();
        }
    }

    private static string GetRuntimeDirectory(string root, string fingerprint)
    {
        return Path.Combine(root, "LunaPlayer", "runtime-" + fingerprint);
    }

    private static void CleanupOldRuntimes(string currentRuntimeDirectory)
    {
        try
        {
            string root = Directory.GetParent(currentRuntimeDirectory).FullName;
            string current = Path.GetFullPath(currentRuntimeDirectory)
                .TrimEnd(Path.DirectorySeparatorChar);
            foreach (string directory in Directory.GetDirectories(root, "runtime-*"))
            {
                if (string.Equals(
                        Path.GetFullPath(directory).TrimEnd(Path.DirectorySeparatorChar),
                        current,
                        StringComparison.OrdinalIgnoreCase))
                {
                    continue;
                }

                try
                {
                    Directory.Delete(directory, true);
                }
                catch
                {
                    // A runtime from another running instance may still be in use.
                }
            }
        }
        catch
        {
            // Cache cleanup must never prevent the player from starting.
        }
    }

    private static void ExtractPayload(Stream payload, string runtimeDirectory)
    {
        string parentDirectory = Path.GetDirectoryName(runtimeDirectory);
        Directory.CreateDirectory(parentDirectory);

        string temporaryDirectory = runtimeDirectory +
            ".tmp-" + Guid.NewGuid().ToString("N");
        try
        {
            payload.Position = 0;
            Directory.CreateDirectory(temporaryDirectory);
            string temporaryRoot = Path.GetFullPath(temporaryDirectory) +
                Path.DirectorySeparatorChar;
            using (var archive = new ZipArchive(
                       payload,
                       ZipArchiveMode.Read,
                       true))
            {
                foreach (ZipArchiveEntry entry in archive.Entries)
                {
                    string entryName = entry.FullName.Replace('\\', '/');
                    if (entryName.Length == 0)
                    {
                        continue;
                    }
                    string destination = Path.GetFullPath(
                        Path.Combine(
                            temporaryDirectory,
                            entryName.Replace(
                                '/',
                                Path.DirectorySeparatorChar)));
                    if (!destination.StartsWith(
                            temporaryRoot,
                            StringComparison.OrdinalIgnoreCase))
                    {
                        throw new InvalidDataException(
                            "The payload contains an invalid file path.");
                    }

                    if (entryName.EndsWith("/"))
                    {
                        Directory.CreateDirectory(destination);
                        continue;
                    }

                    Directory.CreateDirectory(Path.GetDirectoryName(destination));
                    using (Stream input = entry.Open())
                    using (FileStream output = File.Create(destination))
                    {
                        input.CopyTo(output);
                    }
                }
            }

            if (Directory.Exists(runtimeDirectory))
            {
                Directory.Delete(runtimeDirectory, true);
            }
            Directory.Move(temporaryDirectory, runtimeDirectory);
        }
        catch
        {
            if (Directory.Exists(temporaryDirectory))
            {
                Directory.Delete(temporaryDirectory, true);
            }

            if (!File.Exists(Path.Combine(
                    runtimeDirectory,
                    ApplicationExecutable)))
            {
                throw;
            }
        }
    }

    private static string JoinArguments(string[] arguments)
    {
        if (arguments == null || arguments.Length == 0)
        {
            return string.Empty;
        }

        var result = new StringBuilder();
        for (int i = 0; i < arguments.Length; i++)
        {
            if (i > 0)
            {
                result.Append(' ');
            }
            result.Append(QuoteArgument(arguments[i]));
        }
        return result.ToString();
    }

    private static string QuoteArgument(string argument)
    {
        if (argument.Length > 0 &&
            argument.IndexOfAny(new[] { ' ', '\t', '\n', '\v', '"' }) < 0)
        {
            return argument;
        }

        var result = new StringBuilder();
        result.Append('"');
        int backslashCount = 0;
        foreach (char character in argument)
        {
            if (character == '\\')
            {
                backslashCount++;
                continue;
            }

            if (character == '"')
            {
                result.Append('\\', (backslashCount * 2) + 1);
                result.Append('"');
                backslashCount = 0;
                continue;
            }

            result.Append('\\', backslashCount);
            result.Append(character);
            backslashCount = 0;
        }
        result.Append('\\', backslashCount * 2);
        result.Append('"');
        return result.ToString();
    }

    private static void TryWriteErrorLog(Exception exception)
    {
        try
        {
            string logDirectory = Path.Combine(
                Path.GetTempPath(),
                "LunaPlayer");
            Directory.CreateDirectory(logDirectory);
            File.AppendAllText(
                Path.Combine(logDirectory, "launcher.log"),
                DateTime.Now.ToString("O") + " " + exception + Environment.NewLine);
        }
        catch
        {
            // Failure to log must not mask the original startup error.
        }
    }
}
