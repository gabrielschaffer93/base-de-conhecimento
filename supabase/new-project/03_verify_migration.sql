-- =============================================================================
-- Run this SAME query in the OLD and in the NEW project (SQL Editor) and
-- compare the two results line by line. Every line must match.
-- Read-only: changes nothing.
--
-- `fingerprint` is an md5 of the rows' content, so it catches not only missing
-- rows but also posts whose text or images changed. Two lines are expected to
-- differ ONLY before running 02_rewrite_storage_urls.sql:
--   posts (content), media_assets and profiles, because of the image host.
-- To compare them ignoring the host, see `posts_text_only` below.
-- =============================================================================

SELECT 'auth.users' AS item, count(*)::TEXT AS total,
       md5(string_agg(id::TEXT || coalesce(email, '') || coalesce(encrypted_password, ''), ',' ORDER BY id)) AS fingerprint
FROM auth.users
UNION ALL
SELECT 'profiles', count(*)::TEXT,
       md5(string_agg(id::TEXT || email || coalesce(full_name, '') || role::TEXT || is_active::TEXT, ',' ORDER BY id))
FROM public.profiles
UNION ALL
SELECT 'categories', count(*)::TEXT,
       md5(string_agg(id::TEXT || name || slug || coalesce(description, '') || coalesce(parent_id::TEXT, '') || sort_order::TEXT, ',' ORDER BY id))
FROM public.categories
UNION ALL
SELECT 'tags', count(*)::TEXT,
       md5(string_agg(id::TEXT || name || slug, ',' ORDER BY id))
FROM public.tags
UNION ALL
SELECT 'posts (all)', count(*)::TEXT,
       md5(string_agg(id::TEXT || title || slug || status::TEXT || coalesce(category_id::TEXT, '') || coalesce(author_id::TEXT, '')
                      || coalesce(published_at::TEXT, '') || created_at::TEXT, ',' ORDER BY id))
FROM public.posts
UNION ALL
SELECT 'posts published / draft / archived',
       count(*) FILTER (WHERE status = 'published') || ' / ' || count(*) FILTER (WHERE status = 'draft')
         || ' / ' || count(*) FILTER (WHERE status = 'archived'),
       NULL
FROM public.posts
UNION ALL
SELECT 'posts (content)', count(*)::TEXT,
       md5(string_agg(id::TEXT || content::TEXT || coalesce(featured_image_url, ''), ',' ORDER BY id))
FROM public.posts
UNION ALL
-- Same as above with any *.supabase.co host removed: must match even before 02_rewrite_storage_urls.sql
SELECT 'posts_text_only', count(*)::TEXT,
       md5(string_agg(id::TEXT || regexp_replace(content::TEXT || coalesce(featured_image_url, ''),
                      'https://[a-z0-9]+\.supabase\.co', '', 'g'), ',' ORDER BY id))
FROM public.posts
UNION ALL
SELECT 'post_tags', count(*)::TEXT,
       md5(string_agg(post_id::TEXT || tag_id::TEXT, ',' ORDER BY post_id, tag_id))
FROM public.post_tags
UNION ALL
SELECT 'media_assets', count(*)::TEXT,
       md5(string_agg(id::TEXT || storage_path || public_url, ',' ORDER BY id))
FROM public.media_assets
UNION ALL
SELECT 'post_feedback', count(*)::TEXT,
       md5(string_agg(id::TEXT || coalesce(vote::TEXT, '') || coalesce(csat_score::TEXT, '') || coalesce(comment, ''), ',' ORDER BY id))
FROM public.post_feedback
UNION ALL
SELECT 'post_view_events', count(*)::TEXT, NULL FROM public.post_view_events
UNION ALL
SELECT 'search_events', count(*)::TEXT, NULL FROM public.search_events
UNION ALL
SELECT 'post_reading_sessions', count(*)::TEXT, NULL FROM public.post_reading_sessions
UNION ALL
SELECT 'post_broken_links', count(*)::TEXT, NULL FROM public.post_broken_links
UNION ALL
SELECT 'storage media-images', count(*)::TEXT,
       md5(string_agg(name, ',' ORDER BY name))
FROM storage.objects WHERE bucket_id = 'media-images' AND name NOT LIKE '%.emptyFolderPlaceholder'
UNION ALL
SELECT 'storage media-videos', count(*)::TEXT,
       md5(string_agg(name, ',' ORDER BY name))
FROM storage.objects WHERE bucket_id = 'media-videos' AND name NOT LIKE '%.emptyFolderPlaceholder';

-- =============================================================================
-- Run in the OLD project BEFORE migrating: lists every table and bucket that
-- exists there. Anything not in the list below was created outside the
-- repository migrations and would need extra handling — tell the developer.
--   Expected tables: profiles, categories, tags, posts, post_tags, media_assets,
--   post_feedback, post_view_events, search_events, post_reading_sessions,
--   post_broken_links. Expected buckets: media-images, media-videos.
-- =============================================================================
SELECT 'table' AS kind, relname AS name, n_live_tup AS approx_rows
FROM pg_stat_user_tables
WHERE schemaname = 'public'
UNION ALL
SELECT 'bucket', b.id, (SELECT count(*) FROM storage.objects o WHERE o.bucket_id = b.id)
FROM storage.buckets b
ORDER BY 1, 2;
