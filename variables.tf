####################################################################################################
# Required Variables

variable "project_name" {
  description = "Project name used for resource naming and the Project tag."
  type        = string
}

variable "bucket_name" {
  description = "Name of the S3 bucket (combined with project_name)."
  type        = string
}

####################################################################################################
# Optional Red Bucket Variables

variable "additional_tags" {
  description = "Additional tags to apply to all resources created by this module."
  type        = map(string)
  default     = {}
}

variable "force_destroy" {
  description = "Allow Terraform to destroy the bucket even when it contains objects. Defaults to false to protect against accidental data loss; set true for ephemeral or test buckets."
  type        = bool
  default     = false
}

variable "enable_static_website" {
  description = "Create the CloudFront + ACM + Route53 resources needed to serve the bucket as a secure static website."
  type        = bool
  default     = false
}

variable "apex_domain" {
  description = "Apex domain whose Route53 hosted zone holds the website records. Required when enable_static_website is true."
  type        = string
  default     = ""
}

variable "record_name" {
  description = "Fully-qualified record name for the website (e.g. app.example.com). Required when enable_static_website is true."
  type        = string
  default     = ""
}

variable "website_path" {
  description = "Path to the static website content to upload."
  type        = string
  default     = "../site"
}

variable "auth_lambda_arn" {
  description = "ARN of a Lambda@Edge function for viewer-request authentication. Must be set when enable_authentication is true."
  type        = string
  default     = ""
}

variable "enable_authentication" {
  description = "Enable Lambda@Edge-based authentication on the CloudFront distribution."
  type        = bool
  default     = false
}

variable "logging_bucket" {
  description = "Domain name of an S3 bucket to receive CloudFront access logs (e.g. my-logs.s3.amazonaws.com). When empty, access logging is disabled. The bucket must have ACLs enabled and grant the awslogsdelivery account write access."
  type        = string
  default     = ""
}

variable "logging_prefix" {
  description = "Object key prefix for CloudFront access logs within logging_bucket."
  type        = string
  default     = "cloudfront/"
}

variable "index_document" {
  description = "Object served for the site root, as a path in the bucket without a leading slash (e.g. index.html or app/home.html). Folder URLs serve its file name from that folder: /docs/ serves /docs/<file name>."
  type        = string
  default     = "index.html"

  validation {
    condition     = can(regex("^[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)*$", var.index_document))
    error_message = "index_document must be an object path such as index.html or app/home.html: letters, digits, '.', '_', '-' and '/', with no leading, trailing or doubled slash."
  }
}

variable "enable_index_rewrite" {
  description = "Serve the index document for folder URLs (/docs/ -> /docs/<index file>) and 301-redirect extensionless paths to a trailing slash (/docs -> /docs/), using a CloudFront Function. Not created when enable_authentication is true, because the auth function owns the viewer-request event. Set false for single-page apps."
  type        = bool
  default     = true
}

variable "custom_error_responses" {
  description = "CloudFront custom error responses. When null, 403 and 404 both serve /404.html with a 404 status (S3 returns 403 for missing objects); with enable_authentication, 403 serves /403.html (403) and 404 serves /404.html (404). Set [] for no custom error pages."
  type = list(object({
    error_code         = number
    response_code      = optional(number)
    response_page_path = optional(string)
  }))
  default = null

  validation {
    condition = alltrue([
      for r in(var.custom_error_responses == null ? [] : var.custom_error_responses) :
      contains([400, 403, 404, 405, 414, 416, 500, 501, 502, 503, 504], r.error_code)
    ])
    error_message = "error_code must be one CloudFront supports: 400, 403, 404, 405, 414, 416, 500, 501, 502, 503 or 504."
  }

  validation {
    condition = alltrue([
      for r in(var.custom_error_responses == null ? [] : var.custom_error_responses) :
      (r.response_code == null) == (r.response_page_path == null) && startswith(coalesce(r.response_page_path, "/"), "/")
    ])
    error_message = "Set response_code and response_page_path together (or neither), and start response_page_path with '/'."
  }
}
