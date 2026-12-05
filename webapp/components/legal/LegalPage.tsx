import type { ReactNode } from 'react'
import Footer from '@/components/Footer'
import LearningFooterFoliage from '@/components/learning/LearningFooterFoliage'
import Navbar from '@/components/Navbar'
import { PageContainer } from '@/components/layout'
import { PageHeader } from '@/components/ui'
import styles from './legal.module.css'

export type LegalSection = {
  /** The #anchor. Stable: people link to a clause, not to a page. */
  id: string
  heading: string
  body: ReactNode
}

/**
 * The frame the three document pages share: /contact, /terms, /privacy.
 *
 * It exists so those three files hold nothing but their own words. They
 * are the pages most likely to be edited by someone who is not thinking
 * about layout -- a clause gets added the week it becomes true -- and a
 * copy of the header, the footer and the prose markup in each one is
 * three places for that edit to go wrong.
 *
 * `variant` is the whole difference between them. 'clauses' numbers the
 * sections and prints a table of contents, because a numbered clause is
 * what a user quotes back ("第 6 條說…") and what a reply can point at.
 * 'plain' is for the contact page, where numbering would dress up six
 * short answers as a legal instrument.
 */
export default function LegalPage({
  title,
  lead,
  lastUpdated,
  sections,
  variant = 'clauses',
}: {
  title: string
  lead?: ReactNode
  /** Shown as given, so the page never implies an accuracy it lacks. */
  lastUpdated: string
  sections: readonly LegalSection[]
  variant?: 'clauses' | 'plain'
}) {
  const clauses = variant === 'clauses'

  return (
    <div className={`${styles.page} learning-page`}>
      <div className="standard-site-header">
        <Navbar />
      </div>
      <main className={`${styles.main} layer-content relative`}>
        <PageContainer>
          <PageHeader className={styles.pageHeader} title={title} />
          <article className={styles.doc}>
            <p className={styles.meta}>最後更新：{lastUpdated}</p>
            {lead && <div className={styles.lead}>{lead}</div>}

            {clauses && (
              <nav className={styles.toc} aria-labelledby="legal-toc-title">
                <h2 id="legal-toc-title">本頁內容</h2>
                <ol>
                  {sections.map((section) => (
                    <li key={section.id}>
                      <a href={`#${section.id}`}>{section.heading}</a>
                    </li>
                  ))}
                </ol>
              </nav>
            )}

            {sections.map((section, index) => (
              <section key={section.id} id={section.id} className={styles.section}>
                <h2>
                  {clauses && (
                    <span className={styles.sectionNumber} aria-hidden="true">
                      {index + 1}.
                    </span>
                  )}
                  {section.heading}
                </h2>
                {section.body}
              </section>
            ))}
          </article>
        </PageContainer>
      </main>
      <div className="px-4 sm:px-6">
        <LearningFooterFoliage className="learning-page-footer-foliage" />
        <Footer variant="learning" />
      </div>
    </div>
  )
}
