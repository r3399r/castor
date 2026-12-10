'use client'

import { useEffect, useState } from 'react'
import { ApiError, apiFetch, apiPut, LIMIT } from '@/lib/api'
import { formatNumber } from '@/lib/number'
import { formatTaiwanDate } from '@/lib/subscription'
import Pagination from '@/components/Pagination'
import {
  Button,
  EmptyState,
  ErrorState,
  Field,
  LoadingState,
  Modal,
  PageHeader,
  TableFrame,
} from '@/components/ui'
import SortableTh, { type SortDirection } from '@/components/SortableTh'
import type {
  AdminUser,
  GetUserListResponse,
  PutUserPointsResponse,
  PutUserSubscriptionResponse,
} from '@/types/api'

// Generated from the OpenAPI document rather than written out here: the
// three hand-written shapes this file used to carry (the row, the
// subscription and the points reply) typechecked green while proving
// nothing about what the server sends -- the lesson recorded in
// AGENTS.md. Aliasing the generated types is also what makes a column
// added to the user DTO a compile error here rather than a silent
// absence.

// A testing affordance, so the amounts are the ones worth typing once:
// enough to redeem something, and enough to not bother again for a while.
const PRESET_AMOUNTS = [100, 1000]

/**
 * The grant lengths worth one click, mirroring what is on sale: the
 * day-pass catalogue is 30 / 90 / 365, so a comp lines up with something
 * a user could otherwise have bought. Any other length is typable.
 */
const GRANT_DAY_PRESETS = [30, 90, 365]

/**
 * The server's own default, restated here only as the dialog's starting
 * value. It is not sent as a fallback -- the dialog always sends a
 * number -- so the two cannot disagree about what a grant is.
 */
const DEFAULT_GRANT_DAYS = 30

const input =
  'w-full rounded-md border border-brown-300 bg-white px-3 py-2 text-sm text-black-900 outline-none focus:border-blue-700'

const actionButton =
  'rounded-md border border-brown-300 px-2 py-1.5 text-center text-xs leading-tight text-black-700 transition hover:bg-beige-200 disabled:cursor-not-allowed disabled:opacity-50'

type SortColumn = 'id' | 'email' | 'name' | 'lastLoginAt'

const formatDateTime = (value: string | null) =>
  value ? new Date(value).toLocaleString('zh-TW') : '-'

/**
 * Breaks a four-character button label after the second character.
 *
 * The action column holds two buttons side by side; on one line they
 * push the table wider than the viewport. The break is written out
 * rather than left to the browser because every label here is verb +
 * noun (開通／訂閱), and a width-driven wrap would sometimes split it
 * 3+1. `處理中…` breaks the same way so the button keeps its height
 * while the request is in flight.
 */
/** 是 / 否, in the same pill on the wide table and the narrow cards. */
const StatusPill = ({ on }: { on: boolean }) => (
  <span
    className={`inline-flex h-6 w-6 items-center justify-center rounded-full text-xs font-bold ${
      on ? 'bg-[#E8F1EA] text-[#2F6B4F]' : 'bg-beige-200 text-black-500'
    }`}
  >
    {on ? '是' : '否'}
  </span>
)

const twoLines = (label: string) => (
  <>
    {label.slice(0, 2)}
    <br />
    {label.slice(2)}
  </>
)

