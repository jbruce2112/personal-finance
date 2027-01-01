import { useEffect, useRef, useState } from 'react';
import { createRoot } from 'react-dom/client';
import { api, savedColor, showColor } from './lib';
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

function App() {
  const [s, setS] = useState<{ setup: boolean; authed: boolean } | null>(null), [err, setErr] = useState(''), path = useHash();
  const load = () => { api('/session').then((x) => { setS(x); setErr(''); }, (e) => setErr(e.message)); };
  useEffect(() => { load(); addEventListener('signed-out', load); return () => removeEventListener('signed-out', load); }, []);
  // On a phone the menu is wider than the screen, so bring the current page into view.
  const menu = useRef<HTMLElement>(null);
  useEffect(() => {
    const m = menu.current, on = m?.querySelector<HTMLElement>('[aria-current]');
    if (m && on) m.scrollLeft = on.offsetLeft - (m.clientWidth - on.offsetWidth) / 2;
  }, [path, s?.authed]);
  // Another device may have changed it.
  useEffect(() => { if (s?.authed) api('/settings').then((x) => showColor(x.color), () => {}); }, [s?.authed]);
  if (err) return <main><Notice tone="bad">{err} <button className="link" onClick={load}>Try again</button></Notice></main>;
  if (!s) return null;
  if (!s.authed) return <SignIn setup={s.setup} done={load} />;
  const nav = [['/', 'Overview'], ['/retirement', 'Retirement'], ['/cash', 'Cash plan'], ['/projects', 'Projects'], ['/holdings', 'Investments'], ['/import', 'Import'], ['/settings', 'Settings']];
  const acct = /^\/(account|holdings)\/(\d+)/.exec(path), at = acct?.[1] === 'holdings' ? '/holdings' : '/';
  return (
    <>
      <nav aria-label="Main" ref={menu}>{nav.map(([h, l]) => <a key={h} href={`#${h}`} aria-current={path === h || (acct && h === at) || (['/checkin', '/changes'].includes(path) && h === '/') ? 'page' : undefined}>{l}</a>)}</nav>
      <main>{acct ? <AccountPage key={acct[2]} id={+acct[2]} back={at} /> : path === '/checkin' ? <CheckinPage /> : path === '/changes' ? <ChangesPage /> : path === '/retirement' ? <RetirementPage /> : path === '/cash' ? <CashPage /> : path === '/projects' ? <ProjectsPage /> : path === '/holdings' ? <HoldingsPage /> : path === '/import' ? <ImportPage /> : path === '/settings' ? <SettingsPage /> : <Overview />}</main>
    </>
  );
}
showColor(savedColor());
createRoot(document.getElementById('root')!).render(<App />);
