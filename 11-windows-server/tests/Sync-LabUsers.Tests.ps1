# Pester tests for ad/Sync-LabUsers.ps1. AD commands are replaced by mocks, so no domain controller is needed.
BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..' 'ad' 'Sync-LabUsers.ps1'
    $csv = Join-Path $PSScriptRoot '..' 'ad' 'users.csv'
    $domain = 'DC=lab,DC=local'

    # Empty stand-ins for the ActiveDirectory module's commands, so Pester has something to mock
    function Get-ADOrganizationalUnit { param($Filter) }
    function Get-ADGroup { param($Filter) }
    function Get-ADUser { param($Filter) }
    function New-ADOrganizationalUnit { param($Name, $Path) }
    function New-ADGroup { param($Name, $GroupScope, $GroupCategory, $Path) }
    function New-ADUser {
        param($Name, $GivenName, $Surname, $SamAccountName, $UserPrincipalName, $Department, $Title,
              $Path, $AccountPassword, $ChangePasswordAtLogon, $Enabled)
    }
    function Add-ADGroupMember { param($Identity, $Members) }
    function Disable-ADAccount { param($Identity) }
    function Move-ADObject { param($Identity, $TargetPath) }
    function Remove-ADUser { param($Identity) }
}

Describe 'Sync-LabUsers on a new domain' {
    BeforeEach {
        # Nothing exists yet, except John Smith, who is leaving
        Mock Get-ADOrganizationalUnit { }
        Mock Get-ADGroup { }
        Mock Get-ADUser { }
        Mock Get-ADUser { [pscustomobject]@{ DistinguishedName = 'CN=John Smith,OU=IT,OU=Lab,DC=lab,DC=local' } } `
            -ParameterFilter { $Filter -like "*'jsmith'*" }
        Mock New-ADOrganizationalUnit { }
        Mock New-ADGroup { }
        Mock New-ADUser { }
        Mock Add-ADGroupMember { }
        Mock Disable-ADAccount { }
        Mock Move-ADObject { }
        Mock Remove-ADUser { }
    }

    It 'creates the Lab OU, one OU per department and a Leavers OU' {
        & $scriptPath -CsvPath $csv -DomainDN $domain | Out-Null
        Should -Invoke New-ADOrganizationalUnit -Times 5 -Exactly
        Should -Invoke New-ADOrganizationalUnit -Times 1 -Exactly -ParameterFilter {
            $Name -eq 'Leavers' -and $Path -eq 'OU=Lab,DC=lab,DC=local'
        }
    }

    It 'creates one global security group per department, inside that department OU' {
        & $scriptPath -CsvPath $csv -DomainDN $domain | Out-Null
        Should -Invoke New-ADGroup -Times 3 -Exactly
        Should -Invoke New-ADGroup -Times 1 -Exactly -ParameterFilter {
            $Name -eq 'GG-IT' -and $GroupScope -eq 'Global' -and $Path -eq 'OU=IT,OU=Lab,DC=lab,DC=local'
        }
    }

    It 'creates the 3 active users with a random 16-character password they must change' {
        & $scriptPath -CsvPath $csv -DomainDN $domain | Out-Null
        Should -Invoke New-ADUser -Times 3 -Exactly
        Should -Invoke New-ADUser -Times 1 -Exactly -ParameterFilter {
            $SamAccountName -eq 'skhan' -and $UserPrincipalName -eq 'skhan@lab.local' -and
            $Path -eq 'OU=IT,OU=Lab,DC=lab,DC=local' -and $ChangePasswordAtLogon -eq $true -and
            $AccountPassword -is [securestring] -and $AccountPassword.Length -eq 16
        }
    }

    It 'adds each active user to their department group' {
        & $scriptPath -CsvPath $csv -DomainDN $domain | Out-Null
        Should -Invoke Add-ADGroupMember -Times 3 -Exactly
        Should -Invoke Add-ADGroupMember -Times 1 -Exactly -ParameterFilter { $Identity -eq 'GG-Finance' -and $Members -eq 'oali' }
    }

    It 'disables the leaver and moves them to Leavers, but never deletes anyone' {
        & $scriptPath -CsvPath $csv -DomainDN $domain | Out-Null
        Should -Invoke Disable-ADAccount -Times 1 -Exactly -ParameterFilter { $Identity -eq 'jsmith' }
        Should -Invoke Move-ADObject -Times 1 -Exactly -ParameterFilter { $TargetPath -eq 'OU=Leavers,OU=Lab,DC=lab,DC=local' }
        Should -Invoke New-ADUser -Times 0 -ParameterFilter { $SamAccountName -eq 'jsmith' }
        Should -Invoke Remove-ADUser -Times 0
    }

    It 'changes nothing with -WhatIf' {
        & $scriptPath -CsvPath $csv -DomainDN $domain -WhatIf | Out-Null
        Should -Invoke New-ADOrganizationalUnit -Times 0
        Should -Invoke New-ADGroup -Times 0
        Should -Invoke New-ADUser -Times 0
        Should -Invoke Disable-ADAccount -Times 0
        Should -Invoke Add-ADGroupMember -Times 0
    }
}

Describe 'Sync-LabUsers when everything already exists' {
    BeforeEach {
        Mock Get-ADOrganizationalUnit { [pscustomobject]@{ Name = 'exists' } }
        Mock Get-ADGroup { [pscustomobject]@{ Name = 'exists' } }
        Mock Get-ADUser { [pscustomobject]@{ DistinguishedName = 'CN=exists,OU=Lab,DC=lab,DC=local' } }
        Mock New-ADOrganizationalUnit { }
        Mock New-ADGroup { }
        Mock New-ADUser { }
        Mock Add-ADGroupMember { }
        Mock Disable-ADAccount { }
        Mock Move-ADObject { }
    }

    It 'creates nothing, so it is safe to run again' {
        & $scriptPath -CsvPath $csv -DomainDN $domain | Out-Null
        Should -Invoke New-ADOrganizationalUnit -Times 0
        Should -Invoke New-ADGroup -Times 0
        Should -Invoke New-ADUser -Times 0
    }
}