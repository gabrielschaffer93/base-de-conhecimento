-- =============================================================================
-- Egress optimizations for the CURRENT database (run once in the SQL Editor).
--
-- The app code from 2026-12-22 on depends on this: derived card columns on
-- posts, aggregate RPCs (dashboard, analytics, category/tag counts), faster RLS
-- and indexes, and no direct writes by anon. Run it BEFORE deploying the new
-- front-end. Idempotent: safe to run again.
--
-- Part 1 adapts the existing tables; part 2 is the consolidated schema
-- (supabase/new-project/01_schema.sql), which skips what already exists;
-- part 3 fills the new columns for the 355 existing posts.
-- =============================================================================

-- ======================== PART 1: adapt existing tables ======================
ALTER TABLE public.posts
  ADD COLUMN IF NOT EXISTS card_image_url  TEXT,
  ADD COLUMN IF NOT EXISTS reading_minutes INTEGER NOT NULL DEFAULT 1,
  ADD COLUMN IF NOT EXISTS has_video       BOOLEAN NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS has_tutorial    BOOLEAN NOT NULL DEFAULT false;

ALTER TABLE public.posts ALTER COLUMN author_id DROP NOT NULL;
ALTER TABLE public.media_assets ALTER COLUMN uploaded_by DROP NOT NULL;
ALTER TABLE public.media_assets ADD COLUMN IF NOT EXISTS content_hash TEXT;

-- Old policies replaced by the ones in 01_schema.sql
DROP POLICY IF EXISTS "Public profiles are viewable by authenticated users" ON public.profiles;
DROP POLICY IF EXISTS "Anon read profiles" ON public.profiles;
DROP POLICY IF EXISTS "Published posts are public" ON public.posts;
DROP POLICY IF EXISTS "Authenticated users see all posts" ON public.posts;
DROP POLICY IF EXISTS "Editors manage posts" ON public.posts;
DROP POLICY IF EXISTS "Post tags public for published posts" ON public.post_tags;

-- Admin-without-login policies: anyone with the public key could write.
DROP POLICY IF EXISTS "Anon manage categories" ON public.categories;
DROP POLICY IF EXISTS "Anon manage tags" ON public.tags;
DROP POLICY IF EXISTS "Anon manage posts" ON public.posts;
DROP POLICY IF EXISTS "Anon manage post_tags" ON public.post_tags;
DROP POLICY IF EXISTS "Anon manage media_assets" ON public.media_assets;

DROP POLICY IF EXISTS "Public read media images" ON storage.objects;
DROP POLICY IF EXISTS "Authenticated upload media images" ON storage.objects;
DROP POLICY IF EXISTS "Authenticated update media images" ON storage.objects;
DROP POLICY IF EXISTS "Authenticated delete media images" ON storage.objects;
DROP POLICY IF EXISTS "Anon upload media images" ON storage.objects;

-- Redundant indexes (covered by UNIQUE constraints or new composite indexes)
DROP INDEX IF EXISTS public.idx_posts_slug;
DROP INDEX IF EXISTS public.idx_categories_slug;
DROP INDEX IF EXISTS public.idx_tags_slug;
DROP INDEX IF EXISTS public.idx_posts_status;
DROP INDEX IF EXISTS public.idx_posts_published_at;
DROP INDEX IF EXISTS public.idx_post_feedback_post_id;
DROP INDEX IF EXISTS public.idx_post_view_events_post_id;
DROP INDEX IF EXISTS public.idx_post_broken_links_post_id;
DROP INDEX IF EXISTS public.idx_post_broken_links_broken;

-- ======================== PART 2: consolidated schema ========================
CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;

-- -----------------------------------------------------------------------------
-- Enums
-- -----------------------------------------------------------------------------
DO $$ BEGIN
  CREATE TYPE public.user_role AS ENUM ('super_admin', 'editor', 'viewer');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

DO $$ BEGIN
  CREATE TYPE public.post_status AS ENUM ('draft', 'published', 'archived');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

DO $$ BEGIN
  CREATE TYPE public.media_type AS ENUM ('image', 'video', 'document');
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

