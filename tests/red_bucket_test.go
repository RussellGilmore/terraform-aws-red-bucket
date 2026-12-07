package test

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/aws/aws-sdk-go-v2/aws"
	"github.com/aws/aws-sdk-go-v2/config"
	"github.com/aws/aws-sdk-go-v2/service/s3"
	"github.com/gruntwork-io/terratest/modules/random"
	"github.com/gruntwork-io/terratest/modules/terraform"
	test_structure "github.com/gruntwork-io/terratest/modules/test-structure"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

var (
	awsRegion   = os.Getenv("AWS_REGION")
	projectName = "red-bucket-test"
	bucketName  = strings.ToLower(random.UniqueId())
	apexDomain  = os.Getenv("APEX_DOMAIN")
	recordName  = fmt.Sprintf("%s.%s", strings.ToLower(random.UniqueId()), apexDomain)
	opts        = &terraform.Options{
		TerraformDir: "../examples/static-website",
		Vars: map[string]interface{}{
			"region":       awsRegion,
			"project_name": projectName,
			"bucket_name":  bucketName,
			"apex_domain":  apexDomain,
			"record_name":  recordName,
		},
	}
)

// testSiteFiles is the test site layout and the Content-Type each object must
// be uploaded with. It covers nested folders, an upper-case extension, a
// dotted directory name, and files with no or an unknown extension.
var testSiteFiles = map[string]string{
	"index.html":        "text/html; charset=utf-8",
	"css/style.css":     "text/css; charset=utf-8",
	"js/app.js":         "text/javascript; charset=utf-8",
	"js/vendor/lib.mjs": "text/javascript; charset=utf-8",
	"data/config.json":  "application/json",
	"img/logo.svg":      "image/svg+xml",
	"img/Photo.PNG":     "image/png",
	"fonts/inter.woff2": "font/woff2",
	"favicon.ico":       "image/x-icon",
	"robots.txt":        "text/plain; charset=utf-8",
	"LICENSE":           "application/octet-stream",
	"v1.2/CHANGELOG":    "application/octet-stream",
	"archive/blob.xyz":  "application/octet-stream",
}

// Destroy the terraform code
func destroyTerraform(t *testing.T, ctx context.Context) {
	terraform.DestroyContext(t, ctx, opts)
}

// Deploy the terraform code
func deployTerraform(t *testing.T, ctx context.Context) {
	_, err := terraform.InitAndApplyContextE(t, ctx, opts)
	if err != nil {
		terraform.ApplyContext(t, ctx, opts)
	}
}

func verifyRedBucketNames(t *testing.T, ctx context.Context) {
	actualBucketName := terraform.OutputContext(t, ctx, opts, "red_bucket_name")
	expectedBucketName := projectName + "-" + bucketName + "-s3"
	assert.Equal(t, expectedBucketName, actualBucketName)
}

// createTestSite writes every file in testSiteFiles under dir, creating the
// nested folders as it goes.
func createTestSite(t *testing.T, dir string) {
	for rel := range testSiteFiles {
		path := filepath.Join(dir, filepath.FromSlash(rel))
		require.NoError(t, os.MkdirAll(filepath.Dir(path), 0o755))
		require.NoError(t, os.WriteFile(path, fmt.Appendf(nil, "red-bucket fixture: %s\n", rel), 0o644))
	}
}

func newS3Client(t *testing.T, ctx context.Context) *s3.Client {
	var loadOpts []func(*config.LoadOptions) error
	if awsRegion != "" {
		loadOpts = append(loadOpts, config.WithRegion(awsRegion))
	}
	cfg, err := config.LoadDefaultConfig(ctx, loadOpts...)
	require.NoError(t, err)
	return s3.NewFromConfig(cfg)
}

// verifyWebsiteObjects checks that the bucket holds exactly the test site's
// files (nested folders included) and that each has the expected Content-Type.
func verifyWebsiteObjects(t *testing.T, ctx context.Context) {
	bucket := terraform.OutputContext(t, ctx, opts, "red_bucket_name")
	client := newS3Client(t, ctx)

	var actualKeys []string
	paginator := s3.NewListObjectsV2Paginator(client, &s3.ListObjectsV2Input{
		Bucket: aws.String(bucket),
	})
	for paginator.HasMorePages() {
		page, err := paginator.NextPage(ctx)
		require.NoError(t, err)
		for _, obj := range page.Contents {
			actualKeys = append(actualKeys, aws.ToString(obj.Key))
		}
	}

	expectedKeys := make([]string, 0, len(testSiteFiles))
	for key := range testSiteFiles {
		expectedKeys = append(expectedKeys, key)
	}
	assert.ElementsMatch(t, expectedKeys, actualKeys,
		"bucket should hold exactly the test site files, nested folders included")

	for key, want := range testSiteFiles {
		t.Run(key, func(t *testing.T) {
			out, err := client.HeadObject(ctx, &s3.HeadObjectInput{
				Bucket: aws.String(bucket),
				Key:    aws.String(key),
			})
			require.NoError(t, err)
			assert.Equal(t, want, aws.ToString(out.ContentType))
		})
	}
}

// Test the red bucket terraform module
func TestRedBucket(t *testing.T) {
	ctx := t.Context()

	// Build the test site in a temp dir so the bundled example site is never
	// touched. Go removes it only after the deferred destroy has run, so the
	// files still exist when destroy evaluates fileset().
	siteDir := t.TempDir()
	opts.Vars["website_path"] = siteDir

	defer test_structure.RunTestStage(t, "terraform_destroy", func() {
		destroyTerraform(t, ctx)
	})

	test_structure.RunTestStage(t, "terraform_init_and_apply", func() {
		createTestSite(t, siteDir)
		deployTerraform(t, ctx)
	})

	test_structure.RunTestStage(t, "validate_red_bucket_names", func() {
		verifyRedBucketNames(t, ctx)
	})

	test_structure.RunTestStage(t, "validate_website_objects", func() {
		verifyWebsiteObjects(t, ctx)
	})
}
