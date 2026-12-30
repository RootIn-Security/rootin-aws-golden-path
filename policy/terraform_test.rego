package main

import rego.v1

digest := "example.com/app@sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

cluster(profile) := {"address": "cluster", "type": "aws_ecs_cluster", "change": {"actions": ["no-op"], "after": {"name": concat("-", ["app", profile])}, "after_unknown": {}}}

plan(type, actions, after) := {
	"variables": {"image": {"value": digest}},
	"resource_changes": [cluster("dev"), {"address": "x", "type": type, "change": {"actions": actions, "after": after, "after_unknown": {}}}],
}

good_db := {"publicly_accessible": false, "storage_encrypted": true}

test_good_database if count(deny) == 0 with input as plan("aws_db_instance", ["create"], good_db)

test_public_database if count(deny) == 1 with input as plan("aws_db_instance", ["create"], {"publicly_accessible": true, "storage_encrypted": true})

test_unencrypted_database if count(deny) == 1 with input as plan("aws_db_instance", ["create"], {"publicly_accessible": false})

test_replaced_database if count(deny) == 1 with input as plan("aws_db_instance", ["delete", "create"], good_db)

test_deleted_database if count(deny) == 1 with input as plan("aws_db_instance", ["delete"], null)

test_https_open if count(deny) == 0 with input as plan("aws_vpc_security_group_ingress_rule", ["create"], {"cidr_ipv4": "0.0.0.0/0", "from_port": 443, "to_port": 443})

test_ssh_open if count(deny) == 1 with input as plan("aws_vpc_security_group_ingress_rule", ["create"], {"cidr_ipv4": "0.0.0.0/0", "from_port": 22, "to_port": 22})

test_port_range_open_ipv6 if count(deny) == 1 with input as plan("aws_vpc_security_group_ingress_rule", ["create"], {"cidr_ipv6": "::/0", "from_port": 80, "to_port": 443})

test_all_ports_open if count(deny) == 1 with input as plan("aws_vpc_security_group_ingress_rule", ["create"], {"cidr_ipv4": "0.0.0.0/0", "ip_protocol": "-1"})

test_role_with_boundary if count(deny) == 0 with input as plan("aws_iam_role", ["create"], {"permissions_boundary": "arn:aws:iam::1:policy/b"})

test_role_without_boundary if count(deny) == 1 with input as plan("aws_iam_role", ["create"], {"permissions_boundary": null})

test_image_by_tag if count(deny) == 1 with input as {"variables": {"image": {"value": "example.com/app:v1"}}, "resource_changes": [cluster("dev")]}

regulated_plan(db) := {
	"variables": {"image": {"value": digest}},
	"resource_changes": [
		cluster("regulated"),
		{"address": "db", "type": "aws_db_instance", "change": {"actions": ["create"], "after": db, "after_unknown": {"kms_key_id": true}}},
		{"address": "vpc", "type": "aws_vpc_encryption_control", "change": {"actions": ["create"], "after": {"mode": "enforce"}, "after_unknown": {}}},
	],
}

regulated_db := {"publicly_accessible": false, "storage_encrypted": true, "multi_az": true, "deletion_protection": true, "backup_retention_period": 35}

test_regulated_good if count(deny) == 0 with input as regulated_plan(regulated_db)

test_regulated_weak_database if count(deny) == 3 with input as regulated_plan(object.union(regulated_db, {"multi_az": false, "deletion_protection": false, "backup_retention_period": 7}))

test_regulated_without_key_or_enforcement if count(deny) == 3 with input as {
	"variables": {"image": {"value": digest}},
	"resource_changes": [cluster("regulated"), {"address": "log", "type": "aws_cloudwatch_log_group", "change": {"actions": ["create"], "after": {"retention_in_days": 30}, "after_unknown": {}}}],
}

# The variable says dev, but the environment is regulated. The environment wins.
test_regulated_despite_variable if count(deny) == 1 with input as object.union(regulated_plan(regulated_db), {
	"variables": {"image": {"value": digest}, "profile": {"value": "dev"}},
	"resource_changes": [cluster("regulated")],
})

test_unknown_profile if count(deny) == 1 with input as {"variables": {"image": {"value": digest}}, "resource_changes": []}
