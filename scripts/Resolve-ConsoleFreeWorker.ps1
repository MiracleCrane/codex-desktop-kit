function Resolve-ConsoleFreeWorker {
    [CmdletBinding()]
    param([string]$CacheDirectory = (Join-Path $env:LOCALAPPDATA 'CodexDesktopKit\console-worker'))
    $source = Join-Path $PSScriptRoot 'ConsoleFreeWorker.cs'
    $compiler = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    if (!(Test-Path -LiteralPath $source -PathType Leaf) -or !(Test-Path -LiteralPath $compiler -PathType Leaf)) {
        throw 'Missing quiet worker source or the Windows .NET Framework compiler; no launch attempted.'
    }
    $cache = Join-Path $CacheDirectory (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash
    [IO.Directory]::CreateDirectory($cache) | Out-Null
    $exe = Join-Path $cache 'ConsoleFreeWorker.exe'
    if (Test-Path -LiteralPath $exe -PathType Leaf) { return $exe }
    $pending = Join-Path $cache (([guid]::NewGuid().ToString('N')) + '.exe')
    try {
        $start = [Diagnostics.ProcessStartInfo]::new()
        $start.FileName = $compiler
        $start.Arguments = '/nologo /target:winexe /platform:x64 /out:"' + $pending + '" "' + $source + '"'
        $start.UseShellExecute = $false
        $start.CreateNoWindow = $true
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        $process = [Diagnostics.Process]::Start($start)
        try {
            $out = $process.StandardOutput.ReadToEndAsync()
            $err = $process.StandardError.ReadToEndAsync()
            if (!$process.WaitForExit(20000)) {
                $process.Kill()
                throw 'Quiet worker compiler timed out; no launch attempted.'
            }
            if ($process.ExitCode -ne 0) { throw ('Quiet worker build failed: ' + $out.Result + $err.Result) }
        } finally { $process.Dispose() }
        try { [IO.File]::Move($pending, $exe) }
        catch [IO.IOException] { if (!(Test-Path -LiteralPath $exe -PathType Leaf)) { throw } }
        return $exe
    } finally {
        if (Test-Path -LiteralPath $pending) { Remove-Item -LiteralPath $pending }
    }
}
