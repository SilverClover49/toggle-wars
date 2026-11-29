# Toggle Wars — "Pause, don't cancel"

Track 01: Test Something Real. A churn-save A/B test run on Flagsmith Experimentation.

## Hypothesis

Replacing the confirm-cancel step with a 30-day pause offer raises 30-day retention among users who open the cancel flow, versus a downgrade offer and versus control, without raising support contacts beyond 1 percentage point.

## Flag

`cancel_flow_save_offer` — multivariate flag, keyed variants, equal split:

| Variant | Experience |
| --- | --- |
| `control` | Are you sure? → confirm cancel |
| `pause_30d` | Pause for 30 days, keep the streak |
| `downgrade` | Switch to Light at $2/month |

## Metrics

- Primary: `subscription_retained_30d` (aggregation: occurrence, direction: up)
- Guardrail: `support_contact` (aggregation: occurrence, direction: down)

Event names are case-sensitive and must match the metric definitions exactly.

## Decision rule (fixed before results)

Ship the arm with P(best) >= 95% on the primary metric **and** a guardrail delta <= 1pp. If the primary winner breaches the guardrail, ship it only to the low-support segment.

## Setup

The project runs against a local self-hosted Flagsmith instance, whose database warehouse connects immediately.

```bash
docker compose -f flagsmith/docker-compose.yml up -d
powershell -File scripts/bootstrap-local.ps1
# loads flagsmith/flagsmith.env, then:
flagsmith init --project Streakly --environment <development key> --no-input
powershell -File scripts/setup.ps1 -EnvironmentKey <development key>
npm install
cp .env.example .env
```

`npm run smoke` is intentionally guarded: it refuses to write into a live experiment. Use a separate Flagsmith environment with `SMOKE_ALLOW_LIVE=1` if you need an end-to-end gate; conversion events are written only with `SMOKE_WRITE=1`. Never run it against the submitted experiment.

## Run

```bash
npm run dev
```

Open http://localhost:3000. Use `?identity=demo-user` to keep one identity across clicks.

## Simulate traffic

```bash
npm run simulate
```

Each simulated user gets a fresh identity. The variant comes only from `getExperimentFlag` — the script never assigns an arm itself. Outcomes are seeded in `scripts/simulate.mjs`: control 10% retained, pause 14%, downgrade 11.5%; guardrail 4% / 6.2% / 4.6%. The point of the demo is to show Flagsmith's Bayesian engine recovering a known effect and catching a guardrail regression.

After traffic lands, POST `/api/v1/environments/<environment key>/experiments/<id>/results/refresh/` (max once every five minutes), then GET `/experiments/<id>/results/`. The captured payload is in `results.json` and the dashboard screenshot is in `demo/dashboard.png`.

## Results

| Metric | Control | pause_30d | downgrade |
| --- | --- | --- | --- |
| Users enrolled | 5,106 | 4,932 | 4,962 |
| Retention | 10.1% | 13.1% (+29.4%, >99% win) | 11.6% (+14.6%) |
| Support contacts | 4.1% | 5.5% (+34.5%, 0.2% win) | 4.8% |

Decision: primary winner `pause_30d` breaches the guardrail, so ship it only to the low-support segment. Flagsmith's "consider rolling out to all users" banner is its primary-metric default, not our decision; `demo/dashboard-annotated.png` makes the override explicit.

## Judging rubric coverage

- Flagsmith core: flag assignment, exposures, and both conversion events all go through the Flagsmith SDK.
- Impact: one flag decides a real churn mechanic with a reversible, segmented rollout.
- Creativity: a two-metric decision rule that refuses a naive global ship.
- Demo video: 60 seconds — problem, hypothesis, flag setup, live variant switch, results, verdict.
