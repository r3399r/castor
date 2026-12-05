'use client'

import { FormEvent, useEffect, useMemo, useState } from 'react'
import { apiDelete, apiFetch, apiPost, apiPut, LIMIT } from '@/lib/api'
import Pagination from '@/components/Pagination'
import { Button, ErrorState, FormPanel, LoadingState, PageHeader, TableFrame } from '@/components/ui'
import SortableTh, { type SortDirection } from '@/components/SortableTh'
import type { Paginate } from '@/types/api'
import {
  CascadeSelect,
  CategorySelect,
  useCascadeCatalogue,
  useConceptGroupPicker,
  useSubjectPicker,
} from '../pickers'

// High enough to fetch every concept group in one page -- there's no
// realistic admin dataset near this size yet. It is the table's display
// map, not a picker's option list: the 觀念群組 dropdown asks
// `GET /api/subject/{id}` for one subject's groups instead.
const ALL_ITEMS_LIMIT = 1000

type ConceptDto = {
  id: number
  name: string
  conceptGroupId: number
  // Counted elsewhere as questions get added -- read-only here, never
  // part of the create/edit form.
  numberOfQuestions: number
  createdAt: string | null
}

// The 觀念群組 dropdown shows the bare group name. It used to carry the
// whole `觀念群組 - 科目 - 類別` chain, because one dropdown held every
// group in the catalogue and none of the three names is unique on its own;
// the 類別 and 科目 dropdowns before it now answer that, and the suffix was
// repeating both on every option. This type is what the table's display map
// is built from, not what the dropdown picks over.
type ConceptGroupOption = { id: number; name: string; subjectId: number }

type SortColumn = 'id' | 'name' | 'conceptGroup' | 'numberOfQuestions'

