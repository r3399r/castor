'use client'

import { formatNumber } from '@/lib/number'
import type { User } from '@/types/api'

/**
 * Who the per-user admin pages are showing.
 *
 * Both of those pages are reached by link (`?id=`), so nothing about the
 * person is on screen unless they say it: an admin arriving from a
 * bookmark, or from a second tab, otherwise reads a mastery curve with no
 * idea whose it is. The row comes with each response for that reason, and
 * this renders it the same way on both so the two pages cannot describe
 * the same user differently.
 *
 * It also carries the link to the other page, which is the whole
 * navigation between them -- the user list links to one or the other, and
 * from either one the admin usually wants both.
 */
export default function UserIdentityCard({
  user,
  other,
}: {
  user: User
  other: { href: string; label: string }
}) {
  const field = (label: string, value: string) => (
    <div className="flex flex-col">
      <span className="text-[11px] text-black-500">{label}</span>
      <span className="text-sm text-black-900">{value}</span>
    </div>
  )

  return (
    <section className="mb-6 rounded-lg border border-brown-300 bg-white/40 p-4">
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div className="flex min-w-0 items-start gap-3">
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
          <div className="min-w-0">
            <h2 className="text-base font-bold text-black-900">{user.name ?? '未命名'}</h2>
            {/* break-all, not break-words: an address is one unbroken
                token, so word wrapping never fires on it. */}
            <p className="break-all text-xs text-black-500">{user.email ?? '沒有 email'}</p>
          </div>
        </div>
        <a
          href={other.href}
          className="rounded-md border border-brown-300 px-3 py-1.5 text-xs text-black-700 transition hover:bg-beige-200"
        >
          {other.label}
        </a>
      </div>

      <div className="mt-4 grid grid-cols-2 gap-3 sm:grid-cols-4">
        {field('使用者 ID', String(user.id))}
        {field('目前點數', formatNumber(user.totalPoints))}
        {field('累計點數', formatNumber(user.lifetimePoints))}
        {field(
          '最後登入',
          user.lastLoginAt ? new Date(user.lastLoginAt).toLocaleString('zh-TW') : '-'
        )}
      </div>
    </section>
  )
}
