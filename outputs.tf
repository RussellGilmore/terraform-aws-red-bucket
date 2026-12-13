# Purpose: Return the name of the s3 bucket
output "red_bucket_name" {
  value       = aws_s3_bucket.red_bucket.bucket
  description = "The S3 bucket for storing whatever you want"
}

# Purpose: Return the public HTTPS URL of the website
output "website_url" {
  description = "Website URL (https://<record_name>). Null when enable_static_website is false."
  value       = var.enable_static_website ? "https://${aws_route53_record.record[0].name}" : null
}

# Purpose: Return the CloudFront distribution's own domain name
output "cloudfront_domain_name" {
  description = "CloudFront distribution domain name (*.cloudfront.net). Null when enable_static_website is false."
  value       = one(aws_cloudfront_distribution.distribution[*].domain_name)
}

# Purpose: Return the CloudFront distribution ID, e.g. for cache invalidations
output "cloudfront_distribution_id" {
  description = "CloudFront distribution ID, used for cache invalidations. Null when enable_static_website is false."
  value       = one(aws_cloudfront_distribution.distribution[*].id)
}

# Purpose: Return the Route 53 record for the website
output "website_record" {
  description = "Route 53 record name for the website. Null when enable_static_website is false."
  value       = one(aws_route53_record.record[*].name)
}
