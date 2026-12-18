locals {
  # File name served for folder URLs: /docs/ -> /docs/<index_file_name>.
  # index_document may be a path (app/home.html); folders use only its name.
  index_file_name = basename(var.index_document)

  # The rewrite function and the Lambda@Edge auth function would both need the
  # viewer-request event, and CloudFront allows only one there. With auth on,
  # the auth function is responsible for rewriting folder URLs itself.
  create_index_rewrite = var.enable_static_website && var.enable_index_rewrite && !var.enable_authentication

  # Default error pages. S3 answers 403 for missing objects because CloudFront
  # can read objects but not list the bucket, so without auth both codes mean
  # "not found". With auth on, 403 and 404 each get their own page.
  default_error_responses = var.enable_authentication ? [
    { error_code = 403, response_code = 403, response_page_path = "/403.html" },
    { error_code = 404, response_code = 404, response_page_path = "/404.html" },
    ] : [
    { error_code = 403, response_code = 404, response_page_path = "/404.html" },
    { error_code = 404, response_code = 404, response_page_path = "/404.html" },
  ]

  error_responses = var.custom_error_responses != null ? var.custom_error_responses : local.default_error_responses
}

# This data source is used to get the hosted zone ID for the domain name
data "aws_route53_zone" "zone" {
  count = var.enable_static_website ? 1 : 0
  name  = var.apex_domain
}

# Folder index rewrite and trailing-slash redirect. See
# functions/index_rewrite.js.tftpl for the exact behaviour. Function names
# allow only letters, digits, '-' and '_' (max 64 chars), so dots are replaced.
resource "aws_cloudfront_function" "index_rewrite" {
  count   = local.create_index_rewrite ? 1 : 0
  name    = replace("${var.project_name}-${var.bucket_name}-index-rewrite", ".", "-")
  comment = "Red Bucket folder index rewrite"
  runtime = "cloudfront-js-2.0"
  publish = true
  code = templatefile("${path.module}/functions/index_rewrite.js.tftpl", {
    root_object     = var.index_document
    index_file_name = local.index_file_name
  })
}

# Origin Access Control — the modern replacement for Origin Access Identity.
# OAC supports SigV4, all regions, and SSE-KMS origins; OAI is legacy.
resource "aws_cloudfront_origin_access_control" "default" {
  count                             = var.enable_static_website ? 1 : 0
  name                              = "${var.project_name}-${var.bucket_name}-oac"
  description                       = "Red Bucket origin access control"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

# Bucket policy granting the CloudFront distribution read access via OAC.
# OAC authorizes by service principal + source distribution ARN rather than
# the OAI's IAM-user-style principal.
resource "aws_s3_bucket_policy" "bucket_policy" {
  count      = var.enable_static_website ? 1 : 0
  depends_on = [aws_s3_bucket_public_access_block.s3_public_access_block]
  bucket     = aws_s3_bucket.red_bucket.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AllowCloudFrontServicePrincipal"
        Effect = "Allow"
        Principal = {
          Service = "cloudfront.amazonaws.com"
        }
        Action   = "s3:GetObject"
        Resource = "${aws_s3_bucket.red_bucket.arn}/*"
        Condition = {
          StringEquals = {
            "AWS:SourceArn" = aws_cloudfront_distribution.distribution[0].arn
          }
        }
      }
    ]
  })
}

