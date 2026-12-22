/**
 * Small in-memory cache for read queries.
 *
 * Navigating around the public site used to refetch the same categories,
 * counts and posts on every page change; each refetch counts as Supabase
 * egress. Entries live for `ttlMs` and concurrent calls share one request.
 * Any write in the app calls `invalidateQueryCache()` so editors always see
 * their own changes right away.
 */

interface CacheEntry<T> {
  expiresAt: number
  promise: Promise<T>
}

const DEFAULT_TTL_MS = 5 * 60 * 1000
const cache = new Map<string, CacheEntry<unknown>>()

export function cachedQuery<T>(
  key: string,
  loader: () => Promise<T>,
  ttlMs: number = DEFAULT_TTL_MS,
): Promise<T> {
  const now = Date.now()
  const existing = cache.get(key) as CacheEntry<T> | undefined
  if (existing && existing.expiresAt > now) return existing.promise

  const promise = loader().catch((error: unknown) => {
    // Never keep failures: the next call retries.
    if (cache.get(key)?.promise === promise) cache.delete(key)
    throw error
  })

  cache.set(key, { expiresAt: now + ttlMs, promise })
  return promise
}

export function invalidateQueryCache(prefix?: string): void {
  if (!prefix) {
    cache.clear()
    return
  }
  for (const key of cache.keys()) {
    if (key.startsWith(prefix)) cache.delete(key)
  }
}
