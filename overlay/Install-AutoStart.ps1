<#
.SYNOPSIS
  Start the Mayhem overlay automatically when a League game launches; it
  closes itself when the game closes. Nothing stays running in between.

.DESCRIPTION
  Uses only Windows' own Task Scheduler, no background program:
  1. Turns on Windows' "Audit Process Creation" policy, so Windows logs an event
     (Security log, ID 4688) whenever a program starts.
  2. Creates a scheduled task, triggered by that event for the game
     (Game\League of Legends.exe) only, that starts MayhemOverlay.ps1 -WithGame for your user.
  Needs administrator rights once (it asks). Run with -Uninstall to undo both
  (the audit policy is only turned back off if this script turned it on).

.PARAMETER LeaguePath
  The League of Legends folder (or LeagueClient.exe / League of Legends.exe in it), if it
  isn't found automatically (from a running client or game, Windows' log, or the
  default C:\Riot Games\League of Legends).

.PARAMETER Uninstall
  Remove the task and restore the audit policy.

.PARAMETER Check
  Report what Windows sees: the task and its last result, the audit policy,
  recent League client start events, and the end of the overlay's log.
#>
param(
    [string]$LeaguePath,
    [switch]$Uninstall,
    [switch]$Check
)

$ErrorActionPreference = 'Stop'
$here     = Split-Path -Parent $MyInvocation.MyCommand.Path
# The task runs the overlay from a local folder: admin windows don't see mapped drives (e.g. V:),
# and the folder you extracted to may move. Setup copies the scripts here first.
$local    = Join-Path $env:LOCALAPPDATA 'MayhemOverlay'
$overlay  = Join-Path $local 'MayhemOverlay.ps1'
# Present = this script turned auditing on. Kept in a fixed place so any copy of the folder can undo it.
$marker   = Join-Path $env:ProgramData 'MayhemOverlay\autostart-enabled-audit.txt'
$oldMarker = Join-Path $here 'autostart-enabled-audit.txt'   # where earlier versions kept it
$TaskName = 'Mayhem overlay (with League game)'
$OldTaskName = 'Mayhem overlay (with League client)'   # earlier version, started with the client
$AuditId  = '{0CCE922B-69AE-11D9-BED3-505054503030}'         # "Audit Process Creation" (language-independent)

# Copy the scripts to the local folder, so the admin window (and later the task) can reach them.
if ($here -ne $local) {
    if (-not $Check -and -not $Uninstall -and -not (Test-Path -LiteralPath (Join-Path $here 'MayhemOverlay.ps1'))) {
        Write-Host "MayhemOverlay.ps1 not found next to this script ($here)." -ForegroundColor Red
        Read-Host 'Press Enter to close'; exit 1
    }
    New-Item -ItemType Directory -Path $local -Force | Out-Null
    foreach ($f in 'MayhemOverlay.ps1', 'Install-AutoStart.ps1', 'README.md') {
        $src = Join-Path $here $f
        if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src -Destination (Join-Path $local $f) -Force }
    }
    Get-ChildItem -LiteralPath $local -File | Unblock-File -ErrorAction SilentlyContinue
    Write-Host "Copied the overlay to $local"
}
$self = if (Test-Path -LiteralPath (Join-Path $local 'Install-AutoStart.ps1')) { Join-Path $local 'Install-AutoStart.ps1' } else { $MyInvocation.MyCommand.Path }

