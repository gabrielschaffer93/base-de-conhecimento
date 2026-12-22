import { supabase } from '@/lib/supabase/client'
import { cachedQuery } from '@/lib/queryCache'
import type { Tag } from '@/types/database'

export interface TagWithCount extends Tag {
  postCount: number
}

export interface TaxonomyCounts {
  /** Published posts per category id (categories without posts are absent). */
  postCountByCategory: Map<string, number>
  /** Tags that have at least one published post. */
  tags: TagWithCount[]
}

interface TaxonomyCountsRow {
  categories: { categoryId: string; postCount: number }[]
  tags: TagWithCount[]
}

/**
 * Published post counts per category and tag, aggregated by the database
 * (RPC get_public_taxonomy_counts). Replaces downloading every published post
 * just to count them.
 */
export function fetchTaxonomyCounts(): Promise<TaxonomyCounts> {
  return cachedQuery('taxonomy:counts', async () => {
    const { data, error } = await supabase.rpc('get_public_taxonomy_counts')
    if (error) throw error

    const row = (data ?? { categories: [], tags: [] }) as TaxonomyCountsRow
    return {
      postCountByCategory: new Map(row.categories.map((item) => [item.categoryId, item.postCount])),
      tags: row.tags,
    }
  })
}
