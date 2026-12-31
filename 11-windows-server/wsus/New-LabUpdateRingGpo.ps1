<#
.SYNOPSIS
    Create one GPO per update ring (LAB-Updates-Pilot, LAB-Updates-Production). Each GPO points
    servers at the WSUS server, puts them in their ring's WSUS group and sets when they install.
    Each GPO is then linked to its ring's department OUs under OU=Lab.
    Run on a domain-joined machine with the Group Policy Management tools (GPMC / RSAT).
    Settings and links that already match are left alone, so it is safe to run again.

.EXAMPLE
    ./New-LabUpdateRingGpo.ps1 -WsusUrl 'http://wsus01.lab.local:8530' -DomainDN 'DC=lab,DC=local' -WhatIf
    Shows what would change, without changing anything.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [string] $WsusUrl,

    [Parameter(Mandatory)]
    [string] $DomainDN,

    [string] $ConfigPath = (Join-Path -Path $PSScriptRoot -ChildPath 'rings.psd1')
)

if (-not (Get-Command -Name New-GPO -ErrorAction SilentlyContinue)) {
    throw 'The GroupPolicy module is missing: install the Group Policy Management tools (GPMC / RSAT).'
}

$config = Import-PowerShellDataFile -Path $ConfigPath
$wu = 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
$au = "$wu\AU"

foreach ($ring in $config.Rings) {
    $gpoName = "LAB-Updates-$($ring.Name)"

    # 1. The ring's GPO
    $gpoExists = [bool](Get-GPO -Name $gpoName -ErrorAction SilentlyContinue)
    if (-not $gpoExists -and $PSCmdlet.ShouldProcess($gpoName, 'Create GPO')) {
        New-GPO -Name $gpoName -Comment "Windows Update ring $($ring.Name), managed by New-LabUpdateRingGpo.ps1" | Out-Null
        Write-Output "created   GPO $gpoName"
        $gpoExists = $true
    }

    # 2. Its Windows Update settings. AUOptions 4 = download automatically and install on the schedule
    $settings = @(
        @{ Key = $wu; Name = 'WUServer'; Type = 'String'; Value = $WsusUrl }
        @{ Key = $wu; Name = 'WUStatusServer'; Type = 'String'; Value = $WsusUrl }
        @{ Key = $wu; Name = 'TargetGroupEnabled'; Type = 'DWord'; Value = 1 }
        @{ Key = $wu; Name = 'TargetGroup'; Type = 'String'; Value = $ring.Name }
        @{ Key = $au; Name = 'UseWUServer'; Type = 'DWord'; Value = 1 }
        @{ Key = $au; Name = 'AUOptions'; Type = 'DWord'; Value = 4 }
        @{ Key = $au; Name = 'ScheduledInstallDay'; Type = 'DWord'; Value = $ring.InstallDay }
        @{ Key = $au; Name = 'ScheduledInstallTime'; Type = 'DWord'; Value = $ring.InstallHour }
        @{ Key = $au; Name = 'NoAutoRebootWithLoggedOnUsers'; Type = 'DWord'; Value = 1 }
    )
    foreach ($s in $settings) {
        $current = $null
        if ($gpoExists) {
            $current = (Get-GPRegistryValue -Name $gpoName -Key $s.Key -ValueName $s.Name -ErrorAction SilentlyContinue).Value
        }
        if ($current -eq $s.Value) {
            Write-Output "unchanged $gpoName $($s.Name)"
            continue
        }
        if ($PSCmdlet.ShouldProcess("$gpoName : $($s.Key)\$($s.Name)", "Set to $($s.Value)")) {
            Set-GPRegistryValue -Name $gpoName -Key $s.Key -ValueName $s.Name -Type $s.Type -Value $s.Value | Out-Null
            Write-Output "set       $gpoName $($s.Name) = $($s.Value)"
        }
    }

    # 3. Link it to each of the ring's department OUs
    foreach ($ou in $ring.OUs) {
        $target = "OU=$ou,OU=Lab,$DomainDN"
        $linked = (Get-GPInheritance -Target $target).GpoLinks.DisplayName -contains $gpoName
        if ($linked) {
            Write-Output "unchanged link $gpoName to $target"
        }
        elseif ($PSCmdlet.ShouldProcess($target, "Link GPO $gpoName")) {
            New-GPLink -Name $gpoName -Target $target -LinkEnabled Yes | Out-Null
            Write-Output "linked    $gpoName to $target"
        }
    }
}