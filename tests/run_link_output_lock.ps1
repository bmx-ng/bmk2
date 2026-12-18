param (
    [Parameter(Mandatory = $true)][string]$Bmk
)

$ErrorActionPreference = 'Stop'

function Invoke-LockedLink([bool]$ReleaseDuringBuild) {
    $stdout = Join-Path $OutputRoot "link-$ReleaseDuringBuild.stdout"
    $stderr = Join-Path $OutputRoot "link-$ReleaseDuringBuild.stderr"
    $lock = [IO.File]::Open($app, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        $build = Start-Process -FilePath $Bmk -WorkingDirectory $OutputRoot -PassThru -NoNewWindow `
            -ArgumentList 'makeapp -bcc2 -r -o app.exe app.bmx' -RedirectStandardOutput $stdout -RedirectStandardError $stderr
        $null = $build.Handle
        if ($ReleaseDuringBuild) {
            $deadline = [DateTime]::UtcNow.AddSeconds(60)
            while (-not (Select-String -LiteralPath $stdout -SimpleMatch 'link output publish begin:' -Quiet)) {
                if ($build.HasExited -or [DateTime]::UtcNow -gt $deadline) {
                    Get-Content -LiteralPath $stdout, $stderr -Tail 20
                    throw 'Build did not reach linked output publication'
                }
                Start-Sleep -Milliseconds 20
            }
            Start-Sleep -Milliseconds 250
            if ($build.HasExited) {
                Get-Content -LiteralPath $stdout, $stderr -Tail 20
                throw 'Build exited while the linked output was temporarily locked'
            }
            $lock.Dispose()
        }
        if (-not $build.WaitForExit(60000)) { throw 'Link did not finish' }
    } finally {
        $lock.Dispose()
    }

    if ($ReleaseDuringBuild) {
        if ($build.ExitCode -ne 0 -or (& $app) -ne 'after') {
            Get-Content -LiteralPath $stdout, $stderr -Tail 20
            throw 'The link did not recover after its destination was unlocked'
        }
    } else {
        $output = (Get-Content -LiteralPath $stdout, $stderr) -join "`n"
        if ($build.ExitCode -eq 0 -or $output -notmatch 'Failed to publish linked output.*app\.exe' -or
            $output -notmatch 'Win32 error (5|32|33): .+') {
            Get-Content -LiteralPath $stdout, $stderr -Tail 20
            throw 'Expected a native Windows lock error when publishing the executable'
        }
        if ((Get-FileHash -LiteralPath $app).Hash -ne $original) {
            throw 'The failed link changed the existing executable'
        }
        Write-Host ($output -split "`n" | Select-String 'Failed to publish linked output|Win32 error')
    }
}

# Use the Windows local filesystem. Some shared drives allow renaming over an
# open destination, even when its handle denies delete sharing.
$OutputRoot = Join-Path ([IO.Path]::GetTempPath()) ('bmk-link-lock-' + [Guid]::NewGuid())
New-Item -ItemType Directory -Path $OutputRoot | Out-Null
try {
    $source = Join-Path $OutputRoot 'app.bmx'
    $app = Join-Path $OutputRoot 'app.exe'
    Set-Content -LiteralPath $source -Encoding Ascii -Value @('SuperStrict', 'Framework BRL.StandardIO', 'Print "before"')
    & $Bmk makeapp -bcc2 -r -o $app $source
    if ($LASTEXITCODE -ne 0 -or (& $app) -ne 'before') { throw 'Initial build failed' }
    $original = (Get-FileHash -LiteralPath $app).Hash
    Start-Sleep -Seconds 1
    Set-Content -LiteralPath $source -Encoding Ascii -Value @('SuperStrict', 'Framework BRL.StandardIO', 'Print "after"')
    $env:BMK_TRACE_BUILD = '1'
    Invoke-LockedLink $false
    Invoke-LockedLink $true
    Write-Host 'bmk linked output lock regression passed'
} finally {
    # Windows may still have the just-run executable open during cleanup.
    for ($attempt = 0; ; $attempt++) {
        try {
            Remove-Item -LiteralPath $OutputRoot -Recurse -Force
            break
        } catch {
            if ($attempt -eq 10) { throw }
            Start-Sleep -Milliseconds 100
        }
    }
}
