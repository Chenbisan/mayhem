<#
.SYNOPSIS
  Start the Mayhem overlay automatically when the League client launches; it
  closes itself when the client closes. Nothing stays running in between.

.DESCRIPTION
  Uses only Windows' own Task Scheduler, no background program:
  1. Turns on Windows' "Audit Process Creation" policy, so Windows logs an event
     (Security log, ID 4688) whenever a program starts.
  2. Creates a scheduled task, triggered by that event for LeagueClient.exe only,
     that starts MayhemOverlay.ps1 -WithClient for your user.
  Needs administrator rights once (it asks). Run with -Uninstall to undo both
  (the audit policy is only turned back off if this script turned it on).

.PARAMETER LeaguePath
  Full path of LeagueClient.exe, if it isn't found automatically (found from the
  running client, or the default C:\Riot Games\League of Legends).

.PARAMETER Uninstall
  Remove the task and restore the audit policy.
#>
param(
    [string]$LeaguePath,
    [switch]$Uninstall
)

$ErrorActionPreference = 'Stop'
$here     = Split-Path -Parent $MyInvocation.MyCommand.Path
$overlay  = Join-Path $here 'MayhemOverlay.ps1'
$marker   = Join-Path $here 'autostart-enabled-audit.txt'   # present = this script turned auditing on
$TaskName = 'Mayhem overlay (with League client)'
$AuditId  = '{0CCE922B-69AE-11D9-BED3-505054503030}'         # "Audit Process Creation" (language-independent)

# Re-run elevated if needed, keeping the arguments.
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) {
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$($MyInvocation.MyCommand.Path)`"")
    if ($LeaguePath) { $argList += @('-LeaguePath', "`"$LeaguePath`"") }
    if ($Uninstall)  { $argList += '-Uninstall' }
    Start-Process powershell.exe -Verb RunAs -ArgumentList $argList
    return
}

function Get-AuditSetting {
    ((auditpol /get /subcategory:$AuditId /r) | ConvertFrom-Csv | Select-Object -First 1).'Inclusion Setting'
}

try {
    if ($Uninstall) {
        if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) {
            Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
            Write-Host "Removed the task '$TaskName'."
        } else {
            Write-Host "No task '$TaskName' to remove."
        }
        if (Test-Path $marker) {
            auditpol /set /subcategory:$AuditId /success:disable | Out-Null
            Remove-Item $marker
            Write-Host 'Turned "Audit Process Creation" back off.'
        }
        return
    }

    if (-not (Test-Path $overlay)) { throw "MayhemOverlay.ps1 not found next to this script ($here)." }

    # Where is LeagueClient.exe? The event names the full path, so it must be exact.
    if (-not $LeaguePath) {
        $running = Get-Process -Name LeagueClient -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($running -and $running.Path) { $LeaguePath = $running.Path }
        elseif (Test-Path 'C:\Riot Games\League of Legends\LeagueClient.exe') { $LeaguePath = 'C:\Riot Games\League of Legends\LeagueClient.exe' }
        else {
            throw "Couldn't find LeagueClient.exe. Start the League client and run this again, or run it with -LeaguePath `"D:\Path\To\League of Legends\LeagueClient.exe`"."
        }
    }
    $LeaguePath = (Resolve-Path $LeaguePath).Path
    Write-Host "League client: $LeaguePath"

    # 1. Log program starts (event 4688).
    $before = Get-AuditSetting
    auditpol /set /subcategory:$AuditId /success:enable | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Could not turn on "Audit Process Creation" (auditpol failed).' }
    if ((Get-AuditSetting) -ne $before -and -not (Test-Path $marker)) {
        Set-Content -Path $marker -Value "Audit Process Creation was '$before' before Install-AutoStart.ps1 turned it on."
    }

    # 2. Task: on event 4688 for exactly this LeagueClient.exe, start the overlay for this user.
    $query = "<QueryList><Query Id=`"0`" Path=`"Security`"><Select Path=`"Security`">" +
             "*[System[(EventID=4688)]] and *[EventData[Data[@Name='NewProcessName']='" +
             ($LeaguePath -replace "'", '&apos;') + "']]</Select></Query></QueryList>"
    # Windows 11: conhost --headless starts PowerShell with no console flash.
    $build = [Environment]::OSVersion.Version.Build
    $psArgs = "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$overlay`" -WithClient"
    if ($build -ge 22000) { $cmd = 'conhost.exe'; $cmdArgs = "--headless powershell.exe $psArgs" }
    else { $cmd = 'powershell.exe'; $cmdArgs = $psArgs }
    $user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $esc = { param($t) [Security.SecurityElement]::Escape($t) }
    $xml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>Starts the Mayhem overlay when the League client launches. The overlay closes itself when the client closes.</Description>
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
    Register-ScheduledTask -TaskName $TaskName -Xml $xml -Force | Out-Null
    Unblock-File -Path $overlay -ErrorAction SilentlyContinue
    Write-Host "`nDone. The overlay will start with the League client and close when it closes."
    Write-Host "If you move this folder, run Install-AutoStart again. To undo: Uninstall-AutoStart."
} catch {
    Write-Host "`nFailed: $($_.Exception.Message)" -ForegroundColor Red
} finally {
    Read-Host "`nPress Enter to close"
}
