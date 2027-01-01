import { useEffect, useLayoutEffect, useRef, useState, type InputHTMLAttributes } from 'react';
import { masked, money } from './lib';

/** A box that holds a figure. When amounts are hidden, it shows dots until you're in it. */
export function Amount({ type, value, onChange, onFocus, onBlur, ...p }: InputHTMLAttributes<HTMLInputElement>) {
  const [on, setOn] = useState(false), hide = masked() && !on && !!value, was = useRef<HTMLInputElement | null>(null);
  // Swapping the dots for the figure drops the selection, and typing would then add to the old figure.
  useLayoutEffect(() => { if (on) { was.current?.select(); was.current = null; } }, [on]);
  // A number box won't take dots, so it's a text box while they show.
  return <input {...p} type={hide ? 'text' : type} value={hide ? '•••' : value} onChange={(e) => { if (!e.target.value.includes('•')) onChange?.(e); }}
    onFocus={(e) => { if (hide) was.current = e.currentTarget; setOn(true); onFocus?.(e); }} onBlur={(e) => { setOn(false); onBlur?.(e); }} />;
}

/** Keeps what was typed while it isn't a number yet, and only passes on numbers in range. */
export function Num({ value, onChange, scale = 1, min = -Infinity, max = Infinity, blank, label, placeholder, whole, className, format }: { value: number | null | undefined; onChange: (n: number | null) => void; scale?: number; min?: number; max?: number; blank?: boolean; label: string; placeholder?: string; whole?: boolean; className?: string; format?: (text: string) => string }) {
  const text = value == null ? '' : String(+(value / scale).toFixed(6)), [s, setS] = useState(text), typed = useRef(text), [on, setOn] = useState(false);
  useEffect(() => { if (text !== typed.current) { typed.current = text; setS(text); } }, [text]);
  const read = (t: string) => { const c = t.replace(/[$,%\s]/g, ''); if (!c) return blank ? null : undefined; const n = Number(c); return !Number.isFinite(n) || n < min || n > max || (whole && !Number.isInteger(n)) ? undefined : n; };
  const bad = read(s) === undefined && !(on && !s);
  return <input className={className} aria-label={label} aria-invalid={bad || undefined} title={bad ? 'Not used until it’s a valid number' : undefined} inputMode="decimal" placeholder={placeholder} value={!on && s && format && (!bad || masked()) ? format(text) : s} onFocus={() => { setOn(true); if (s === '0') setS(''); }}
    onChange={(e) => { setS(e.target.value); const n = read(e.target.value); if (n === undefined) return; const v = n === null ? null : +(n * scale).toFixed(8); typed.current = v === null ? '' : String(+(v / scale).toFixed(6)); onChange(v); }}
    onBlur={() => { setOn(false); if (read(s) === undefined) { setS(text); typed.current = text; } }} />;
}
export const Percent = (p: any) => <Num {...p} scale={0.01} min={p.min ?? -95} max={p.max ?? 500} />;
export const Dollars = (p: any) => <Num {...p} scale={100} max={1e11} format={(t) => money(Number(t) * 100, !Number.isInteger(Number(t)))} />;
