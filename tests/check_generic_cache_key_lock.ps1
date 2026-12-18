param (
    [Parameter(Mandatory = $true)][string]$Bmk,
    [Parameter(Mandatory = $true)][string]$AppRoot
)

$ErrorActionPreference = 'Stop'
$keys = @(Get-ChildItem -LiteralPath (Join-Path $AppRoot '.bmx/.generics/objects') -Filter '*.bcc2key')
if ($keys.Count -ne 1) { throw 'Expected a single generic object cache key' }
$key = $keys[0].FullName
$object = $key.Substring(0, $key.Length - '.bcc2key'.Length)
$keyTime = (Get-Item -LiteralPath $key).LastWriteTimeUtc
$objectTime = (Get-Item -LiteralPath $object).LastWriteTimeUtc

function Invoke-LockedBuild([string]$Name, [bool]$ReleaseDuringBuild) {
    $stdout = Join-Path $AppRoot "$Name.stdout"
    $stderr = Join-Path $AppRoot "$Name.stderr"
    $lock = [IO.File]::Open($key, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        $build = Start-Process -FilePath $Bmk -WorkingDirectory $AppRoot -PassThru -NoNewWindow `
            -ArgumentList 'makeapp -bcc2 -r -o app app.bmx' -RedirectStandardOutput $stdout -RedirectStandardError $stderr
        # Keep the process handle open so ExitCode is available after WaitForExit.
        $null = $build.Handle
        if ($ReleaseDuringBuild) {
            # The build announces native generic compilation immediately before
            # attempting to remove this key. Keep the lock through its first attempts.
            $deadline = [DateTime]::UtcNow.AddSeconds(60)
            while (-not (Select-String -LiteralPath $stdout -SimpleMatch 'Compiling generic specializations:app.bmx' -Quiet)) {
                if ($build.HasExited -or [DateTime]::UtcNow -gt $deadline) {
                    Get-Content -LiteralPath $stdout, $stderr
                    throw 'Build did not reach generic object compilation'
                }
                Start-Sleep -Milliseconds 20
            }
            Start-Sleep -Milliseconds 250
            if ($build.HasExited) {
                Get-Content -LiteralPath $stdout, $stderr
                throw 'Build exited while the cache key was temporarily locked'
            }
            $lock.Dispose()
        }
        if (-not $build.WaitForExit(60000)) { throw 'Build did not finish after testing the cache key lock' }
    } finally {
        $lock.Dispose()
    }
    $output = (Get-Content -LiteralPath $stdout, $stderr) -join "`n"
    Write-Host $output
    if ($ReleaseDuringBuild) {
        if ($build.ExitCode -ne 0) { throw "Build did not recover after the cache key was unlocked (exit code $($build.ExitCode))" }
    } else {
        if ($build.ExitCode -eq 0 -or $output -notmatch 'BMKGEN056.*Win32 error (32|33): .+' -or
            $output -notlike ('*' + $keys[0].Name + '*')) {
            throw 'Expected the native Windows lock error for the old cache key'
        }
        if ((Get-Item -LiteralPath $key).LastWriteTimeUtc -ne $keyTime -or
            (Get-Item -LiteralPath $object).LastWriteTimeUtc -ne $objectTime) {
            throw 'The failed build changed the old cache key or object'
        }
    }
}

Invoke-LockedBuild 'permanent-lock' $false
Invoke-LockedBuild 'temporary-lock' $true
Write-Host 'bcc2 generic cache key lock regression passed'
