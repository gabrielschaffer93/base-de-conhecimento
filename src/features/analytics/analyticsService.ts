import { supabase } from '@/lib/supabase/client'
import type { DashboardAnalytics } from '@/types/database'

function isMissingTableError(error: unknown): boolean {
  if (!error || typeof error !== 'object') return false
  const code = (error as { code?: string }).code
  const message = (error as { message?: string }).message ?? ''
  return code === '42P01' || code === 'PGRST205' || message.includes('does not exist')
}

function isMissingFunctionError(error: unknown): boolean {
  if (!error || typeof error !== 'object') return false
  const code = (error as { code?: string }).code
  return code === 'PGRST202' || code === '42883'
}

export async function recordPostView(postId: string, visitorKey: string): Promise<void> {
  const { error } = await supabase.rpc('record_post_view', {
    p_post_id: postId,
    p_visitor_key: visitorKey,
  })
  if (error && !isMissingTableError(error)) {
    console.warn('Failed to record post view', error)
  }
}

export async function recordSearchEvent(
  query: string,
  resultsCount: number,
  visitorKey: string,
): Promise<void> {
  const { error } = await supabase.rpc('record_search_event', {
    p_query_text: query,
    p_results_count: resultsCount,
    p_visitor_key: visitorKey,
  })
  if (error && !isMissingTableError(error)) {
    console.warn('Failed to record search event', error)
  }
}

export async function recordReadingSession(
  postId: string,
  visitorKey: string,
  durationSeconds: number,
): Promise<void> {
  const { error } = await supabase.rpc('record_reading_session', {
    p_post_id: postId,
    p_visitor_key: visitorKey,
    p_duration_seconds: Math.round(durationSeconds),
  })
  if (error && !isMissingTableError(error)) {
    console.warn('Failed to record reading session', error)
  }
}

const EMPTY_ANALYTICS: DashboardAnalytics = {
  totalViews: 0,
  averageReadingSeconds: null,
  mostViewedPosts: [],
  neverViewedPosts: [],
  neverViewedCount: 0,
  topSearchTerms: [],
  zeroResultSearches: [],
  feedbackLikes: 0,
  feedbackDislikes: 0,
  resolutionRate: null,
  topAuthors: [],
  contentByCategory: [],
  contentByTag: [],
  analyticsAvailable: false,
}

/**
 * All dashboard metrics come pre-aggregated from the database
 * (RPC get_dashboard_analytics): a few KB, instead of downloading every
 * view, search, reading session and feedback row to count them here.
 */
export async function fetchDashboardAnalytics(): Promise<DashboardAnalytics> {
  const { data, error } = await supabase.rpc('get_dashboard_analytics')

  if (error) {
    if (isMissingTableError(error) || isMissingFunctionError(error)) return EMPTY_ANALYTICS
    throw error
  }

  const row = { ...EMPTY_ANALYTICS, ...((data ?? {}) as Partial<DashboardAnalytics>) }
  const votedTotal = row.feedbackLikes + row.feedbackDislikes

  return {
    ...row,
    resolutionRate: votedTotal > 0 ? Math.round((row.feedbackLikes / votedTotal) * 100) : null,
  }
}
