import { Suspense } from 'react'
import { AdminPageLayout } from '@/components/layout'
import { LoadingState } from '@/components/ui'
import AdminUserGuardianClient from './AdminUserGuardianClient'

export default function AdminUserGuardianPage() {
  return (
    <AdminPageLayout backHref="/admin/user" backLabel="← 返回使用者管理">
      {/* ?id= rather than a dynamic segment, and so a Suspense boundary --
          see the note on /admin/user/analysis. */}
      <Suspense fallback={<LoadingState />}>
        <AdminUserGuardianClient />
      </Suspense>
    </AdminPageLayout>
  )
}
