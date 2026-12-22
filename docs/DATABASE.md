# Database

## ER Diagram

```mermaid
erDiagram
    auth_users ||--|| profiles : extends
    profiles ||--o{ posts : authors
    profiles ||--o{ media_assets : uploads
    categories ||--o{ posts : contains
    categories ||--o{ categories : parent
    posts ||--o{ post_tags : has
    tags ||--o{ post_tags : tagged

    profiles {
        uuid id PK
        text email
        text full_name
        user_role role
        boolean is_active
    }

    posts {
        uuid id PK
        text title
        text slug UK
        jsonb content
        post_status status
        uuid category_id FK
        uuid author_id FK
        timestamptz published_at
    }

    categories {
        uuid id PK
        text name
        text slug UK
        uuid parent_id FK
    }

    tags {
        uuid id PK
        text name
        text slug UK
    }

    media_assets {
        uuid id PK
        text storage_path
        text public_url
        media_type type
        uuid uploaded_by FK
    }
```

## Enums

- `user_role`: `super_admin`, `editor`, `viewer`
- `post_status`: `draft`, `published`, `archived`
- `media_type`: `image`, `video`, `document`

## Content format

Post `content` column stores **TipTap JSON** (ProseMirror document). Example:

```json
{
  "type": "doc",
  "content": [
    { "type": "paragraph", "content": [{ "type": "text", "text": "Hello" }] }
  ]
}
```

## Derived columns (egress)

`posts` also stores four columns derived from `content` by the trigger
`posts_derived_fields`, so lists and cards never download the post body:

| Column | Meaning |
|--------|---------|
| `card_image_url` | `featured_image_url`, or the first image in the content |
| `reading_minutes` | Words in the content / 200, minimum 1 |
| `has_video` | Video embed/link, or "video" in title/slug/excerpt |
| `has_tutorial` | "Passo 1" in the content, or "passo a passo" in the title/excerpt |

The trigger also fills `excerpt` when it is empty. After a bulk restore, run
`SELECT public.refresh_post_derived_fields();`.

## Aggregate RPCs

| Function | Who | Returns |
|----------|-----|---------|
| `get_public_taxonomy_counts()` | anon | Published posts per category and tag |
| `get_admin_dashboard_stats(p_months)` | viewer+ | Dashboard counters and posts per month |
| `get_dashboard_analytics()` | viewer+ | Every analytics block of the dashboard |

## Indexes

| Table | Index | Purpose |
|-------|-------|---------|
| posts | (status, published_at), (status, created_at), updated_at | Public and admin listings |
| posts | partial on has_video / has_tutorial | Search filters "Vídeos" / "Tutoriais" |
| posts | GIN full-text (portuguese) | Search on title + excerpt |
| post_tags | tag_id | Tag pages and counts |
| post_view_events | (post_id, visitor_key, viewed_at) | View dedupe and counts |
| search_events | (visitor_key, searched_at) | Search dedupe |
| media_assets | type, uploaded_by, created_at, content_hash | Media library |

## RLS summary

- **Published posts**: readable by `anon`
- **`anon` never writes to tables directly**: feedback and analytics go through
  `SECURITY DEFINER` RPCs; the admin requires login
- **Draft/archived posts**: readable by authenticated roles only
- **Write operations**: `super_admin` and `editor` only
- **User management**: `super_admin` only
- **Profiles**: users update own record; admins manage all

## Migrations

Location: `supabase/migrations/` (incremental history; apply in the SQL Editor
or with `supabase db push`).

- **Current project:** `20261222000000_egress_optimizations.sql` brings the
  existing database up to the schema the app expects (derived columns, aggregate
  RPCs, RLS and indexes). Run it before deploying the front-end.
- **New project (if ever needed):** `supabase/new-project/01_schema.sql` creates
  the whole schema in one file; the steps are in `supabase/new-project/README.md`.

## First admin user

After signing up via the app or Supabase Auth:

```sql
UPDATE profiles
SET role = 'super_admin'
WHERE email = 'your-email@company.com';
```

## Seed data

Run `supabase/seed.sql` for sample categories and tags.