-- -----------------------------------------------------------------------------
-- Tables
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.profiles (
  id          UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  email       TEXT NOT NULL,
  full_name   TEXT,
  avatar_url  TEXT,
  role        public.user_role NOT NULL DEFAULT 'editor',
  is_active   BOOLEAN NOT NULL DEFAULT true,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.categories (
  id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name        TEXT NOT NULL,
  slug        TEXT NOT NULL UNIQUE,
  description TEXT,
  parent_id   UUID REFERENCES public.categories(id) ON DELETE SET NULL,
  sort_order  INTEGER NOT NULL DEFAULT 0,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.tags (
  id    UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name  TEXT NOT NULL,
  slug  TEXT NOT NULL UNIQUE
);

CREATE TABLE IF NOT EXISTS public.posts (
  id                 UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  title              TEXT NOT NULL,
  slug               TEXT NOT NULL UNIQUE,
  excerpt            TEXT,
  content            JSONB NOT NULL DEFAULT '{}',
  status             public.post_status NOT NULL DEFAULT 'draft',
  category_id        UUID REFERENCES public.categories(id) ON DELETE SET NULL,
  author_id          UUID REFERENCES public.profiles(id) ON DELETE RESTRICT,
  featured_image_url TEXT,
  meta_title         TEXT,
  meta_description   TEXT,
  published_at       TIMESTAMPTZ,
  created_at         TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at         TIMESTAMPTZ NOT NULL DEFAULT now(),
  -- Derived card fields (maintained by trigger posts_derived_fields)
  card_image_url     TEXT,
  reading_minutes    INTEGER NOT NULL DEFAULT 1,
  has_video          BOOLEAN NOT NULL DEFAULT false,
  has_tutorial       BOOLEAN NOT NULL DEFAULT false
);

CREATE TABLE IF NOT EXISTS public.post_tags (
  post_id UUID NOT NULL REFERENCES public.posts(id) ON DELETE CASCADE,
  tag_id  UUID NOT NULL REFERENCES public.tags(id) ON DELETE CASCADE,
  PRIMARY KEY (post_id, tag_id)
);

CREATE TABLE IF NOT EXISTS public.media_assets (
  id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  filename      TEXT NOT NULL,
  original_name TEXT NOT NULL,
  mime_type     TEXT NOT NULL,
  size_bytes    BIGINT NOT NULL,
  storage_path  TEXT NOT NULL,
  public_url    TEXT NOT NULL,
  type          public.media_type NOT NULL,
  uploaded_by   UUID REFERENCES public.profiles(id) ON DELETE RESTRICT,
  alt_text      TEXT,
  content_hash  TEXT,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.post_feedback (
  id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  post_id     UUID NOT NULL REFERENCES public.posts(id) ON DELETE CASCADE,
  visitor_key TEXT NOT NULL,
  vote        SMALLINT CONSTRAINT post_feedback_vote_check CHECK (vote IS NULL OR vote IN (-1, 1)),
  comment     TEXT,
  csat_score  SMALLINT CONSTRAINT post_feedback_csat_score_check
                CHECK (csat_score IS NULL OR (csat_score >= 0 AND csat_score <= 5)),
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (post_id, visitor_key)
);

CREATE TABLE IF NOT EXISTS public.post_view_events (
  id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  post_id     UUID NOT NULL REFERENCES public.posts(id) ON DELETE CASCADE,
  visitor_key TEXT NOT NULL,
  viewed_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.search_events (
  id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  query_text    TEXT NOT NULL,
  results_count INT NOT NULL DEFAULT 0 CHECK (results_count >= 0),
  visitor_key   TEXT NOT NULL,
  searched_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.post_reading_sessions (
  id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  post_id          UUID NOT NULL REFERENCES public.posts(id) ON DELETE CASCADE,
  visitor_key      TEXT NOT NULL,
  duration_seconds INT NOT NULL CHECK (duration_seconds > 0 AND duration_seconds <= 7200),
  recorded_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.post_broken_links (
  id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  post_id     UUID NOT NULL REFERENCES public.posts(id) ON DELETE CASCADE,
  url         TEXT NOT NULL,
  status_code INT,
  is_broken   BOOLEAN NOT NULL DEFAULT true,
  checked_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (post_id, url)
);

-- -----------------------------------------------------------------------------
-- Indexes (UNIQUE/PK columns already have their own index; not repeated here)
-- -----------------------------------------------------------------------------
-- Public listings: WHERE status = 'published' ORDER BY published_at DESC
CREATE INDEX IF NOT EXISTS idx_posts_status_published_at ON public.posts (status, published_at DESC NULLS LAST);
CREATE INDEX IF NOT EXISTS idx_posts_status_created_at   ON public.posts (status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_posts_updated_at          ON public.posts (updated_at DESC);
CREATE INDEX IF NOT EXISTS idx_posts_category_id         ON public.posts (category_id);
CREATE INDEX IF NOT EXISTS idx_posts_author_id           ON public.posts (author_id);
-- Search filters "Vídeos" / "Tutoriais"
CREATE INDEX IF NOT EXISTS idx_posts_published_video     ON public.posts (published_at DESC) WHERE status = 'published' AND has_video;
CREATE INDEX IF NOT EXISTS idx_posts_published_tutorial  ON public.posts (published_at DESC) WHERE status = 'published' AND has_tutorial;
-- Full-text search (kept from the original schema)
CREATE INDEX IF NOT EXISTS idx_posts_search ON public.posts USING gin (
  to_tsvector('portuguese', coalesce(title, '') || ' ' || coalesce(excerpt, ''))
);

CREATE INDEX IF NOT EXISTS idx_categories_parent_id  ON public.categories (parent_id);
CREATE INDEX IF NOT EXISTS idx_post_tags_tag_id      ON public.post_tags (tag_id);
CREATE INDEX IF NOT EXISTS idx_media_assets_type     ON public.media_assets (type);
CREATE INDEX IF NOT EXISTS idx_media_assets_uploaded_by ON public.media_assets (uploaded_by);
CREATE INDEX IF NOT EXISTS idx_media_assets_created_at  ON public.media_assets (created_at DESC);
CREATE UNIQUE INDEX IF NOT EXISTS media_assets_content_hash_unique
  ON public.media_assets (content_hash) WHERE content_hash IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_post_feedback_updated_at ON public.post_feedback (updated_at DESC);

CREATE INDEX IF NOT EXISTS idx_post_view_events_post_visitor ON public.post_view_events (post_id, visitor_key, viewed_at DESC);
CREATE INDEX IF NOT EXISTS idx_post_view_events_viewed_at    ON public.post_view_events (viewed_at DESC);

CREATE INDEX IF NOT EXISTS idx_search_events_visitor_time ON public.search_events (visitor_key, searched_at DESC);
CREATE INDEX IF NOT EXISTS idx_search_events_query        ON public.search_events (lower(trim(query_text)));
CREATE INDEX IF NOT EXISTS idx_search_events_searched_at  ON public.search_events (searched_at DESC);

CREATE INDEX IF NOT EXISTS idx_post_reading_sessions_post_id     ON public.post_reading_sessions (post_id);
CREATE INDEX IF NOT EXISTS idx_post_reading_sessions_recorded_at ON public.post_reading_sessions (recorded_at DESC);

CREATE INDEX IF NOT EXISTS idx_post_broken_links_broken ON public.post_broken_links (post_id) WHERE is_broken;

-- -----------------------------------------------------------------------------
-- Generic triggers
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.update_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  NEW.updated_at = now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS posts_updated_at ON public.posts;
CREATE TRIGGER posts_updated_at
  BEFORE UPDATE ON public.posts
  FOR EACH ROW EXECUTE FUNCTION public.update_updated_at();

DROP TRIGGER IF EXISTS profiles_updated_at ON public.profiles;
CREATE TRIGGER profiles_updated_at
  BEFORE UPDATE ON public.profiles
  FOR EACH ROW EXECUTE FUNCTION public.update_updated_at();

DROP TRIGGER IF EXISTS post_feedback_updated_at ON public.post_feedback;
CREATE TRIGGER post_feedback_updated_at
  BEFORE UPDATE ON public.post_feedback
  FOR EACH ROW EXECUTE FUNCTION public.update_updated_at();

-- -----------------------------------------------------------------------------
-- Derived card fields for posts
-- Mirrors src/lib/postContent.ts (findPostImageUrl, estimateReadingTimeMinutes,
-- getPostContentSignals) so cards render without downloading `content`.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.compute_post_derived_fields()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  v_text        TEXT;
  v_extra       TEXT;
  v_first_image TEXT;
  v_blob        TEXT;
  v_meta        TEXT;
  v_words       INT;
BEGIN
  WITH RECURSIVE nodes(node, path) AS (
    SELECT NEW.content, ARRAY[]::INT[]
    UNION ALL
    SELECT child.value, nodes.path || child.ordinality::INT
    FROM nodes
    CROSS JOIN LATERAL jsonb_array_elements(
      CASE WHEN jsonb_typeof(nodes.node -> 'content') = 'array'
           THEN nodes.node -> 'content' ELSE '[]'::jsonb END
    ) WITH ORDINALITY AS child(value, ordinality)
  )
  SELECT
    string_agg(node ->> 'text', ' ' ORDER BY path)
      FILTER (WHERE jsonb_typeof(node -> 'text') = 'string'),
    string_agg(
      concat_ws(' ',
        CASE WHEN node ->> 'type' = 'image' THEN node -> 'attrs' ->> 'src' END,
        CASE WHEN node ->> 'type' = 'image' THEN node -> 'attrs' ->> 'alt' END,
        CASE WHEN node ->> 'type' = 'videoEmbed' THEN node -> 'attrs' ->> 'src' END,
        CASE WHEN node ->> 'type' = 'videoEmbed' THEN node -> 'attrs' ->> 'href' END,
        (SELECT string_agg(mark -> 'attrs' ->> 'href', ' ')
           FROM jsonb_array_elements(
             CASE WHEN jsonb_typeof(node -> 'marks') = 'array' THEN node -> 'marks' ELSE '[]'::jsonb END
           ) AS mark)
      ), ' ' ORDER BY path),
    (array_agg(node -> 'attrs' ->> 'src' ORDER BY path)
      FILTER (WHERE node ->> 'type' = 'image' AND jsonb_typeof(node -> 'attrs' -> 'src') = 'string'))[1]
  INTO v_text, v_extra, v_first_image
  FROM nodes
  WHERE jsonb_typeof(node) = 'object';

  v_text := btrim(coalesce(v_text, ''));

  -- Fallback excerpt (the editor already sends one; imports may not)
  IF (NEW.excerpt IS NULL OR btrim(NEW.excerpt) = '') AND v_text <> '' THEN
    NEW.excerpt := CASE WHEN length(v_text) <= 300 THEN v_text
                        ELSE btrim(left(v_text, 297)) || '…' END;
  END IF;

  v_meta := concat_ws(' ', NEW.title, NEW.slug, coalesce(NEW.excerpt, ''));
  v_blob := concat_ws(' ', v_meta, v_text, coalesce(v_extra, ''));

  v_words := CASE WHEN v_text = '' THEN 0
                  ELSE coalesce(array_length(regexp_split_to_array(v_text, '\s+'), 1), 0) END;

  NEW.card_image_url  := coalesce(nullif(NEW.featured_image_url, ''), v_first_image);
  NEW.reading_minutes := greatest(1, round(v_words / 200.0)::INT);
  NEW.has_video :=
       v_blob ~* 'youtube|youtu\.be|vimeo|wistia|\.mp4|player\.|embed/|watch\?v='
    OR v_meta ~* '(^|[[:space:]_-])video($|[[:space:]_-])'
    OR NEW.slug ~* '-video$|^video-';
  NEW.has_tutorial :=
       v_blob ~* 'passo[[:space:]._-]*0?1\y'
    OR v_meta ~* 'passo[[:space:]]*a[[:space:]]*passo|guia[[:space:]]+passo';

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS posts_derived_fields ON public.posts;
CREATE TRIGGER posts_derived_fields
  BEFORE INSERT OR UPDATE OF content, title, slug, excerpt, featured_image_url ON public.posts
  FOR EACH ROW EXECUTE FUNCTION public.compute_post_derived_fields();

-- Recomputes derived fields for every post (run after restoring data).
CREATE OR REPLACE FUNCTION public.refresh_post_derived_fields()
RETURNS INT
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  v_count INT;
BEGIN
  -- Touching `content` fires posts_derived_fields; keep updated_at untouched.
  ALTER TABLE public.posts DISABLE TRIGGER posts_updated_at;
  UPDATE public.posts SET content = content;
  GET DIAGNOSTICS v_count = ROW_COUNT;
  ALTER TABLE public.posts ENABLE TRIGGER posts_updated_at;
  RETURN v_count;
END;
$$;

REVOKE ALL ON FUNCTION public.refresh_post_derived_fields() FROM PUBLIC, anon, authenticated;

-- -----------------------------------------------------------------------------
-- Auth helpers
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.has_role(required_roles public.user_role[])
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = (SELECT auth.uid())
      AND is_active = true
      AND role = ANY(required_roles)
  );
$$;

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  INSERT INTO public.profiles (id, email, full_name, role, is_active)
  VALUES (
    NEW.id,
    NEW.email,
    COALESCE(NEW.raw_user_meta_data->>'full_name', ''),
    'editor',
    true
  )
  ON CONFLICT (id) DO NOTHING;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

CREATE OR REPLACE FUNCTION public.ensure_user_profile()
RETURNS public.profiles
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_user auth.users%ROWTYPE;
  v_profile public.profiles%ROWTYPE;
  v_profile_count INT;
BEGIN
  SELECT * INTO v_user FROM auth.users WHERE id = auth.uid();
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  SELECT * INTO v_profile FROM public.profiles WHERE id = auth.uid();
  IF FOUND THEN
    RETURN v_profile;
  END IF;

  SELECT count(*) INTO v_profile_count FROM public.profiles;

  INSERT INTO public.profiles (id, email, full_name, role, is_active)
  VALUES (
    v_user.id,
    v_user.email,
    COALESCE(v_user.raw_user_meta_data->>'full_name', ''),
    CASE WHEN v_profile_count = 0 THEN 'super_admin'::public.user_role ELSE 'editor'::public.user_role END,
    true
  )
  RETURNING * INTO v_profile;

  RETURN v_profile;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_update_invited_profile(
  target_user_id UUID,
  target_full_name TEXT,
  target_role public.user_role
)
RETURNS public.profiles
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  result public.profiles;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'NOT_AUTHENTICATED';
  END IF;

  IF NOT public.has_role(ARRAY['super_admin']::public.user_role[]) THEN
    RAISE EXCEPTION 'FORBIDDEN';
  END IF;

  UPDATE public.profiles
  SET full_name = target_full_name,
      role = target_role,
      is_active = true
  WHERE id = target_user_id
  RETURNING * INTO result;

  IF result.id IS NULL THEN
    RAISE EXCEPTION 'USER_NOT_FOUND';
  END IF;

  RETURN result;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_list_profiles()
RETURNS TABLE (
  id UUID,
  email TEXT,
  full_name TEXT,
  avatar_url TEXT,
  role public.user_role,
  is_active BOOLEAN,
  created_at TIMESTAMPTZ,
  updated_at TIMESTAMPTZ,
  email_confirmed_at TIMESTAMPTZ
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'NOT_AUTHENTICATED';
  END IF;

  IF NOT public.has_role(ARRAY['super_admin']::public.user_role[]) THEN
    RAISE EXCEPTION 'FORBIDDEN';
  END IF;

  RETURN QUERY
  SELECT p.id, p.email, p.full_name, p.avatar_url, p.role, p.is_active,
         p.created_at, p.updated_at, u.email_confirmed_at
  FROM public.profiles p
  INNER JOIN auth.users u ON u.id = p.id
  ORDER BY p.created_at DESC;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_reset_user_password(
  target_user_id UUID,
  new_password TEXT
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'NOT_AUTHENTICATED';
  END IF;

  IF NOT public.has_role(ARRAY['super_admin']::public.user_role[]) THEN
    RAISE EXCEPTION 'FORBIDDEN';
  END IF;

  IF new_password IS NULL OR char_length(new_password) < 6 THEN
    RAISE EXCEPTION 'INVALID_PASSWORD';
  END IF;

  UPDATE auth.users
  SET encrypted_password = crypt(new_password, gen_salt('bf', 10)),
      updated_at = now()
  WHERE id = target_user_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'USER_NOT_FOUND';
  END IF;
END;
$$;

-- -----------------------------------------------------------------------------
-- Feedback RPCs (public, write through SECURITY DEFINER only)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_post_feedback_summary(p_post_id UUID)
RETURNS TABLE (likes_count INT, dislikes_count INT, avg_csat NUMERIC, csat_count INT)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    COUNT(*) FILTER (WHERE vote = 1)::INT,
    COUNT(*) FILTER (WHERE vote = -1)::INT,
    ROUND(AVG(csat_score)::NUMERIC, 1),
    COUNT(*) FILTER (WHERE csat_score IS NOT NULL)::INT
  FROM public.post_feedback
  WHERE post_id = p_post_id
    AND EXISTS (SELECT 1 FROM public.posts WHERE posts.id = p_post_id AND posts.status = 'published');
$$;

CREATE OR REPLACE FUNCTION public.submit_post_feedback(
  p_post_id UUID,
  p_visitor_key TEXT,
  p_vote SMALLINT DEFAULT NULL,
  p_comment TEXT DEFAULT NULL,
  p_csat_score SMALLINT DEFAULT NULL
)
RETURNS TABLE (
  likes_count INT,
  dislikes_count INT,
  avg_csat NUMERIC,
  csat_count INT,
  user_vote SMALLINT,
  user_csat SMALLINT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_likes INT;
  v_dislikes INT;
  v_avg_csat NUMERIC;
  v_csat_count INT;
  v_comment TEXT;
  v_vote SMALLINT;
  v_csat SMALLINT;
BEGIN
  IF p_vote IS NOT NULL AND p_vote NOT IN (-1, 1) THEN
    RAISE EXCEPTION 'INVALID_VOTE';
  END IF;

  IF p_csat_score IS NOT NULL AND (p_csat_score < 0 OR p_csat_score > 5) THEN
    RAISE EXCEPTION 'INVALID_CSAT';
  END IF;

  IF length(trim(p_visitor_key)) < 8 THEN
    RAISE EXCEPTION 'INVALID_VISITOR_KEY';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.posts WHERE id = p_post_id AND status = 'published') THEN
    RAISE EXCEPTION 'POST_NOT_FOUND';
  END IF;

  v_comment := NULLIF(trim(p_comment), '');

  IF v_comment IS NOT NULL AND length(v_comment) > 1000 THEN
    RAISE EXCEPTION 'COMMENT_TOO_LONG';
  END IF;

  IF p_vote IS NULL AND p_csat_score IS NULL AND v_comment IS NULL THEN
    RAISE EXCEPTION 'EMPTY_FEEDBACK';
  END IF;

  INSERT INTO public.post_feedback (post_id, visitor_key, vote, comment, csat_score)
  VALUES (p_post_id, p_visitor_key, p_vote, v_comment, p_csat_score)
  ON CONFLICT (post_id, visitor_key)
  DO UPDATE SET
    vote = COALESCE(EXCLUDED.vote, post_feedback.vote),
    comment = COALESCE(EXCLUDED.comment, post_feedback.comment),
    csat_score = COALESCE(EXCLUDED.csat_score, post_feedback.csat_score),
    updated_at = now();

  SELECT vote, csat_score INTO v_vote, v_csat
  FROM public.post_feedback
  WHERE post_id = p_post_id AND visitor_key = p_visitor_key;

  SELECT
    COUNT(*) FILTER (WHERE vote = 1),
    COUNT(*) FILTER (WHERE vote = -1),
    ROUND(AVG(csat_score)::NUMERIC, 1),
    COUNT(*) FILTER (WHERE csat_score IS NOT NULL)
  INTO v_likes, v_dislikes, v_avg_csat, v_csat_count
  FROM public.post_feedback
  WHERE post_id = p_post_id;

  RETURN QUERY SELECT v_likes, v_dislikes, v_avg_csat, v_csat_count, v_vote, v_csat;
END;
$$;

-- -----------------------------------------------------------------------------
-- Analytics write RPCs (public, deduplicated)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.record_post_view(p_post_id UUID, p_visitor_key TEXT)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF length(trim(p_visitor_key)) < 8 THEN
    RAISE EXCEPTION 'INVALID_VISITOR_KEY';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.posts WHERE id = p_post_id AND status = 'published') THEN
    RETURN;
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.post_view_events
    WHERE post_id = p_post_id
      AND visitor_key = p_visitor_key
      AND viewed_at > now() - interval '30 minutes'
  ) THEN
    RETURN;
  END IF;

  INSERT INTO public.post_view_events (post_id, visitor_key) VALUES (p_post_id, p_visitor_key);
END;
$$;

CREATE OR REPLACE FUNCTION public.record_search_event(
  p_query_text TEXT,
  p_results_count INT,
  p_visitor_key TEXT
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_query TEXT := lower(trim(p_query_text));
BEGIN
  IF length(trim(p_visitor_key)) < 8 THEN
    RAISE EXCEPTION 'INVALID_VISITOR_KEY';
  END IF;

  IF length(v_query) < 2 THEN
    RETURN;
  END IF;

  IF p_results_count < 0 THEN
    RAISE EXCEPTION 'INVALID_RESULTS_COUNT';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.search_events
    WHERE visitor_key = p_visitor_key
      AND lower(trim(query_text)) = v_query
      AND searched_at > now() - interval '5 minutes'
  ) THEN
    RETURN;
  END IF;

  INSERT INTO public.search_events (query_text, results_count, visitor_key)
  VALUES (trim(p_query_text), p_results_count, p_visitor_key);
END;
$$;

CREATE OR REPLACE FUNCTION public.record_reading_session(
  p_post_id UUID,
  p_visitor_key TEXT,
  p_duration_seconds INT
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF length(trim(p_visitor_key)) < 8 THEN
    RAISE EXCEPTION 'INVALID_VISITOR_KEY';
  END IF;

  IF p_duration_seconds < 5 OR p_duration_seconds > 7200 THEN
    RETURN;
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.posts WHERE id = p_post_id AND status = 'published') THEN
    RETURN;
  END IF;

  INSERT INTO public.post_reading_sessions (post_id, visitor_key, duration_seconds)
  VALUES (p_post_id, p_visitor_key, p_duration_seconds);
END;
$$;

CREATE OR REPLACE FUNCTION public.upsert_post_broken_link(
  p_post_id UUID,
  p_url TEXT,
  p_status_code INT DEFAULT NULL,
  p_is_broken BOOLEAN DEFAULT true
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT public.has_role(ARRAY['super_admin', 'editor']::public.user_role[]) THEN
    RAISE EXCEPTION 'FORBIDDEN';
  END IF;

  IF length(trim(p_url)) < 4 THEN
    RAISE EXCEPTION 'INVALID_URL';
  END IF;

  INSERT INTO public.post_broken_links (post_id, url, status_code, is_broken, checked_at)
  VALUES (p_post_id, trim(p_url), p_status_code, p_is_broken, now())
  ON CONFLICT (post_id, url)
  DO UPDATE SET status_code = EXCLUDED.status_code,
                is_broken = EXCLUDED.is_broken,
                checked_at = now();
END;
$$;

-- -----------------------------------------------------------------------------
-- Aggregate read RPCs (return a few KB instead of whole tables)
-- -----------------------------------------------------------------------------

-- Public: published post counts per category and per tag (home, search sidebar,
-- categories index).
CREATE OR REPLACE FUNCTION public.get_public_taxonomy_counts()
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT jsonb_build_object(
    'categories', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('categoryId', category_id, 'postCount', post_count))
      FROM (
        SELECT category_id, count(*)::INT AS post_count
        FROM public.posts
        WHERE status = 'published' AND category_id IS NOT NULL
        GROUP BY category_id
      ) c
    ), '[]'::jsonb),
    'tags', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name, 'slug', t.slug, 'postCount', x.post_count))
      FROM (
        SELECT pt.tag_id, count(*)::INT AS post_count
        FROM public.post_tags pt
        JOIN public.posts p ON p.id = pt.post_id AND p.status = 'published'
        GROUP BY pt.tag_id
      ) x
      JOIN public.tags t ON t.id = x.tag_id
    ), '[]'::jsonb)
  );
