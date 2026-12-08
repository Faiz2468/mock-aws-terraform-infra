mock_provider "aws" {}

variables {
  name_prefix          = "test"
  subnet_id            = "subnet-0123456789abcdef0"
  security_group_id    = "sg-0123456789abcdef0"
  iam_instance_profile = "test-ec2-profile"
}

run "instance_name_uses_the_prefix" {
  command = plan

  assert {
    condition     = aws_instance.app_server.tags["Name"] == "test-app-server"
    error_message = "Instance Name tag must be built from name_prefix"
  }
}

run "instance_is_wired_to_the_given_inputs" {
  command = plan

  assert {
    condition     = aws_instance.app_server.subnet_id == "subnet-0123456789abcdef0"
    error_message = "Instance must launch into the given subnet"
  }

  assert {
    condition     = toset(aws_instance.app_server.vpc_security_group_ids) == toset(["sg-0123456789abcdef0"])
    error_message = "Instance must use only the given security group"
  }

  assert {
    condition     = aws_instance.app_server.iam_instance_profile == "test-ec2-profile"
    error_message = "Instance must use the given IAM instance profile"
  }
}

run "instance_type_defaults_to_t2_micro" {
  command = plan

  assert {
    condition     = aws_instance.app_server.instance_type == "t2.micro"
    error_message = "Instance type must default to t2.micro"
  }
}

run "instance_type_can_be_overridden" {
  command = plan

  variables {
    instance_type = "t3.small"
  }

  assert {
    condition     = aws_instance.app_server.instance_type == "t3.small"
    error_message = "Instance type must follow the instance_type input"
  }
}

run "imds_v2_is_enforced" {
  command = plan

  assert {
    condition     = aws_instance.app_server.metadata_options[0].http_tokens == "required"
    error_message = "IMDSv2 must be required (http_tokens = required)"
  }

  assert {
    condition     = aws_instance.app_server.metadata_options[0].http_put_response_hop_limit == 1
    error_message = "Metadata hop limit must stay at 1"
  }
}

run "root_volume_is_encrypted_gp3" {
  command = plan

  assert {
    condition     = aws_instance.app_server.root_block_device[0].encrypted == true
    error_message = "Root volume must be encrypted"
  }

  assert {
    condition     = aws_instance.app_server.root_block_device[0].volume_type == "gp3"
    error_message = "Root volume must be gp3"
  }
}

run "monitoring_and_ebs_optimization_are_on" {
  command = plan

  assert {
    condition     = aws_instance.app_server.monitoring == true
    error_message = "Detailed monitoring must be enabled"
  }

  assert {
    condition     = aws_instance.app_server.ebs_optimized == true
    error_message = "EBS optimization must be enabled"
  }
}
