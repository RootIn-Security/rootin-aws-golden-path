# Failed deploy

**You are here because** a release failed, or no healthy task is left.

## 1. Are users affected?

```bash
aws ecs describe-services --cluster $NAME --services $NAME \
  --query 'services[0].{running:runningCount,wanted:desiredCount,deployments:deployments[].[status,rolloutState,taskDefinition,rolloutStateReason]}'
```

- **`running` equals `wanted`, and a deployment is `COMPLETED`:** ECS went back to the old version. Users are fine. Find the cause without rushing.
- **`running` is 0:** full outage. Do step 3 first, then step 2.

## 2. Why did it fail?

```bash
# Why tasks failed. Leaves out tasks that ECS stopped on purpose. ECS keeps this for about an hour.
aws ecs describe-tasks --cluster $NAME \
  --tasks $(aws ecs list-tasks --cluster $NAME --desired-status STOPPED --query 'taskArns[]' --output text) \
  --query 'tasks[?stopCode!=`ServiceSchedulerInitiated`].[stoppedAt,stopCode,stoppedReason,containers[0].exitCode]'

# What the app said.
LOGS=$(aws logs describe-log-groups --log-group-name-prefix "/ecs/$NAME/" --query 'logGroups[0].logGroupName' --output text)
aws logs tail "$LOGS" --since 30m
```

| You see | Likely cause |
|---|---|
| `CannotPullContainerError` | The image does not exist, or was built for another CPU type |
| `ResourceInitializationError` … `secrets` | The secret was deleted, or the execution role cannot read it |
| `failed ELB health checks` | The app is not listening on `PORT`, or the health path is wrong or slow |
| `OutOfMemoryError`, exit code 137 | The task needs more memory |
| `Read-only file system` in the logs | The app writes outside `/tmp` |
| Exit code 1 | The app crashed on start; read the logs |

## 3. Go back to a good release

Find an earlier image, then run the **Deploy dev** workflow with its digest:

```bash
aws ecr describe-images --repository-name sample-app \
  --query 'reverse(sort_by(imageDetails[?imageTags],&imagePushedAt))[:5].[imagePushedAt,imageTags[0],imageDigest]' --output table

gh workflow run deploy.yml -f action=deploy -f digest=sha256:...
```

Keep the `waf` and `monitoring` inputs the same as in the last deployment, or they will be switched off.

**Do not skip this after an automatic rollback.** Terraform still remembers the bad release, and the next deployment would try it again.

## 4. Confirm

- The first command shows one `COMPLETED` deployment and `running` equals `wanted`.
- The app's URL answers.
- The alert email says `OK`.
