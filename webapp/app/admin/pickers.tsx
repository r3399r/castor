'use client'

/**
 * The 類別 → 科目 → 觀念群組 cascade the admin list pages pick with.
 *
 * Three pages narrow a dropdown this way: /admin/tag and
 * /admin/concept-group down to a 科目, /admin/concept one level further to
 * a 觀念群組. Each of them used to hold the whole catalogue in a single
 * dropdown, labelled `名稱 - 科目 - 類別` so that same-named rows could be
 * told apart -- a list that grew with the catalogue, and a label that
 * repeated the category on every option. The cascade replaces both.
 *
 * **Every level is required, not a filter.** With its parent unanswered a
 * dropdown has nothing to offer, so it is disabled and its empty option
 * says which of the three reasons applies. /admin/question's filter bar
 * calls the same endpoints the other way round -- optional filters over an
 * otherwise unnarrowed list -- which is why it is not built on this.
 */

import { useEffect, useMemo, useState } from 'react'
import { apiFetch } from '@/lib/api'
import { groupCategoriesByKind } from '@/lib/categoryKind'
import type {
  AdminSubject,
  Category,
  CategoryKind,
  GetCategoryKindsResponse,
  GetCategorySubjectsResponse,
  GetSubjectResponse,
  GetSubjectsResponse,
  Paginate,
  SubjectConceptGroup,
} from '@/types/api'

// High enough to fetch every category and subject in one page -- there's no
// realistic admin dataset near this size yet, and the backend caps it at
// MAX_LIMIT anyway.
const ALL_ITEMS_LIMIT = 1000

/** One dependent dropdown's options, and how it presents having none. */
export type CascadeLevel<T> = {
  options: T[]
  /** The empty option's label, which says why there is nothing to pick. */
  placeholder: string
  /** True while there is nothing to pick, whichever the reason. */
  disabled: boolean
}

/**
 * The three states a dependent level can be in, as one object.
 *
 * `loaded === null` covers both "the parent has no answer yet" and "its
 * children are still on the way", which `parentChosen` separates for the
 * message. A failed request must resolve to an empty array rather than back
 * to null, or the dropdown would claim its parent was unanswered.
 */
const cascadeLevel = <T,>(
  parentChosen: boolean,
  loaded: T[] | null,
  text: { noParent: string; empty: string; ready: string }
): CascadeLevel<T> => ({
  options: loaded ?? [],
  placeholder: !parentChosen
    ? text.noParent
    : loaded === null
      ? '-- 載入中… --'
      : loaded.length === 0
        ? text.empty
        : text.ready,
  disabled: (loaded ?? []).length === 0,
})

/**
 * The option lists the top of the cascade is drawn from, fetched once.
 *
 * `subjects` is the admin list rather than a category's own subjects,
 * because it carries the comma-separated `categories` summary the tables
 * print; `useSubjectPicker` narrows it by id. A failure in any of the three
 * leaves that list empty rather than blocking the page, whose table is
 * still usable.
 */
export function useCascadeCatalogue() {
  const [subjects, setSubjects] = useState<AdminSubject[]>([])
  const [categories, setCategories] = useState<Category[]>([])
  const [kinds, setKinds] = useState<CategoryKind[]>([])

  useEffect(() => {
    apiFetch<GetSubjectsResponse>('subject', { limit: ALL_ITEMS_LIMIT })
      .then((res) => setSubjects(res.data))
      .catch(() => {})
    apiFetch<Paginate<Category>>('category', { limit: ALL_ITEMS_LIMIT })
      .then((res) => setCategories(res.data))
      .catch(() => {})
    apiFetch<GetCategoryKindsResponse>('category/kind')
      .then((res) => setKinds(res.data))
      .catch(() => {})
  }, [])

  return { subjects, categories, kinds }
}

export type SubjectPicker = CascadeLevel<AdminSubject> & {
  categoryId: string
  setCategoryId: (value: string) => void
}

/**
 * 類別 → 科目.
 *
 * Keeps the subject *ids* the category holds and narrows the list the page
 * already has, instead of using the rows `GET /api/category/{id}/subject`
 * answers with: those are `{ id, name, sortOrder }` and carry no
 * `categories` summary.
 */
export function useSubjectPicker(allSubjects: AdminSubject[]): SubjectPicker {
  const [categoryId, setCategoryId] = useState('')
  const [subjectIds, setSubjectIds] = useState<Set<number> | null>(null)

  useEffect(() => {
    if (!categoryId) {
      setSubjectIds(null)
      return
    }
    // Guarded against a quick second pick: two requests in flight can land
    // out of order, and the loser would otherwise narrow the list to a
    // category that is no longer selected.
    let current = true
    apiFetch<GetCategorySubjectsResponse>(`category/${categoryId}/subject`)
      .then((res) => {
        if (current) setSubjectIds(new Set(res.subjects.map((s) => s.id)))
      })
      .catch(() => {
        if (current) setSubjectIds(new Set())
      })
    return () => {
      current = false
    }
  }, [categoryId])

  const subjects = useMemo(
    () =>
      subjectIds === null ? null : allSubjects.filter((s) => subjectIds.has(s.id)),
    [allSubjects, subjectIds]
  )

  return {
    categoryId,
    setCategoryId,
    ...cascadeLevel(categoryId !== '', subjects, {
      noParent: '-- 先選擇類別 --',
      empty: '-- 此類別無科目 --',
      ready: '-- 選擇科目 --',
    }),
  }
}

