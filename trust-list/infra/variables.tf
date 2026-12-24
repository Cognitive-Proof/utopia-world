variable "project_id" {
  description = "GCP project that holds the signing key, bucket and identity federation."
  type        = string
  default     = "utopia-world-identity"
}

variable "location" {
  description = "Location for the KMS key ring and the bucket. 'us' is a multi-region that Cloud HSM supports."
  type        = string
  default     = "us"
}

variable "github_repository_id" {
  description = "Numeric GitHub repo ID. Pinning the ID, not just the name, stops a deleted-and-recreated repo with the same name from inheriting access."
  type        = string
  default     = "1503426115"
}

variable "github_environment" {
  description = "GitHub Actions environment the publish job must run in."
  type        = string
  default     = "trust-list"
}

variable "bucket_name" {
  description = "Private bucket that holds the lists. deploy/trust-list/deploy.sh names it too."
  type        = string
  default     = "utopia-world-trust-list"
}
