'use client'

import { Fragment, useEffect, useMemo, useRef, useState } from 'react'
import type { KeyboardEvent } from 'react'
import { Goal, BookOpenText, Brain, Coins, FunnelPlus, NotebookPen } from 'lucide-react'
import { ApiError, apiFetch, apiPost } from '@/lib/api'
import { resolvePracticeAccess } from '@/lib/beta'
import {
  BETA_ANNOUNCEMENT_URL,
  SUPPORT_FORM_URL,
  SUPPORT_REPLY_WINDOW,
  THREADS_HANDLE,
  THREADS_URL,
} from '@/lib/siteContact'
import { useAuth } from '@/contexts/AuthContext'
import { readableAnswer } from '@/lib/answerDisplay'
import { blankNumbersFromPassage } from '@/lib/questionBlank'
import { combinedOutcome, scoreOutcome, type ScoreOutcome } from '@/lib/scoreOutcome'
import { formatNumber, formatScore } from '@/lib/number'
import { groupCategoriesByKind, resolveActiveKind } from '@/lib/categoryKind'
import { groupLevelConcepts } from '@/lib/questionConcept'
import Chip, { tagColors } from '@/components/Chip'
import DifficultyStars from '@/components/DifficultyStars'
import DiscussionLink from '@/components/DiscussionLink'
import MathJaxArea from '@/components/MathJaxArea'
import { Button, Modal } from '@/components/ui'
import type {
  CategoryFilterDimension,
  CategoryKind,
  CategorySubject,
  GetCategoryKindsResponse,
  GetCategorySubjectsResponse,
  GetQuestionCountResponse,
  GetQuestionAdaptiveResponse,
  Paginate,
  PostReplyRequest,
  PostReplyResponse,
  Question,
} from '@/types/api'
import styles from './adaptive.module.css'

// High enough to fetch every category in one page -- there's no realistic
// dataset near this size yet.
const ALL_ITEMS_LIMIT = 1000
const ADAPTIVE_DRAFT_KEY = 'castor:adaptive-practice-draft'
// No list of exam families here on purpose: it comes from
// GET /api/category/kind, so a fourth one needs no change to this file. The
// draft persists whichever code was active as a plain string, and
// resolveActiveKind decides what to show if the server no longer serves it.
type ExamCategoryTab = string

type CategoryOption = { id: number; name: string; kind: string }
type NamedOption = { id: number; name: string }
type ConceptGroupOption = { id: number; name: string; concepts: NamedOption[] }
type SubjectDetail = {
  id: number
  name: string
  exams: NamedOption[]
  tags: NamedOption[]
  conceptGroups: ConceptGroupOption[]
}
type QuestionProgressState = {
  answered: boolean
  graded: boolean
  result: ScoreOutcome | null
  label: '未作答' | '已作答' | '答對' | '部分答對' | '答錯'
}
type AdaptivePracticeDraft = {
  selectedCategoryId: string
  activeExamCategoryTab: ExamCategoryTab
  selectedSubjectId: string
  selectedExamIds: string[]
  selectedConceptIds: string[]
  selectedTagIds: string[]
  selectedFilterOptionByDim: Record<number, number>
  numQuestionsTarget: number
  questions: Question[]
  responseOffsets: number[]
  repliedAnswer: [number, string][]
  replyResponse: PostReplyResponse | null
  currentIndex: number
  pageTimeMs: [number, number][]
}

// The progress bar and the question grid paint the same three-state
// result, so the mapping lives here instead of inline in both -- a third
// state added in one place only would have been easy to miss.
const questionNumberTone = (progress: QuestionProgressState): string => {
  if (progress.graded)
    return progress.result === 'wrong'
      ? styles.questionNumberWrong
      : progress.result === 'partial'
        ? styles.questionNumberPartial
        : styles.questionNumberCorrect
  return progress.answered ? styles.questionNumberAnswered : ''
}

function QuestionResultGlyph({ result }: { result: ScoreOutcome | null }) {
  return (
    <svg className={styles.questionResultIcon} viewBox="0 0 16 16" fill="none" aria-hidden="true">
      {result === 'wrong' ? (
        <path d="M4 4L12 12M12 4L4 12" stroke="currentColor" strokeWidth="2" strokeLinecap="round" />
      ) : result === 'partial' ? (
        <path d="M4 8H12" stroke="currentColor" strokeWidth="2" strokeLinecap="round" />
      ) : (
        <path
          d="M3 8L6.5 11.5L13 4.5"
          stroke="currentColor"
          strokeWidth="2"
          strokeLinecap="round"
          strokeLinejoin="round"
        />
      )}
    </svg>
  )
}

const typeLabel: Record<string, string> = {
  SINGLE: '單選題',
  MULTIPLE: '多選題',
  TRUE_FALSE: '是非題',
  FILL: '選填題',
  CLOZE: '填空題',
  GROUP: '題組',
}



function ResultBox({
  result,
  question,
}: {
  result: { correctAnswer: string; score: number; fbPostId?: string | null }
  // Only for reading the answer back: the reply response carries the
  // correct answer but not the type or options it has to be read
  // against. The fields it needs rather than a whole question, so a
  // sub-question of a 題組 can be passed too -- those carry no uuid,
  // subject, links or children of their own.
  question: Pick<Question, 'type' | 'options'>
}) {
  // Not a boolean: a partially-credited answer (MULTIPLE, CLOZE) is
  // neither. See lib/scoreOutcome for why the cut is at full marks.
  const outcome = scoreOutcome(result.score)
  const noticeTone =
    outcome === 'correct'
      ? styles.resultCorrect
      : outcome === 'partial'
        ? styles.resultPartial
        : styles.resultWrong
  const correctAnswerText =
    readableAnswer(question.type, result.correctAnswer, question.options) ?? result.correctAnswer
  return (
    <div className="px-5 pb-5">
      <div className={`${styles.resultNotice} ${noticeTone}`}>
        <div className="flex flex-col gap-y-2 sm:flex-row sm:flex-wrap sm:items-center sm:gap-x-4 sm:gap-y-1">
          <div
            className={styles.resultHeading}
          >
            <span className={styles.resultIcon}>
              <svg width="10" height="10" viewBox="0 0 12 12" fill="none">
                {outcome === 'correct' ? (
                  <path d="M2 6L5 9L10 3" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"/>
                ) : outcome === 'partial' ? (
                  <path d="M3 6H9" stroke="currentColor" strokeWidth="2" strokeLinecap="round"/>
                ) : (
                  <path d="M3 3L9 9M9 3L3 9" stroke="currentColor" strokeWidth="2" strokeLinecap="round"/>
                )}
              </svg>
            </span>
            {outcome === 'correct' ? '答對了！' : outcome === 'partial' ? '部分答對' : '答錯了'}
          </div>
          <div className="flex flex-wrap items-center gap-4 sm:contents">
            <div className="text-base text-black-700">
              正確答案：<span className={styles.resultValue}>{correctAnswerText}</span>
            </div>
            <div className="text-base text-black-500">得分：<span className={styles.resultValue}>{formatScore(result.score)}</span></div>
          </div>
          <DiscussionLink fbPostId={result.fbPostId} />
        </div>
      </div>
    </div>
  )
}

const CorrectIcon = () => (
  <span className={`${styles.answerResultIcon} ${styles.answerCorrectIcon}`}>
    <svg width="12" height="12" viewBox="0 0 12 12" fill="none">
      <path d="M2 6L5 9L10 3" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"/>
    </svg>
  </span>
)

const WrongIcon = () => (
  <span className={`${styles.answerResultIcon} ${styles.answerWrongIcon}`}>
    <svg width="12" height="12" viewBox="0 0 12 12" fill="none">
      <path d="M3 3L9 9M9 3L3 9" stroke="currentColor" strokeWidth="2" strokeLinecap="round"/>
    </svg>
  </span>
)

