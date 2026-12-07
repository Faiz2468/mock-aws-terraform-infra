mock_provider "aws" {}

variables {
  name_prefix = "test"
}

run "bucket_names_use_the_prefix" {
  command = plan

  assert {
    condition     = aws_s3_bucket.app_data.bucket == "test-app-data"
    error_message = "App data bucket name must start with the name prefix"
  }

  assert {
    condition     = aws_s3_bucket.access_logs.bucket == "test-access-logs"
    error_message = "Access logs bucket name must start with the name prefix"
  }
}

run "buckets_have_versioning_enabled" {
  command = plan

  assert {
    condition     = one(aws_s3_bucket_versioning.app_data.versioning_configuration).status == "Enabled"
    error_message = "App data bucket must have versioning enabled"
  }

  assert {
    condition     = one(aws_s3_bucket_versioning.access_logs.versioning_configuration).status == "Enabled"
    error_message = "Access logs bucket must have versioning enabled"
  }
}

run "buckets_block_all_public_access" {
  command = plan

  assert {
    condition = alltrue([
      aws_s3_bucket_public_access_block.app_data.block_public_acls,
      aws_s3_bucket_public_access_block.app_data.block_public_policy,
      aws_s3_bucket_public_access_block.app_data.ignore_public_acls,
      aws_s3_bucket_public_access_block.app_data.restrict_public_buckets,
    ])
    error_message = "App data bucket must block all public access"
  }

  assert {
    condition = alltrue([
      aws_s3_bucket_public_access_block.access_logs.block_public_acls,
      aws_s3_bucket_public_access_block.access_logs.block_public_policy,
      aws_s3_bucket_public_access_block.access_logs.ignore_public_acls,
      aws_s3_bucket_public_access_block.access_logs.restrict_public_buckets,
    ])
    error_message = "Access logs bucket must block all public access"
  }
}

run "buckets_are_encrypted_with_aes256" {
  command = plan

  assert {
    condition     = one(one(aws_s3_bucket_server_side_encryption_configuration.app_data.rule).apply_server_side_encryption_by_default).sse_algorithm == "AES256"
    error_message = "App data bucket must use AES256 server-side encryption"
  }

  assert {
    condition     = one(one(aws_s3_bucket_server_side_encryption_configuration.access_logs.rule).apply_server_side_encryption_by_default).sse_algorithm == "AES256"
    error_message = "Access logs bucket must use AES256 server-side encryption"
  }
}

run "app_data_access_logging_is_configured" {
  command = plan

  assert {
    condition     = aws_s3_bucket_logging.app_data.target_prefix == "app-data-access-logs/"
    error_message = "App data bucket must send access logs under the expected prefix"
  }
}
