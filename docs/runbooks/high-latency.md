# High latency

**You are here because** too many responses take longer than the target.

## 1. Look at the dashboard

Open the CloudWatch dashboard named after the app and profile. Find when response time went up, then see what else changed at that moment:

| What changed | Go to |
|---|---|
| Requests rose sharply | 2. Too much traffic |
| App CPU is above 50% | 2. Too much traffic |
| Database CPU or connections rose | 3. Slow database |
| Nothing, but a release went out | [Failed deploy, step 3](failed-deploy.md#3-go-back-to-a-good-release) |
| Nothing at all | An outside service the app calls may be slow. Check the logs. |

If p50 is normal and only p99 is high, a few specific requests are slow. If p50 is high too, everything is.

## 2. Too much traffic

```bash
aws application-autoscaling describe-scalable-targets --service-namespace ecs \
  --resource-ids service/$NAME/$NAME --query 'ScalableTargets[0].[MinCapacity,MaxCapacity]' --output text
aws ecs describe-services --cluster $NAME --services $NAME --query 'services[0].[runningCount,desiredCount]' --output text
```

- **Running is below the maximum:** autoscaling is working. New tasks take a few minutes.
- **Running equals the maximum:** raise `overrides.max_tasks` and deploy. For an immediate fix, raise it directly, then make the same change in Terraform:

  ```bash
  aws application-autoscaling register-scalable-target --service-namespace ecs \
    --scalable-dimension ecs:service:DesiredCount --resource-id service/$NAME/$NAME --max-capacity 20
  ```

- **One address sends most of the traffic:** it may be abuse. Lower `overrides.waf_rate_limit` and deploy.

More tasks open more database connections. Watch that chart while scaling.

## 3. Slow database

- **CPU is high:** move to a larger `overrides.db_instance_class`. The change restarts the database, or fails over with Multi-AZ. By default it waits for the maintenance window.
- **CPU is high on a `t4g` class after a busy spell:** it may be out of CPU credits. Check `CPUCreditBalance` in CloudWatch.
- **CPU is normal:** a query is probably waiting on a lock or missing an index. Look for a recent release that changed queries.

## 4. Confirm

- p95 is back under the target for 15 minutes.
- The alert email says `OK`.
- If you changed anything by hand, the same change is in Terraform.
