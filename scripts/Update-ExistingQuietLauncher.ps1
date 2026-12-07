[CmdletBinding(SupportsShouldProcess)]
param([Parameter(Mandatory)][string]$LauncherDirectory)
$ErrorActionPreference = 'Stop'
$directory = (Resolve-Path -LiteralPath $LauncherDirectory).ProviderPath
$daily = 'Start-Daily.ps1'
$compat = 'Launch-Compatibility.ps1'
$vbs = 'Start.vbs'
$helper = 'ConsoleFreeWorker.exe'
$names = @($daily,$compat,$vbs)
$data = @{}
foreach ($name in $names) {
    $path = Join-Path $directory $name
    if (!(Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing existing launcher file: $name" }
    $data[$name] = [IO.File]::ReadAllText($path)
}
function Replace-Unique([string]$Text,[string]$From,[string]$To) {
    $pos = $Text.IndexOf($From,[StringComparison]::Ordinal)
    if ($pos -lt 0 -or $Text.IndexOf($From,$pos+$From.Length,[StringComparison]::Ordinal) -ge 0) {
        throw 'Unsupported launcher layout; no files changed.'
    }
    return $Text.Replace($From,$To)
}
$want = 'code = shell.Run(Chr(34) & startupDir & "\ConsoleFreeWorker.exe" & Chr(34) & " --daily " & Chr(34) & startupDir & Chr(34), 0, True)'
if (!$data[$vbs].Contains($want)) {
    $line = @($data[$vbs] -split '\r?\n' | Where-Object { $_ -match '^code = shell\.Run\(' -and $_ -match '(Start-Daily\.ps1|ConsoleFreeWorker\.exe)' })
    if ($line.Count -ne 1) { throw 'Unsupported VBS entrypoint; no files changed.' }
    $nl = if ($data[$vbs].Contains([string][char]13+[char]10)) { [string][char]13+[char]10 } else { [string][char]10 }
    $decl = 'startupDir = CreateObject("Scripting.FileSystemObject").GetParentFolderName(WScript.ScriptFullName)'
    $data[$vbs] = Replace-Unique $data[$vbs] $line[0] ($decl+$nl+$want)
}
if (!$data[$daily].Contains('$progressStart.CreateNoWindow=$true')) {
    $data[$daily] = Replace-Unique $data[$daily] 'Start-Process -FilePath $shell -ArgumentList (' '$progressStart=[Diagnostics.ProcessStartInfo]::new(); $progressStart.FileName=$shell; $progressStart.Arguments=('
    $data[$daily] = Replace-Unique $data[$daily] ' -WindowStyle Hidden | Out-Null' '; $progressStart.UseShellExecute=$false; $progressStart.CreateNoWindow=$true; [Diagnostics.Process]::Start($progressStart).Dispose()'
}
if (!$data[$compat].Contains('("--package " + $encoded)')) {
    $from = '$shell = Join-Path $env:SystemRoot ' + "'System32\WindowsPowerShell\v1.0\powershell.exe'"
    $data[$compat] = Replace-Unique $data[$compat] $from '$shell = Join-Path $PSScriptRoot ''ConsoleFreeWorker.exe'''
    $data[$compat] = Replace-Unique $data[$compat] '("-NoProfile -NonInteractive -WindowStyle Hidden -EncodedCommand " + $encoded)' '("--package " + $encoded)'
}
foreach ($name in @($daily,$compat)) {
    $tokens=$null; $errors=$null
    [Management.Automation.Language.Parser]::ParseInput($data[$name],[ref]$tokens,[ref]$errors)|Out-Null
    if (@($errors).Count) { throw "Invalid generated PowerShell: $name" }
}
if (!$PSCmdlet.ShouldProcess($directory, 'Update existing Codex launcher without restarting Codex')) { return }
. (Join-Path $PSScriptRoot 'Resolve-ConsoleFreeWorker.ps1')
$worker = Resolve-ConsoleFreeWorker
$helperPath = Join-Path $directory $helper
$existingHelper = Test-Path -LiteralPath $helperPath -PathType Leaf
$already = $existingHelper -and ((Get-FileHash -LiteralPath $worker).Hash -eq (Get-FileHash -LiteralPath $helperPath).Hash)
foreach ($name in $names) { $already = $already -and ($data[$name] -ceq [IO.File]::ReadAllText((Join-Path $directory $name))) }
if ($already) { Write-Output 'Quiet launcher already installed.'; return }
$backup = Join-Path (Join-Path $directory 'backups') ('quiet-launcher-'+[guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($backup)|Out-Null
foreach ($name in $names) { Copy-Item -LiteralPath (Join-Path $directory $name) -Destination (Join-Path $backup $name) }
if ($existingHelper) { Copy-Item -LiteralPath $helperPath -Destination (Join-Path $backup $helper) }
try {
    Copy-Item -LiteralPath $worker -Destination $helperPath -Force
    foreach ($name in $names) {
        $encoding=if ($name -eq $vbs) {[Text.UnicodeEncoding]::new($false,$true)} else {[Text.UTF8Encoding]::new($true)}
        [IO.File]::WriteAllText((Join-Path $directory $name),$data[$name],$encoding)
    }
} catch {
    foreach ($name in $names) { Copy-Item -LiteralPath (Join-Path $backup $name) -Destination (Join-Path $directory $name) -Force }
    if ($existingHelper) { Copy-Item -LiteralPath (Join-Path $backup $helper) -Destination $helperPath -Force }
    elseif (Test-Path -LiteralPath $helperPath -PathType Leaf) { Remove-Item -LiteralPath $helperPath }
    throw
}
Write-Output "Quiet launcher installed. Shortcut, profile and running Codex were not changed. Backup: $backup"
