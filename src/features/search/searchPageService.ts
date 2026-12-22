import { fetchCategories } from '@/features/categories/categoriesService'
import { cachedQuery } from '@/lib/queryCache'
import { fetchTaxonomyCounts } from '@/features/taxonomy/taxonomyCountsService'
import type { Category, Tag } from '@/types/database'

const FILTER_CATEGORY_LIMIT = 8
const TRENDING_SEARCH_LIMIT = 4
const POPULAR_TAG_LIMIT = 6

export interface SearchPageSidebarData {
  filterCategories: Category[]
  trendingSearches: { label: string; query: string }[]
  popularTags: Tag[]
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
      return a.category.name.localeCompare(b.category.name, 'pt-BR')
    })
}

export function fetchSearchPageSidebarData(): Promise<SearchPageSidebarData> {
  return cachedQuery('search:sidebar', loadSearchPageSidebarData)
}

async function loadSearchPageSidebarData(): Promise<SearchPageSidebarData> {
  const [categories, counts] = await Promise.all([fetchCategories(), fetchTaxonomyCounts()])
  const { postCountByCategory } = counts

  const rankedCategories = rankCategoriesByPostCount(categories, postCountByCategory)
  const filterCategories = rankedCategories
    .slice(0, FILTER_CATEGORY_LIMIT)
    .map(({ category }) => category)

  const trendingSearches = rankedCategories.slice(0, TRENDING_SEARCH_LIMIT).map(({ category }) => ({
    label: category.name,
    query: category.name,
  }))

  const popularTags = [...counts.tags]
    .sort((a, b) => {
      if (b.postCount !== a.postCount) return b.postCount - a.postCount
      return a.name.localeCompare(b.name, 'pt-BR')
    })
    .slice(0, POPULAR_TAG_LIMIT)
    .map(({ id, name, slug }) => ({ id, name, slug }))

  return {
    filterCategories,
    trendingSearches,
    popularTags,
  }
}
