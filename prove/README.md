# Proof

The scripts behind the results in the [main README](../README.md#evidence). Run them against an environment you can afford to break.

| Script | Question it answers |
|---|---|
| [`scale-out.sh`](scale-out.sh) | How fast does capacity grow with traffic, and does anyone notice? |
| [`task-kill.sh`](task-kill.sh) | One task dies under load. Do users see errors? |
| [`bad-release.sh`](bad-release.sh) | A release crashes at startup. Is it stopped, and do users notice? |
| [`restore.sh`](restore.sh) | Someone deletes data. How long to get it back, and how much is lost? **Replaces the live database.** |
| [`controls.sh`](controls.sh) | Do the controls in [the HIPAA table](../docs/hipaa.md) really work? For the `regulated` profile. |
| [`cost.py`](cost.py) | What does a plan cost per month? |

You need Docker, the AWS CLI, Python and Bash.

```bash
export NAME=sample-app-standard URL=https://app.example.com AWS_REGION=us-east-2
bash prove/task-kill.sh
```

All load comes from one address, so the WAF rate limit blocks it. Before a load test, deploy with `overrides = { waf_rate_limit = 2000000 }`, and remove it afterwards.

[`load.js`](load.js) requests `/page`, which runs one database query and then some CPU work: about 13 ms of CPU per request in total on Fargate. It sends at a fixed rate however slowly the app answers. A request counts as failed if the answer is anything but 200, or takes over 10 seconds.
