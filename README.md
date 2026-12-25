# Red Bucket

## [![Red Bucket Module](https://github.com/RussellGilmore/red-bucket/actions/workflows/module-test.yml/badge.svg?branch=main)](https://github.com/RussellGilmore/red-bucket/actions/workflows/module-test.yml)

A practical S3 bucket module — private and encrypted by default, with an
optional secure static-website mode fronted by CloudFront over HTTPS.

**Requirements:**

1. Terraform >= 1.17.0
2. Trivy >= 0.77.0

Trivy can be installed via Homebrew on macOS with the command:

```bash
brew install aquasecurity/trivy/trivy
```

## Security posture

- All public access blocked; SSE-S3 encryption and versioning always on
- `force_destroy` defaults to `false`
- Static-website mode uses CloudFront Origin Access Control (OAC) with a
  distribution-scoped bucket policy — the bucket is never publicly readable
- HTTPS enforced with an ACM-managed certificate (TLS 1.2_2021 minimum)
- Scanned with Trivy and gitleaks; integration-tested with Terratest
-

## Features

- Creates a private, versioned, encrypted S3 bucket with all public access
  blocked
- HTTPS enforced with an ACM-managed ECDSA P-384 certificate (TLS 1.2_2021
  minimum)
- `force_destroy` defaults to false to guard against accidental data loss
- Optionally serves the bucket as a static website behind CloudFront over HTTPS
- Uses CloudFront Origin Access Control (OAC) so the bucket is never publicly
  readable
- Provisions and validates an ACM certificate via DNS for the website domain
- Optionally enables Lambda@Edge authentication on the distribution
- Optional opt-in CloudFront access logging to an S3 bucket you provide
- Configurable tags applied across all resource

## Usage

A private bucket — see [`examples/complete`](./examples/complete):

```hcl
provider "aws" {
  region = "us-east-1"
}

module "bucket" {
  source = "RussellGilmore/red-bucket/aws"
  version = "~> 3.0"

  project_name = "my-project"
  bucket_name  = "data"
}
```

### Static website

Serves a folder of static files over HTTPS at a subdomain you own. The bucket
stays private: CloudFront reads it through Origin Access Control (OAC), and the
site is the only public entry point. See
[`examples/static-website`](./examples/static-website).

**Before you start:**

- A Route 53 public hosted zone for your apex domain (e.g. `example.com`) in the
  same AWS account
- Your site built into a folder, e.g. `dist/`, with a `404.html` alongside
  `index.html`

```text
dist/
├── index.html
├── 404.html
├── css/
│   └── site.css
└── docs/
    └── index.html
```

```hcl
terraform {
  required_version = ">= 1.17.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.75.0"
    }
  }
}

# CloudFront only accepts ACM certificates from us-east-1, so the provider
# passed to this module must be in us-east-1.
provider "aws" {
  region = "us-east-1"
}

module "website" {
  source  = "RussellGilmore/red-bucket/aws"
  version = "~> 3.0"

  project_name = "my-project"
  bucket_name  = "site"

  enable_static_website = true
  apex_domain           = "example.com"
  record_name           = "www.example.com"
  website_path          = "${path.module}/dist"

  additional_tags = {
    Environment = "production"
  }
}

output "website_url" {
  value = module.website.website_url
}

output "cloudfront_distribution_id" {
  value = module.website.cloudfront_distribution_id
}
```

**Deploy:**

```bash
terraform init
terraform apply
```

The first apply waits for ACM to validate the certificate and for CloudFront to
deploy the distribution, which can take several minutes. When it finishes,
`website_url` is the site's address (`https://www.example.com`).

**Update the site:** rebuild into `dist/`, apply again, then invalidate the
CloudFront cache. Only files whose contents changed are uploaded; the
invalidation makes visitors see the new version right away instead of after the
cache expires (up to an hour by default).

```bash
terraform apply
aws cloudfront create-invalidation \
  --distribution-id "$(terraform output -raw cloudfront_distribution_id)" \
  --paths "/*"
```

**Things to know:**

