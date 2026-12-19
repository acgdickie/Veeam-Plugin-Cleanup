<#
.SYNOPSIS
    Interactive, menu-driven removal of Veeam Backup & Replication plug-ins.

.DESCRIPTION
    Finds the Veeam plug-ins installed on this server (from the Windows uninstall
    registry keys), groups them, and walks you through removing them:

      1. Pick a group (Hypervisor / platform, Public cloud, ...).
      2. The plug-ins installed in that group are listed. Remove them all? (Y/N)
           Y -> all are removed.
           N -> pick the ones to remove from a numbered list. After each removal
                you are asked whether there are others in the group to remove.
      3. You are then asked whether you want to remove plug-ins from another group,
         and the group menu is shown again with what is left.

    Nothing is removed without a Y/N confirmation. Use -DryRun to see what would
    happen without uninstalling anything.

    Every action is written to a log file (default: the script folder), and each
    MSI uninstall writes its own verbose msiexec log next to it.

.PARAMETER DryRun
    Show what would be uninstalled, but do not uninstall anything or stop services.

.PARAMETER LogDirectory
    Folder for the script log and msiexec logs. Defaults to a "Logs" folder next to
    the script.

.EXAMPLE
    .\Remove-VeeamPlugins.ps1 -DryRun

.EXAMPLE
    .\Remove-VeeamPlugins.ps1

.NOTES
    Run in an elevated (Run as Administrator) PowerShell session on the Veeam
    Backup & Replication server. Close the Veeam console before running.
