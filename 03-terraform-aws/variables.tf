variable "aws_region" {
  type        = string
  description = "AWS region to deploy into. Default is UAE (me-central-1)."
  default     = "me-central-1"
}

variable "environment" {
  type        = string
  description = "Environment name, used in resource names and tags."
  default     = "lab"

  validation {
    condition     = can(regex("^[a-z0-9-]{2,12}$", var.environment))
    error_message = "environment must be 2-12 characters: lowercase letters, digits or hyphens."
  }
}

variable "vpc_cidr" {
  type        = string
  description = "CIDR block for the VPC."
  default     = "10.20.0.0/16"

  validation {
    condition     = can(cidrhost(var.vpc_cidr, 0))
    error_message = "vpc_cidr must be a valid IPv4 CIDR block."
  }
}

variable "az_count" {
  type        = number
  description = "Number of availability zones to spread subnets across."
  default     = 2
}

variable "instance_type" {
  type        = string
  description = "EC2 instance type for the web server."
  default     = "t3.micro"
}

variable "admin_cidr" {
  type        = string
  description = "Optional CIDR allowed to SSH to the web server (e.g. your IP/32). Leave null to disable SSH and use SSM Session Manager."
  default     = null

  validation {
    condition     = var.admin_cidr == null ? true : (can(cidrhost(var.admin_cidr, 0)) && var.admin_cidr != "0.0.0.0/0")
    error_message = "admin_cidr must be a valid CIDR and must not be 0.0.0.0/0."
  }
}

variable "alarm_email" {
  type        = string
  description = "Optional email address for CloudWatch alarm notifications. AWS sends a confirmation email first."
  default     = ""
}

variable "enable_flow_logs" {
  type        = bool
  description = "Send rejected VPC traffic to CloudWatch Logs (small cost)."
  default     = false
}

variable "backup_noncurrent_days" {
  type        = number
  description = "Days to keep old (noncurrent) object versions in the backup bucket."
  default     = 90
}
