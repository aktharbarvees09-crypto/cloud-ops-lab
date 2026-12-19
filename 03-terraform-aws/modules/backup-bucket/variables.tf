variable "bucket_prefix" {
  type        = string
  description = "Prefix for the bucket name; AWS appends a unique suffix."

  validation {
    condition     = length(var.bucket_prefix) <= 37
    error_message = "bucket_prefix must be 37 characters or fewer."
  }
}

variable "noncurrent_days" {
  type        = number
  description = "Days to keep noncurrent object versions."
  default     = 90
}

variable "force_destroy" {
  type        = bool
  description = "Allow terraform destroy to delete a non-empty bucket. Keep false outside labs."
  default     = true
}
