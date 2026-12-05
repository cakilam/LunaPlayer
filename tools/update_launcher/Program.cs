using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Threading;
using System.Windows.Forms;

[assembly: System.Reflection.AssemblyTitle("Luna Player Updater")]
[assembly: System.Reflection.AssemblyDescription("Updater for Luna Player")]
[assembly: System.Reflection.AssemblyProduct("Luna Player")]
[assembly: System.Reflection.AssemblyVersion("1.0.1.0")]

internal static class Program
{
    [STAThread]
    private static int Main(string[] args)
    {
        try
        {
            var options = ParseArguments(args);
            string pidText;
            int processId;
            if (!options.TryGetValue("pid", out pidText) ||
                !int.TryParse(pidText, out processId))
            {
                throw new ArgumentException("Invalid updater arguments.");
            }

            WaitForProcessExit(processId, TimeSpan.FromSeconds(90));
            string directoryToRelease = null;

            if (options.ContainsKey("source-file") ||
                options.ContainsKey("target-file"))
            {
                string sourceFile;
                string targetFile;
                if (!options.TryGetValue("source-file", out sourceFile) ||
                    !options.TryGetValue("target-file", out targetFile))
                {
                    throw new ArgumentException(
                        "Single-file update arguments are incomplete.");
                }

                sourceFile = Path.GetFullPath(sourceFile);
                targetFile = Path.GetFullPath(targetFile);
                if (!File.Exists(sourceFile))
                {
                    throw new FileNotFoundException(
                        "Downloaded executable was not found.",
                        sourceFile);
                }

                ReplaceSingleExecutable(sourceFile, targetFile);
                TryDeleteFile(sourceFile);
                Process.Start(new ProcessStartInfo
                {
                    FileName = targetFile,
                    WorkingDirectory = Path.GetDirectoryName(targetFile),
                    UseShellExecute = true
                });
                return 0;
            }

            string archive;
            string installDirectory;
            string executableName;
            if (!options.TryGetValue("archive", out archive) ||
                !options.TryGetValue("install-dir", out installDirectory) ||
                !options.TryGetValue("executable", out executableName))
            {
                throw new ArgumentException("Invalid updater arguments.");
            }

            installDirectory = Path.GetFullPath(installDirectory);
            directoryToRelease = installDirectory;
            StopProcessesInDirectory(
                directoryToRelease,
                TimeSpan.FromSeconds(8));
            archive = Path.GetFullPath(archive);
            if (!File.Exists(archive))
            {
                throw new FileNotFoundException("Update archive was not found.", archive);
            }

            string parent = Directory.GetParent(installDirectory).FullName;
            string updateRoot = Path.Combine(
                parent,
                ".luna-update-" + Guid.NewGuid().ToString("N"));
            string extractDirectory = Path.Combine(updateRoot, "extract");
            string archiveCopy = Path.Combine(updateRoot, "update.zip");
            string backupDirectory = installDirectory + ".backup-" +
                DateTime.Now.ToString("yyyyMMddHHmmss");
            bool movedExisting = false;
            try
            {
                Directory.CreateDirectory(extractDirectory);
                File.Copy(archive, archiveCopy, true);
                ZipFile.ExtractToDirectory(archiveCopy, extractDirectory);
                string sourceDirectory = ResolveSourceDirectory(extractDirectory);

                if (Directory.Exists(installDirectory))
                {
                    MoveDirectoryWithRetry(installDirectory, backupDirectory);
                    movedExisting = true;
                }
                CopyDirectory(sourceDirectory, installDirectory);
                PreserveInstallerFiles(backupDirectory, installDirectory);

                string executablePath = Path.Combine(
                    installDirectory,
                    executableName);
                if (!File.Exists(executablePath))
                {
                    throw new FileNotFoundException(
                        "Updated executable was not found.",
                        executablePath);
                }

                Process.Start(new ProcessStartInfo
                {
                    FileName = executablePath,
                    WorkingDirectory = installDirectory,
                    UseShellExecute = true
                });

                TryDeleteDirectory(backupDirectory);
                TryDeleteDirectory(updateRoot);
                TryDeleteFile(archive);
                return 0;
            }
            catch
            {
                if (movedExisting)
                {
                    TryDeleteDirectory(installDirectory);
                    if (Directory.Exists(backupDirectory))
                    {
                        MoveDirectoryWithRetry(
                            backupDirectory,
                            installDirectory);
                    }
                }
                TryDeleteDirectory(updateRoot);
                throw;
            }
        }
        catch (Exception exception)
        {
            TryWriteLog(exception);
            MessageBox.Show(
                "Luna Player update failed.\n\n" + exception.Message,
                "Luna Player Updater",
                MessageBoxButtons.OK,
                MessageBoxIcon.Error);
            return 1;
        }
    }

