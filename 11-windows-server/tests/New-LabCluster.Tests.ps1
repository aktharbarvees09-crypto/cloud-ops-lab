# Pester tests for hyperv/New-LabCluster.ps1. The cluster and Server Manager commands are replaced by mocks,
# because GitHub's Windows servers are virtual machines that cannot run Hyper-V themselves.
BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..' 'hyperv' 'New-LabCluster.ps1'

    # Empty stand-ins for the commands the script uses, so Pester has something to mock
    function Get-WindowsFeature { param($ComputerName, $Name) }
    function Get-Cluster { [CmdletBinding()] param($Name) }
    function Test-Cluster { [CmdletBinding()] param($Node, $Include) }
    function New-Cluster { param($Name, $Node, $StaticAddress, [switch] $NoStorage) }
    function Get-ClusterResource { param($Cluster) }
    function Set-ClusterQuorum { param($Cluster, $FileShareWitness) }
    function Get-ClusterGroup { param($Cluster) }
    function Add-ClusterVirtualMachineRole { param($Cluster, $VMName) }
}

Describe 'New-LabCluster on two new hosts' {
    BeforeEach {
        Mock Get-WindowsFeature { $Name | ForEach-Object { [pscustomobject]@{ Name = $_; Installed = $true } } }
        Mock Get-Cluster { }
        Mock Test-Cluster { }
        Mock New-Cluster { }
        Mock Get-ClusterResource { }
        Mock Set-ClusterQuorum { }
        Mock Get-ClusterGroup { }
        Mock Add-ClusterVirtualMachineRole { }
    }

    It 'validates both hosts, then creates the cluster with its address and no shared storage' {
        & $scriptPath | Out-Null
        Should -Invoke Test-Cluster -Times 1 -Exactly -ParameterFilter { ($Node -join ',') -eq 'HV01,HV02' -and $Include -notcontains 'Storage' }
        Should -Invoke New-Cluster -Times 1 -Exactly -ParameterFilter {
            $Name -eq 'LAB-HVC01' -and $StaticAddress -eq '10.0.10.50' -and $NoStorage
        }
    }

    It 'adds the file share witness' {
        & $scriptPath | Out-Null
        Should -Invoke Set-ClusterQuorum -Times 1 -Exactly -ParameterFilter { $FileShareWitness -eq '\\fs01.lab.local\ClusterWitness$' }
    }

    It 'makes the 3 VMs highly available' {
        & $scriptPath | Out-Null
        Should -Invoke Add-ClusterVirtualMachineRole -Times 3 -Exactly
        Should -Invoke Add-ClusterVirtualMachineRole -Times 1 -Exactly -ParameterFilter { $VMName -eq 'APP01' -and $Cluster -eq 'LAB-HVC01' }
    }

    It 'changes nothing with -WhatIf' {
        & $scriptPath -WhatIf | Out-Null
        Should -Invoke New-Cluster -Times 0
        Should -Invoke Set-ClusterQuorum -Times 0
        Should -Invoke Add-ClusterVirtualMachineRole -Times 0
    }

    It 'stops before building anything if validation fails' {
        Mock Test-Cluster { throw 'Cluster validation failed' }
        { & $scriptPath } | Should -Throw '*validation failed*'
        Should -Invoke New-Cluster -Times 0
        Should -Invoke Set-ClusterQuorum -Times 0
    }

    It 'stops if a host is missing Hyper-V, and says how to install it' {
        Mock Get-WindowsFeature {
            $Name | ForEach-Object { [pscustomobject]@{ Name = $_; Installed = -not ($ComputerName -eq 'HV02' -and $_ -eq 'Hyper-V') } }
        }
        { & $scriptPath } | Should -Throw '*HV02 is missing Hyper-V*Install-WindowsFeature*'
        Should -Invoke Test-Cluster -Times 0
        Should -Invoke New-Cluster -Times 0
    }
}

Describe 'New-LabCluster when the cluster is already built' {
    BeforeEach {
        Mock Get-WindowsFeature { $Name | ForEach-Object { [pscustomobject]@{ Name = $_; Installed = $true } } }
        Mock Get-Cluster { [pscustomobject]@{ Name = 'LAB-HVC01' } }
        Mock Test-Cluster { }
        Mock New-Cluster { }
        Mock Get-ClusterResource {
            [pscustomobject]@{ Name = 'File Share Witness'; ResourceType = [pscustomobject]@{ Name = 'File Share Witness' } }
        }
        Mock Set-ClusterQuorum { }
        Mock Get-ClusterGroup { 'Cluster Group', 'APP01', 'FS02', 'WSUS01' | ForEach-Object { [pscustomobject]@{ Name = $_ } } }
        Mock Add-ClusterVirtualMachineRole { }
    }

    It 'changes nothing, and does not validate a running cluster again' {
        & $scriptPath | Out-Null
        Should -Invoke Test-Cluster -Times 0
        Should -Invoke New-Cluster -Times 0
        Should -Invoke Set-ClusterQuorum -Times 0
        Should -Invoke Add-ClusterVirtualMachineRole -Times 0
    }
}