#Requires -Version 5.1
<#
.SYNOPSIS
    Set up this WSUS server for the lab update rings: one computer group per ring,
    computers choose their own group (client-side targeting, set by Group Policy),
    English updates only, and one automatic sync with Microsoft Update each night.
    Run in Windows PowerShell 5.1 on the WSUS server: the WSUS API needs the .NET Framework.
    Settings that already match are left alone, so it is safe to run again.

.EXAMPLE
    powershell -File .\Set-LabWsus.ps1 -WhatIf
    Shows what would change, without changing anything.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string] $ConfigPath = (Join-Path -Path $PSScriptRoot -ChildPath 'rings.psd1')
)

$config = Import-PowerShellDataFile -Path $ConfigPath
$wsus = Get-WsusServer

# 1. One computer group per ring
$existing = @($wsus.GetComputerTargetGroups() | ForEach-Object { $_.Name })
foreach ($ring in $config.Rings) {
    if ($existing -contains $ring.Name) {
        Write-Output "unchanged group $($ring.Name)"
    }
    elseif ($PSCmdlet.ShouldProcess($ring.Name, 'Create computer group')) {
        $wsus.CreateComputerTargetGroup($ring.Name) | Out-Null
        Write-Output "created   group $($ring.Name)"
    }
}

# 2. Computers put themselves in their ring's group, from the TargetGroup Group Policy setting
$cfg = $wsus.GetConfiguration()
if ($cfg.TargetingMode -eq 'Client') {
    Write-Output 'unchanged client-side targeting'
}
elseif ($PSCmdlet.ShouldProcess('WSUS configuration', 'Use client-side targeting')) {
    $cfg.TargetingMode = 'Client'
    $cfg.Save()
    Write-Output 'set       client-side targeting'
}

# 3. Only the update languages we need, so the server does not download every language
$wanted = ($config.Languages | Sort-Object) -join ','
$current = (@($cfg.GetEnabledUpdateLanguages()) | Sort-Object) -join ','
if (-not $cfg.AllUpdateLanguagesEnabled -and $current -eq $wanted) {
    Write-Output "unchanged languages $wanted"
}
elseif ($PSCmdlet.ShouldProcess('WSUS configuration', "Update languages: $wanted")) {
    $languages = New-Object -TypeName System.Collections.Specialized.StringCollection
    $languages.AddRange([string[]] $config.Languages)
    $cfg.AllUpdateLanguagesEnabled = $false
    $cfg.SetEnabledUpdateLanguages($languages)
    $cfg.Save()
    Write-Output "set       languages $wanted"
}

# 4. Sync with Microsoft Update automatically, once a day at 01:00 UTC
$sub = $wsus.GetSubscription()
if ($sub.SynchronizeAutomatically -and $sub.NumberOfSynchronizationsPerDay -eq 1) {
    Write-Output 'unchanged nightly sync'
}
elseif ($PSCmdlet.ShouldProcess('WSUS subscription', 'Sync automatically once a day at 01:00 UTC')) {
    $sub.SynchronizeAutomatically = $true
    $sub.SynchronizeAutomaticallyTimeOfDay = New-TimeSpan -Hours 1
    $sub.NumberOfSynchronizationsPerDay = 1
    $sub.Save()
    Write-Output 'set       nightly sync'
}