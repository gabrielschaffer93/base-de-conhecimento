/**
 * Copies every Storage file from the OLD Supabase project to the NEW one,
 * keeping the same bucket and path (so only the host in URLs changes; see
 * supabase/new-project/02_rewrite_storage_urls.sql).
 *
 * Usage (PowerShell):
 *   $env:OLD_SUPABASE_URL="https://<old-ref>.supabase.co"
 *   $env:OLD_SUPABASE_SERVICE_ROLE_KEY="<old service_role key>"
 *   $env:NEW_SUPABASE_URL="https://<new-ref>.supabase.co"
 *   $env:NEW_SUPABASE_SERVICE_ROLE_KEY="<new service_role key>"
 *   npm run migrate:storage
 *
 * Safe to re-run: files that already exist in the new project are skipped.
 * The service_role keys stay in the terminal session; never commit them.
 */
import { createClient, type SupabaseClient } from '@supabase/supabase-js'

const BUCKETS = ['media-images', 'media-videos']
const ONE_YEAR_SECONDS = '31536000'
const PAGE_SIZE = 1000

function requireEnv(name: string): string {
  const value = process.env[name]?.trim()
  if (!value) {
    console.error(`Missing environment variable ${name}`)
    process.exit(1)
  }
  return value
}

const source = createClient(requireEnv('OLD_SUPABASE_URL'), requireEnv('OLD_SUPABASE_SERVICE_ROLE_KEY'), {
  auth: { persistSession: false },
})
const target = createClient(requireEnv('NEW_SUPABASE_URL'), requireEnv('NEW_SUPABASE_SERVICE_ROLE_KEY'), {
  auth: { persistSession: false },
})

async function listAllFiles(client: SupabaseClient, bucket: string, prefix = ''): Promise<string[]> {
  const files: string[] = []
  let offset = 0

  for (;;) {
    const { data, error } = await client.storage
      .from(bucket)
      .list(prefix, { limit: PAGE_SIZE, offset, sortBy: { column: 'name', order: 'asc' } })
    if (error) throw new Error(`list ${bucket}/${prefix}: ${error.message}`)
    if (!data || data.length === 0) break

    for (const entry of data) {
      const path = prefix ? `${prefix}/${entry.name}` : entry.name
      // Folders have no id/metadata in the Storage list API.
      if (entry.id === null || entry.metadata === null) {
        files.push(...(await listAllFiles(client, bucket, path)))
      } else if (entry.name !== '.emptyFolderPlaceholder') {
        files.push(path)
      }
    }

    if (data.length < PAGE_SIZE) break
    offset += PAGE_SIZE
  }

  return files
}

async function ensureBucket(bucket: string) {
  const { data } = await target.storage.getBucket(bucket)
  if (data) return
  const { error } = await target.storage.createBucket(bucket, { public: true })
  if (error) throw new Error(`create bucket ${bucket}: ${error.message}`)
}

async function copyBucket(bucket: string) {
  const { data: sourceBucket, error: bucketError } = await source.storage.getBucket(bucket)
  if (bucketError || !sourceBucket) {
    console.log(`- ${bucket}: not found in the old project, skipped`)
    return
  }

  await ensureBucket(bucket)

  const [sourceFiles, targetFiles] = await Promise.all([
    listAllFiles(source, bucket),
    listAllFiles(target, bucket),
  ])
  const alreadyCopied = new Set(targetFiles)
  const pending = sourceFiles.filter((path) => !alreadyCopied.has(path))

  console.log(`- ${bucket}: ${sourceFiles.length} files, ${pending.length} to copy`)

  let copied = 0
  const failures: string[] = []

  for (const path of pending) {
    try {
      const { data: blob, error: downloadError } = await source.storage.from(bucket).download(path)
      if (downloadError || !blob) throw new Error(downloadError?.message ?? 'empty download')

      const { error: uploadError } = await target.storage.from(bucket).upload(path, blob, {
        cacheControl: ONE_YEAR_SECONDS,
        contentType: blob.type || undefined,
        upsert: true,
      })
      if (uploadError) throw new Error(uploadError.message)

      copied += 1
      if (copied % 25 === 0) console.log(`  ${copied}/${pending.length}`)
    } catch (error) {
      failures.push(`${path}: ${error instanceof Error ? error.message : String(error)}`)
    }
  }

  console.log(`  copied ${copied}, failed ${failures.length}`)
  for (const failure of failures) console.log(`  ! ${failure}`)
}

async function main() {
  for (const bucket of BUCKETS) {
    await copyBucket(bucket)
  }
  console.log('Done. Run supabase/new-project/02_rewrite_storage_urls.sql next.')
}

main().catch((error) => {
  console.error(error)
  process.exit(1)
})