$$;

-- Admin: dashboard cards + posts per month (America/Sao_Paulo).
CREATE OR REPLACE FUNCTION public.get_admin_dashboard_stats(p_months INT DEFAULT 12)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_result JSONB;
BEGIN
  IF NOT public.has_role(ARRAY['super_admin', 'editor', 'viewer']::public.user_role[]) THEN
    RAISE EXCEPTION 'FORBIDDEN';
  END IF;

  SELECT jsonb_build_object(
    'totalPosts',     (SELECT count(*) FROM public.posts),
    'draftPosts',     (SELECT count(*) FROM public.posts WHERE status = 'draft'),
    'publishedPosts', (SELECT count(*) FROM public.posts WHERE status = 'published'),
    'archivedPosts',  (SELECT count(*) FROM public.posts WHERE status = 'archived'),
    'activeUsers',    (SELECT count(*) FROM public.profiles WHERE is_active),
    'totalUsers',     (SELECT count(*) FROM public.profiles),
    'postsPerMonth',  COALESCE((
      SELECT jsonb_agg(jsonb_build_object('monthKey', month_key, 'count', total) ORDER BY month_key)
      FROM (
        SELECT to_char(coalesce(published_at, created_at) AT TIME ZONE 'America/Sao_Paulo', 'YYYY-MM') AS month_key,
               count(*)::INT AS total
        FROM public.posts
        WHERE coalesce(published_at, created_at)
              >= (date_trunc('month', now() AT TIME ZONE 'America/Sao_Paulo')
                  - make_interval(months => greatest(p_months, 1) - 1)) AT TIME ZONE 'America/Sao_Paulo'
        GROUP BY 1
      ) m
    ), '[]'::jsonb)
  ) INTO v_result;

  RETURN v_result;
