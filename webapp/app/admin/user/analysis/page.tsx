import { Suspense } from 'react'
import { AdminPageLayout } from '@/components/layout'
import { LoadingState } from '@/components/ui'
import AdminUserAnalysisClient from './AdminUserAnalysisClient'

export default function AdminUserAnalysisPage() {
  return (
    <AdminPageLayout backHref="/admin/user" backLabel="← 返回使用者管理">
      {/* The user id comes from a query param (?id=), not a dynamic route
          segment: this is a static export, so a [id] segment would need
          generateStaticParams() for every user that will ever exist.
          useSearchParams() then requires a Suspense boundary -- same
          arrangement as /admin/subject/new-question. */}
      <Suspense fallback={<LoadingState />}>
        <AdminUserAnalysisClient />
      </Suspense>
    </AdminPageLayout>
  )
}
