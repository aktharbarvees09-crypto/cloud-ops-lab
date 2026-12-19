variable "name" {
  type        = string
  description = "Name prefix for all resources."
}

variable "vpc_cidr" {
  type        = string
  description = "CIDR block for the VPC."
}

variable "az_count" {
  type        = number
  description = "Number of availability zones to use."
  default     = 2

  validation {
    condition     = var.az_count >= 1 && var.az_count <= 3
    error_message = "az_count must be between 1 and 3."
  }
}

variable "enable_flow_logs" {
  type        = bool
  description = "Whether to create VPC flow logs for rejected traffic."
  default     = false
}
