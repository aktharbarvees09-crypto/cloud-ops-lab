<#
.SYNOPSIS
    Apply the lab baseline to this machine's registry.
    Settings that already match are left alone, so it is safe to run again.

.EXAMPLE
    ./Set-LabBaseline.ps1 -WhatIf
    Shows what would change, without changing anything.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string] $BaselinePath = (Join-Path -Path $PSScriptRoot -ChildPath 'baseline.psd1')
)

$baseline = Import-PowerShellDataFile -Path $BaselinePath
foreach ($s in $baseline.Settings) {
    $actual = (Get-ItemProperty -Path $s.Key -Name $s.Name -ErrorAction SilentlyContinue).($s.Name)
    if ($actual -eq $s.Value) {
        Write-Output "unchanged $($s.Id)"
        continue
    }
    if ($PSCmdlet.ShouldProcess("$($s.Key)\$($s.Name)", "Set to $($s.Value)")) {
        if (-not (Test-Path -Path $s.Key)) {
            New-Item -Path $s.Key -Force | Out-Null
        }
        New-ItemProperty -Path $s.Key -Name $s.Name -Value $s.Value -PropertyType DWord -Force | Out-Null
        Write-Output "set       $($s.Id) = $($s.Value)"
    }
}