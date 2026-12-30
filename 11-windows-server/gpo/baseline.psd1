# Lab server security baseline. Each setting is a registry value that Group Policy sets.
@{
    Name     = 'LAB-Server-Baseline'
    Settings = @(
        @{ Id = 'screen-lock'; Description = 'Lock the screen after 15 minutes idle'
           Key = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'; Name = 'InactivityTimeoutSecs'; Value = 900 }
        @{ Id = 'hide-last-user'; Description = 'Do not show the last signed-in user name'
           Key = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'; Name = 'DontDisplayLastUserName'; Value = 1 }
        @{ Id = 'smb-sign-server'; Description = 'File server always signs SMB traffic'
           Key = 'HKLM:\SYSTEM\CurrentControlSet\Services\LanmanServer\Parameters'; Name = 'RequireSecuritySignature'; Value = 1 }
        @{ Id = 'smb-sign-client'; Description = 'SMB client always signs SMB traffic'
           Key = 'HKLM:\SYSTEM\CurrentControlSet\Services\LanmanWorkstation\Parameters'; Name = 'RequireSecuritySignature'; Value = 1 }
        @{ Id = 'ntlmv2-only'; Description = 'Send NTLMv2 only, refuse LM and NTLM'
           Key = 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa'; Name = 'LmCompatibilityLevel'; Value = 5 }
        @{ Id = 'llmnr-off'; Description = 'Turn off LLMNR name lookups (spoofing risk)'
           Key = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient'; Name = 'EnableMulticast'; Value = 0 }
        @{ Id = 'autorun-off'; Description = 'Turn off AutoRun on every drive'
           Key = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer'; Name = 'NoDriveTypeAutoRun'; Value = 255 }
    )
}