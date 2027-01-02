import { useEffect, useState } from 'react';
import { createRoot } from 'react-dom/client';
import { api, maskAmounts, savedColor, savedHidden, savedIcon, saveHidden, showColor, showIcon } from './lib';
import { AccountPage } from './pages/Account';
import { CashPage } from './pages/Cash';
import { ChangesPage } from './pages/Changes';
import { CheckinPage } from './pages/Checkin';
import { HoldingsPage } from './pages/Holdings';
import { ImportPage } from './pages/Import';
import { Overview } from './pages/Overview';
import { ProjectsPage } from './pages/Projects';
import { RetirementPage } from './pages/Retirement';
import { SettingsPage } from './pages/Settings';
import './style.css';
import { Field, Form, Notice } from './ui';

const useHash = () => {
  const [h, set] = useState(location.hash.slice(1) || '/');
  useEffect(() => { const f = () => { set(location.hash.slice(1) || '/'); scrollTo(0, 0); }; addEventListener('hashchange', f); return () => removeEventListener('hashchange', f); }, []);
  return h;
};

function SignIn({ setup, done }: { setup: boolean; done: () => void }) {
  const [pw, setPw] = useState('');
  return (
    <main className="signin card">
      <h1>{setup ? 'Choose a password' : 'Sign in'}</h1>
      {setup && <p className="muted">Anyone on your network can open this page, so your data stays behind this password. It can’t be recovered by email.</p>}
      <Form submit={setup ? 'Get started' : 'Sign in'} onSubmit={async () => { await api(setup ? '/setup' : '/login', 'POST', { password: pw }); done(); }}>
        <Field label="Password" hint={setup ? 'At least 8 characters.' : undefined}><input type="password" autoFocus required minLength={setup ? 8 : 1} autoComplete={setup ? 'new-password' : 'current-password'} value={pw} onChange={(e) => setPw(e.target.value)} /></Field>
      </Form>
    </main>
  );
}

const Icon = ({ d }: { d: string }) => <svg viewBox="0 0 24 24" width="24" height="24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d={d} /></svg>;
const GEAR = 'M12 9a3 3 0 1 0 0 6a3 3 0 0 0 0-6M10.3 3h3.4l.5 2.6l1.9 1.1l2.5-.9l1.7 2.9l-2 1.8v2.9l2 1.8l-1.7 2.9l-2.5-.9l-1.9 1.1l-.5 2.7h-3.4l-.5-2.7l-1.9-1.1l-2.5.9l-1.7-2.9l2-1.8v-2.9l-2-1.8l1.7-2.9l2.5.9l1.9-1.1z';
const EYE = 'M2 12s3.5-7 10-7s10 7 10 7s-3.5 7-10 7S2 12 2 12M12 9a3 3 0 1 0 0 6a3 3 0 0 0 0-6';
const ICONS: Record<string, string> = { '/': 'M3 17l6-6l4 4l8-9M15 6h6v6', '/holdings': 'M12 3v9h9A9 9 0 1 1 12 3M16 3.9A9 9 0 0 1 20.1 8H16z', '/retirement': 'M12 3v2M12 5a9 8 0 0 1 9 8H3a9 8 0 0 1 9-8M12 13v5.5a2 2 0 0 0 4 0', '/cash': 'M4 6h16v14H4zM4 10h16M8 3v4M16 3v4', '/projects': 'M4 20h16M6 20V10l6-5l6 5v10M10 20v-5h4v5' };
function App() {
  const [s, setS] = useState<{ setup: boolean; authed: boolean } | null>(null), [err, setErr] = useState(''), path = useHash(), [hidden, setHidden] = useState(savedHidden);
  const load = () => { api('/session').then((x) => { setS(x); setErr(''); }, (e) => setErr(e.message)); };
  useEffect(() => { load(); addEventListener('signed-out', load); return () => removeEventListener('signed-out', load); }, []);
  // Another device may have changed it.
  useEffect(() => { if (s?.authed) api('/settings').then((x) => showColor(x.color), () => {}); }, [s?.authed]);
  if (err) return <main><Notice tone="bad">{err} <button className="link" onClick={load}>Try again</button></Notice></main>;
  if (!s) return null;
  if (!s.authed) return <SignIn setup={s.setup} done={load} />;
  // The cash plan, projects and imports always show their figures. This comes before the pages are made, so they draw with it.
  const plain = ['/cash', '/projects', '/import'].includes(path), hideLabel = hidden ? 'Show amounts' : 'Hide amounts';
  maskAmounts(hidden && !plain);
  const eye = !plain && path !== '/settings' && <button type="button" className={hidden ? 'eye on' : 'eye'} aria-label={hideLabel} title={hideLabel} onClick={() => { saveHidden(!hidden); setHidden(!hidden); }}><Icon d={hidden ? `${EYE}M4 4l16 16` : EYE} /></button>;
  const nav = [['/', 'Overview'], ['/holdings', 'Investments'], ['/retirement', 'Retirement'], ['/cash', 'Cash plan'], ['/projects', 'Projects']];
  const acct = /^\/(account|holdings)\/(\d+)/.exec(path), at = acct?.[1] === 'holdings' ? '/holdings' : '/';
  return (
    <>
      {/* On a phone, the page's name, the eye and the gear are on top and the menu is at the bottom. */}
      <div className="topbar"><b>{path === '/settings' ? 'Settings' : path === '/import' ? 'Import' : nav.find(([h]) => path === h || (acct && h === at))?.[1] ?? 'Overview'}</b><span>{eye}<a className="gear" href="#/settings" aria-label="Settings"><Icon d={GEAR} /></a></span></div>
      <nav aria-label="Main">{nav.map(([h, l]) => <a key={h} href={`#${h}`} aria-current={path === h || (acct && h === at) || (['/checkin', '/changes', '/import'].includes(path) && h === '/') ? 'page' : undefined}><Icon d={ICONS[h]} />{l}</a>)}{eye}<a className="gear" href="#/settings" aria-label="Settings" aria-current={path === '/settings' ? 'page' : undefined}><Icon d={GEAR} /></a></nav>
      <main>{acct ? <AccountPage key={acct[2]} id={+acct[2]} back={at} /> : path === '/checkin' ? <CheckinPage /> : path === '/changes' ? <ChangesPage /> : path === '/retirement' ? <RetirementPage /> : path === '/cash' ? <CashPage /> : path === '/projects' ? <ProjectsPage /> : path === '/holdings' ? <HoldingsPage /> : path === '/import' ? <ImportPage /> : path === '/settings' ? <SettingsPage /> : <Overview />}</main>
    </>
  );
}
showColor(savedColor());
showIcon(savedIcon());
createRoot(document.getElementById('root')!).render(<App />);
