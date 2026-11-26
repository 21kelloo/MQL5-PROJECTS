// Short-lived in-process cache + ETag helper.
//
// Why this exists: every dashboard poll recomputes the whole portfolio from the raw
// tables, which re-reads every deal from the database. At a 5s poll that was ~4 GB of
// database egress a day with one tab open, and it is what got the Vercel deployment
// fair-use blocked. Collapsing repeat work inside a TTL fixes both the database bill
// and the CPU cost on a small VPS.
//
// Single-process only, which is exactly the self-hosted case. On a serverless host
// each instance keeps its own copy; that is still a win, just a smaller one.
import { createHash } from 'crypto';

interface Entry { at: number; value: unknown; inflight?: Promise<unknown>; }
const store = new Map<string, Entry>();

// Must comfortably exceed the time one recompute takes, or consecutive polls
// land in different time buckets and the cache can never hit.
export const DEFAULT_TTL_MS = 30_000;

/**
 * Time bucket for cache keys.
 *
 * A range's "to" is `now`, so putting it in the key made every request unique and
 * the cache never hit. Quantising the clock to the TTL gives every caller in the
 * same window an identical key - and therefore an identical payload, which is what
 * makes the ETag stable enough to answer 304.
 */
export function timeBucket(ttlMs = DEFAULT_TTL_MS): number {
  return Math.floor(Date.now() / ttlMs);
}

// Keys carry a time bucket, so old ones stop being referenced and must be dropped
// or the map grows without limit in a long-running self-hosted process.
function prune(ttlMs: number) {
  if (store.size <= 40) return;
  const cutoff = Date.now() - Math.max(ttlMs * 6, 60_000);
  for (const [k, v] of store) if (!v.inflight && v.at < cutoff) store.delete(k);
}

/**
 * Runs fn at most once per ttl per key. Concurrent callers share the in-flight
 * promise instead of each starting their own database read.
 */
export async function memo<T>(key: string, ttlMs: number, fn: () => Promise<T>): Promise<T> {
  prune(ttlMs);
  const now = Date.now();
  const hit = store.get(key);
  if (hit) {
    if (hit.inflight) return hit.inflight as Promise<T>;
    if (now - hit.at < ttlMs) return hit.value as T;
  }
  const p = (async () => {
    try {
      const value = await fn();
      store.set(key, { at: Date.now(), value });
      return value;
    } catch (e) {
      store.delete(key);            // never cache a failure
      throw e;
    }
  })();
  store.set(key, { at: hit?.at ?? 0, value: hit?.value, inflight: p } as Entry);
  return p as Promise<T>;
}

// Admin writes must show up immediately, not after the TTL expires.
export function invalidateAll() { store.clear(); }

export function cacheStats() {
  return { keys: store.size };
}

/**
 * JSON response with a strong ETag. A polling client that gets the same payload
 * twice receives a 304 with no body, which is the cheapest possible poll.
 */
export function jsonWithEtag(req: Request, payload: unknown, maxAgeSec = 0): Response {
  const body = JSON.stringify(payload);
  const etag = '"' + createHash('sha1').update(body).digest('base64').slice(0, 27) + '"';
  const inm = req.headers.get('if-none-match');

  const headers: Record<string, string> = {
    'Content-Type': 'application/json; charset=utf-8',
    ETag: etag,
    // private: this payload depends on whether the caller is the admin, so no shared
    // cache may ever store it.
    'Cache-Control': `private, max-age=${maxAgeSec}, must-revalidate`,
  };

  if (inm && inm.split(',').some(t => t.trim() === etag)) {
    return new Response(null, { status: 304, headers });
  }
  return new Response(body, { status: 200, headers });
}
