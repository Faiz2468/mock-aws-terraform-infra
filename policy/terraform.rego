package main

import rego.v1

# Only look at resources the plan creates or updates.
managed contains rc if {
	some rc in input.resource_changes
	some action in rc.change.actions
	action in {"create", "update"}
}

of_type(t) := {rc | some rc in managed; rc.type == t}

# --- Rule 1: SSH must never be open to the whole internet -----------------
deny contains msg if {
	some rc in of_type("aws_security_group")
	some rule in rc.change.after.ingress
	rule.from_port <= 22
	rule.to_port >= 22
	"0.0.0.0/0" in rule.cidr_blocks
	msg := sprintf("%s: SSH (port 22) must not be open to 0.0.0.0/0", [rc.address])
}

# --- Rule 2: EC2 instances must enforce IMDSv2 ----------------------------
deny contains msg if {
	some rc in of_type("aws_instance")
	not imdsv2(rc)
	msg := sprintf("%s: instance must enforce IMDSv2 (metadata_options.http_tokens = required)", [rc.address])
}

imdsv2(rc) if {
	some opts in rc.change.after.metadata_options
	opts.http_tokens == "required"
}

# --- Rule 3: EC2 root volumes must be encrypted ---------------------------
deny contains msg if {
	some rc in of_type("aws_instance")
	not root_encrypted(rc)
	msg := sprintf("%s: root volume must be encrypted", [rc.address])
}

root_encrypted(rc) if {
	some vol in rc.change.after.root_block_device
	vol.encrypted == true
}

# --- Rule 4: main resources must carry a Name tag -------------------------
named_types := {
	"aws_instance",
	"aws_vpc",
	"aws_subnet",
	"aws_security_group",
	"aws_internet_gateway",
	"aws_route_table",
	"aws_s3_bucket",
}

deny contains msg if {
	some rc in managed
	rc.type in named_types
	not rc.change.after.tags.Name
	msg := sprintf("%s: missing required Name tag", [rc.address])
}

# --- Rule 5: only small, cheap instance types are allowed -----------------
allowed_instance_types := {"t2.micro", "t3.micro"}

deny contains msg if {
	some rc in of_type("aws_instance")
	not rc.change.after.instance_type in allowed_instance_types
	msg := sprintf("%s: instance type %s is not in the allowed list", [rc.address, rc.change.after.instance_type])
}
