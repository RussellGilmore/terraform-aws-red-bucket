locals {
  # ---------------------------------------------------------------------------
  # Tags
  # Used by: aws_s3_bucket.red_bucket (main.tf),
  #          aws_cloudfront_distribution.distribution (s3_website.tf),
  #          aws_acm_certificate.public_cert (s3_website.tf)
  # How: passed as `tags` on every taggable resource this module creates.
  # ---------------------------------------------------------------------------

  # Tags applied to every taggable resource this module creates.
  # Replaces the embedded provider default_tags.
  tags = merge(
    {
      Orchestrator = "Terraform"
      Artifact     = "Red-Bucket"
      Project      = var.project_name
    },
    var.additional_tags
  )

  # ---------------------------------------------------------------------------
  # Website content upload
  # Used by: aws_s3_object.website_objects (s3_website.tf)
  # How: website_files and website_content_types build website_objects, a map
  #      of relative path => Content-Type that the resource iterates with
  #      for_each (each.key is the object key, each.value its Content-Type).
  # ---------------------------------------------------------------------------

  # Recursive match so nested folders (css/, js/, assets/, ...) are uploaded.
  website_files = var.enable_static_website ? fileset(var.website_path, "**") : toset([])

  # Content-Type by lower-cased file extension. Text types carry an explicit
  # UTF-8 charset so browsers don't have to guess. Anything not listed falls
  # back to application/octet-stream.
  website_content_types = {
    html        = "text/html; charset=utf-8"
    htm         = "text/html; charset=utf-8"
    css         = "text/css; charset=utf-8"
    js          = "text/javascript; charset=utf-8"
    mjs         = "text/javascript; charset=utf-8"
    txt         = "text/plain; charset=utf-8"
    csv         = "text/csv; charset=utf-8"
    md          = "text/markdown; charset=utf-8"
    xml         = "application/xml"
    json        = "application/json"
    map         = "application/json"
    webmanifest = "application/manifest+json"
    wasm        = "application/wasm"
    pdf         = "application/pdf"
    svg         = "image/svg+xml"
    ico         = "image/x-icon"
    png         = "image/png"
    jpg         = "image/jpeg"
    jpeg        = "image/jpeg"
    gif         = "image/gif"
    webp        = "image/webp"
    avif        = "image/avif"
    woff        = "font/woff"
    woff2       = "font/woff2"
    ttf         = "font/ttf"
    otf         = "font/otf"
    mp4         = "video/mp4"
    webm        = "video/webm"
    mp3         = "audio/mpeg"
  }

  # Relative path => Content-Type. The extension is taken from the file name
  # only ([^./]), so "v1.2/LICENSE" has no extension, and files without one
  # fall back cleanly instead of failing the regex.
  website_objects = {
    for file in local.website_files : file => lookup(
      local.website_content_types,
      lower(try(regex("\\.([^./]+)$", file)[0], "")),
      "application/octet-stream"
    )
  }

  # ---------------------------------------------------------------------------
  # Index page and folder URLs
  # Used by: aws_cloudfront_function.index_rewrite (s3_website.tf),
  #          the function_association block in
  #          aws_cloudfront_distribution.distribution (s3_website.tf)
  # How: create_index_rewrite is the count on the function and the for_each
  #      on the function_association; index_file_name is passed into
  #      functions/index_rewrite.js.tftpl through templatefile().
  # ---------------------------------------------------------------------------

  # File name served for folder URLs: /docs/ -> /docs/<index_file_name>.
  # index_document may be a path (app/home.html); folders use only its name.
  index_file_name = basename(var.index_document)

  # The rewrite function and the Lambda@Edge auth function would both need the
  # viewer-request event, and CloudFront allows only one there. With auth on,
  # the auth function is responsible for rewriting folder URLs itself.
  create_index_rewrite = var.enable_static_website && var.enable_index_rewrite && !var.enable_authentication

  # ---------------------------------------------------------------------------
  # Error pages
  # Used by: the custom_error_response dynamic block in
  #          aws_cloudfront_distribution.distribution (s3_website.tf)
  # How: error_responses is the block's for_each; each entry becomes one
  #      custom_error_response. default_error_responses is only read here,
  #      as the fallback when var.custom_error_responses is null.
  # ---------------------------------------------------------------------------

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

  # var.custom_error_responses when set ([] means no error pages), otherwise
  # the defaults above.
  error_responses = var.custom_error_responses != null ? var.custom_error_responses : local.default_error_responses
}
