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
[assembly: System.Reflection.AssemblyVersion("1.0.2.0")]

internal static class Program
{
    [STAThread]
    private static int Main(string[] args)
    {
        try
        {
            // The updater is often launched from the install directory. Keeping
            // that as the current directory prevents any directory-level move.
            Directory.SetCurrentDirectory(Path.GetTempPath());
            var options = ParseArguments(args);
            string pidText;
            int processId;
            if (!options.TryGetValue("pid", out pidText) ||
                !int.TryParse(pidText, out processId))
            {
                throw new ArgumentException("Invalid updater arguments.");
            }

            WaitForProcessExit(processId, TimeSpan.FromSeconds(90));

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
            StopProcessesInDirectory(
                installDirectory,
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
            string backupDirectory = Path.Combine(updateRoot, "backup");
            var appliedFiles = new System.Collections.Generic.List<AppliedFile>();
            try
            {
                Directory.CreateDirectory(extractDirectory);
                File.Copy(archive, archiveCopy, true);
                ZipFile.ExtractToDirectory(archiveCopy, extractDirectory);
                string sourceDirectory = ResolveSourceDirectory(extractDirectory);

                ApplyUpdateInPlace(
                    sourceDirectory,
                    installDirectory,
                    backupDirectory,
                    appliedFiles);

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

                TryDeleteDirectory(updateRoot);
                TryDeleteFile(archive);
                return 0;
            }
            catch
            {
                RollbackAppliedFiles(appliedFiles);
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

    private sealed class AppliedFile
    {
        public string TargetPath;
        public string BackupPath;
        public bool Existed;
    }

    private static void ApplyUpdateInPlace(
        string sourceDirectory,
        string installDirectory,
        string backupDirectory,
        System.Collections.Generic.List<AppliedFile> appliedFiles)
    {
        string installRoot = Path.GetFullPath(installDirectory)
            .TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
        Directory.CreateDirectory(installDirectory);

        foreach (string directory in Directory.GetDirectories(
                     sourceDirectory,
                     "*",
                     SearchOption.AllDirectories))
        {
            string relative = directory.Substring(sourceDirectory.Length)
                .TrimStart(Path.DirectorySeparatorChar);
            string target = ResolveTargetPath(installRoot, relative);
            Directory.CreateDirectory(target);
        }

        foreach (string sourceFile in Directory.GetFiles(
                     sourceDirectory,
                     "*",
                     SearchOption.AllDirectories))
        {
            string relative = sourceFile.Substring(sourceDirectory.Length)
                .TrimStart(Path.DirectorySeparatorChar);
            string target = ResolveTargetPath(installRoot, relative);
            Directory.CreateDirectory(Path.GetDirectoryName(target));

            if (File.Exists(target))
            {
                string backup = Path.Combine(backupDirectory, relative);
                Directory.CreateDirectory(Path.GetDirectoryName(backup));
                ReplaceFileWithRetry(sourceFile, target, backup);
                appliedFiles.Add(new AppliedFile
                {
                    TargetPath = target,
                    BackupPath = backup,
                    Existed = true
                });
            }
            else
            {
                MoveFileWithRetry(sourceFile, target);
                appliedFiles.Add(new AppliedFile
                {
                    TargetPath = target,
                    BackupPath = null,
                    Existed = false
                });
            }
        }
    }

    private static string ResolveTargetPath(
        string installRoot,
        string relativePath)
    {
        string target = Path.GetFullPath(
            Path.Combine(installRoot, relativePath));
        if (!target.StartsWith(
                installRoot,
                StringComparison.OrdinalIgnoreCase))
        {
            throw new InvalidDataException(
                "The update contains an invalid file path.");
        }
        return target;
    }

    private static void ReplaceFileWithRetry(
        string source,
        string target,
        string backup)
    {
        Exception lastError = null;
        for (int attempt = 0; attempt < 120; attempt++)
        {
            try
            {
                TryDeleteFile(backup);
                ClearReadOnlyAttribute(target);
                File.Replace(source, target, backup, true);
                return;
            }
            catch (Exception exception)
            {
                lastError = exception;
                Thread.Sleep(250);
            }
        }
        throw new IOException(
            "A file remained in use while applying the update: " + target,
            lastError);
    }

    private static void MoveFileWithRetry(string source, string target)
    {
        Exception lastError = null;
        for (int attempt = 0; attempt < 120; attempt++)
        {
            try
            {
                File.Move(source, target);
                return;
            }
            catch (Exception exception)
            {
                lastError = exception;
                Thread.Sleep(250);
            }
        }
        throw new IOException(
            "A new file could not be installed: " + target,
            lastError);
    }

    private static void RollbackAppliedFiles(
        System.Collections.Generic.List<AppliedFile> appliedFiles)
    {
        for (int index = appliedFiles.Count - 1; index >= 0; index--)
        {
            AppliedFile applied = appliedFiles[index];
            try
            {
                if (!applied.Existed)
                {
                    TryDeleteFile(applied.TargetPath);
                    continue;
                }
                if (applied.BackupPath == null ||
                    !File.Exists(applied.BackupPath))
                {
                    continue;
                }

                if (File.Exists(applied.TargetPath))
                {
                    string rollbackBackup = applied.TargetPath +
                        ".rollback-" + Guid.NewGuid().ToString("N");
                    ReplaceFileWithRetry(
                        applied.BackupPath,
                        applied.TargetPath,
                        rollbackBackup);
                    TryDeleteFile(rollbackBackup);
                }
                else
                {
                    MoveFileWithRetry(
                        applied.BackupPath,
                        applied.TargetPath);
                }
            }
            catch
            {
                // Keep remaining rollback entries moving if one file is locked.
            }
        }
    }

    private static void ClearReadOnlyAttribute(string path)
    {
        try
        {
            FileAttributes attributes = File.GetAttributes(path);
            if ((attributes & FileAttributes.ReadOnly) != 0)
            {
                File.SetAttributes(
                    path,
                    attributes & ~FileAttributes.ReadOnly);
            }
        }
        catch
        {
            // File.Replace will report the authoritative access error.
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
