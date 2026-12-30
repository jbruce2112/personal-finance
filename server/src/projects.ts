import { getSetting, type Db } from './db.js';
import type { Plan } from './projection.js';

/** One line of a project's breakdown. A discount is below zero. */
export interface ProjectItem { name: string; cents: number; done: boolean }
/** `cents` is what the project costs. With a breakdown, it is always the sum of the lines. */
export interface CashProject { id: number; name: string; cents: number; done: number }

export const allProjects = (db: Db) => db.prepare('SELECT * FROM cash_projects ORDER BY id').all() as CashProject[];

export function itemsByProject(db: Db) {
  const out = new Map<number, ProjectItem[]>();
  for (const { project_id, done, ...i } of db.prepare('SELECT project_id, name, cents, done FROM cash_project_items ORDER BY id').all() as (Omit<ProjectItem, 'done'> & { project_id: number; done: number })[])
    out.set(project_id, [...(out.get(project_id) ?? []), { ...i, done: !!done }]);
  return out;
}

export function saveItems(db: Db, projectId: number, items: ProjectItem[]) {
  db.prepare('DELETE FROM cash_project_items WHERE project_id = ?').run(projectId);
  const add = db.prepare('INSERT INTO cash_project_items (project_id, name, cents, done) VALUES (?, ?, ?, ?)');
  for (const i of items) add.run(projectId, i.name.trim(), i.cents, +!!i.done);
}

/** Gives a plan's linked costs the project's name and cost of today. Where the project is gone, the last figures stay as typed-in ones. */
export function withProjects(plan: Plan, projects: CashProject[]): Plan {
  const by = new Map(projects.map((p) => [p.id, p]));
  return { ...plan, events: plan.events.map(({ projectId, ...e }) => { const p = by.get(projectId!); return p ? { ...e, label: p.name, cents: 0 - p.cents, projectId: p.id } : e; }) };
}

/** Points saved plans at other projects, before the ones they use are deleted. Ids can be used again, so no link may be left behind. */
export function relinkPlans(db: Db, before: CashProject[], to: (p: CashProject) => number | undefined) {
  const by = new Map(before.map((p) => [p.id, p])), save = db.prepare('UPDATE scenarios SET plan = ? WHERE id = ?');
  for (const s of db.prepare('SELECT id, plan FROM scenarios').all() as { id: number; plan: string }[]) {
    const plan = withProjects(JSON.parse(s.plan), before);
    if (!plan.events.some((e) => e.projectId)) continue;
    save.run(JSON.stringify({ ...plan, events: plan.events.map(({ projectId, ...e }) => { const id = projectId && to(by.get(projectId)!); return id ? { ...e, projectId: id } : e; }) }), s.id);
  }
}

/** Every project with its breakdown and where it is used. */
export function listProjects(db: Db) {
  const items = itemsByProject(db), years = getSetting<{ years?: Record<string, { target: { projectId?: number } | null }> }>(db, 'cash', {}).years ?? {};
  const when = new Map((db.prepare('SELECT id, date, project_id FROM cash_events WHERE project_id IS NOT NULL').all() as { id: number; date: string; project_id: number }[]).map((e) => [e.project_id, e]));
  const plans = (db.prepare('SELECT name, plan FROM scenarios ORDER BY id').all() as { name: string; plan: string }[]).flatMap((s) => (JSON.parse(s.plan) as Plan).events.map((e) => ({ name: s.name, year: e.year, projectId: e.projectId })));
  return allProjects(db).map((p) => ({
    ...p, done: !!p.done, items: items.get(p.id) ?? [], eventId: when.get(p.id)?.id ?? null, date: when.get(p.id)?.date ?? null,
    savingIn: Object.keys(years).filter((y) => years[y].target?.projectId === p.id).map(Number),
    plans: plans.filter((x) => x.projectId === p.id).map(({ name, year }) => ({ name, year })),
  }));
}
