locals {
  name = "cloud-ops-lab-${var.environment}"
}

module "network" {
  source = "./modules/network"

  name             = local.name
  vpc_cidr         = var.vpc_cidr
  az_count         = var.az_count
  enable_flow_logs = var.enable_flow_logs
}

module "web" {
  source = "./modules/web"

  name          = local.name
  vpc_id        = module.network.vpc_id
  subnet_id     = module.network.public_subnet_ids[0]
  instance_type = var.instance_type
  admin_cidr    = var.admin_cidr
  alarm_email   = var.alarm_email
}

module "backup_bucket" {
  source = "./modules/backup-bucket"

  bucket_prefix   = "${local.name}-backups-"
  noncurrent_days = var.backup_noncurrent_days
}
