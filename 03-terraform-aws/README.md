# Lab 03 – AWS infrastructure as code with Terraform

A small but production-shaped AWS footprint, built from reusable modules.

```
                         VPC 10.20.0.0/16 (2 AZs)
 ┌──────────────────────────────────────────────────────────────────┐
 │  public subnets  ── route 0.0.0.0/0 ──▶ Internet Gateway         │
 │     └── EC2 web server (AL2023, Nginx, IMDSv2, encrypted gp3)    │
 │            ├── SG: 80/443 in, SSH only from admin_cidr (optional)│
 │            ├── IAM role: SSM Session Manager + CloudWatch agent  │
 │            └── CloudWatch alarms (CPU, status checks) ──▶ SNS    │
 │  private subnets (no NAT, to keep the lab free)                  │
 │  default security group: locked down (no rules)                  │
 │  optional VPC flow logs (REJECT) ──▶ CloudWatch Logs             │
 └──────────────────────────────────────────────────────────────────┘
 S3 backup bucket: versioned, AES-256, public access blocked,
                   TLS-only policy, IA after 30d → Glacier after 90d
```

| Skill | Where |
|---|---|
| Terraform modules, variables with validation, outputs | `modules/*`, `variables.tf` |
| Remote state with locking | `backend.tf.example` |
| VPC networking: subnets across AZs, route tables, IGW, flow logs | `modules/network` |
| EC2 hardening: IMDSv2, encrypted volumes, no SSH by default (SSM instead) | `modules/web` |
| Least-privilege IAM roles and instance profiles | `modules/web`, `modules/network` |
| CloudWatch alarms with SNS notifications | `modules/web` |
| S3 backup storage: versioning, encryption, lifecycle, bucket policy | `modules/backup-bucket` |

## Run it

> **Cost:** this creates real AWS resources. With the defaults (one `t3.micro`, no NAT gateway) it costs very little, and may be covered by the free tier depending on your account and region. **Always run `terraform destroy` when you are done.**

Needs Terraform 1.6 or later and AWS credentials (`aws configure` or `AWS_PROFILE`).

```bash
cd 03-terraform-aws
cp terraform.tfvars.example terraform.tfvars   # edit if needed
terraform init
terraform fmt -check -recursive
terraform validate
terraform plan -out tfplan
terraform apply tfplan

terraform output web_url                       # open it in a browser
$(terraform output -raw ssm_session_command)   # shell without SSH (needs the Session Manager plugin)

terraform destroy
```

To use remote state, copy `backend.tf.example` to `backend.tf`, point it at your own state bucket and run `terraform init -migrate-state`.

## Exercises

1. **Drift detection.** In the AWS console, add an inbound rule to the web security group by hand. Run `terraform plan` and read the drift. Then `terraform apply` to put the infrastructure back to what the code says.
2. **Alarm test.** Subscribe your email with `alarm_email`, connect with SSM, and run `stress-ng --cpu 2 --timeout 20m` (install it with `sudo dnf install -y stress-ng`). Watch the `cpu-high` alarm go to ALARM and the email arrive.
3. **Backup and restore.** Upload a file to the bucket, overwrite it, then restore the earlier version:
   ```bash
   B=$(terraform output -raw backup_bucket_name)
   echo v1 > test.txt && aws s3 cp test.txt s3://$B/test.txt
   echo v2 > test.txt && aws s3 cp test.txt s3://$B/test.txt
   aws s3api list-object-versions --bucket $B --prefix test.txt
   aws s3api get-object --bucket $B --key test.txt --version-id <old-version-id> restored.txt
   ```
   Check the restored copy with `../05-ops-scripts/verify_backup.py` (Lab 05).
4. **Insecure transport.** Try `aws s3 ls s3://$B --endpoint-url http://s3.<region>.amazonaws.com` and see the bucket policy deny the plain-HTTP request.
5. **Scale out.** Change `az_count` to 3 and read the plan before applying it.
