'use client'

import { useState } from 'react'
import { Flag } from 'lucide-react'
import { apiPost, ApiError } from '@/lib/api'
import { Button, Modal } from '@/components/ui'
import type { PostQuestionReportResponse, QuestionReportKind } from '@/types/api'

/**
 * The reasons a user can pick, in the order they appear.
 *
 * `QuestionReportKind` comes from the generated API types, so this array
 * cannot name a kind the server does not accept -- adding one to the zod
 * enum and forgetting it here leaves it unoffered, which is visible;
 * offering one the server rejects would be a 400 the user cannot act on.
 */
const KINDS: readonly { value: QuestionReportKind; label: string; hint: string }[] = [
  { value: 'ANSWER', label: '答案有誤', hint: '標示的正確答案跟實際不符' },
  { value: 'CONTENT', label: '題目內容有誤', hint: '題幹、選項或附圖有錯字、缺漏或矛盾' },
  { value: 'EXPLANATION', label: '解析有誤', hint: '解析算錯、說不通，或跟答案互相矛盾' },
  { value: 'DISPLAY', label: '顯示異常', hint: '排版錯亂、公式或圖片沒顯示出來' },
  { value: 'OTHER', label: '其他', hint: '上面都不是，請在下面說明' },
]

const DETAIL_MAX = 1000

/**
 * 問題回報: one question, one report.
 *
 * Lives next to the question rather than behind the contact form on
 * purpose. Here the client knows which question is being reported and
 * the server fills in its parent and subject, so a report costs the
 * reporter one sentence instead of a screenshot and a description of
 * which question they mean. The dialog is deliberately short for the
 * same reason -- four named reasons that need no typing, and free text
 * only when nothing else fits.
 *
 * `reported` is session-local and not read back from the server: there
 * is no endpoint listing the caller's own reports, because the button's
 * state is worth neither a request on every card nor a column in the
 * reply response. Reloading the page offers the button again, and the
 * server answers a genuine duplicate with ALREADY_REPORTED -- which this
 * dialog shows as "already received", the true answer either way.
 */
export default function QuestionReportButton({
  questionId,
  className = '',
}: {
  questionId: number
  className?: string
}) {
  const [open, setOpen] = useState(false)
  const [kind, setKind] = useState<QuestionReportKind>('ANSWER')
  const [detail, setDetail] = useState('')
  const [submitting, setSubmitting] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [reported, setReported] = useState(false)

  const detailRequired = kind === 'OTHER'
  const detailMissing = detailRequired && detail.trim() === ''

  const close = () => {
    setOpen(false)
    setError(null)
  }

  const submit = async () => {
    setSubmitting(true)
    setError(null)
    try {
      await apiPost<PostQuestionReportResponse>('question-report', {
        questionId,
        kind,
        // Omitted rather than sent empty: the server's schema takes an
        // optional non-empty string, so '' would be a 400 on a field the
        // user deliberately left blank.
        detail: detail.trim() === '' ? undefined : detail.trim(),
      })
      setReported(true)
      setOpen(false)
    } catch (e) {
      // Each branch is a different thing for the user to do, which is
      // why they are separate messages rather than one failure notice.
      // The codes are the backend's (src/routes/questionReport.ts).
      if (e instanceof ApiError && e.code === 'ALREADY_REPORTED') {
        setReported(true)
        setOpen(false)
      } else if (e instanceof ApiError && e.code === 'TOO_MANY_OPEN_REPORTS') {
        setError('你已經有很多筆回報還在處理中，等我們處理完一部分後就可以再回報。')
      } else if (e instanceof ApiError && e.status === 401) {
        setError('登入狀態已過期，請重新登入後再回報。')
      } else if (e instanceof ApiError && e.status === 404) {
        setError('找不到這一題，它可能已經被移除了。')
      } else {
        setError('送出失敗，請稍後再試。')
      }
    } finally {
      setSubmitting(false)
    }
  }

  // Stays on screen as a disabled control rather than disappearing: a
  // button that vanishes after being pressed reads as a glitch, and this
  // way the card still says that this question was reported.
  if (reported) {
    return (
      <span className={`question-report-button ${className}`} aria-disabled="true">
        <Flag size={16} strokeWidth={2} aria-hidden="true" />
        已回報
      </span>
    )
  }

  return (
    <>
      <button
        type="button"
        className={`question-report-button ${className}`}
        onClick={() => setOpen(true)}
      >
        <Flag size={16} strokeWidth={2} aria-hidden="true" />
        問題回報
      </button>

      {open && (
        <Modal title="問題回報" onClose={close}>
          <p className="text-sm text-black-600">
            這一題哪裡有問題？我們會逐筆看過。如果你知道正確答案或錯在哪裡，
            寫下來會讓我們改得更快，也更不容易改錯。
          </p>

          <fieldset className="question-report-kinds">
            <legend>問題類型</legend>
            {KINDS.map((item) => (
              <label key={item.value}>
                <input
                  type="radio"
                  name="question-report-kind"
                  value={item.value}
                  checked={kind === item.value}
                  onChange={() => setKind(item.value)}
                />
                <span>
                  <strong>{item.label}</strong>
                  <small>{item.hint}</small>
                </span>
              </label>
            ))}
          </fieldset>

          <label className="question-report-detail">
            <span>
              補充說明
              {detailRequired ? '（選「其他」時必填）' : '（可不填）'}
            </span>
            <textarea
              value={detail}
              onChange={(e) => setDetail(e.target.value.slice(0, DETAIL_MAX))}
              rows={3}
              maxLength={DETAIL_MAX}
              placeholder="例如：答案應該是 B，因為…"
            />
            <small>
              {detail.length}/{DETAIL_MAX}
            </small>
          </label>

          {error && (
            <p className="question-report-error" role="alert">
              {error}
            </p>
          )}

          <div className="sp-dialog-actions">
            <Button variant="secondary" onClick={close} disabled={submitting}>
              取消
            </Button>
            <Button onClick={submit} loading={submitting} disabled={detailMissing}>
              {submitting ? '送出中…' : '送出回報'}
            </Button>
          </div>
        </Modal>
      )}
    </>
  )
}
