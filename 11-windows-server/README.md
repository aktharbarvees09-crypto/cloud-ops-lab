# Lab 11 – Windows Server

Windows Server administration as code, written in PowerShell and tested on Windows Server 2025 on every commit: Active Directory users and groups, a security baseline delivered by Group Policy, a DFS namespace, WSUS with Pilot and Production update rings, and a Hyper-V failover cluster.

| Folder | File | What it does |
|---|---|---|
| `ad/` | `users.csv`, `Sync-LabUsers.ps1` | Creates the `Lab` OU, one OU and one global security group per department, and a `Leavers` OU; creates each new user with a random 16-character first password they must change; disables leavers and moves them to `Leavers`, never deletes them |
| `gpo/` | `baseline.psd1` | The security baseline: 7 registry values (SMB signing, NTLMv2 only, LLMNR off, screen lock and more) |
| | `Test-LabBaseline.ps1`, `Set-LabBaseline.ps1` | Check a server against the baseline (`OK` / `FAIL`, exit code 0 or 1), and apply it to a server's own registry |
| | `New-LabGpo.ps1` | Puts the same 7 settings into the domain GPO `LAB-Server-Baseline` and links it to `OU=Lab` |
| `dfs/` | `namespace.psd1`, `New-LabDfs.ps1` | One share per department that only its own group can change, and a namespace (`\\domain\Lab` or `\\server\Lab`) with a folder pointing at each share |
| `wsus/` | `rings.psd1`, `Set-LabWsus.ps1` | Sets up the WSUS server: a computer group per ring, client-side targeting, English updates only, one sync with Microsoft Update each night |
| | `New-LabUpdateRingGpo.ps1` | One GPO per ring that points servers at WSUS, puts them in their ring and sets the install time: Pilot (IT) every night, Production (Finance, HR) on Saturdays, both at 03:00 |
| `hyperv/` | `cluster.psd1`, `New-LabCluster.ps1` | Checks both Hyper-V hosts, validates them, creates the failover cluster, adds a file share witness and makes the listed VMs highly available |
| `tests/` | 4 Pester test files | 25 tests for the scripts that need a domain or Hyper-V; those commands are mocked |

Every script supports `-WhatIf`, and leaves alone anything that is already right, so it is safe to run again.

## Run it

In a domain, in this order, as a Domain Admin in PowerShell 7 (the WSUS server script needs Windows PowerShell 5.1):

```powershell
./ad/Sync-LabUsers.ps1 -CsvPath ./ad/users.csv -DomainDN 'DC=lab,DC=local'      # OUs, groups, users
./gpo/New-LabGpo.ps1 -TargetOU 'OU=Lab,DC=lab,DC=local'                          # security baseline GPO
./dfs/New-LabDfs.ps1                                                             # \\lab.local\Lab
powershell -File .\wsus\Set-LabWsus.ps1                                          # on the WSUS server
./wsus/New-LabUpdateRingGpo.ps1 -WsusUrl 'http://wsus01.lab.local:8530' -DomainDN 'DC=lab,DC=local'
./hyperv/New-LabCluster.ps1                                                      # LAB-HVC01 on HV01 and HV02
```

Add `-WhatIf` to any of them first to see what would change. The Pester tests run anywhere PowerShell 7 runs:

```powershell
Install-Module Pester -Scope CurrentUser -Force -SkipPublisherCheck
Invoke-Pester ./tests -Output Detailed
```

## What CI proves

The `windows-server` job in [`ci.yml`](../.github/workflows/ci.yml) runs on GitHub's Windows Server 2025 Datacenter:

| Check | Result |
|---|---|
| PSScriptAnalyzer on every script outside `tests/`, failing on any warning or error | 0 warnings, 0 errors |
| Pester: AD sync (7), baseline GPO (5), update-ring GPOs (6), Hyper-V cluster (7) | 25 passed, 0 failed |
| Security baseline on a fresh server: check, `-WhatIf`, apply, check again, apply again | 7 of 7 failing, nothing changed by `-WhatIf`, then 0 of 7, then all `unchanged` |
| DFS, for real: install the role, `-WhatIf`, build the namespace | 4 shares, namespace and 3 folders online |
| A file written through `\\server\Lab\IT` | Lands in `C:\Shares\IT` |
| Permissions on the IT share | Administrators full, `GG-IT` change, not open to everyone |
| WSUS, for real: install the role and its database, `-WhatIf`, configure | Pilot and Production groups, client-side targeting, English only, nightly sync |
| DFS and WSUS scripts run a second time | All `unchanged` |

What this does not prove: GitHub's runner is not in a domain and cannot run Hyper-V, so the AD, Group Policy and cluster scripts are tested against mocks; the DFS namespace is standalone rather than domain-based; and WSUS is configured but has not synced or approved updates, and no server has reported to it.

## Design notes

- **Rings.** A bad update reaches a few IT servers on the first night, not Finance and HR. There is a week to stop it before Production installs on Saturday.
- **Client-side targeting.** The ring GPO sets each server's WSUS group, so nobody moves servers between groups by hand.
- **Tattooing.** Baseline values outside the `Policies` registry keys, such as NTLMv2 and SMB signing, are written as plain registry values and stay on a server after the GPO is removed.
- **Cluster witness.** Two hosts have two votes, so neither side has a majority if they lose contact. The file share witness is the third vote.
- **Validation.** `Test-Cluster` runs only before the cluster exists and leaves out the storage tests, which can take disks offline. Any error stops the script before anything is built.
- **WSUS is deprecated.** Microsoft still supports it in Windows Server 2025 but is removing it from the next release. Azure Update Manager (servers) and Windows Autopatch with Intune (PCs) replace it.

## Break it / fix it

| Do this | Expected result |
|---|---|
| In `Sync-LabUsers.ps1`, change `-ChangePasswordAtLogon $true` to `$false` | The Pester test "creates the 3 active users with a random 16-character password they must change" fails |
| Add `Remove-ADUser -Identity $u.Username` to the leaver branch | "disables the leaver and moves them to Leavers, but never deletes anyone" fails |
| As Administrator: `Set-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' InactivityTimeoutSecs 3600` | `Test-LabBaseline.ps1` reports `FAIL screen-lock`; `Set-LabBaseline.ps1` puts back only that setting |
| In `namespace.psd1`, give the IT folder `Group = 'GG-Finance'` | The DFS step in CI fails with "GG-IT needs change access" |
| In `rings.psd1`, change Production's `InstallDay` from 7 to 1 | "installs every night on Pilot and on Saturdays on Production, at 03:00" fails |
| In `New-LabCluster.ps1`, remove `-NoStorage` | "validates both hosts, then creates the cluster with its address and no shared storage" fails |

## Status

| Part | State |
|---|---|
| AD users, groups and OUs from CSV | Done, tested with mocks |
| Security baseline | Done, tested on Windows Server 2025 |
| Baseline GPO linked to `OU=Lab` | Done, tested with mocks |
| DFS namespace | Done, tested on Windows Server 2025 (standalone) |
| WSUS server | Done, tested on Windows Server 2025 |
| Update-ring GPOs | Done, tested with mocks |
| Hyper-V failover cluster | Done, tested with mocks |