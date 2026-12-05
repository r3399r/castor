library;

import 'package:flutter/widgets.dart';

import '../core/site_contact.dart';
import '../routes.dart';
import '../widgets/legal_doc.dart';

/// The three document screens: 聯絡我們, 使用者條款, 隱私權政策.
///
/// **These are a second copy of the web's text, and that is deliberate.**
/// The webapp and this app share no code, so the same rule applies here
/// that `question_concept.dart` records for the scoring split: the two are
/// separate files because the packages are separate, and **a change to one
/// belongs in both**. The web originals are
/// `webapp/app/{contact,terms,privacy}/page.tsx`. Editing one and not the
/// other leaves a user reading different terms depending on which half of
/// the product they opened, which is worse than either text being wrong.
///
/// The alternative -- a WebView over the published pages, so there is one
/// copy -- was considered and rejected on two counts: it would nest the
/// web's own header and footer inside this app's, and hiding them would
/// couple this app to the web's CSS class names, which is a coupling that
/// fails silently the first time a class is renamed.
///
/// **What differs from the web, and why each difference is not drift:**
///
///  * The 「Cookie 與瀏覽器儲存」 clause of the privacy policy describes
///    `localStorage` and `IndexedDB`. An app has neither. The clause here
///    names what this app actually keeps and where -- the platform keychain
///    for the sign-in credential, `shared_preferences` for the practice
///    draft -- because a policy that describes storage the app does not use
///    is a false statement about personal data, not a stale sentence.
///    **The web's clause needs no change; this one is about a different
///    program.**
///  * Every 「本網站與行動應用程式」 the web already writes stays as it is:
///    those clauses were written to cover this app before it existed.
///  * The contact screen's 這些事情你可以自己完成 links point at this app's
///    own screens rather than at the web's URLs, so they stay inside the
///    app. Same four destinations.
///
/// **What the privacy policy claims about the code, and what each claim is
/// checkable against in *this* package:**
///
///  * no third-party analytics or ad tracking -- there is no analytics SDK
///    in `pubspec.yaml`, and `firebase_analytics` is deliberately not a
///    dependency. **Adding one makes this screen a false statement.**
///  * no card number stored -- `lib/api/requests.dart` has no card field,
///    and the checkout WebView posts to ECPay's own domain.
///  * the data stays in AWS's Taipei region -- `Env.apiBaseUrl` points at
///    the one deployment, whose region is in the workflows.

/// 聯絡我們.
///
/// One intake, and it is the form. No email address appears on this screen,
/// in the terms or in the policy -- decided 2026-12-02, and the reason is in
/// `core/site_contact.dart` along with what it costs.
class ContactPage extends StatelessWidget {
  const ContactPage({super.key});

