# Mock-AWS Infrastructure with Terraform + MiniStack

Infrastructure-as-Code project provisioning a mock AWS environment - VPC,
subnets, security groups, IAM roles, S3, and EC2 - entirely on free,
open-source tooling.

## Why this exists

This repo demonstrates a structure without needing a paid AWS account: every
resource here would deploy identically against real AWS by swapping the
provider `endpoints` block.

## Stack

- **[MiniStack](https://github.com/ministackorg/ministack)** - free,
  MIT-licensed local AWS emulator (S3, EC2, IAM, VPC, and 50+ other
  services on one Docker image)
- **Terraform** - infrastructure as code, with `terraform test` suites
- **GitHub Actions** - CI pipeline running `terraform fmt`, `validate`,
  `terraform test`, `tflint`, `tfsec`, and `checkov` on every PR
- **OPA / Conftest** - custom Rego policies that gate the Terraform plan in CI
- **terraform-docs** - generates each module's inputs, outputs and resources reference from its code

## Architecture
```
             Internet Gateway
                    |
             Route Table (public)
                    |
            VPC (10.0.0.0/16) -- Public Subnet (10.0.1.0/24)
                    |
            Security Group (80/443/22)
                    |
           EC2 Instance ---- IAM Role ---- S3 Bucket
           (t2.micro, app) (least-priv) (app data)
                    |
           S3 Access Logs Bucket
```

## Testing

The storage and networking modules have `terraform test` suites in each
module's `tests/` folder. They use a mock AWS provider, so they run in
seconds with no emulator, Docker or cloud account, and they only plan, so
nothing is ever created.

**Storage module (5 tests):** bucket names use the prefix, versioning is
enabled, all four public access block settings are on, AES256 encryption is
configured, and access logging points at the expected prefix.

**Networking module (6 tests):** the VPC and subnet use the CIDRs passed in,
the public subnet assigns public IPs, only ports 22, 80 and 443 are open,
SSH is never open to `0.0.0.0/0`, SSH is limited to the admin CIDR, and the
VPC's default security group stays locked down.

Run them locally:

```bash
cd terraform/modules/storage
terraform init
terraform test

cd ../networking
terraform init
terraform test
```

The tests are checked by breaking the code on purpose: setting
`block_public_acls` to `false` fails the storage test, and opening the SSH
rule to `0.0.0.0/0` fails two networking tests. CI runs both suites on every
push and pull request, on Terraform 1.7.5.

## Security scanning

CI runs [tfsec](https://github.com/aquasecurity/tfsec) and
[Checkov](https://github.com/bridgecrewio/checkov) on every push to catch
misconfigurations before they'd ever reach a real AWS account. Checkov
currently reports 52 passed, 0 failed and 13 skipped checks, and every skip
has a written reason next to the resource it applies to.

**Fixed:**
- SSH restricted to a specific admin CIDR (not open to the internet)
- S3 buckets: public access blocked, server-side encryption enabled,
  versioning enabled, access logging enabled to a dedicated log bucket
- EC2: root volume encrypted, IMDSv2 enforced (blocks unauthenticated
  metadata service access), detailed monitoring and EBS optimization enabled
- VPC default security group locked down (no rules, so no traffic)
- Security group egress rule has an explicit description

**Accepted risk (documented inline with `#tfsec:ignore`, `#checkov:skip` and comments):**
- Public HTTP/HTTPS ingress - intentional, this is a public-facing web
  server
- Public IP on the public subnet - intentional for the same reason
- Unrestricted egress - acceptable for this demo; a real deployment
  would scope this to required destinations
- No VPC flow logs - would need a CloudWatch log group + IAM role;
  omitted to avoid infra MiniStack can't exercise
- SSE-S3 (AES256) instead of a customer-managed KMS key - adequate for
  this environment; a production deployment would add a dedicated KMS
  key with its own rotation policy
- S3 cross-region replication, lifecycle rules and event notifications -
  these add cost and downstream infrastructure that MiniStack can't
  exercise; a production deployment would define retention and replication
- Checkov's "security group not attached" finding (`CKV2_AWS_5`) is a false
  positive: the group is attached to the EC2 instance through a module
  variable, and Checkov can't trace values across module boundaries

This mirrors how a real security review works: not every finding gets
"fixed" by locking everything down - some are accepted as reasonable
tradeoffs, but every decision is documented rather than silently
suppressed.

## Policy as code (OPA / Conftest)

tfsec and Checkov check against general best-practice rule sets. This repo also
enforces its own rules, written in Rego and evaluated by
[Conftest](https://www.conftest.dev/) against the Terraform plan in JSON form.
The rules live in `policy/terraform.rego`:

- SSH (port 22) must never be open to `0.0.0.0/0`
- EC2 instances must enforce IMDSv2 (`http_tokens = required`)
- EC2 root volumes must be encrypted
- The main resources (instance, VPC, subnet, security group, internet gateway,
  route table, S3 bucket) must carry a `Name` tag
- Instance types are limited to `t2.micro` and `t3.micro`

CI generates the plan with `terraform plan -refresh=false` and
`terraform show -json`, then runs `conftest test`. This needs neither real AWS
credentials nor a running MiniStack, because the modules use no data sources
and the AMI ID is hardcoded.

The policies were verified in both directions: the real plan passes all five
rules, and a copy of the plan edited to violate every rule fails all five.

To run the check locally:

```bash
cd terraform/environments/dev
terraform plan -refresh=false -out=tfplan.bin
terraform show -json tfplan.bin > tfplan.json
conftest test tfplan.json -p ../../../policy
```

## Module documentation (terraform-docs)

Each module under `terraform/modules/` has a README with its inputs, outputs
and resources. These tables are generated by
[terraform-docs](https://terraform-docs.io/) from the Terraform code, not
written by hand, so they cannot describe variables that no longer exist.

Settings live in `.terraform-docs.yml` at the repo root. The provider version
column is switched off (`lockfile: false`) because the module lock files are
not tracked, and a version that differs between machines would make the output
unstable. Generated content sits between the `BEGIN_TF_DOCS` and `END_TF_DOCS`
markers, so any text written outside them is preserved.

CI runs `terraform-docs --output-check` on every module and fails the build if
a README is out of date. This was verified by changing a variable description
without regenerating the docs, which made the check fail until the change was
reverted.

To regenerate after changing a module:

```bash
terraform-docs -c .terraform-docs.yml terraform/modules/<module>
```

## Disaster recovery

**Scenario:** a critical object in the app data bucket (`faiz-cloud-dev-app-data`) is accidentally overwritten or corrupted, for example by a bad deploy script or human error.

**Mechanism:** S3 versioning is enabled on the bucket in `terraform/modules/storage`. Every write creates a new version instead of destroying the old one, so earlier states stay recoverable after an overwrite.

**Recovery drill (run against MiniStack):**

```bash
# 0. Seed test data
echo "critical business data - v1" > test-file.txt
aws --endpoint-url=http://localhost:4566 s3 cp test-file.txt s3://faiz-cloud-dev-app-data/ --checksum-algorithm SHA256

# 1. Simulate the incident: overwrite with corrupted content
echo "CORRUPTED - accidental overwrite v2" > test-file.txt
aws --endpoint-url=http://localhost:4566 s3 cp test-file.txt s3://faiz-cloud-dev-app-data/ --checksum-algorithm SHA256

# 2. Find the last known-good version
aws --endpoint-url=http://localhost:4566 s3api list-object-versions --bucket faiz-cloud-dev-app-data --no-cli-pager

# 3. Download that specific version
aws --endpoint-url=http://localhost:4566 s3api get-object --bucket faiz-cloud-dev-app-data --key test-file.txt --version-id <VersionId> restored-file.txt

# 4. Re-upload it as the current live version
aws --endpoint-url=http://localhost:4566 s3 cp restored-file.txt s3://faiz-cloud-dev-app-data/test-file.txt --checksum-algorithm SHA256

# 5. Verify
aws --endpoint-url=http://localhost:4566 s3 cp s3://faiz-cloud-dev-app-data/test-file.txt -
```

**Recovery targets:**
- **RPO:** near zero. Versioning captures every write, so nothing written before the incident is lost.
- **RTO:** under 5 minutes. The drill above took a few minutes by hand, with no data reconstruction needed.

**Notes:**
- `--checksum-algorithm SHA256` is needed because MiniStack doesn't support the AWS CLI's newer default checksum type. Real S3 doesn't need it.
- MiniStack didn't honor `?versionId=` in a `copy-object` source, so the drill uses download-then-re-upload instead. Against real S3, `copy-object` with a version ID also works.

## CloudFormation equivalent

`cloudformation/storage.yaml` provisions the same storage layer as `terraform/modules/storage` (an app data bucket and an access logs bucket, with versioning, AES256 encryption, public access blocked and access logging), written as a CloudFormation template. It lets the same infrastructure be compared across both IaC tools.

```bash
# Lint the template
pip install cfn-lint
cfn-lint cloudformation/storage.yaml

# Deploy to MiniStack
aws --endpoint-url=http://localhost:4566 cloudformation create-stack --stack-name faiz-storage --template-body file://cloudformation/storage.yaml

# Check the stack and the buckets
aws --endpoint-url=http://localhost:4566 cloudformation describe-stacks --stack-name faiz-storage --no-cli-pager
aws --endpoint-url=http://localhost:4566 s3 ls
```

**Emulator limitation:** the template passes `cfn-lint` cleanly and the stack reaches `CREATE_COMPLETE`. Against MiniStack, versioning was applied, but `BucketEncryption` and `PublicAccessBlockConfiguration` were not (`get-bucket-encryption` and `get-public-access-block` report nothing configured). That appears to be a gap in MiniStack's CloudFormation engine rather than the template. Access logging was not checked, and the template has not been run against real AWS.

## Running it locally

```bash
# 1. Start MiniStack
docker compose up -d

# 2. Provision the mock AWS stack
cd terraform/environments/dev
terraform init
terraform plan
terraform apply

# 3. Inspect what was created
terraform output
aws --endpoint-url=http://localhost:4566 ec2 describe-instances
aws --endpoint-url=http://localhost:4566 s3 ls

# 4. Tear down
terraform destroy
docker compose down
```

To run the policy scan locally:

```bash
pip install checkov
checkov -d terraform --framework terraform --compact --quiet
```

## What this demonstrates

- VPC design: CIDR planning, public subnet, internet gateway, route tables
- Security groups with explicit, minimal ingress rules
- IAM least-privilege role/policy design (EC2 role scoped to one S3 bucket only)
- Terraform module structure and state management
- Automated tests for infrastructure code: `terraform test` suites with a
  mock provider, run in CI and verified by deliberately breaking the code
- Automated security scanning (tfsec and Checkov policy-as-code) integrated
  into CI, with a documented remediation and risk-acceptance process
- Custom policy as code: five OPA/Rego rules enforced by Conftest on the Terraform plan in CI, verified against a deliberately broken plan
- Self-maintaining documentation: each module's README is generated by terraform-docs and CI fails if it drifts from the code
- CI validation on every pull request
- Disaster recovery: S3 versioning-based restore drill with documented RPO/RTO targets
- CloudFormation: the storage layer written as a lint-checked template (`cfn-lint`) and deployed to MiniStack alongside the Terraform version, with the emulator's limits documented

## Notes

- AMI IDs are placeholders - MiniStack doesn't validate them, but the
  resource definitions are AWS-API-accurate and would work unchanged
  against a real AWS account.
- The EC2 instance sets `ebs_optimized = true` to satisfy Checkov. Older
  instance types such as `t2.micro` don't support EBS optimization on real
  AWS, so a real deployment would switch to a type like `t3.micro`.
- Tests currently cover the storage and networking modules; the compute and
  IAM modules do not have test suites yet.
- `PERSIST_STATE` is enabled in `docker-compose.yml` so state survives
  container restarts during local development.
