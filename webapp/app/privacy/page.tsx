import type { Metadata } from 'next'
import Link from 'next/link'
import LegalPage, { type LegalSection } from '@/components/legal/LegalPage'
import styles from '@/components/legal/legal.module.css'
import { OPERATOR_NAME, SERVICE_NAME } from '@/lib/siteContact'

export const metadata: Metadata = {
  title: '隱私權政策',
  description: `${SERVICE_NAME} 的隱私權政策：我們蒐集哪些資料、不蒐集什麼、委外給哪些服務、資料存放在哪裡，以及你如何查詢、更正或刪除。`,
}

/*
  Every claim on this page is meant to be checkable against the code, so
  that it stays true by being falsifiable rather than by being vague:

  - the account fields are db/table/user.sql (firebase_uid, email, name,
    avatar, points, last_login_at).
  - the learning records are reply.sql (replied_answer, score,
    duration_ms, too_fast, replied_at), user_concept_stat,
    user_stat_history, user_wrong_question, point_transaction.
  - the payment fields are payment_order / payment_charge /
    payment_purchase. No card number, expiry or holder name appears in
    any of them, which is what lets this page say so.
  - no analytics or ad tag exists in the webapp (there is no gtag,
    GA or pixel anywhere), which is the only reason the "no tracking"
    paragraph may stand. ADD ONE AND THIS PAGE BECOMES FALSE.
  - the region is ap-east-2 (Taipei), per .github/workflows/*.yml.
  - the contact form is the only intake (lib/siteContact.ts), and unlike
    Gemini below it handles the user's own data -- the responses, the
    screenshots and the Google-verified address all sit in the operator's
    Drive -- so it is named both as a collected category and as a
    processor. Removing the form without removing those two clauses would
    leave this page describing a processor that no longer exists.

  The Gemini transcription behind POST /question/image is deliberately
  absent: it is an admin route for building the question bank, and what
  it sends is a screenshot of an exam question -- no user's personal
  data passes through it, so listing it here would name a processor of
  data this policy does not cover. It belongs in this list only if it
  ever touches a user's own answers or uploads.

  If any of those change, change the matching clause in the same commit.
*/