  @override
  Widget build(BuildContext context) => LegalDocument(
    title: '聯絡我們',
    variant: LegalVariant.plain,
    lastUpdated: '2026-12-02',
    lead: const [
      T(
        '$kServiceName 的聯絡窗口只有一個：下面這張表單。'
        '它會問清楚我們回覆你所需要的東西，每一則都會有人讀。',
      ),
    ],
    sections: [
      LegalSection(
        heading: '填寫聯絡表單',
        blocks: [
          const P([
            T(
              '帳號、訂閱與付款、功能異常、個人資料請求與合作提案，'
              '都從這張表單進來。送出後我們會在 $kSupportReplyWindow'
              '內回覆到你填表時登入的 Google 帳號；遇到連續假日可能稍慢一些。',
            ),
          ]),
          // Empty is a supported state for the URL: the screen renders
          // its guidance without the button rather than linking
          // nowhere.
          if (kSupportFormUrl.isNotEmpty) const Cta('開啟聯絡表單', kSupportFormUrl),
          const Note([
            P([
              T(
                '表單用你登入的 Google 帳號辨識你，所以請用你在 $kServiceName'
                '登入的那個帳號填寫；如果你是用另一個帳號填表，請在描述裡寫明。',
              ),
            ]),
            P([
              T(
                '請不要在表單裡填寫信用卡號、密碼或任何驗證碼。'
                '處理任何問題都不需要這些，我們也不會向你索取。',
              ),
            ]),
          ]),
        ],
      ),
      const LegalSection(
        heading: '這些事情你可以自己完成',
        blocks: [
          P([T('不需要填表單、也不需要等我們回覆：')]),
          SelfServe([
            (
              title: '查看或取消訂閱',
              subtitle: '目前的方案、使用到哪一天、取消自動續訂',
              path: Routes.user,
            ),
            (
              title: '方案與價格',
              subtitle: '付費方案的內容與金額，以目前這個頁面所示為準',
              path: Routes.subscription,
            ),
            (
              title: '公益捐款紀錄',
              subtitle: '受贈單位、金額、匯款日期與證明文件，不必登入',
              path: Routes.impact,
            ),
            (title: '積分明細', subtitle: '每一筆積分的來源與支出', path: Routes.wallet),
          ]),
        ],
      ),
      const LegalSection(
        heading: '個人資料的查詢、更正與刪除',
        blocks: [
          P([
            T(
              '在表單裡選「個人資料查詢或刪除」，並勾選你要行使的權利：查詢、閱覽、'
              '給複製本、補充或更正、停止利用，或刪除。'
              '表單驗證過的 Google 帳號就是我們確認你是本人的依據。',
            ),
          ]),
          P([
            T(
              '刪除帳號會一併刪掉你的作答紀錄與學習統計，這個動作無法還原。'
              '哪些資料依法必須保留、刪除後會發生什麼事，寫在',
            ),
            L('隱私權政策', Routes.privacy),
            T('裡。'),
          ]),
        ],
      ),
      const LegalSection(
        heading: '合作、授權與其他',
        blocks: [
          P([
            T(
              '公益單位合作、題庫授權、媒體採訪或其他合作提案，'
              '在表單裡選「合作提案或其他」即可。公益捐款的對象與流程，寫在',
            ),
            L('使用者條款', Routes.terms),
            T('第 7 條。'),
          ]),
        ],
      ),
    ],
  );
}

/// 使用者條款.
///
/// Three numbers are deliberately absent from this screen, and none of them
/// is an oversight:
///
///  * the plan prices, which live only in
///    `backend_new/src/lib/subscriptionPlan.ts` and reach a client through
///    `GET /api/info/plans`. Neither frontend holds a price constant,
///    because the number shown has to be the number signed into the ECPay
///    order.
///  * the donation amount per guardian, served by `GET /api/info/donation`.
///    A terms screen is the worst possible place to start a second copy of
///    it: it would be read as a promise and would outlive the change.
///  * the points a guardian costs, a product constant in
///    `src/lib/guardianLevel.ts` that has already been changed once.
///
/// So each clause points at the screen that carries the live figure. A
/// clause that quotes a stale number is not a weaker clause -- it is a term
/// the service is not honouring.
class TermsPage extends StatelessWidget {
  const TermsPage({super.key});

