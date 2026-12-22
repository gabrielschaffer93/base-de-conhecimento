# Referência do banco antigo (passo 0) — 22/12/2026

Resultado do `03_verify_migration.sql` no projeto antigo. Após a migração, o
projeto novo deve dar exatamente os mesmos valores.

| item | total | fingerprint |
|---|---|---|
| auth.users | 25 | f8850f6c42a5af9b3ef151a69d19d142 |
| profiles | 25 | b1e4fb0b0ded4cd4b4ee7cca29be4fcd |
| categories | 34 | 00e146062a47053bf1fe461177cd62b2 |
| tags | 55 | 71bdb80ff450428b3fec93695f7c953e |
| posts (all) | 355 | 911f9b7272fe9f552f19357fb9fbfe72 |
| posts published / draft / archived | 352 / 1 / 2 | — |
| posts (content) | 355 | 9d7fecd1495db367f659260877aa0fde ¹ |
| posts_text_only | 355 | e690a88ac5672e9001859b1bb7faff01 |
| post_tags | 419 | b8ede21922fe9e1bd02d9817ed3143f8 |
| media_assets | 1902 | 0f570e1d45fa6d18b67f14f6f20a7a59 ¹ |
| post_feedback | 253 | 60195a44b7c39b4387b51bc32dd2a27d |
| post_view_events | 56998 ² | — |
| search_events | 7149 ² | — |
| post_reading_sessions | 22503 ² | — |
| post_broken_links | 0 | — |
| storage media-images | 2035 | 23a278ba1bd2b4c6fda8e10f20f1ce5d |
| storage media-videos | 0 | — |

¹ Muda de propósito depois do `02_rewrite_storage_urls.sql` (troca do endereço
das imagens). `posts_text_only` não muda.

² Métricas continuam crescendo enquanto o site antigo recebe visitas. Rode a
consulta de novo logo antes da exportação (passo 3) e use esses números.

Inventário: posts 355, categories 34, tags 55, post_tags 419, profiles 25,
media_assets 1902, post_feedback 253, post_view_events 56997,
post_reading_sessions 22503, search_events 7149, post_broken_links 0,
bucket media-images 2035, bucket media-videos 0.
