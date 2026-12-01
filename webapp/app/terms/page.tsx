import type { Metadata } from 'next'
import Link from 'next/link'
import LegalPage, { type LegalSection } from '@/components/legal/LegalPage'
import styles from '@/components/legal/legal.module.css'
import { OPERATOR_NAME, SERVICE_NAME } from '@/lib/siteContact'

export const metadata: Metadata = {
  title: '使用者條款',
  description: `${SERVICE_NAME} 的使用者條款：帳號、使用規範、付費方案與扣款、取消與退費、積分與公益捐款、免責聲明與準據法。`,
}

/*
  Three numbers are deliberately absent from this page, and none of them
  is an oversight:

  - the plan prices, which live only in backend_new/src/lib/
    subscriptionPlan.ts and reach the browser through GET /api/info/plans.
    The webapp holds no price constant anywhere, because the number shown
    has to be the number signed into the ECPay order.
  - the donation amount per guardian, served by GET /api/info/donation.
    AGENTS.md records that there is no second copy of it left in the
    webapp, and a terms page is the worst possible place to start one:
    it would be read as a promise and would outlive the change.
  - the points a guardian costs, which is a product constant in
    src/lib/guardianLevel.ts and has already been changed once.

  So each clause points at the screen that carries the live figure. A
  clause that quotes a stale number is not a weaker clause -- it is a
  term the service is not honouring.
*/