function AnswerInput({
  question,
  answer,
  onAnswer,
  disabled,
  correctAnswer,
}: {
  // Five fields rather than a whole question, for the same reason as
  // ResultBox above: this renders a 題組's sub-questions as well as
  // standalone ones.
  question: Pick<Question, 'id' | 'type' | 'content' | 'options' | 'answer'>
  answer: string
  onAnswer: (val: string) => void
  disabled: boolean
  correctAnswer?: string
}) {
  const options = question.options?.split('|') ?? []
  const submitted = !!correctAnswer

  /**
   * Whether an option looks picked, and whether it is the right one.
   *
   * `answer` means something different per type -- an option label for
   * SINGLE and TRUE_FALSE, an O/X mask for MULTIPLE, one character per
   * blank for FILL -- so each branch works out these two booleans and the
   * styling stays in one place. This used to compare the whole `answer`
   * string against an option label for every type, which can only ever be
   * true for SINGLE: tapping a MULTIPLE or FILL option changed the state
   * but nothing on screen, and submitting marked neither the right answer
   * nor the wrong pick, so both types looked unanswerable.
   */
  const optionClass = ({ selected, correct }: { selected: boolean; correct: boolean }) => {
    const base = styles.answerOption
    if (submitted) {
      if (correct) return `${base} ${styles.answerCorrect}`
      if (selected) return `${base} ${styles.answerWrong}`
      return `${base} ${styles.answerDisabled}`
    }
    return `${base} ${selected ? styles.answerSelected : ''} ${disabled ? styles.answerDisabled : ''}`
  }

  const marks = ({ selected, correct }: { selected: boolean; correct: boolean }) => (
    <>
      {submitted && correct && <CorrectIcon />}
      {submitted && selected && !correct && <WrongIcon />}
    </>
  )

  if (question.type === 'TRUE_FALSE') {
    return (
      <div className={styles.answerGrid}>
        {['True', 'False'].map((val) => {
          const state = { selected: answer === val, correct: correctAnswer === val }
          return (
            <label key={val} className={optionClass(state)}>
              <input
                type="radio"
                name={`q-${question.id}`}
                value={val}
                checked={answer === val}
                onChange={() => !submitted && onAnswer(val)}
                disabled={disabled}
                className="sr-only"
              />
              {val === 'True' ? '是' : '非'}
              {marks(state)}
            </label>
          )
        })}
      </div>
    )
  }

  if (question.type === 'SINGLE') {
    return (
      <div className={styles.answerGrid}>
        {options.map((opt) => {
          const state = { selected: answer === opt, correct: correctAnswer === opt }
          return (
            <label key={opt} className={optionClass(state)}>
              <input
                type="radio"
                name={`q-${question.id}`}
                value={opt}
                checked={answer === opt}
                onChange={() => !submitted && onAnswer(opt)}
                disabled={disabled}
                className="sr-only"
              />
              {opt}
              {marks(state)}
            </label>
          )
        })}
      </div>
    )
  }

  if (question.type === 'MULTIPLE') {
    // One character per option: O picked, X not. Same shape as the answer
    // the server stores, so the mask is edited in place and sent as is.
    const mask = answer || 'X'.repeat(options.length)
    return (
      <div className={styles.answerGrid}>
        {options.map((opt, i) => {
          const state = { selected: mask[i] === 'O', correct: correctAnswer?.[i] === 'O' }
          return (
            <label key={opt} className={optionClass(state)}>
              <input
                type="checkbox"
                checked={mask[i] === 'O'}
                onChange={(e) => {
                  if (submitted) return
                  const next =
                    mask.substring(0, i) + (e.target.checked ? 'O' : 'X') + mask.substring(i + 1)
                  onAnswer(next)
                }}
                disabled={disabled}
                className="sr-only"
              />
              {opt}
              {marks(state)}
            </label>
          )
        })}
      </div>
    )
  }

  if (question.type === 'FILL' || question.type === 'CLOZE') {
    // The stored answer's length is what says how many blanks there are.
    const blanks = question.answer?.length ?? 0
    // '@' is on neither option set, so an untouched blank matches nothing.
    const filled = answer || '@'.repeat(blanks)
    // FILL's blanks are the digits of one number, written ①②③ in the
    // question, so rows 1..n line up with it already -- which is why the
    // prompt makes FILL restart at ① instead of keeping the paper's 31.
    // A CLOZE keeps the paper's numbers, and the rows are labelled from
    // the passage so that the row and the article agree. Those numbers
    // need not start at 1 or be contiguous; they are labels on positional
    // rows.
    //
    // All or nothing: a label list of a different length than the answer
    // would attach label i to the wrong row, so it is dropped entirely in
    // favour of 1..n rather than used in part. The server rejects a CLOZE
    // whose data-blank count doesn't match its answer, so this only trips
    // on a question stored before that check existed.
    const passageLabels = question.type === 'CLOZE' ? blankNumbersFromPassage(question.content) : []
    const rowLabels = passageLabels.length === blanks ? passageLabels : []
    // A rule between rows rather than just a gap: a CLOZE has up to ten of
    // these stacked up, each one a full row of option buttons, and with
    // only whitespace between them it is hard to see where one blank's
    // choices end and the next blank's begin. The first row has no rule
    // above it and the last none below, so the block keeps its own
    // padding from the container.
    return (
      <div className="flex flex-col">
        {Array.from({ length: blanks }).map((_, i) => (
          <div
            key={i}
            className="flex flex-wrap items-center gap-2 border-t border-spirit-line py-3 first:border-t-0 first:pt-0 last:pb-0"
          >
            <span className="text-sm font-bold text-black-700">{rowLabels[i] ?? i + 1}.</span>
            <div className={`${styles.answerGrid} flex-1`}>{options.map((opt) => {
              const state = {
                selected: filled[i] === opt,
                correct: correctAnswer?.[i] === opt,
              }
              return (
                <label key={opt} className={optionClass(state)}>
                  <input
                    type="radio"
                    name={`q-${question.id}-blank-${i}`}
                    value={opt}
                    checked={filled[i] === opt}
                    onChange={() => {
                      if (submitted) return
                      const next = filled.substring(0, i) + opt + filled.substring(i + 1)
                      onAnswer(next)
                    }}
                    disabled={disabled}
                    className="sr-only"
                  />
                  {opt}
                  {marks(state)}
                </label>
              )
            })}</div>
          </div>
        ))}
      </div>
    )
  }

  return null
}