#>
[CmdletBinding()]
param(
    [switch]$DryRun,
    [string]$LogDirectory
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------
# Plug-in catalogue
#
# Each plug-in is matched against the DisplayName in Programs and Features.
# Only entries whose name contains "Veeam" and "Plug-in"/"Plugin" are considered,
# so the main Veeam Backup & Replication product is never touched.
# Installed Veeam plug-ins that match none of the patterns below
# show up in the "Other Veeam plug-ins" group so nothing is hidden.
# ---------------------------------------------------------------------------
$Script:Catalogue = @(
    [pscustomobject]@{
        Group   = 'Hypervisor / platform plug-ins'
        Plugins = @(
            @{ Name = 'Nutanix AHV Plug-in';                        Pattern = 'Nutanix|\bAHV\b' }
            @{ Name = 'Proxmox VE Plug-in';                         Pattern = 'Proxmox' }
            @{ Name = 'Red Hat Virtualization / oVirt KVM / OLVM Plug-in'; Pattern = 'oVirt|Red Hat Virtualization|\bRHV\b|\bOLVM\b|Oracle Linux Virtualization' }
            @{ Name = 'Scale Computing HyperCore Plug-in';          Pattern = 'Scale Computing|HyperCore' }
            @{ Name = 'Xen Plug-in (XenServer / XCP-ng)';           Pattern = '\bXen\b|XenServer|XCP-?ng' }
            @{ Name = 'Universal Hypervisor API Plug-in (Platform9, VergeOS)'; Pattern = 'Universal Hypervisor|Platform ?9|Verge' }
            @{ Name = 'HPE Morpheus VM Essentials Plug-in';         Pattern = 'Morpheus|VM Essentials' }
            @{ Name = 'Sangfor aSV Plug-in';                        Pattern = 'Sangfor' }
            @{ Name = 'KubeVirt Plug-in (OpenShift Virtualization)'; Pattern = 'KubeVirt|OpenShift' }
            @{ Name = 'OpenStack / Virtuozzo Plug-in';              Pattern = 'OpenStack|Virtuozzo' }
        )
    }
    [pscustomobject]@{
        Group   = 'Public cloud plug-ins'
        Plugins = @(
            @{ Name = 'AWS Plug-in';                                Pattern = '\bAWS\b|Amazon' }
            @{ Name = 'Microsoft Azure Plug-in';                    Pattern = 'Azure' }
            @{ Name = 'Google Cloud Plug-in';                       Pattern = 'Google|\bGCP\b' }
        )
    }
    [pscustomobject]@{
        Group   = 'Storage plug-ins'
        Plugins = @(
            @{ Name = 'Dell PowerMax Plug-in';                      Pattern = 'PowerMax' }
            @{ Name = 'Dell PowerStore Plug-in';                    Pattern = 'PowerStore' }
            @{ Name = 'Dell PowerScale / Isilon Plug-in';           Pattern = 'PowerScale|Isilon' }
            @{ Name = 'Pure Storage FlashArray Plug-in';            Pattern = 'Pure Storage|FlashArray' }
            @{ Name = 'Hitachi VSP Plug-in';                        Pattern = 'Hitachi|\bVSP\b' }
            @{ Name = 'Huawei OceanStor Plug-in';                   Pattern = 'Huawei|OceanStor' }
            @{ Name = 'IBM Spectrum Virtualize / FlashSystem Plug-in'; Pattern = 'Spectrum Virtualize|FlashSystem|Storwize' }
            @{ Name = 'INFINIDAT InfiniBox Plug-in';                Pattern = 'INFINIDAT|InfiniBox' }
            @{ Name = 'Fujitsu ETERNUS Plug-in';                    Pattern = 'Fujitsu|ETERNUS' }
            @{ Name = 'DataCore SANsymphony Plug-in';               Pattern = 'DataCore|SANsymphony' }
            @{ Name = 'Lenovo ThinkSystem DE Plug-in';              Pattern = 'Lenovo|ThinkSystem' }
            @{ Name = 'Western Digital IntelliFlash Plug-in';       Pattern = 'Western Digital|IntelliFlash|Tegile' }
        )
    }
    [pscustomobject]@{
        Group   = 'Enterprise application plug-ins'
        Plugins = @(
            @{ Name = 'Oracle RMAN Plug-in';                        Pattern = 'RMAN' }
            @{ Name = 'SAP HANA Plug-in';                           Pattern = 'HANA' }
            @{ Name = 'SAP on Oracle Plug-in';                      Pattern = 'SAP on Oracle|BR\*?Tools' }
            @{ Name = 'IBM Db2 Plug-in';                            Pattern = '\bDb2\b' }
        )
    }
    [pscustomobject]@{
        Group   = 'Other plug-ins'
        Plugins = @(
            @{ Name = 'Veeam Plug-in for vSphere Client';           Pattern = 'vSphere' }
            @{ Name = 'Kasten Plug-in';                             Pattern = 'Kasten' }
            @{ Name = 'Microsoft Entra ID Plug-in';                 Pattern = 'Entra ID' }
        )
    }
    # Named like plug-ins, but installed with Veeam Backup & Replication itself.
    # Kept in their own group so "Remove ALL" in another group never takes them.
    [pscustomobject]@{
        Group   = 'Parts of Veeam Backup & Replication (normally keep these)'
        Plugins = @(
            @{ Name = 'Veeam Updater plug-ins';                     Pattern = '\bUpdater\b' }
            @{ Name = 'Veeam Plug-in Worker';                       Pattern = 'Plug-?in Worker' }
            @{ Name = 'Enterprise application plug-in packages';    Pattern = 'Redistributable' }
            @{ Name = 'DataAI Command Platform Plug-in';            Pattern = 'DataAI' }
        )
    }
)
$Script:KeepGroupName  = 'Parts of Veeam Backup & Replication (normally keep these)'
$Script:OtherGroupName = 'Other Veeam plug-ins (not in the list above)'

$Script:LogWriter       = $null
$Script:StoppedServices = @()
$Script:ServicesHandled = $false
$Script:RebootNeeded    = $false
$Script:Results         = New-Object System.Collections.Generic.List[object]

# ---------------------------------------------------------------------------
# Logging and prompts
# ---------------------------------------------------------------------------
function Write-Log {
    param(
        [Parameter(Mandatory)][string]$Message,
        [ValidateSet('INFO', 'WARN', 'ERROR', 'OK')][string]$Level = 'INFO',
        [switch]$Quiet
    )
    $line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    if ($Script:LogWriter) {
        try { $Script:LogWriter.WriteLine($line) }
        catch {
            $Script:LogWriter = $null
            Write-Host "Could not write to the log file, continuing without it: $($_.Exception.Message)" -ForegroundColor Yellow
        }
    }
    if (-not $Quiet) {
        $colour = switch ($Level) { 'WARN' { 'Yellow' } 'ERROR' { 'Red' } 'OK' { 'Green' } default { 'Gray' } }
        Write-Host $Message -ForegroundColor $colour
    }
}

function Read-YesNo {
    param([Parameter(Mandatory)][string]$Question)
    while ($true) {
        $answer = (Read-Host "$Question (Y/N)").Trim()
        switch -Regex ($answer) {
            '^(y|yes)$' { return $true }
            '^(n|no)$'  { return $false }
            default     { Write-Host 'Please answer Y or N.' -ForegroundColor Yellow }
        }
    }
}

function Write-Header {
    param([string]$Title)
    Write-Host ''
    Write-Host ('=' * 70) -ForegroundColor Cyan
    Write-Host " $Title" -ForegroundColor Cyan
    Write-Host ('=' * 70) -ForegroundColor Cyan
}

# ---------------------------------------------------------------------------
# Inventory
# ---------------------------------------------------------------------------
function Get-InstalledVeeamPluginEntries {
    $paths = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    $entries = foreach ($path in $paths) {
        Get-ItemProperty -Path $path -ErrorAction SilentlyContinue |
            Where-Object {
                $_.PSObject.Properties['DisplayName'] -and $_.DisplayName -and
                $_.DisplayName -match 'Veeam' -and
                $_.DisplayName -match 'Plug-?in' -and
                -not ($_.PSObject.Properties['SystemComponent'] -and $_.SystemComponent -eq 1)
            } |
            ForEach-Object {
                [pscustomobject]@{
                    DisplayName          = $_.DisplayName
                    DisplayVersion       = if ($_.PSObject.Properties['DisplayVersion']) { $_.DisplayVersion } else { '' }
                    KeyName              = $_.PSChildName
                    UninstallString      = if ($_.PSObject.Properties['UninstallString']) { $_.UninstallString } else { '' }
                    QuietUninstallString = if ($_.PSObject.Properties['QuietUninstallString']) { $_.QuietUninstallString } else { '' }
                }
            }
    }
    # The same product can appear under both registry views.
    $entries | Sort-Object DisplayName, KeyName -Unique
}

function Get-PluginInventory {
    <# Returns an ordered dictionary: group name -> list of installed plug-in objects. #>
    $installed = @(Get-InstalledVeeamPluginEntries)
    $inventory = [ordered]@{}
    foreach ($g in $Script:Catalogue) { $inventory[$g.Group] = New-Object System.Collections.Generic.List[object] }
    $inventory[$Script:OtherGroupName] = New-Object System.Collections.Generic.List[object]

    foreach ($entry in $installed) {
        $matched = $false
        foreach ($g in $Script:Catalogue) {
            foreach ($p in $g.Plugins) {
                if ($entry.DisplayName -match $p.Pattern) {
                    $inventory[$g.Group].Add([pscustomobject]@{
                        Group = $g.Group; Plugin = $p.Name; Entry = $entry
                    })
                    $matched = $true
                    break
                }
            }
            if ($matched) { break }
        }
        if (-not $matched) {
            $inventory[$Script:OtherGroupName].Add([pscustomobject]@{
                Group = $Script:OtherGroupName; Plugin = $entry.DisplayName; Entry = $entry
            })
        }
    }
    $inventory
}

function Format-PluginLine {
    param($Item)
    $version = if ($Item.Entry.DisplayVersion) { " (v$($Item.Entry.DisplayVersion))" } else { '' }
    "$($Item.Entry.DisplayName)$version"
}

# ---------------------------------------------------------------------------
# Veeam services
# ---------------------------------------------------------------------------
function Invoke-ServicePreparation {
    <# Asked once, before the first uninstall. #>
    if ($Script:ServicesHandled) { return }
    $Script:ServicesHandled = $true

    $consoles = @(Get-Process -Name 'Veeam.Backup.Shell' -ErrorAction SilentlyContinue)
    if ($consoles.Count -gt 0) {
        Write-Log 'The Veeam Backup & Replication console is open. Close it before continuing.' -Level WARN
        while (@(Get-Process -Name 'Veeam.Backup.Shell' -ErrorAction SilentlyContinue).Count -gt 0) {
            if (-not (Read-YesNo 'Have you closed the console and want to check again?')) {
                Write-Log 'Continuing with the console open (not recommended).' -Level WARN
                break
            }
        }
    }

    $running = @(Get-Service -Name 'Veeam*' -ErrorAction SilentlyContinue | Where-Object Status -eq 'Running')
    if ($running.Count -eq 0) { return }

    Write-Host ''
    Write-Host 'Running Veeam services:' -ForegroundColor Cyan
    $running | ForEach-Object { Write-Host "   $($_.DisplayName)" }
    Write-Host 'Make sure no backup or restore jobs are running before you stop them.' -ForegroundColor Yellow
    if (-not (Read-YesNo 'Stop these Veeam services before removing plug-ins? (recommended)')) {
        Write-Log 'User chose not to stop Veeam services.' -Level WARN
        return
    }

    if ($DryRun) {
        Write-Log '[DRY RUN] Would stop the Veeam services listed above.' -Level WARN
        return
    }

    foreach ($svc in $running) {
        try {
            Stop-Service -Name $svc.Name -Force -ErrorAction Stop
            $Script:StoppedServices += $svc.Name
            Write-Log "Stopped service $($svc.DisplayName)" -Quiet
        } catch {
            Write-Log "Could not stop $($svc.DisplayName): $($_.Exception.Message)" -Level WARN
        }
    }
    Write-Log "Stopped $($Script:StoppedServices.Count) Veeam service(s)." -Level OK
}

function Restore-Services {
    if ($Script:StoppedServices.Count -eq 0) { return }
    Write-Host ''
    if (-not (Read-YesNo 'Start the Veeam services that were stopped again?')) {
        Write-Log 'Veeam services were left stopped at the user''s request.' -Level WARN
        return
    }
    # Some services depend on others, so retry a few passes.
    $pending = @($Script:StoppedServices)
    for ($pass = 1; $pass -le 3 -and $pending.Count -gt 0; $pass++) {
        $still = @()
        foreach ($name in $pending) {
            $svc = Get-Service -Name $name -ErrorAction SilentlyContinue
            if (-not $svc) { continue }   # removed together with a plug-in
            if ($svc.Status -eq 'Running') { continue }
            try { Start-Service -Name $name -ErrorAction Stop; Write-Log "Started service $($svc.DisplayName)" -Quiet }
            catch { $still += $name }
        }
        $pending = $still
        if ($pending.Count -gt 0) { Start-Sleep -Seconds 5 }
    }
    if ($pending.Count -gt 0) {
        Write-Log "These services did not start: $($pending -join ', '). Start them manually." -Level WARN
    } else {
        Write-Log 'Veeam services started again.' -Level OK
    }
}

# ---------------------------------------------------------------------------
# Uninstall
# ---------------------------------------------------------------------------
function Get-MsiProductCode {
    param($Entry)
    $guid = '\{[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\}'
    # A GUID key name alone is not enough: setup bundles also use GUID keys
    # but are not MSI products, so trust the registered uninstall command.
    if ($Entry.UninstallString -match 'msiexec' -and $Entry.UninstallString -match "($guid)") { return $Matches[1] }
    if (-not $Entry.UninstallString -and $Entry.KeyName -match "^$guid$") { return $Entry.KeyName }
    return $null
}

function Split-CommandLine {
    param([string]$CommandLine)
    $CommandLine = $CommandLine.Trim()
    if ($CommandLine -match '^"([^"]+)"\s*(.*)$') { return @($Matches[1], (Repair-Arguments $Matches[2])) }
    if ($CommandLine -match '^(\S+\.exe)\s*(.*)$') { return @($Matches[1], (Repair-Arguments $Matches[2])) }
    return @($CommandLine, '')
}

function Repair-Arguments {
    <# A quoted path that ends in a backslash, such as "C:\Folder\", is read by
       Windows as an escaped quote, so the program gets C:\Folder" instead.
       Doubling that last backslash passes the path through as intended. #>
    param([string]$Arguments)
    if (-not $Arguments) { return '' }
    [regex]::Replace($Arguments, '(?<!\\)\\"(?=\s|$)', '\\"')
}

function Get-SilentUninstallCommand {
    <# Works out how to run a non-MSI uninstaller without prompts.
       Returns FilePath, Arguments and whether it is silent, or $null. #>
    param($Entry)

    if ($Entry.QuietUninstallString) {
        $parts = Split-CommandLine $Entry.QuietUninstallString
        return [pscustomobject]@{ FilePath = $parts[0]; Arguments = $parts[1]; Silent = $true }
    }
    if (-not $Entry.UninstallString) { return $null }

    $parts = Split-CommandLine $Entry.UninstallString
    $exe  = $parts[0]
    $arguments = $parts[1]
    if ($exe -match '(^|\\)unins\d+\.exe$') {
        # Inno Setup uninstaller.
        $arguments = ("$arguments /VERYSILENT /SUPPRESSMSGBOXES /NORESTART").Trim()
        return [pscustomobject]@{ FilePath = $exe; Arguments = $arguments; Silent = $true }
    }
    if ($exe -match '\\Package Cache\\' -or $arguments -match '(^|\s)[/-]uninstall\b') {
        # WiX Burn bundle (installed from the Package Cache).
        if ($arguments -notmatch '(^|\s)[/-]uninstall\b') { $arguments = "/uninstall $arguments" }
        $safeName = ($Entry.DisplayName -replace '[^A-Za-z0-9]+', '_').Trim('_')
        $log = Join-Path $Script:LogDir ("uninstall_{0}_{1}.log" -f $safeName, (Get-Date -Format 'yyyyMMdd_HHmmss'))
        $arguments = ("$arguments /quiet /norestart /log `"$log`"").Trim()
        return [pscustomobject]@{ FilePath = $exe; Arguments = $arguments; Silent = $true }
    }
    # Anything else, including Veeam.Uninstaller.exe (a window with no silent
    # switch, see Get-VeeamPluginPackages): run it as registered, with its prompts.
    return [pscustomobject]@{ FilePath = $exe; Arguments = $arguments; Silent = $false }
}

function Get-VeeamPluginPackages {
    <# Veeam 13 plug-ins register Veeam.Uninstaller.exe, which always opens a window.
       It reads a config.xml that lists the MSI packages of the plug-in by upgrade
       code, and removes those. This returns the same packages (Name, ProductCode) so
       msiexec can remove them silently. Returns nothing if they can't be worked out. #>
    param($Entry)
    if (-not $Entry.UninstallString) { return }
    $parts = Split-CommandLine $Entry.UninstallString
    if ($parts[0] -notmatch '(^|\\)Veeam\.Uninstaller\.exe$') { return }
    $config = Join-Path $parts[1].Trim('"', ' ', '\') 'config.xml'
    if (-not (Test-Path -LiteralPath $config)) { return }

    $xml = New-Object System.Xml.XmlDocument
    $xml.Load($config)
    $installer = New-Object -ComObject WindowsInstaller.Installer
    $type = $installer.GetType()
    $seen = @()
    foreach ($node in $xml.SelectNodes('//Product[@UpgradeCode]')) {
        # Shared packages are also used by other Veeam products.
        if ($node.GetAttribute('Shared') -eq 'true') { continue }
        $codes = $type.InvokeMember('RelatedProducts', 'GetProperty', $null, $installer, @($node.GetAttribute('UpgradeCode')))
        foreach ($code in $codes) {
            if ($seen -contains $code) { continue }
            $name = $type.InvokeMember('ProductInfo', 'GetProperty', $null, $installer, @($code, 'InstalledProductName'))
            if ($name -notmatch 'Plug-?in') { continue }
            $seen += $code
            [pscustomobject]@{ Name = $name; ProductCode = $code }
        }
    }
}

function Invoke-MsiUninstall {
    <# Removes one MSI package silently. Returns Status and Detail. #>
    param([string]$ProductCode, [string]$Name, [string]$Properties = '')
    $status = 'Failed'
    $detail = ''
    $safeName = ($Name -replace '[^A-Za-z0-9]+', '_').Trim('_')
    $msiLog = Join-Path $Script:LogDir ("msiexec_{0}_{1}.log" -f $safeName, (Get-Date -Format 'yyyyMMdd_HHmmss'))
    $msiArgs = "/x $ProductCode /qn /norestart$(if ($Properties) { " $Properties" }) /l*v `"$msiLog`""

    if ($DryRun) {
        Write-Log "[DRY RUN] Would run: msiexec.exe $msiArgs" -Level WARN
        $status = 'DryRun'
    } else {
        Write-Log "Running: msiexec.exe $msiArgs" -Quiet
        $proc = Start-Process -FilePath 'msiexec.exe' -ArgumentList $msiArgs -Wait -PassThru
        switch ($proc.ExitCode) {
            0       { $status = 'Removed' }
            1605    { $status = 'Removed'; $detail = 'was already uninstalled' }
            1641    { $status = 'Removed'; $detail = 'reboot started by installer'; $Script:RebootNeeded = $true }
            3010    { $status = 'Removed'; $detail = 'reboot required'; $Script:RebootNeeded = $true }
            default { $detail = "msiexec exit code $($proc.ExitCode), see $msiLog" }
        }
    }
    [pscustomobject]@{ Status = $status; Detail = $detail }
}

function Test-StillInstalled {
    param($Entry)
    foreach ($root in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
                      'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall') {
        try { if (Test-Path -LiteralPath (Join-Path $root $Entry.KeyName)) { return $true } } catch { }
    }
    return $false
}

function Wait-ForHandoffProcess {
    <# Veeam.Uninstaller.exe starts a helper process that does the work and exits
       with that helper's process ID. If the exit code is a running process, wait
       for it to finish (up to 30 minutes). #>
    param([int]$ProcessId, [datetime]$StartedAfter)
    if ($ProcessId -le 4) { return }
    $helper = Get-Process -Id $ProcessId -ErrorAction SilentlyContinue
    if (-not $helper) { return }
    # Only wait for a process that started after the uninstaller was launched,
    # so an ordinary error code that happens to match a process ID is ignored.
    $started = $null
    try { $started = $helper.StartTime } catch { }
    if ($started) {
        if ($started -lt $StartedAfter.AddSeconds(-1)) { return }
    } elseif ($helper.ProcessName -notmatch 'Veeam|unins|setup|msiexec') {
        return
    }
    Write-Log "Waiting for the uninstaller's helper process ($($helper.ProcessName), ID $ProcessId) to finish..."
    $deadline = (Get-Date).AddMinutes(30)
    while ((Get-Date) -lt $deadline -and (Get-Process -Id $ProcessId -ErrorAction SilentlyContinue)) {
        Start-Sleep -Seconds 2
    }
}

function Wait-ForRemoval {
    <# Some uninstallers hand the work to a background process and exit early,
       so give the plug-in time to disappear from Programs and Features. #>
    param($Entry, [int]$TimeoutSeconds = 300)
    if (-not (Test-StillInstalled -Entry $Entry)) { return $true }
    Write-Host "Waiting for the uninstall to finish (up to $([int]($TimeoutSeconds / 60)) minutes)" -NoNewline
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 5
        Write-Host '.' -NoNewline
        if (-not (Test-StillInstalled -Entry $Entry)) { Write-Host ' done.'; return $true }
    }
    Write-Host ' still installed.'
    return $false
}

function Uninstall-Plugin {
    param([Parameter(Mandatory)]$Item)

    $entry = $Item.Entry
    $label = Format-PluginLine $Item
    Invoke-ServicePreparation

    $productCode = Get-MsiProductCode $entry
    $status = 'Failed'
    $detail = ''

    try {
        if ($productCode) {
            $packages = @([pscustomobject]@{ Name = $entry.DisplayName; ProductCode = $productCode })
            $properties = ''
        } else {
            $packages = @(Get-VeeamPluginPackages -Entry $entry)
            # Same setting Veeam's uninstaller uses: don't let Windows close other
            # Veeam programs that have the plug-in's files open.
            $properties = 'MSIRESTARTMANAGERCONTROL=Disable'
        }

        if ($packages.Count -gt 0) {
            if (-not $DryRun) { Write-Log "Removing $label ..." }
            $details = @()
            foreach ($package in $packages) {
                $result = Invoke-MsiUninstall -ProductCode $package.ProductCode -Name $package.Name -Properties $properties
                $status = $result.Status
                if ($result.Detail) { $details += $result.Detail }
                if ($status -eq 'Failed') { break }
            }
            $detail = ($details | Select-Object -Unique) -join '; '
        } else {
            # Not an MSI: use the vendor's uninstaller, made silent where possible.
            $plan = Get-SilentUninstallCommand -Entry $entry
            if (-not $plan) {
                $detail = 'no uninstall command registered; remove it from Programs and Features'
            } elseif ($DryRun) {
                Write-Log "[DRY RUN] Would run: $($plan.FilePath) $($plan.Arguments)" -Level WARN
                $status = 'DryRun'
            } else {
                if ($plan.Silent) {
                    Write-Log "Removing $label ..."
                } else {
                    Write-Log "Removing $label with its own uninstaller. If a window opens, follow its prompts." -Level WARN
                }
                Write-Log "Running: $($plan.FilePath) $($plan.Arguments)" -Quiet
                $startArgs = @{ FilePath = $plan.FilePath; Wait = $true; PassThru = $true }
                if ($plan.Arguments) { $startArgs.ArgumentList = $plan.Arguments }
                $launched = Get-Date
                $proc = Start-Process @startArgs
                $code = $proc.ExitCode
                if ($code -notin 0, 1641, 3010) { Wait-ForHandoffProcess -ProcessId $code -StartedAfter $launched }

                # Programs and Features is the source of truth: some uninstallers
                # return odd exit codes (such as the ID of a helper process).
                if (Wait-ForRemoval -Entry $entry) {
                    $status = 'Removed'
                    if ($code -in 1641, 3010) { $detail = 'reboot required'; $Script:RebootNeeded = $true }
                } else {
                    $detail = "still listed in Programs and Features (uninstaller exit code $code)"
                }
            }
        }
    } catch {
        $status = 'Failed'
        $detail = $_.Exception.Message
    }

    if ($status -eq 'Removed' -and -not $DryRun -and -not (Wait-ForRemoval -Entry $entry)) {
        $status = 'Failed'
        $detail = 'uninstaller finished but the plug-in is still listed in Programs and Features'
    }

    $msg = "$label : $status" + $(if ($detail) { " ($detail)" } else { '' })
    $level = switch ($status) { 'Removed' { 'OK' } 'DryRun' { 'WARN' } 'Skipped' { 'WARN' } default { 'ERROR' } }
    Write-Log $msg -Level $level
    $Script:Results.Add([pscustomobject]@{ Group = $Item.Group; Plugin = $entry.DisplayName; Version = $entry.DisplayVersion; Status = $status; Detail = $detail })

    return ($status -in 'Removed', 'DryRun')
}

# ---------------------------------------------------------------------------
# Menus
# ---------------------------------------------------------------------------
function Show-GroupMenu {
    <# Returns the chosen group name, or $null to quit. #>
    param([Parameter(Mandatory)]$Inventory)

    $groups = @($Inventory.Keys | Where-Object { $Inventory[$_].Count -gt 0 })
    if ($groups.Count -eq 0) { return $null }

    Write-Header 'Veeam plug-in groups installed on this server'
    for ($i = 0; $i -lt $groups.Count; $i++) {
        $n = $Inventory[$groups[$i]].Count
        Write-Host ('  {0}. {1}  ({2} installed)' -f ($i + 1), $groups[$i], $n)
    }
    $empty = @($Inventory.Keys | Where-Object { $Inventory[$_].Count -eq 0 -and $_ -ne $Script:OtherGroupName })
    if ($empty.Count -gt 0) {
        Write-Host ''
        Write-Host '  Nothing installed (or nothing left) in: ' -NoNewline -ForegroundColor DarkGray
        Write-Host ($empty -join ', ') -ForegroundColor DarkGray
    }
    Write-Host '  Q. Quit'

    while ($true) {
        $choice = (Read-Host 'Select a group').Trim()
        if ($choice -match '^(q|quit)$') { return $null }
        $num = 0
        if ([int]::TryParse($choice, [ref]$num) -and $num -ge 1 -and $num -le $groups.Count) {
            return $groups[$num - 1]
        }
        Write-Host "Enter a number from 1 to $($groups.Count), or Q." -ForegroundColor Yellow
    }
}

function Show-PluginPicker {
    <# Returns the plug-ins chosen from the list, or an empty array to go back. #>
    param([Parameter(Mandatory)][string]$GroupName, [Parameter(Mandatory)]$Items)

    Write-Header "Choose plug-ins to remove: $GroupName"
    for ($i = 0; $i -lt $Items.Count; $i++) {
        Write-Host ('  {0}. {1}' -f ($i + 1), (Format-PluginLine $Items[$i]))
    }
    Write-Host '  B. Back'

    while ($true) {
        $choice = (Read-Host 'Enter the number(s) to remove, separated by commas (e.g. 1,3)').Trim()
        if ($choice -match '^(b|back)$') { return @() }
        $picked = @()
        $ok = $true
        foreach ($token in ($choice -split '[,\s]+' | Where-Object { $_ })) {
            $num = 0
            if ([int]::TryParse($token, [ref]$num) -and $num -ge 1 -and $num -le $Items.Count) {
                if ($picked -notcontains $Items[$num - 1]) { $picked += $Items[$num - 1] }
            } else { $ok = $false }
        }
        if ($ok -and $picked.Count -gt 0) { return $picked }
        Write-Host "Enter numbers from 1 to $($Items.Count), or B." -ForegroundColor Yellow
    }
}

function Invoke-GroupRemoval {
    <# Handles one group. Returns when the user is done with it. #>
    param([Parameter(Mandatory)][string]$GroupName, [Parameter(Mandatory)]$Inventory)

    $items = $Inventory[$GroupName]
    Write-Header $GroupName
    Write-Host 'Installed plug-ins in this group:'
    $items | ForEach-Object { Write-Host "   - $(Format-PluginLine $_)" }
    Write-Host ''
    if ($GroupName -eq $Script:KeepGroupName) {
        Write-Host 'WARNING: these belong to Veeam Backup & Replication itself. Removing them can break' -ForegroundColor Red
        Write-Host 'updates or other plug-ins. Answer N, then B, to leave them alone.' -ForegroundColor Red
        Write-Host ''
    }

    if (Read-YesNo "Remove ALL $($items.Count) plug-in(s) in '$GroupName'?") {
        foreach ($item in $items.ToArray()) {
            if (Uninstall-Plugin $item) { [void]$items.Remove($item) }
        }
        if ($items.Count -gt 0) {
            Write-Log "$($items.Count) plug-in(s) in '$GroupName' were not removed. See the summary at the end." -Level WARN
        }
        return
    }

    # Pick individual plug-ins.
    while ($items.Count -gt 0) {
        $picked = @(Show-PluginPicker -GroupName $GroupName -Items $items.ToArray())
        if ($picked.Count -eq 0) { return }

        Write-Host ''
        Write-Host 'You selected:'
        $picked | ForEach-Object { Write-Host "   - $(Format-PluginLine $_)" }
        if (Read-YesNo 'Remove the selected plug-in(s)?') {
            foreach ($item in $picked) {
                if (Uninstall-Plugin $item) { [void]$items.Remove($item) }
            }
        }

        if ($items.Count -eq 0) {
            Write-Log "No plug-ins left in '$GroupName'." -Level OK
            return
        }
        Write-Host ''
        if (-not (Read-YesNo "Are there other plug-ins in '$GroupName' to remove?")) { return }
    }
}

function Show-Summary {
    Write-Header 'Summary'
    if ($Script:Results.Count -eq 0) {
        Write-Host 'Nothing was removed.'
    } else {
        $Script:Results | Select-Object Group, Plugin, Version, Status, Detail | Format-Table -AutoSize | Out-String -Width 250 | Write-Host
        $Script:Results | ForEach-Object { Write-Log ("SUMMARY | {0} | {1} | {2} | {3} | {4}" -f $_.Group, $_.Plugin, $_.Version, $_.Status, $_.Detail) -Quiet }
    }
    if ($Script:RebootNeeded) {
        Write-Log 'A reboot is required to finish removing one or more plug-ins.' -Level WARN
    }
    if ($Script:LogFile) { Write-Host "Log file: $Script:LogFile" -ForegroundColor Cyan }
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
function Test-IsAdministrator {
    $principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Open-LogFile {
    <# Keeps one handle open for the whole run (other programs may still read it),
       so antivirus or indexing briefly opening the file cannot block each write.
       Retries a few times, then carries on without a log rather than stopping. #>
    for ($attempt = 1; $attempt -le 5; $attempt++) {
        try {
            $stream = [System.IO.File]::Open($Script:LogFile, [System.IO.FileMode]::Append,
                [System.IO.FileAccess]::Write, [System.IO.FileShare]::ReadWrite)
            $Script:LogWriter = New-Object System.IO.StreamWriter($stream, (New-Object System.Text.UTF8Encoding($false)))
            $Script:LogWriter.AutoFlush = $true
            return
        } catch {
            Start-Sleep -Milliseconds 500
        }
    }
    Write-Host "Could not open the log file $Script:LogFile; continuing without a log." -ForegroundColor Yellow
    $Script:LogFile = $null
}

function Close-LogFile {
    if ($Script:LogWriter) {
        try { $Script:LogWriter.Dispose() } catch { }
        $Script:LogWriter = $null
    }
}

function Start-VeeamPluginRemoval {
    if (-not $DryRun -and -not (Test-IsAdministrator)) {
        Write-Host 'Run this script from an elevated PowerShell session (Run as Administrator), or use -DryRun.' -ForegroundColor Red
        exit 1
    }

    $Script:LogDir = if ($LogDirectory) { $LogDirectory } else { Join-Path $PSScriptRoot 'Logs' }
    New-Item -ItemType Directory -Path $Script:LogDir -Force | Out-Null
    $Script:LogFile = Join-Path $Script:LogDir ("Remove-VeeamPlugins_{0}.log" -f (Get-Date -Format 'yyyyMMdd_HHmmss'))
    Open-LogFile

    Write-Header 'Veeam plug-in removal'
    if ($DryRun) { Write-Log 'DRY RUN: nothing will be uninstalled and no services will be stopped.' -Level WARN }
    Write-Log "Started on $env:COMPUTERNAME by $env:USERDOMAIN\$env:USERNAME" -Quiet

    $inventory = Get-PluginInventory
    foreach ($g in $inventory.Keys) {
        foreach ($item in $inventory[$g]) { Write-Log "Found: [$g] $(Format-PluginLine $item) key=$($item.Entry.KeyName)" -Quiet }
    }

    try {
        while ($true) {
            $group = Show-GroupMenu -Inventory $inventory
            if (-not $group) {
                if (@($inventory.Keys | Where-Object { $inventory[$_].Count -gt 0 }).Count -eq 0) {
                    Write-Log 'No Veeam plug-ins are installed on this server (or none are left).' -Level OK
                }
                break
            }

            Invoke-GroupRemoval -GroupName $group -Inventory $inventory

            $remaining = @($inventory.Keys | Where-Object { $inventory[$_].Count -gt 0 })
            if ($remaining.Count -eq 0) {
                Write-Log 'All Veeam plug-ins found on this server have been handled.' -Level OK
                break
            }
            Write-Host ''
            Write-Host 'Plug-ins still installed:' -ForegroundColor Cyan
            foreach ($g in $remaining) { Write-Host "   $g  ($($inventory[$g].Count))" }
            if (-not (Read-YesNo 'Do you want to remove any other plug-ins?')) { break }
        }
    } finally {
        Restore-Services
        Show-Summary
        Close-LogFile
    }
}

# Run unless the script is being dot-sourced (used for testing).
if ($MyInvocation.InvocationName -ne '.') {
    Start-VeeamPluginRemoval
}