  @override
  Widget build(BuildContext context) => const LegalDocument(
    title: '使用者條款',
    lastUpdated: '2026-12-01',
    lead: [
      T(
        '這份條款寫的是你可以期待我們做到什麼、我們需要你配合什麼，'
        '以及付費與公益捐款的規則。涉及金額的部分，一律以服務內當時顯示的數字為準。',
      ),
    ],
    sections: [
      LegalSection(
        heading: '條款的適用與接受',
        blocks: [
          P([
            T(
              '本條款是你與 $kOperatorName（以下稱「我們」）之間，關於使用 '
              '$kServiceName（以下稱「本服務」）的約定，包含本網站與行動應用程式。'
              '當你註冊帳號或開始使用本服務，即表示你已閱讀並同意本條款。',
            ),
          ]),
          P([
            T('本服務的個人資料處理方式，另訂於'),
            L('隱私權政策', Routes.privacy),
            T('，該政策為本條款的一部分。'),
          ]),
        ],
      ),
      LegalSection(
        heading: '本服務提供什麼',
        blocks: [
          P([T('本服務是一個考試題庫與練習平台，內容包括：')]),
          Bullets([
            [T('依考試類別、科目與概念整理的題庫，以及每題的解析。')],
            [T('依你的作答表現調整出題的智慧練習，與答題紀錄的複習功能。')],
            [T('學習分析：熟練度變化、遺忘風險與作答速度比較，部分功能限付費使用。')],
            [T('以練習累積的積分培育精靈；完成培育會觸發一筆公益捐款（見第 7 條）。')],
          ]),
          P([
            T(
              '我們會持續調整題庫、計分方式、功能範圍與介面。一般的調整不會逐項通知，'
              '但影響付費權益的變更會依第 11 條公告。',
            ),
          ]),
        ],
      ),
      LegalSection(
        heading: '帳號與登入',
        blocks: [
          Bullets([
            [
              T(
                '本服務以 Google 帳號登入，我們不另外保管你的密碼。'
                '你的 Google 帳號安全由你自行維護。',
              ),
            ],
            [
              T(
                '一人一帳號。帳號不得出借、共用、轉讓或出售；'
                '以同一帳號在多人之間分享付費功能，屬違規使用。',
              ),
            ],
            [
              T(
                '未滿 18 歲者，應經法定代理人同意後使用本服務；'
                '法定代理人得代為行使本條款與隱私權政策下的權利。',
              ),
            ],
            [
              T('你可以隨時要求刪除帳號（見'),
              L('聯絡我們', Routes.contact),
              T('）。刪除後的作答紀錄與學習統計無法還原。'),
            ],
          ]),
        ],
      ),
      LegalSection(
        heading: '使用規範',
        blocks: [
          P([T('使用本服務時，不得有下列行為：')]),
          Bullets([
            [T('以爬蟲、自動化腳本、批次下載或其他技術手段大量取得題庫、解析或統計資料。')],
            [
              T(
                '以自動化方式作答、或以任何不是真的在練習的方式累積積分、經驗值或排名。'
                '我們會記錄明顯過快的作答並將其排除在統計與獎勵之外。',
              ),
            ],
            [T('重製、改作、散布、公開傳輸或轉售本服務的題目、解析與介面內容。')],
            [T('規避付費機制、嘗試取得未經授權的資料或功能、對系統進行滲透測試或壓力測試。')],
            [T('上傳違法、侵害他人權利或含惡意程式的內容。')],
          ]),
          P([
            T(
              '違反上述規範時，我們得暫停或終止你的帳號；'
              '因此無法繼續使用的已付費期間，不予退費。',
            ),
          ]),
        ],
      ),
      LegalSection(
        heading: '付費方案與扣款',
        blocks: [
          P([
            T('付費方案的內容與金額，以'),
            L('訂閱方案', Routes.subscription),
            T(
              '頁面當時所示為準。本頁不列出金額，是為了避免條款上的數字與實際收取的金額不一致。'
              '付款由綠界科技股份有限公司（ECPay）代為收取，我們不會接觸到你的信用卡號。',
            ),
          ]),
          P([T('方案分為兩種，計費方式不同：')]),
          Terms([
            (
              term: '定期定額訂閱（信用卡）',
              body: [
                T(
                  '你授權一次，之後由綠界依約定週期自動扣款，直到你取消或約定的扣款次數用盡。'
                  '每次扣款成功後，付費期間會自動延長。此方案限信用卡。',
                ),
              ],
            ),
            (
              term: '天數型方案（單次付款）',
              body: [
                T(
                  '一次付款購買固定天數的付費權益，不會自動續扣。'
                  '可用信用卡、ATM 轉帳或超商代碼付款。'
                  '使用 ATM 或超商代碼時，繳費期限內未付款，訂單即失效。',
                ),
              ],
            ),
          ]),
          Note([
            P([
              T(
                '購買天數型方案時，如果你還有生效中的定期定額約定，'
                '我們會在天數生效後主動為你終止該約定，避免重複收費。'
                '終止後若要恢復自動續訂，需要重新成立一筆新的約定（見第 6 條）。',
              ),
            ]),
          ]),
        ],
      ),
      LegalSection(
        heading: '取消、到期與退費',
        blocks: [
          Bullets([
            [
              T('你可以隨時在'),
              L('個人頁面', Routes.user),
              T('取消自動續訂。取消後不會再扣款，但你已經付費的期間會繼續有效到期滿，不會立即中斷。'),
            ],
            [
              B('取消是不可逆的。'),
              T(
                '定期定額的約定一經終止，支付服務商無法恢復；要再次自動續訂，'
                '只能重新成立一筆新的約定，而新約定的第一次扣款會在成立時立即發生。'
                '因此本服務沒有「暫停訂閱」或「下期再換方案」的功能。',
              ),
            ],
            [
              T(
                '本服務屬於線上數位服務，依「通訊交易解除權合理例外情事適用準則」'
                '第 2 條規定，經你事先同意後提供的非以有形媒介提供之數位內容或一經提供'
                '即為完成之線上服務，不適用七日猶豫期。已開通的付費期間原則上不予退費。',
              ),
            ],
            [
              T('系統或支付錯誤造成的重複扣款、金額錯誤，不在上述原則之內。請透過'),
              L('聯絡表單', Routes.contact),
              T('回報並附上扣款日期與金額，我們確認後會退還該筆款項。'),
            ],
            [
              T(
                '扣款失敗時，該期不會開通，支付服務商可能依其規則重試；'
                '已經付費的期間不受影響，會照原本的到期日結束。',
              ),
            ],
          ]),
        ],
      ),
      LegalSection(
        heading: '積分、精靈與公益捐款',
        blocks: [
          Bullets([
            [
              T('積分是本服務內的學習紀錄，'),
              B('不是貨幣'),
              T(
                '：不得兌換現金、不得轉讓給其他帳號、不因帳號終止而取得任何請求權。'
                '計分方式與所需積分可能調整。',
              ),
            ],
            [
              T(
                '每培育完成一隻精靈（達到最高等級），即觸發一筆公益捐款，'
                '由本服務的營運者以個人名義捐出固定金額。該金額、所需積分，以',
              ),
              L('精靈培育', Routes.box),
              T('頁面的公益說明所示為準。'),
            ],
            [T('受贈單位由你在完成培育時選擇。'), B('選擇一經確認即無法更改'), T('，因為該筆捐款自此進入待撥款名單。')],
            [
              T(
                '捐款以批次方式撥出，不是每筆即時匯款。'
                '實際的受贈單位、金額、匯款日期與匯款證明，公開在',
              ),
              L('公益捐款紀錄', Routes.impact),
              T('頁面，不需登入即可查看核對。該頁面不會顯示任何使用者的身分。'),
            ],
            [
              T(
                '捐款是營運者以個人名義為之，不是你的捐贈行為，'
                '因此不會、也無法開立以你為捐贈人的捐贈收據。',
              ),
            ],
          ]),
        ],
      ),
      LegalSection(
        heading: '題目內容與智慧財產權',
        blocks: [
          P([
            T(
              '本服務的介面、程式、解析、分類架構與統計內容，其權利屬於我們或授權我們使用的人。'
              '題目包含對公開考試試題的整理、重新編寫與補充解析，其整理與編寫成果同受保護。',
            ),
          ]),
          P([
            T(
              '你可以為自己的學習目的使用這些內容，包含列印或抄寫。'
              '但不得重製後散布、公開傳輸、用於商業用途，或將題庫整批匯出。',
            ),
          ]),
        ],
      ),
      LegalSection(
        heading: '服務可用性與免責',
        blocks: [
          Bullets([
            [
              T(
                '我們盡力維持服務穩定，但不保證不中斷、無錯誤。'
                '維護、第三方服務異常或不可歸責於我們的事由，都可能造成暫時無法使用。',
              ),
            ],
            [
              T(
                '題目、答案與解析可能有錯誤，也可能與命題機關公布的版本不同。'
                '本服務是練習工具，不保證任何考試結果；'
                '正式考試請以命題機關公布的內容為準。',
              ),
            ],
            [
              T(
                '學習分析（熟練度、遺忘風險、速度比較）是依你的作答資料推估的結果，'
                '供你調整練習方向參考，不是對你實力或成績的評定。',
              ),
            ],
            [
              T(
                '在法律允許的範圍內，我們對於使用本服務所生的損害，'
                '賠償責任以你在事件發生前 12 個月內實際支付的費用總額為上限。'
                '本條不排除因故意或重大過失應負的責任。',
              ),
            ],
          ]),
        ],
      ),
      LegalSection(
        heading: '服務的變更與終止',
        blocks: [
          P([
            T(
              '我們得變更、暫停或終止本服務的全部或一部分。'
              '若是終止整個服務，我們會事先公告，並對尚未使用完畢的付費期間，'
              '按剩餘比例退還費用。你也可以隨時停止使用並要求刪除帳號。',
            ),
          ]),
        ],
      ),
      LegalSection(
        heading: '條款的修改',
        blocks: [
          P([
            T(
              '本條款可能修改。修改後會更新本頁最上方的「最後更新」日期；'
              '涉及付費權益、取消規則或資料使用方式的重大變更，'
              '我們會在服務內或以電子郵件另行公告。'
              '公告生效後繼續使用本服務，即視為同意修改後的條款；'
              '若不同意，請停止使用並可要求刪除帳號。',
            ),
          ]),
        ],
      ),
      LegalSection(
        heading: '準據法與管轄',
        blocks: [
          P([
            T(
              '本條款以中華民國法律為準據法。'
              '因本條款或本服務所生的爭議，雙方同意先以誠信協商解決；'
              '協商不成時，除法律另有強制規定（例如消費者保護法關於消費訴訟管轄的規定）外，'
              '以臺灣臺北地方法院為第一審管轄法院。',
            ),
          ]),
        ],
      ),
      LegalSection(
        heading: '聯絡方式',
        blocks: [
          P([
            T('對本條款有疑問，或需要我們處理帳號、付款、題目或個人資料的問題，請透過'),
            L('聯絡我們', Routes.contact),
            T('頁面的聯絡表單提出。本服務沒有另設電子郵件窗口，所有請求都從該表單進來。'),
          ]),
        ],
      ),
    ],
  );
}

