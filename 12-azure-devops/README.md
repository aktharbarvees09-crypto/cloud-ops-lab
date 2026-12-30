# Lab 12: Azure DevOps pipeline, Azure Policy, ARM template and KQL

A release process for a small web app on **Azure App Service**:
- an **Azure Pipelines** YAML pipeline with an approval gate and a **blue-green** release through deployment slots
- **branch protection** for main
- an **ARM template** for the infrastructure
- an **Azure Policy** baseline that blocks insecure or off-standard resources
- **KQL** queries for Log Analytics alerts

Everything here is tested in GitHub Actions without an Azure subscription, so the lab costs nothing to run. The table says exactly how each part is proven.

| Part | Files | How CI proves it |
|---|---|---|
| Azure Pipelines | `azure-pipelines.yml`, `pipelines/templates/deploy-slot.yml` | Checked against Microsoft's official pipeline schema (the one the VS Code extension uses), which knows every task and its inputs |
| Blue-green release | `scripts/blue_green.sh`, `scripts/smoke_test.sh` | Real containers: two app versions behind Nginx, traffic during every switch, a broken release, a rollback |
| Branch protection and policy scripts | `pipelines/branch_policies.sh`, `policy/deploy_policies.sh` | Every `az` command and flag is checked against the real Azure CLI's `--help` |
| ARM template | `arm/azuredeploy.json` | Microsoft's ARM template test toolkit (ARM-TTK) |
| Azure Policy | `policy/definitions/*.json`, `policy/initiative.json` | Each rule is run against good and bad sample resources, and the ARM template's own resources must pass all of them |
| KQL | `kql/*.kql` | Run in the Kusto emulator (Azure Data Explorer's query engine in Docker) on sample data, with the exact expected rows |

## Results (from CI)

| Check | Result |
|---|---|
| Pipeline schema | `azure-pipelines.yml` and the template match Microsoft's schema; a misspelt input fails with the exact field, for example *"'Incrementa' is not one of ['Incremental', 'Complete', 'Validation']"* |
| Azure CLI | 15 `az` commands checked against the real CLI, 0 problems |
| ARM-TTK | 36 checks, 0 failed |
| Azure Policy | 32 tests passed: 22 good and bad resources, Audit and Disabled modes, assignment parameters, and the ARM template's resources passing the whole baseline |
| Blue-green release | 355 requests during the switch from 1.0.0 to 2.0.0, **0 failed** |
| Broken release | Refused before the switch; users stayed on 2.0.0, and the standby went back to 1.0.0 |
| Rollback | 206 requests during the switch back to 1.0.0, **0 failed** |
| KQL | All 5 queries returned exactly the expected rows in the Kusto emulator (ready in 10 seconds) |

## The pipeline

```
 pull request ──► Build (policy tests)                      ← the branch policy requires this to pass
 main ──► Build ──► Infrastructure ──► Staging ──► Production
          tests,     ARM template,      image to the    approval on the "production" environment,
          image to   Azure Policy       staging slot,   swap staging into production,
          ACR        baseline           smoke test      smoke test; on failure, swap back
```

**Blue-green with slots.** The new version goes to the **staging slot** and is smoke-tested there while users stay on production. The swap is what makes it live: App Service warms up the new version first and then switches traffic over. The old version is still in the staging slot afterwards, so a rollback is another swap. The `on: failure` hook does that automatically if the production smoke test fails.

**Approvals.** Approvals are set on the `production` environment in Azure DevOps (Pipelines → Environments → production → Approvals and checks), not in YAML, so the people allowed to approve cannot be changed by editing the pipeline file.

**Branch protection** (`pipelines/branch_policies.sh`, Azure DevOps CLI):
- 2 approvals are required, and the author cannot approve their own pull request
- approvals reset when new commits are pushed
- the pull request build must pass
- every comment must be resolved and a work item must be linked
- squash merge only

## Blue-green on one host (what the CI test runs)

`scripts/blue_green.sh` does the same thing as a slot swap with two containers (blue, green) and an Nginx router:

1. The new version starts on the idle colour.
2. It must pass its health check and the smoke test.
3. Only then does the router switch, with a graceful `nginx -s reload`.
4. If the new version is unhealthy, the router never switches, and the idle colour goes back to the previous good version, so a rollback still works.

```bash
docker build -t lab12-app:test app
scripts/blue_green.sh up 1.0.0          # blue serves 1.0.0 on http://localhost:8088
scripts/blue_green.sh deploy 2.0.0      # green gets 2.0.0, is tested, then users move to it
scripts/blue_green.sh rollback          # users go back to blue (1.0.0)
scripts/blue_green.sh down
```

## Azure Policy baseline

Five custom rules, grouped as the initiative `lab12-baseline` and assigned to the app's resource group:

| Rule | Blocks |
|---|---|
| `lab12-allowed-locations` | Resources outside UAE North, UAE Central and West Europe (global resources are allowed) |
| `lab12-require-tag` | Resources without a `CostCentre` tag |
| `lab12-storage-secure` | Storage accounts with public blob access, plain HTTP allowed, or TLS older than 1.2 |
| `lab12-webapp-https-only` | Web apps and slots that accept plain HTTP |
| `lab12-allowed-vm-sizes` | VM sizes outside the approved list |

Each rule has an `effect` parameter:
- **Deny** (the default) blocks the change.
- **Audit** only reports it, which is useful when rolling a rule out.
- **Disabled** turns the rule off.

`tests/policy_eval.py` evaluates the rule language these policies use (allOf/anyOf/not, the comparison operators, `parameters()` and `concat()`), so the rules can be tested without Azure. In Azure, the same JSON is deployed by `policy/deploy_policies.sh`.

## ARM template

`arm/azuredeploy.json` deploys:
- a Linux App Service plan (S1, which is needed for slots)
- the web app running a container, with a **staging slot**
- a Log Analytics workspace, with the app's HTTP and console logs sent to it

Secure defaults: HTTPS only, TLS 1.2, FTPS disabled, a managed identity, a health check on `/health`, and the `CostCentre` tag on everything. The location comes from the resource group, and every resource ID is built with `resourceId()`.

## KQL queries

| Query | Finds |
|---|---|
| `kql/high_cpu.kql` | Servers averaging over 80% CPU in the last 15 minutes |
| `kql/missing_heartbeat.kql` | Servers silent for over 5 minutes (but not decommissioned ones silent for over a day) |
| `kql/failed_signins.kql` | 5 or more failed sign-ins for one account from one IP in 10 minutes |
| `kql/app_errors.kql` | 5-minute windows with over 5% server errors or a 95th percentile over 1 second |
| `kql/policy_denies.kql` | Changes Azure Policy blocked in the last day, grouped by who tried them |

In Azure Monitor, each query becomes a log search alert rule on the Log Analytics workspace.

## Run the tests yourself

```bash
pip install pytest jsonschema pyyaml
python -m pytest -v tests/test_lab12_policies.py                 # Azure Policy rules
tests/blue_green_test.sh                                          # needs Docker
docker run -d --name kusto -e ACCEPT_EULA=Y -m 4G -p 8080:8080 mcr.microsoft.com/azuredataexplorer/kustainer-linux:latest
KUSTO_URL=http://localhost:8080 python -m pytest -v tests/test_lab12_kql.py
```
