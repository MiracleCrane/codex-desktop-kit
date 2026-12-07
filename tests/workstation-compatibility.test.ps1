# Isolated fixture: no real package, signature, process, network, or application launch.
$ErrorActionPreference='Stop'
$scriptPath = Join-Path $PSScriptRoot '..\scripts\Launch-Compatibility.ps1'
$tokens=$null; $errors=$null
[Management.Automation.Language.Parser]::ParseFile($scriptPath,[ref]$tokens,[ref]$errors) | Out-Null
if ($errors.Count) { throw ($errors | Out-String) }
$root=Join-Path ([IO.Path]::GetTempPath()) ('kit-compat-test-'+[guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($root) | Out-Null
# Copy the launcher to an isolated directory with a deterministic gate fixture.
# Real gate transitions are tested separately in deployment-gate.test.ps1.
$fixtureScripts=Join-Path $root 'launcher'
[IO.Directory]::CreateDirectory($fixtureScripts) | Out-Null
Copy-Item -LiteralPath $scriptPath -Destination (Join-Path $fixtureScripts 'Launch-Compatibility.ps1')
foreach ($workerFile in @('Resolve-ConsoleFreeWorker.ps1','ConsoleFreeWorker.cs')) {
    Copy-Item -LiteralPath (Join-Path (Split-Path -Parent $scriptPath) $workerFile) -Destination (Join-Path $fixtureScripts $workerFile)
}
$scriptPath=Join-Path $fixtureScripts 'Launch-Compatibility.ps1'
@'
function Get-CodexReadyPackage { [pscustomobject]@{Ready=$true;PackageFullName="fixture-$global:fixtureVersion"} }
function Assert-CodexPackageReady { param($ExpectedPackageFullName) if($ExpectedPackageFullName -ne "fixture-$global:fixtureVersion"){throw 'package mismatch'}; [pscustomobject]@{Ready=$true;PackageFullName=$ExpectedPackageFullName} }
'@ | Set-Content -LiteralPath (Join-Path $fixtureScripts 'Wait-CodexPackageReady.ps1') -Encoding UTF8
$resources=Join-Path $root 'package\app\resources'
[IO.Directory]::CreateDirectory($resources) | Out-Null
[IO.Directory]::CreateDirectory((Join-Path $root 'home')) | Out-Null
[IO.File]::WriteAllText((Join-Path $root 'package\app\ChatGPT.exe'),'fixture desktop')
[IO.File]::WriteAllText((Join-Path $resources 'codex.exe'),'fixture backend')
[IO.File]::WriteAllText((Join-Path $resources 'helper.exe'),'fixture helper')
$global:fixtureVersion='1.0.0.0'
$global:fixtureSignature='Valid'
$global:fixtureActive=$false
function Get-AppxPackage { param($Name) [pscustomobject]@{Version=$global:fixtureVersion;InstallLocation=(Join-Path $root 'package');PackageFullName="fixture-$global:fixtureVersion";PackageFamilyName="fixture-family"} }
$global:fixturePackageLaunch=$null
function Get-AppxPackageManifest { param($Package) [pscustomobject]@{Package=[pscustomobject]@{Applications=[pscustomobject]@{Application=@([pscustomobject]@{Executable='app\ChatGPT.exe';Id='App'})}}} }
function Invoke-CommandInDesktopPackage { param($PackageFamilyName,$AppId,$Command,[Alias('Args')][string]$ArgumentString,[switch]$PreventBreakaway)
    $global:fixturePackageLaunch=@{Family=$PackageFamilyName;AppId=$AppId;Command=$Command;Arguments=$ArgumentString;PreventBreakaway=[bool]$PreventBreakaway}
}
function Get-AuthenticodeSignature { param($LiteralPath) [pscustomobject]@{Status=$global:fixtureSignature;SignerCertificate=[pscustomobject]@{Subject='CN=OpenAI OpCo LLC, O=OpenAI OpCo LLC'}} }
function Get-Process { param($Name,$ErrorAction) if($global:fixtureActive){[pscustomobject]@{Id=1}} }
$config=Join-Path $root 'profile.json'
$c=@{Enabled=$true;ComputerName=$env:COMPUTERNAME;CodexHome=(Join-Path $root 'home');CacheRoot=(Join-Path $root 'cache');ProxyUri='http://127.0.0.1:7897';NoProxy='localhost';ProxyBypassList='localhost';AuxiliaryFiles=@('helper.exe')}
function Save-Profile { $c | ConvertTo-Json | Set-Content -LiteralPath $config -Encoding UTF8 }
function Expect-Failure([scriptblock]$Action,[string]$Pattern) {
    try { & $Action | Out-Null } catch { if($_.Exception.Message -match $Pattern){return}; throw }
    throw "Expected failure: $Pattern"
}
Save-Profile
$a=& $scriptPath -ConfigPath $config -PrepareOnly
if($a.Status -ne 'prepared-not-launched'){throw 'Preparation result missing'}
$original=& $scriptPath -ConfigPath $config -PrepareOnly
if($original.BackendPath -ne $a.BackendPath){throw 'Cache not reused'}
$global:fixtureVersion='2.0.0.0'
[IO.File]::WriteAllText((Join-Path $resources 'codex.exe'),'fixture backend v2')
$b=& $scriptPath -ConfigPath $config -PrepareOnly
if($b.BackendPath -eq $a.BackendPath -or !(Test-Path -LiteralPath $a.BackendPath)){throw 'Version isolation failed'}
$previous=Join-Path $c.CacheRoot 'current.json.previous'
$previousHash=(Get-FileHash -LiteralPath $previous).Hash
& $scriptPath -ConfigPath $config -PrepareOnly | Out-Null
if((Get-FileHash -LiteralPath $previous).Hash -ne $previousHash){throw 'Previous manifest overwritten'}
$c.Enabled=$false;Save-Profile
Expect-Failure { & $scriptPath -ConfigPath $config -PrepareOnly } 'disabled'
$c.Enabled=$true;$c.ComputerName='another-machine';Save-Profile
Expect-Failure { & $scriptPath -ConfigPath $config -PrepareOnly } 'different computer'
$c.ComputerName=$env:COMPUTERNAME;Save-Profile
$global:fixtureSignature='HashMismatch'
Expect-Failure { & $scriptPath -ConfigPath $config -PrepareOnly } 'signature'
$global:fixtureSignature='Valid'
$c.AuxiliaryFiles=@('missing.exe');Save-Profile
Expect-Failure { & $scriptPath -ConfigPath $config -PrepareOnly } 'missing'
$c.AuxiliaryFiles=@('helper.exe');Save-Profile
$global:fixtureActive=$true
Expect-Failure { & $scriptPath -ConfigPath $config } 'already running'
$global:fixtureActive=$false
$request=& $scriptPath -ConfigPath $config
if($request.Status -ne 'package-launch-requested' -or !$global:fixturePackageLaunch.PreventBreakaway -or $global:fixturePackageLaunch.Family -ne 'fixture-family' -or $global:fixturePackageLaunch.AppId -ne 'App'){throw 'Package activation dispatch failed'}
if ((Split-Path -Leaf $global:fixturePackageLaunch.Command) -ne 'ConsoleFreeWorker.exe' -or $global:fixturePackageLaunch.Arguments -notmatch '^--package [A-Za-z0-9+/=]+$') { throw 'Expected a console-free GUI worker for package activation' }
$encoded=($global:fixturePackageLaunch.Arguments -split ' ')[-1]
$decoded=[Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($encoded))
if($decoded -notmatch '-PackageWorker' -or $decoded -notmatch [regex]::Escape($config)){throw 'Worker command lost configuration'}
# Original dispatch must not read helpers, hash/copy files, or create a cache.
$compatCache=$c.CacheRoot
$c.CacheRoot=Join-Path $root 'original-no-cache'
$c.AuxiliaryFiles=@('missing.exe')
Save-Profile
$request=& $scriptPath -ConfigPath $config -Mode Original
if($request.Mode -ne 'Original' -or (Test-Path -LiteralPath $c.CacheRoot)){throw 'Original prepared a compatibility cache'}
$encoded=($global:fixturePackageLaunch.Arguments -split ' ')[-1]
if([Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($encoded)) -notmatch '-Mode ''Original'''){throw 'Original mode not passed to worker'}
Expect-Failure { & $scriptPath -ConfigPath $config -Mode Original -PrepareOnly } 'missing'
$global:fixtureSignature='HashMismatch'
Expect-Failure { & $scriptPath -ConfigPath $config -Mode Original } 'signature'
$global:fixtureSignature='Valid'
# Existing fake gateway is always returned: no real Process.Start or network call.
$c.CacheRoot=Join-Path $root 'original-gateway-success'
$c.Gateway=@{Enabled=$true;ExecutablePath=(Join-Path $resources 'helper.exe');Port=3425;TimeoutSeconds=1}
Save-Profile
$global:fixtureGatewayFailure=$false
function Get-CimInstance { param($ClassName,$Filter,$ErrorAction) [pscustomobject]@{ExecutablePath=$c.Gateway.ExecutablePath;ProcessId=4242} }
function Get-NetTCPConnection { param($LocalPort,$State,$ErrorAction)
    if($global:fixtureGatewayFailure){throw 'fixture gateway probe failed'}
    [pscustomobject]@{LocalAddress='127.0.0.1';OwningProcess=4242}
}
& $scriptPath -ConfigPath $config -Mode Original | Out-Null
$receipt=Get-Content (Join-Path $c.CacheRoot 'gateway-status.json') -Raw | ConvertFrom-Json
if($receipt.Status -ne 'gateway-listening' -or $receipt.ModelVerified -ne $false){throw 'Fresh Original gateway receipt missing'}
if(@(Get-ChildItem -LiteralPath $c.CacheRoot).Count -ne 1){throw 'Gateway created unexpected preparation files'}
$c.CacheRoot=Join-Path $root 'original-gateway-failure'
Save-Profile
$global:fixtureGatewayFailure=$true
Expect-Failure { & $scriptPath -ConfigPath $config -Mode Original } 'fixture gateway probe failed'
$receipt=Get-Content (Join-Path $c.CacheRoot 'gateway-status.json') -Raw | ConvertFrom-Json
if($receipt.Status -ne 'gateway-not-ready'){throw 'Fresh Original failure receipt missing'}
$c.Gateway.Enabled=$false
$c.CacheRoot=Join-Path $root 'original-disabled-gateway'
Save-Profile
& $scriptPath -ConfigPath $config -Mode Original | Out-Null
if(Test-Path -LiteralPath $c.CacheRoot){throw 'Disabled gateway created cache'}
$c.Remove('Gateway')
$c.CacheRoot=$compatCache
$c.AuxiliaryFiles=@('helper.exe')
Save-Profile
[IO.File]::WriteAllText($b.BackendPath,'tampered fixture')
Expect-Failure { & $scriptPath -ConfigPath $config -PrepareOnly } 'integrity mismatch'
"PASS: parse, prepare, cache reuse, version isolation, previous manifest, opt-in, machine scope, signature rejection, missing helper, active-process guard, package activation dispatch, worker command, tamper rejection, Original no-preparation, Original PrepareOnly, Original signature rejection, fresh gateway success/failure receipts, disabled gateway. Fixture retained at $root"
