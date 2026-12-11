'use client'

import { MathJaxContext } from 'better-react-mathjax'
import type { ReactNode } from 'react'

/**
 * A single `$` is deliberately NOT a delimiter here -- do not add
 * `['$', '$']` back.
 *
 * MathJax leaves single dollars out of its own defaults because, in its
 * words, "they are used too frequently in normal text". This project
 * proved the point: an English reading passage with two amounts in one
 * paragraph ("paid $10 an hour ... about $1,200") had everything between
 * them typeset as LaTeX, which swallowed the sentence. Amounts in
 * separate <td>/<p> survived only because MathJax does not pair `$`
 * across a block boundary -- that was luck, not correctness, and a
 * layout change would have broken them too.
 *
 * `\(...\)` has no such ambiguity, so no escaping rule has to be
 * remembered by whoever writes the questions. Keep this in step with
 * htmlSnapshot.ts, which renders the Facebook image.
 */
const config = {
  tex: {
    inlineMath: [['\\(', '\\)']],
    displayMath: [['\\[', '\\]']],
  },
}

export default function MathJaxProvider({ children }: { children: ReactNode }) {
  return <MathJaxContext config={config}>{children}</MathJaxContext>
}
