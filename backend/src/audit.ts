import type { Queryable } from './db.js';

/** Audit trail for admin actions and money exceptions. Pass the same client as the change so both commit together. */
export async function audit(c: Queryable, actor: string | null, action: string, entity: string, entityId: string, detail: Record<string, unknown> = {}) {
  await c.query(
    `INSERT INTO audit_log (actor_user_id, action, entity, entity_id, detail) VALUES ($1,$2,$3,$4,$5)`,
    [actor, action, entity, entityId, JSON.stringify(detail)],
  );
}
