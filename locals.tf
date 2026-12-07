locals {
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
}