- **Public by design.** Anyone can read the site. To require sign-in, set
  `enable_authentication = true` and pass a Lambda@Edge function's versioned ARN
  as `auth_lambda_arn`. See [With authentication](#with-authentication).
- **`record_name` must be a subdomain.** The module creates a CNAME record,
  which can't live at the apex of a zone.
- **Everything under `website_path` is uploaded**, including subfolders and
  hidden files. Point it at your build output, not your project root, and use
  `${path.module}` so the path doesn't depend on where Terraform runs.
- **Content types are set automatically** from file extensions (HTML, CSS, JS,
  JSON, SVG, fonts, images and more), and text assets are served
  gzip-compressed.
- **Folder URLs work.** `/docs/` serves `/docs/index.html`, and `/docs`
  redirects to `/docs/`. See
  [Index page and folder URLs](#index-page-and-folder-urls).
- **Add a `404.html`** to your site. Missing pages serve it with a 404 status.
  See [Error pages](#error-pages).
- **Viewers are restricted to the United States.**
- **Access logging is optional:** set `logging_bucket` to an S3 bucket that
  accepts CloudFront logs.

#### Index page and folder URLs

`index_document` sets the page served for the site root. It defaults to
`index.html` and can be renamed or placed in a folder (`app/home.html`), with no
leading slash.

A CloudFront Function handles folder URLs, using the file name of
`index_document`:

| Request      | Served                                      |
| ------------ | ------------------------------------------- |
| `/`          | `/index.html` (the full `index_document`)   |
| `/docs/`     | `/docs/index.html`                          |
| `/docs`      | 301 redirect to `/docs/`, query string kept |
| `/css/a.css` | `/css/a.css`, unchanged                     |

The redirect keeps relative links in the page resolving against `/docs/`. A path
whose last segment contains a dot (`/v1.2`) is treated as a file, so link to
such folders with a trailing slash (`/v1.2/`).

Set `enable_index_rewrite = false` to turn this off, for example for a
single-page app.

#### Error pages

Because CloudFront can read objects but not list the bucket, S3 returns 403 for
a missing file, not 404. By default the module maps both codes to your 404 page:

| S3 response | Served                 |
| ----------- | ---------------------- |
| 403         | `/404.html` with a 404 |
| 404         | `/404.html` with a 404 |

If the page doesn't exist in the bucket, visitors get CloudFront's plain error
instead. To use different pages, set `custom_error_responses`; set it to `[]`
for no custom error pages.

```hcl
  custom_error_responses = [
    { error_code = 403, response_code = 404, response_page_path = "/errors/not-found.html" },
    { error_code = 404, response_code = 404, response_page_path = "/errors/not-found.html" },
  ]
```

#### Single-page apps

For an app whose router handles every path, serve `index.html` for anything that
isn't a file and turn off the folder rewrite:

```hcl
  enable_index_rewrite = false

  custom_error_responses = [
    { error_code = 403, response_code = 200, response_page_path = "/index.html" },
    { error_code = 404, response_code = 200, response_page_path = "/index.html" },
  ]
```

#### With authentication

- CloudFront allows one edge function on the viewer-request event, and the auth
  function takes it, so the folder rewrite isn't created. Your auth function
  should rewrite folder URLs itself after authorizing the request (append
  `index.html` to paths ending in `/`).
- Error pages default to `/403.html` (403) and `/404.html` (404). S3 still
  returns 403 for missing files, so a broken link shows the 403 page.
- If your auth function redirects denied visitors to `/403.html`, let
  `/403.html` and the files it loads through without authentication, or the
  browser will loop.

<!-- prettier-ignore-start -->
<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.17.0 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | >= 6.75.0 |

## Providers

| Name | Version |
| ---- | ------- |
| <a name="provider_aws"></a> [aws](#provider\_aws) | >= 6.75.0 |

## Modules

No modules.

## Resources

| Name | Type |
| ---- | ---- |
| [aws_acm_certificate.public_cert](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/acm_certificate) | resource |
| [aws_acm_certificate_validation.public_cert_validation](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/acm_certificate_validation) | resource |
| [aws_cloudfront_distribution.distribution](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudfront_distribution) | resource |
| [aws_cloudfront_function.index_rewrite](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudfront_function) | resource |
| [aws_cloudfront_origin_access_control.default](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudfront_origin_access_control) | resource |
| [aws_route53_record.public_cert_validation](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/route53_record) | resource |
| [aws_route53_record.record](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/route53_record) | resource |
| [aws_s3_bucket.red_bucket](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket) | resource |
| [aws_s3_bucket_policy.bucket_policy](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_policy) | resource |
| [aws_s3_bucket_public_access_block.s3_public_access_block](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_public_access_block) | resource |
| [aws_s3_bucket_server_side_encryption_configuration.s3_encryption](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_server_side_encryption_configuration) | resource |
| [aws_s3_bucket_versioning.s3_versioning](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_versioning) | resource |
| [aws_s3_object.website_objects](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_object) | resource |
| [aws_caller_identity.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity) | data source |
| [aws_partition.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/partition) | data source |
| [aws_region.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/region) | data source |
| [aws_route53_zone.zone](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/route53_zone) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_additional_tags"></a> [additional\_tags](#input\_additional\_tags) | Additional tags to apply to all resources created by this module. | `map(string)` | `{}` | no |
| <a name="input_apex_domain"></a> [apex\_domain](#input\_apex\_domain) | Apex domain whose Route53 hosted zone holds the website records. Required when enable\_static\_website is true. | `string` | `""` | no |
| <a name="input_auth_lambda_arn"></a> [auth\_lambda\_arn](#input\_auth\_lambda\_arn) | ARN of a Lambda@Edge function for viewer-request authentication. Must be set when enable\_authentication is true. | `string` | `""` | no |
| <a name="input_bucket_name"></a> [bucket\_name](#input\_bucket\_name) | Name of the S3 bucket (combined with project\_name). | `string` | n/a | yes |
| <a name="input_custom_error_responses"></a> [custom\_error\_responses](#input\_custom\_error\_responses) | CloudFront custom error responses. When null, 403 and 404 both serve /404.html with a 404 status (S3 returns 403 for missing objects); with enable\_authentication, 403 serves /403.html (403) and 404 serves /404.html (404). Set [] for no custom error pages. | <pre>list(object({<br/>    error_code         = number<br/>    response_code      = optional(number)<br/>    response_page_path = optional(string)<br/>  }))</pre> | `null` | no |
| <a name="input_enable_authentication"></a> [enable\_authentication](#input\_enable\_authentication) | Enable Lambda@Edge-based authentication on the CloudFront distribution. | `bool` | `false` | no |
| <a name="input_enable_index_rewrite"></a> [enable\_index\_rewrite](#input\_enable\_index\_rewrite) | Serve the index document for folder URLs (/docs/ -> /docs/<index file>) and 301-redirect extensionless paths to a trailing slash (/docs -> /docs/), using a CloudFront Function. Not created when enable\_authentication is true, because the auth function owns the viewer-request event. Set false for single-page apps. | `bool` | `true` | no |
| <a name="input_enable_static_website"></a> [enable\_static\_website](#input\_enable\_static\_website) | Create the CloudFront + ACM + Route53 resources needed to serve the bucket as a secure static website. | `bool` | `false` | no |
| <a name="input_force_destroy"></a> [force\_destroy](#input\_force\_destroy) | Allow Terraform to destroy the bucket even when it contains objects. Defaults to false to protect against accidental data loss; set true for ephemeral or test buckets. | `bool` | `false` | no |
| <a name="input_index_document"></a> [index\_document](#input\_index\_document) | Object served for the site root, as a path in the bucket without a leading slash (e.g. index.html or app/home.html). Folder URLs serve its file name from that folder: /docs/ serves /docs/<file name>. | `string` | `"index.html"` | no |
| <a name="input_logging_bucket"></a> [logging\_bucket](#input\_logging\_bucket) | Domain name of an S3 bucket to receive CloudFront access logs (e.g. my-logs.s3.amazonaws.com). When empty, access logging is disabled. The bucket must have ACLs enabled and grant the awslogsdelivery account write access. | `string` | `""` | no |
| <a name="input_logging_prefix"></a> [logging\_prefix](#input\_logging\_prefix) | Object key prefix for CloudFront access logs within logging\_bucket. | `string` | `"cloudfront/"` | no |
| <a name="input_project_name"></a> [project\_name](#input\_project\_name) | Project name used for resource naming and the Project tag. | `string` | n/a | yes |
| <a name="input_record_name"></a> [record\_name](#input\_record\_name) | Fully-qualified record name for the website (e.g. app.example.com). Required when enable\_static\_website is true. | `string` | `""` | no |
| <a name="input_website_path"></a> [website\_path](#input\_website\_path) | Path to the static website content to upload. | `string` | `"../site"` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_cloudfront_distribution_id"></a> [cloudfront\_distribution\_id](#output\_cloudfront\_distribution\_id) | CloudFront distribution ID, used for cache invalidations. Null when enable\_static\_website is false. |
| <a name="output_cloudfront_domain_name"></a> [cloudfront\_domain\_name](#output\_cloudfront\_domain\_name) | CloudFront distribution domain name (*.cloudfront.net). Null when enable\_static\_website is false. |
| <a name="output_red_bucket_name"></a> [red\_bucket\_name](#output\_red\_bucket\_name) | The S3 bucket for storing whatever you want |
| <a name="output_website_record"></a> [website\_record](#output\_website\_record) | Route 53 record name for the website. Null when enable\_static\_website is false. |
| <a name="output_website_url"></a> [website\_url](#output\_website\_url) | Website URL (https://<record\_name>). Null when enable\_static\_website is false. |
<!-- END_TF_DOCS -->
<!-- prettier-ignore-end -->
