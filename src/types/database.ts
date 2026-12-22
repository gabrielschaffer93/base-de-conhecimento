export const loftTokens = {
  orange: {
    primary: '#FF774A',
    dark: '#D94616',
    salmon: '#FF8674',
    lime: '#FFB381',
  },
  green: {
    primary: '#115644',
    dark: '#25302C',
    flag: '#21A484',
    x: '#98CCC0',
    lime: '#CEE79E',
  },
  support: {
    white: '#FFFFFF',
    gray: '#EBEBEB',
    beige: '#F1E2DE',
  },
} as const

export type UserRole = 'super_admin' | 'editor' | 'viewer'
export type PostStatus = 'draft' | 'published' | 'archived'
export type MediaType = 'image' | 'video' | 'document'

export interface Profile {
  id: string
  email: string
  full_name: string | null
  avatar_url: string | null
  role: UserRole
  is_active: boolean
  created_at: string
  updated_at: string
}

export interface AdminProfile extends Profile {
  email_confirmed_at: string | null
}

export interface Category {
  id: string
  name: string
  slug: string
  description: string | null
  parent_id: string | null
  sort_order: number
  created_at: string
}

export interface Tag {
  id: string
  name: string
  slug: string
}

export interface Post {
  id: string
  title: string
  slug: string
  excerpt: string | null
  content: Record<string, unknown>
  status: PostStatus
  category_id: string | null
  author_id: string | null
  featured_image_url: string | null
  meta_title: string | null
  meta_description: string | null
  published_at: string | null
  created_at: string
  updated_at: string
  /** Derived by the database trigger posts_derived_fields (featured or first image). */
  card_image_url?: string | null
  /** Derived by the database: estimated reading time in minutes (min. 1). */
  reading_minutes?: number | null
  /** Derived by the database: post embeds or is about a video. */
  has_video?: boolean | null
  /** Derived by the database: post is a step-by-step tutorial. */
  has_tutorial?: boolean | null
}

export interface PostWithRelations extends Post {
  author?: Profile | null
  category?: Category | null
  tags?: Tag[]
}

export interface MediaAsset {
  id: string
  filename: string
  original_name: string
  mime_type: string
  size_bytes: number
  storage_path: string
  public_url: string
  type: MediaType
  uploaded_by: string | null
  alt_text: string | null
  content_hash: string | null
  created_at: string
}

export interface PostFormData {
  title: string
  slug: string
  content: Record<string, unknown>
  status: PostStatus
  category_id: string | null
  tag_ids: string[]
  featured_image_url: string | null
  meta_title: string
  meta_description: string
}

export interface DashboardStats {
  totalPosts: number
  draftPosts: number
  publishedPosts: number
  archivedPosts: number
  activeUsers: number
  totalUsers: number
}

export interface PostsPerMonthPoint {
  monthKey: string
  label: string
  count: number
}

export interface DashboardRankedPost {
  postId: string
  title: string
  slug: string
  viewCount?: number
}

export interface DashboardRankedTerm {
  term: string
  count: number
}

export interface DashboardRankedAuthor {
  name: string
  postCount: number
}

export interface DashboardRankedTaxonomy {
  name: string
  slug: string
  postCount: number
}

export interface DashboardAnalytics {
  totalViews: number
  averageReadingSeconds: number | null
  mostViewedPosts: DashboardRankedPost[]
  neverViewedPosts: Omit<DashboardRankedPost, 'viewCount'>[]
  neverViewedCount: number
  topSearchTerms: DashboardRankedTerm[]
  zeroResultSearches: DashboardRankedTerm[]
  feedbackLikes: number
  feedbackDislikes: number
  resolutionRate: number | null
  topAuthors: DashboardRankedAuthor[]
  contentByCategory: DashboardRankedTaxonomy[]
  contentByTag: DashboardRankedTaxonomy[]
  analyticsAvailable: boolean
}

export interface PostFeedbackRecord {
  id: string
  post_id: string
  visitor_key: string
  vote: 1 | -1 | null
  csat_score: 0 | 1 | 2 | 3 | 4 | 5 | null
  comment: string | null
  created_at: string
  updated_at: string
}

export interface PostFeedbackSummaryRow {
  likes_count: number
  dislikes_count: number
  avg_csat: number | null
  csat_count: number
}

export interface Database {
  public: {
    Tables: {
      profiles: {
        Row: Profile
        Insert: Omit<Profile, 'created_at' | 'updated_at'> & {
          created_at?: string
          updated_at?: string
        }
        Update: Partial<Omit<Profile, 'id'>>
      }
      categories: {
        Row: Category
        Insert: Omit<Category, 'id' | 'created_at'> & { id?: string; created_at?: string }
        Update: Partial<Omit<Category, 'id'>>
      }
      tags: {
        Row: Tag
        Insert: Omit<Tag, 'id'> & { id?: string }
        Update: Partial<Omit<Tag, 'id'>>
      }
      posts: {
        Row: Post
        Insert: Omit<Post, 'id' | 'created_at' | 'updated_at'> & {
          id?: string
          created_at?: string
          updated_at?: string
        }
        Update: Partial<Omit<Post, 'id'>>
      }
      post_tags: {
        Row: { post_id: string; tag_id: string }
        Insert: { post_id: string; tag_id: string }
        Update: Partial<{ post_id: string; tag_id: string }>
      }
      media_assets: {
        Row: MediaAsset
        Insert: Omit<MediaAsset, 'id' | 'created_at'> & { id?: string; created_at?: string }
        Update: Partial<Omit<MediaAsset, 'id'>>
      }
      post_feedback: {
        Row: PostFeedbackRecord
        Insert: Omit<PostFeedbackRecord, 'id' | 'created_at' | 'updated_at'> & {
          id?: string
          created_at?: string
          updated_at?: string
        }
        Update: Partial<Omit<PostFeedbackRecord, 'id'>>
      }
    }
    Functions: {
      get_post_feedback_summary: {
        Args: { p_post_id: string }
        Returns: PostFeedbackSummaryRow[]
      }
      submit_post_feedback: {
        Args: {
          p_post_id: string
          p_visitor_key: string
          p_vote?: number | null
          p_comment?: string | null
          p_csat_score?: number | null
        }
        Returns: (PostFeedbackSummaryRow & { user_vote: number | null; user_csat: number | null })[]
      }
    }
  }
}
