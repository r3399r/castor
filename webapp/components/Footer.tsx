import Link from 'next/link'

type FooterProps = {
  variant?: 'default' | 'learning'
}

/*
  The three links are the only navigation to /contact, /terms and
  /privacy -- those pages are deliberately absent from the navbar, and
  this row is where a user (and a payment provider's reviewer) looks for
  them. They pointed at `#` until the pages existed; keep them pointing
  at real routes.
*/
const links = [
  { href: '/contact', label: '聯絡我們' },
  { href: '/terms', label: '使用者條款' },
  { href: '/privacy', label: '隱私權政策' },
] as const

export default function Footer({ variant = 'default' }: FooterProps) {
  const learning = variant === 'learning'

  return (
    <footer
      className={`${learning ? 'site-footer--learning' : 'noise bg-spirit-deep py-8'} layer-content relative -mx-4 text-center sm:-mx-6`}
    >
      <nav className="flex items-center justify-center gap-8">
        {links.map(({ href, label }) => (
          <Link
            key={href}
            href={href}
            className={`text-sm transition ${learning ? '' : 'text-spirit-on-dark hover:text-spirit-gold'}`}
          >
            {label}
          </Link>
        ))}
      </nav>
      <p className={`site-footer__copyright mt-4 text-xs ${learning ? '' : 'text-spirit-on-dark/75'}`}>
        © 2026 celestial studio. All rights reserved.
      </p>
    </footer>
  )
}
