mock_provider "aws" {}

variables {
  name_prefix   = "test"
  s3_bucket_arn = "arn:aws:s3:::test-app-bucket"
}

run "resource_names_use_the_prefix" {
  command = plan

  assert {
    condition     = aws_iam_role.ec2_app_role.name == "test-ec2-role"
    error_message = "Role name must be built from name_prefix"
  }

  assert {
    condition     = aws_iam_policy.s3_read_write.name == "test-s3-access"
    error_message = "Policy name must be built from name_prefix"
  }

  assert {
    condition     = aws_iam_instance_profile.ec2_app_profile.name == "test-ec2-profile"
    error_message = "Instance profile name must be built from name_prefix"
  }
}

run "role_can_only_be_assumed_by_ec2" {
  command = plan

  assert {
    condition     = length(jsondecode(aws_iam_role.ec2_app_role.assume_role_policy).Statement) == 1
    error_message = "Trust policy must have exactly one statement"
  }

  assert {
    condition     = jsondecode(aws_iam_role.ec2_app_role.assume_role_policy).Statement[0].Principal.Service == "ec2.amazonaws.com"
    error_message = "Only the EC2 service may assume this role"
  }

  assert {
    condition     = jsondecode(aws_iam_role.ec2_app_role.assume_role_policy).Statement[0].Action == "sts:AssumeRole"
    error_message = "Trust policy must only allow sts:AssumeRole"
  }
}

run "policy_only_allows_the_expected_s3_actions" {
  command = plan

  assert {
    condition = toset(flatten([
      for s in jsondecode(aws_iam_policy.s3_read_write.policy).Statement : s.Action
    ])) == toset(["s3:GetObject", "s3:PutObject", "s3:ListBucket"])
    error_message = "Policy must allow only GetObject, PutObject and ListBucket"
  }

  assert {
    condition = alltrue([
      for s in jsondecode(aws_iam_policy.s3_read_write.policy).Statement : s.Effect == "Allow"
    ])
    error_message = "Policy must only contain Allow statements"
  }
}

run "policy_has_no_wildcard_actions" {
  command = plan

  assert {
    condition = alltrue(flatten([
      for s in jsondecode(aws_iam_policy.s3_read_write.policy).Statement :
      [for a in s.Action : !strcontains(a, "*")]
    ]))
    error_message = "Policy actions must never use wildcards"
  }
}

run "policy_is_scoped_to_the_given_bucket" {
  command = plan

  assert {
    condition = toset(flatten([
      for s in jsondecode(aws_iam_policy.s3_read_write.policy).Statement : s.Resource
    ])) == toset(["arn:aws:s3:::test-app-bucket", "arn:aws:s3:::test-app-bucket/*"])
    error_message = "Policy must be scoped to the given bucket and its objects only"
  }

  assert {
    condition = !contains(flatten([
      for s in jsondecode(aws_iam_policy.s3_read_write.policy).Statement : s.Resource
    ]), "*")
    error_message = "Policy must never use a bare wildcard resource"
  }
}

run "policy_and_profile_are_attached_to_the_role" {
  command = plan

  assert {
    condition     = aws_iam_role_policy_attachment.attach_s3_policy.role == "test-ec2-role"
    error_message = "The S3 policy must be attached to the EC2 role"
  }

  assert {
    condition     = aws_iam_instance_profile.ec2_app_profile.role == "test-ec2-role"
    error_message = "The instance profile must use the EC2 role"
  }
}