# Re-run elevated if needed (from the local copy, which the admin window can see), keeping the arguments.
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) {
    # -NoExit: the admin window stays open even if something fails early, so errors can be read.
    $argList = @('-NoExit', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$self`"")
    if ($LeaguePath) { $argList += @('-LeaguePath', "`"$LeaguePath`"") }
    if ($Uninstall)  { $argList += '-Uninstall' }
    if ($Check)      { $argList += '-Check' }
    Start-Process powershell.exe -Verb RunAs -ArgumentList $argList
    return
}

# Recent "program started" events for an exe name, newest first (Security log, needs admin).
function Get-Starts([string]$exe, [int]$max = 5) {
    @(Get-WinEvent -FilterHashtable @{ LogName = 'Security'; Id = 4688 } -MaxEvents 5000 -ErrorAction SilentlyContinue |
        Where-Object { $_.Properties[5].Value -like "*\$exe" } |
        Select-Object -First $max |
        ForEach-Object { [pscustomobject]@{ Time = $_.TimeCreated; Path = [string]$_.Properties[5].Value } })
}

# Carry over the note from an earlier version's folder.
function Move-OldMarker {
    if ((Test-Path $oldMarker) -and -not (Test-Path $marker)) {
        New-Item -ItemType Directory -Path (Split-Path $marker) -Force | Out-Null
        Move-Item $oldMarker $marker
    } elseif (Test-Path $oldMarker) { Remove-Item $oldMarker }
}

function Get-AuditSetting {
    ((auditpol /get /subcategory:$AuditId /r) | ConvertFrom-Csv | Select-Object -First 1).'Inclusion Setting'
}

# Everything this window prints also goes to a text file on the Desktop (opened at the end).
$report = Join-Path ([Environment]::GetFolderPath('Desktop')) 'mayhem-autostart.txt'
try { Start-Transcript -Path $report -Force | Out-Null } catch { $report = $null }

try {
    if (-not $Check) { Move-OldMarker }
    if ($Check) {
        $t = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
        if (-not $t) { Write-Host "Task: not installed. Run Install-AutoStart." -ForegroundColor Yellow }
        else {
            $i = $t | Get-ScheduledTaskInfo
            $sub = ([xml]$t.Triggers[0].Subscription).QueryList.Query.Select.'#text'
            Write-Host "Task: $($t.State)"
            Write-Host ("  Last run:    {0}   result: 0x{1:X}  (0x0 = OK, 0x41303 = never run)" -f $i.LastRunTime, $i.LastTaskResult)
            Write-Host "  Watches for: $([regex]::Match($sub, "NewProcessName'\]='([^']+)'").Groups[1].Value)"
            Write-Host "  Runs:        $($t.Actions[0].Execute) $($t.Actions[0].Arguments)"
        }
        Write-Host "Audit Process Creation: $(Get-AuditSetting)"
        if (Get-ScheduledTask -TaskName $OldTaskName -ErrorAction SilentlyContinue) { Write-Host "Old task '$OldTaskName' is still there; run Install-AutoStart to replace it." -ForegroundColor Yellow }
        $starts = Get-Starts 'League of Legends.exe'
        if ($starts.Count) {
            Write-Host 'Game starts Windows logged (newest first):'
            $starts | ForEach-Object { Write-Host ("  {0}  {1}" -f $_.Time, $_.Path) }
        } else { Write-Host 'Game starts Windows logged: none yet (play a game, then check again).' -ForegroundColor Yellow }
        $log = Join-Path $env:TEMP 'mayhem-overlay.log'
        if (Test-Path $log) { Write-Host "`nOverlay log (last 15 lines, $log):"; Get-Content $log -Tail 15 | ForEach-Object { Write-Host "  $_" } }
        else { Write-Host "`nOverlay log: none yet ($log) - the overlay hasn't started since this update." }
        return
    }

    if ($Uninstall) {
        $removed = $false
        foreach ($n in $TaskName, $OldTaskName) {
            if (Get-ScheduledTask -TaskName $n -ErrorAction SilentlyContinue) {
                Unregister-ScheduledTask -TaskName $n -Confirm:$false
                Write-Host "Removed the task '$n'."; $removed = $true
            }
        }
        if (-not $removed) { Write-Host 'No auto-start task to remove.' }
        if (Test-Path $marker) {
            auditpol /set /subcategory:$AuditId /success:disable | Out-Null
            Remove-Item $marker
            Remove-Item (Split-Path $marker) -ErrorAction SilentlyContinue   # folder, if now empty
            Write-Host 'Turned "Audit Process Creation" back off.'
        }
        if (Test-Path -LiteralPath $local) {
            Remove-Item -LiteralPath $local -Recurse -Force -ErrorAction SilentlyContinue
            Write-Host "Removed the local copy in $local."
        }
        return
    }

    if (-not (Test-Path -LiteralPath $overlay)) { throw "MayhemOverlay.ps1 not found in $local. Run Install-AutoStart from the extracted folder." }

    # Where is the game? Game\League of Legends.exe inside the League folder.
    $gameRel = 'Game\League of Legends.exe'
    $GamePath = $null
    if ($LeaguePath) {
        $p = (Resolve-Path -LiteralPath $LeaguePath).Path
        if ((Get-Item -LiteralPath $p).PSIsContainer) { $GamePath = Join-Path $p $gameRel }
        elseif ($p -like '*\League of Legends.exe') { $GamePath = $p }
        else { $GamePath = Join-Path (Split-Path $p) $gameRel }
    } else {
        $g = Get-Process -Name 'League of Legends' -ErrorAction SilentlyContinue | Select-Object -First 1
        $c = Get-Process -Name LeagueClient -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($g -and $g.Path) { $GamePath = $g.Path }
        elseif ($c -and $c.Path) { $GamePath = Join-Path (Split-Path $c.Path) $gameRel }
        else {
            $lc = Get-Starts 'LeagueClient.exe' 1
            if ($lc.Count) { $GamePath = Join-Path (Split-Path $lc[0].Path) $gameRel }
            elseif (Test-Path 'C:\Riot Games\League of Legends\Game\League of Legends.exe') { $GamePath = 'C:\Riot Games\League of Legends\Game\League of Legends.exe' }
        }
    }
    if (-not $GamePath -or -not (Test-Path -LiteralPath $GamePath)) {
        throw "Couldn't find the game (League of Legends.exe). Start the League client and run this again, or run it with -LeaguePath `"D:\Path\To\League of Legends`"."
    }

    # 1. Log program starts (event 4688).
    $before = Get-AuditSetting
    auditpol /set /subcategory:$AuditId /success:enable | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Could not turn on "Audit Process Creation" (auditpol failed).' }
    if ((Get-AuditSetting) -ne $before -and -not (Test-Path $marker)) {
        New-Item -ItemType Directory -Path (Split-Path $marker) -Force | Out-Null
        Set-Content -Path $marker -Value "Audit Process Creation was '$before' before Install-AutoStart.ps1 turned it on."
    }
    # The trigger must match the path exactly as Windows logs it; use a logged game start if there is one.
    $logged = Get-Starts 'League of Legends.exe' 1
    if ($logged.Count -and $logged[0].Path -ieq $GamePath) { $GamePath = $logged[0].Path }
    elseif ($logged.Count) { Write-Host "Note: Windows logged the game at $($logged[0].Path); using that."; $GamePath = $logged[0].Path }
    Write-Host "Game: $GamePath"

    # 2. Task: on event 4688 for exactly this game exe, start the overlay for this user.
    $query = "<QueryList><Query Id=`"0`" Path=`"Security`"><Select Path=`"Security`">" +
             "*[System[(EventID=4688)]] and *[EventData[Data[@Name='NewProcessName']='" +
             ($GamePath -replace "'", '&apos;') + "']]</Select></Query></QueryList>"
    # Windows 11: conhost --headless starts PowerShell with no console flash.
    $build = [Environment]::OSVersion.Version.Build
    $psArgs = "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$overlay`" -WithGame"
    if ($build -ge 22000) { $cmd = 'conhost.exe'; $cmdArgs = "--headless powershell.exe $psArgs" }
    else { $cmd = 'powershell.exe'; $cmdArgs = $psArgs }
    $user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $esc = { param($t) [Security.SecurityElement]::Escape($t) }
    $xml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>Starts the Mayhem overlay when a League game launches. The overlay closes itself when the game closes.</Description>
  </RegistrationInfo>
  <Triggers>
    <EventTrigger>
      <Enabled>true</Enabled>
      <Subscription>$(& $esc $query)</Subscription>
    </EventTrigger>
  </Triggers>
  <Principals>
    <Principal id="Author">
      <UserId>$(& $esc $user)</UserId>
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>LeastPrivilege</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <ExecutionTimeLimit>PT0S</ExecutionTimeLimit>
    <AllowStartOnDemand>true</AllowStartOnDemand>
    <Enabled>true</Enabled>
    <Priority>7</Priority>
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>$cmd</Command>
      <Arguments>$(& $esc $cmdArgs)</Arguments>
    </Exec>
  </Actions>
</Task>
"@
    if (Get-ScheduledTask -TaskName $OldTaskName -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName $OldTaskName -Confirm:$false
        Write-Host "Removed the earlier task that started with the client."
    }
    $existing = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    Register-ScheduledTask -TaskName $TaskName -Xml $xml -Force | Out-Null   # replaces an earlier version's task
    if ($existing) { Write-Host "Replaced the existing task from the earlier version." }
    Unblock-File -LiteralPath $overlay -ErrorAction SilentlyContinue
    Write-Host "`nDone. The overlay will start with each game and close when the game ends."
    Write-Host "It runs the copy in $local. After downloading a new version, run Install-AutoStart again to update that copy."
    Write-Host "To undo: Uninstall-AutoStart."
} catch {
    Write-Host "`nFailed: $($_.Exception.Message)" -ForegroundColor Red
} finally {
    if ($report) {
        try { Stop-Transcript | Out-Null } catch { }
        Write-Host "`nSaved this output to $report"
        Start-Process notepad.exe $report
    }
    Read-Host "`nPress Enter to close"
    [Environment]::Exit(0)   # close the window (it was opened with -NoExit)
}
