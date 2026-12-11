'use client'

import { useEffect, useState } from 'react'
import { useSearchParams } from 'next/navigation'
import { apiFetch } from '@/lib/api'
import { formatNumber } from '@/lib/number'
import { ErrorState, LoadingState, PageHeader, Progress } from '@/components/ui'
import { artworkFor, spiritCatalog, spiritImage } from '@/lib/guardianArtwork'
import UserIdentityCard from '../UserIdentityCard'
import type { GetUserGuardianResponse, Guardian } from '@/types/api'

/**
 * A guardian is at its last level exactly when the server says there is
 * no next one.
 *
 * Read off `nextLevelXp` rather than compared with a 5 written down here:
 * the thresholds live in the backend (`src/lib/guardianLevel.ts`) and the
 * number of drawn stages in `spiritCatalog`, and a third copy on this
 * page would be the one that goes stale when a sixth level is ever added.
 */
const isMaxed = (g: Guardian) => g.nextLevelXp === null

function Badge({ tone, children }: { tone: 'ok' | 'muted' | 'warn'; children: React.ReactNode }) {
  const palette = {
    ok: 'bg-[#E8F1EA] text-[#2F6B4F]',
    muted: 'bg-beige-200 text-black-500',
    warn: 'bg-[#FBF1DE] text-[#7A5713]',
  }[tone]
  return (
    <span className={`rounded-full px-2.5 py-0.5 text-[11px] font-bold ${palette}`}>
      {children}
    </span>
  )
}

/**
 * One owned guardian.
 *
 * Built from `spiritImage` and plain markup rather than the `sp-*`
 * components in `@/components/spirit`, following /admin/species: those
 * are written for the owner's own box page -- a full-width scene, a
 * blurb addressed to the person raising it -- and an admin reading a
 * collection wants a row they can scan.
 */
function GuardianCard({ guardian }: { guardian: Guardian }) {
  const species = artworkFor(guardian.code)
  const src = species ? spiritImage(species, guardian.level) : undefined
  const maxed = isMaxed(guardian)

  return (
    <section className="rounded-lg border border-brown-300 bg-white/40 p-4">
      <div className="flex items-start gap-4">
        <div className="flex h-[84px] w-[84px] shrink-0 items-center justify-center overflow-hidden rounded-lg border border-brown-300 bg-beige-100">
          {src ? (
            // eslint-disable-next-line @next/next/no-img-element
            <img
              src={src}
              alt={`${species ? spiritCatalog[species].name : guardian.name} LV${guardian.level}`}
              className="h-full w-full object-contain"
              loading="lazy"
            />
          ) : (
            <span className="text-[11px] text-black-300">無圖</span>
          )}
        </div>

        <div className="min-w-0 flex-1">
          <div className="mb-2 flex flex-wrap items-center gap-2">
            <h2 className="text-base font-bold text-black-900">
              {species ? spiritCatalog[species].name : guardian.name}
            </h2>
            <code className="rounded bg-beige-200 px-1.5 py-0.5 text-[11px] text-black-700">
              {guardian.code}
            </code>
            {maxed ? <Badge tone="ok">已滿等 LV{guardian.level}</Badge> : <Badge tone="muted">LV{guardian.level}</Badge>}
            {species === undefined && <Badge tone="warn">尚無圖檔</Badge>}
          </div>

          <p className="mb-3 text-xs text-black-500">
            {/* The egg's name and the spirit's are different things -- you
                buy 暖陽之蛋 and raise a 貓精靈 -- so both are printed. */}
            來自 {guardian.name} ·{' '}
            {guardian.category === null
              ? '未綁定公益類別（可任選）'
              : `公益類別 ${guardian.category.name}`}
            {species && ` · ${spiritCatalog[species].stages[guardian.level - 1] ?? ''}`}
          </p>

          <div className="flex items-center justify-between text-xs text-black-700">
            <span>成長經驗</span>
            <strong className="tabular-nums">
              {maxed
                ? `${formatNumber(guardian.xp)} XP · 成長已完成`
                : `${formatNumber(guardian.xp)} / ${formatNumber(guardian.nextLevelXp ?? 0)} XP`}
            </strong>
          </div>
          <div className="mt-1">
            <Progress
              value={maxed ? 1 : guardian.xp}
              max={maxed ? 1 : (guardian.nextLevelXp ?? 1)}
              label={`${species ? spiritCatalog[species].name : guardian.name}成長經驗`}
            />
          </div>
        </div>
      </div>
    </section>
  )
}

export default function AdminUserGuardianClient() {
  const searchParams = useSearchParams()
  const idParam = searchParams.get('id')
  const userId = idParam !== null && idParam !== '' ? Number(idParam) : null

  const [data, setData] = useState<GetUserGuardianResponse | null>(null)
  const [error, setError] = useState<string | null>(null)

  useEffect(() => {
    if (userId === null || !Number.isInteger(userId)) {
      setError('網址缺少使用者 ID，請從使用者管理頁面進入。')
      return
    }

    setData(null)
    setError(null)
    apiFetch<GetUserGuardianResponse>(`user/${userId}/guardian`)
      .then(setData)
      .catch((e: unknown) => {
        setError(
          (e as { status?: number }).status === 404
            ? `找不到使用者 ${idParam}。`
            : '無法載入這位使用者的精靈養成狀態。'
        )
      })
  }, [userId, idParam])

  if (error !== null) return <ErrorState>{error}</ErrorState>
  if (data === null) return <LoadingState />

  const { user, data: guardians } = data
  const maxedCount = guardians.filter(isMaxed).length
  const totalXp = guardians.reduce((sum, g) => sum + g.xp, 0)

  return (
    <div className="pb-page-bottom">
      <PageHeader title="精靈養成狀態" />

      <UserIdentityCard
        user={user}
        other={{ href: `/admin/user/analysis/?id=${user.id}`, label: '看學習分析 →' }}
      />

      {guardians.length === 0 ? (
        <p className="text-sm text-black-500">
          這位使用者還沒有任何精靈 —— 尚未在精靈商店兌換過蛋。
        </p>
      ) : (
        <>
          <div className="mb-4 flex flex-wrap gap-x-6 gap-y-1 text-sm text-black-700">
            <span>
              擁有 <span className="font-bold tabular-nums">{guardians.length}</span> 隻
            </span>
            <span>
              已滿等 <span className="font-bold tabular-nums">{maxedCount}</span> 隻
            </span>
            <span>
              累計投入 <span className="font-bold tabular-nums">{formatNumber(totalXp)}</span> XP
            </span>
          </div>

          <div className="flex flex-col gap-4">
            {guardians.map((guardian) => (
              <GuardianCard key={guardian.id} guardian={guardian} />
            ))}
          </div>
        </>
      )}
    </div>
  )
}