    private static void TryWriteLog(Exception exception)
    {
        try
        {
            string logPath = Path.Combine(
                Path.GetTempPath(),
                "LunaPlayer-updater.log");
            File.AppendAllText(
                logPath,
                DateTime.Now.ToString("O") + " " + exception +
                Environment.NewLine);
        }
        catch
        {
            // Failure to log must not mask the update error.
        }
    }

    private static string ResolveSourceDirectory(string extractDirectory)
    {
        string nested = Path.Combine(extractDirectory, "LunaPlayer");
        if (Directory.Exists(nested) &&
            File.Exists(Path.Combine(nested, "luna_player.exe")))
        {
            return nested;
        }
        if (File.Exists(Path.Combine(extractDirectory, "luna_player.exe")))
        {
            return extractDirectory;
        }
        throw new InvalidDataException(
            "Update archive does not contain Luna Player.");
    }

    private static void WaitForProcessExit(int processId, TimeSpan timeout)
    {
        try
        {
            using (Process process = Process.GetProcessById(processId))
            {
                if (!process.WaitForExit((int)timeout.TotalMilliseconds))
                {
                    throw new TimeoutException(
                        "Luna Player did not exit before the update timeout.");
                }
            }
        }
        catch (ArgumentException)
        {
            // The process has already exited.
        }
    }

    private static void StopProcessesInDirectory(
        string directory,
        TimeSpan gracefulTimeout)
    {
        string normalizedDirectory = Path.GetFullPath(directory)
            .TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
        int currentProcessId = Process.GetCurrentProcess().Id;
        DateTime deadline = DateTime.UtcNow + gracefulTimeout;

        while (true)
        {
            var matches = new System.Collections.Generic.List<Process>();
            foreach (Process process in Process.GetProcesses())
            {
                if (process.Id == currentProcessId)
                {
                    process.Dispose();
                    continue;
                }

                try
                {
                    string executablePath = Path.GetFullPath(
                        process.MainModule.FileName);
                    if (executablePath.StartsWith(
                            normalizedDirectory,
                            StringComparison.OrdinalIgnoreCase))
                    {
                        matches.Add(process);
                        continue;
                    }
                }
                catch
                {
                    // Access can be denied for processes owned by another user.
                }

                process.Dispose();
            }

            if (matches.Count == 0)
            {
                return;
            }

            if (DateTime.UtcNow < deadline)
            {
                foreach (Process process in matches)
                {
                    process.Dispose();
                }
                Thread.Sleep(250);
                continue;
            }

            foreach (Process process in matches)
            {
                try
                {
                    process.Kill();
                    process.WaitForExit(5000);
                }
                catch
                {
                    // The directory retry loop will report any remaining lock.
                }
                finally
                {
                    process.Dispose();
                }
            }

            Thread.Sleep(1000);
            return;
        }
    }

    private static void CopyDirectory(string source, string destination)
    {
        Directory.CreateDirectory(destination);
        foreach (string directory in Directory.GetDirectories(
                     source,
                     "*",
                     SearchOption.AllDirectories))
        {
            Directory.CreateDirectory(
                Path.Combine(
                    destination,
                    directory.Substring(source.Length)
                        .TrimStart(Path.DirectorySeparatorChar)));
        }
        foreach (string file in Directory.GetFiles(
                     source,
                     "*",
                     SearchOption.AllDirectories))
        {
            string relative = file.Substring(source.Length)
                .TrimStart(Path.DirectorySeparatorChar);
            string target = Path.Combine(destination, relative);
            Directory.CreateDirectory(Path.GetDirectoryName(target));
            CopyFileWithRetry(file, target);
        }
    }

