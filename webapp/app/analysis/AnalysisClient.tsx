'use client'

/**
 * The /analysis page: the one request per section, and the paywall.
 *
 * The cards themselves live in `@/components/analysis` -- they are
 * presentational, and /admin/user/analysis renders the same set for a
 * user an admin picked. What stays here is what is particular to the
 * owner's own page: fetching the caller's own record, and deciding
 * whether the subscriber-only sections are shown or locked.
 */

import { useEffect, useState } from 'react'
import { formatNumber } from '@/lib/number'
import { apiFetch } from '@/lib/api'
import { useAuth } from '@/contexts/AuthContext'
import { ButtonLink, LoadingState } from '@/components/ui'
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
import type {
  GetAnalysisOverviewResponse,
  GetUserHistoryResponse,
  GetUserStatsResponse,
} from '@/types/api'

// ─── Paywall ─────────────────────────────────────────────────────────────

function LockedProCard({ title, blurb }: { title: string; blurb: string }) {
  return (
    <div className={styles.card}>
      <h2 className={`mb-2 ${styles.cardTitle}`}>{title}</h2>
      <p className={`mb-4 text-sm ${styles.bodyText}`}>{blurb}</p>
      <ButtonLink href="/subscription" size="sm">
        查看訂閱方案
      </ButtonLink>
    </div>
  )
}

// Owns the one request and the one entitlement decision for the whole
// subscriber-only section. Both cards below are presentational, so
// there is no way for them to drift into fetching separately again.
function ProAnalysisSections() {
  const { subscription } = useAuth()
  const [data, setData] = useState<GetAnalysisOverviewResponse | null>(null)
  const [entitled, setEntitled] = useState<boolean | null>(null)
  const [failed, setFailed] = useState(false)

  useEffect(() => {
    if (subscription === null) return

    setData(null)
    setEntitled(null)
    setFailed(false)

    apiFetch<GetAnalysisOverviewResponse>('analysis/overview', {
        speedDays: SPEED_DAYS,
        riskLimit: 10,
        progressDays: PROGRESS_DAYS,
      })
      .then((overview) => {
        setData(overview)
        setEntitled(true)
      })
      .catch((error: unknown) => {
        // The analysis endpoint is the source of truth for entitlement.
        // In particular, a cancelled subscription remains entitled until
        // currentPeriodEnd even though its billing state is no longer active.
        if ((error as { status?: number }).status === 403) {
          setEntitled(false)
          return
        }

        // A network/server failure is not evidence that the user is free.
        // Keep the analysis cards visible and let their existing error state
        // offer a retry instead of incorrectly showing an upgrade prompt.
        setEntitled(true)
        setFailed(true)
      })
  }, [subscription])

  // null means sync or the entitlement request has not answered yet. It is
  // not the same as "not subscribed", so avoid flashing the locked cards.
  if (subscription === null || entitled === null) return null

  if (!entitled)
    return (
      <>
        <LockedProCard
          title="進步曲線"
          blurb="訂閱後可看見整體與各科熟練度隨時間的變化，掌握自己是否真的在進步。"
        />
        <LockedProCard
          title="遺忘風險提示"
          blurb="訂閱後可看見哪些觀念正在被遺忘，並依急迫度排出優先複習順序。"
        />
        <LockedProCard
          title="答題速度分析"
          blurb="訂閱後可比較你在每個科目的答題速度與平台中位數，看出哪一科想太久。"
        />
      </>
    )

  return (
    <>
      <ProgressCard progress={data?.progress ?? null} failed={failed} />
      <ForgettingRiskCard items={data?.forgettingRisk ?? null} failed={failed} />
      <SpeedCard items={data?.speed ?? null} failed={failed} />
    </>
  )
}

// ─── Main Component ───────────────────────────────────────────────────────────

export default function AnalysisClient() {
  const [stats, setStats] = useState<GetUserStatsResponse | null>(null)
  const [history, setHistory] = useState<GetUserHistoryResponse | null>(null)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)

  useEffect(() => {
    Promise.all([
      apiFetch<GetUserStatsResponse>('user/stats'),
      apiFetch<GetUserHistoryResponse>('user/history'),
    ])
      .then(([s, h]) => {
        setStats(s)
        setHistory(h)
      })
      .catch(() => setError('無法載入學習資料，請確認已登入。'))
      .finally(() => setLoading(false))
  }, [])

  if (loading) {
    return <LoadingState />
  }

  if (error) {
    return (
      <div className={styles.errorCard}>
        <p className="text-sm">{error}</p>
        <a
          href="/"
          className={styles.errorLink}
        >
          回首頁登入
        </a>
      </div>
    )
  }

  return (
    <div className={styles.content}>
      {history && (
        <>
          <section className={styles.introScene}>
            <div className={styles.titleBand}>
              <div className={styles.titleBandInner}>
                <div className={styles.titleCopy}>
                  <h1 className={styles.pageTitle}>學習分析</h1>
                  <p>掌握練習成果，看見每一次進步</p>
                </div>
              </div>
            </div>
            <div className={styles.summaryGrid}>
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
          </section>
          <HistorySection history={history} />
        </>
      )}

      <div className={styles.proSections}>
        <ProAnalysisSections />
      </div>

      {stats && stats.length > 0 && (
        <>
          <h2 className={styles.sectionTitle}>當前熟練度</h2>
          <div className={styles.subjectGrid}>
            {stats.map((stat) => (
              <SubjectCard key={stat.id} stat={stat} />
            ))}
          </div>
        </>
      )}
    </div>
  )
}
