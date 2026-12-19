variable "name" {
  type        = string
  description = "Name prefix for all resources."
}

variable "vpc_id" {
  type        = string
  description = "VPC to place the web server in."
}

variable "subnet_id" {
  type        = string
  description = "Public subnet for the web server."
}

variable "instance_type" {
  type        = string
  description = "EC2 instance type."
  default     = "t3.micro"
}

variable "admin_cidr" {
  type        = string
  description = "CIDR allowed to SSH in. Null disables SSH."
  default     = null
}

variable "alarm_email" {
  type        = string
  description = "Email for alarm notifications. Empty string means no subscription."
  default     = ""
}
