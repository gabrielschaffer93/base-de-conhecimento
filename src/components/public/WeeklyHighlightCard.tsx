import { Link } from 'react-router-dom'
import { POST_PLACEHOLDER_IMAGE_PATH } from '@/config/publicSite'
import { getPostPreviewText } from '@/lib/utils'
import { getPostCardInfo } from '@/lib/postContent'
import type { WeeklyHighlight } from '@/features/home/homePageService'
import styles from './WeeklyHighlightCard.module.css'

interface WeeklyHighlightCardProps {
  highlight: WeeklyHighlight
}

export function WeeklyHighlightCard({ highlight }: WeeklyHighlightCardProps) {
  const { post } = highlight
  const categoryLabel = post.category?.name ?? 'Artigo'
  const previewText = post.excerpt ?? (post.content ? getPostPreviewText(post.content, 160) : '')
  const { imageUrl } = getPostCardInfo(post)

  return (
    <article className={styles.card}>
      <div className={styles.media}>
        {imageUrl ? (
          <img src={imageUrl} alt="" className={styles.image} loading="lazy" decoding="async" />
        ) : (
          <div className={styles.imageFallback} aria-hidden="true">
            <img src={POST_PLACEHOLDER_IMAGE_PATH} alt="" className={styles.placeholderIcon} />
          </div>
        )}
      </div>
      <div className={styles.content}>
        <span className={styles.tag}>{categoryLabel.toUpperCase()}</span>
        <h3>{post.title}</h3>
        {previewText && <p>{previewText}</p>}
        <Link to={`/artigos/${post.slug}`} className={styles.readMore}>
          Ler artigo completo →
        </Link>
      </div>
    </article>
  )
}