export default function AdaptiveClient({
  onPracticeStateChange,
}: {
  onPracticeStateChange?: (active: boolean) => void
}) {
  const [selectedCategoryId, setSelectedCategoryId] = useState('')
  // '' until the draft or GET /api/category/kind says otherwise; the tab to
  // highlight is derived by resolveActiveKind, never defaulted to a code
  // written out here.
  const [activeExamCategoryTab, setActiveExamCategoryTab] = useState<ExamCategoryTab>('')
  const [selectedSubjectId, setSelectedSubjectId] = useState('')
  const [selectedExamIds, setSelectedExamIds] = useState<string[]>([])
  const [selectedConceptIds, setSelectedConceptIds] = useState<string[]>([])
  const [selectedTagIds, setSelectedTagIds] = useState<string[]>([])

  const [selectedFilterOptionByDim, setSelectedFilterOptionByDim] = useState<Record<number, number>>({})

  const [categoryList, setCategoryList] = useState<CategoryOption[]>([])
  const [kindList, setKindList] = useState<CategoryKind[]>([])
  const [subjectList, setSubjectList] = useState<CategorySubject[]>([])
  const [filterDimensions, setFilterDimensions] = useState<CategoryFilterDimension[]>([])
  const [examList, setExamList] = useState<NamedOption[]>([])
  const [conceptGroupList, setConceptGroupList] = useState<ConceptGroupOption[]>([])
  const [tagList, setTagList] = useState<NamedOption[]>([])

  const [numQuestionsTarget, setNumQuestionsTarget] = useState(5)
  const [questionCount, setQuestionCount] = useState(-1)
  const [adaptiveQuestion, setAdaptiveQuestion] = useState<Question[]>([])
  // responseOffsets[i] = starting index in replyResponse for question i
  const [responseOffsets, setResponseOffsets] = useState<number[]>([])
  const [repliedAnswer, setRepliedAnswer] = useState<Map<number, string>>(new Map())
  const [replyResponse, setReplyResponse] = useState<PostReplyResponse | null>(null)
  const [showResultModal, setShowResultModal] = useState(false)
  const [showLeaveModal, setShowLeaveModal] = useState(false)
  const [showBetaGate, setShowBetaGate] = useState(false)
  // The synced user row, for the closed-beta invite list. null until
  // POST /user/sync answers -- see resolvePracticeAccess below.
  const { me } = useAuth()
  const [mobileQuestionPanelOpen, setMobileQuestionPanelOpen] = useState(false)
  const [questionNumberEdges, setQuestionNumberEdges] = useState({ left: false, right: false })
  const [loading, setLoading] = useState(false)
  const [draftReady, setDraftReady] = useState(false)

  // Grouped once rather than filtered per card, because the same grouping
  // feeds both layouts: .examGrid (desktop, a card per family) and
  // .examTabbedCard (mobile, a tab panel per family).
  const categoryGroups = useMemo(
    () => groupCategoriesByKind(kindList, categoryList),
    [kindList, categoryList]
  )
  // What the tab strip highlights: the restored draft's code while the server
  // still serves it, the first family otherwise, '' until the catalogue
  // arrives.
  const activeKind = resolveActiveKind(kindList, activeExamCategoryTab)

  /**
   * The option buttons for one exam family, shared by both layouts.
   *
   * An empty family renders "尚未開放" rather than an empty grid: that is
   * what the two hard-coded lists used to say implicitly, with five disabled
   * buttons nobody could ever press.
   */
  const renderCategoryOptions = (options: CategoryOption[]) => {
    if (options.length === 0) return <p className={styles.examCardEmpty}>尚未開放</p>

    return (
      <div className={styles.optionGrid}>
        {options.map((c) => (
          <button
            key={c.id}
            onClick={() => setSelectedCategoryId(String(c.id))}
            aria-pressed={selectedCategoryId === String(c.id)}
            className={`${styles.option} ${styles.categoryTone} ${selectedCategoryId === String(c.id) ? styles.selected : ''}`}
          >
            {c.name}
          </button>
        ))}
      </div>
    )
  }

  const changeExamCategoryTab = (tab: ExamCategoryTab) => {
    setActiveExamCategoryTab(tab)
    // Switching families hides whatever was selected, so the downstream
    // selection goes with it -- unless the selected category belongs to the
    // family being switched to, which is what a restored draft does.
    //
    // This used to read `if (tab === 'admission') return`, because the other
    // two tabs held hard-coded disabled buttons and nothing could be
    // selected under them. Now that they list real categories, the rule has
    // to be about the selection rather than about which tab it is.
    const selectedKind = categoryList.find((c) => String(c.id) === selectedCategoryId)?.kind
    if (selectedCategoryId && selectedKind === tab) return
    setSelectedCategoryId('')
    setSelectedSubjectId('')
    setSelectedFilterOptionByDim({})
    setSelectedExamIds([])
    setSelectedConceptIds([])
    setSelectedTagIds([])
    setSubjectList([])
    setFilterDimensions([])
    setExamList([])
    setConceptGroupList([])
    setTagList([])
  }

  const handleExamCategoryTabKeyDown = (event: KeyboardEvent<HTMLButtonElement>, currentTab: ExamCategoryTab) => {
    // Over the groups rather than a fixed list, so arrow keys cover however
    // many families the server serves -- including an unknown-code group.
    const examCategoryTabs = categoryGroups.map((group) => group.kind.code)
    if (examCategoryTabs.length === 0) return
    const currentIndex = examCategoryTabs.indexOf(currentTab)
    let nextIndex = currentIndex
    if (event.key === 'ArrowRight') nextIndex = (currentIndex + 1) % examCategoryTabs.length
    else if (event.key === 'ArrowLeft') nextIndex = (currentIndex - 1 + examCategoryTabs.length) % examCategoryTabs.length
    else if (event.key === 'Home') nextIndex = 0
    else if (event.key === 'End') nextIndex = examCategoryTabs.length - 1
    else return

    event.preventDefault()
    const nextTab = examCategoryTabs[nextIndex]
    changeExamCategoryTab(nextTab)
    requestAnimationFrame(() => document.getElementById(`exam-tab-${nextTab}`)?.focus())
  }

  // Single-question view: currentIndex is a page index into adaptiveQuestion
  // (a GROUP question and all its children share one page). Dwell time is
  // tracked in refs, not state, so accumulating it on every render/tick
  // doesn't trigger re-renders -- it's only read when leaving a page.
  const [currentIndex, setCurrentIndex] = useState(0)
  const questionNumberListRef = useRef<HTMLDivElement>(null)
  const questionNumberRefs = useRef<Array<HTMLButtonElement | null>>([])
  const mobileQuestionTriggerRef = useRef<HTMLButtonElement>(null)
  const mobileQuestionNumberRefs = useRef<Array<HTMLButtonElement | null>>([])
  const pageEnteredAtRef = useRef<number>(Date.now())
  const pageTimeMsRef = useRef<Map<number, number>>(new Map())
  const submittingRef = useRef(false)

  useEffect(() => {
    try {
      const savedDraft = sessionStorage.getItem(ADAPTIVE_DRAFT_KEY)
      if (savedDraft) {
        const draft = JSON.parse(savedDraft) as Partial<AdaptivePracticeDraft>
        if (Array.isArray(draft.questions) && draft.questions.length > 0) {
          setSelectedCategoryId(typeof draft.selectedCategoryId === 'string' ? draft.selectedCategoryId : '')
          // Stored as-is and checked at render time by resolveActiveKind.
          // Validating here would mean the draft could not be restored until
          // GET /api/category/kind had answered.
          setActiveExamCategoryTab(
            typeof draft.activeExamCategoryTab === 'string' ? draft.activeExamCategoryTab : ''
          )
          setSelectedSubjectId(typeof draft.selectedSubjectId === 'string' ? draft.selectedSubjectId : '')
          setSelectedExamIds(Array.isArray(draft.selectedExamIds) ? draft.selectedExamIds : [])
          setSelectedConceptIds(Array.isArray(draft.selectedConceptIds) ? draft.selectedConceptIds : [])
          setSelectedTagIds(Array.isArray(draft.selectedTagIds) ? draft.selectedTagIds : [])
          setSelectedFilterOptionByDim(draft.selectedFilterOptionByDim && typeof draft.selectedFilterOptionByDim === 'object'
            ? draft.selectedFilterOptionByDim
            : {})
          setNumQuestionsTarget(typeof draft.numQuestionsTarget === 'number' ? draft.numQuestionsTarget : 5)
          setAdaptiveQuestion(draft.questions)
          setResponseOffsets(Array.isArray(draft.responseOffsets) ? draft.responseOffsets : [])
          setRepliedAnswer(new Map(Array.isArray(draft.repliedAnswer) ? draft.repliedAnswer : []))
          setReplyResponse(Array.isArray(draft.replyResponse) ? draft.replyResponse : null)
          setCurrentIndex(Math.min(
            Math.max(Number.isInteger(draft.currentIndex) ? draft.currentIndex! : 0, 0),
            draft.questions.length - 1,
          ))
          pageTimeMsRef.current = new Map(Array.isArray(draft.pageTimeMs) ? draft.pageTimeMs : [])
          pageEnteredAtRef.current = Date.now()
        } else {
          sessionStorage.removeItem(ADAPTIVE_DRAFT_KEY)
        }
      }
    } catch (error) {
      console.error('Failed to restore adaptive practice draft', error)
      sessionStorage.removeItem(ADAPTIVE_DRAFT_KEY)
    } finally {
      setDraftReady(true)
    }
  }, [])

  useEffect(() => {
    if (!draftReady) return
    if (adaptiveQuestion.length === 0) {
      sessionStorage.removeItem(ADAPTIVE_DRAFT_KEY)
      return
    }

    const draft: AdaptivePracticeDraft = {
      selectedCategoryId,
      activeExamCategoryTab,
      selectedSubjectId,
      selectedExamIds,
      selectedConceptIds,
      selectedTagIds,
      selectedFilterOptionByDim,
      numQuestionsTarget,
      questions: adaptiveQuestion,
      responseOffsets,
      repliedAnswer: Array.from(repliedAnswer.entries()),
      replyResponse,
      currentIndex,
      pageTimeMs: Array.from(pageTimeMsRef.current.entries()),
    }
    try {
      sessionStorage.setItem(ADAPTIVE_DRAFT_KEY, JSON.stringify(draft))
    } catch (error) {
      console.error('Failed to save adaptive practice draft', error)
    }
  }, [
    activeExamCategoryTab,
    adaptiveQuestion,
    currentIndex,
    draftReady,
    numQuestionsTarget,
    repliedAnswer,
    replyResponse,
    responseOffsets,
    selectedCategoryId,
    selectedConceptIds,
    selectedExamIds,
    selectedFilterOptionByDim,
    selectedSubjectId,
    selectedTagIds,
  ])

  useEffect(() => {
    onPracticeStateChange?.(loading || adaptiveQuestion.length > 0)
  }, [adaptiveQuestion.length, loading, onPracticeStateChange])

  const flushCurrentPageTime = () => {
    const now = Date.now()
    const elapsed = now - pageEnteredAtRef.current
    pageTimeMsRef.current.set(currentIndex, (pageTimeMsRef.current.get(currentIndex) ?? 0) + elapsed)
    pageEnteredAtRef.current = now
  }

  const goTo = (idx: number) => {
    if (idx < 0 || idx >= adaptiveQuestion.length || idx === currentIndex) return
    flushCurrentPageTime()
    setCurrentIndex(idx)
  }

  const currentQuestion = adaptiveQuestion[currentIndex]
  const currentOffset = responseOffsets[currentIndex] ?? 0

  // The card header prints what the 題組 tests as a whole; each
  // sub-question prints its own below. Without the subtraction every
  // per-child concept would appear twice, because the parent row carries
  // the union of its own and all of its children's -- see
  // lib/questionConcept.ts.
  const headerConcepts = currentQuestion
    ? groupLevelConcepts(currentQuestion.concept, currentQuestion.children)
    : []

  const questionProgress = useMemo<QuestionProgressState[]>(() =>
    adaptiveQuestion.map((question, index) => {
      const offset = responseOffsets[index] ?? 0
      const answered = question.type === 'GROUP'
        ? question.children.every((child) => repliedAnswer.has(child.id))
        : repliedAnswer.has(question.id)
      const results = question.type === 'GROUP'
        ? question.children.map((_, childIndex) => replyResponse?.[offset + childIndex])
        : [replyResponse?.[offset]]
      const graded = !!replyResponse && results.every(Boolean)
      const result = graded ? combinedOutcome(results.map((response) => response?.score ?? 0)) : null

      return {
        answered,
        graded,
        result,
        label:
          result === 'correct'
            ? '答對'
            : result === 'partial'
              ? '部分答對'
              : result === 'wrong'
                ? '答錯'
                : answered
                  ? '已作答'
                  : '未作答',
      }
    }),
  [adaptiveQuestion, repliedAnswer, replyResponse, responseOffsets])

  const completedQuestionCount = useMemo(
    () => questionProgress.filter((question) => question.answered).length,
    [questionProgress],
  )

  const totalScore = useMemo(() => replyResponse?.reduce((sum, r) => sum + r.score, 0) ?? 0, [replyResponse])
  // 正確 counts full marks only, so the tally agrees with what lands in
  // 錯題本 (anything under 10). Partial answers get their own figure
  // instead of being folded into either side -- previously a 5/10
  // MULTIPLE was counted as 正確 while the backend filed it for review.
  const correctCount = useMemo(
    () => replyResponse?.filter((r) => scoreOutcome(r.score) === 'correct').length ?? 0,
    [replyResponse],
  )
  const partialCount = useMemo(
    () => replyResponse?.filter((r) => scoreOutcome(r.score) === 'partial').length ?? 0,
    [replyResponse],
  )
  const wrongCount = useMemo(
    () => replyResponse?.filter((r) => scoreOutcome(r.score) === 'wrong').length ?? 0,
    [replyResponse],
  )
  const totalAwardedPoints = useMemo(
    () => replyResponse?.reduce((sum, r) => sum + r.awardedPoints, 0) ?? 0,
    [replyResponse],
  )

  const showConceptGroupHeader = useMemo(
    () => conceptGroupList.some((cg) => cg.concepts.length > 1),
    [conceptGroupList],
  )

  const canSubmit = useMemo(() => {
    if (!adaptiveQuestion.length) return false
    return adaptiveQuestion.every((q) => {
      if (q.type === 'GROUP') return q.children.every((c) => repliedAnswer.has(c.id))
      return repliedAnswer.has(q.id)
    })
  }, [adaptiveQuestion, repliedAnswer])

  const firstUnansweredIndex = useMemo(
    () => adaptiveQuestion.findIndex((q) =>
      q.type === 'GROUP'
        ? !q.children.every((child) => repliedAnswer.has(child.id))
        : !repliedAnswer.has(q.id),
    ),
    [adaptiveQuestion, repliedAnswer],
  )

  useEffect(() => {
    const list = questionNumberListRef.current
    const current = questionNumberRefs.current[currentIndex]
    if (!list || !current) return
    const nextLeft = current.offsetLeft - (list.clientWidth - current.offsetWidth) / 2
    const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches
    list.scrollTo({ left: Math.max(0, nextLeft), behavior: reduceMotion ? 'auto' : 'smooth' })
  }, [currentIndex])

  useEffect(() => {
    const list = questionNumberListRef.current
    if (!list) return

    const updateEdges = () => {
      const maxScrollLeft = Math.max(0, list.scrollWidth - list.clientWidth)
      setQuestionNumberEdges({
        left: list.scrollLeft > 2,
        right: list.scrollLeft < maxScrollLeft - 2,
      })
    }
    const resizeObserver = new ResizeObserver(updateEdges)
    list.addEventListener('scroll', updateEdges, { passive: true })
    resizeObserver.observe(list)
    updateEdges()

    return () => {
      list.removeEventListener('scroll', updateEdges)
      resizeObserver.disconnect()
    }
  }, [adaptiveQuestion.length])

  useEffect(() => {
    if (!mobileQuestionPanelOpen) return

    const body = document.body
    const scrollY = window.scrollY
    const previous = {
      position: body.style.position,
      top: body.style.top,
      width: body.style.width,
      overflow: body.style.overflow,
    }
    body.style.position = 'fixed'
    body.style.top = `-${scrollY}px`
    body.style.width = '100%'
    body.style.overflow = 'hidden'

    const focusFrame = requestAnimationFrame(() => {
      mobileQuestionNumberRefs.current[currentIndex]?.focus()
    })
    const desktopQuery = window.matchMedia('(min-width: 48rem)')
    const handleKeyDown = (event: globalThis.KeyboardEvent) => {
      if (event.key === 'Escape') {
        event.preventDefault()
        setMobileQuestionPanelOpen(false)
        return
      }
      if (event.key !== 'Tab') return

      const buttons = mobileQuestionNumberRefs.current.filter(
        (button): button is HTMLButtonElement => !!button && !button.disabled,
      )
      if (buttons.length === 0) return
      const first = buttons[0]
      const last = buttons[buttons.length - 1]
      if (event.shiftKey && document.activeElement === first) {
        event.preventDefault()
        last.focus()
      } else if (!event.shiftKey && document.activeElement === last) {
        event.preventDefault()
        first.focus()
      }
    }
    const handleDesktopChange = () => {
      if (desktopQuery.matches) setMobileQuestionPanelOpen(false)
    }
    document.addEventListener('keydown', handleKeyDown)
    desktopQuery.addEventListener('change', handleDesktopChange)

    return () => {
      cancelAnimationFrame(focusFrame)
      document.removeEventListener('keydown', handleKeyDown)
      desktopQuery.removeEventListener('change', handleDesktopChange)
      body.style.position = previous.position
      body.style.top = previous.top
      body.style.width = previous.width
      body.style.overflow = previous.overflow
      window.scrollTo(0, scrollY)
      requestAnimationFrame(() => mobileQuestionTriggerRef.current?.focus())
    }
  }, [currentIndex, mobileQuestionPanelOpen])

  useEffect(() => {
    apiFetch<Paginate<CategoryOption>>('category', { limit: ALL_ITEMS_LIMIT })
      .then((res) => setCategoryList(res.data))
      .catch(console.error)
  }, [])

  // The exam families, and the order to lay them out in. Unpaginated -- it is
  // a handful of entries served from a backend constant. A failure here
  // leaves kindList empty, and groupCategoriesByKind then falls back to one
  // group per kind found in the data, so the page still lists every category
  // rather than going blank.
  useEffect(() => {
    apiFetch<GetCategoryKindsResponse>('category/kind')
      .then((res) => setKindList(res.data))
      .catch(console.error)
  }, [])

  useEffect(() => {
    if (!selectedCategoryId) return
    if (adaptiveQuestion.length === 0) {
      setSelectedSubjectId('')
      setSelectedFilterOptionByDim({})
      setSelectedExamIds([])
      setSelectedConceptIds([])
      setSelectedTagIds([])
    }

    apiFetch<GetCategorySubjectsResponse>(
      `category/${selectedCategoryId}/subject`,
    )
      .then(({ subjects, filterDimensions }) => {
        setSubjectList(subjects)
        setFilterDimensions(filterDimensions)
      })
      .catch(console.error)
  }, [selectedCategoryId])

  const { filteredSubjectList, visibleOptionsByDim } = useMemo(() => {
    const sortedDims = [...filterDimensions].sort((a, b) => a.sortOrder - b.sortOrder)
    const visibleOptionsByDim: Record<number, CategoryFilterDimension['options']> = {}

    // cascade display: track which parentIds are valid for the next dimension
    let validParentIds: Set<number | null> = new Set([null])
    for (const dim of sortedDims) {
      visibleOptionsByDim[dim.id] = dim.options.filter((o) => validParentIds.has(o.parentId))
      const selectedOptId = selectedFilterOptionByDim[dim.id]
      validParentIds = selectedOptId !== undefined
        ? new Set([selectedOptId])
        : new Set(visibleOptionsByDim[dim.id].map((o) => o.id))
    }

    // filter subjects: intersect selected options' subjectIds across all dims
    let currentIds = new Set(subjectList.map((s) => s.id))
    for (const dim of sortedDims) {
      const selectedOptId = selectedFilterOptionByDim[dim.id]
      if (selectedOptId !== undefined) {
        const opt = dim.options.find((o) => o.id === selectedOptId)
        if (opt) currentIds = new Set(opt.subjectIds.filter((id) => currentIds.has(id)))
      }
    }

    return { filteredSubjectList: subjectList.filter((s) => currentIds.has(s.id)), visibleOptionsByDim }
  }, [subjectList, filterDimensions, selectedFilterOptionByDim])

  useEffect(() => {
    if (!selectedSubjectId) return
    if (adaptiveQuestion.length === 0) {
      setSelectedExamIds([])
      setSelectedConceptIds([])
      setSelectedTagIds([])
    }
    apiFetch<SubjectDetail>(`subject/${selectedSubjectId}`)
      .then((detail) => {
        setExamList(detail.exams)
        setConceptGroupList(detail.conceptGroups)
        setTagList(detail.tags)
      })
      .catch(console.error)
  }, [selectedSubjectId])

  const prevSubjectIdForCountRef = useRef(selectedSubjectId)

  useEffect(() => {
    const subjectJustChanged = prevSubjectIdForCountRef.current !== selectedSubjectId
    prevSubjectIdForCountRef.current = selectedSubjectId
    if (!selectedSubjectId) return
    // when the subject changes, the effect above resets the filter arrays right after this
    // render, which will re-trigger this effect with the cleared filters — skip this pass to
    // avoid firing the request twice (once with the previous subject's stale filters)
    if (subjectJustChanged) return
    setQuestionCount(-1)
    apiFetch<GetQuestionCountResponse>('question/count', {
      subjectId: selectedSubjectId,
      examIds: selectedExamIds.length ? selectedExamIds.join(',') : undefined,
      conceptIds: selectedConceptIds.length ? selectedConceptIds.join(',') : undefined,
      tagIds: selectedTagIds.length ? selectedTagIds.join(',') : undefined,
    })
      .then((res) => setQuestionCount(res.total))
      .catch(console.error)
  }, [selectedSubjectId, selectedExamIds, selectedConceptIds, selectedTagIds])

  /**
   * Whether this user may practise at all.
   *
   * Three states: `true` to carry on, `false` to answer 開始作答 with the
   * invite dialog, `null` while POST /user/sync is still in flight --
   * which is not "not invited", so nothing below may treat it as a
   * refusal.
   *
   * **Nothing on this page is hidden or disabled on a `false`.** The
   * whole settings UI renders as it does for anyone, and the dialog
   * appears only when the user actually asks for questions -- decided
   * 2026-12-04, replacing a notice card that took the page over on
   * arrival. The reason: everything up to 開始作答 (browsing categories,
   * subjects, filters, the 共有 N 題 count) is free to use and worth
   * seeing, and a page that refuses before being asked for anything
   * reads as broken rather than as invite-only.
   *
   * Presentation only. The gate is GET /api/question/adaptive and POST
   * /api/reply answering 403 BETA_ACCESS_REQUIRED, which is also what
   * the two catch blocks below fall back on -- so an admin revoking an
   * invite mid-session stops the next request rather than being
   * enforced by this flag alone.
   */
  const practiceAccess = resolvePracticeAccess(me)

  const fetchAdaptive = async () => {
    if (!selectedSubjectId) return
    // Drawing questions is the gated action, so this is where the
    // dialog belongs. Returning before the request is what makes this
    // the normal path rather than an error path: a user off the list
    // never sees a failed fetch, just the invitation.
    if (practiceAccess === false) {
      setShowBetaGate(true)
      return
    }
    setAdaptiveQuestion([])
    setReplyResponse(null)
    setResponseOffsets([])
    setRepliedAnswer(new Map())
    setCurrentIndex(0)
    pageTimeMsRef.current = new Map()
    pageEnteredAtRef.current = Date.now()
    setLoading(true)
    try {
      const results = await apiFetch<GetQuestionAdaptiveResponse>('question/adaptive', {
        subjectId: selectedSubjectId,
        examIds: selectedExamIds.length ? selectedExamIds.join(',') : undefined,
        conceptIds: selectedConceptIds.length ? selectedConceptIds.join(',') : undefined,
        tagIds: selectedTagIds.length ? selectedTagIds.join(',') : undefined,
        count: String(numQuestionsTarget),
      })
      setAdaptiveQuestion(results)
    } catch (e) {
      // The authoritative refusal, as opposed to practiceAccess above:
      // reached when an invite was revoked mid-session, or when the
      // webapp build has NEXT_PUBLIC_BETA_MODE off while the API has
      // BETA_MODE on.
      if (e instanceof ApiError && e.code === 'BETA_ACCESS_REQUIRED') setShowBetaGate(true)
      console.error(e)
    } finally {
      setLoading(false)
    }
  }

  const onSubmit = async () => {
    if (!canSubmit || submittingRef.current) return
    submittingRef.current = true
    flushCurrentPageTime()
    setLoading(true)
    try {
      const payload: PostReplyRequest = []
      const offsets: number[] = []
      adaptiveQuestion.forEach((q, qi) => {
        offsets.push(payload.length)
        const pageMs = pageTimeMsRef.current.get(qi) ?? 0
        if (q.type === 'GROUP') {
          const childMs = Math.round(pageMs / q.children.length)
          for (const child of q.children) {
            payload.push({ questionId: child.id, repliedAnswer: repliedAnswer.get(child.id) ?? '', durationMs: childMs })
          }
        } else {
          payload.push({ questionId: q.id, repliedAnswer: repliedAnswer.get(q.id) ?? '', durationMs: pageMs })
        }
      })
      const res = await apiPost<PostReplyResponse, PostReplyRequest>('reply', payload)
      setReplyResponse(res)
      setResponseOffsets(offsets)
      setShowResultModal(true)
    } catch (e) {
      if (e instanceof ApiError && e.code === 'BETA_ACCESS_REQUIRED') setShowBetaGate(true)
      console.error(e)
    } finally {
      submittingRef.current = false
      setLoading(false)
    }
  }

  useEffect(() => {
    if (!selectedSubjectId || adaptiveQuestion.length > 0) return
    if (!filteredSubjectList.some((s) => String(s.id) === selectedSubjectId))
      setSelectedSubjectId('')
  }, [adaptiveQuestion.length, filteredSubjectList, selectedSubjectId])

  useEffect(() => {
    setSelectedFilterOptionByDim((prev) => {
      const next = { ...prev }
      let changed = false
      for (const [dimId, optId] of Object.entries(prev)) {
        const visible = visibleOptionsByDim[Number(dimId)]
        if (visible && !visible.some((o) => o.id === optId)) {
          delete next[Number(dimId)]
          changed = true
        }
      }
      return changed ? next : prev
    })
  }, [visibleOptionsByDim])

  const onReset = () => {
    sessionStorage.removeItem(ADAPTIVE_DRAFT_KEY)
    setAdaptiveQuestion([])
    setReplyResponse(null)
    setResponseOffsets([])
    setRepliedAnswer(new Map())
    setCurrentIndex(0)
    setMobileQuestionPanelOpen(false)
    pageTimeMsRef.current = new Map()
    pageEnteredAtRef.current = Date.now()
    setSelectedFilterOptionByDim({})
    setSelectedExamIds([])
    setSelectedConceptIds([])
    setSelectedTagIds([])
  }

  const filtersLocked = adaptiveQuestion.length > 0
  const isLastQuestion = currentIndex === adaptiveQuestion.length - 1

  const handlePrimaryAction = () => {
    if (loading) return
    if (replyResponse) {
      goTo(currentIndex + 1)
      return
    }
    if (canSubmit) {
      void onSubmit()
      return
    }
    if (!isLastQuestion) {
      goTo(currentIndex + 1)
      return
    }
    if (firstUnansweredIndex >= 0) goTo(firstUnansweredIndex)
  }

  const primaryActionLabel = replyResponse
    ? '下一題'
    : canSubmit
      ? '確認送出'
      : isLastQuestion
        ? '前往未答題'
        : '下一題'
  const mobilePrimaryActionLabel = primaryActionLabel === '前往未答題' ? '未答題' : primaryActionLabel
  const isSubmitAction = !replyResponse && canSubmit

  return (
    <div className={adaptiveQuestion.length > 0 ? styles.practiceActive : undefined}>
      {adaptiveQuestion.length === 0 && !loading && (
        <header className={styles.pageHeader}>
          <h1 className={styles.pageTitle}>智慧練習</h1>
          <p className={styles.pageSubtitle}>制定今天的學習計畫，我們幫你挑出最適合的練習題目。</p>
        </header>
      )}

      {adaptiveQuestion.length === 0 && !loading && <div className={styles.settings}>
        <section className={styles.section}>
          <div className={styles.sectionHeading}>
            <Goal size={20} strokeWidth={2.5} className={styles.sectionIcon} />
            <h2>考試類別</h2>
          </div>
          <div className={`${styles.examGrid} ${filtersLocked ? styles.locked : ''}`}>
            {categoryGroups.map((group) => (
              <div key={group.kind.code} className={`${styles.card} ${styles.examCard}`}>
                <h3 className={styles.examCardTitle}>{group.kind.name}</h3>
                {renderCategoryOptions(group.categories)}
              </div>
            ))}
          </div>
          <div className={`${styles.card} ${styles.examTabbedCard} ${filtersLocked ? styles.locked : ''}`}>
            <div className={styles.examTabs} role="tablist" aria-label="考試類別">
              {categoryGroups.map((group) => (
                <button
                  key={group.kind.code}
                  type="button"
                  role="tab"
                  id={`exam-tab-${group.kind.code}`}
                  aria-selected={activeKind === group.kind.code}
                  aria-controls={`exam-panel-${group.kind.code}`}
                  tabIndex={activeKind === group.kind.code ? 0 : -1}
                  className={styles.examTab}
                  onClick={() => changeExamCategoryTab(group.kind.code)}
                  onKeyDown={(event) => handleExamCategoryTabKeyDown(event, group.kind.code)}
                >
                  {group.kind.name}
                </button>
              ))}
            </div>

            {categoryGroups
              .filter((group) => activeKind === group.kind.code)
              .map((group) => (
                <div
                  key={group.kind.code}
                  id={`exam-panel-${group.kind.code}`}
                  role="tabpanel"
                  aria-labelledby={`exam-tab-${group.kind.code}`}
                  className={styles.examTabPanel}
                >
                  {renderCategoryOptions(group.categories)}
                </div>
              ))}
          </div>
        </section>

        {selectedCategoryId && filterDimensions.length > 0 && (
          <section className={styles.section}>
            <div className={styles.sectionHeading}>
              <Brain size={20} strokeWidth={2.5} className={styles.sectionIcon} />
              <h2>篩選條件</h2>
            </div>
            <div className={`${styles.card} ${styles.filterCard} ${filtersLocked ? styles.locked : ''}`}>
              {filterDimensions.map((dim) => (
                <div key={dim.id} className={styles.filterGroup}>
                  <span className={styles.filterLabel}>{dim.name}</span>
                  <div className={styles.optionWrap}>
                    {(visibleOptionsByDim[dim.id] ?? dim.options).map((opt) => {
                      const checked = selectedFilterOptionByDim[dim.id] === opt.id
                      return (
                        <button
                          key={opt.id}
                          onClick={() =>
                            setSelectedFilterOptionByDim((prev) =>
                              checked
                                ? (({ [dim.id]: _, ...rest }) => rest)(prev)
                                : { ...prev, [dim.id]: opt.id },
                            )
                          }
                          aria-pressed={checked}
                          className={`${styles.option} ${styles.categoryTone} ${checked ? styles.selected : ''}`}
                        >
                          {opt.name}
                        </button>
                      )
                    })}
                  </div>
                </div>
              ))}
            </div>
          </section>
        )}

        {selectedCategoryId && filteredSubjectList.length > 0 && (
          <section className={styles.section}>
            <div className={styles.sectionHeading}>
              <BookOpenText size={20} strokeWidth={2.5} className={styles.sectionIcon} />
              <h2>選擇科目</h2>
            </div>
            <div className={`${styles.card} ${styles.filterGroup} ${filtersLocked ? styles.locked : ''}`}>
              <div className={styles.optionWrap}>
                {filteredSubjectList.map((s) => (
                  <button
                    key={s.id}
                    onClick={() => setSelectedSubjectId(String(s.id))}
                    aria-pressed={selectedSubjectId === String(s.id)}
                    className={`${styles.option} ${styles.subjectTone} ${selectedSubjectId === String(s.id) ? styles.selected : ''}`}
                  >
                    {s.name}
                  </button>
                ))}
              </div>
            </div>
          </section>
        )}

        {selectedSubjectId && (examList.length > 0 || conceptGroupList.length > 0 || tagList.length > 0) && (
          <section className={styles.section}>
            <div className="flex items-center gap-3">
              <div className={styles.sectionHeading}>
                <FunnelPlus size={20} strokeWidth={2.5} className={styles.sectionIcon} />
                <h2>進階篩選</h2>
              </div>
              {(selectedExamIds.length > 0 || selectedConceptIds.length > 0 || selectedTagIds.length > 0) && !filtersLocked && (
                <button
                  onClick={() => { setSelectedExamIds([]); setSelectedConceptIds([]); setSelectedTagIds([]) }}
                  className={`${styles.clearButton} flex items-center gap-1 rounded-lg px-2.5 py-1 text-sm transition`}
                >
                  <svg className="icon-sm" width="16" height="16" viewBox="0 0 14 14" fill="none" xmlns="http://www.w3.org/2000/svg">
                    <path d="M11 3L3 11M3 3L11 11" stroke="currentColor" strokeWidth="1.5" strokeLinecap="round"/>
                  </svg>
                  清空
                </button>
              )}
            </div>
            <div className={`${styles.card} ${styles.filterCard} ${filtersLocked ? styles.locked : ''}`}>

              {/* 選擇試卷 */}
              {examList.length > 0 && (
                <div className={styles.filterGroup}>
                  <span className={styles.filterLabel}>選擇試卷 <span className={styles.filterHint}>（可複選）</span></span>
                  <div className={styles.optionWrap}>
                    {examList.map((e) => {
                      const checked = selectedExamIds.includes(String(e.id))
                      return (
                        <button
                          key={e.id}
                          onClick={() =>
                            setSelectedExamIds((prev) =>
                              checked ? prev.filter((x) => x !== String(e.id)) : [...prev, String(e.id)],
                            )
                          }
                          aria-pressed={checked}
                          className={`${styles.option} ${styles.examTone} ${checked ? styles.selected : ''}`}
                        >
                          {e.name}
                        </button>
                      )
                    })}
                  </div>
                </div>
              )}

              {/* 分隔線 */}
              {examList.length > 0 && conceptGroupList.length > 0 && (
                <span aria-hidden="true" />
              )}

              {/* 選擇觀念 */}
              {conceptGroupList.length > 0 && (
                <div className={styles.filterGroup}>
                  <span className={styles.filterLabel}>選擇觀念 <span className={styles.filterHint}>（可複選）</span></span>
                  <div className={styles.conceptGroups}>
                    {showConceptGroupHeader
                      ? conceptGroupList.map((cg) => (
                          <div key={cg.name}>
                            <span className={styles.conceptTitle}>{cg.name}</span>
                            <div className={styles.optionWrap}>
                              {cg.concepts.map((c) => {
                                const checked = selectedConceptIds.includes(String(c.id))
                                return (
                                  <button
                                    key={c.id}
                                    onClick={() =>
                                      setSelectedConceptIds((prev) =>
                                        checked
                                          ? prev.filter((x) => x !== String(c.id))
                                          : [...prev, String(c.id)],
                                      )
                                    }
                                    aria-pressed={checked}
                                    className={`${styles.pillOption} ${styles.conceptTone} ${checked ? styles.selected : ''}`}
                                  >
                                    {c.name}
                                  </button>
                                )
                              })}
                            </div>
                          </div>
                        ))
                      : (
                          <div className={styles.optionWrap}>
                            {conceptGroupList.flatMap((cg) =>
                              cg.concepts.map((c) => {
                                const checked = selectedConceptIds.includes(String(c.id))
                                return (
                                  <button
                                    key={c.id}
                                    onClick={() =>
                                      setSelectedConceptIds((prev) =>
                                        checked
                                          ? prev.filter((x) => x !== String(c.id))
                                          : [...prev, String(c.id)],
                                      )
                                    }
                                    aria-pressed={checked}
                                    className={`${styles.pillOption} ${styles.conceptTone} ${checked ? styles.selected : ''}`}
                                  >
                                    {c.name}
                                  </button>
                                )
                              }),
                            )}
                          </div>
                        )}
                  </div>
                </div>
              )}

              {/* 分隔線 */}
              {(examList.length > 0 || conceptGroupList.length > 0) && tagList.length > 0 && (
                <span aria-hidden="true" />
              )}

              {/* 選擇標籤 */}
              {tagList.length > 0 && (
                <div className={styles.filterGroup}>
                  <span className={styles.filterLabel}>選擇標籤 <span className={styles.filterHint}>（可複選）</span></span>
                  <div className={styles.optionWrap}>
                    {tagList.map((t) => {
                      const checked = selectedTagIds.includes(String(t.id))
                      return (
                        <button
                          key={t.id}
                          onClick={() =>
                            setSelectedTagIds((prev) =>
                              checked ? prev.filter((x) => x !== String(t.id)) : [...prev, String(t.id)],
                            )
                          }
                          aria-pressed={checked}
                          className={`${styles.pillOption} ${styles.tagTone} ${checked ? styles.selected : ''}`}
                        >
                          {t.name}
                        </button>
                      )
                    })}
                  </div>
                </div>
              )}

            </div>
          </section>
        )}

        <section className={`${styles.card} ${styles.actionCard}`}>
          <div className={styles.countGroup}>
            <div className={styles.sectionHeading}>
              <NotebookPen size={20} strokeWidth={2.5} className={styles.sectionIcon} />
              <h2>練習題數</h2>
            </div>
            <div className={styles.segments}>
              {[1, 2, 5, 10].map((n) => (
                <button
                  key={n}
                  onClick={() => setNumQuestionsTarget(n)}
                  disabled={filtersLocked}
                  aria-pressed={numQuestionsTarget === n}
                  className={`${styles.segmentOption} ${numQuestionsTarget === n ? styles.selected : ''}`}
                >
                  {n}
                </button>
              ))}
            </div>
          </div>

          <div className={styles.startGroup}>
            {questionCount >= 0 && (
              <span className={styles.countText}>共有 {formatNumber(questionCount)} 題符合條件</span>
            )}
            <button
              onClick={fetchAdaptive}
              disabled={
                !selectedSubjectId ||
                filtersLocked ||
                questionCount <= 0 ||
                loading ||
                // `=== null`, deliberately not `!== true`: a user off
                // the closed-beta list must still be able to click,
                // because the click is what opens the invite dialog.
                // Only "not known yet" blocks, so the gap before POST
                // /user/sync answers cannot send a request whose answer
                // we would have to treat as an error.
                practiceAccess === null
              }
              className={styles.primaryButton}
            >
              {loading ? '選題中…' : (
                <span className="flex items-center gap-1.5">
                  開始作答
                  <svg width="16" height="16" viewBox="0 0 16 16" fill="none" xmlns="http://www.w3.org/2000/svg">
                    <path d="M3 8H13M13 8L9 4M13 8L9 12" stroke="currentColor" strokeWidth="1.5" strokeLinecap="round" strokeLinejoin="round"/>
                  </svg>
                </span>
              )}
            </button>
          </div>
        </section>
      </div>}

      {loading && adaptiveQuestion.length === 0 && (
        <div className="flex items-center justify-center py-20 text-sm text-black-500">選題中…</div>
      )}

      {adaptiveQuestion.length > 0 && currentQuestion && (
        <div className={styles.practiceQuestion}>
          {/* 導覽列：上一題／跳題／下一題 -- 可自由前後切換，不受作答狀態限制 */}
          <div
            className={`${styles.questionNav} ${mobileQuestionPanelOpen ? styles.questionNavPanelOpen : ''}`}
            role="navigation"
            aria-label="作答操作列"
          >
            {replyResponse ? (
              <button
                type="button"
                onClick={onReset}
                disabled={loading}
                className={`${styles.leaveButton} ${styles.resultFilterButton}`}
              >
                <span className={styles.resultActionFull}>重新篩選</span>
                <span className={styles.resultActionShort}>篩選</span>
              </button>
            ) : (
              <button
                type="button"
                onClick={() => setShowLeaveModal(true)}
                disabled={loading}
                className={styles.leaveButton}
              >
                <svg width="18" height="18" viewBox="0 0 20 20" fill="none" aria-hidden="true">
                  <path d="M15 5L5 15M5 5L15 15" stroke="currentColor" strokeWidth="2" strokeLinecap="round"/>
                </svg>
                <span>離開</span>
              </button>
            )}

            {replyResponse ? (
              <button
                type="button"
                onClick={fetchAdaptive}
                disabled={loading}
                className={styles.resultRepeatButton}
              >
                {loading ? '選題中…' : '再練一組'}
              </button>
            ) : (
              <div className={styles.completionSummary}>
                <span className={styles.completionLabel}>
                  完成度 <span className={styles.completionCount}>{completedQuestionCount}/{adaptiveQuestion.length}</span>
                </span>
                <div
                  className={styles.completionProgress}
                  role="progressbar"
                  aria-label={`完成度 ${completedQuestionCount}/${adaptiveQuestion.length}`}
                  aria-valuemin={0}
                  aria-valuemax={adaptiveQuestion.length}
                  aria-valuenow={completedQuestionCount}
                >
                  <span
                    className={styles.completionProgressFill}
                    style={{ width: `${adaptiveQuestion.length > 0 ? completedQuestionCount / adaptiveQuestion.length * 100 : 0}%` }}
                  />
                </div>
              </div>
            )}
            <button
              onClick={() => {
                setMobileQuestionPanelOpen(false)
                goTo(currentIndex - 1)
              }}
              disabled={currentIndex === 0 || loading}
              className={styles.navButton}
            >
              <svg width="16" height="16" viewBox="0 0 16 16" fill="none" xmlns="http://www.w3.org/2000/svg">
                <path d="M10 3L5 8L10 13" stroke="currentColor" strokeWidth="1.5" strokeLinecap="round" strokeLinejoin="round"/>
              </svg>
              <span className={styles.navDirectionLabel}>上一題</span>
            </button>

            <div className={styles.navCenter}>
              <div className={styles.desktopQuestionNavCenter}>
                <div
                  ref={questionNumberListRef}
                  className={`${styles.questionNumbers} ${questionNumberEdges.left ? styles.canScrollLeft : ''} ${questionNumberEdges.right ? styles.canScrollRight : ''}`}
                >
                <div className={styles.questionNumberTrack}>
                {adaptiveQuestion.map((q, i) => {
                  const progress = questionProgress[i]
                  return (
                    <button
                      key={q.id}
                      ref={(node) => { questionNumberRefs.current[i] = node }}
                      onClick={() => goTo(i)}
                      disabled={loading}
                      aria-current={i === currentIndex ? 'step' : undefined}
                      aria-label={`第 ${i + 1} 題，${progress.label}${i === currentIndex ? '，目前題目' : ''}`}
                      className={`${styles.questionNumber} ${questionNumberTone(progress)} ${i === currentIndex ? styles.questionNumberCurrent : ''}`}
                    >
                      {progress.graded ? (
                        <QuestionResultGlyph result={progress.result} />
                      ) : (
                        i + 1
                      )}
                    </button>
                  )
                })}
                </div>
                </div>
              </div>
              <button
                ref={mobileQuestionTriggerRef}
                type="button"
                className={styles.mobileQuestionTrigger}
                aria-expanded={mobileQuestionPanelOpen}
                aria-controls="mobile-question-panel"
                aria-label={`選擇題目，目前第 ${currentIndex + 1} 題，共 ${adaptiveQuestion.length} 題`}
                disabled={loading}
                onClick={() => setMobileQuestionPanelOpen((open) => !open)}
              >
                <span>{currentIndex + 1}/{adaptiveQuestion.length}</span>
                <svg
                  className={mobileQuestionPanelOpen ? styles.mobileQuestionTriggerIconOpen : undefined}
                  width="16"
                  height="16"
                  viewBox="0 0 16 16"
                  fill="none"
                  aria-hidden="true"
                >
                  <path d="M3 6L8 11L13 6" stroke="currentColor" strokeWidth="1.5" strokeLinecap="round" strokeLinejoin="round"/>
                </svg>
              </button>
            </div>

            <button
              onClick={() => {
                setMobileQuestionPanelOpen(false)
                handlePrimaryAction()
              }}
              disabled={loading || (!!replyResponse && isLastQuestion)}
              aria-label={primaryActionLabel}
              className={`${styles.primaryButton} ${styles.navPrimaryButton} ${!loading ? styles.compactDirectionButton : ''}`}
            >
              <span className={styles.primaryActionFull}>
                {loading && canSubmit ? '送出中…' : primaryActionLabel}
              </span>
              <span className={styles.primaryActionShort} aria-hidden="true">
                {loading && canSubmit ? '送出中…' : mobilePrimaryActionLabel}
              </span>
              {!loading && (
                <svg width="16" height="16" viewBox="0 0 16 16" fill="none" xmlns="http://www.w3.org/2000/svg">
                  {isSubmitAction ? (
                    <path d="M2.5 8L6.5 12L13.5 4" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"/>
                  ) : (
                    <path d="M6 3L11 8L6 13" stroke="currentColor" strokeWidth="1.5" strokeLinecap="round" strokeLinejoin="round"/>
                  )}
                </svg>
              )}
            </button>
          </div>

          {mobileQuestionPanelOpen && (
            <>
              <button
                type="button"
                className={styles.mobileQuestionPanelBackdrop}
                aria-label="關閉題號面板"
                onClick={() => setMobileQuestionPanelOpen(false)}
              />
              <div
                id="mobile-question-panel"
                className={styles.mobileQuestionPanel}
                role="dialog"
                aria-modal="true"
                aria-label="選擇題目"
              >
                <div className={styles.mobileQuestionPanelNumbers}>
                  {adaptiveQuestion.map((question, index) => {
                    const progress = questionProgress[index]
                    return (
                      <button
                        key={question.id}
                        ref={(node) => { mobileQuestionNumberRefs.current[index] = node }}
                        type="button"
                        onClick={() => {
                          goTo(index)
                          setMobileQuestionPanelOpen(false)
                        }}
                        disabled={loading}
                        aria-current={index === currentIndex ? 'step' : undefined}
                        aria-label={`第 ${index + 1} 題，${progress.label}${index === currentIndex ? '，目前題目' : ''}`}
                        className={`${styles.questionNumber} ${questionNumberTone(progress)} ${index === currentIndex ? styles.questionNumberCurrent : ''}`}
                      >
                        {progress.graded ? (
                          <QuestionResultGlyph result={progress.result} />
                        ) : (
                          index + 1
                        )}
                      </button>
                    )
                  })}
                </div>
              </div>
            </>
          )}

          {/*
            MathJaxArea, not the library's <MathJax dynamic>: this page
            replaces the question in place, and that component skips a
            render whose typeset would overlap the previous one instead of
            queueing it, which loses the formula on whichever question was
            swapped in during that window. See components/MathJaxArea.tsx.
          */}
          <MathJaxArea>
            <div className={styles.questionCard}>
              <div className={styles.questionMeta}>
                {/* 題號 + 難易度（同一行）*/}
                <div className="flex items-center justify-between gap-3 sm:hidden">
                  <span className={`${styles.questionIndex} shrink-0 font-bold`}>
                    <span className="text-spirit-heading">Q{currentIndex + 1}</span>
                    <span className="text-base"> / {adaptiveQuestion.length}</span>
                  </span>
                  <DifficultyStars value={currentQuestion.adjustedDifficulty} tone="forest" />
                </div>
                {/* 標籤（第二行，mobile only）*/}
                <div className="mt-1.5 flex flex-wrap gap-2 sm:hidden">
                  <Chip label={typeLabel[currentQuestion.type] ?? currentQuestion.type} color={tagColors.type} />
                  {currentQuestion.exam.map((e) => (
                    <Chip key={e.id} label={e.name} color={tagColors.exam} />
                  ))}
                  {headerConcepts.map((c) => (
                    <Chip
                      key={c.id}
                      label={c.conceptGroup.name === c.name ? c.name : c.conceptGroup.name + '-' + c.name}
                      color={tagColors.concept}
                    />
                  ))}
                  {currentQuestion.tag.map((t) => (
                    <Chip key={t.id} label={t.name} color={tagColors.tag} />
                  ))}
                </div>
                {/* Desktop：題號 + 標籤靠左，難易度靠右 */}
                <div className="hidden sm:flex sm:items-start sm:justify-between sm:gap-3">
                  <div className="flex flex-wrap items-center gap-2">
                    <span className={`${styles.questionIndex} shrink-0 font-bold`}>
                      <span className="text-spirit-heading">Q{currentIndex + 1}</span>
                      <span className="text-base"> / {numQuestionsTarget}</span>
                    </span>
                    <Chip label={typeLabel[currentQuestion.type] ?? currentQuestion.type} color={tagColors.type} />
                    {currentQuestion.exam.map((e) => (
                      <Chip key={e.id} label={e.name} color={tagColors.exam} />
                    ))}
                    {headerConcepts.map((c) => (
                      <Chip
                        key={c.id}
                        label={c.conceptGroup.name === c.name ? c.name : c.conceptGroup.name + '-' + c.name}
                        color={tagColors.concept}
                      />
                    ))}
                    {currentQuestion.tag.map((t) => (
                      <Chip key={t.id} label={t.name} color={tagColors.tag} />
                    ))}
                  </div>
                  <DifficultyStars value={currentQuestion.adjustedDifficulty} tone="forest" />
                </div>
              </div>

              <div className={styles.questionBody}>
                {currentQuestion.content && (
                  <div
                    dangerouslySetInnerHTML={{ __html: currentQuestion.content }}
                    className="prose max-w-none text-spirit-reading font-medium leading-relaxed text-black-800 [&>*:last-child]:mb-0"
                  />
                )}
                {currentQuestion.answer && (
                  <AnswerInput
                    question={currentQuestion}
                    answer={repliedAnswer.get(currentQuestion.id) ?? ''}
                    onAnswer={(val) =>
                      setRepliedAnswer((prev) => new Map(prev).set(currentQuestion.id, val))
                    }
                    disabled={!!replyResponse}
                    correctAnswer={replyResponse?.[currentOffset]?.correctAnswer}
                  />
                )}
              </div>

              {currentQuestion.type !== 'GROUP' && replyResponse?.[currentOffset] && (
                <ResultBox result={replyResponse[currentOffset]} question={currentQuestion} />
              )}

              {currentQuestion.type === 'GROUP' &&
                currentQuestion.children.map((child, i) => (
                  <Fragment key={child.id}>
                    <div className={`${styles.questionBody} border-t border-spirit-line`}>
                      {/*
                        The card header can only show the parent's type, which
                        is 題組 -- it says nothing about the sub-question in
                        front of you. Without this there is no way to tell a
                        single-choice sub-question from a multiple-choice one
                        until you have already answered it wrongly. Wrapped in
                        its own row because questionBody is a flex column, so
                        a bare chip would stretch the full width.

                        The concepts sit here too, for the same reason: the
                        header can only show the group's, so a four-concept
                        題組 used to print all four above every one of its
                        sub-questions, saying nothing about which belongs to
                        which. Empty for a 題組 authored before 2026-11-22,
                        whose concepts are all on the parent and so all in
                        the header.
                      */}
                      <div className="flex flex-wrap gap-2">
                        <Chip label={typeLabel[child.type] ?? child.type} color={tagColors.type} />
                        {child.concept.map((c) => (
                          <Chip
                            key={c.id}
                            label={
                              c.conceptGroup.name === c.name
                                ? c.name
                                : c.conceptGroup.name + '-' + c.name
                            }
                            color={tagColors.concept}
                          />
                        ))}
                      </div>
                      {child.content && (
                        <div
                          dangerouslySetInnerHTML={{ __html: child.content }}
                          className="prose prose-sm max-w-none"
                        />
                      )}
                      <AnswerInput
                        question={child}
                        answer={repliedAnswer.get(child.id) ?? ''}
                        onAnswer={(val) =>
                          setRepliedAnswer((prev) => new Map(prev).set(child.id, val))
                        }
                        disabled={!!replyResponse}
                        correctAnswer={replyResponse?.[currentOffset + i]?.correctAnswer}
                      />
                    </div>
                    {replyResponse?.[currentOffset + i] && (
                      <ResultBox result={replyResponse[currentOffset + i]} question={child} />
                    )}
                  </Fragment>
                ))}
            </div>
          </MathJaxArea>
        </div>
      )}

      {replyResponse && (
        <div className={styles.postActions}>
          <Button
            variant="secondary"
            onClick={fetchAdaptive}
            disabled={loading}
            loading={loading}
          >
            用相同條件再練一組
          </Button>
          <Button
            onClick={onReset}
          >
            重新篩選
          </Button>
        </div>
      )}

      {/* The only place this is said, since nothing else on the page
          changes for a user off the list -- so it is opened by 開始作答
          (and by a 403, below) rather than on arrival. Dismissible: they
          close it and go on using everything that is not gated. */}
      {showBetaGate && (
        <Modal title="封閉測試中" onClose={() => setShowBetaGate(false)}>
          <div className="flex flex-col items-center gap-6">
            <p className="w-full text-base font-normal text-black-700">
              智慧練習目前還在封閉測試，抽題與作答只開放給封測名單中的帳號。
              你的帳號還不在名單上，其他功能都可以照常使用。
            </p>
            {/* The announcement post is the primary action, not the
                contact form: what beta opens and how to ask to join is
                maintained there, so it can change without a webapp
                deploy (this dialog's text cannot -- the export inlines
                it). Threads is named beside it because it is the same
                person at the other end, for anyone who does not use
                Facebook, and the form stays as an inline link rather
                than disappearing -- it is still the channel /contact,
                /terms and /privacy point at. */}
            <p className="w-full text-sm text-black-500">
              封測的開放範圍與報名方式都寫在粉絲專頁的公告裡，看完照著上面的方式
              私訊粉絲專頁就可以報名。不方便用 Facebook 的話，也可以在 Threads 私訊{' '}
              <a
                className="underline"
                href={THREADS_URL}
                target="_blank"
                rel="noopener noreferrer"
              >
                @{THREADS_HANDLE}
              </a>
              ，或改用{' '}
              <a
                className="underline"
                href={SUPPORT_FORM_URL}
                target="_blank"
                rel="noopener noreferrer"
              >
                聯絡表單
              </a>
              （{SUPPORT_REPLY_WINDOW}內回覆）。
            </p>
            <div className="flex w-full flex-col gap-3 sm:flex-row">
              <a
                className="sp-button sp-button--primary sp-button--md flex-1"
                href={BETA_ANNOUNCEMENT_URL}
                target="_blank"
                rel="noopener noreferrer"
                onClick={() => setShowBetaGate(false)}
              >
                看封測公告
              </a>
              <Button
                variant="secondary"
                onClick={() => setShowBetaGate(false)}
                className="flex-1"
              >
                知道了
              </Button>
            </div>
          </div>
        </Modal>
      )}

      {showLeaveModal && (
        <Modal
          title="離開練習？"
          onClose={() => setShowLeaveModal(false)}
          className={styles.practiceModal}
        >
          <div className="flex flex-col items-center gap-6">
            <svg width="40" height="40" viewBox="0 0 40 40" fill="none" xmlns="http://www.w3.org/2000/svg" className="text-black-700" aria-hidden="true">
              <circle cx="20" cy="20" r="19" stroke="currentColor" strokeWidth="2"/>
              <line x1="20" y1="12" x2="20" y2="24" stroke="currentColor" strokeWidth="2.5" strokeLinecap="round"/>
              <circle cx="20" cy="29" r="1.5" fill="currentColor"/>
            </svg>
            <p className="w-full text-center text-base font-normal text-black-700">
              {replyResponse
                ? '確定要離開作答模式嗎？'
                : '確定要離開作答模式嗎？目前尚未送出的作答內容將不會儲存。'}
            </p>
            <div className="flex w-full gap-3">
              <Button
                variant="secondary"
                onClick={() => setShowLeaveModal(false)}
                className="flex-1"
              >
                繼續作答
              </Button>
              <Button
                onClick={() => { setShowLeaveModal(false); onReset() }}
                className="flex-1"
              >
                確認離開
              </Button>
            </div>
          </div>
        </Modal>
      )}

      {showResultModal && (
        <Modal
          title="練習結果"
          onClose={() => setShowResultModal(false)}
          className={styles.practiceModal}
        >
          <div className="flex flex-col items-center gap-6">
            <div className="w-full text-center">
              <p className="text-base font-normal text-black-700">此次練習一共獲得</p>
              <div className="mt-1 flex justify-center">
                <span className={`${styles.questionIndex} relative text-[64px] font-bold leading-tight`}>
                  {formatNumber(totalScore)}
                  <span className="absolute bottom-3 left-full ml-1 text-base font-normal text-black-700">分</span>
                </span>
              </div>
              <div className="mt-1 flex items-center justify-center gap-1 text-sm font-semibold text-amber-700">
                <Coins size={16} strokeWidth={2.5} />
                +{formatNumber(totalAwardedPoints)} 積分
              </div>
              <hr className="mt-2 border-spirit-line" />
            </div>
            <div className="flex w-full gap-4">
              <div className={`${styles.scoreCorrect} flex-1 rounded-lg px-4 py-3 text-center`}>
                <p className="text-2xl font-bold">{correctCount}</p>
                <p className="mt-1 text-sm font-semibold">正確</p>
              </div>
              {/* Only when there is one, so a set with no partial-credit
                  question keeps the two-tile layout it always had. */}
              {partialCount > 0 && (
                <div className={`${styles.scorePartial} flex-1 rounded-lg px-4 py-3 text-center`}>
                  <p className="text-2xl font-bold">{partialCount}</p>
                  <p className="mt-1 text-sm font-semibold">部分</p>
                </div>
              )}
              <div className={`${styles.scoreWrong} flex-1 rounded-lg px-4 py-3 text-center`}>
                <p className="text-2xl font-bold">{wrongCount}</p>
                <p className="mt-1 text-sm font-semibold">錯誤</p>
              </div>
            </div>
            <Button onClick={() => setShowResultModal(false)} className="w-full">
              好
            </Button>
          </div>
        </Modal>
      )}
    </div>
  )
}
