'use client'

import { useCallback, useEffect, useState } from 'react'
import { apiFetch, apiPut, LIMIT } from '@/lib/api'
import MathJaxArea from '@/components/MathJaxArea'
import Pagination from '@/components/Pagination'
import { Badge, Button, EmptyState, ErrorState, LoadingState, PageHeader } from '@/components/ui'
import { readableAnswer } from '@/lib/answerDisplay'
import type {
  GetQuestionReportReviewResponse,
  PutQuestionReportStatusResponse,
  QuestionReportReviewEntry,
  QuestionReportStatus,
} from '@/types/api'
import styles from './questionReport.module.css'

/**
 * The review queue for 問題回報.
 *
 * Shows the reported sub-question with its answer key beside what the
 * reporter said, because that comparison is the whole job -- a reviewer
 * who has to open /admin/question to see the key will stop clearing the
 * queue. The 題組 passage is printed above the sub-question for the same
 * reason: a report on 第 3 題 of a reading comprehension cannot be judged
 * without the passage.
 *
 * Deliberately has no edit controls. Fixing a question happens in
 * /admin/question, which already owns that form; duplicating it here
 * would be a second way to write the same row.
 */
const KIND_LABEL: Record<QuestionReportReviewEntry['kind'], string> = {
  ANSWER: '答案有誤',
  CONTENT: '題目內容有誤',
  EXPLANATION: '解析有誤',
  DISPLAY: '顯示異常',
  OTHER: '其他',
}

const STATUS_LABEL: Record<QuestionReportStatus, string> = {
  open: '待處理',
  resolved: '已處理',
  rejected: '不是問題',
}

// 'all' is a filter, never a status a row can hold -- which is why it is
// only in this list and not in STATUS_LABEL.
const FILTERS = [
  { value: 'open', label: '待處理' },
  { value: 'resolved', label: '已處理' },
  { value: 'rejected', label: '不是問題' },
  { value: 'all', label: '全部' },
] as const

type Filter = (typeof FILTERS)[number]['value']

const formatDateTime = (value: string | null) =>
  value ? new Date(value).toLocaleString('zh-TW') : '—'

function Rendered({ html, className = '' }: { html: string | null; className?: string }) {
  if (!html) return <p className={styles.noContent}>（無內容）</p>
  return (
    <div
      dangerouslySetInnerHTML={{ __html: html }}
      className={`prose prose-sm max-w-none text-black-900 ${className}`}
    />
  )
}

function ReportCard({
  entry,
  busy,
  onSetStatus,
}: {
  entry: QuestionReportReviewEntry
  busy: boolean
  onSetStatus: (status: QuestionReportStatus) => void
}) {
  const question = entry.question
  // Through readableAnswer so a MULTIPLE's OXOX and a CLOZE's option
  // indices read here the way they read to the user who reported them.
  const answer =
    question === null
      ? null
      : readableAnswer(question.type, question.answer, question.options) ?? question.answer

  return (
    <article className={styles.card}>
      <header className={styles.cardHeader}>
        <div className={styles.cardHeading}>
          <Badge tone={entry.status === 'open' ? 'growth' : 'neutral'}>
            {STATUS_LABEL[entry.status]}
          </Badge>
          <strong>{KIND_LABEL[entry.kind]}</strong>
          <span className={styles.meta}>#{entry.id}</span>
          <span className={styles.meta}>{entry.subject.name}</span>
        </div>
        <div className={styles.meta}>
          回報於 {formatDateTime(entry.createdAt)}
          {entry.handledAt !== null && `　處理於 ${formatDateTime(entry.handledAt)}`}
        </div>
      </header>

      <dl className={styles.reporter}>
        <dt>回報者</dt>
        <dd>
          {entry.reporter.name ?? '（無名稱）'}
          <span className={styles.meta}>{entry.reporter.email ?? `#${entry.reporter.id}`}</span>
        </dd>
      </dl>

      {entry.detail !== null && <blockquote className={styles.detail}>{entry.detail}</blockquote>}

      {question === null ? (
        <EmptyState>這一題已經被刪除，只剩回報內容。</EmptyState>
      ) : (
        <div className={styles.question}>
          {entry.parentQuestion !== null && (
            <div className={styles.passage}>
              <span className={styles.meta}>題組（#{entry.parentQuestion.id}）</span>
              <Rendered html={entry.parentQuestion.content} />
            </div>
          )}
          <span className={styles.meta}>
            題目 #{question.id}
            {entry.parentQuestion !== null && '（子題）'}
          </span>
          <Rendered html={question.content} />
          <p className={styles.answer}>
            標示的正確答案：<strong>{answer ?? '—'}</strong>
            {question.options && <span className={styles.meta}>選項：{question.options}</span>}
          </p>
          {/* No deep link to /admin/question: that page's filters are
              component state, not query parameters, so a
              `?questionId=` would be dropped and land the reviewer on an
              unfiltered list -- worse than no link, because it looks
              like it went somewhere. The id and the subject above are
              what they filter by once there. */}
        </div>
      )}

      {/* Only the transitions that are not already this row's state, so
          the buttons never offer a no-op write. */}
      <div className={styles.actions}>
        {entry.status !== 'resolved' && (
          <Button onClick={() => onSetStatus('resolved')} disabled={busy} loading={busy}>
            標記已處理
          </Button>
        )}
        {entry.status !== 'rejected' && (
          <Button variant="secondary" onClick={() => onSetStatus('rejected')} disabled={busy}>
            不是問題
          </Button>
        )}
        {entry.status !== 'open' && (
          <Button variant="ghost" onClick={() => onSetStatus('open')} disabled={busy}>
            重新開啟
          </Button>
        )}
      </div>
    </article>
  )
}

