import { useEffect, useRef, useState, type FormEvent, type ReactNode } from 'react';
import { KINDS } from './lib';

export const Card = ({ title, action, children, className = '' }: { title?: ReactNode; action?: ReactNode; children: ReactNode; className?: string }) => (
  <section className={`card ${className}`}>{(title || action) && <header><h2>{title}</h2>{action}</header>}{children}</section>
);
export const Field = ({ label, hint, children }: { label: string; hint?: string; children: ReactNode }) => <label className="field"><span>{label}</span>{children}{hint && <small className="muted">{hint}</small>}</label>;
export const KindSelect = ({ value, onChange, label }: { value: string; onChange: (v: string) => void; label?: string }) => (
  <select value={value} aria-label={label} onChange={(e) => onChange(e.target.value)}>
    {[['Cash', ['checking', 'savings', 'cash']], ['Investments', ['brokerage', 'retirement', 'hsa', 'crypto']], ['Property', ['property', 'vehicle', 'other_asset']], ['Debts', ['credit_card', 'loan', 'mortgage']]].map(([g, ks]) => (
      <optgroup key={g as string} label={g as string}>{(ks as string[]).map((k) => <option key={k} value={k}>{KINDS[k]}</option>)}</optgroup>
    ))}
  </select>
);
export const Notice = ({ tone = 'info', children }: { tone?: 'info' | 'warn' | 'bad' | 'good'; children: ReactNode }) => (
  <div className={`notice ${tone}`} role={tone === 'bad' ? 'alert' : 'status'}><span aria-hidden="true">{{ info: 'ℹ', warn: '⚠', bad: '✕', good: '✓' }[tone]}</span><div>{children}</div></div>
);
export const LoadError = ({ error, retry, children }: { error: string; retry: () => void; children?: ReactNode }) => <Notice tone="bad">{error} <button className="link" onClick={retry}>Try again</button>{children}</Notice>;
export function Dialog({ title, onClose, children }: { title: string; onClose: () => void; children: ReactNode }) {
  const ref = useRef<HTMLDialogElement>(null);
  // Opening it puts the focus on ✕, unless a field asks for it.
  useEffect(() => { ref.current?.showModal(); ref.current?.querySelector<HTMLElement>('[data-first]')?.focus(); }, []);
  return <dialog ref={ref} onClose={onClose} aria-label={title}><header><h2>{title}</h2><button className="icon" aria-label="Close" onClick={() => ref.current?.close()}>✕</button></header>{children}</dialog>;
}
/** Runs an async submit once at a time and shows what went wrong. */
export function Form({ onSubmit, submit, children, danger, note, disabled, className = 'row end' }: { onSubmit: () => Promise<unknown>; submit: string; children: ReactNode; danger?: ReactNode; note?: ReactNode; disabled?: boolean; className?: string }) {
  const [busy, setBusy] = useState(false), [err, setErr] = useState('');
  const go = async (e: FormEvent) => { e.preventDefault(); setBusy(true); setErr(''); try { await onSubmit(); } catch (x) { setErr((x as Error).message); } finally { setBusy(false); } };
  return <form onSubmit={go}>{children}{err && <Notice tone="bad">{err}</Notice>}<div className={className}>{note && <span>{note}</span>}{danger}<button className="primary" disabled={busy || disabled}>{busy ? 'Working…' : submit}</button></div></form>;
}
/** Two clicks for anything that deletes data. */
export function Confirm({ label, sure, onConfirm }: { label: string; sure: string; onConfirm: () => Promise<unknown> }) {
  const [armed, setArmed] = useState(false), [err, setErr] = useState(''), since = useRef(0), running = useRef(false);
  const click = () => {
    if (running.current) return;
    if (!armed) { since.current = Date.now(); setArmed(true); return; }
    // The second half of a double-click isn't a yes.
    if (Date.now() - since.current < 500) return;
    running.current = true;
    setErr('');
    onConfirm().catch((e) => setErr(e.message)).finally(() => { running.current = false; });
  };
  return <><button type="button" className={armed ? 'danger' : 'link'} onBlur={() => setArmed(false)} onClick={click}>{armed ? sure : label}</button>{err && <span className="bad-text">{err}</span>}</>;
}
/** One line that says what a value is, and opens to change it. */
export function Fold({ label, note, value, open, onToggle, children }: { label: string; note?: ReactNode; value?: ReactNode; open: boolean; onToggle: () => void; children: ReactNode }) {
  return <div className="fold"><button type="button" aria-expanded={open} onClick={onToggle}><span><b>{label}</b>{note && <small className="muted">{note}</small>}</span><strong>{value}</strong><i aria-hidden="true">›</i></button>{open && <div>{children}</div>}</div>;
}
/** A button that opens a short list of others. It closes on a click elsewhere, on Escape, and once one is chosen, except for a Confirm, which takes two clicks. */
export function Menu({ label, children }: { label: string; children: ReactNode }) {
  const ref = useRef<HTMLDetailsElement>(null), close = () => { if (ref.current) ref.current.open = false; };
  useEffect(() => {
    const away = (e: Event) => { if (!ref.current?.contains(e.target as Node)) close(); };
    addEventListener('pointerdown', away); addEventListener('focusin', away);
    return () => { removeEventListener('pointerdown', away); removeEventListener('focusin', away); };
  }, []);
  return (
    <details className="menu" ref={ref} onKeyDown={(e) => { if (e.key === 'Escape' && ref.current?.open) { close(); ref.current.querySelector('summary')?.focus(); } }}>
      <summary className="button">{label}</summary><div onClick={(e) => { if (!(e.target as Element).closest('.link, .danger')) close(); }}>{children}</div>
    </details>
  );
}
