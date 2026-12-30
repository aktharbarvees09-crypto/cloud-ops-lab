<#
.SYNOPSIS
    Check this machine against the lab baseline.
    Exit code 0 if every setting matches, 1 if any does not.
#>
[CmdletBinding()]
param(
    [string] $BaselinePath = (Join-Path -Path $PSScriptRoot -ChildPath 'baseline.psd1')
)

$baseline = Import-PowerShellDataFile -Path $BaselinePath
$failed = 0
foreach ($s in $baseline.Settings) {
    $actual = (Get-ItemProperty -Path $s.Key -Name $s.Name -ErrorAction SilentlyContinue).($s.Name)
    if ($actual -eq $s.Value) {
        Write-Output "OK   $($s.Id): $($s.Description)"
    }
    else {
        Write-Output "FAIL $($s.Id): $($s.Description) (found '$actual', want '$($s.Value)')"
        $failed++
    }
}
Write-Output "$failed of $($baseline.Settings.Count) setting(s) not compliant"
exit [int]($failed -gt 0)