const sections: readonly LegalSection[] = [
  {
    id: 'scope',
    heading: '本政策的範圍',
    body: (
      <>
        <p>
          本政策說明 {OPERATOR_NAME} 在你使用 {SERVICE_NAME}
          （本網站與行動應用程式）時，如何蒐集、處理與利用你的個人資料。
          我們依中華民國個人資料保護法處理這些資料。
        </p>
        <p>
          本政策不適用於本服務連結出去的第三方網站，
          例如你用來登入的 Google 帳號服務、付款時前往的綠界頁面，
          或題目的討論區所在的社群平台。那些服務各有自己的隱私權政策。
        </p>
      </>
    ),
  },
  {
    id: 'collect',
    heading: '我們蒐集哪些資料',
    body: (
      <>
        <dl className={styles.terms}>
          <div>
            <dt>帳號資料（登入時由 Google 提供）</dt>
            <dd>
              電子郵件地址、顯示名稱、頭像圖片網址，以及 Google 帳號的識別碼。
              我們不會取得你的 Google 密碼，也不會讀取你的信件或雲端檔案。
            </dd>
          </div>
          <div>
            <dt>學習資料（你使用服務時產生）</dt>
            <dd>
              你作答的題目、你選的答案、對錯與得分、每題花費的時間、作答時間，
              以及由這些資料算出的概念熟練度、每日練習統計、錯題清單、
              積分收支與精靈培育進度。
            </dd>
          </div>
          <div>
            <dt>付款資料</dt>
            <dd>
              方案代碼、金額、付款方式、訂單編號、支付服務商回傳的交易序號、
              授權結果與時間，以及付費期間的起訖日。
              ATM 或超商付款時，還包含為該筆訂單產生的虛擬帳號或繳費代碼。
            </dd>
          </div>
          <div>
            <dt>你主動提供的資料（聯絡表單）</dt>
            <dd>
              你在聯絡表單填寫的內容與上傳的截圖，
              以及送出時由 Google 驗證的你的電子郵件地址——
              那是我們確認你是哪個帳號、以及回覆你的依據。
            </dd>
          </div>
          <div>
            <dt>技術紀錄</dt>
            <dd>
              伺服器與內容傳遞網路在處理你的請求時產生的紀錄，
              可能包含 IP 位址、時間、請求路徑、瀏覽器與裝置資訊，
              以及程式錯誤訊息。這類紀錄用於維運與異常排查。
            </dd>
          </div>
        </dl>
      </>
    ),
  },
  {
    id: 'not-collect',
    heading: '我們不蒐集什麼',
    body: (
      <>
        <ul>
          <li>
            <strong>信用卡號、有效期限與安全碼。</strong>
            付款頁面由綠界科技提供，卡號不會經過我們的系統，
            我們的資料庫裡也沒有任何可以存放卡號的欄位。
          </li>
          <li>身分證號、住家地址、電話號碼與生日：本服務不需要，也不會向你索取。</li>
          <li>
            <strong>我們沒有安裝第三方分析或廣告追蹤工具</strong>，
            不做跨網站的行為追蹤，也不會把你的資料用於廣告投放或賣給任何人。
          </li>
        </ul>
      </>
    ),
  },
  {
    id: 'purpose',
    heading: '蒐集目的與使用方式',
    body: (
      <>
        <p>上述資料只用於下列目的：</p>
        <ul>
          <li>識別你的帳號、保存你的學習進度，讓你換裝置也看得到同一份紀錄。</li>
          <li>依你的作答表現調整出題，並產生學習分析。</li>
          <li>計算積分、精靈培育進度，以及由此觸發的公益捐款紀錄。</li>
          <li>處理付款、開通與終止付費權益、處理扣款爭議。</li>
          <li>維護服務穩定與安全，偵測自動化作答與濫用行為。</li>
          <li>回覆你寄來的問題，以及法律要求我們配合的情形。</li>
        </ul>
        <p>
          我們也會以去識別化、無法對應到個人的形式統計整體數據
          （例如一題的平均作答時間與全體作答時間中位數），
          用來校正題目難度與你看到的速度比較。
        </p>
      </>
    ),
  },
  {
    id: 'cookies',
    heading: 'Cookie 與瀏覽器儲存',
    body: (
      <>
        <p>
          我們沒有使用追蹤型或廣告型 cookie。本服務使用瀏覽器的本機儲存
          （localStorage、IndexedDB）保存兩類東西：由 Google 的登入服務寫入的
          登入憑證，以及少數介面狀態（例如某個慶祝動畫是否已經播放過）。
        </p>
        <p>
          你可以清除瀏覽器資料，效果是登出，不會影響伺服器上的學習紀錄。
        </p>
      </>
    ),
  },
  {
    id: 'processors',
    heading: '委外處理與第三方服務',
    body: (
      <>
        <p>
          我們沒有把你的個人資料提供給任何第三方作行銷之用。
          為了提供服務，下列服務商會在必要範圍內處理資料：
        </p>
        <dl className={styles.terms}>
          <div>
            <dt>Google（Firebase Authentication）</dt>
            <dd>處理登入與身分驗證，並提供你的電子郵件、名稱與頭像網址給我們。</dd>
          </div>
          <div>
            <dt>綠界科技股份有限公司（ECPay）</dt>
            <dd>
              代為收取款項並處理信用卡、ATM 與超商付款。
              它會取得完成交易所需的付款資訊，並把交易結果回傳給我們。
            </dd>
          </div>
          <div>
            <dt>Amazon Web Services（AWS）</dt>
            <dd>提供本服務的伺服器、資料庫、檔案儲存與內容傳遞。</dd>
          </div>
          <div>
            <dt>Google（Google 表單）</dt>
            <dd>
              聯絡表單由 Google 表單提供，回應內容、你上傳的截圖與驗證過的
              電子郵件地址存放在我們的 Google 雲端硬碟，僅用於處理與回覆你的請求。
            </dd>
          </div>
        </dl>
      </>
    ),
  },
  {
    id: 'location',
    heading: '資料存放地點與保存期限',
    body: (
      <>
        <p>
          本服務的資料庫與檔案存放在 AWS 位於臺北的區域。
          內容傳遞網路為加速瀏覽，會在各地節點快取公開的網頁與圖片，
          這些快取不含個人資料。委外的第三方服務可能在其他國家處理資料，
          依其隱私權政策辦理。
        </p>
        <ul>
          <li>帳號與學習資料：保存到你刪除帳號為止。</li>
          <li>
            交易與捐款紀錄：縱使你刪除帳號，仍會以不連結到你個人的形式保留，
            因為它們是會計憑證與公益捐款的對帳基礎。
          </li>
          <li>技術紀錄：僅於維運所需期間保存。</li>
        </ul>
      </>
    ),
  },
  {
    id: 'public',
    heading: '公開頁面上會出現什麼',
    body: (
      <div className={styles.note}>
        <p>
          <Link href="/impact">公益捐款紀錄</Link>是不需登入就能查看的公開頁面。
          它列出受贈單位、金額、匯款日期與匯款證明，
          <strong>但不會顯示任何使用者的名稱、電子郵件或其他可識別身分的資訊</strong>，
          也不會顯示哪一位使用者促成了哪一筆捐款。
        </p>
      </div>
    ),
  },
  {
    id: 'rights',
    heading: '你的權利與行使方式',
    body: (
      <>
        <p>依個人資料保護法第 3 條，你可以就你的個人資料行使下列權利：</p>
        <ul>
          <li>查詢、請求閱覽，或請求製給複製本。</li>
          <li>請求補充或更正。</li>
          <li>請求停止蒐集、處理或利用。</li>
          <li>請求刪除。</li>
        </ul>
        <p>
          請透過<Link href="/contact">聯絡我們</Link>頁面的聯絡表單提出，
          問題類型選「個人資料查詢或刪除」。
          表單會驗證你送出時登入的 Google 帳號，那就是我們確認你是帳號本人的依據——
          為避免把資料給錯的人，請用你在本服務登入的那個帳號填寫。
        </p>
        <p>
          請求刪除帳號時，你的帳號資料、作答紀錄與學習統計都會刪除，
          這個動作無法還原；依第 7 條需要保留的交易與捐款紀錄，
          會在移除與你的連結後留存。如果你還有生效中的自動續訂，
          請先在<Link href="/user">個人頁面</Link>取消，否則扣款不會因刪除帳號而停止。
        </p>
      </>
    ),
  },
  {
    id: 'security',
    heading: '資料安全',
    body: (
      <p>
        本服務全站以 HTTPS 傳輸；資料庫不對外開放連線；
        管理後台僅限經授權的帳號存取，並以伺服器端驗證，不只隱藏入口。
        我們也盡力降低必要資料的範圍——沒有存下來的資料，才是不會洩漏的資料。
        但沒有任何系統能保證絕對安全；若發生影響你權益的資料外洩，
        我們會依法通知你並說明影響範圍。
      </p>
    ),
  },
  {
    id: 'minors',
    heading: '未成年人',
    body: (
      <p>
        未滿 18 歲者，應經法定代理人同意後使用本服務並提供個人資料。
        若你是法定代理人，發現未成年人未經你同意而使用本服務，
        可以寫信要求我們刪除該帳號與其資料。
      </p>
    ),
  },
  {
    id: 'changes',
    heading: '本政策的修改',
    body: (
      <p>
        本政策可能因功能或法規變動而修改。
        修改後會更新本頁最上方的「最後更新」日期；
        若變更涉及蒐集範圍、使用目的或委外對象等重大事項，
        我們會在服務內或以電子郵件另行公告。
      </p>
    ),
  },
  {
    id: 'contact',
    heading: '聯絡方式',
    body: (
      <p>
        對本政策有疑問，或要行使上述權利，請透過
        <Link href="/contact">聯絡我們</Link>頁面的聯絡表單提出；
        本服務沒有另設電子郵件窗口。
        其他使用規則，見<Link href="/terms">使用者條款</Link>。
      </p>
    ),
  },
]

export default function PrivacyPage() {
  return (
    <LegalPage
      title="隱私權政策"
      lastUpdated="2026-12-01"
      lead={
        <p>
          簡單版：我們只蒐集讓你的學習紀錄能夠接續、以及讓付款能夠完成所需要的資料。
          沒有廣告追蹤，沒有把資料賣給別人，也沒有存你的卡號。下面是完整版。
        </p>
      }
      sections={sections}
    />
  )
}
