-- =============================================================================
-- Run in the NEW project AFTER restoring data and copying the Storage files.
-- Images inside posts, featured images, the media library and avatars still
-- point at the OLD project's URL; this rewrites them to the new one.
--
-- 1. Replace OLD_PROJECT_REF and NEW_PROJECT_REF below (the subdomain of
--    https://<ref>.supabase.co, found in Project Settings → General).
-- 2. Run the preview SELECT first; then run the transaction.
-- =============================================================================

-- Preview: how many rows still reference the old project
SELECT 'posts.content' AS field, count(*) FROM public.posts
  WHERE content::text LIKE '%OLD_PROJECT_REF.supabase.co%'
UNION ALL
SELECT 'posts.featured_image_url', count(*) FROM public.posts
  WHERE featured_image_url LIKE '%OLD_PROJECT_REF.supabase.co%'
UNION ALL
SELECT 'media_assets.public_url', count(*) FROM public.media_assets
  WHERE public_url LIKE '%OLD_PROJECT_REF.supabase.co%'
UNION ALL
SELECT 'profiles.avatar_url', count(*) FROM public.profiles
  WHERE avatar_url LIKE '%OLD_PROJECT_REF.supabase.co%';

BEGIN;

-- Keep updated_at as it was (this is a technical change, not an edit)
ALTER TABLE public.posts DISABLE TRIGGER posts_updated_at;
ALTER TABLE public.profiles DISABLE TRIGGER profiles_updated_at;

UPDATE public.posts
SET content = replace(content::text, 'OLD_PROJECT_REF.supabase.co', 'NEW_PROJECT_REF.supabase.co')::jsonb,
    featured_image_url = replace(featured_image_url, 'OLD_PROJECT_REF.supabase.co', 'NEW_PROJECT_REF.supabase.co')
WHERE content::text LIKE '%OLD_PROJECT_REF.supabase.co%'
   OR featured_image_url LIKE '%OLD_PROJECT_REF.supabase.co%';
-- (the derived-fields trigger recomputes card_image_url for these rows)

UPDATE public.media_assets
SET public_url = replace(public_url, 'OLD_PROJECT_REF.supabase.co', 'NEW_PROJECT_REF.supabase.co')
WHERE public_url LIKE '%OLD_PROJECT_REF.supabase.co%';

UPDATE public.profiles
SET avatar_url = replace(avatar_url, 'OLD_PROJECT_REF.supabase.co', 'NEW_PROJECT_REF.supabase.co')
WHERE avatar_url LIKE '%OLD_PROJECT_REF.supabase.co%';

ALTER TABLE public.posts ENABLE TRIGGER posts_updated_at;
ALTER TABLE public.profiles ENABLE TRIGGER profiles_updated_at;

COMMIT;
