<#
.SYNOPSIS
    Build the lab Hyper-V failover cluster from cluster.psd1: check both hosts have Hyper-V and
    Failover Clustering, validate them, create the cluster, add a file share witness, and make the
    listed VMs highly available, so they restart on the other host if one host fails.
    Run from a management server with the Failover Clustering and Server Manager tools (RSAT).
    Anything that already exists is left alone, so it is safe to run again.

.EXAMPLE
    ./New-LabCluster.ps1 -WhatIf
    Shows what would change, without changing anything.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string] $ConfigPath = (Join-Path -Path $PSScriptRoot -ChildPath 'cluster.psd1')
)

$config = Import-PowerShellDataFile -Path $ConfigPath
$name = $config.Name
$nodes = $config.Nodes -join ', '

# 1. Both hosts need Hyper-V and Failover Clustering. Installing them restarts a host, so this only checks
foreach ($node in $config.Nodes) {
    $missing = @(Get-WindowsFeature -ComputerName $node -Name 'Hyper-V', 'Failover-Clustering' | Where-Object { -not $_.Installed })
    if ($missing) {
        throw "$node is missing $($missing.Name -join ', '). Install with: Install-WindowsFeature -ComputerName $node -Name Hyper-V, Failover-Clustering -IncludeManagementTools -Restart"
    }
}
Write-Output "checked   Hyper-V and Failover Clustering on $nodes"

# 2. Validate the hosts, then create the cluster. Validation runs only before the cluster exists,
#    leaves out the storage tests, and any error stops the script before anything is built
$clusterExists = [bool](Get-Cluster -Name $name -ErrorAction SilentlyContinue)
if ($clusterExists) {
    Write-Output "unchanged cluster $name"
}
else {
    Test-Cluster -Node $config.Nodes -Include 'Inventory', 'Network', 'System Configuration' -ErrorAction Stop | Out-Null
    Write-Output "validated $nodes"
    if ($PSCmdlet.ShouldProcess($name, "Create cluster on $nodes")) {
        New-Cluster -Name $name -Node $config.Nodes -StaticAddress $config.StaticAddress -NoStorage | Out-Null
        Write-Output "created   cluster $name at $($config.StaticAddress)"
        $clusterExists = $true
    }
}

# 3. A file share witness gives a third vote, so the cluster keeps running while one of the two hosts is down
$hasWitness = $clusterExists -and [bool](Get-ClusterResource -Cluster $name | Where-Object { $_.ResourceType.Name -eq 'File Share Witness' })
if ($hasWitness) {
    Write-Output 'unchanged file share witness'
}
elseif ($PSCmdlet.ShouldProcess($name, "Use file share witness $($config.Witness)")) {
    Set-ClusterQuorum -Cluster $name -FileShareWitness $config.Witness | Out-Null
    Write-Output "set       file share witness $($config.Witness)"
}

# 4. Make each VM a cluster role, so it fails over to the other host
$roles = @()
if ($clusterExists) {
    $roles = @(Get-ClusterGroup -Cluster $name | ForEach-Object { $_.Name })
}
foreach ($vm in $config.VMs) {
    if ($roles -contains $vm) {
        Write-Output "unchanged VM $vm"
    }
    elseif ($PSCmdlet.ShouldProcess($vm, "Make highly available on $name")) {
        Add-ClusterVirtualMachineRole -Cluster $name -VMName $vm | Out-Null
        Write-Output "added     VM $vm"
    }
}