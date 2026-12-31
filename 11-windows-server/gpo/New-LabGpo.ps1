<#
.SYNOPSIS
    Put the lab security baseline into a domain GPO and link it to an OU.
    Run on a domain-joined machine with the Group Policy Management tools (GPMC / RSAT).
    Settings that already match are left alone, so it is safe to run again.

.EXAMPLE
    ./New-LabGpo.ps1 -TargetOU 'OU=Lab,DC=lab,DC=local' -WhatIf
    Shows what would change, without changing anything.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [string] $TargetOU,

    [string] $BaselinePath = (Join-Path -Path $PSScriptRoot -ChildPath 'baseline.psd1')
)

if (-not (Get-Command -Name New-GPO -ErrorAction SilentlyContinue)) {
    throw 'The GroupPolicy module is missing: install the Group Policy Management tools (GPMC / RSAT).'
}

$baseline = Import-PowerShellDataFile -Path $BaselinePath
$gpoName = $baseline.Name

# 1. The GPO itself
$gpoExists = [bool](Get-GPO -Name $gpoName -ErrorAction SilentlyContinue)
if (-not $gpoExists -and $PSCmdlet.ShouldProcess($gpoName, 'Create GPO')) {
    New-GPO -Name $gpoName -Comment 'Lab server security baseline, managed by New-LabGpo.ps1' | Out-Null
    Write-Output "created   GPO $gpoName"
    $gpoExists = $true
}

# 2. Its settings. Group Policy names registry keys HKLM\..., without the colon PowerShell uses
foreach ($s in $baseline.Settings) {
    $key = $s.Key -replace '^HKLM:\\', 'HKLM\'
    $current = $null
    if ($gpoExists) {
        $current = (Get-GPRegistryValue -Name $gpoName -Key $key -ValueName $s.Name -ErrorAction SilentlyContinue).Value
    }
    if ($current -eq $s.Value) {
        Write-Output "unchanged $($s.Id)"
        continue
    }
    if ($PSCmdlet.ShouldProcess("$gpoName : $key\$($s.Name)", "Set to $($s.Value)")) {
        Set-GPRegistryValue -Name $gpoName -Key $key -ValueName $s.Name -Type DWord -Value $s.Value | Out-Null
        Write-Output "set       $($s.Id) = $($s.Value)"
    }
}

# 3. The link to the OU
$linked = (Get-GPInheritance -Target $TargetOU).GpoLinks.DisplayName -contains $gpoName
if ($linked) {
    Write-Output "unchanged link to $TargetOU"
}
elseif ($PSCmdlet.ShouldProcess($TargetOU, "Link GPO $gpoName")) {
    New-GPLink -Name $gpoName -Target $TargetOU -LinkEnabled Yes | Out-Null
    Write-Output "linked    $gpoName to $TargetOU"
}