/**
 * 科目 → 觀念群組, from `GET /api/subject/{id}`.
 *
 * That read answers a subject's exams, tags and concept groups together;
 * only the groups are wanted here, and they arrive with their concepts
 * nested, which this does not look at. There is no endpoint for a subject's
 * concept groups alone, and `GET /api/concept-group` is the whole paginated
 * catalogue -- the list this exists to stop rendering.
 */
export function useConceptGroupPicker(
  subjectId: string
): CascadeLevel<SubjectConceptGroup> {
  const [groups, setGroups] = useState<SubjectConceptGroup[] | null>(null)

  useEffect(() => {
    if (!subjectId) {
      setGroups(null)
      return
    }
    let current = true
    apiFetch<GetSubjectResponse>(`subject/${subjectId}`)
      .then((res) => {
        if (current) setGroups(res.conceptGroups)
      })
      .catch(() => {
        if (current) setGroups([])
      })
    return () => {
      current = false
    }
  }, [subjectId])

  return cascadeLevel(subjectId !== '', groups, {
    noParent: '-- 先選擇科目 --',
    empty: '-- 此科目無觀念群組 --',
    ready: '-- 選擇觀念群組 --',
  })
}

/**
 * Where a dropdown of this cascade sits: a create form's row, or a cell of
 * the table. The two differ only in padding and width, and stating it as a
 * variant keeps the class string in one place for all three pages.
 */
export type PickerVariant = 'form' | 'cell'

const selectClass = (variant: PickerVariant, formWidth: string) =>
  [
    'rounded-md border border-brown-300 bg-white text-sm text-black-900',
    'outline-none transition focus:border-blue-700',
    'disabled:cursor-not-allowed disabled:bg-beige-100 disabled:text-black-300',
    variant === 'form' ? `px-3 py-2 ${formWidth}` : 'w-full px-2 py-1',
  ].join(' ')

/**
 * The 類別 dropdown: the one level with no parent.
 *
 * It picks nothing that gets saved -- a tag, a concept group and a concept
 * all hang further down the chain -- but it is required all the same,
 * because the dropdown beside it stays disabled until this one has an
 * answer. So its empty option is a prompt and not 「全部類別」.
 *
 * Categories are grouped under their exam family because `category.name` is
 * not unique: two families may each hold a 國文, and a flat list would show
 * that label twice with nothing to tell the two apart. The families, their
 * labels and their order all come from `GET /api/category/kind`; see
 * lib/categoryKind.ts on why no copy of them lives in the frontend, and on
 * what it does when that catalogue has not arrived.
 */
export function CategorySelect({
  value,
  onChange,
  kinds,
  categories,
  variant,
}: {
  value: string
  onChange: (value: string) => void
  kinds: CategoryKind[]
  categories: Category[]
  variant: PickerVariant
}) {
  return (
    <select
      value={value}
      onChange={(e) => onChange(e.target.value)}
      className={selectClass(variant, 'w-44')}
    >
      <option value="">-- 選擇類別 --</option>
      {groupCategoriesByKind(kinds, categories)
        // An empty family is a heading with nothing under it here, unlike
        // the practice page's cards where it reads as 尚未開放.
        .filter((group) => group.categories.length > 0)
        .map((group) => (
          <optgroup key={group.kind.code} label={group.kind.name}>
            {group.categories.map((category) => (
              <option key={category.id} value={category.id}>
                {category.name}
              </option>
            ))}
          </optgroup>
        ))}
    </select>
  )
}

/**
 * A dependent dropdown of the cascade: the 科目 one, or the 觀念群組 one.
 *
 * `pinnedLabel` names the value the form already holds when no parent has
 * narrowed to it, which is how a row opens for editing: a tag, a concept
 * group and a concept each store only their immediate parent, so there is
 * no 類別 to restore -- and for a concept, no 科目 either. The dropdown is
 * disabled until that parent is picked, and a disabled select does still
 * render its selected option, but only if it has one. Hence the pinned
 * option. It also covers a subject belonging to no category at all, which
 * `AdminSubject.categories` being nullable allows.
 */
export function CascadeSelect({
  level,
  value,
  onChange,
  pinnedLabel,
  variant,
}: {
  level: CascadeLevel<{ id: number; name: string }>
  value: string
  onChange: (value: string) => void
  pinnedLabel?: string
  variant: PickerVariant
}) {
  const pinned = value !== '' && !level.options.some((o) => String(o.id) === value)
  return (
    <select
      value={value}
      onChange={(e) => onChange(e.target.value)}
      disabled={level.disabled}
      className={selectClass(variant, 'w-56')}
    >
      <option value="">{level.placeholder}</option>
      {pinned && <option value={value}>{pinnedLabel ?? `#${value}`}</option>}
      {level.options.map((option) => (
        <option key={option.id} value={option.id}>
          {option.name}
        </option>
      ))}
    </select>
  )
}
