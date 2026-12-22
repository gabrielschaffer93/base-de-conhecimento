import { supabase } from '@/lib/supabase/client'
import { cachedQuery } from '@/lib/queryCache'
import { fetchCategories } from '@/features/categories/categoriesService'
import { fetchLatestPublishedPost } from '@/features/posts/postsService'
import { fetchTaxonomyCounts } from '@/features/taxonomy/taxonomyCountsService'
import type { Category, PostWithRelations, Tag } from '@/types/database'

// Card columns only: the highlight cards never render the post body.
const HIGHLIGHT_SELECT = `
  id, title, slug, excerpt, status, category_id, author_id, featured_image_url,
  meta_title, meta_description, published_at, created_at, updated_at,
  card_image_url, reading_minutes, has_video, has_tutorial,
  category:categories(id, name, slug, description, parent_id, sort_order, created_at)
`

export interface WeeklyHighlight {
  post: PostWithRelations
}

const FEATURED_TOPIC_COUNT = 6
const WEEKLY_HIGHLIGHT_COUNT = 2
const POPULAR_CATEGORY_COUNT = 4
const FEATURED_TAG_COUNT = 8

export interface PopularCategory {
  category: Category
  postCount: number
}

export interface FeaturedTag {
  tag: Tag
  postCount: number
}

export interface HomePageData {
  latestPost: PostWithRelations | null
  topicCategories: Category[]
  popularCategories: PopularCategory[]
  featuredTags: FeaturedTag[]
  weeklyHighlights: WeeklyHighlight[]
}

function rankCategoriesByPostCount(
  categories: Category[],
  postCountByCategory: Map<string, number>,
) {
  return categories
    .map((category) => ({
      category,
      postCount: postCountByCategory.get(category.id) ?? 0,
    }))
    .filter((item) => item.postCount > 0)
    .sort((a, b) => {
      if (b.postCount !== a.postCount) return b.postCount - a.postCount
      return a.category.sort_order - b.category.sort_order
    })
}

async function fetchWeeklyHighlights(): Promise<WeeklyHighlight[]> {
  const { data, error } = await supabase
    .from('posts')
    .select(HIGHLIGHT_SELECT)
    .eq('status', 'published')
    .order('published_at', { ascending: false, nullsFirst: false })
    .order('created_at', { ascending: false })
    .limit(WEEKLY_HIGHLIGHT_COUNT)

  if (error) throw error

  return (data ?? []).map((raw) => ({
    post: {
      ...(raw as unknown as PostWithRelations),
      content: { type: 'doc', content: [] },
      tags: [],
    },
  }))
}

export function fetchHomePageData(): Promise<HomePageData> {
  return cachedQuery('home:data', loadHomePageData)
}

async function loadHomePageData(): Promise<HomePageData> {
  const [categories, latestPost, counts, weeklyHighlights] = await Promise.all([
    fetchCategories(),
    fetchLatestPublishedPost(),
    fetchTaxonomyCounts(),
    fetchWeeklyHighlights(),
  ])

  const rankedCategories = rankCategoriesByPostCount(categories, counts.postCountByCategory)

  const topicCategories = rankedCategories
    .slice(0, FEATURED_TOPIC_COUNT)
    .map(({ category }) => category)

  const popularCategories = rankedCategories
    .slice(0, POPULAR_CATEGORY_COUNT)
    .map(({ category, postCount }) => ({ category, postCount }))

  const featuredTags: FeaturedTag[] = [...counts.tags]
    .sort((a, b) => {
      if (b.postCount !== a.postCount) return b.postCount - a.postCount
      return a.name.localeCompare(b.name, 'pt-BR')
    })
    .slice(0, FEATURED_TAG_COUNT)
    .map(({ id, name, slug, postCount }) => ({ tag: { id, name, slug } as Tag, postCount }))

  return {
    latestPost,
    topicCategories,
    popularCategories,
    featuredTags,
    weeklyHighlights,
  }
}

export async function fetchEmptyCategoryIds(): Promise<Set<string>> {
  const [categories, counts] = await Promise.all([fetchCategories(), fetchTaxonomyCounts()])

  return new Set(
    categories
      .filter((category) => (counts.postCountByCategory.get(category.id) ?? 0) === 0)
      .map((category) => category.id),
  )
}
