# Lab 11 – Windows Server

Windows Server administration as code, written in PowerShell and tested on Windows Server 2025 on every commit: Active Directory users, groups and OUs from a CSV, and a server security baseline that is checked, applied and checked again.

| File | What it does |
|---|---|
| `ad/users.csv` | The people: name, username, department, job title and `Active` or `Leaver` |
| `ad/Sync-LabUsers.ps1` | Creates the `Lab` OU, one OU and one global security group per department, and a `Leavers` OU; creates each new user with a random 16-character first password they must change; adds users to their department group; disables leavers and moves them to `Leavers`, never deletes them. Supports `-WhatIf` and is safe to run again |
| `tests/Sync-LabUsers.Tests.ps1` | 7 Pester tests. The Active Directory cmdlets are mocked, so no domain controller is needed |
| `gpo/baseline.psd1` | The security baseline: 7 registry values that Group Policy sets |
| `gpo/Test-LabBaseline.ps1` | Checks this server against the baseline: `OK` or `FAIL` per setting, exit code 0 or 1 |
| `gpo/Set-LabBaseline.ps1` | Applies the baseline; settings that already match are left alone. Supports `-WhatIf` |

## Run it

On a domain controller, or a server with the RSAT Active Directory module, in PowerShell 7:

```powershell
./ad/Sync-LabUsers.ps1 -CsvPath ./ad/users.csv -DomainDN 'DC=lab,DC=local' -WhatIf   # see what would change
./ad/Sync-LabUsers.ps1 -CsvPath ./ad/users.csv -DomainDN 'DC=lab,DC=local'           # make the changes

./gpo/Test-LabBaseline.ps1          # check this server
./gpo/Set-LabBaseline.ps1 -WhatIf   # see what would change
./gpo/Set-LabBaseline.ps1           # apply the baseline (run as Administrator)
```

The Pester tests run anywhere PowerShell 7 runs, Linux included:

```powershell
Install-Module Pester -Scope CurrentUser -Force -SkipPublisherCheck
Invoke-Pester ./tests -Output Detailed
```

## The security baseline

| Setting | Why |
|---|---|
| Lock the screen after 15 minutes idle | Nobody can use a session that was left open |
| Do not show the last signed-in user name | An attacker at the sign-in screen has to guess the username too |
| SMB signing required (server and client) | Stops file-share traffic being changed in transit and relay attacks |
| NTLMv2 only, refuse LM and NTLM | The older logins are easy to crack |
| LLMNR off | Blocks a common way of capturing password hashes on the local network |
| AutoRun off on every drive | A USB stick cannot start a program by itself |

## What CI proves

The `windows-server` job in [`ci.yml`](../.github/workflows/ci.yml) runs on GitHub's Windows Server 2025 Datacenter with PowerShell 7.6:

| Check | Result |
|---|---|
| PSScriptAnalyzer on every script in `ad/` and `gpo/`, failing on any warning or error | 0 warnings, 0 errors |
| Pester: OUs, groups and users are created on an empty domain, in the right OUs and groups; the password is a 16-character SecureString that must be changed; the leaver is disabled and moved, never deleted; `-WhatIf` changes nothing; a second run creates nothing | 7 passed, 0 failed |
| Baseline on a fresh server | 7 of 7 settings not compliant |
| `Set-LabBaseline.ps1 -WhatIf` | Lists the 7 changes, makes none |
| Apply, then check again | 0 of 7 not compliant |
| Apply a second time | All 7 `unchanged` |

What this does not prove: the runner is not joined to a domain, so the AD script is tested against mocks rather than a live domain controller, and the baseline is written to the server's own registry rather than delivered by a domain GPO.

## Break it / fix it

| Do this | Expected result |
|---|---|
| In `Sync-LabUsers.ps1`, change `-ChangePasswordAtLogon $true` to `$false` | The Pester test "creates the 3 active users with a random 16-character password they must change" fails |
| Add `Remove-ADUser -Identity $u.Username` to the leaver branch | The test "disables the leaver and moves them to Leavers, but never deletes anyone" fails |
| As Administrator: `Set-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' InactivityTimeoutSecs 3600` | `Test-LabBaseline.ps1`: `FAIL screen-lock ... (found '3600', want '900')`, exit 1. `Set-LabBaseline.ps1` puts back only that setting; the other 6 stay `unchanged` |

## Status

| Part | State |
|---|---|
| AD users, groups and OUs from CSV | Done, tested |
| Security baseline (registry) | Done, tested on Windows Server 2025 |
| Domain GPO with the same settings, linked to `OU=Lab` | Next |
| DFS namespace | Planned |
| WSUS with Pilot and Production update rings | Planned |
| Hyper-V failover cluster | Planned |
