/**
 * Shrinks images in the browser before they are uploaded to Storage.
 * Every view of an article downloads its images, so smaller files mean
 * less Supabase egress. Photos and screenshots become WebP at most
 * MAX_DIMENSION px wide/tall; anything else is returned untouched.
 */

const MAX_DIMENSION = 1920
const WEBP_QUALITY = 0.82
const MIN_BYTES_TO_COMPRESS = 150 * 1024
const COMPRESSIBLE_TYPES = new Set(['image/png', 'image/jpeg', 'image/webp'])

function loadImage(file: File): Promise<HTMLImageElement> {
  return new Promise((resolve, reject) => {
    const url = URL.createObjectURL(file)
    const image = new Image()
    image.onload = () => {
      URL.revokeObjectURL(url)
      resolve(image)
    }
    image.onerror = () => {
      URL.revokeObjectURL(url)
      reject(new Error('Não foi possível ler a imagem.'))
    }
    image.src = url
  })
}

function canvasToBlob(canvas: HTMLCanvasElement): Promise<Blob | null> {
  return new Promise((resolve) => canvas.toBlob(resolve, 'image/webp', WEBP_QUALITY))
}

export async function compressImageFile(file: File): Promise<File> {
  if (!COMPRESSIBLE_TYPES.has(file.type)) return file
  if (typeof document === 'undefined') return file

  try {
    const image = await loadImage(file)
    const largestSide = Math.max(image.naturalWidth, image.naturalHeight)
    const needsResize = largestSide > MAX_DIMENSION

    if (!needsResize && file.size < MIN_BYTES_TO_COMPRESS) return file

    const scale = needsResize ? MAX_DIMENSION / largestSide : 1
    const width = Math.round(image.naturalWidth * scale)
    const height = Math.round(image.naturalHeight * scale)

    const canvas = document.createElement('canvas')
    canvas.width = width
    canvas.height = height
    const context = canvas.getContext('2d')
    if (!context) return file
    context.drawImage(image, 0, 0, width, height)

    const blob = await canvasToBlob(canvas)
    if (!blob || blob.type !== 'image/webp' || blob.size >= file.size) return file

    const baseName = file.name.replace(/\.[^.]+$/, '') || 'imagem'
    return new File([blob], `${baseName}.webp`, { type: 'image/webp', lastModified: Date.now() })
  } catch {
    // Never block an upload because compression failed.
    return file
  }
}
