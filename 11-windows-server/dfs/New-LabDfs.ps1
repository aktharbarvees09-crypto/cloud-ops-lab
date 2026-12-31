#Requires -Version 7.0
<#
.SYNOPSIS
    Build the lab DFS namespace: one share per department that only its own group can change,
    and one namespace (\\server\Lab or \\domain\Lab) with a folder pointing at each share.
    Needs the DFS Namespaces role and tools: Install-WindowsFeature FS-DFS-Namespace, RSAT-DFS-Mgmt-Con
    Anything that already exists is left alone, so it is safe to run again.

.EXAMPLE
    ./New-LabDfs.ps1 -WhatIf
    Domain namespace \\<your domain>\Lab: shows what would change, without changing anything.

.EXAMPLE
    ./New-LabDfs.ps1 -Type Standalone
    Namespace on this server only: \\<this server>\Lab
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [ValidateSet('Standalone', 'DomainV2')]
    [string] $Type = 'DomainV2',

    # The path users open. Default: \\<this server>\Lab (Standalone) or \\<domain>\Lab (DomainV2)
    [string] $Namespace,

    # Where the department groups live: the domain, or this computer on a server outside a domain
    [string] $GroupDomain = $env:USERDOMAIN,

    [string] $ConfigPath = (Join-Path -Path $PSScriptRoot -ChildPath 'namespace.psd1')
)

if (-not (Get-Module -ListAvailable -SkipEditionCheck -Name DFSN)) {
    throw 'The DFSN module is missing: Install-WindowsFeature FS-DFS-Namespace, RSAT-DFS-Mgmt-Con'
}

$config = Import-PowerShellDataFile -Path $ConfigPath
$server = $env:COMPUTERNAME
if (-not $Namespace) {
    $prefix = if ($Type -eq 'Standalone') { $server } else { $env:USERDNSDOMAIN }
    $Namespace = "\\$prefix\$($config.Name)"
}

# 1. Shares: one per department, plus the share that holds the namespace itself
$shares = @($config.Folders | ForEach-Object { @{ Name = $_.Name; Change = "$GroupDomain\$($_.Group)" } })
$shares += @{ Name = $config.Name; Change = $null }
foreach ($s in $shares) {
    $path = Join-Path -Path $config.ShareRoot -ChildPath $s.Name
    if (Get-SmbShare -Name $s.Name -ErrorAction SilentlyContinue) {
        Write-Output "unchanged share $($s.Name)"
        continue
    }
    if ($PSCmdlet.ShouldProcess("\\$server\$($s.Name) on $path", 'Create share')) {
        New-Item -Path $path -ItemType Directory -Force | Out-Null
        # Administrators manage every share. A department share can be changed only by its group;
        # the namespace share is read-only for everyone, so people can open \\...\Lab and see the folders
        $access = @{ FullAccess = 'BUILTIN\Administrators' }
        if ($s.Change) { $access.ChangeAccess = $s.Change } else { $access.ReadAccess = 'Everyone' }
        New-SmbShare -Name $s.Name -Path $path @access | Out-Null
        Write-Output "created   share $($s.Name)"
    }
}

# 2. The namespace
if (Get-DfsnRoot -Path $Namespace -ErrorAction SilentlyContinue) {
    Write-Output "unchanged namespace $Namespace"
}
elseif ($PSCmdlet.ShouldProcess($Namespace, "Create $Type namespace")) {
    New-DfsnRoot -Path $Namespace -TargetPath "\\$server\$($config.Name)" -Type $Type | Out-Null
    Write-Output "created   namespace $Namespace"
}

# 3. One namespace folder per department, pointing at its share
foreach ($f in $config.Folders) {
    $folder = "$Namespace\$($f.Name)"
    $target = "\\$server\$($f.Name)"
    if (Get-DfsnFolder -Path $folder -ErrorAction SilentlyContinue) {
        Write-Output "unchanged folder $folder"
    }
    elseif ($PSCmdlet.ShouldProcess("$folder -> $target", 'Create namespace folder')) {
        New-DfsnFolder -Path $folder -TargetPath $target | Out-Null
        Write-Output "created   folder $folder -> $target"
    }
}