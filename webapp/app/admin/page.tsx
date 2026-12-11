import AuthGuard from '@/components/AuthGuard'
import { PageContainer, StandardPageLayout } from '@/components/layout'
import { PageHeader } from '@/components/ui'

const ADMIN_FUNCTIONS = [
  { label: '類別管理', description: '新增、編輯、刪除考試類別', href: '/admin/category' },
  { label: '科目管理', description: '新增、編輯、刪除科目、新增題目', href: '/admin/subject' },
  { label: '題目管理', description: '檢視、編輯、刪除題目', href: '/admin/question' },
  { label: '考試管理', description: '新增、編輯、刪除考試', href: '/admin/exam' },
  { label: '標籤管理', description: '新增、編輯、刪除標籤', href: '/admin/tag' },
  { label: '觀念群組管理', description: '新增、編輯、刪除觀念群組', href: '/admin/concept-group' },
  { label: '觀念管理', description: '新增、編輯、刪除觀念', href: '/admin/concept' },
  { label: '篩選維度管理', description: '新增、編輯、刪除篩選維度', href: '/admin/filter-dimension' },
  { label: '篩選選項管理', description: '新增、編輯、刪除篩選選項', href: '/admin/filter-option' },
  { label: '精靈圖鑑', description: '檢視所有精靈種類與各等級圖卡（唯讀）', href: '/admin/species' },
  { label: '公益組織管理', description: '新增、編輯、停用 LV5 捐款可選的公益組織', href: '/admin/charity-organization' },
  { label: '撥款管理', description: '建立撥款批次、上傳匯款證明、公開捐款紀錄', href: '/admin/donation-batch' },
  { label: '問題回報', description: '審閱使用者回報的題目問題，標記處理狀態', href: '/admin/question-report' },
  {
    label: '使用者管理',
    // The two per-user views are not entries of their own: each needs a
    // user id, so they are reached from a row in the list.
    description: '檢視使用者列表、個別使用者的學習分析與精靈養成狀態',
    href: '/admin/user',
  },
]

export default function AdminPage() {
  return (
    <StandardPageLayout>
      <PageContainer>
        <AuthGuard>
          <div className="pb-page-bottom">
              <PageHeader title="管理後台" />
              <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
                {ADMIN_FUNCTIONS.map((fn) => (
                  <a
                    key={fn.href}
                    href={fn.href}
                    className="rounded-lg border border-brown-300 bg-white/40 p-6 transition hover:border-blue-700 hover:bg-white"
                  >
                    <h2 className="text-base font-bold text-black-900">{fn.label}</h2>
                    <p className="mt-1 text-sm text-black-500">{fn.description}</p>
                  </a>
                ))}
              </div>
          </div>
        </AuthGuard>
      </PageContainer>
    </StandardPageLayout>
  )
}
