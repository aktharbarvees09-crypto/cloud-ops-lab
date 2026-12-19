output "vpc_id" {
  description = "ID of the lab VPC."
  value       = module.network.vpc_id
}

output "public_subnet_ids" {
  description = "IDs of the public subnets."
  value       = module.network.public_subnet_ids
}

output "private_subnet_ids" {
  description = "IDs of the private subnets."
  value       = module.network.private_subnet_ids
}

output "web_instance_id" {
  description = "EC2 instance ID of the web server."
  value       = module.web.instance_id
}

output "web_url" {
  description = "HTTP URL of the web server."
  value       = "http://${module.web.public_ip}"
}

output "ssm_session_command" {
  description = "Open a shell on the instance without SSH, using SSM Session Manager."
  value       = "aws ssm start-session --target ${module.web.instance_id} --region ${var.aws_region}"
}

output "alerts_topic_arn" {
  description = "SNS topic that receives CloudWatch alarms."
  value       = module.web.alerts_topic_arn
}

output "backup_bucket_name" {
  description = "Name of the versioned, encrypted backup bucket."
  value       = module.backup_bucket.bucket_name
}
