'use client'

import { useMemo, useState } from 'react'
import { ApiError, apiPost } from '@/lib/api'
import { toApiImage } from '@/lib/imageFile'
import { figureSlots, replaceFigureToken } from '@/lib/questionFigure'
import type { PostQuestionFigureResponse } from '@/types/api'

// Mirrors backend_new's QUESTION_FIGURE_MIME_TYPES, which is narrower than
// what the screenshot uploader accepts: a figure ends up in an <img> a
// student looks at, so PDF (not a valid img source) and HEIC/HEIF (decode
// only on Apple platforms) are out, however happily they would upload.
const ACCEPTED_MIME_TYPES = ['image/jpeg', 'image/png', 'image/webp']

const describeFigureError = (e: unknown): string => {
  if (!(e instanceof ApiError))
    return `上傳失敗：${e instanceof Error ? e.message : String(e)}`
  if (e.status === 400) return '圖片格式或大小不符（僅接受 JPG／PNG／WebP）。'
  if (e.status === 401 || e.status === 403) return '需要管理員權限才能上傳圖片。'
  if (e.status === 429) return '上傳過於頻繁，請稍等一下再試。'
  return `上傳失敗（${e.status}），請再試一次。`
}

/**
 * Fills a question's figure placeholders, and replaces the figures already
 * uploaded, by rewriting the text they appear in.
 *
 * **Every upload is a new object under a fresh random key; nothing is
 * overwritten in S3.** Replacing the bytes at the existing key would be
 * less code and is the wrong answer twice over: the question's `content`
 * would not change, so `markFacebookPostStale` would see no content
 * change and leave the published post standing with the old figure baked
 * into its image, forever and silently (Facebook has no endpoint that
 * swaps a published photo -- see AGENTS.md); and the old bytes would sit
 * in every browser that had already loaded them, since the figure URL is
 * the S3 object's own and carries no Cache-Control. A new URL makes the
 * content change, which is exactly what both of those need. The
 * superseded object is deliberately left in place: a page already open,
 * and a post already published, still point at it.
 *
 * Works on text rather than parsed objects so it can run while a draft is
 * still being hand-edited (and therefore possibly unparseable JSON), and
 * so the admin's own formatting survives.
 */
export default function QuestionFigurePanel({
  text,
  onReplace,
  hint,
}: {
  /** The content or draft holding the figures -- HTML or JSON, either way. */
  text: string
  /** Receives the text with every occurrence of one token swapped. */
  onReplace: (next: string) => void
  /** What this panel is for here; the two callers are in different flows. */
  hint: string
}) {
  // Which placeholder is uploading, and the last error, keyed by token so
  // two placeholders report independently.
  const [busyToken, setBusyToken] = useState<string | null>(null)
  const [errors, setErrors] = useState<Record<string, string>>({})

  // See lib/questionFigure.ts for what counts as a figure here, and why
  // the placeholders come first.
  const slots = useMemo(() => figureSlots(text), [text])

  if (slots.length === 0) return null

  const handlePick = async (token: string, file: File | undefined) => {
    if (!file || busyToken !== null) return
    setErrors((prev) => ({ ...prev, [token]: '' }))

    if (!ACCEPTED_MIME_TYPES.includes(file.type)) {
      setErrors((prev) => ({ ...prev, [token]: '僅接受 JPG／PNG／WebP。' }))
      return
    }

    setBusyToken(token)
    try {
      const image = await toApiImage(file)
      if (!image) {
        setErrors((prev) => ({ ...prev, [token]: '圖片太大且無法自動縮小，請自行縮圖後再試。' }))
        return
      }

      const { url } = await apiPost<PostQuestionFigureResponse, typeof image>(
        'question/image/figure',
        image
      )

      onReplace(replaceFigureToken(text, token, url))
    } catch (e) {
      setErrors((prev) => ({ ...prev, [token]: describeFigureError(e) }))
    } finally {
      setBusyToken(null)
    }
  }

  return (
    <section className="rounded-spirit-card border border-amber-300 bg-amber-50/60 p-4">
      <h3 className="text-sm font-bold text-black-900">題目圖片（{slots.length}）</h3>
      <p className="mt-1 text-xs text-black-700">{hint}</p>

      <ul className="mt-3 space-y-2">
        {slots.map((slot) => (
          <li key={slot.token} className="flex flex-wrap items-center gap-3">
            <span
              className={`rounded px-1.5 py-0.5 text-xs ${
                slot.filled
                  ? 'bg-white/70 text-black-500'
                  : 'bg-amber-200/70 font-medium text-black-800'
              }`}
            >
              {slot.filled ? '已上傳' : '待補'}
            </span>
            {slot.filled ? (
              // The URL, not the markup around it: the <img> tag is in the
              // content field above and this row only identifies which
              // figure is which. Opens so the admin can check they are
              // replacing the one they meant.
              <a
                href={slot.token}
                target="_blank"
                rel="noreferrer"
                className="max-w-[22rem] truncate font-mono text-xs text-blue-700 underline"
              >
                {slot.token}
              </a>
            ) : (
              <code className="rounded bg-white/70 px-2 py-1 font-mono text-xs text-black-800">
                {slot.token}
              </code>
            )}
            <input
              type="file"
              accept={ACCEPTED_MIME_TYPES.join(',')}
              disabled={busyToken !== null}
              onChange={(e) => {
                const file = e.target.files?.[0]
                // Cleared so picking the same file again after an error
                // still fires a change event.
                e.target.value = ''
                void handlePick(slot.token, file)
              }}
              className="text-xs text-black-700 file:mr-2 file:rounded-md file:border file:border-brown-300 file:bg-white file:px-3 file:py-1 file:text-xs file:text-black-700 disabled:opacity-50"
            />
            {busyToken === slot.token && <span className="text-xs text-black-500">上傳中…</span>}
            {errors[slot.token] && (
              <span className="text-xs text-red-600">{errors[slot.token]}</span>
            )}
          </li>
        ))}
      </ul>
    </section>
  )
}
