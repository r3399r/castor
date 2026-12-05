'use client'

import { useCallback, useEffect, useState } from 'react'
import { formatNumber } from '@/lib/number'
import {
  ArrowRight,
  BookOpen,
  Check,
  ChevronDown,
  Coins,
  Crown,
  LockKeyhole,
  ShoppingBag,
  Sparkles,
  Sprout,
} from 'lucide-react'
import {
  Badge,
  Button,
  Card,
  ContentPanel,
  Modal,
  Progress,
  Tabs,
} from '@/components/ui'
import {
  GrowthTrack,
  IllustratedEmptyState,
  IllustratedHero,
  RewardBanner,
  SpiritArtwork,
  SpiritScene,
  SpiritStatusCard,
} from '@/components/spirit'
import {
  artworkFor,
  spiritCatalog,
  type SpiritSpecies,
} from '@/lib/guardianArtwork'
import { apiFetch, apiPost } from '@/lib/api'
import { useAuth } from '@/contexts/AuthContext'
import { resolveEntitlement, resolveSubscriberOnly } from '@/lib/beta'
import { useGrowthBonus } from '@/hooks/useGrowthBonus'
import SupportNote from './SupportNote'
// The screen's arithmetic -- what the slider caps at, and the XP an
// investment is stated to earn. It holds no rate of its own; the rate
// comes from GET /api/info/growth below, so that what this states before
// an investment and what the server grants after it cannot drift apart.
import { effectiveBonusPercent, investmentXp, pointsForXp } from '@/lib/invest'
import type {
  GetGuardianResponse,
  GetStoreSpeciesResponse,
  Guardian,
  GuardianSpecies,
  PostGuardianInvestResponse,
} from '@/types/api'
import { DonationEntry } from './DonationFlow'

// The shared contract, not a local copy of it. There used to be a
// hand-written duplicate here; it silently fell behind when the API began
// returning the spirit's public-interest category, which the LV5 donation
// panel needs.
type GuardianDto = Guardian

// A `SpeciesDto = GuardianSpecies & { previewOnly?: boolean }` alias and a
// VIP_PREVIEW object stood here until 2026-11-21. The object was a
// hardcoded eighth card with a negative id, shown while the catalog API
// had no fennec row to return, and `previewOnly` disabled its button.
// The row exists and the response reports requiresSubscription, so the
// shelf renders what the server sends and nothing here knows which egg
// is the VIP. GuardianSpecies is used directly: an alias that adds
// nothing is one more name for the same shape.

/**
 * What an egg tied to no category supports.
 *
 * `category === null` is not a missing value -- it means the owner picks
 * at LV5 -- so this is that state's label, not a fallback for one. It was
 * `guardian.theme` until 2026-11-21: a column holding a copy of the
 * category's name for the seven bound eggs and this sentence for the
 * eighth, which is why dropping it needed no replacement column.
 */
const ANY_CATEGORY_LABEL = '可任選公益類別'

/** The cause an egg supports, as its eyebrow prints it. */
const categoryLabel = (species: { category: { name: string } | null }) =>
  species.category?.name ?? ANY_CATEGORY_LABEL