END;
$$;

-- Admin: full analytics dashboard, same shape as DashboardAnalytics in
-- src/types/database.ts (resolutionRate is computed by the client).
CREATE OR REPLACE FUNCTION public.get_dashboard_analytics()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_result JSONB;
BEGIN
  IF NOT public.has_role(ARRAY['super_admin', 'editor', 'viewer']::public.user_role[]) THEN
    RAISE EXCEPTION 'FORBIDDEN';
  END IF;

  WITH published AS (
    SELECT id, title, slug, author_id, category_id, published_at
    FROM public.posts
    WHERE status = 'published'
  ),
  view_counts AS (
    SELECT v.post_id, count(*)::INT AS view_count
    FROM public.post_view_events v
    JOIN published p ON p.id = v.post_id
    GROUP BY v.post_id
  ),
  never_viewed AS (
    SELECT p.*
    FROM published p
    WHERE NOT EXISTS (SELECT 1 FROM view_counts vc WHERE vc.post_id = p.id)
  ),
  search_terms AS (
    SELECT lower(btrim(query_text)) AS term_key,
           min(btrim(query_text)) AS label,
           count(*)::INT AS total,
           count(*) FILTER (WHERE results_count = 0)::INT AS zero_total
    FROM public.search_events
    WHERE btrim(query_text) <> ''
    GROUP BY 1
  )
  SELECT jsonb_build_object(
    'totalViews', COALESCE((SELECT sum(view_count) FROM view_counts), 0),
    'averageReadingSeconds', (SELECT round(avg(duration_seconds))::INT FROM public.post_reading_sessions),
    'mostViewedPosts', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('postId', p.id, 'title', p.title, 'slug', p.slug, 'viewCount', vc.view_count)
                       ORDER BY vc.view_count DESC)
      FROM (SELECT * FROM view_counts ORDER BY view_count DESC LIMIT 8) vc
      JOIN published p ON p.id = vc.post_id
    ), '[]'::jsonb),
    'neverViewedCount', (SELECT count(*) FROM never_viewed),
    'neverViewedPosts', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('postId', n.id, 'title', n.title, 'slug', n.slug)
                       ORDER BY n.published_at DESC NULLS LAST)
      FROM (SELECT * FROM never_viewed ORDER BY published_at DESC NULLS LAST LIMIT 8) n
    ), '[]'::jsonb),
    'topSearchTerms', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('term', s.label, 'count', s.total) ORDER BY s.total DESC)
      FROM (SELECT * FROM search_terms ORDER BY total DESC LIMIT 8) s
    ), '[]'::jsonb),
    'zeroResultSearches', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('term', s.label, 'count', s.zero_total) ORDER BY s.zero_total DESC)
      FROM (SELECT * FROM search_terms WHERE zero_total > 0 ORDER BY zero_total DESC LIMIT 8) s
    ), '[]'::jsonb),
    'feedbackLikes',    (SELECT count(*) FROM public.post_feedback WHERE vote = 1),
    'feedbackDislikes', (SELECT count(*) FROM public.post_feedback WHERE vote = -1),
    'topAuthors', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('name', a.name, 'postCount', a.total) ORDER BY a.total DESC)
      FROM (
        SELECT coalesce(nullif(btrim(pr.full_name), ''), nullif(btrim(pr.email), '')) AS name,
               count(*)::INT AS total
        FROM published p
        JOIN public.profiles pr ON pr.id = p.author_id
        WHERE coalesce(nullif(btrim(pr.full_name), ''), nullif(btrim(pr.email), '')) IS NOT NULL
        GROUP BY p.author_id, 1
        ORDER BY total DESC
        LIMIT 8
      ) a
    ), '[]'::jsonb),
    'contentByCategory', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('name', c.name, 'slug', c.slug, 'postCount', c.total) ORDER BY c.total DESC)
      FROM (
        SELECT cat.name, cat.slug, count(*)::INT AS total
        FROM published p
        JOIN public.categories cat ON cat.id = p.category_id
        GROUP BY cat.id, cat.name, cat.slug
        ORDER BY total DESC
        LIMIT 8
      ) c
    ), '[]'::jsonb),
    'contentByTag', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('name', t.name, 'slug', t.slug, 'postCount', t.total) ORDER BY t.total DESC)
      FROM (
        SELECT tg.name, tg.slug, count(*)::INT AS total
        FROM public.post_tags pt
        JOIN published p ON p.id = pt.post_id
        JOIN public.tags tg ON tg.id = pt.tag_id
        GROUP BY tg.id, tg.name, tg.slug
        ORDER BY total DESC
        LIMIT 8
      ) t
    ), '[]'::jsonb),
    'analyticsAvailable', true
  ) INTO v_result;

  RETURN v_result;
