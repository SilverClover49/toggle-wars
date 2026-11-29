import { randomUUID } from 'node:crypto';
import { Flagsmith } from '@flagsmith/nodejs';

const environmentKey = process.env.FLAGSMITH_ENVIRONMENT_KEY;
if (!environmentKey) {
  throw new Error('FLAGSMITH_ENVIRONMENT_KEY is required');
}

const total = Number(process.env.SIM_TOTAL ?? 3000);
const concurrency = Number(process.env.SIM_CONCURRENCY ?? 20);

if (!Number.isInteger(total) || total <= 0 || !Number.isInteger(concurrency) || concurrency <= 0) {
  throw new Error('SIM_TOTAL and SIM_CONCURRENCY must be positive integers');
}

const outcomeRates = {
  control: { retention: 0.10, support: 0.040 },
  pause_30d: { retention: 0.14, support: 0.062 },
  downgrade: { retention: 0.115, support: 0.046 }
};

const counts = Object.fromEntries(Object.keys(seeded).map((key) => [key, { exposures: 0, retained: 0, support: 0 }]));
const flagsmith = new Flagsmith({
  environmentKey,
  enableEvents: true,
  apiUrl: 'http://localhost:8000/api/v1/',
  eventProcessorConfig: { eventsApiUrl: 'http://localhost:8000/api/' }
});

async function simulateOne() {
  const identity = `sim-${randomUUID()}`;
  const flag = await flagsmith.getExperimentFlag('cancel_flow_save_offer', identity);
  const variant = flag.value;
  if (!counts[variant]) {
    throw new Error(`unexpected variant: ${variant}`);
  }

  counts[variant].exposures += 1;

  if (Math.random() < outcomeRates[variant].retention) {
    flagsmith.trackEvent('subscription_retained_30d', { identifier: identity, value: 1 });
    counts[variant].retained += 1;
  }

  if (Math.random() < outcomeRates[variant].support) {
    flagsmith.trackEvent('support_contact', { identifier: identity, value: 1 });
    counts[variant].support += 1;
  }
}

let completed = 0;
while (completed < total) {
  const batchSize = Math.min(concurrency, total - completed);
  await Promise.all(Array.from({ length: batchSize }, simulateOne));
  completed += batchSize;
  if (completed % 500 === 0 || completed === total) {
    console.log(`${completed}/${total} identities`);
  }
}

await flagsmith.close();
console.log(JSON.stringify({ total, counts }, null, 2));
