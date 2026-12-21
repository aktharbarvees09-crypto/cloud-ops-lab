# Lab 04 – Automated, safe OS patching with Ansible

A rolling patching workflow for a mixed Linux estate (RHEL family, Debian/Ubuntu, SUSE), with the safety steps that matter in production.

```
for each wave of hosts (serial: 25%):
  pre-checks ─▶ vSphere snapshot ─▶ update packages ─▶ reboot if needed ─▶ validation ─▶ CSV report
     │               (optional)                                              │
     └── stop if / or /boot is too full                                      └── fail the wave if any service that
                                                                                 was running before is not running now
  any failure in a wave ─▶ the rollout stops (max_fail_percentage: 0)
  bad patch ─▶ rollback.yml reverts the snapshot
```

| Skill | Where |
|---|---|
| Rolling updates in waves, stopping on first failure | `patch.yml` (`serial`, `max_fail_percentage`) |
| Pre-checks: disk space on `/` and `/boot`, service baseline, kernel version | `tasks/precheck.yml` |
| Multi-distro patching (dnf, apt, zypper) and reboot detection | `tasks/patch_*.yml` |
| vSphere snapshot before patching, snapshot rollback | `tasks/snapshot.yml`, `rollback.yml` |
| Post-patch validation: services, listening ports, kernel change | `tasks/postcheck.yml` |
| Patch compliance report (CSV) | `tasks/postcheck.yml` → `reports/` |
| SSH and sudo hardening, validated before saving | `harden.yml` |
| Secrets in Ansible Vault, not plain text | `inventory/group_vars/all.yml` |

## Run it

Needs Ansible (`pip install ansible-core`) and a few disposable Linux VMs: VirtualBox, Vagrant, Multipass or cloud instances all work. Snapshots additionally need vCenter. Without it, leave `vsphere_snapshot_enabled: false`.

```bash
cd 04-ansible-patching
ansible-galaxy collection install -r requirements.yml
pip install pyvmomi                                     # only needed for vSphere snapshots
cp inventory/hosts.example.ini inventory/hosts.ini      # put your VMs here

ansible all -m ansible.builtin.ping                     # connectivity
ansible-playbook patch.yml --check --diff               # dry run
ansible-playbook patch.yml                              # patch in waves of 25%
ansible-playbook patch.yml -e patch_batch_size=1        # or one host at a time
cat reports/patch-report-*.csv                          # host,os,kernel_before,kernel_after,changed,rebooted,status
```

With vCenter snapshots:

```bash
ansible-vault create inventory/group_vars/vault.yml     # vault_vcenter_password: "..."
ansible-playbook patch.yml -e vsphere_snapshot_enabled=true --ask-vault-pass

# Roll a host back if validation fails:
ansible-playbook rollback.yml --ask-vault-pass \
  -e rollback_hosts=rhel9-lab-01 -e rollback_snapshot_name=pre-patch-2026-12-16 -e confirm_rollback=yes
```

Delete the snapshots in vCenter once the patched hosts are confirmed healthy. Old snapshots grow and slow the VM down.

Hardening:

```bash
ssh -o PasswordAuthentication=no ops@<host> true        # make sure key login works FIRST
ansible-playbook harden.yml --check --diff
ansible-playbook harden.yml
```

## Exercises

1. **Disk pre-check stops the run.** On one VM, fill `/` until less than `patch_min_free_mb_root` is free (`fallocate -l 5G /fill.img`). Run `patch.yml` and see that host fail its pre-check before anything is changed. Clean up with `rm /fill.img`, following `../runbooks/disk-full.md`.
2. **A service does not come back after reboot.** On one VM, run `sudo systemctl disable chronyd`. It keeps running, so the pre-check records it, but it will not start at boot. Force a reboot with `ansible-playbook patch.yml --limit <host> -e patch_reboot_required=true` and watch the post-check fail and name `chronyd.service`. Fix it with `sudo systemctl enable --now chronyd`.
3. **Waves stop on failure.** Make one host unreachable (shut it down) and patch the group. The wave containing it fails, and later waves are not touched.
4. **Security-only updates.** `ansible-playbook patch.yml -e patch_security_only=true` on RHEL-family hosts.
5. **Hold back the kernel.** `ansible-playbook patch.yml -e '{"patch_exclude_packages": ["kernel*"]}'` and compare the report's kernel columns.
6. **Hardening drift.** Set `PasswordAuthentication yes` in a file under `/etc/ssh/sshd_config.d/` and re-run `harden.yml`. The effective-settings check catches it even though `sshd_config` itself is correct.

## Notes

- RHEL-family support targets dnf-based releases (RHEL/Rocky/Alma 8+, CentOS Stream, Amazon Linux 2023).
- `patch_exclude_packages` and `patch_security_only` apply to dnf only.
- The service check ignores units that stop on their own (see `patch_ignore_services_regex`). Extend it for your environment.
