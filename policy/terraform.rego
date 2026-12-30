# Rules for every Terraform plan. Run with: conftest test --policy policy plan.json
package main

import rego.v1

# Resources that will exist after the plan is applied.
planned contains r if {
	some r in input.resource_changes
	r.change.after != null
}

deny contains msg if {
	some r in planned
	r.type == "aws_db_instance"
	r.change.after.publicly_accessible == true
	msg := sprintf("%s: databases must not be public", [r.address])
}

deny contains msg if {
	some r in planned
	r.type == "aws_db_instance"
	not r.change.after.storage_encrypted == true
	msg := sprintf("%s: database storage must be encrypted", [r.address])
}

# A replacement also deletes. Teardown uses the destroy workflow, which skips this file.
deny contains msg if {
	some r in input.resource_changes
	r.type == "aws_db_instance"
	"delete" in r.change.actions
	msg := sprintf("%s: this plan would delete a database and its data", [r.address])
}

deny contains msg if {
	some r in planned
	r.type == "aws_vpc_security_group_ingress_rule"
	open_to_world(r.change.after)
	not web_port(r.change.after)
	msg := sprintf("%s: only ports 80 and 443 may be open to the internet", [r.address])
}

deny contains msg if {
	some r in planned
	r.type == "aws_iam_role"
	not has_boundary(r)
	msg := sprintf("%s: roles need a permissions boundary", [r.address])
}

deny contains msg if {
	not regex.match(`@sha256:[0-9a-f]{64}$`, input.variables.image.value)
	msg := "image must be pinned by digest (repository@sha256:...), because tags do not prove what was signed"
}

open_to_world(rule) if rule.cidr_ipv4 == "0.0.0.0/0"

open_to_world(rule) if rule.cidr_ipv6 == "::/0"

web_port(rule) if {
	rule.from_port == rule.to_port
	rule.from_port in {80, 443}
}

has_boundary(r) if is_string(r.change.after.permissions_boundary)

has_boundary(r) if r.change.after_unknown.permissions_boundary == true

# The profile comes from the cluster's name, which the platform always sets to <name>-<profile>. Asking
# the app's own variables would miss a profile written directly in its module block.
profiles contains profile if {
	some r in planned
	r.type == "aws_ecs_cluster"
	some profile in {"dev", "standard", "regulated"}
	endswith(r.change.after.name, concat("", ["-", profile]))
}

# Without this, a plan whose profile can't be found would skip the regulated rules in silence.
deny contains msg if {
	count(profiles) == 0
	msg := "cannot tell which profile this plan uses: no ECS cluster is named <name>-<profile>"
}

# The regulated profile allows overrides, so check what the plan really contains.
regulated if "regulated" in profiles

deny contains msg if {
	regulated
	some r in planned
	r.type == "aws_db_instance"
	some setting in {"multi_az", "deletion_protection"}
	not r.change.after[setting] == true
	msg := sprintf("%s: regulated databases need %s", [r.address, setting])
}

deny contains msg if {
	regulated
	some r in planned
	r.type == "aws_db_instance"
	not r.change.after.backup_retention_period >= 35
	msg := sprintf("%s: regulated databases need 35 days of backups", [r.address])
}

deny contains msg if {
	regulated
	some r in planned
	r.type in {"aws_db_instance", "aws_cloudwatch_log_group", "aws_secretsmanager_secret"}
	not has_key(r)
	msg := sprintf("%s: regulated data needs a customer-managed key", [r.address])
}

deny contains msg if {
	regulated
	some r in planned
	r.type == "aws_cloudwatch_log_group"
	not r.change.after.retention_in_days >= 2192
	msg := sprintf("%s: regulated logs are kept for six years", [r.address])
}

deny contains msg if {
	regulated
	not encryption_enforced
	msg := "regulated apps need vpc_encryption = enforce"
}

encryption_enforced if {
	some r in planned
	r.type == "aws_vpc_encryption_control"
	r.change.after.mode == "enforce"
}

has_key(r) if is_string(r.change.after.kms_key_id)

has_key(r) if r.change.after_unknown.kms_key_id == true
