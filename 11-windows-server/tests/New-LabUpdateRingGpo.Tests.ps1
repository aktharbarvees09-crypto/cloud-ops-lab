# Pester tests for wsus/New-LabUpdateRingGpo.ps1. Group Policy commands are replaced by mocks, so no domain is needed.
BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..' 'wsus' 'New-LabUpdateRingGpo.ps1'
    $params = @{ WsusUrl = 'http://wsus01.lab.local:8530'; DomainDN = 'DC=lab,DC=local' }

    # Empty stand-ins for the GroupPolicy module's commands, so Pester has something to mock
    function Get-GPO { [CmdletBinding()] param($Name) }
    function New-GPO { param($Name, $Comment) }
    function Get-GPRegistryValue { [CmdletBinding()] param($Name, $Key, $ValueName) }
    function Set-GPRegistryValue { param($Name, $Key, $ValueName, $Type, $Value) }
    function Get-GPInheritance { param($Target) }
    function New-GPLink { param($Name, $Target, $LinkEnabled) }
}

Describe 'New-LabUpdateRingGpo on a domain without the ring GPOs' {
    BeforeEach {
        Mock Get-GPO { }
        Mock New-GPO { [pscustomobject]@{ DisplayName = $Name } }
        Mock Get-GPRegistryValue { }
        Mock Set-GPRegistryValue { }
        Mock Get-GPInheritance { [pscustomobject]@{ GpoLinks = @() } }
        Mock New-GPLink { }
    }

    It 'creates one GPO per ring' {
        & $scriptPath @params | Out-Null
        Should -Invoke New-GPO -Times 2 -Exactly
        Should -Invoke New-GPO -Times 1 -Exactly -ParameterFilter { $Name -eq 'LAB-Updates-Pilot' }
        Should -Invoke New-GPO -Times 1 -Exactly -ParameterFilter { $Name -eq 'LAB-Updates-Production' }
    }

    It 'points each ring at the WSUS server and puts it in its own WSUS group' {
        & $scriptPath @params | Out-Null
        Should -Invoke Set-GPRegistryValue -Times 2 -Exactly -ParameterFilter {
            $ValueName -eq 'WUServer' -and $Type -eq 'String' -and $Value -eq 'http://wsus01.lab.local:8530'
        }
        Should -Invoke Set-GPRegistryValue -Times 1 -Exactly -ParameterFilter {
            $Name -eq 'LAB-Updates-Pilot' -and $ValueName -eq 'TargetGroup' -and $Value -eq 'Pilot'
        }
        Should -Invoke Set-GPRegistryValue -Times 1 -Exactly -ParameterFilter {
            $Name -eq 'LAB-Updates-Production' -and $ValueName -eq 'TargetGroup' -and $Value -eq 'Production'
        }
    }

    It 'installs every night on Pilot and on Saturdays on Production, at 03:00' {
        & $scriptPath @params | Out-Null
        Should -Invoke Set-GPRegistryValue -Times 1 -Exactly -ParameterFilter {
            $Name -eq 'LAB-Updates-Pilot' -and $ValueName -eq 'ScheduledInstallDay' -and $Value -eq 0
        }
        Should -Invoke Set-GPRegistryValue -Times 1 -Exactly -ParameterFilter {
            $Name -eq 'LAB-Updates-Production' -and $ValueName -eq 'ScheduledInstallDay' -and $Value -eq 7
        }
        Should -Invoke Set-GPRegistryValue -Times 2 -Exactly -ParameterFilter { $ValueName -eq 'ScheduledInstallTime' -and $Value -eq 3 }
    }

    It 'links Pilot to the IT OU and Production to the Finance and HR OUs' {
        & $scriptPath @params | Out-Null
        Should -Invoke New-GPLink -Times 3 -Exactly
        Should -Invoke New-GPLink -Times 1 -Exactly -ParameterFilter {
            $Name -eq 'LAB-Updates-Pilot' -and $Target -eq 'OU=IT,OU=Lab,DC=lab,DC=local'
        }
        Should -Invoke New-GPLink -Times 1 -Exactly -ParameterFilter {
            $Name -eq 'LAB-Updates-Production' -and $Target -eq 'OU=HR,OU=Lab,DC=lab,DC=local'
        }
    }

    It 'changes nothing with -WhatIf' {
        & $scriptPath @params -WhatIf | Out-Null
        Should -Invoke New-GPO -Times 0
        Should -Invoke Set-GPRegistryValue -Times 0
        Should -Invoke New-GPLink -Times 0
    }
}

Describe 'New-LabUpdateRingGpo when everything is already in place' {
    BeforeEach {
        Mock Get-GPO { [pscustomobject]@{ DisplayName = $Name } }
        Mock New-GPO { }
        Mock Get-GPRegistryValue {
            $ring = $Name -replace '^LAB-Updates-', ''
            $values = @{
                WUServer = 'http://wsus01.lab.local:8530'; WUStatusServer = 'http://wsus01.lab.local:8530'
                TargetGroupEnabled = 1; TargetGroup = $ring; UseWUServer = 1; AUOptions = 4
                ScheduledInstallDay = $(if ($ring -eq 'Pilot') { 0 } else { 7 }); ScheduledInstallTime = 3
                NoAutoRebootWithLoggedOnUsers = 1
            }
            [pscustomobject]@{ Value = $values[$ValueName] }
        }
        Mock Set-GPRegistryValue { }
        Mock Get-GPInheritance {
            $gpo = if ($Target -like 'OU=IT,*') { 'LAB-Updates-Pilot' } else { 'LAB-Updates-Production' }
            [pscustomobject]@{ GpoLinks = @([pscustomobject]@{ DisplayName = $gpo }) }
        }
        Mock New-GPLink { }
    }

    It 'creates, sets and links nothing, so it is safe to run again' {
        & $scriptPath @params | Out-Null
        Should -Invoke New-GPO -Times 0
        Should -Invoke Set-GPRegistryValue -Times 0
        Should -Invoke New-GPLink -Times 0
    }
}