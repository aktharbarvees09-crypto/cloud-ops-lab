# Pester tests for gpo/New-LabGpo.ps1. Group Policy commands are replaced by mocks, so no domain is needed.
BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..' 'gpo' 'New-LabGpo.ps1'
    $ou = 'OU=Lab,DC=lab,DC=local'

    # Empty stand-ins for the GroupPolicy module's commands, so Pester has something to mock
    function Get-GPO { [CmdletBinding()] param($Name) }
    function New-GPO { param($Name, $Comment) }
    function Get-GPRegistryValue { [CmdletBinding()] param($Name, $Key, $ValueName) }
    function Set-GPRegistryValue { param($Name, $Key, $ValueName, $Type, $Value) }
    function Get-GPInheritance { param($Target) }
    function New-GPLink { param($Name, $Target, $LinkEnabled) }
}

Describe 'New-LabGpo on a domain without the GPO' {
    BeforeEach {
        Mock Get-GPO { }
        Mock New-GPO { [pscustomobject]@{ DisplayName = $Name } }
        Mock Get-GPRegistryValue { }
        Mock Set-GPRegistryValue { }
        Mock Get-GPInheritance { [pscustomobject]@{ GpoLinks = @() } }
        Mock New-GPLink { }
    }

    It 'creates the GPO named in the baseline' {
        & $scriptPath -TargetOU $ou | Out-Null
        Should -Invoke New-GPO -Times 1 -Exactly -ParameterFilter { $Name -eq 'LAB-Server-Baseline' }
    }

    It 'writes all 7 settings as DWORD values with Group Policy key names' {
        & $scriptPath -TargetOU $ou | Out-Null
        Should -Invoke Set-GPRegistryValue -Times 7 -Exactly -ParameterFilter { $Type -eq 'DWord' -and $Key -like 'HKLM\*' }
        Should -Invoke Set-GPRegistryValue -Times 1 -Exactly -ParameterFilter {
            $Key -eq 'HKLM\SYSTEM\CurrentControlSet\Control\Lsa' -and $ValueName -eq 'LmCompatibilityLevel' -and $Value -eq 5
        }
    }

    It 'links the GPO to the OU' {
        & $scriptPath -TargetOU $ou | Out-Null
        Should -Invoke New-GPLink -Times 1 -Exactly -ParameterFilter {
            $Name -eq 'LAB-Server-Baseline' -and $Target -eq 'OU=Lab,DC=lab,DC=local' -and $LinkEnabled -eq 'Yes'
        }
    }

    It 'changes nothing with -WhatIf' {
        & $scriptPath -TargetOU $ou -WhatIf | Out-Null
        Should -Invoke New-GPO -Times 0
        Should -Invoke Set-GPRegistryValue -Times 0
        Should -Invoke New-GPLink -Times 0
    }
}

Describe 'New-LabGpo when the GPO is already in place' {
    BeforeEach {
        Mock Get-GPO { [pscustomobject]@{ DisplayName = 'LAB-Server-Baseline' } }
        Mock New-GPO { }
        # Every setting matches the baseline, except the screen lock, which someone changed to 1 hour
        Mock Get-GPRegistryValue {
            $values = @{
                InactivityTimeoutSecs = 3600; DontDisplayLastUserName = 1; RequireSecuritySignature = 1
                LmCompatibilityLevel = 5; EnableMulticast = 0; NoDriveTypeAutoRun = 255
            }
            [pscustomobject]@{ Value = $values[$ValueName] }
        }
        Mock Set-GPRegistryValue { }
        Mock Get-GPInheritance { [pscustomobject]@{ GpoLinks = @([pscustomobject]@{ DisplayName = 'LAB-Server-Baseline' }) } }
        Mock New-GPLink { }
    }

    It 'puts back only the setting that changed, and creates and links nothing' {
        & $scriptPath -TargetOU $ou | Out-Null
        Should -Invoke New-GPO -Times 0
        Should -Invoke New-GPLink -Times 0
        Should -Invoke Set-GPRegistryValue -Times 1 -Exactly
        Should -Invoke Set-GPRegistryValue -Times 1 -Exactly -ParameterFilter { $ValueName -eq 'InactivityTimeoutSecs' -and $Value -eq 900 }
    }
}