export default function UserClient() {
  const [users, setUsers] = useState<AdminUser[] | null>(null)
  const [togglingId, setTogglingId] = useState<number | null>(null)
  const [adjustAmount, setAdjustAmount] = useState(100)
  const [adjustingId, setAdjustingId] = useState<number | null>(null)
  // The id, not the row: the modal shows the balance as it stands after
  // each adjustment, and the row object is replaced on every success.
  // Holding the row itself would pin the modal to a stale copy.
  const [pointsUserId, setPointsUserId] = useState<number | null>(null)
  // Kept apart from `error`, which replaces the whole table: a refused
  // debit is routine, and blanking the page behind the modal for it
  // would lose the admin's place.
  const [pointsError, setPointsError] = useState<string | null>(null)
  // The grant dialog: which user, how many days, and what came back.
  const [grantUserId, setGrantUserId] = useState<number | null>(null)
  const [grantDays, setGrantDays] = useState(DEFAULT_GRANT_DAYS)
  const [grantError, setGrantError] = useState<string | null>(null)
  const [grantResult, setGrantResult] = useState<{
    requested: number
    response: PutUserSubscriptionResponse
  } | null>(null)
  const [page, setPage] = useState(1)
  const [totalPages, setTotalPages] = useState(1)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)

  const [sortColumn, setSortColumn] = useState<SortColumn>('id')
  const [sortDirection, setSortDirection] = useState<SortDirection>('asc')

  // Patches the one row in place rather than refetching the page: a
  // reload would lose the admin's scroll position and re-sort, and the
  // response already says what the new state is.
  const patchSubscription = (userId: number, next: PutUserSubscriptionResponse) =>
    setUsers((prev) =>
      (prev ?? []).map((u) => (u.id === userId ? { ...u, subscription: next } : u))
    )

  /**
   * Opens a period of `days`, as the `grant` plan.
   *
   * Separate from revoking, and not a toggle any more: granting takes a
   * length, so it goes through a dialog, while revoking needs nothing
   * and stays one click.
   *
   * The reply is kept rather than only applied to the row, because the
   * API is idempotent: a user who still holds a period is unchanged, and
   * the `expiresAt` that comes back is then the period they already had
   * instead of the one that was asked for. The dialog says which
   * happened -- without that, asking for 90 days and getting silence
   * looks like it worked.
   */
  const grantSubscription = async (user: AdminUser, days: number) => {
    setTogglingId(user.id)
    setGrantError(null)
    try {
      const next = await apiPut<PutUserSubscriptionResponse>(`user/${user.id}/subscription`, {
        active: true,
        days,
      })
      patchSubscription(user.id, next)
      setGrantResult({ requested: days, response: next })
    } catch {
      setGrantError(`無法開通 ${user.email ?? user.id} 的訂閱。`)
    } finally {
      setTogglingId(null)
    }
  }

  const revokeSubscription = async (user: AdminUser) => {
    setTogglingId(user.id)
    setError(null)
    try {
      const next = await apiPut<PutUserSubscriptionResponse>(`user/${user.id}/subscription`, {
        active: false,
      })
      patchSubscription(user.id, next)
    } catch {
      setError(`無法取消 ${user.email ?? user.id} 的訂閱。`)
    } finally {
      setTogglingId(null)
    }
  }

  /**
   * Moves one user's balance by `delta`.
   *
   * Patches the row from the response for the same reason
   * toggleSubscription does -- but here it matters more, because the
   * reply is the only place the new balance is reported, and the two
   * figures move differently: a credit raises both, a debit only the
   * spendable one.
   */
  const adjustPoints = async (user: AdminUser, delta: number) => {
    setAdjustingId(user.id)
    setPointsError(null)
    try {
      const next = await apiPut<PutUserPointsResponse>(`user/${user.id}/points`, { delta })
      setUsers((prev) =>
        (prev ?? []).map((u) =>
          u.id === user.id
            ? { ...u, totalPoints: next.totalPoints, lifetimePoints: next.lifetimePoints }
            : u
        )
      )
    } catch (e) {
      // The one failure that is routine rather than exceptional: the
      // column is unsigned, so a debit cannot take a balance below zero.
      const who = user.email ?? user.id
      setPointsError(
        e instanceof ApiError && e.code === 'INSUFFICIENT_POINTS'
          ? `${who} 目前只有 ${formatNumber(user.totalPoints)} 點，不能扣 ${formatNumber(Math.abs(delta))} 點。`
          : `無法調整 ${who} 的點數。`
      )
    } finally {
      setAdjustingId(null)
    }
  }

  const load = async (
    targetPage: number,
    sort: SortColumn,
    order: SortDirection
  ) => {
    setLoading(true)
    setError(null)
    try {
      const res = await apiFetch<GetUserListResponse>('user', {
        limit: LIMIT,
        offset: (targetPage - 1) * LIMIT,
        sort,
        order,
      })
      setUsers(res.data)
      setTotalPages(res.paginate.totalPages)
      setPage(targetPage)
    } catch {
      setError('無法載入使用者列表。')
    } finally {
      setLoading(false)
    }
  }

  useEffect(() => {
    load(1, sortColumn, sortDirection)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  const handleSort = (column: SortColumn) => {
    const direction =
      column === sortColumn ? (sortDirection === 'asc' ? 'desc' : 'asc') : 'asc'
    setSortColumn(column)
    setSortDirection(direction)
    load(1, column, direction)
  }

  /**
   * The two writes and the two per-user views, rendered identically in
   * the table's 操作 column and at the foot of each card. `stretch` is the
   * only difference: in a card they share the full width, in a table cell
   * they stay button-sized.
   *
   * The labels state what the click will do, not what the user currently
   * is -- the 是/否 pill already says that, and a button reading 訂閱
   * would be ambiguous about which way it goes.
   *
   * The two reads are links, not buttons: they navigate, and an admin
   * comparing several users wants to open them in tabs. `?id=` rather
   * than a path segment because the webapp is a static export -- see the
   * note on the pages themselves.
   */
  const actions = (user: AdminUser, stretch = false) => (
    // Four controls, so they wrap two by two rather than widening the
    // table past the viewport: the cell needs a bound for flex-wrap to
    // fire at all, and a card's full width already provides one.
    <div
      className={`flex flex-wrap items-start gap-2 ${stretch ? 'w-full' : 'max-w-[152px]'}`}
    >
      {/* Revoking is one click; granting opens a dialog, because it has
          to say how many days and report what the idempotent API did. */}
      <button
        type="button"
        onClick={() => {
          if (user.subscription.active) {
            void revokeSubscription(user)
            return
          }
          setGrantError(null)
          setGrantResult(null)
          setGrantDays(DEFAULT_GRANT_DAYS)
          setGrantUserId(user.id)
        }}
        disabled={togglingId === user.id}
        className={`${actionButton} ${stretch ? 'flex-1' : ''}`}
      >
        {twoLines(
          togglingId === user.id
            ? '處理中…'
            : user.subscription.active
              ? '取消訂閱'
              : '開通訂閱'
        )}
      </button>
      <button
        type="button"
        onClick={() => {
          setPointsError(null)
          setPointsUserId(user.id)
        }}
        className={`${actionButton} ${stretch ? 'flex-1' : ''}`}
      >
        {twoLines('調整點數')}
      </button>
      <a
        href={`/admin/user/analysis/?id=${user.id}`}
        className={`${actionButton} ${stretch ? 'flex-1' : ''}`}
      >
        {twoLines('學習分析')}
      </a>
      <a
        href={`/admin/user/guardian/?id=${user.id}`}
        className={`${actionButton} ${stretch ? 'flex-1' : ''}`}
      >
        {twoLines('精靈狀態')}
      </a>
    </div>
  )

  const pointsUser = (users ?? []).find((u) => u.id === pointsUserId) ?? null
  const grantUser = (users ?? []).find((u) => u.id === grantUserId) ?? null

  /**
   * Days between now and the period the server reports, rounded.
   *
   * Compared with what was asked for rather than trusted: granting is
   * idempotent, so a user who is already covered keeps the period they
   * had, and this is how the dialog can tell that apart from a grant it
   * actually made. One day of slack, because the server measures from
   * its own clock and this one measures from the browser's.
   */
  const grantedDays =
    grantResult === null || grantResult.response.expiresAt === null
      ? null
      : Math.round(
          (new Date(grantResult.response.expiresAt).getTime() - Date.now()) / 86_400_000
        )
  const grantUnchanged =
    grantResult !== null && grantedDays !== null && grantedDays < grantResult.requested - 1

  if (loading && users === null) {
    return <LoadingState />
  }

  if (error) {
    return <ErrorState>{error}</ErrorState>
  }

  return (
    <div className="pb-page-bottom">
      <PageHeader title="使用者管理" />

      {/* The nine columns need roughly 1000px to read without wrapping;
          below md the same rows are rendered as cards instead, rather
          than left to scroll sideways. Only one of the two is ever in
          the layout, so no row is announced twice. */}
      <TableFrame className="mt-4 hidden md:block">
        <table className="w-full text-left text-sm">
          <thead>
            <tr className="border-b border-brown-300/60 text-xs font-medium text-black-700">
              <SortableTh label="ID" column="id" activeColumn={sortColumn} direction={sortDirection} onSort={handleSort} />
              <SortableTh label="Email" column="email" activeColumn={sortColumn} direction={sortDirection} onSort={handleSort} />
              <SortableTh label="名稱" column="name" activeColumn={sortColumn} direction={sortDirection} onSort={handleSort} />
              <th className="px-4 py-3">大頭貼</th>
              <th className="px-4 py-3">訂閱</th>
              {/* Two columns, because the two figures answer different
                  questions and move differently: a credit raises both, a
                  debit only the spendable one. */}
              <th className="px-4 py-3 text-right">目前點數</th>
              <th className="px-4 py-3 text-right">累計點數</th>
              <SortableTh label="最後登入時間" column="lastLoginAt" activeColumn={sortColumn} direction={sortDirection} onSort={handleSort} />
              {/* Both writes live here rather than beside the badge one
                  of them flips: the 訂閱 column is read at a glance down
                  the page, and a button in the middle of that scan is
                  both a wider column and a thing to mis-click. */}
              <th className="px-4 py-3">操作</th>
            </tr>
          </thead>
          <tbody>
            {(users ?? []).length === 0 && (
              <tr>
                <td colSpan={9} className="px-4 py-8 text-center text-black-300">
                  尚無使用者
                </td>
              </tr>
            )}
            {(users ?? []).map((user) => (
              <tr key={user.id} className="border-b border-brown-300/30 last:border-0">
                <td className="px-4 py-3 text-black-500">{user.id}</td>
                {/* break-all, not break-words: an address is one
                    unbroken token, so word wrapping never fires on it and
                    the column grows to fit the longest one on the page. */}
                <td className="max-w-[200px] break-all px-4 py-3 text-black-900">
                  {user.email ?? '-'}
                </td>
                <td className="px-4 py-3 text-black-900">{user.name ?? '-'}</td>
                <td className="px-4 py-3">
                  {user.avatar ? (
                    // eslint-disable-next-line @next/next/no-img-element
                    <img
                      src={user.avatar}
                      alt={user.name ?? 'avatar'}
                      className="h-10 w-10 rounded-full object-cover"
                    />
                  ) : (
                    <span className="text-black-300">-</span>
                  )}
                </td>
                <td className="px-4 py-3">
                  <StatusPill on={user.subscription.active} />
                </td>
                <td className="px-4 py-3 text-right font-bold tabular-nums text-black-900">
                  {formatNumber(user.totalPoints)}
                </td>
                <td className="px-4 py-3 text-right tabular-nums text-black-500">
                  {formatNumber(user.lifetimePoints)}
                </td>
                <td className="px-4 py-3 text-black-500">{formatDateTime(user.lastLoginAt)}</td>
                <td className="px-4 py-3">{actions(user)}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </TableFrame>

      <div className="md:hidden">
        {/* Sorting lives in the table head, which is gone here, so the
            two controls it provided are restated: which column, and
            which way. */}
        <div className="mt-4 flex items-center gap-2">
          <span className="text-xs text-black-500">排序</span>
          <select
            value={sortColumn}
            onChange={(e) => handleSort(e.target.value as SortColumn)}
            className="rounded-md border border-brown-300 bg-white px-2 py-1 text-xs text-black-900"
            aria-label="排序欄位"
          >
            <option value="id">ID</option>
            <option value="email">Email</option>
            <option value="name">名稱</option>
            <option value="lastLoginAt">最後登入時間</option>
          </select>
          <button
            type="button"
            onClick={() => handleSort(sortColumn)}
            className="rounded-md border border-brown-300 px-2 py-1 text-xs text-black-700 transition hover:bg-beige-200"
          >
            {sortDirection === 'asc' ? '正序 ↑' : '倒序 ↓'}
          </button>
        </div>

        {(users ?? []).length === 0 && <EmptyState className="mt-3">尚無使用者</EmptyState>}

        <div className="mt-3 flex flex-col gap-3">
          {(users ?? []).map((user) => (
            <div
              key={user.id}
              className="rounded-xl border border-brown-300 bg-white/70 p-4"
            >
              <div className="flex items-start gap-3">
                {user.avatar ? (
                  // eslint-disable-next-line @next/next/no-img-element
                  <img
                    src={user.avatar}
                    alt={user.name ?? 'avatar'}
                    className="h-10 w-10 shrink-0 rounded-full object-cover"
                  />
                ) : (
                  <span className="h-10 w-10 shrink-0 rounded-full bg-beige-200" />
                )}
                <div className="min-w-0 flex-1">
                  <div className="text-sm font-bold text-black-900">{user.name ?? '-'}</div>
                  <div className="break-all text-xs text-black-500">{user.email ?? '-'}</div>
                </div>
                <span className="shrink-0 text-xs tabular-nums text-black-300">#{user.id}</span>
              </div>

              <dl className="mt-3 grid grid-cols-2 gap-x-4 gap-y-2 text-xs">
                <div className="flex items-center justify-between gap-2">
                  <dt className="text-black-500">訂閱</dt>
                  <dd>
                    <StatusPill on={user.subscription.active} />
                  </dd>
                </div>
                <div className="flex items-center justify-between gap-2">
                  <dt className="text-black-500">目前點數</dt>
                  <dd className="font-bold tabular-nums text-black-900">
                    {formatNumber(user.totalPoints)}
                  </dd>
                </div>
                <div className="flex items-center justify-between gap-2">
                  <dt className="text-black-500">累計點數</dt>
                  <dd className="tabular-nums text-black-500">
                    {formatNumber(user.lifetimePoints)}
                  </dd>
                </div>
                <div className="col-span-2 flex items-center justify-between gap-2">
                  <dt className="text-black-500">最後登入</dt>
                  <dd className="text-black-500">{formatDateTime(user.lastLoginAt)}</dd>
                </div>
              </dl>

              <div className="mt-3 border-t border-brown-300/40 pt-3">
                {actions(user, true)}
              </div>
            </div>
          ))}
        </div>
      </div>

      <Pagination
        page={page}
        totalPages={totalPages}
        onChange={(p) => load(p, sortColumn, sortDirection)}
      />

      {grantUser && (
        <Modal
          title={`開通訂閱 — ${grantUser.email ?? grantUser.name ?? `#${grantUser.id}`}`}
          onClose={() => setGrantUserId(null)}
        >
          <div className="flex flex-col gap-4">
            <p className="text-xs text-black-500">
              開通的期間沒有付款，會以「贈送訂閱」方案記錄，使用者看到的是「權益不會自動續訂」，
              也不會被扣款。到期後自動恢復免費會員。
            </p>

            <Field
              label="開通天數"
              hint="已經有未到期權益的使用者不會被延長 —— 開通只負責「確保有權益」，不會疊加天數。"
            >
              <input
                type="number"
                min={1}
                max={3650}
                value={grantDays}
                onChange={(e) => setGrantDays(Number(e.target.value))}
                className={input}
                autoFocus
              />
            </Field>

            <div className="flex gap-2">
              {GRANT_DAY_PRESETS.map((days) => (
                <button
                  key={days}
                  type="button"
                  onClick={() => setGrantDays(days)}
                  className="rounded border border-brown-300 px-2 py-1 text-xs text-black-500 transition hover:bg-beige-200"
                >
                  {days} 天
                </button>
              ))}
            </div>

            {grantError && <ErrorState>{grantError}</ErrorState>}

            {/* What the server actually did, which is not always what was
                asked: the two differ for a user who was already covered. */}
            {grantResult && grantResult.response.expiresAt !== null && (
              <p className="text-sm text-black-700">
                {grantUnchanged ? (
                  <>
                    這位使用者原本就有未到期的權益，<strong>沒有變更</strong>：權益到{' '}
                    {formatTaiwanDate(grantResult.response.expiresAt)}
                    （約 {grantedDays} 天）。要延長請先取消訂閱再重新開通。
                  </>
                ) : (
                  <>
                    已開通 {grantResult.requested} 天，權益到{' '}
                    {formatTaiwanDate(grantResult.response.expiresAt)}。
                  </>
                )}
              </p>
            )}

            <div className="flex justify-end gap-2">
              <Button variant="secondary" onClick={() => setGrantUserId(null)}>
                關閉
              </Button>
              <Button
                onClick={() => grantSubscription(grantUser, grantDays)}
                loading={togglingId === grantUser.id}
                disabled={grantDays < 1 || grantDays > 3650}
              >
                開通
              </Button>
            </div>
          </div>
        </Modal>
      )}

      {pointsUser && (
        <Modal
          title={`調整點數 — ${pointsUser.email ?? pointsUser.name ?? `#${pointsUser.id}`}`}
          onClose={() => setPointsUserId(null)}
        >
          {/* The modal stays open after a successful adjustment, and the
              two figures below are read back out of the patched row, so
              the admin sees the result of the click they just made
              before deciding whether to make another. */}
          <div className="flex flex-col gap-4">
            <div className="flex gap-8">
              <div>
                <div className="text-xs text-black-500">目前點數</div>
                <div className="text-lg font-bold tabular-nums text-black-900">
                  {formatNumber(pointsUser.totalPoints)}
                </div>
              </div>
              <div>
                <div className="text-xs text-black-500">累計點數</div>
                <div className="text-lg font-bold tabular-nums text-black-900">
                  {formatNumber(pointsUser.lifetimePoints)}
                </div>
              </div>
            </div>

            <Field
              label="調整數量"
              hint="增加會同時提高目前點數與累計點數；扣除只減目前點數，累計不變。"
            >
              <input
                type="number"
                min={1}
                max={1000000}
                value={adjustAmount}
                onChange={(e) => setAdjustAmount(Number(e.target.value))}
                className={input}
                autoFocus
              />
            </Field>

            <div className="flex gap-2">
              {PRESET_AMOUNTS.map((amount) => (
                <button
                  key={amount}
                  type="button"
                  onClick={() => setAdjustAmount(amount)}
                  className="rounded border border-brown-300 px-2 py-1 text-xs text-black-500 transition hover:bg-beige-200"
                >
                  {formatNumber(amount)}
                </button>
              ))}
            </div>

            {pointsError && <ErrorState>{pointsError}</ErrorState>}

            <div className="flex justify-end gap-2">
              <Button variant="secondary" onClick={() => setPointsUserId(null)}>
                關閉
              </Button>
              {/* Disabled rather than left to fail: the column is
                  unsigned, so a debit past zero is refused by the API. */}
              <Button
                variant="secondary"
                onClick={() => adjustPoints(pointsUser, -adjustAmount)}
                loading={adjustingId === pointsUser.id}
                disabled={adjustAmount < 1 || pointsUser.totalPoints < adjustAmount}
              >
                扣除
              </Button>
              <Button
                onClick={() => adjustPoints(pointsUser, adjustAmount)}
                loading={adjustingId === pointsUser.id}
                disabled={adjustAmount < 1}
              >
                增加
              </Button>
            </div>
          </div>
        </Modal>
      )}
    </div>
  )
}
