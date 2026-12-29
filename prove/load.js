// Sends requests at a fixed rate, however slowly the app answers, so slowness cannot hide itself.
// URL: what to request. STAGES: "rate:duration" steps, such as "50:2m,200:5m".
import http from "k6/http";
import { check } from "k6";

const stages = __ENV.STAGES.split(",").map((s) => s.split(":"));

export const options = {
  discardResponseBodies: true,
  summaryTrendStats: ["med", "p(95)", "p(99)", "max"],
  scenarios: Object.fromEntries(
    stages.map(([rate, duration], i) => [
      `step${i + 1}_${rate}rps`,
      {
        executor: "constant-arrival-rate",
        rate: Number(rate),
        timeUnit: "1s",
        duration,
        startTime: `${stages.slice(0, i).reduce((sum, [, d]) => sum + seconds(d), 0)}s`,
        preAllocatedVUs: Math.max(20, Number(rate)),
        maxVUs: Math.max(100, Number(rate) * 5),
        gracefulStop: "15s",
      },
    ]),
  ),
  // Naming each step here makes k6 report it separately.
  thresholds: Object.fromEntries(
    stages.flatMap(([rate], i) => [
      [`http_req_duration{scenario:step${i + 1}_${rate}rps}`, ["max>=0"]],
      [`http_req_failed{scenario:step${i + 1}_${rate}rps}`, ["rate>=0"]],
    ]),
  ),
};

function seconds(duration) {
  const [, n, unit] = duration.match(/^(\d+)(s|m)$/);
  return Number(n) * (unit === "m" ? 60 : 1);
}

export default function () {
  const res = http.get(__ENV.URL, { timeout: "10s", redirects: 0 });
  // One line per failure, with the time, so gaps can be matched to what happened on AWS.
  if (!check(res, { "status is 200": (r) => r.status === 200 })) {
    console.error(`FAILED ${new Date().toISOString()} status=${res.status} ${res.error}`);
  }
}

export function handleSummary(data) {
  const m = data.metrics;
  const ms = (v) => `${Math.round(v)} ms`;
  const line = (name, latency, failed) =>
    `${name}: ${failed.passes + failed.fails} requests, ${failed.passes} failed, ` +
    `median ${ms(latency.med)}, p95 ${ms(latency["p(95)"])}, p99 ${ms(latency["p(99)"])}, max ${ms(latency.max)}`;
  const steps = stages.map(([rate], i) => {
    const tag = `{scenario:step${i + 1}_${rate}rps}`;
    return line(`${rate}/s`, m[`http_req_duration${tag}`].values, m[`http_req_failed${tag}`].values);
  });
  const dropped = m.dropped_iterations ? m.dropped_iterations.values.count : 0;
  const total = line("total", m.http_req_duration.values, m.http_req_failed.values);
  return { stdout: `${[...steps, total, `not sent (load tool out of capacity): ${dropped}`].join("\n")}\n` };
}
