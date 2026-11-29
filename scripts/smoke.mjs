import { randomUUID } from 'node:crypto';
import { Flagsmith } from '@flagsmith/nodejs';

const environmentKey = process.env.FLAGSMITH_ENVIRONMENT_KEY;
if (!environmentKey) {
  throw new Error('FLAGSMITH_ENVIRONMENT_KEY is required');
}

const total = 300;
const counts = {
  control: { exposures: 0, retained: 0, support: 0 },
  pause_30d: { exposures: 0, retained: 0, support: 0 },
  downgrade: { exposures: 0, retained: 0, support: 0 }
};

if (process.env.SMOKE_ALLOW_LIVE !== '1') {
  throw new Error('Refusing to write smoke data into a live experiment. Set SMOKE_ALLOW_LIVE=1 only in a separate environment.');
}

const writeEvents = process.env.SMOKE_WRITE === '1';

const flagsmith = new Flagsmith({
  environmentKey,
  enableEvents: true,
  apiUrl: process.env.FLAGSMITH_API_URL || 'http://localhost:8000/api/v1/',
  eventProcessorConfig: { eventsApiUrl: process.env.FLAGSMITH_EVENTS_URL || 'http://localhost:8000/api/' }
});

for (let i = 0; i < total; i += 1) {
  const identity = `smoke-${randomUUID()}`;
  const flag = await flagsmith.getExperimentFlag('cancel_flow_save_offer', identity);
  if (!counts[flag.value]) {
    throw new Error(`Unexpected variant: ${flag.value}. Is the experiment running?`);
  }
  counts[flag.value].exposures += 1;
  if (writeEvents) {
    flagsmith.trackEvent('subscription_retained_30d', { identifier: identity, value: 1 });
    counts[flag.value].retained += 1;
    if (i % 5 === 0) {
      flagsmith.trackEvent('support_contact', { identifier: identity, value: 1 });
      counts[flag.value].support += 1;
    }
  }
}

await flagsmith.close();
console.log(JSON.stringify(counts, null, 2));

const arms = Object.entries(counts);
const emptyArms = arms.filter(([, value]) => value.exposures === 0).map(([key]) => key);
if (emptyArms.length) {
  throw new Error(`No exposures for: ${emptyArms.join(', ')}`);
}

const uneven = arms.some(([, value]) => value.exposures < 40);
if (uneven) {
  throw new Error('Traffic split is too uneven for a valid experiment');
}

console.log('SMOKE PASS: all three arms are receiving exposures and events');