export default function QuestionReportClient() {
  const [filter, setFilter] = useState<Filter>('open')
  const [data, setData] = useState<GetQuestionReportReviewResponse | null>(null)
  const [page, setPage] = useState(1)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)
  const [busyId, setBusyId] = useState<number | null>(null)

  const fetchPage = useCallback(
    async (p: number, status: Filter) => {
      setLoading(true)
      setError(null)
      try {
        const body = await apiFetch<GetQuestionReportReviewResponse>('question-report/review', {
          status,
          offset: p > 1 ? (p - 1) * LIMIT : undefined,
          limit: LIMIT,
        })
        setData(body)
        setPage(p)
      } catch {
        setError('無法載入問題回報，請確認你以管理者帳號登入。')
      } finally {
        setLoading(false)
      }
    },
    []
  )

  useEffect(() => {
    fetchPage(1, filter)
  }, [fetchPage, filter])

  /**
   * Writes one row's status and then reloads the page it is on.
   *
   * The refetch is in its own try block, and a failure is reported as
   * stale figures rather than as a failed action: the write already
   * succeeded, and telling the reviewer it failed invites them to click
   * again. Reloading rather than patching in place is right here because
   * closing a report usually removes it from the list being viewed, and
   * the counts in the tabs move with it.
   */
  const setStatus = async (id: number, status: QuestionReportStatus) => {
    setBusyId(id)
    setError(null)
    try {
      await apiPut<PutQuestionReportStatusResponse>(`question-report/review/${id}/status`, {
        status,
      })
    } catch {
      setError(
        status === 'open'
          ? '無法重新開啟：這位使用者對同一題可能已經有一筆待處理的回報。'
          : '無法更新狀態，請稍後再試。'
      )
      setBusyId(null)
      return
    } finally {
      setBusyId(null)
    }

    try {
      await fetchPage(page, filter)
    } catch {
      setError('狀態已更新，但列表重新載入失敗，畫面上的資料可能不是最新的。')
    }
  }

  return (
    <div className="pb-page-bottom">
      <PageHeader
        title="問題回報"
        subtitle={
          data === null ? undefined : <>待處理 {data.openTotal} 筆</>
        }
      />

      <div className={styles.filters} role="tablist" aria-label="回報狀態">
        {FILTERS.map((item) => (
          <button
            key={item.value}
            type="button"
            role="tab"
            aria-selected={filter === item.value}
            className={`${styles.filter} ${filter === item.value ? styles.filterActive : ''}`}
            onClick={() => setFilter(item.value)}
          >
            {item.label}
          </button>
        ))}
      </div>

      {error && <ErrorState className="mb-4">{error}</ErrorState>}

      {loading && data === null ? (
        <LoadingState />
      ) : data === null || data.data.length === 0 ? (
        <EmptyState>
          {filter === 'open' ? '沒有待處理的回報。' : '這個狀態下沒有回報。'}
        </EmptyState>
      ) : (
        <>
          <MathJaxArea className={styles.list}>
            {data.data.map((entry) => (
              <ReportCard
                key={entry.id}
                entry={entry}
                busy={busyId === entry.id}
                onSetStatus={(status) => setStatus(entry.id, status)}
              />
            ))}
          </MathJaxArea>
          <Pagination
            page={page}
            totalPages={data.paginate.totalPages}
            onChange={(p) => fetchPage(p, filter)}
            disabled={loading}
            className="mt-6"
          />
        </>
      )}
    </div>
  )
}