    private static void CopyFileWithRetry(string source, string target)
    {
        Exception lastError = null;
        for (int attempt = 0; attempt < 120; attempt++)
        {
            try
            {
                File.Copy(source, target, true);
                return;
            }
            catch (Exception exception)
            {
                lastError = exception;
                Thread.Sleep(250);
            }
        }
        throw new IOException(
            "A file remained in use while applying the update.",
            lastError);
    }

    private static void MoveDirectoryWithRetry(
        string source,
        string destination)
    {
        Exception lastError = null;
        for (int attempt = 0; attempt < 240; attempt++)
        {
            try
            {
                Directory.Move(source, destination);
                return;
            }
            catch (Exception exception)
            {
                lastError = exception;
                Thread.Sleep(250);
            }
        }
        throw new IOException(
            "The application directory remained in use while applying the update.",
            lastError);
    }

    private static void PreserveInstallerFiles(
        string backupDirectory,
        string destinationDirectory)
    {
        if (!Directory.Exists(backupDirectory))
        {
            return;
        }

        foreach (string file in Directory.GetFiles(
                     backupDirectory,
                     "unins*.*",
                     SearchOption.TopDirectoryOnly))
        {
            File.Copy(
                file,
                Path.Combine(destinationDirectory, Path.GetFileName(file)),
                true);
        }
    }

    private static void ReplaceSingleExecutable(string sourceFile, string targetFile)
    {
        string targetDirectory = Path.GetDirectoryName(targetFile);
        Directory.CreateDirectory(targetDirectory);
        string backupFile = targetFile + ".update-backup";
        Exception lastError = null;
        for (int attempt = 0; attempt < 40; attempt++)
        {
            try
            {
                if (!File.Exists(targetFile) && File.Exists(backupFile))
                {
                    File.Move(backupFile, targetFile);
                }
                if (File.Exists(targetFile) && File.Exists(backupFile))
                {
                    TryDeleteFile(backupFile);
                }
                if (File.Exists(targetFile))
                {
                    File.Move(targetFile, backupFile);
                }
                File.Copy(sourceFile, targetFile, false);
                TryDeleteFile(backupFile);
                return;
            }
            catch (Exception exception)
            {
                lastError = exception;
                TryDeleteFile(targetFile);
                if (File.Exists(backupFile))
                {
                    try
                    {
                        File.Move(backupFile, targetFile);
                    }
                    catch
                    {
                        // Keep the backup for manual recovery if restore is blocked.
                    }
                }
                Thread.Sleep(250);
            }
        }

        throw new IOException(
            "The single-file executable could not be replaced.",
            lastError);
    }

    private static System.Collections.Generic.Dictionary<string, string>
        ParseArguments(string[] args)
    {
        var result =
            new System.Collections.Generic.Dictionary<string, string>(
                StringComparer.OrdinalIgnoreCase);
        for (int index = 0; index + 1 < args.Length; index += 2)
        {
            string key = args[index];
            if (!key.StartsWith("--", StringComparison.Ordinal))
            {
                throw new ArgumentException("Invalid updater argument: " + key);
            }
            result[key.Substring(2)] = args[index + 1];
        }
        return result;
    }

    private static void TryDeleteDirectory(string path)
    {
        try
        {
            if (Directory.Exists(path))
            {
                Directory.Delete(path, true);
            }
        }
        catch
        {
            // A leftover backup can be removed on the next run.
        }
    }

    private static void TryDeleteFile(string path)
    {
        try
        {
            if (File.Exists(path))
            {
                File.Delete(path);
            }
        }
        catch
        {
            // The temporary archive is harmless if cleanup fails.
        }
    }
}