END;
$$;

-- -----------------------------------------------------------------------------
-- Grants
-- -----------------------------------------------------------------------------
GRANT USAGE ON SCHEMA public TO anon, authenticated;

-- Supabase grants everything to anon by default; RLS is the real barrier, but
-- anon has no reason to write directly to any table, so remove that path.
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON ALL TABLES IN SCHEMA public FROM anon;

GRANT SELECT ON public.profiles, public.categories, public.tags, public.posts,
               public.post_tags, public.media_assets TO anon, authenticated;
GRANT INSERT, UPDATE, DELETE ON public.profiles, public.categories, public.tags,
               public.posts, public.post_tags, public.media_assets TO authenticated;
GRANT SELECT ON public.post_feedback, public.post_view_events, public.search_events,
               public.post_reading_sessions TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.post_broken_links TO authenticated;

GRANT EXECUTE ON FUNCTION public.has_role(public.user_role[]) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.ensure_user_profile() TO authenticated;

REVOKE ALL ON FUNCTION public.admin_update_invited_profile(UUID, TEXT, public.user_role) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_update_invited_profile(UUID, TEXT, public.user_role) TO authenticated;
REVOKE ALL ON FUNCTION public.admin_list_profiles() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_list_profiles() TO authenticated;
REVOKE ALL ON FUNCTION public.admin_reset_user_password(UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_reset_user_password(UUID, TEXT) TO authenticated;

GRANT EXECUTE ON FUNCTION public.get_post_feedback_summary(UUID) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.submit_post_feedback(UUID, TEXT, SMALLINT, TEXT, SMALLINT) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_post_view(UUID, TEXT) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_search_event(TEXT, INT, TEXT) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_reading_session(UUID, TEXT, INT) TO anon, authenticated;
REVOKE ALL ON FUNCTION public.upsert_post_broken_link(UUID, TEXT, INT, BOOLEAN) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.upsert_post_broken_link(UUID, TEXT, INT, BOOLEAN) TO authenticated;

GRANT EXECUTE ON FUNCTION public.get_public_taxonomy_counts() TO anon, authenticated;
REVOKE ALL ON FUNCTION public.get_admin_dashboard_stats(INT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_admin_dashboard_stats(INT) TO authenticated;
REVOKE ALL ON FUNCTION public.get_dashboard_analytics() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_dashboard_analytics() TO authenticated;

-- -----------------------------------------------------------------------------
-- Row Level Security
-- (SELECT has_role(...)) / (SELECT auth.uid()) run once per query, not per row.
-- -----------------------------------------------------------------------------
ALTER TABLE public.profiles              ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.categories            ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tags                  ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.posts                 ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.post_tags             ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.media_assets          ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.post_feedback         ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.post_view_events      ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.search_events         ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.post_reading_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.post_broken_links     ENABLE ROW LEVEL SECURITY;

-- profiles: author names are shown on public articles, so anon can read.
DROP POLICY IF EXISTS "Profiles are readable" ON public.profiles;
CREATE POLICY "Profiles are readable"
  ON public.profiles FOR SELECT TO anon, authenticated USING (true);

DROP POLICY IF EXISTS "Users can update own profile" ON public.profiles;
CREATE POLICY "Users can update own profile"
  ON public.profiles FOR UPDATE TO authenticated
  USING (id = (SELECT auth.uid()))
  WITH CHECK (id = (SELECT auth.uid()));

DROP POLICY IF EXISTS "Super admins manage profiles" ON public.profiles;
CREATE POLICY "Super admins manage profiles"
  ON public.profiles FOR ALL TO authenticated
  USING ((SELECT public.has_role(ARRAY['super_admin']::public.user_role[])))
  WITH CHECK ((SELECT public.has_role(ARRAY['super_admin']::public.user_role[])));

-- categories / tags: public read, editors write
DROP POLICY IF EXISTS "Categories are public readable" ON public.categories;
CREATE POLICY "Categories are public readable"
  ON public.categories FOR SELECT TO anon, authenticated USING (true);

DROP POLICY IF EXISTS "Editors manage categories" ON public.categories;
CREATE POLICY "Editors manage categories"
  ON public.categories FOR ALL TO authenticated
  USING ((SELECT public.has_role(ARRAY['super_admin', 'editor']::public.user_role[])))
  WITH CHECK ((SELECT public.has_role(ARRAY['super_admin', 'editor']::public.user_role[])));

DROP POLICY IF EXISTS "Tags are public readable" ON public.tags;
CREATE POLICY "Tags are public readable"
  ON public.tags FOR SELECT TO anon, authenticated USING (true);

DROP POLICY IF EXISTS "Editors manage tags" ON public.tags;
CREATE POLICY "Editors manage tags"
  ON public.tags FOR ALL TO authenticated
  USING ((SELECT public.has_role(ARRAY['super_admin', 'editor']::public.user_role[])))
  WITH CHECK ((SELECT public.has_role(ARRAY['super_admin', 'editor']::public.user_role[])));

-- posts
DROP POLICY IF EXISTS "Posts readable" ON public.posts;
CREATE POLICY "Posts readable"
  ON public.posts FOR SELECT TO anon, authenticated
  USING (
    status = 'published'
    OR (SELECT public.has_role(ARRAY['super_admin', 'editor', 'viewer']::public.user_role[]))
  );

DROP POLICY IF EXISTS "Editors insert posts" ON public.posts;
CREATE POLICY "Editors insert posts"
  ON public.posts FOR INSERT TO authenticated
  WITH CHECK ((SELECT public.has_role(ARRAY['super_admin', 'editor']::public.user_role[])));

DROP POLICY IF EXISTS "Editors update posts" ON public.posts;
CREATE POLICY "Editors update posts"
  ON public.posts FOR UPDATE TO authenticated
  USING ((SELECT public.has_role(ARRAY['super_admin', 'editor']::public.user_role[])))
  WITH CHECK ((SELECT public.has_role(ARRAY['super_admin', 'editor']::public.user_role[])));

DROP POLICY IF EXISTS "Editors delete posts" ON public.posts;
CREATE POLICY "Editors delete posts"
  ON public.posts FOR DELETE TO authenticated
  USING ((SELECT public.has_role(ARRAY['super_admin', 'editor']::public.user_role[])));

-- post_tags: visible when the post is visible
DROP POLICY IF EXISTS "Post tags readable" ON public.post_tags;
CREATE POLICY "Post tags readable"
  ON public.post_tags FOR SELECT TO anon, authenticated
  USING (
    (SELECT public.has_role(ARRAY['super_admin', 'editor', 'viewer']::public.user_role[]))
    OR EXISTS (
      SELECT 1 FROM public.posts
      WHERE posts.id = post_tags.post_id AND posts.status = 'published'
    )
  );

DROP POLICY IF EXISTS "Editors manage post tags" ON public.post_tags;
CREATE POLICY "Editors manage post tags"
  ON public.post_tags FOR ALL TO authenticated
  USING ((SELECT public.has_role(ARRAY['super_admin', 'editor']::public.user_role[])))
  WITH CHECK ((SELECT public.has_role(ARRAY['super_admin', 'editor']::public.user_role[])));

-- media_assets
DROP POLICY IF EXISTS "Media assets are public readable" ON public.media_assets;
CREATE POLICY "Media assets are public readable"
  ON public.media_assets FOR SELECT TO anon, authenticated USING (true);

DROP POLICY IF EXISTS "Editors manage media" ON public.media_assets;
CREATE POLICY "Editors manage media"
  ON public.media_assets FOR ALL TO authenticated
  USING ((SELECT public.has_role(ARRAY['super_admin', 'editor']::public.user_role[])))
  WITH CHECK ((SELECT public.has_role(ARRAY['super_admin', 'editor']::public.user_role[])));

-- feedback / analytics: admins read; public writes go through the RPCs above
DROP POLICY IF EXISTS "Admins read post feedback" ON public.post_feedback;
CREATE POLICY "Admins read post feedback"
  ON public.post_feedback FOR SELECT TO authenticated
  USING ((SELECT public.has_role(ARRAY['super_admin', 'editor', 'viewer']::public.user_role[])));

DROP POLICY IF EXISTS "Admins read post view events" ON public.post_view_events;
CREATE POLICY "Admins read post view events"
  ON public.post_view_events FOR SELECT TO authenticated
  USING ((SELECT public.has_role(ARRAY['super_admin', 'editor', 'viewer']::public.user_role[])));

DROP POLICY IF EXISTS "Admins read search events" ON public.search_events;
CREATE POLICY "Admins read search events"
  ON public.search_events FOR SELECT TO authenticated
  USING ((SELECT public.has_role(ARRAY['super_admin', 'editor', 'viewer']::public.user_role[])));

DROP POLICY IF EXISTS "Admins read reading sessions" ON public.post_reading_sessions;
CREATE POLICY "Admins read reading sessions"
  ON public.post_reading_sessions FOR SELECT TO authenticated
  USING ((SELECT public.has_role(ARRAY['super_admin', 'editor', 'viewer']::public.user_role[])));

DROP POLICY IF EXISTS "Admins read broken links" ON public.post_broken_links;
CREATE POLICY "Admins read broken links"
  ON public.post_broken_links FOR SELECT TO authenticated
  USING ((SELECT public.has_role(ARRAY['super_admin', 'editor', 'viewer']::public.user_role[])));

DROP POLICY IF EXISTS "Admins manage broken links" ON public.post_broken_links;
CREATE POLICY "Admins manage broken links"
  ON public.post_broken_links FOR ALL TO authenticated
  USING ((SELECT public.has_role(ARRAY['super_admin', 'editor']::public.user_role[])))
  WITH CHECK ((SELECT public.has_role(ARRAY['super_admin', 'editor']::public.user_role[])));

-- -----------------------------------------------------------------------------
-- Storage: buckets and policies
-- Public buckets serve files by URL without any SELECT policy; the
-- authenticated SELECT policy below is what upsert/remove need.
-- -----------------------------------------------------------------------------
INSERT INTO storage.buckets (id, name, public)
VALUES ('media-images', 'media-images', true),
       ('media-videos', 'media-videos', true)
ON CONFLICT (id) DO UPDATE SET public = EXCLUDED.public;

DROP POLICY IF EXISTS "Authenticated read media" ON storage.objects;
CREATE POLICY "Authenticated read media"
  ON storage.objects FOR SELECT TO authenticated
  USING (bucket_id IN ('media-images', 'media-videos'));

DROP POLICY IF EXISTS "Authenticated upload media" ON storage.objects;
CREATE POLICY "Authenticated upload media"
  ON storage.objects FOR INSERT TO authenticated
  WITH CHECK (bucket_id IN ('media-images', 'media-videos'));

DROP POLICY IF EXISTS "Authenticated update media" ON storage.objects;
CREATE POLICY "Authenticated update media"
  ON storage.objects FOR UPDATE TO authenticated
  USING (bucket_id IN ('media-images', 'media-videos'))
  WITH CHECK (bucket_id IN ('media-images', 'media-videos'));

DROP POLICY IF EXISTS "Authenticated delete media" ON storage.objects;
CREATE POLICY "Authenticated delete media"
  ON storage.objects FOR DELETE TO authenticated
  USING (bucket_id IN ('media-images', 'media-videos'));

-- =============================================================================
-- Done. Next: restore data (see supabase/new-project/README.md), then run
--   SELECT public.refresh_post_derived_fields();
-- =============================================================================

-- ======================== PART 3: backfill derived columns ====================
SELECT public.refresh_post_derived_fields() AS posts_atualizados;
