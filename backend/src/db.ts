import pg from 'pg';
import { RETRYABLE_PG } from './errors.js';

// int8 -> number (paise and counts stay far below 2^53); dates stay 'YYYY-MM-DD' strings.
pg.types.setTypeParser(20, (v) => Number(v));
pg.types.setTypeParser(1082, (v) => v);

export interface Queryable {
  query<T = any>(text: string, params?: unknown[]): Promise<{ rows: T[]; rowCount: number | null }>;
}
export interface Db extends Queryable {
  /** Run fn in one transaction. Retries on deadlock/serialization failure (whole tx rolled back first). */
  tx<T>(fn: (c: Queryable) => Promise<T>): Promise<T>;
  close(): Promise<void>;
}

export function createDb(connectionString: string, max: number): Db {
  const pool = new pg.Pool({ connectionString, max });
  return {
    query: (text, params) => pool.query(text, params as any[]) as any,
    async tx(fn) {
      for (let attempt = 1; ; attempt++) {
        const client = await pool.connect();
        try {
          await client.query('BEGIN');
          const out = await fn(client as unknown as Queryable);
          await client.query('COMMIT');
          return out;
        } catch (e) {
          try { await client.query('ROLLBACK'); } catch { /* connection already broken */ }
          if (attempt < 3 && RETRYABLE_PG.has((e as { code?: string }).code ?? '')) continue;
          throw e;
        } finally {
          client.release();
        }
      }
    },
    close: () => pool.end(),
  };
}
