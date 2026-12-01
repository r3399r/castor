import type { Metadata } from 'next'
import Link from 'next/link'
import LegalPage, { type LegalSection } from '@/components/legal/LegalPage'
import styles from '@/components/legal/legal.module.css'
import { SERVICE_NAME, SUPPORT_FORM_URL, SUPPORT_REPLY_WINDOW } from '@/lib/siteContact'

export const metadata: Metadata = {
  title: '聯絡我們',
  description: `${SERVICE_NAME} 的聯絡方式：帳號、訂閱與付款問題、題目錯誤回報、個人資料查詢與刪除申請，都透過聯絡表單提出。`,
}

/*
  One intake, and it is the form. No email address appears on this page,
  on /terms or on /privacy -- decided 2026-12-02, and the reason is in
  lib/siteContact.ts along with what it costs.

  Still not an in-page form: the webapp is a static export with no route
  handler to post to, so anything rendered here would need an endpoint
  built first, and a form that silently drops a message is worse than no
  form. The link goes out to Google Forms, which also collects the
  reporter's verified Google address -- the one field that makes a reply
  possible, and the one a hand-rolled form would have had to ask for and
  then trust.
*/

const sections: readonly LegalSection[] = [
  {
    id: 'form',
    heading: '填寫聯絡表單',
    body: (
      <>
        <p>
          帳號、訂閱與付款、題目錯誤、功能異常、個人資料請求與合作提案，
          都從這張表單進來。送出後我們會在 {SUPPORT_REPLY_WINDOW}內回覆到你填表時
          登入的 Google 帳號；遇到連續假日可能稍慢一些。
        </p>
        {SUPPORT_FORM_URL && (
          <p className={styles.formAction}>
            <a
              className="sp-button sp-button--primary sp-button--lg"
              href={SUPPORT_FORM_URL}
              target="_blank"
              rel="noopener noreferrer"
            >
              開啟聯絡表單
            </a>
          </p>
        )}
        <div className={styles.note}>
          <p>
            表單用你登入的 Google 帳號辨識你，所以請用你在 {SERVICE_NAME}
            登入的那個帳號填寫；如果你是用另一個帳號填表，請在描述裡寫明。
          </p>
          <p>
            請不要在表單裡填寫信用卡號、密碼或任何驗證碼。
            處理任何問題都不需要這些，我們也不會向你索取。
          </p>
        </div>
      </>
    ),
  },
  {
    id: 'self-serve',
    heading: '這些事情你可以自己完成',
    body: (
      <>
        <p>不需要填表單、也不需要等我們回覆：</p>
        <div className={styles.selfServe}>
          <Link href="/user">
            <strong>查看或取消訂閱</strong>
            <span>目前的方案、使用到哪一天、取消自動續訂</span>
          </Link>
          <Link href="/subscription">
            <strong>方案與價格</strong>
            <span>付費方案的內容與金額，以目前這個頁面所示為準</span>
          </Link>
          <Link href="/impact">
            <strong>公益捐款紀錄</strong>
            <span>受贈單位、金額、匯款日期與證明文件，不必登入</span>
          </Link>
          <Link href="/user/wallet">
            <strong>積分明細</strong>
            <span>每一筆積分的來源與支出</span>
          </Link>
        </div>
      </>
    ),
  },
  {
    id: 'privacy-request',
    heading: '個人資料的查詢、更正與刪除',
    body: (
      <>
        <p>
          在表單裡選「個人資料查詢或刪除」，並勾選你要行使的權利：查詢、閱覽、
          給複製本、補充或更正、停止利用，或刪除。
          表單驗證過的 Google 帳號就是我們確認你是本人的依據。
        </p>
        <p>
          刪除帳號會一併刪掉你的作答紀錄與學習統計，這個動作無法還原。
          哪些資料依法必須保留、刪除後會發生什麼事，寫在{' '}
          <Link href="/privacy">隱私權政策</Link>裡。
        </p>
      </>
    ),
  },
  {
    id: 'cooperation',
    heading: '合作、授權與其他',
    body: (
      <p>
        公益單位合作、題庫授權、媒體採訪或其他合作提案，
        在表單裡選「合作提案或其他」即可。公益捐款的對象與流程，
        寫在<Link href="/terms">使用者條款</Link>第 7 條。
      </p>
    ),
  },
]

export default function ContactPage() {
  return (
    <LegalPage
      title="聯絡我們"
      variant="plain"
      lastUpdated="2026-12-02"
      lead={
        <p>
          {SERVICE_NAME} 的聯絡窗口只有一個：下面這張表單。
          它會問清楚我們回覆你所需要的東西，每一則都會有人讀。
        </p>
      }
      sections={sections}
    />
  )
}
