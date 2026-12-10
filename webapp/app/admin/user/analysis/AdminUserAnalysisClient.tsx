'use client'

import { useEffect, useState } from 'react'
import { useSearchParams } from 'next/navigation'
import { apiFetch } from '@/lib/api'
import { formatNumber } from '@/lib/number'
import { ErrorState, LoadingState, PageHeader } from '@/components/ui'
import styles from '@/components/analysis/analysis.module.css'
import {
  ForgettingRiskCard,
  HistorySection,
  PROGRESS_DAYS,
  ProgressCard,
  SPEED_DAYS,
  SpeedCard,
  StatCard,
  SubjectCard,
} from '@/components/analysis'
import UserIdentityCard from '../UserIdentityCard'
import type { GetUserAnalysisResponse } from '@/types/api'

/**
 * How many at-risk concepts to ask for.
 *
 * The user's own page asks for 10, which is a reading list. This is a
 * review tool rather than a to-do list, so it asks for the server's own
 * default instead -- still bounded, and 20 is enough to see whether a
 * user's problem is one subject or all of them.
 */
const RISK_LIMIT = 20

export default function AdminUserAnalysisClient() {
  const searchParams = useSearchParams()
  const idParam = searchParams.get('id')
  const userId = idParam !== null && idParam !== '' ? Number(idParam) : null

  const [data, setData] = useState<GetUserAnalysisResponse | null>(null)
  const [error, setError] = useState<string | null>(null)

  useEffect(() => {
    if (userId === null || !Number.isInteger(userId)) {
      setError('網址缺少使用者 ID，請從使用者管理頁面進入。')
      return
    }

    setData(null)
    setError(null)
    apiFetch<GetUserAnalysisResponse>(`user/${userId}/analysis`, {
      progressDays: PROGRESS_DAYS,
      speedDays: SPEED_DAYS,
      riskLimit: RISK_LIMIT,
    })
      .then(setData)
      .catch((e: unknown) => {
        setError(
          (e as { status?: number }).status === 404
            ? `找不到使用者 ${idParam}。`
            : '無法載入這位使用者的學習分析。'
        )
      })
  }, [userId, idParam])

  if (error !== null) return <ErrorState>{error}</ErrorState>
  if (data === null) return <LoadingState />

  const { user, stats, history, overview } = data

  return (
    <div className="pb-page-bottom">
      <PageHeader title="使用者學習分析" />

      <UserIdentityCard
        user={user}
        other={{ href: `/admin/user/guardian/?id=${user.id}`, label: '看精靈養成狀態 →' }}
      />

      {/* The same cards the user sees on /analysis, in the same order, so
          an admin reading a support question is looking at what the person
          asking is looking at. What is deliberately absent is the paywall:
          the three subscriber-only sections are always rendered here,
          because the endpoint behind this page reports them whatever the
          user has bought. */}
      {/* mb-6 on top of the module's own margin: that one is 8px because
          on /analysis this grid sits in a hero scene it deliberately
          overlaps, and here there is nothing above it to overlap. */}
      <div className={`${styles.summaryGrid} mb-6`}>
        <StatCard
          label="總刷題數"
          value={formatNumber(history.totalAttempts)}
          unit="題"
          iconSrc="/icon-total-questions.svg"
          tone="blue"
        />
        <StatCard
          label="總得分率"
          value={Math.round(history.overallAccuracy)}
          unit="%"
          sub="平均正確率"
          iconSrc="/icon-accuracy.svg"
          tone="orange"
        />
        <StatCard
          label="連續天數"
          value={history.streakDays}
          unit="天"
          iconSrc="/icon-streak-days.svg"
          tone="green"
        />
      </div>

      <HistorySection history={history} />

      {/* failed={false} throughout: this page makes one request for all
          three sections, so a failure is the whole page's and has already
          been reported above. The per-card error state exists for the
          user's own page, where the sections can arrive separately. */}
      <div className={styles.proSections}>
        <ProgressCard progress={overview.progress} failed={false} />
        <ForgettingRiskCard items={overview.forgettingRisk} failed={false} />
        <SpeedCard items={overview.speed} failed={false} />
      </div>

      {stats.length > 0 ? (
        <>
          <h2 className={styles.sectionTitle}>當前熟練度</h2>
          <div className={styles.subjectGrid}>
            {stats.map((stat) => (
              <SubjectCard key={stat.id} stat={stat} />
            ))}
          </div>
        </>
      ) : (
        <p className="mt-6 text-sm text-black-500">
          這位使用者還沒有任何觀念熟練度資料 —— 尚未作答過，或作答紀錄還沒累積到任何觀念。
        </p>
      )}
    </div>
  )
}
