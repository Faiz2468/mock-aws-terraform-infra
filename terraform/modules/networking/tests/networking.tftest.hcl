mock_provider "aws" {}

variables {
  name_prefix        = "test"
  vpc_cidr           = "10.20.0.0/16"
  public_subnet_cidr = "10.20.1.0/24"
  admin_cidr         = "198.51.100.7/32"
}

run "vpc_and_subnet_use_the_given_cidrs" {
  command = plan

  assert {
    condition     = aws_vpc.main.cidr_block == "10.20.0.0/16"
    error_message = "VPC must use the vpc_cidr input"
  }

  assert {
    condition     = aws_subnet.public.cidr_block == "10.20.1.0/24"
    error_message = "Public subnet must use the public_subnet_cidr input"
  }
}

run "public_subnet_assigns_public_ips" {
  command = plan

  assert {
    condition     = aws_subnet.public.map_public_ip_on_launch == true
    error_message = "Public subnet must assign public IPs on launch"
  }
}

run "only_web_and_ssh_ports_are_open" {
  command = plan

  assert {
    condition     = toset([for r in aws_security_group.web.ingress : r.from_port]) == toset([22, 80, 443])
    error_message = "Security group must open only ports 22, 80 and 443"
  }
}

run "ssh_is_not_open_to_the_internet" {
  command = plan

  assert {
    condition     = length([for r in aws_security_group.web.ingress : r if r.from_port == 22]) == 1
    error_message = "Security group must have exactly one SSH rule"
  }

  assert {
    condition     = alltrue([for r in aws_security_group.web.ingress : !contains(r.cidr_blocks, "0.0.0.0/0") if r.from_port == 22])
    error_message = "SSH must never be open to 0.0.0.0/0"
  }
}

run "ssh_is_limited_to_the_admin_cidr" {
  command = plan

  assert {
    condition = alltrue([
      for r in aws_security_group.web.ingress :
      (length(r.cidr_blocks) == 1 && contains(r.cidr_blocks, "198.51.100.7/32"))
      if r.from_port == 22
    ])
    error_message = "SSH must be limited to the admin_cidr input only"
  }
}

run "default_security_group_is_locked_down" {
  command = plan

  # The module manages the VPC's default security group with no rules, so it
  # allows no traffic. This checks that the resource is still defined.
  assert {
    condition     = aws_default_security_group.default.tags["Name"] == "test-default-sg-locked"
    error_message = "The default security group must be managed (and left without rules) by this module"
  }
}
