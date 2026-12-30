<#
.SYNOPSIS
    Create OUs, groups and users in Active Directory from a CSV file.
    Leavers are disabled and moved to the Leavers OU, never deleted.

.EXAMPLE
    ./Sync-LabUsers.ps1 -CsvPath ./users.csv -DomainDN 'DC=lab,DC=local' -WhatIf
    Shows what would change, without changing anything.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)] [string] $CsvPath,
    [Parameter(Mandatory)] [string] $DomainDN,
    [string] $UpnSuffix = 'lab.local'
)

$users = Import-Csv -Path $CsvPath
$baseOU = "OU=Lab,$DomainDN"

function Get-RandomPassword {
    # A random 16-character first password, built straight into a SecureString (never printed)
    $chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789!#%+=?'
    $secure = [System.Security.SecureString]::new()
    foreach ($i in 1..16) {
        $secure.AppendChar($chars[[System.Security.Cryptography.RandomNumberGenerator]::GetInt32($chars.Length)])
    }
    return $secure
}

# 1. The Lab OU, one OU and one group per department, and a Leavers OU
if (-not (Get-ADOrganizationalUnit -Filter "DistinguishedName -eq '$baseOU'")) {
    if ($PSCmdlet.ShouldProcess($baseOU, 'Create OU')) {
        New-ADOrganizationalUnit -Name 'Lab' -Path $DomainDN
        Write-Output "Created OU Lab"
    }
}
$departments = $users.Department | Sort-Object -Unique
foreach ($ou in @($departments) + 'Leavers') {
    $ouDN = "OU=$ou,$baseOU"
    if (-not (Get-ADOrganizationalUnit -Filter "DistinguishedName -eq '$ouDN'")) {
        if ($PSCmdlet.ShouldProcess($ouDN, 'Create OU')) {
            New-ADOrganizationalUnit -Name $ou -Path $baseOU
            Write-Output "Created OU $ou"
        }
    }
}
foreach ($dept in $departments) {
    $group = "GG-$dept"
    if (-not (Get-ADGroup -Filter "Name -eq '$group'")) {
        if ($PSCmdlet.ShouldProcess($group, 'Create group')) {
            New-ADGroup -Name $group -GroupScope Global -GroupCategory Security -Path "OU=$dept,$baseOU"
            Write-Output "Created group $group"
        }
    }
}

# 2. Users: create new ones, add them to their department group, disable leavers
foreach ($u in $users) {
    $existing = Get-ADUser -Filter "SamAccountName -eq '$($u.Username)'"

    if ($u.Status -eq 'Leaver') {
        if ($existing -and $PSCmdlet.ShouldProcess($u.Username, 'Disable and move to Leavers')) {
            Disable-ADAccount -Identity $u.Username
            Move-ADObject -Identity $existing.DistinguishedName -TargetPath "OU=Leavers,$baseOU"
            Write-Output "Disabled leaver $($u.Username)"
        }
        continue
    }

    if (-not $existing -and $PSCmdlet.ShouldProcess($u.Username, 'Create user')) {
        New-ADUser -Name "$($u.FirstName) $($u.LastName)" -GivenName $u.FirstName -Surname $u.LastName `
            -SamAccountName $u.Username -UserPrincipalName "$($u.Username)@$UpnSuffix" `
            -Department $u.Department -Title $u.Title -Path "OU=$($u.Department),$baseOU" `
            -AccountPassword (Get-RandomPassword) -ChangePasswordAtLogon $true -Enabled $true
        Write-Output "Created user $($u.Username) in $($u.Department)"
    }
    if ($PSCmdlet.ShouldProcess("GG-$($u.Department)", "Add $($u.Username)")) {
        Add-ADGroupMember -Identity "GG-$($u.Department)" -Members $u.Username
    }
}