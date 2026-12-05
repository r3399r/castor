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
  useSubjectPicker,
} from '../pickers'

type ConceptGroupDto = {
  id: number
  name: string
  subjectId: number
  createdAt: string | null
}

type SortColumn = 'id' | 'name' | 'subject'

// The 科目 dropdown shows the bare subject name. It used to carry
// `科目 - 類別`, because one dropdown held every subject and subject names
// aren't unique; the 類別 dropdown beside it now answers that, and the
// suffix was repeating the category on every option. Two same-named
// subjects inside one category are still indistinguishable there -- the
// `categories` summary stays on the row, where the table's 類別 column
// prints it.

export default function ConceptGroupClient() {
  const [conceptGroups, setConceptGroups] = useState<ConceptGroupDto[] | null>(null)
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
  const [newSubjectId, setNewSubjectId] = useState('')
  const [creating, setCreating] = useState(false)
  const [createError, setCreateError] = useState<string | null>(null)

  const [editingId, setEditingId] = useState<number | null>(null)
  const [editName, setEditName] = useState('')
  const [editSubjectId, setEditSubjectId] = useState('')
  const [savingId, setSavingId] = useState<number | null>(null)
  const [editError, setEditError] = useState<string | null>(null)

  const [deletingId, setDeletingId] = useState<number | null>(null)

  const subjectById = useMemo(
    () => new Map(allSubjects.map((s) => [s.id, s])),
    [allSubjects]
  )

  // One per picker, because the two are independent: the create form keeps
  // its category while a row is edited, and only one row is ever being
  // edited.
  const createPicker = useSubjectPicker(allSubjects)
  const editPicker = useSubjectPicker(allSubjects)

  const load = async (
    targetPage: number,
    sort: SortColumn,
    order: SortDirection
  ) => {
    setLoading(true)
    setError(null)
    try {
      const res = await apiFetch<Paginate<ConceptGroupDto>>('concept-group', {
        limit: LIMIT,
        offset: (targetPage - 1) * LIMIT,
        sort,
        order,
      })
      setConceptGroups(res.data)
      setTotalPages(res.paginate.totalPages)
      setPage(targetPage)
    } catch {
      setError('無法載入觀念群組列表。')
    } finally {
      setLoading(false)
    }
  }

  useEffect(() => {
    load(1, sortColumn, sortDirection)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  const handleCreate = async (e: FormEvent) => {
    e.preventDefault()
    const name = newName.trim()
    if (!name || !newSubjectId) return

    setCreating(true)
    setCreateError(null)
    try {
      await apiPost<ConceptGroupDto>('concept-group', {
        name,
        subjectId: Number(newSubjectId),
      })
      setNewName('')
      setNewSubjectId('')
      await load(page, sortColumn, sortDirection)
    } catch {
      setCreateError('新增失敗，請確認名稱在該科目下未重複。')
    } finally {
      setCreating(false)
    }
  }

  const startEdit = (conceptGroup: ConceptGroupDto) => {
    setEditingId(conceptGroup.id)
    setEditName(conceptGroup.name)
    setEditSubjectId(String(conceptGroup.subjectId))
    setEditError(null)
    // Opens with no category, so the 科目 dropdown is disabled -- showing,
    // but not offering to change, the subject the row is already on. A
    // concept group stores no category of its own and the subject it points
    // at may sit in several, so there is no one category to restore here;
    // changing the subject means picking a 類別 first, exactly as creating
    // one does.
    editPicker.setCategoryId('')
  }

  const cancelEdit = () => {
    setEditingId(null)
    setEditName('')
    setEditSubjectId('')
    setEditError(null)
    editPicker.setCategoryId('')
  }

  const handleUpdate = async (id: number) => {
    const name = editName.trim()
    if (!name || !editSubjectId) return

    setSavingId(id)
    setEditError(null)
    try {
      await apiPut<ConceptGroupDto>(`concept-group/${id}`, {
        name,
        subjectId: Number(editSubjectId),
      })
      setEditingId(null)
      await load(page, sortColumn, sortDirection)
    } catch {
      setEditError('更新失敗，請確認名稱在該科目下未重複。')
    } finally {
      setSavingId(null)
    }
  }

  const handleDelete = async (id: number) => {
    if (!confirm('確定要刪除這個觀念群組嗎？')) return

    setDeletingId(id)
    try {
      await apiDelete(`concept-group/${id}`)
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

  if (loading && conceptGroups === null) {
    return <LoadingState />
  }

  if (error) {
    return <ErrorState>{error}</ErrorState>
  }

  return (
    <div className="pb-page-bottom">
      <PageHeader title="觀念群組管理" />

      <FormPanel
        onSubmit={handleCreate}
      >
        <input
          value={newName}
          onChange={(e) => setNewName(e.target.value)}
          placeholder="新增觀念群組名稱"
          className="flex-1 rounded-md border border-brown-300 bg-white px-3 py-2 text-sm text-black-900 outline-none focus:border-blue-700"
        />
        <CategorySelect
          value={createPicker.categoryId}
          onChange={(value) => {
            createPicker.setCategoryId(value)
            // The chosen subject may not be in the new category, and
            // whether it is cannot be known until the ids arrive -- so it
            // goes either way.
            setNewSubjectId('')
          }}
          kinds={kindList}
          categories={categoryList}
          variant="form"
        />
        <CascadeSelect
          level={createPicker}
          value={newSubjectId}
          onChange={setNewSubjectId}
          variant="form"
        />
        <Button type="submit" disabled={creating || newName.trim() === '' || !newSubjectId} loading={creating} className="shrink-0">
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
              <SortableTh label="科目" column="subject" activeColumn={sortColumn} direction={sortDirection} onSort={handleSort} />
              <th className="px-4 py-3 text-right">操作</th>
            </tr>
          </thead>
          <tbody>
            {(conceptGroups ?? []).length === 0 && (
              <tr>
                <td colSpan={5} className="px-4 py-8 text-center text-black-300">
                  尚無觀念群組
                </td>
              </tr>
            )}
            {(conceptGroups ?? []).map((conceptGroup) => {
              const isEditing = editingId === conceptGroup.id
              return (
                <tr key={conceptGroup.id} className="border-b border-brown-300/30 last:border-0">
                  <td className="px-4 py-3 text-black-500">{conceptGroup.id}</td>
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
                      <span className="text-black-900">{conceptGroup.name}</span>
                    )}
                  </td>
                  <td className="px-4 py-3 text-black-500">
                    {isEditing ? (
                      // While the row is open this cell holds the
                      // narrowing dropdown instead of the subject's own
                      // categories, so the pair reads 類別 then 科目
                      // across the row. The categories of whichever
                      // subject ends up selected are back the moment the
                      // row closes -- and they are a different thing:
                      // a subject often belongs to more than one.
                      <CategorySelect
                        value={editPicker.categoryId}
                        onChange={(value) => {
                          editPicker.setCategoryId(value)
                          // The row's own subject may not be in the new
                          // category, and which way round cannot be known
                          // until the ids arrive.
                          setEditSubjectId('')
                        }}
                        kinds={kindList}
                        categories={categoryList}
                        variant="cell"
                      />
                    ) : (
                      subjectById.get(conceptGroup.subjectId)?.categories ?? '-'
                    )}
                  </td>
                  <td className="px-4 py-3 text-black-500">
                    {isEditing ? (
                      <CascadeSelect
                        level={editPicker}
                        value={editSubjectId}
                        onChange={setEditSubjectId}
                        pinnedLabel={subjectById.get(Number(editSubjectId))?.name}
                        variant="cell"
                      />
                    ) : (
                      subjectById.get(conceptGroup.subjectId)?.name ?? '-'
                    )}
                  </td>
                  <td className="px-4 py-3">
                    <div className="flex justify-end gap-2">
                      {isEditing ? (
                        <>
                          <button
                            onClick={() => handleUpdate(conceptGroup.id)}
                            disabled={
                              savingId === conceptGroup.id ||
                              editName.trim() === '' ||
                              !editSubjectId
                            }
                            className="rounded-md bg-blue-700 px-3 py-1.5 text-xs font-bold text-white transition hover:bg-spirit-forest disabled:opacity-50"
                          >
                            {savingId === conceptGroup.id ? '儲存中…' : '儲存'}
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
                            onClick={() => startEdit(conceptGroup)}
                            className="rounded-md border border-brown-300 px-3 py-1.5 text-xs text-black-700 transition hover:bg-beige-200"
                          >
                            編輯
                          </button>
                          <button
                            onClick={() => handleDelete(conceptGroup.id)}
                            disabled={deletingId === conceptGroup.id}
                            className="rounded-md border border-red-200 px-3 py-1.5 text-xs text-red-600 transition hover:bg-red-50 disabled:opacity-50"
                          >
                            {deletingId === conceptGroup.id ? '刪除中…' : '刪除'}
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
