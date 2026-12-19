output "instance_id" {
  description = "EC2 instance ID."
  value       = aws_instance.web.id
}

output "public_ip" {
  description = "Public IP address of the web server."
  value       = aws_instance.web.public_ip
}

output "security_group_id" {
  description = "Security group attached to the web server."
  value       = aws_security_group.web.id
}

output "alerts_topic_arn" {
  description = "SNS topic ARN for alarms."
  value       = aws_sns_topic.alerts.arn
}