/// 隱私權政策.
///
/// Every claim here is meant to be checkable against the code, so that it
/// stays true by being falsifiable rather than by being vague. The file
/// comment at the top of this library lists which claims are checkable
/// against *this* package; the web's own header comment lists the database
/// tables behind the rest.
class PrivacyPage extends StatelessWidget {
  const PrivacyPage({super.key});

  @override
  Widget build(BuildContext context) => const LegalDocument(
    title: '隱私權政策',
    lastUpdated: '2026-12-01',
    lead: [
      T(
        '簡單版：我們只蒐集讓你的學習紀錄能夠接續、以及讓付款能夠完成所需要的資料。'
        '沒有廣告追蹤，沒有把資料賣給別人，也沒有存你的卡號。下面是完整版。',
      ),
    ],
    sections: [
      LegalSection(
        heading: '本政策的範圍',
        blocks: [
          P([
            T(
              '本政策說明 $kOperatorName 在你使用 $kServiceName'
              '（本網站與行動應用程式）時，如何蒐集、處理與利用你的個人資料。'
              '我們依中華民國個人資料保護法處理這些資料。',
            ),
          ]),
          P([
            T(
              '本政策不適用於本服務連結出去的第三方網站或服務，'
              '例如你用來登入的 Google 帳號服務、付款時前往的綠界頁面，'
              '或題目的討論區所在的社群平台。那些服務各有自己的隱私權政策。',
            ),
          ]),
        ],
      ),
      LegalSection(
        heading: '我們蒐集哪些資料',
        blocks: [
          Terms([
            (
              term: '帳號資料（登入時由 Google 提供）',
              body: [
                T(
                  '電子郵件地址、顯示名稱、頭像圖片網址，以及 Google 帳號的識別碼。'
                  '我們不會取得你的 Google 密碼，也不會讀取你的信件或雲端檔案。',
                ),
              ],
            ),
            (
              term: '學習資料（你使用服務時產生）',
              body: [
                T(
                  '你作答的題目、你選的答案、對錯與得分、每題花費的時間、作答時間，'
                  '以及由這些資料算出的概念熟練度、每日練習統計、錯題清單、'
                  '積分收支與精靈培育進度。',
                ),
              ],
            ),
            (
              term: '付款資料',
              body: [
                T(
                  '方案代碼、金額、付款方式、訂單編號、支付服務商回傳的交易序號、'
                  '授權結果與時間，以及付費期間的起訖日。'
                  'ATM 或超商付款時，還包含為該筆訂單產生的虛擬帳號或繳費代碼。',
                ),
              ],
            ),
            (
              term: '你主動提供的資料（聯絡表單）',
              body: [
                T(
                  '你在聯絡表單填寫的內容與上傳的截圖，'
                  '以及送出時由 Google 驗證的你的電子郵件地址——'
                  '那是我們確認你是哪個帳號、以及回覆你的依據。',
                ),
              ],
            ),
            (
              term: '技術紀錄',
              body: [
                T(
                  '伺服器與內容傳遞網路在處理你的請求時產生的紀錄，'
                  '可能包含 IP 位址、時間、請求路徑、應用程式版本與裝置資訊，'
                  '以及程式錯誤訊息。這類紀錄用於維運與異常排查。',
                ),
              ],
            ),
          ]),
        ],
      ),
      LegalSection(
        heading: '我們不蒐集什麼',
        blocks: [
          Bullets([
            [
              B('信用卡號、有效期限與安全碼。'),
              T(
                '付款頁面由綠界科技提供，卡號不會經過我們的系統，'
                '我們的資料庫裡也沒有任何可以存放卡號的欄位。',
              ),
            ],
            [T('身分證號、住家地址、電話號碼與生日：本服務不需要，也不會向你索取。')],
            [
              B('我們沒有安裝第三方分析或廣告追蹤工具'),
              T('，不做跨網站或跨應用程式的行為追蹤，也不會把你的資料用於廣告投放或賣給任何人。'),
            ],
            [
              T(
                '行動版不會讀取你的通訊錄、相簿、定位或裝置識別碼做廣告用途；'
                '這個 App 也沒有要求這些權限。',
              ),
            ],
          ]),
        ],
      ),
      LegalSection(
        heading: '蒐集目的與使用方式',
        blocks: [
          P([T('上述資料只用於下列目的：')]),
          Bullets([
            [T('識別你的帳號、保存你的學習進度，讓你換裝置也看得到同一份紀錄。')],
            [T('依你的作答表現調整出題，並產生學習分析。')],
            [T('計算積分、精靈培育進度，以及由此觸發的公益捐款紀錄。')],
            [T('處理付款、開通與終止付費權益、處理扣款爭議。')],
            [T('維護服務穩定與安全，偵測自動化作答與濫用行為。')],
            [T('回覆你寄來的問題，以及法律要求我們配合的情形。')],
          ]),
          P([
            T(
              '我們也會以去識別化、無法對應到個人的形式統計整體數據'
              '（例如一題的平均作答時間與全體作答時間中位數），'
              '用來校正題目難度與你看到的速度比較。',
            ),
          ]),
        ],
      ),
      // The web's clause here is 「Cookie 與瀏覽器儲存」 and names
      // localStorage and IndexedDB. An app has neither; this clause
      // names what this app actually keeps. See the library comment.
      LegalSection(
        heading: '這個 App 在你裝置上存了什麼',
        blocks: [
          P([
            T(
              '行動版沒有 cookie，也沒有任何追蹤型或廣告型識別碼。'
              '它在你的裝置上保存兩類東西：',
            ),
          ]),
          Bullets([
            [
              B('登入憑證。'),
              T(
                '由 Google 的登入服務（Firebase Authentication）寫入系統的'
                '金鑰保管區（iOS 的 Keychain、Android 的 Keystore），'
                '這是你不必每次開啟都重新登入的原因。',
              ),
            ],
            [
              B('練習草稿與少數介面狀態。'),
              T(
                '一組還沒送出的作答、以及你上次選的練習條件，存在 App 自己的'
                '偏好設定檔裡，讓你被電話打斷或 App 被系統關掉之後還能接回來。'
                '它只存在你的裝置上。',
              ),
            ],
          ]),
          P([
            T(
              '在系統設定裡刪除這個 App，或在 App 內登出，就會清掉上面這些；'
              '效果是登出與放棄草稿，不會影響伺服器上的學習紀錄。',
            ),
          ]),
        ],
      ),
      LegalSection(
        heading: '委外處理與第三方服務',
        blocks: [
          P([
            T(
              '我們沒有把你的個人資料提供給任何第三方作行銷之用。'
              '為了提供服務，下列服務商會在必要範圍內處理資料：',
            ),
          ]),
          Terms([
            (
              term: 'Google（Firebase Authentication）',
              body: [T('處理登入與身分驗證，並提供你的電子郵件、名稱與頭像網址給我們。')],
            ),
            (
              term: '綠界科技股份有限公司（ECPay）',
              body: [
                T(
                  '代為收取款項並處理信用卡、ATM 與超商付款。'
                  '它會取得完成交易所需的付款資訊，並把交易結果回傳給我們。',
                ),
              ],
            ),
            (
              term: 'Amazon Web Services（AWS）',
              body: [T('提供本服務的伺服器、資料庫、檔案儲存與內容傳遞。')],
            ),
            (
              term: 'Google（Google 表單）',
              body: [
                T(
                  '聯絡表單由 Google 表單提供，回應內容、你上傳的截圖與驗證過的'
                  '電子郵件地址存放在我們的 Google 雲端硬碟，僅用於處理與回覆你的請求。',
                ),
              ],
            ),
          ]),
        ],
      ),
      LegalSection(
        heading: '資料存放地點與保存期限',
        blocks: [
          P([
            T(
              '本服務的資料庫與檔案存放在 AWS 位於臺北的區域。'
              '內容傳遞網路為加速瀏覽，會在各地節點快取公開的網頁與圖片，'
              '這些快取不含個人資料。委外的第三方服務可能在其他國家處理資料，'
              '依其隱私權政策辦理。',
            ),
          ]),
          Bullets([
            [T('帳號與學習資料：保存到你刪除帳號為止。')],
            [
              T(
                '交易與捐款紀錄：縱使你刪除帳號，仍會以不連結到你個人的形式保留，'
                '因為它們是會計憑證與公益捐款的對帳基礎。',
              ),
            ],
            [T('技術紀錄：僅於維運所需期間保存。')],
          ]),
        ],
      ),
      LegalSection(
        heading: '公開頁面上會出現什麼',
        blocks: [
          Note([
            P([
              L('公益捐款紀錄', Routes.impact),
              T('是不需登入就能查看的公開頁面。它列出受贈單位、金額、匯款日期與匯款證明，'),
              B('但不會顯示任何使用者的名稱、電子郵件或其他可識別身分的資訊'),
              T('，也不會顯示哪一位使用者促成了哪一筆捐款。'),
            ]),
          ]),
        ],
      ),
      LegalSection(
        heading: '你的權利與行使方式',
        blocks: [
          P([T('依個人資料保護法第 3 條，你可以就你的個人資料行使下列權利：')]),
          Bullets([
            [T('查詢、請求閱覽，或請求製給複製本。')],
            [T('請求補充或更正。')],
            [T('請求停止蒐集、處理或利用。')],
            [T('請求刪除。')],
          ]),
          P([
            T('請透過'),
            L('聯絡我們', Routes.contact),
            T(
              '頁面的聯絡表單提出，問題類型選「個人資料查詢或刪除」。'
              '表單會驗證你送出時登入的 Google 帳號，那就是我們確認你是帳號本人的依據——'
              '為避免把資料給錯的人，請用你在本服務登入的那個帳號填寫。',
            ),
          ]),
          P([
            T(
              '請求刪除帳號時，你的帳號資料、作答紀錄與學習統計都會刪除，'
              '這個動作無法還原；依第 7 條需要保留的交易與捐款紀錄，'
              '會在移除與你的連結後留存。如果你還有生效中的自動續訂，請先在',
            ),
            L('個人頁面', Routes.user),
            T('取消，否則扣款不會因刪除帳號而停止。'),
          ]),
        ],
      ),
      LegalSection(
        heading: '資料安全',
        blocks: [
          P([
            T(
              '本服務與 App 的所有連線都以 HTTPS 傳輸；資料庫不對外開放連線；'
              '管理後台僅限經授權的帳號存取，並以伺服器端驗證，不只隱藏入口'
              '——這個 App 裡沒有任何管理功能。'
              '我們也盡力降低必要資料的範圍——沒有存下來的資料，才是不會洩漏的資料。'
              '但沒有任何系統能保證絕對安全；若發生影響你權益的資料外洩，'
              '我們會依法通知你並說明影響範圍。',
            ),
          ]),
        ],
      ),
      LegalSection(
        heading: '未成年人',
        blocks: [
          P([
            T(
              '未滿 18 歲者，應經法定代理人同意後使用本服務並提供個人資料。'
              '若你是法定代理人，發現未成年人未經你同意而使用本服務，'
              '可以透過聯絡表單要求我們刪除該帳號與其資料。',
            ),
          ]),
        ],
      ),
      LegalSection(
        heading: '本政策的修改',
        blocks: [
          P([
            T(
              '本政策可能因功能或法規變動而修改。'
              '修改後會更新本頁最上方的「最後更新」日期；'
              '若變更涉及蒐集範圍、使用目的或委外對象等重大事項，'
              '我們會在服務內或以電子郵件另行公告。',
            ),
          ]),
        ],
      ),
      LegalSection(
        heading: '聯絡方式',
        blocks: [
          P([
            T('對本政策有疑問，或要行使上述權利，請透過'),
            L('聯絡我們', Routes.contact),
            T('頁面的聯絡表單提出；本服務沒有另設電子郵件窗口。其他使用規則，見'),
            L('使用者條款', Routes.terms),
            T('。'),
          ]),
        ],
      ),
    ],
  );
}