export default function ConceptClient() {
  const [concepts, setConcepts] = useState<ConceptDto[] | null>(null)
  const [allConceptGroups, setAllConceptGroups] = useState<ConceptGroupOption[]>([])
  const {
    subjects: allSubjects,
    categories: categoryList,
    kinds: kindList,
  } = useCascadeCatalogue()
  const [page, setPage] = useState(1)
  const [totalPages, setTotalPages] = useState(1)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)

  const [sortColumn, setSortColumn] = useState<SortColumn>('id')
  const [sortDirection, setSortDirection] = useState<SortDirection>('asc')

  const [newName, setNewName] = useState('')
  // The 科目 of each cascade is picked but never sent: a concept belongs to
  // a 觀念群組, and the group is what carries the subject. It is here only
  // to narrow the group dropdown.
  const [newSubjectId, setNewSubjectId] = useState('')
  const [newConceptGroupId, setNewConceptGroupId] = useState('')
  const [creating, setCreating] = useState(false)
  const [createError, setCreateError] = useState<string | null>(null)

  const [editingId, setEditingId] = useState<number | null>(null)
  const [editName, setEditName] = useState('')
  const [editSubjectId, setEditSubjectId] = useState('')
  const [editConceptGroupId, setEditConceptGroupId] = useState('')
  const [savingId, setSavingId] = useState<number | null>(null)
  const [editError, setEditError] = useState<string | null>(null)

  const [deletingId, setDeletingId] = useState<number | null>(null)

  const subjectById = useMemo(
    () => new Map(allSubjects.map((s) => [s.id, s])),
    [allSubjects]
  )
  const conceptGroupById = useMemo(
    () => new Map(allConceptGroups.map((cg) => [cg.id, cg])),
    [allConceptGroups]
  )

  // Two cascades, 類別 → 科目 → 觀念群組, one per form: the create row keeps
  // its selection while a table row is edited, and only one row is ever
  // being edited.
  const createPicker = useSubjectPicker(allSubjects)
  const createGroups = useConceptGroupPicker(newSubjectId)
  const editPicker = useSubjectPicker(allSubjects)
  const editGroups = useConceptGroupPicker(editSubjectId)

  /** The subject a concept's group hangs under, for the table's columns. */
  const subjectOf = (conceptGroupId: number) => {
    const group = conceptGroupById.get(conceptGroupId)
    return group ? subjectById.get(group.subjectId) : undefined
  }

  const load = async (
    targetPage: number,
    sort: SortColumn,
    order: SortDirection
  ) => {
    setLoading(true)
    setError(null)
    try {
      const res = await apiFetch<Paginate<ConceptDto>>('concept', {
        limit: LIMIT,
        offset: (targetPage - 1) * LIMIT,
        sort,
        order,
      })
      setConcepts(res.data)
      setTotalPages(res.paginate.totalPages)
      setPage(targetPage)
    } catch {
      setError('無法載入觀念列表。')
    } finally {
      setLoading(false)
    }
  }

  useEffect(() => {
    load(1, sortColumn, sortDirection)
    apiFetch<Paginate<ConceptGroupOption>>('concept-group', { limit: ALL_ITEMS_LIMIT })
      .then((res) => setAllConceptGroups(res.data))
      .catch(() => {})
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  const handleCreate = async (e: FormEvent) => {
    e.preventDefault()
    const name = newName.trim()
    if (!name || !newConceptGroupId) return

    setCreating(true)
    setCreateError(null)
    try {
      await apiPost<ConceptDto>('concept', {
        name,
        conceptGroupId: Number(newConceptGroupId),
      })
      setNewName('')
      setNewConceptGroupId('')
      await load(page, sortColumn, sortDirection)
    } catch {
      setCreateError('新增失敗，請確認名稱在該觀念群組下未重複。')
    } finally {
      setCreating(false)
    }
  }

  const startEdit = (concept: ConceptDto) => {
    setEditingId(concept.id)
    setEditName(concept.name)
    setEditConceptGroupId(String(concept.conceptGroupId))
    setEditError(null)
    // Opens with neither 類別 nor 科目, so the 觀念群組 dropdown is disabled
    // -- showing, but not offering to change, the group the row is already
    // on. A concept stores only its group, and that group's subject sits in
    // any number of categories, so there is nothing here to restore;
    // changing the group means picking 類別 then 科目, exactly as creating
    // one does.
    editPicker.setCategoryId('')
    setEditSubjectId('')
  }

  const cancelEdit = () => {
    setEditingId(null)
    setEditName('')
    setEditConceptGroupId('')
    setEditError(null)
    editPicker.setCategoryId('')
    setEditSubjectId('')
  }

  const handleUpdate = async (id: number) => {
    const name = editName.trim()
    if (!name || !editConceptGroupId) return

    setSavingId(id)
    setEditError(null)
    try {
      await apiPut<ConceptDto>(`concept/${id}`, {
        name,
        conceptGroupId: Number(editConceptGroupId),
      })
      setEditingId(null)
      await load(page, sortColumn, sortDirection)
    } catch {
      setEditError('更新失敗，請確認名稱在該觀念群組下未重複。')
    } finally {
      setSavingId(null)
    }
  }

  const handleDelete = async (id: number) => {
    if (!confirm('確定要刪除這個觀念嗎？')) return

    setDeletingId(id)
    try {
      await apiDelete(`concept/${id}`)
      await load(page, sortColumn, sortDirection)
    } catch {
      alert('刪除失敗，請稍後再試。')
    } finally {
      setDeletingId(null)
    }
  }

  const handleSort = (column: SortColumn) => {
    const direction =
      column === sortColumn ? (sortDirection === 'asc' ? 'desc' : 'asc') : 'asc'
    setSortColumn(column)
    setSortDirection(direction)
    load(1, column, direction)
  }

  if (loading && concepts === null) {
    return <LoadingState />
  }

  if (error) {
    return <ErrorState>{error}</ErrorState>
  }

  return (
    <div className="pb-page-bottom">
      <PageHeader title="觀念管理" />

      {/* Four controls and a button, where the other admin forms have two:
          allowed to wrap rather than squeezing the name field to nothing on
          a narrower window. `.ui-form-panel` sets no flex-wrap of its own,
          so this adds rather than overrides. */}
      <FormPanel onSubmit={handleCreate} className="flex-wrap">
        <input
          value={newName}
          onChange={(e) => setNewName(e.target.value)}
          placeholder="新增觀念名稱"
          className="flex-1 rounded-md border border-brown-300 bg-white px-3 py-2 text-sm text-black-900 outline-none focus:border-blue-700"
        />
        <CategorySelect
          value={createPicker.categoryId}
          onChange={(value) => {
            createPicker.setCategoryId(value)
            // Both levels below go: the subject may not be in the new
            // category, and whether it is cannot be known until the ids
            // arrive.
            setNewSubjectId('')
            setNewConceptGroupId('')
          }}
          kinds={kindList}
          categories={categoryList}
          variant="form"
        />
        <CascadeSelect
          level={createPicker}
          value={newSubjectId}
          onChange={(value) => {
            setNewSubjectId(value)
            setNewConceptGroupId('')
          }}
          variant="form"
        />
        <CascadeSelect
          level={createGroups}
          value={newConceptGroupId}
          onChange={setNewConceptGroupId}
          variant="form"
        />
        <Button type="submit" disabled={creating || newName.trim() === '' || !newConceptGroupId} loading={creating} className="shrink-0">
          {creating ? '新增中…' : '新增'}
        </Button>
      </FormPanel>
      {createError && <p className="mb-4 text-sm text-red-600">{createError}</p>}

      <TableFrame className="mt-4">
        <table className="w-full text-left text-sm">
          <thead>
            <tr className="border-b border-brown-300/60 text-xs font-medium text-black-700">
              <SortableTh label="ID" column="id" activeColumn={sortColumn} direction={sortDirection} onSort={handleSort} />
              <SortableTh label="名稱" column="name" activeColumn={sortColumn} direction={sortDirection} onSort={handleSort} />
              <th className="px-4 py-3">類別</th>
              <th className="px-4 py-3">科目</th>
              <SortableTh label="觀念群組" column="conceptGroup" activeColumn={sortColumn} direction={sortDirection} onSort={handleSort} />
              <SortableTh label="題目數" column="numberOfQuestions" activeColumn={sortColumn} direction={sortDirection} onSort={handleSort} />
              <th className="px-4 py-3 text-right">操作</th>
            </tr>
          </thead>
          <tbody>
            {(concepts ?? []).length === 0 && (
              <tr>
                <td colSpan={7} className="px-4 py-8 text-center text-black-300">
                  尚無觀念
                </td>
              </tr>
            )}
            {(concepts ?? []).map((concept) => {
              const isEditing = editingId === concept.id
              return (
                <tr key={concept.id} className="border-b border-brown-300/30 last:border-0">
                  <td className="px-4 py-3 text-black-500">{concept.id}</td>
                  <td className="px-4 py-3">
                    {isEditing ? (
                      <>
                        <input
                          value={editName}
                          onChange={(e) => setEditName(e.target.value)}
                          className="w-full rounded-md border border-brown-300 bg-white px-2 py-1 text-sm outline-none focus:border-blue-700"
                          autoFocus
                        />
                        {editError && <p className="mt-1 text-xs text-red-600">{editError}</p>}
                      </>
                    ) : (
                      <span className="text-black-900">{concept.name}</span>
                    )}
                  </td>
                  <td className="px-4 py-3 text-black-500">
                    {isEditing ? (
                      // While the row is open the 類別 and 科目 cells hold
                      // the dropdowns that narrow the 觀念群組 one, so the
                      // chain reads left to right across the row. Closed,
                      // both show what the row's group actually hangs under
                      // -- which is where that information lives: a concept
                      // stores neither.
                      <CategorySelect
                        value={editPicker.categoryId}
                        onChange={(value) => {
                          editPicker.setCategoryId(value)
                          setEditSubjectId('')
                          setEditConceptGroupId('')
                        }}
                        kinds={kindList}
                        categories={categoryList}
                        variant="cell"
                      />
                    ) : (
                      subjectOf(concept.conceptGroupId)?.categories ?? '-'
                    )}
                  </td>
                  <td className="px-4 py-3 text-black-500">
                    {isEditing ? (
                      <CascadeSelect
                        level={editPicker}
                        value={editSubjectId}
                        onChange={(value) => {
                          setEditSubjectId(value)
                          setEditConceptGroupId('')
                        }}
                        variant="cell"
                      />
                    ) : (
                      subjectOf(concept.conceptGroupId)?.name ?? '-'
                    )}
                  </td>
                  <td className="px-4 py-3 text-black-500">
                    {isEditing ? (
                      <CascadeSelect
                        level={editGroups}
                        value={editConceptGroupId}
                        onChange={setEditConceptGroupId}
                        pinnedLabel={conceptGroupById.get(Number(editConceptGroupId))?.name}
                        variant="cell"
                      />
                    ) : (
                      conceptGroupById.get(concept.conceptGroupId)?.name ?? '-'
                    )}
                  </td>
                  <td className="px-4 py-3 text-black-500">{concept.numberOfQuestions}</td>
                  <td className="px-4 py-3">
                    <div className="flex justify-end gap-2">
                      {isEditing ? (
                        <>
                          <button
                            onClick={() => handleUpdate(concept.id)}
                            disabled={
                              savingId === concept.id ||
                              editName.trim() === '' ||
                              !editConceptGroupId
                            }
                            className="rounded-md bg-blue-700 px-3 py-1.5 text-xs font-bold text-white transition hover:bg-spirit-forest disabled:opacity-50"
                          >
                            {savingId === concept.id ? '儲存中…' : '儲存'}
                          </button>
                          <button
                            onClick={cancelEdit}
                            className="rounded-md border border-brown-300 px-3 py-1.5 text-xs text-black-700 transition hover:bg-beige-200"
                          >
                            取消
                          </button>
                        </>
                      ) : (
                        <>
                          <button
                            onClick={() => startEdit(concept)}
                            className="rounded-md border border-brown-300 px-3 py-1.5 text-xs text-black-700 transition hover:bg-beige-200"
                          >
                            編輯
                          </button>
                          <button
                            onClick={() => handleDelete(concept.id)}
                            disabled={deletingId === concept.id}
                            className="rounded-md border border-red-200 px-3 py-1.5 text-xs text-red-600 transition hover:bg-red-50 disabled:opacity-50"
                          >
                            {deletingId === concept.id ? '刪除中…' : '刪除'}
                          </button>
                        </>
                      )}
                    </div>
                  </td>
                </tr>
              )
            })}
          </tbody>
        </table>
      </TableFrame>

      <Pagination
        page={page}
        totalPages={totalPages}
        onChange={(p) => load(p, sortColumn, sortDirection)}
      />
    </div>
  )
}
