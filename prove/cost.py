"""Estimates what a Terraform plan costs per month, before any traffic, from AWS's public prices.

Usage: terraform show -json x.tfplan | python3 prove/cost.py us-east-2

Reads resources from the plan, so it cannot drift from the modules. The plan must be for a new
environment. Leaves out what depends on use: requests, data transfer, logs and storage growth.
Spot tasks are counted at the regular price, so the real bill is a little lower.
"""

import json
import subprocess
import sys

HOURS = 730


def prices(service, region, **filters):
    """Yields (usage type, USD) for matching pay-as-you-go prices."""
    filters["regionCode"] = region
    out = subprocess.run(
        ["aws", "pricing", "get-products", "--region", "us-east-1", "--service-code", service, "--output", "json",
         "--filters", *(f"Type=TERM_MATCH,Field={k},Value={v}" for k, v in filters.items())],
        check=True, capture_output=True, text=True, encoding="utf-8", errors="replace",
    ).stdout  # fmt: skip
    for item in json.loads(out)["PriceList"]:
        item = json.loads(item)
        for offer in item["terms"].get("OnDemand", {}).values():
            for dim in offer["priceDimensions"].values():
                usd = float(dim["pricePerUnit"].get("USD", 0))
                if usd:
                    yield item["product"]["attributes"].get("usagetype", ""), usd


def price(service, region, suffix, **filters):
    """The one price whose usage type ends with suffix. Fails rather than guess."""
    found = {usd for usage, usd in prices(service, region, **filters) if usage.split("-", 1)[-1] == suffix}
    if len(found) != 1:
        sys.exit(f"expected one price for {service} {suffix}, found {sorted(found)}")
    return found.pop()


def resources(module):
    yield from module.get("resources", [])
    for child in module.get("child_modules", []):
        yield from resources(child)


def estimate(plan, region):
    by_type = {}
    for r in resources(plan["planned_values"]["root_module"]):
        if r["mode"] == "managed":
            by_type.setdefault(r["type"], []).append(r["values"])

    def get(kind):
        return by_type.get(kind, [])

    lines = {}

    task, target = get("aws_ecs_task_definition")[0], get("aws_appautoscaling_target")[0]
    tasks = target["min_capacity"]
    vcpu = price("AmazonECS", region, "Fargate-vCPU-Hours:perCPU")
    memory = price("AmazonECS", region, "Fargate-GB-Hours")
    size = int(task["cpu"]) / 1024 * vcpu + int(task["memory"]) / 1024 * memory
    lines[f"App: {tasks} task(s), {int(task['cpu']) / 1024:g} vCPU, {int(task['memory']) / 1024:g} GB"] = tasks * size * HOURS

    for db in get("aws_db_instance"):
        multi = db["multi_az"]
        usage = f"{'Multi-AZUsage' if multi else 'InstanceUsage'}:{db['instance_class']}"
        disk = "RDS:Multi-AZ-GP3-Storage" if multi else "RDS:GP3-Storage"
        engine = {"databaseEngine": "PostgreSQL"}
        cost = price("AmazonRDS", region, usage, **engine) * HOURS
        cost += price("AmazonRDS", region, disk, **engine) * db["allocated_storage"]
        lines[f"Database: {db['instance_class']}{', with standby' if multi else ''}, {db['allocated_storage']} GB"] = cost

    lines["Load balancer"] = len(get("aws_lb")) * price("AWSELB", region, "LoadBalancerUsage", productFamily="Load Balancer-Application") * HOURS

    nat = len(get("aws_nat_gateway"))
    if nat:
        lines[f"NAT gateways: {nat}"] = nat * price("AmazonEC2", region, "NatGateway-Hours", productFamily="NAT Gateway") * HOURS

    # One address per load balancer subnet and NAT gateway, and per task when tasks have public ones.
    public_tasks = tasks if get("aws_ecs_service")[0]["network_configuration"][0]["assign_public_ip"] else 0
    zones = len([s for s in get("aws_subnet") if "-public-" in s["tags"]["Name"]])
    addresses = zones + nat + public_tasks
    lines[f"Public IPv4 addresses: {addresses}"] = addresses * price("AmazonVPC", region, "PublicIPv4:InUseAddress") * HOURS

    acls = get("aws_wafv2_web_acl")
    if acls:
        rules = sum(len(acl["rule"]) for acl in acls)
        lines[f"Firewall: {rules} rules"] = len(acls) * price("awswaf", region, "WebACLV2") + rules * price("awswaf", region, "RuleV2")

    if get("aws_vpc_encryption_control"):
        lines["Encryption inside the VPC"] = price("AmazonVPC", region, "VPCEncryptionControls-hours") * HOURS

    if get("aws_kms_key"):
        # Not in the regional price list: $1 a month for each key.
        lines["Encryption key"] = len(get("aws_kms_key")) * 1.0

    # An alarm is billed per metric it reads.
    metrics = 0
    for alarm in get("aws_cloudwatch_metric_alarm"):
        metrics += len([q for q in alarm["metric_query"] if q["metric"]]) or 1
    composites = len(get("aws_cloudwatch_composite_alarm"))
    if metrics:
        cost = metrics * price("AmazonCloudWatch", region, "CW:AlarmMonitorUsage", productFamily="Alarm") + composites * price("AmazonCloudWatch", region, "CW:CompositeAlarmMonitorUsage", productFamily="Alarm")
        lines[f"Alerts: {metrics} alarm metrics, {composites} combined alarms"] = cost
    if get("aws_cloudwatch_dashboard"):
        # Not in the regional price list.
        lines["Dashboard (the first three in an account are free)"] = 3.0

    # Counted on a live environment: 38 metrics for one cluster with one service.
    clusters = [c for c in get("aws_ecs_cluster") if any(x["value"] != "disabled" for x in c["setting"])]
    if clusters:
        lines["Detailed container metrics: 38"] = len(clusters) * 38 * 0.30

    lines["Database password in Secrets Manager"] = len(get("aws_secretsmanager_secret")) * price(
        "AWSSecretsManager", region, "AWSSecretsManager-Secrets"
    )
    return lines


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    result = estimate(json.load(sys.stdin), sys.argv[1])
    for name, usd in result.items():
        print(f"{name:<62} ${usd:>7.2f}")
    print(f"{'Total per month, before traffic':<62} ${sum(result.values()):>7.2f}")