const sections: readonly LegalSection[] = [
  {
    id: 'acceptance',
    heading: '條款的適用與接受',
    body: (
      <>
        <p>
          本條款是你與 {OPERATOR_NAME}（以下稱「我們」）之間，關於使用 {SERVICE_NAME}
          （以下稱「本服務」）的約定，包含本網站與行動應用程式。
          當你註冊帳號或開始使用本服務，即表示你已閱讀並同意本條款。
        </p>
        <p>
          本服務的個人資料處理方式，另訂於<Link href="/privacy">隱私權政策</Link>，
          該政策為本條款的一部分。
        </p>
      </>
    ),
  },
  {
    id: 'service',
    heading: '本服務提供什麼',
    body: (
      <>
        <p>本服務是一個考試題庫與練習平台，內容包括：</p>
        <ul>
          <li>依考試類別、科目與概念整理的題庫，以及每題的解析。</li>
          <li>依你的作答表現調整出題的智慧練習，與答題紀錄的複習功能。</li>
          <li>學習分析：熟練度變化、遺忘風險與作答速度比較，部分功能限付費使用。</li>
          <li>以練習累積的積分培育精靈；完成培育會觸發一筆公益捐款（見第 7 條）。</li>
        </ul>
        <p>
          我們會持續調整題庫、計分方式、功能範圍與介面。一般的調整不會逐項通知，
          但影響付費權益的變更會依第 11 條公告。
        </p>
      </>
    ),
  },
  {
    id: 'account',
    heading: '帳號與登入',
    body: (
      <>
        <ul>
          <li>
            本服務以 Google 帳號登入，我們不另外保管你的密碼。
            你的 Google 帳號安全由你自行維護。
          </li>
          <li>
            一人一帳號。帳號不得出借、共用、轉讓或出售；
            以同一帳號在多人之間分享付費功能，屬違規使用。
          </li>
          <li>
            未滿 18 歲者，應經法定代理人同意後使用本服務；
            法定代理人得代為行使本條款與隱私權政策下的權利。
          </li>
          <li>
            你可以隨時要求刪除帳號（見<Link href="/contact">聯絡我們</Link>）。
            刪除後的作答紀錄與學習統計無法還原。
          </li>
        </ul>
      </>
    ),
  },
  {
    id: 'conduct',
    heading: '使用規範',
    body: (
      <>
        <p>使用本服務時，不得有下列行為：</p>
        <ul>
          <li>
            以爬蟲、自動化腳本、批次下載或其他技術手段大量取得題庫、解析或統計資料。
          </li>
          <li>
            以自動化方式作答、或以任何不是真的在練習的方式累積積分、經驗值或排名。
            我們會記錄明顯過快的作答並將其排除在統計與獎勵之外。
          </li>
          <li>重製、改作、散布、公開傳輸或轉售本服務的題目、解析與介面內容。</li>
          <li>
            規避付費機制、嘗試取得未經授權的資料或功能、對系統進行滲透測試或壓力測試。
          </li>
          <li>上傳違法、侵害他人權利或含惡意程式的內容。</li>
        </ul>
        <p>
          違反上述規範時，我們得暫停或終止你的帳號；
          因此無法繼續使用的已付費期間，不予退費。
        </p>
      </>
    ),
  },
  {
    id: 'payment',
    heading: '付費方案與扣款',
    body: (
      <>
        <p>
          付費方案的內容與金額，以<Link href="/subscription">訂閱方案</Link>頁面
          當時所示為準。本頁不列出金額，是為了避免條款上的數字與實際收取的金額不一致。
          付款由綠界科技股份有限公司（ECPay）代為收取，我們不會接觸到你的信用卡號。
        </p>
        <p>方案分為兩種，計費方式不同：</p>
        <dl className={styles.terms}>
          <div>
            <dt>定期定額訂閱（信用卡）</dt>
            <dd>
              你授權一次，之後由綠界依約定週期自動扣款，直到你取消或約定的扣款次數用盡。
              每次扣款成功後，付費期間會自動延長。此方案限信用卡。
            </dd>
          </div>
          <div>
            <dt>天數型方案（單次付款）</dt>
            <dd>
              一次付款購買固定天數的付費權益，不會自動續扣。
              可用信用卡、ATM 轉帳或超商代碼付款。
              使用 ATM 或超商代碼時，繳費期限內未付款，訂單即失效。
            </dd>
          </div>
        </dl>
        <div className={styles.note}>
          <p>
            購買天數型方案時，如果你還有生效中的定期定額約定，
            我們會在天數生效後主動為你終止該約定，避免重複收費。
            終止後若要恢復自動續訂，需要重新成立一筆新的約定（見第 6 條）。
          </p>
        </div>
      </>
    ),
  },
  {
    id: 'cancel',
    heading: '取消、到期與退費',
    body: (
      <>
        <ul>
          <li>
            你可以隨時在<Link href="/user">個人頁面</Link>取消自動續訂。
            取消後不會再扣款，但你已經付費的期間會繼續有效到期滿，不會立即中斷。
          </li>
          <li>
            <strong>取消是不可逆的。</strong>
            定期定額的約定一經終止，支付服務商無法恢復；要再次自動續訂，
            只能重新成立一筆新的約定，而新約定的第一次扣款會在成立時立即發生。
            因此本服務沒有「暫停訂閱」或「下期再換方案」的功能。
          </li>
          <li>
            本服務屬於線上數位服務，依「通訊交易解除權合理例外情事適用準則」
            第 2 條規定，經你事先同意後提供的非以有形媒介提供之數位內容或一經提供
            即為完成之線上服務，不適用七日猶豫期。已開通的付費期間原則上不予退費。
          </li>
          <li>
            系統或支付錯誤造成的重複扣款、金額錯誤，不在上述原則之內。
            請透過<Link href="/contact">聯絡表單</Link>回報並附上扣款日期與金額，
            我們確認後會退還該筆款項。
          </li>
          <li>
            扣款失敗時，該期不會開通，支付服務商可能依其規則重試；
            已經付費的期間不受影響，會照原本的到期日結束。
          </li>
        </ul>
      </>
    ),
  },
  {
    id: 'points-donation',
    heading: '積分、精靈與公益捐款',
    body: (
      <>
        <ul>
          <li>
            積分是本服務內的學習紀錄，<strong>不是貨幣</strong>：不得兌換現金、
            不得轉讓給其他帳號、不因帳號終止而取得任何請求權。
            計分方式與所需積分可能調整。
          </li>
          <li>
            每培育完成一隻精靈（達到最高等級），即觸發一筆公益捐款，
            由本服務的營運者以個人名義捐出固定金額。該金額、所需積分，
            以<Link href="/box">精靈培育</Link>頁面的公益說明所示為準。
          </li>
          <li>
            受贈單位由你在完成培育時選擇。
            <strong>選擇一經確認即無法更改</strong>，因為該筆捐款自此進入待撥款名單。
          </li>
          <li>
            捐款以批次方式撥出，不是每筆即時匯款。
            實際的受贈單位、金額、匯款日期與匯款證明，公開在
            <Link href="/impact">公益捐款紀錄</Link>頁面，不需登入即可查看核對。
            該頁面不會顯示任何使用者的身分。
          </li>
          <li>
            捐款是營運者以個人名義為之，不是你的捐贈行為，
            因此不會、也無法開立以你為捐贈人的捐贈收據。
          </li>
        </ul>
      </>
    ),
  },
  {
    id: 'ip',
    heading: '題目內容與智慧財產權',
    body: (
      <>
        <p>
          本服務的介面、程式、解析、分類架構與統計內容，其權利屬於我們或授權我們使用的人。
          題目包含對公開考試試題的整理、重新編寫與補充解析，
          其整理與編寫成果同受保護。
        </p>
        <p>
          你可以為自己的學習目的使用這些內容，包含列印或抄寫。
          但不得重製後散布、公開傳輸、用於商業用途，或將題庫整批匯出。
        </p>
      </>
    ),
  },
  {
    id: 'disclaimer',
    heading: '服務可用性與免責',
    body: (
      <>
        <ul>
          <li>
            我們盡力維持服務穩定，但不保證不中斷、無錯誤。
            維護、第三方服務異常或不可歸責於我們的事由，都可能造成暫時無法使用。
          </li>
          <li>
            題目、答案與解析可能有錯誤，也可能與命題機關公布的版本不同。
            本服務是練習工具，不保證任何考試結果；
            正式考試請以命題機關公布的內容為準。
          </li>
          <li>
            學習分析（熟練度、遺忘風險、速度比較）是依你的作答資料推估的結果，
            供你調整練習方向參考，不是對你實力或成績的評定。
          </li>
          <li>
            在法律允許的範圍內，我們對於使用本服務所生的損害，
            賠償責任以你在事件發生前 12 個月內實際支付的費用總額為上限。
            本條不排除因故意或重大過失應負的責任。
          </li>
        </ul>
      </>
    ),
  },
  {
    id: 'termination',
    heading: '服務的變更與終止',
    body: (
      <p>
        我們得變更、暫停或終止本服務的全部或一部分。
        若是終止整個服務，我們會事先公告，並對尚未使用完畢的付費期間，
        按剩餘比例退還費用。
        你也可以隨時停止使用並要求刪除帳號。
      </p>
    ),
  },
  {
    id: 'changes',
    heading: '條款的修改',
    body: (
      <p>
        本條款可能修改。修改後會更新本頁最上方的「最後更新」日期；
        涉及付費權益、取消規則或資料使用方式的重大變更，
        我們會在服務內或以電子郵件另行公告。
        公告生效後繼續使用本服務，即視為同意修改後的條款；
        若不同意，請停止使用並可要求刪除帳號。
      </p>
    ),
  },
  {
    id: 'law',
    heading: '準據法與管轄',
    body: (
      <p>
        本條款以中華民國法律為準據法。
        因本條款或本服務所生的爭議，雙方同意先以誠信協商解決；
        協商不成時，除法律另有強制規定（例如消費者保護法關於消費訴訟管轄的規定）外，
        以臺灣臺北地方法院為第一審管轄法院。
      </p>
    ),
  },
  {
    id: 'contact',
    heading: '聯絡方式',
    body: (
      <p>
        對本條款有疑問，或需要我們處理帳號、付款、題目或個人資料的問題，
        請透過<Link href="/contact">聯絡我們</Link>頁面的聯絡表單提出。
        本服務沒有另設電子郵件窗口，所有請求都從該表單進來。
      </p>
    ),
  },
]

export default function TermsPage() {
  return (
    <LegalPage
      title="使用者條款"
      lastUpdated="2026-12-01"
      lead={
        <p>
          這份條款寫的是你可以期待我們做到什麼、我們需要你配合什麼，
          以及付費與公益捐款的規則。涉及金額的部分，一律以服務內當時顯示的數字為準。
        </p>
      }
      sections={sections}
    />
  )
}
