// Fills an empty server with made-up figures, for tests and screenshots: node ios/seed.mjs http://localhost:8080
const base = process.argv[2] ?? 'http://localhost:8080', password = 'made-up-password';
let token;
const call = async (method, path, body) => {
  const r = await fetch(`${base}/api${path}`, { method, body: JSON.stringify(body), headers: { 'content-type': 'application/json', ...(token && { authorization: `Bearer ${token}` }) } });
  if (!r.ok) throw new Error(`${method} ${path}: ${r.status} ${await r.text()}`);
  return r.json();
};
// Setting the password fails on a server that already has one, so this can't touch real data.
({ token } = await call('POST', '/setup', { password }));

const now = new Date(), y = now.getFullYear(), iso = (d) => new Date(d - d.getTimezoneOffset() * 6e4).toISOString().slice(0, 10);
const months = Array.from({ length: 36 }, (_, i) => iso(new Date(y, now.getMonth() - 36 + i, 1)));
const add = async (name, kind, value, first = 0) => {
  const { id } = await call('POST', '/accounts', { name, kind });
  for (const [i, date] of months.entries()) if (i >= first) await call('POST', `/accounts/${id}/balances`, { date, cents: Math.round(value(i)) * 100 });
  return id;
};
await add('Everyday checking', 'checking', (i) => 5200 + 900 * Math.sin(i));
await add('Emergency savings', 'savings', (i) => 14000 + 260 * i);
// A few shares bought every month, at a price that goes up and down.
const { id: brokerage } = await call('POST', '/accounts', { name: 'Index brokerage', kind: 'brokerage' });
for (const [i, date] of months.entries()) await call('PUT', `/accounts/${brokerage}/positions`, { date, positions: [
  { symbol: 'VTI', name: 'Total Stock Market ETF', quantity: 168 + 2 * i, price: 240 + 2.5 * i + 12 * Math.sin(i / 2) }, { symbol: 'ACME', name: 'Acme Corp', quantity: 120.5, price: 150 + 2.8 * i + 22 * Math.sin(i / 1.5) }, { symbol: '', name: 'Cash', quantity: 1830.44 }] });
const retirement = await add('401(k)', 'retirement', (i) => 110000 + 2400 * i + 6000 * Math.sin(i / 2));
await add('House', 'property', (i) => 410000 + 900 * i);
const mortgage = await add('Home loan', 'mortgage', (i) => -(302000 - 650 * i));
// New within the year, so the overview points it out.
await add('Travel card', 'credit_card', (i) => -(700 + 400 * Math.abs(Math.sin(i))), 30);
// Paid off more than a year ago, so only the longer time ranges list it.
const car = await add('Car loan', 'loan', (i) => -Math.max(0, 9800 - 700 * i));
await call('PATCH', `/accounts/${car}`, { closed: true });
await call('PUT', `/accounts/${brokerage}/positions`, { positions: [{ symbol: 'VTI', name: 'Total Stock Market ETF', quantity: 240, price: 330.5 }, { symbol: 'ACME', name: 'Acme Corp', quantity: 120.5, price: 251.2 }, { symbol: '', name: 'Cash', quantity: 1830.44 }] });
await call('PUT', `/accounts/${retirement}/positions`, { positions: [{ symbol: '', name: 'Target Date 2050 Trust', quantity: 6120.114, price: 32.75 }] });

await call('PUT', `/accounts/${mortgage}/loan`, { loan: { rate: 0.05, payment: 190000, day: 1 } });

await call('PUT', '/settings', { birthYear: y - 40 });

const { input } = await call('GET', '/retirement');
await call('PUT', '/retirement', { input: { ...input, spend: [{ name: 'House loan payment', cents: 180000, loan: true }, { name: 'Property tax and insurance', cents: 60000 }, { name: 'Everyday spending', cents: 350000 }], costs: [{ name: 'Kids', cents: 20000000 }], saving: 3500000, age: 62 } });
await call('PUT', '/retirement/track', { on: true });

const start = `${y}-01-01`, event = (date, kind, o) => call('POST', '/cash/events', { date, kind, ...o });
await call('PUT', '/cash/settings', { start: { date: start, cents: 1200000 }, cushion: 400000, loan: { name: 'Boat loan', cents: 900000, date: start, rate: 0.07, payment: 45000, paymentName: 'Boat payment', next: `${y}-02-01`, number: 1 }, years: { [y + 1]: { main: 'House fund', side: null, target: { name: 'New kitchen', cents: 3000000 } } } });
await call('PUT', '/cash/price', { symbol: 'ACME', price: 251.2 });
const { id: fence } = await call('POST', '/cash/projects', { name: 'New fence', cents: 850000 });
for (const n of [y, y + 1]) {
  await event(`${n}-01-15`, 'amount', { name: 'Put aside', cents: 60000, months: 12 });
  await event(`${n}-03-10`, 'vest', { symbol: 'ACME', shares: 20, keep: 0.65 });
  await event(`${n}-04-15`, 'amount', { name: 'Taxes', cents: -420000 });
}
await event(`${y + 1}-05-20`, 'project', { projectId: fence });
console.log(`Ready. Password: ${password}`);