/** Levels in a complete collection series, matching the backend's MAX_LEVEL. */
const MAX_LEVEL = 5
const tabs = [
  {
    value: 'growing',
    label: '培育中',
    icon: <Sprout size={18} aria-hidden="true" />,
  },
  {
    value: 'store',
    label: '精靈商店',
    icon: <ShoppingBag size={18} aria-hidden="true" />,
  },
  {
    value: 'collection',
    label: '我的圖鑑',
    icon: <BookOpen size={18} aria-hidden="true" />,
  },
] as const
const steps = [
  ['完成練習', '完成題目並累積學習成果'],
  ['累積積分', '把每次練習轉換成可使用的積分'],
  ['兌換蛋', '在精靈商店選擇喜歡的精靈'],
  ['培育精靈', '投入積分，解鎖不同成長階段'],
  ['解鎖公益支持', '滿級後支持相應主題的公益計畫'],
]
function ArtworkPlaceholder() {
  return (
    <div className="sp-artwork-placeholder">
      <Sprout size={32} aria-hidden="true" />
      <span>精靈圖片預留位置</span>
    </div>
  )
}
export default function BoxClient() {
  const { subscription } = useAuth()
  const [activeTab, setActiveTab] = useState<
    'growing' | 'store' | 'collection'
  >('growing')
  const [guardians, setGuardians] = useState<GuardianDto[]>([])
  const [species, setSpecies] = useState<GuardianSpecies[]>([])
  const [totalPoints, setTotalPoints] = useState(0)
  const [loading, setLoading] = useState(true)
  const [loadError, setLoadError] = useState<string | null>(null)
  const [actionError, setActionError] = useState<string | null>(null)
  const [refreshFailed, setRefreshFailed] = useState(false)
  const [busy, setBusy] = useState(false)
  const [selectedGuardianId, setSelectedGuardianId] = useState<number | null>(null)
  const [pointsToUse, setPointsToUse] = useState(1)
  const [eggToExchange, setEggToExchange] = useState<GuardianSpecies | null>(null)
  const [showInvestDialog, setShowInvestDialog] = useState(false)
  const [levelUpCelebration, setLevelUpCelebration] = useState<{
    name: string
    level: number
    species?: SpiritSpecies
  } | null>(null)
  const [collectionPreview, setCollectionPreview] = useState<{
    name: string
    category: string
    level: number
    species?: SpiritSpecies
  } | null>(null)
  const [previewLevel, setPreviewLevel] = useState<number | null>(null)
  /**
   * The published growth-bonus rate, or null until the server answers.
   *
   * Shared with the subscription page, which advertises the same rate --
   * one fetch of one endpoint rather than a constant each side could
   * disagree about. null means "not known yet", which is not "no bonus";
   * effectiveBonusPercent below is what collapses the two into the one
   * state this screen can actually render.
   *
   * The failure flag is ignored here on purpose: this screen is correct
   * without the rate -- no bonus is stated and the slider caps at the raw
   * XP gap -- so a failed rate must not become an error that hides the
   * spirits. The subscription page, whose whole subject is the benefit,
   * does report it.
   */
  const { bonusPercent: publishedBonusPercent } = useGrowthBonus()
  // Both endpoints report totalPoints, and both are invalidated by either
  // action (redeeming changes the store and the balance; investing changes
  // the guardian and the balance), so they are always refreshed together.
  const reload = useCallback(async () => {
    const [guardianRes, storeRes] = await Promise.all([
      apiFetch<GetGuardianResponse>('guardian'),
      apiFetch<GetStoreSpeciesResponse>('store/species'),
    ])
    setGuardians(guardianRes.data)
    setSpecies(storeRes.data)
    setTotalPoints(guardianRes.totalPoints)
    setPointsToUse((value) => Math.min(Math.max(value, 1), guardianRes.totalPoints))
  }, [])

  useEffect(() => {
    reload()
      .catch(() => setLoadError('無法載入精靈資料，請稍後再試。'))
      .finally(() => setLoading(false))
  }, [reload])

  const hasGuardian = guardians.length > 0
  const guardian =
    guardians.find((item) => item.id === selectedGuardianId) ?? guardians[0]
  const artwork = guardian ? artworkFor(guardian.code) : undefined
  const availablePoints = totalPoints
  const level = guardian?.level ?? 1
  const complete = level >= MAX_LEVEL
  /**
   * Two kinds of paid access, because beta grants one and not the other.
   * Both are three-state -- true / false / null = not known yet -- and
   * both are read through a named helper rather than off `subscription`,
   * so neither rule exists twice.
   *
   *   bonusAccess -- the growth bonus, which beta opens.
   *   vipAccess   -- the subscriber-only egg, which beta does not. Beta
   *     shows that egg locked by `betaLocked` instead (see the store
   *     grid below), so this answers for it outside beta and for a
   *     pre-beta owner, and matches what POST /store/redeem enforces.
   *
   * `entitled`, not `active`: cancelling auto-renew flips the period to
   * `cancelled` immediately while the days already paid for keep running,
   * so `active` goes false for someone who still has paid access -- and
   * the server grants them the bonus regardless of what this says. A day
   * pass reports both, having no agreement to cancel in the first place.
   */
  const bonusAccess = resolveEntitlement(subscription)
  const vipAccess = resolveSubscriberOnly(subscription)
  const hasMemberExperienceBonus = bonusAccess === true
  const xpUntilNextLevel =
    guardian === undefined || guardian.nextLevelXp === null
      ? 0
      : Math.max(guardian.nextLevelXp - guardian.xp, 0)
  /**
   * Points, not XP: the growth bonus means these differ for a subscriber.
   *
   * This is both the cap and the figure shown as the amount this stage
   * still needs, so it has to be what the user would actually spend --
   * 2,273 points for a 2,500 XP gap, not 2,500. If the entitlement flag
   * here is stale, or the rate has not arrived yet, the cap is merely
   * generous by the bonus; the grant is the server's own, computed from
   * its own lookup of both.
   */
  const bonusPercent = effectiveBonusPercent(hasMemberExperienceBonus, publishedBonusPercent)
  const pointsUntilNextLevel = pointsForXp(xpUntilNextLevel, bonusPercent)
  const maxInvestablePoints = Math.min(availablePoints, pointsUntilNextLevel)
  const shownLevel = previewLevel ?? level
  const totalExperienceXp = investmentXp(pointsToUse, bonusPercent)
  const memberBonusXp = totalExperienceXp - pointsToUse

  useEffect(() => {
    setPointsToUse((value) => {
      if (maxInvestablePoints === 0) return 0
      return Math.min(Math.max(value, 1), maxInvestablePoints)
    })
  }, [maxInvestablePoints])

  /**
   * The catalogue, whole -- no filter, on either tab.
   *
   * Beta dropped every `requiresSubscription` egg from the store and the
   * collection until 2026-12-01. It now shows the entire shelf and sells
   * the few eggs the server says it sells: each card reads
   * `egg.betaLocked` and disables its own button. An egg missing from the
   * store reads as a bug, while a locked one reads as a roadmap -- and
   * the VIP egg's "成為訂閱會員後即可兌換" was a worse answer still on a
   * site whose /subscription sells nothing under beta.
   *
   * Nothing here reads a beta flag any more, which is the part worth
   * keeping: `NEXT_PUBLIC_BETA_MODE` is a build-time copy of the
   * Lambda's `BETA_MODE` and the two are set in different places, so a
   * shelf deciding for itself what is for sale could offer an egg that
   * POST /store/redeem then refuses.
   *
   * Consequence to expect: the collection total below is
   * `collection.length * MAX_LEVEL` over all eight species again, so
   * 100% is unreachable while beta sells three of them. That is the
   * pre-beta arithmetic, and the shelf now says why.
   */
  // Started species first, so the collection opens on what the user has
  // actually been growing.
  const collection = [...species].sort(
    (a, b) => Number((b.level ?? 0) > 0) - Number((a.level ?? 0) > 0),
  )

  /**
   * Refreshes the view after an action that already succeeded.
   *
   * Deliberately outside the action's own try/catch. A failure here means
   * the figures on screen are stale, NOT that the action failed --
   * reporting it as a failure would invite a retry, and a retried redeem
   * answers ALREADY_OWNED while a retried invest spends the points a
   * second time.
   */
  const refreshAfterAction = () => {
    setRefreshFailed(false)
    reload().catch(() => setRefreshFailed(true))
  }

  const confirmRedeem = async () => {
    if (eggToExchange === null) return
    // Both of these are intentionally frontend-only product gates;
    // POST /store/redeem enforces each of them itself. Keeping them
    // beside the mutation as well as on the card prevents a dialog
    // opened under stale client state from submitting.
    //
    // betaLocked first, matching the card: for the VIP egg under beta
    // the membership sentence is the wrong thing to say.
    if (eggToExchange.betaLocked) {
      setActionError('這顆蛋要等正式版才能兌換。')
      return
    }
    if (eggToExchange.requiresSubscription && vipAccess !== true) {
      setActionError('這顆 VIP 蛋僅限訂閱會員兌換。')
      return
    }
    setBusy(true)
    setActionError(null)
    try {
      await apiPost('store/redeem', { speciesId: eggToExchange.id })
    } catch {
      setActionError('兌換失敗，請確認積分是否足夠後再試一次。')
      setBusy(false)
      return
    }
    setEggToExchange(null)
    setBusy(false)
    refreshAfterAction()
  }

  const confirmInvest = async () => {
    if (guardian === undefined) return
    setBusy(true)
    setActionError(null)
    /**
     * Whether to celebrate is read off the response, not predicted from
     * `pointsToUse >= pointsUntilNextLevel`.
     *
     * That prediction was wrong for exactly the people the growth bonus
     * is for: with the bonus counted, 2,273 points reach a 2,500 XP
     * threshold, so a subscriber investing anything in 2,273..2,499
     * levelled up on the server while the client concluded they had not
     * -- the new level simply appeared after the refresh, with no
     * celebration. Comparing levels cannot drift, and it is also right
     * when the client's own idea of entitlement is stale.
     */
    let result
    try {
      result = await apiPost<PostGuardianInvestResponse>(
        `guardian/${guardian.id}/invest`,
        { points: pointsToUse }
      )
    } catch {
      setActionError('投入失敗，請稍後再試一次。')
      setBusy(false)
      return
    }
    setShowInvestDialog(false)
    setBusy(false)
    if (result.guardian.level > guardian.level) {
      setLevelUpCelebration({
        name: artwork ? spiritCatalog[artwork].name : guardian.name,
        level: Math.min(result.guardian.level, MAX_LEVEL),
        species: artwork,
      })
    }
    refreshAfterAction()
  }
  const investControls = (
    <div className="sp-invest">
      <div className="sp-invest-title">
        <Sparkles size={18} aria-hidden="true" />
        <h3>投入積分</h3>
      </div>
      <p className="sp-description">
        選擇要投入的積分，增加這隻精靈的成長經驗。
      </p>
      {/* On `bonusPercent`, not `hasMemberExperienceBonus`: until the rate
          arrives there is no honest number to put in this sentence, and
          stating one this client made up is exactly what moving the rate
          to the server was for. It renders a moment later instead. */}
      {bonusPercent > 0 && (
        <div className="sp-member-bonus">
          <Badge tone="growth">訂閱會員</Badge>
          <div>
            <strong>培育經驗額外 +{bonusPercent}%</strong>
            <span>
              會員加成試算：投入 {formatNumber(pointsToUse)} 點，預計獲得{' '}
              {formatNumber(totalExperienceXp)} XP（含 +{formatNumber(memberBonusXp)} XP）
            </span>
          </div>
        </div>
      )}
      {availablePoints === 0 && (
        <p className="sp-inline-notice">
          目前沒有可分配的積分。完成更多練習後，就能繼續培育這隻精靈。
        </p>
      )}
      {availablePoints > 0 && maxInvestablePoints > 0 && (
        <p className="sp-stage-limit" role="status">
          本階段還需 <strong>{formatNumber(pointsUntilNextLevel)} 點</strong>
          即可升級；升級後可繼續投入剩餘積分。
        </p>
      )}
      <div className="sp-invest-selector">
        <div className="sp-invest-value-row">
          <span>本次投入</span>
          <label className="sp-invest-value">
            <span className="sr-only">精確輸入投入積分點數</span>
            <input
              type="number"
              inputMode="numeric"
              min={maxInvestablePoints === 0 ? 0 : 1}
              max={maxInvestablePoints}
              value={pointsToUse}
              disabled={maxInvestablePoints === 0}
              onFocus={(event) => event.currentTarget.select()}
              onChange={(event) => {
                const nextValue = Number(event.target.value)
                if (Number.isFinite(nextValue))
                  setPointsToUse(
                    Math.min(
                      maxInvestablePoints,
                      Math.max(0, Math.trunc(nextValue)),
                    ),
                  )
              }}
              onBlur={() => {
                if (maxInvestablePoints > 0 && pointsToUse < 1) setPointsToUse(1)
              }}
            />
            <span>點</span>
          </label>
        </div>
        <input
          className="sp-invest-range"
          type="range"
          min={maxInvestablePoints === 0 ? 0 : 1}
          max={Math.max(maxInvestablePoints, 1)}
          step={1}
          value={pointsToUse}
          disabled={maxInvestablePoints === 0}
          aria-label="選擇投入積分點數"
          aria-valuetext={`${formatNumber(pointsToUse)} 點`}
          onChange={(event) => setPointsToUse(Number(event.target.value))}
          style={{
            '--sp-invest-progress': `${
              maxInvestablePoints === 1
                ? 100
                : maxInvestablePoints > 1
                ? ((pointsToUse - 1) / (maxInvestablePoints - 1)) * 100
                : 0
            }%`,
          } as React.CSSProperties}
        />
        <div className="sp-invest-range-labels" aria-hidden="true">
          <span>{maxInvestablePoints === 0 ? '0' : '1'}</span>
          <span>本階段最多 {formatNumber(maxInvestablePoints)}</span>
        </div>
        <div className="sp-invest-actions">
          <div className="sp-invest-presets" aria-label="快速選擇投入比例">
            {[
              { label: '25%', ratio: 0.25 },
              { label: '50%', ratio: 0.5 },
              { label: '投入階段上限', ratio: 1 },
            ].map(({ label, ratio }) => {
              const value =
                maxInvestablePoints === 0
                  ? 0
                  : Math.max(1, Math.round(maxInvestablePoints * ratio))
              return (
                <Button
                  key={label}
                  variant="secondary"
                  size="sm"
                  className="sp-invest-preset"
                  disabled={maxInvestablePoints === 0}
                  aria-pressed={pointsToUse === value}
                  onClick={() => setPointsToUse(value)}
                >
                  {label}
                </Button>
              )
            })}
          </div>
          <Button
            className="sp-invest-confirm"
            onClick={() => setShowInvestDialog(true)}
            disabled={maxInvestablePoints === 0 || pointsToUse < 1}
          >
            <Sparkles size={16} aria-hidden="true" />
            確認投入
          </Button>
        </div>
      </div>
    </div>
  )

  const guardianSelector = (
    <label className="sp-select sp-guardian-selector">
      <span>切換精靈</span>
      <span className="sp-select-control">
        <select
          value={guardian?.id ?? ''}
          onChange={(event) => {
            setSelectedGuardianId(Number(event.target.value))
            setPreviewLevel(null)
          }}
        >
          {guardians.map((item) => (
            <option key={item.id} value={item.id}>
              {artworkFor(item.code)
                ? spiritCatalog[artworkFor(item.code)!].name
                : item.name}{' '}
              · LV{item.level}
            </option>
          ))}
        </select>
        <ChevronDown size={16} aria-hidden="true" />
      </span>
    </label>
  )

  if (loading)
    return (
      <div className="sp-box">
        <p className="sp-description">載入中…</p>
      </div>
    )

  if (loadError !== null)
    return (
      <div className="sp-box">
        <p className="sp-inline-notice">{loadError}</p>
      </div>
    )

  return (
    <div className="sp-box">
      <IllustratedHero
        decoration={<div className="sp-mobile-leaves" aria-hidden="true" />}
        aside={
          <Card className="sp-balance">
            {/* Native images retain the supplied alpha and independent positioning. */}
            <img
              className="sp-points-vine sp-points-vine-top"
              src="/images/points-vine-top-left.webp"
              alt=""
              aria-hidden="true"
              draggable={false}
              width={360}
              height={290}
            />
            <img
              className="sp-points-vine sp-points-vine-bottom"
              src="/images/points-vine-bottom-right.webp"
              alt=""
              aria-hidden="true"
              draggable={false}
              width={820}
              height={340}
            />
            <div className="sp-points-copy">
              <p>目前積分</p>
              <strong>
                {formatNumber(availablePoints)}
                <span> 點</span>
              </strong>
            </div>
          </Card>
        }
      >
        <h1>
          精靈養成<span>將智慧練習成果化為積分，兌換經驗值，讓精靈逐步成長。</span>
        </h1>
      </IllustratedHero>
      <div className="sp-box-content">
        <Tabs
          id="gift-tabs"
          label="精靈養成功能"
          value={activeTab}
          onChange={setActiveTab}
          items={tabs}
        />
        <main
          id="gift-tabs-panel"
          role="tabpanel"
          aria-labelledby={`gift-tabs-${activeTab}`}
          tabIndex={0}
        >
          {refreshFailed && (
            <p className="sp-inline-notice" role="status">
              操作已完成，但畫面上的數字可能不是最新的。請重新整理頁面。
            </p>
          )}
          {activeTab === 'growing' ? (
            <>
              {hasGuardian ? (
                <>
                  <div className="sp-growing-layout">
                    <div className="sp-companion-art">
                      {artwork ? (
                        <SpiritScene
                          species={artwork}
                          level={shownLevel}
                          priority
                          caption={`LV${shownLevel}`}
                        />
                      ) : (
                        <ArtworkPlaceholder />
                      )}
                    </div>
                    {artwork ? (
                      <SpiritStatusCard
                        headerAction={guardianSelector}
                        species={artwork}
                        category={categoryLabel(guardian)}
                        level={level}
                        xp={guardian.xp}
                        nextLevelXp={complete ? null : guardian.nextLevelXp}
                      >
                        {complete ? (
                          <DonationEntry guardian={guardian} species={artwork} />
                        ) : (
                          investControls
                        )}
                      </SpiritStatusCard>
                    ) : (
                      <ContentPanel className="sp-status">
                        <div className="sp-status-heading">
                          <div>
                            <p className="sp-eyebrow">{categoryLabel(guardian)}</p>
                            <h2>{guardian.name}</h2>
                          </div>
                          {guardianSelector}
                        </div>
                        <p className="sp-description">
                          精靈會隨著你投入的成長經驗逐步升級，並解鎖新的外觀與棲地內容。
                        </p>
                        <Progress
                          label="成長經驗"
                          value={complete ? 1 : guardian.xp}
                          max={complete ? 1 : (guardian.nextLevelXp ?? 1)}
                        />
                        {complete ? (
                          <RewardBanner title="已完成培育">
                            五個成長階段已完成。
                          </RewardBanner>
                        ) : (
                          investControls
                        )}
                      </ContentPanel>
                    )}
                  </div>
                  {artwork && (
                    <ContentPanel className="sp-journey">
                      <div className="sp-section-heading">
                        <h2>成長進度</h2>
                      </div>
                      <GrowthTrack
                        species={artwork}
                        unlockedLevel={level}
                        xp={guardian.xp}
                        nextLevelXp={complete ? null : guardian.nextLevelXp}
                      />
                    </ContentPanel>
                  )}
                </>
              ) : (
                <>
                  <IllustratedEmptyState
                    title="還沒有正在培育的精靈"
                    lockedEgg
                    action={
                      <>
                        <a
                          href="/adaptive"
                          className="sp-button sp-button--primary"
                        >
                          前往練習
                        </a>
                        <Button
                          variant="secondary"
                          onClick={() => setActiveTab('store')}
                        >
                          看看精靈商店
                        </Button>
                      </>
                    }
                  >
                    完成題目累積積分，兌換第一顆蛋，開始培育你的精靈。
                  </IllustratedEmptyState>
                  <ContentPanel className="sp-how">
                    <p className="sp-eyebrow">HOW IT WORKS</p>
                    <h2>培育精靈的旅程</h2>
                    <ol>
                      {steps.map(([title, description], index) => (
                        <li key={title}>
                          <span>0{index + 1}</span>
                          {index < steps.length - 1 && (
                            <ArrowRight
                              className="sp-how-arrow"
                              size={16}
                              strokeWidth={1.8}
                              aria-hidden="true"
                            />
                          )}
                          <h3>{title}</h3>
                          <p>{description}</p>
                        </li>
                      ))}
                    </ol>
                  </ContentPanel>
                </>
              )}
              <SupportNote />
            </>
          ) : activeTab === 'store' ? (
            <>
              <div className="sp-section-heading">
                <div>
                  <p className="sp-eyebrow">A NEW BEGINNING</p>
                  <h2>選擇一顆精靈之蛋</h2>
                  <p className="sp-description">
                    使用練習累積的積分兌換蛋，選擇你想支持的公益主題，開始一段新的培育旅程。
                  </p>
                </div>
                <Badge tone="growth">
                  <Coins size={16} aria-hidden="true" />
                  可使用 {formatNumber(availablePoints)} 點
                </Badge>
              </div>
              {availablePoints === 0 && (
                <RewardBanner title="目前還沒有可使用的積分">
                  商品仍可先瀏覽。完成練習累積積分後，就能回來兌換喜歡的蛋。
                  <a href="/adaptive" className="sp-text-link">
                    前往練習 →
                  </a>
                </RewardBanner>
              )}
              <div className="sp-store-grid">
                {species.map((egg) => {
                  const pointsNeeded = Math.max(egg.cost - availablePoints, 0)
                  const canAfford = availablePoints >= egg.cost
                  const isOwned = egg.owned
                  // The flag, not the code: a second subscriber-only egg
                  // would need no change here, and renaming this one's
                  // code cannot unlock it.
                  const isVip = egg.requiresSubscription
                  // Not for sale yet, as the server reports it. It
                  // outranks the subscriber rule on this card: an egg
                  // beta is not selling at all has nothing to say about
                  // membership, and "成為訂閱會員後即可兌換" would link
                  // to a /subscription that sells nothing under beta.
                  const betaLocked = egg.betaLocked
                  const checkingVipAccess = isVip && !betaLocked && vipAccess === null
                  const vipLocked = isVip && !betaLocked && vipAccess === false
                  const art = artworkFor(egg.code)
                  return (
                    <Card key={egg.id} className="sp-store-card">
                      <div className="sp-store-art">
                        {art ? (
                          <SpiritArtwork species={art} level={1} />
                        ) : (
                          <img
                            className="sp-store-egg"
                            src="/images/locked-egg.webp"
                            alt={`${egg.name}，精靈外觀尚未公開`}
                            draggable={false}
                          />
                        )}
                      </div>
                      <div className="sp-store-info">
                        <p className="sp-eyebrow">
                          {categoryLabel(egg)}
                        </p>
                        <div className="sp-store-title">
                          <h3>{egg.name}</h3>
                          <div className="sp-store-badges">
                            {isVip && <Badge tone="growth">VIP</Badge>}
                            <Badge tone={isOwned ? 'complete' : 'neutral'}>
                              {isOwned ? (
                                <Check size={12} aria-hidden="true" />
                              ) : (
                                <LockKeyhole size={12} aria-hidden="true" />
                              )}
                              {isOwned ? '已擁有' : '未取得'}
                            </Badge>
                          </div>
                        </div>
                        <p className="sp-description">
                          {isVip
                            ? '訂閱會員可取得的限定精靈；滿級後可任選公益類別支持。'
                            : '孵化並培育這顆蛋，逐步解鎖精靈與牠的專屬棲地。'}
                        </p>
                        {betaLocked && !isOwned && (
                          <p className="sp-vip-lock-note">
                            beta 版先開放部分精靈，其餘會在正式版開放兌換。
                          </p>
                        )}
                        {vipLocked && !isOwned && (
                          <p className="sp-vip-lock-note">
                            成為訂閱會員後即可兌換。
                            <a href="/subscription" className="sp-text-link">
                              查看訂閱方案 →
                            </a>
                          </p>
                        )}
                        <div className="sp-store-purchase">
                          <div className="sp-progress-heading">
                            <span>兌換所需</span>
                            <strong>
                              <Coins size={16} aria-hidden="true" />
                              {formatNumber(egg.cost)} 點
                            </strong>
                          </div>
                          {/* Not for an egg beta is not selling: "還差
                              N 點" invites someone to go and earn
                              points this card will not take. */}
                          {!isOwned && !canAfford && !betaLocked && (
                            <>
                              <Progress
                                value={availablePoints}
                                max={egg.cost}
                                label={`${egg.name}兌換積分`}
                              />
                              <p className="sp-caption">
                                還差 {formatNumber(pointsNeeded)} 點
                              </p>
                            </>
                          )}
                          <Button
                            variant={isOwned ? 'secondary' : 'primary'}
                            disabled={
                              isOwned ||
                              betaLocked ||
                              !canAfford ||
                              checkingVipAccess ||
                              vipLocked
                            }
                            onClick={() => setEggToExchange(egg)}
                          >
                            {isOwned
                              ? '已擁有'
                              : betaLocked
                                ? '正式版才能購買'
                                : checkingVipAccess
                                  ? '確認會員狀態…'
                                  : vipLocked
                                    ? '訂閱會員限定'
                                    : canAfford
                                      ? '兌換'
                                      : '積分不足'}
                          </Button>
                        </div>
                      </div>
                    </Card>
                  )
                })}
              </div>
            </>
          ) : (
            <>
              <div className="sp-section-heading">
                <div>
                  <p className="sp-eyebrow">THE GROWTH COLLECTION</p>
                  <h2>我的精靈圖鑑</h2>
                  <p className="sp-description">
                    收藏每一隻精靈的成長足跡。已解鎖的階段可以點擊放大查看。
                  </p>
                </div>
                <Badge tone="growth">
                  已解鎖圖鑑{' '}
                  {collection.reduce((sum, item) => sum + (item.level ?? 0), 0)}{' '}
                  / {collection.length * MAX_LEVEL}
                </Badge>
              </div>
              {!hasGuardian && (
                <IllustratedEmptyState
                  title="你的圖鑑還是空的"
                  lockedEgg
                  action={
                    <Button onClick={() => setActiveTab('store')}>
                      前往精靈商店
                    </Button>
                  }
                >
                  兌換並培育精靈後，每個解鎖的成長階段都會收藏在這裡。
                </IllustratedEmptyState>
              )}
              {collection.map((series) => {
                const unlockedLevel = series.level ?? 0
                const art = artworkFor(series.code)
                const name = art ? spiritCatalog[art].name : series.name
                const isVip = series.requiresSubscription
                return (
                  <ContentPanel
                    key={series.id}
                    className={`sp-collection-series${isVip ? ' sp-collection-series--vip' : ''}`}
                  >
                    <div className="sp-section-heading">
                      <div>
                        <p className="sp-eyebrow">
                          {isVip ? (
                            <>
                              <Crown size={16} aria-hidden="true" />
                              訂閱會員專屬
                              {series.category === null &&
                                `（${ANY_CATEGORY_LABEL}）`}
                            </>
                          ) : (
                            categoryLabel(series)
                          )}
                        </p>
                        <div className="sp-collection-title-row">
                          <h3>{name}</h3>
                        </div>
                      </div>
                      <Badge
                        tone={unlockedLevel === 5 ? 'complete' : 'neutral'}
                      >
                        {unlockedLevel === 5
                          ? '已完成'
                          : unlockedLevel
                            ? '進行中'
                            : '未取得'}{' '}
                        · {unlockedLevel} / 5
                      </Badge>
                    </div>
                    <div className="sp-collection-grid">
                      {[1, 2, 3, 4, 5].map((stage) => {
                        const unlocked = stage <= unlockedLevel
                        return (
                          <button
                            key={stage}
                            className="sp-collection-card"
                            type="button"
                            disabled={!unlocked}
                            onClick={() =>
                              setCollectionPreview({
                                name,
                                category: categoryLabel(series),
                                level: stage,
                                species: art,
                              })
                            }
                          >
                            <span className="sp-collection-art">
                              {!unlocked ? (
                                <img
                                  className="sp-collection-locked-egg"
                                  src="/images/locked-egg.webp"
                                  alt=""
                                  aria-hidden="true"
                                  draggable={false}
                                />
                              ) : art ? (
                                <SpiritArtwork species={art} level={stage} />
                              ) : (
                                <ArtworkPlaceholder />
                              )}
                              {!unlocked && (
                                <span className="sp-collection-lock">
                                  <LockKeyhole size={18} aria-hidden="true" />
                                  <span>尚未解鎖</span>
                                </span>
                              )}
                            </span>
                            <span className="sp-collection-label">
                              <strong>LV{stage}</strong>
                              <span>
                                {unlocked ? '已解鎖 · 點擊查看' : '尚未解鎖'}
                              </span>
                            </span>
                          </button>
                        )
                      })}
                    </div>
                  </ContentPanel>
                )
              })}
            </>
          )}
        </main>
      </div>
      {eggToExchange && (
        <Modal
          title="確定要兌換這顆蛋嗎？"
          onClose={() => setEggToExchange(null)}
        >
          <div className="sp-dialog-item">
            <div>
              {artworkFor(eggToExchange.code) ? (
                <SpiritArtwork
                  species={artworkFor(eggToExchange.code)!}
                  level={1}
                />
              ) : (
                <ArtworkPlaceholder />
              )}
            </div>
            <div>
              <p className="sp-eyebrow">
                {categoryLabel(eggToExchange)}
              </p>
              <h3>{eggToExchange.name}</h3>
              <p>將使用 {formatNumber(eggToExchange.cost)} 點</p>
            </div>
          </div>
          <TransactionSummary
            available={availablePoints}
            amount={eggToExchange.cost}
            label="本次兌換"
          />
          {actionError && <p className="sp-inline-notice">{actionError}</p>}
          <div className="sp-dialog-actions">
            <Button
              variant="secondary"
              disabled={busy}
              onClick={() => setEggToExchange(null)}
            >
              取消
            </Button>
            <Button disabled={busy} onClick={confirmRedeem}>
              {busy ? '兌換中…' : '確認兌換'}
            </Button>
          </div>
        </Modal>
      )}
      {showInvestDialog && (
        <Modal
          title="確定要投入積分嗎？"
          onClose={() => setShowInvestDialog(false)}
        >
          <Card className="sp-note">
            <p>培育對象</p>
            <h3>{artwork ? spiritCatalog[artwork].name : (guardian?.name ?? '')}</h3>
          </Card>
          <TransactionSummary
            available={availablePoints}
            amount={pointsToUse}
            label="本次投入"
          />
          {bonusPercent > 0 && (
            <MemberExperienceBonus amount={pointsToUse} bonusPercent={bonusPercent} />
          )}
          {actionError && <p className="sp-inline-notice">{actionError}</p>}
          <div className="sp-dialog-actions">
            <Button
              variant="secondary"
              disabled={busy}
              onClick={() => setShowInvestDialog(false)}
            >
              取消
            </Button>
            <Button disabled={busy} onClick={confirmInvest}>
              {busy ? '投入中…' : '確認投入'}
            </Button>
          </div>
        </Modal>
      )}
      {collectionPreview && (
        <Modal
          title={`${collectionPreview.name} · LV${collectionPreview.level}`}
          className="sp-modal--art"
          onClose={() => setCollectionPreview(null)}
        >
          <p className="sp-eyebrow">{collectionPreview.category}</p>
          <div className="sp-dialog-art">
            {collectionPreview.species ? (
              <SpiritArtwork
                species={collectionPreview.species}
                level={collectionPreview.level}
                priority
              />
            ) : (
              <ArtworkPlaceholder />
            )}
          </div>
        </Modal>
      )}
      {levelUpCelebration && (
        <Modal
          title="精靈升級！"
          className="sp-level-up-modal"
          onClose={() => setLevelUpCelebration(null)}
        >
          <div className="sp-level-up-effect" aria-hidden="true">
            {Array.from({ length: 12 }, (_, index) => (
              <span
                key={index}
                style={{ '--sp-mote-delay': `${index * 45}ms` } as React.CSSProperties}
              />
            ))}
          </div>
          <div className="sp-level-up-art">
            {levelUpCelebration.species ? (
              <SpiritArtwork
                species={levelUpCelebration.species}
                level={levelUpCelebration.level}
                priority
              />
            ) : (
              <ArtworkPlaceholder />
            )}
          </div>
          <div className="sp-level-up-copy">
            <Badge tone="growth">LV{levelUpCelebration.level} 解鎖</Badge>
            <h3>{levelUpCelebration.name}升級了！</h3>
            <p>新的成長階段已解鎖，可以繼續投入積分培育精靈。</p>
          </div>
          <div className="sp-dialog-actions">
            <Button onClick={() => setLevelUpCelebration(null)}>繼續培育</Button>
          </div>
        </Modal>
      )}
    </div>
  )
}
function TransactionSummary({
  available,
  amount,
  label,
}: {
  available: number
  amount: number
  label: string
}) {
  return (
    <dl className="sp-transaction">
      <div>
        <dt>目前積分</dt>
        <dd>{formatNumber(available)} 點</dd>
      </div>
      <div>
        <dt>{label}</dt>
        <dd>− {formatNumber(amount)} 點</dd>
      </div>
      <div>
        <dt>{label === '本次兌換' ? '兌換' : '投入'}後剩餘</dt>
        <dd>{formatNumber(Math.max(available - amount, 0))} 點</dd>
      </div>
    </dl>
  )
}

// Rendered only where the rate is known and non-zero, so it takes the
// rate rather than re-deriving entitlement: there is no `true` to pass
// any more, and no 10 to write into the badge.
function MemberExperienceBonus({
  amount,
  bonusPercent,
}: {
  amount: number
  bonusPercent: number
}) {
  const total = investmentXp(amount, bonusPercent)
  const bonus = total - amount
  return (
    <div className="sp-member-bonus sp-member-bonus--dialog">
      <Badge tone="growth">訂閱會員 +{bonusPercent}%</Badge>
      <dl>
        <div>
          <dt>原始培育經驗</dt>
          <dd>{formatNumber(amount)} XP</dd>
        </div>
        <div>
          <dt>會員額外經驗</dt>
          <dd>+ {formatNumber(bonus)} XP</dd>
        </div>
        <div>
          <dt>預計獲得經驗</dt>
          <dd>{formatNumber(total)} XP</dd>
        </div>
      </dl>
    </div>
  )
}
