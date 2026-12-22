import { supabase } from '@/lib/supabase/client'
import { sha256Hex } from '@/lib/fileHash'
import { compressImageFile } from '@/lib/imageCompression'
import { cachedQuery, invalidateQueryCache } from '@/lib/queryCache'
import {
  buildStoragePath,
  getBucketForMimeType,
  getMediaTypeFromMime,
  storageAdapter,
} from '@/lib/storage/supabaseStorageAdapter'
import type { MediaAsset } from '@/types/database'

export const MEDIA_IMAGE_EXTENSIONS = ['png', 'jpg', 'jpeg', 'webp'] as const
export const MEDIA_IMAGE_ACCEPT = 'image/png,image/jpeg,image/webp'

// The library has ~2,000 rows; reopening the media page or the image picker
// reuses the list instead of downloading it again. Uploads/deletes invalidate it.
export function fetchMediaAssets(type?: string): Promise<MediaAsset[]> {
  return cachedQuery(`media:list:${type ?? 'all'}`, () => loadMediaAssets(type))
}

async function loadMediaAssets(type?: string): Promise<MediaAsset[]> {
  let query = supabase.from('media_assets').select('*').order('created_at', { ascending: false })

  if (type) query = query.eq('type', type)

  const { data, error } = await query
  if (error) throw error
  return data ?? []
}

export async function uploadMedia(file: File, userId: string, altText?: string): Promise<MediaAsset> {
  const contentHash = await sha256Hex(file)

  const { data: existing } = await supabase
    .from('media_assets')
    .select('*')
    .eq('content_hash', contentHash)
    .maybeSingle()

  if (existing) {
    return existing
  }

  // The hash above is of the original file, so re-uploading the same picture
  // still finds the existing asset; what is stored is the compressed version.
  const uploadFile = await compressImageFile(file)
  const bucket = getBucketForMimeType(uploadFile.type)
  const path = buildStoragePath(uploadFile.name)
  const { url } = await storageAdapter.upload(uploadFile, bucket, path)

  const { data, error } = await supabase
    .from('media_assets')
    .insert({
      filename: path.split('/').pop() ?? uploadFile.name,
      original_name: file.name,
      mime_type: uploadFile.type,
      size_bytes: uploadFile.size,
      storage_path: path,
      public_url: url,
      type: getMediaTypeFromMime(file.type),
      uploaded_by: userId,
      alt_text: altText ?? null,
      content_hash: contentHash,
    })
    .select()
    .single()

  if (error) throw error
  invalidateQueryCache('media:')
  return data
}

export async function deleteMedia(asset: MediaAsset): Promise<void> {
  const bucket = asset.type === 'video' ? 'media-videos' : 'media-images'
  await storageAdapter.delete(bucket, asset.storage_path)
  const { error } = await supabase.from('media_assets').delete().eq('id', asset.id)
  if (error) throw error
  invalidateQueryCache('media:')
}

export async function deleteMediaBatch(
  assets: MediaAsset[],
): Promise<{ deleted: number; failed: number }> {
  const results = await Promise.allSettled(assets.map((asset) => deleteMedia(asset)))
  const deleted = results.filter((result) => result.status === 'fulfilled').length
  return { deleted, failed: assets.length - deleted }
}
