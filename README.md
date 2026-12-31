# cloud-ops-lab

[![CI](https://github.com/aktharbarvees09-crypto/cloud-ops-lab/actions/workflows/ci.yml/badge.svg)](https://github.com/aktharbarvees09-crypto/cloud-ops-lab/actions/workflows/ci.yml)

Hands-on cloud operations and DevOps lab: monitoring with SLOs, Zabbix and ELK, Kubernetes operations, AWS infrastructure as code, Azure DevOps pipelines and policy, automated Linux patching, backup and disaster recovery, Linux storage, Windows Server and Active Directory automation, ops scripting, LLM-assisted log triage, GPU monitoring and incident runbooks.

This is a personal lab. It rebuilds, at small scale and with open-source tools, the operational patterns I have used in production. Every lab can be run on a laptop (Lab 11 on a Windows Server VM), or for Lab 03 in a low-cost AWS account, and comes with **break-it / fix-it exercises** and matching runbooks. No employer or client code or data is included.

## Labs

| # | Lab | What it covers | Tools |
|---|---|---|---|
| 01 | [Observability stack](01-observability-stack/) | Metrics, dashboards, alerting, SLIs/SLOs, error budgets, burn-rate alerts, TLS reverse proxy | Prometheus, Alertmanager, Grafana, Nginx, Docker Compose |
| 02 | [Kubernetes operations](02-kubernetes/) | Deployments, Services, ConfigMaps, Secrets, probes, HPA, PDB, rolling updates and rollback, pod security, NetworkPolicy | Kubernetes (kind), Kustomize, kubectl |
| 03 | [AWS with Terraform](03-terraform-aws/) | Modular IaC: VPC across AZs, hardened EC2, IAM, CloudWatch alarms → SNS, encrypted versioned S3 backups, remote state | Terraform, AWS (VPC, EC2, IAM, S3, CloudWatch, SNS, SSM) |
| 04 | [Automated patching](04-ansible-patching/) | Rolling OS patching with pre-checks, vSphere snapshots, reboot handling, post-patch validation, rollback, compliance report, SSH/sudo hardening | Ansible, dnf / apt / zypper, VMware vSphere |
| 05 | [Ops scripts](05-ops-scripts/) | Host health checks with monitoring-style exit codes; SHA-256 backup and migration verification | Bash, Python, pytest |
| 06 | [LLM log summarizer](06-llm-log-summarizer/) | Short incident summaries from raw logs: secret, IP and email redaction before anything is sent, validated JSON output, alert-friendly exit codes | Python, Ollama / OpenAI-compatible API, pytest |
| 07 | [GPU monitoring](07-gpu-monitoring/) | NVIDIA GPU health check with Nagios-style exit codes, Prometheus exporter, 8 tested alerts (driver failure, lost GPU, ECC errors, temperature, memory, idle cost), Grafana dashboard, runbook | Python, nvidia-smi, Prometheus, promtool, Grafana |
| 08 | [Zabbix monitoring](08-zabbix-monitoring/) | Zabbix 7.0 LTS set up through its API: Linux agent template, application health trapper item, High-severity trigger proven to fire and clear in CI | Zabbix, PostgreSQL, Python, Docker Compose |
| 09 | [Backup and DR](09-backup-dr/) | Consistent PostgreSQL backups with checksum, data manifest and AES-256 encryption; restore drills that verify every row and measure RTO/RPO; disaster recovery and damaged-backup tests | PostgreSQL, Bash, OpenSSL |
| 10 | [Linux storage](10-linux-storage/) | LVM volume groups from spare disks, online growth of XFS and ext4 while an application writes, snapshot before a change and rollback, NFS with root_squash, iSCSI with CHAP, storage health check with alert exit codes | LVM, XFS, ext4, NFS, iSCSI (tgt, open-iscsi), Bash |
| 11 | [Windows Server](11-windows-server/) | Active Directory OUs, groups and users from a CSV (leavers disabled, never deleted); security baseline as a GPO; DFS namespace with department shares; WSUS with Pilot and Production update rings; Hyper-V failover cluster with a file share witness. CI builds DFS and WSUS for real on Windows Server 2025 | PowerShell 7, Active Directory, Group Policy, DFS, WSUS, Failover Clustering, Hyper-V, Pester, PSScriptAnalyzer |
| 12 | [Azure DevOps](12-azure-devops/) | Azure Pipelines YAML with an approval gate and blue-green slot swaps, branch protection, ARM template, Azure Policy baseline (regions, tags, storage, HTTPS, VM sizes), KQL alert queries; CI proves the blue-green switch drops 0 requests and runs the KQL in the Kusto emulator | Azure Pipelines, ARM, Azure Policy, KQL, Azure CLI, Nginx, Docker |
| 13 | [ELK logging](13-elk-logging/) | Nginx and Linux logs parsed into typed fields, Kibana dashboard, error-spike alert, unparsed lines kept not dropped, pipeline health check; CI sends test logs and proves they arrive | Elasticsearch, Logstash, Kibana, Filebeat 9.6, Docker Compose |
| – | [Runbooks](runbooks/) | Disk full, service down, error-budget burn, SLO policy, blameless post-incident review | Markdown |

## Related projects

Each of these is a separate repository with its own CI:

| Project | What it shows | CI |
|---|---|---|
| [azure-terraform-lab](https://github.com/aktharbarvees09-crypto/azure-terraform-lab) | Azure infrastructure as code: VNet, Linux VM, backup storage, monitoring and AKS modules, tested with `terraform test` and TFLint | [![CI](https://github.com/aktharbarvees09-crypto/azure-terraform-lab/actions/workflows/ci.yml/badge.svg)](https://github.com/aktharbarvees09-crypto/azure-terraform-lab/actions/workflows/ci.yml) |
| [helm-argocd-gitops](https://github.com/aktharbarvees09-crypto/helm-argocd-gitops) | GitOps delivery: Helm chart and Argo CD ApplicationSet, staging syncs automatically, production is promoted by hand; CI deploys to a kind cluster | [![CI](https://github.com/aktharbarvees09-crypto/helm-argocd-gitops/actions/workflows/ci.yml/badge.svg)](https://github.com/aktharbarvees09-crypto/helm-argocd-gitops/actions/workflows/ci.yml) |
| [jenkins-cicd-pipeline](https://github.com/aktharbarvees09-crypto/jenkins-cicd-pipeline) | Jenkins configured as code: 8-stage pipeline with tests, image scan, staging and production deploys, and automatic rollback when the smoke test fails | [![CI](https://github.com/aktharbarvees09-crypto/jenkins-cicd-pipeline/actions/workflows/ci.yml/badge.svg)](https://github.com/aktharbarvees09-crypto/jenkins-cicd-pipeline/actions/workflows/ci.yml) |
| [linux-hardening-ansible](https://github.com/aktharbarvees09-crypto/linux-hardening-ansible) | Ansible hardening for Rocky Linux 9 and Ubuntu 24.04 (SSH, sudo, kernel, auditd, firewall, SELinux) with a PASS/FAIL compliance checker | [![CI](https://github.com/aktharbarvees09-crypto/linux-hardening-ansible/actions/workflows/ci.yml/badge.svg)](https://github.com/aktharbarvees09-crypto/linux-hardening-ansible/actions/workflows/ci.yml) |
| [rke2-platform-lab](https://github.com/aktharbarvees09-crypto/rke2-platform-lab) | Kubernetes platform on RKE2: Rancher, Istio strict mTLS, Flux GitOps, Velero backup and restore, air-gapped install with Harbor; each tested on a real RKE2 cluster | [![CI](https://github.com/aktharbarvees09-crypto/rke2-platform-lab/actions/workflows/ci.yml/badge.svg)](https://github.com/aktharbarvees09-crypto/rke2-platform-lab/actions/workflows/ci.yml) |
| [gpu-k8s-lab](https://github.com/aktharbarvees09-crypto/gpu-k8s-lab) | GPUs on Kubernetes: NVIDIA GPU Operator on RKE2 for an RTX 3070, time-slicing (1 GPU shared by 4 pods), vLLM through its own Helm chart, DCGM metrics and alerts | [![CI](https://github.com/aktharbarvees09-crypto/gpu-k8s-lab/actions/workflows/ci.yml/badge.svg)](https://github.com/aktharbarvees09-crypto/gpu-k8s-lab/actions/workflows/ci.yml) |
| [devsecops-pipeline-lab](https://github.com/aktharbarvees09-crypto/devsecops-pipeline-lab) | DevSecOps pipeline: SonarQube quality gate (SAST), OWASP ZAP API scan (DAST), HashiCorp Vault secrets through CI OIDC identity; GitHub Actions and GitLab CI | [![CI](https://github.com/aktharbarvees09-crypto/devsecops-pipeline-lab/actions/workflows/ci.yml/badge.svg)](https://github.com/aktharbarvees09-crypto/devsecops-pipeline-lab/actions/workflows/ci.yml) |

## How the pieces fit

```mermaid
flowchart LR
    subgraph L01[Lab 01: observability]
        U[Client] -->|HTTPS| N[Nginx TLS proxy] --> A[Demo app /metrics]
        P[Prometheus] -->|scrape| A
        P -->|scrape| NE[node-exporter]
        P -->|alerts| AM[Alertmanager]
        G[Grafana] --> P
    end
    subgraph L02[Lab 02: Kubernetes]
        K[Deployment + HPA + PDB] --> S[Service]
    end
    subgraph L03[Lab 03: AWS]
        T[Terraform] --> VPC[VPC + EC2 + S3 + CloudWatch]
    end
    subgraph L04[Lab 04: patching]
        AN[Ansible] -->|snapshot, patch, validate| VM[Linux VMs]
    end
    A -. same image .-> K
    AM -. runbooks .-> R[("runbooks/")]
    CI[GitHub Actions] -->|lint, test, deploy to kind, smoke test| L01 & L02 & L03 & L04
```

## Quick start

```bash
git clone https://github.com/aktharbarvees09-crypto/cloud-ops-lab.git
cd cloud-ops-lab

# Lab 01: full monitoring stack on your laptop (needs Docker)
cd 01-observability-stack && ./nginx/gen-certs.sh && docker compose up -d --build
# Grafana http://localhost:3000 · Prometheus http://localhost:9090 · app https://localhost:8443
```

No Docker on your machine? Run the labs in the browser with GitHub Codespaces (Docker is preinstalled):

[![Open in GitHub Codespaces](https://github.com/codespaces/badge.svg)](https://codespaces.new/aktharbarvees09-crypto/cloud-ops-lab)

Each lab's README has the full steps and exercises.

## Continuous integration

Every push runs [`.github/workflows/ci.yml`](.github/workflows/ci.yml):

| Job | Checks |
|---|---|
| Lint | `yamllint` on all YAML, `shellcheck` on all shell scripts |
| Python | `ruff` and `pytest` for the ops scripts, the log summarizer (the model is mocked, so no API key is needed) and the GPU check |
| Observability | `promtool` on the Prometheus config and rules, `amtool` on Alertmanager. Then it starts the whole stack and smoke-tests it: HTTPS through Nginx, the HTTP→HTTPS redirect, `/metrics` hidden, all Prometheus targets up |
| GPU monitoring | `promtool` unit tests for every GPU alert, then the exporter with a fake GPU, Prometheus and Grafana are started and checked: GPU metrics scraped, all 8 alerts loaded |
| Zabbix | Starts Zabbix server, frontend, agent and PostgreSQL; creates the host, item and trigger through the API twice to prove it is idempotent; checks the agent's data arrives and that the alert fires on a failed health check and clears on recovery |
| Backup and DR | Against a real PostgreSQL server: a backup taken while the database is being written to, restore drills that verify every row, disaster recovery and damaged-backup tests |
| Linux storage | On three loop-device disks: LVM build, online growth while an application writes, snapshot rollback, a snapshot that fills up, NFS with `root_squash`, iSCSI with CHAP |
| ELK | Compose file and Logstash pipeline syntax; then the stack starts, test logs are sent and checked to arrive parsed, and the error-spike alert fires |
| Azure DevOps | Azure Pipelines YAML against Microsoft's schema, every `az` command and flag exists, ARM-TTK on the ARM template, Azure Policy rules on good and bad sample resources, blue-green deployment (no failed requests, broken release refused, rollback), KQL queries in the Kusto emulator |
| Kubernetes | `kubeconform` schema validation, then a real deploy to a 3-node kind cluster under the *restricted* Pod Security Standard, with a rollout check and a request to the Service |
| Terraform | `terraform fmt -check`, `init`, `validate` |
| Ansible | `--syntax-check` and `ansible-lint` on every playbook |
| Windows Server | On Windows Server 2025: PSScriptAnalyzer on every Lab 11 script, 25 Pester tests (AD, Group Policy and cluster commands mocked), the security baseline checked, applied and checked again, then DFS and WSUS installed and configured for real |

The workflow follows current GitHub Actions security practice: read-only `permissions`, no `pull_request_target`, and no secrets, so nothing sensitive can leak into logs.

## Repository layout

```
.
├── 01-observability-stack/   app, nginx, prometheus (rules), alertmanager, grafana (dashboards as code)
├── 02-kubernetes/            kind cluster config, Kustomize manifests
├── 03-terraform-aws/         root module + modules/{network,web,backup-bucket}
├── 04-ansible-patching/      patch.yml, rollback.yml, harden.yml, tasks/, inventory/
├── 05-ops-scripts/           healthcheck.sh, verify_backup.py, tests/
├── 06-llm-log-summarizer/    log_summarizer.py, test_log_summarizer.py
├── 07-gpu-monitoring/        gpu_check.py, prometheus (rules + tests), grafana, tests/
├── 08-zabbix-monitoring/     docker-compose.yml, zabbix_lab.py (API setup), tests/
├── 09-backup-dr/             backup.sh, restore_drill.sh, manifest.sql, tests/
├── 10-linux-storage/         setup_lvm.sh, extend_online.sh, snapshot.sh, nfs_export.sh, iscsi_target.sh, storage_check.sh, tests/
├── 11-windows-server/        ad/ (AD sync from CSV), gpo/ (security baseline), tests/ (Pester)
├── 12-azure-devops/          azure-pipelines.yml, pipelines/, arm/, policy/, kql/, app/, scripts/, tests/
├── 13-elk-logging/           docker-compose.yml, logstash, filebeat, kibana, elasticsearch, tests/
├── runbooks/                 incident runbooks, SLO policy, post-incident template
└── .github/workflows/ci.yml  CI pipeline
```

## Author

**Akthar Barvees**, Cloud Operations & DevOps Engineer, Dubai, UAE · [LinkedIn](https://www.linkedin.com/in/akthar-barvees-648b48434)

Licensed under the [MIT License](LICENSE).
