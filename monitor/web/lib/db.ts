// Database access: PGlite (embedded Postgres, a local folder) for a PC / VPS, or a real Postgres server (Vercel).
// DATABASE_URL = "pglite:./data/monitor"  or  "postgres://..."
import { SCHEMA } from './schema';

type Row = Record<string, any>;
interface Driver { query(sql: string, params?: any[]): Promise<Row[]>; exec(sql: string): Promise<void>; }

const g = globalThis as any;

async function makeDriver(): Promise<Driver> {
  const url = process.env.DATABASE_URL || 'pglite:./data/monitor';
  if (url.startsWith('pglite:')) {
    const { PGlite } = await import('@electric-sql/pglite');
    const dir = url.slice('pglite:'.length) || './data/monitor';
    const fs = await import('fs');
    fs.mkdirSync(dir, { recursive: true });
    const db = new PGlite(dir);
    await db.waitReady;
    return {
      async query(sql, params = []) { const r = await db.query(sql, params); return r.rows as Row[]; },
      async exec(sql) { await db.exec(sql); },
    };
  }
  const { Pool } = await import('pg');
  const ssl = /sslmode=require|neon\.tech|supabase|vercel-storage/.test(url) ? { rejectUnauthorized: false } : undefined;
  const pool = new Pool({ connectionString: url, ssl, max: 5 });
  return {
    async query(sql, params = []) { const r = await pool.query(sql, params); return r.rows as Row[]; },
    async exec(sql) { await pool.query(sql); },
  };
}

async function getDriver(): Promise<Driver> {
  if (!g.__monitorDb) {
    g.__monitorDb = (async () => {
      const d = await makeDriver();
      await d.exec(SCHEMA);
      return d;
    })();
  }
  return g.__monitorDb;
}

export async function q<T = Row>(sql: string, params: any[] = []): Promise<T[]> {
  const d = await getDriver();
  return (await d.query(sql, params)) as T[];
}

// numeric columns come back as strings from pg; convert the usual suspects
export function num(v: any): number { const n = typeof v === 'number' ? v : parseFloat(v); return isFinite(n) ? n : 0; }