# Configure the CloudFront distribution for the static website
# Access logging is opt-in via var.logging_bucket; when unset, no log
# target exists to configure. Consumers needing logging supply a bucket.
# WAF is intentionally out of scope for this module. A web ACL is a billed,
# us-east-1/CLOUDFRONT-scoped resource whose managed rule groups should be
# chosen deliberately by the consumer. Associate one via web_acl_id if needed.
# trivy:ignore:AVD-AWS-0011
# trivy:ignore:AVD-AWS-0010
resource "aws_cloudfront_distribution" "distribution" {
  count               = var.enable_static_website ? 1 : 0
  enabled             = true
  is_ipv6_enabled     = true
  comment             = "Red Bucket Distribution"
  default_root_object = var.index_document
  price_class         = "PriceClass_100"

  aliases = [var.record_name]

  tags = local.tags

  origin {
    domain_name              = aws_s3_bucket.red_bucket.bucket_regional_domain_name
    origin_id                = var.project_name
    origin_access_control_id = aws_cloudfront_origin_access_control.default[0].id
  }

  # Reference the validation resource rather than the cert itself so the
  # distribution isn't created until ACM has issued the certificate.
  viewer_certificate {
    acm_certificate_arn      = aws_acm_certificate_validation.public_cert_validation[0].certificate_arn
    ssl_support_method       = "sni-only"
    minimum_protocol_version = "TLSv1.2_2021"
  }

  # Restrict access to the CloudFront distribution to US only
  restrictions {
    geo_restriction {
      restriction_type = "whitelist"
      locations        = ["US"]
    }
  }

  default_cache_behavior {
    allowed_methods  = ["GET", "HEAD"]
    cached_methods   = ["GET", "HEAD"]
    target_origin_id = var.project_name

    # Let CloudFront compress text assets (HTML, CSS, JS, JSON, SVG, ...) for
    # viewers that send Accept-Encoding. Gzip only while this behavior uses
    # legacy forwarded_values; Brotli needs a cache policy.
    compress = true

    forwarded_values {
      query_string = var.enable_authentication ? true : false
      headers      = var.enable_authentication ? ["Authorization", "CloudFront-Viewer-Country"] : []
      cookies {
        forward = var.enable_authentication ? "all" : "none"
      }
    }

    viewer_protocol_policy = "redirect-to-https"
    min_ttl                = 0
    default_ttl            = var.enable_authentication ? 0 : 3600
    max_ttl                = var.enable_authentication ? 3600 : 86400

    dynamic "lambda_function_association" {
      for_each = var.enable_authentication && var.auth_lambda_arn != "" ? [1] : []
      content {
        event_type   = "viewer-request"
        lambda_arn   = var.auth_lambda_arn
        include_body = false
      }
    }

    dynamic "function_association" {
      for_each = local.create_index_rewrite ? [1] : []
      content {
        event_type   = "viewer-request"
        function_arn = aws_cloudfront_function.index_rewrite[0].arn
      }
    }
  }

  # Error pages come from var.custom_error_responses, or the defaults in
  # local.default_error_responses when it's null. [] turns them off.
  dynamic "custom_error_response" {
    for_each = local.error_responses

    content {
      error_code         = custom_error_response.value.error_code
      response_code      = custom_error_response.value.response_code
      response_page_path = custom_error_response.value.response_page_path
    }
  }

  dynamic "logging_config" {
    for_each = var.logging_bucket != "" ? [1] : []
    content {
      bucket          = var.logging_bucket
      prefix          = var.logging_prefix
      include_cookies = false
    }
  }
}

# Upload the static website content, keyed by relative path so adding or
# removing a file only touches that file's object. Content-Type is resolved
# per file in local.website_objects.
resource "aws_s3_object" "website_objects" {
  for_each = local.website_objects

  bucket       = aws_s3_bucket.red_bucket.id
  key          = each.key
  source       = "${var.website_path}/${each.key}"
  etag         = filemd5("${var.website_path}/${each.key}")
  content_type = each.value
}

# Migration from the count-based aws_s3_object.website_files (<= v2.0.0).
# Forget the old instances without deleting them; website_objects re-uploads
# the same keys over them, so the live site never loses files.
removed {
  from = aws_s3_object.website_files

  lifecycle {
    destroy = false
  }
}

# Create a Route 53 record for the CloudFront distribution
resource "aws_route53_record" "record" {
  count   = var.enable_static_website ? 1 : 0
  zone_id = data.aws_route53_zone.zone[0].zone_id
  name    = var.record_name
  type    = "CNAME"
  ttl     = 300

  records = [aws_cloudfront_distribution.distribution[0].domain_name]
}

# Create an ACM certificate for the domain name
resource "aws_acm_certificate" "public_cert" {
  count             = var.enable_static_website ? 1 : 0
  domain_name       = var.record_name
  validation_method = "DNS"

  tags = local.tags

  lifecycle {
    create_before_destroy = true
  }
}

# DNS validation records for the ACM certificate.
# Iterates the cert's domain_validation_options as a keyed map so the record
# count tracks the actual number of validation entries instead of assuming one.
resource "aws_route53_record" "public_cert_validation" {
  for_each = var.enable_static_website ? {
    for dvo in aws_acm_certificate.public_cert[0].domain_validation_options : dvo.domain_name => {
      name   = dvo.resource_record_name
      record = dvo.resource_record_value
      type   = dvo.resource_record_type
    }
  } : {}

  zone_id         = data.aws_route53_zone.zone[0].zone_id
  name            = each.value.name
  type            = each.value.type
  records         = [each.value.record]
  ttl             = 60
  allow_overwrite = true
}

# Validate the ACM certificate
resource "aws_acm_certificate_validation" "public_cert_validation" {
  count                   = var.enable_static_website ? 1 : 0
  certificate_arn         = aws_acm_certificate.public_cert[0].arn
  validation_record_fqdns = [for record in aws_route53_record.public_cert_validation : record.fqdn]
}
