# 學習分析頁的每一個數字是怎麼算出來的

`/analysis`（`webapp/app/analysis/AnalysisClient.tsx`）上有六個區塊、十幾個數字，
分散在三支 API、三張資料表、兩個排程 Lambda 裡。這份文件是它們的對照表。

姐妹文件：[`POINTS.md`](POINTS.md)（積分與金額）、[`SELECTION.md`](SELECTION.md)（抽題）、
[`src/lib/mastery.ts`](backend_new/src/lib/mastery.ts)（熟練度公式本身）。

---

## 一句話版

**整頁只有三個真正的資料來源**，其他都是它們的視覺化：

| 來源 | 誰寫 | 寫什麼 | 餵給哪些區塊 |
| --- | --- | --- | --- |
| `user_stat_history` | `POST /reply` 每次作答 | 每（使用者 × 科目 × 日）一列：當日題數、當日總得分、當日積分、當日科目加權熟練度 | 三張統計卡、熱點圖、進步曲線 |
| `user_concept_stat` | `POST /reply` 每次作答 | 每（使用者 × 觀念）一列：熟練度 ＋ 四個累加量 | 當前熟練度、遺忘風險 |
| `reply` | `POST /reply` 每次作答 | 每次作答一列，含 `duration_ms`、`too_fast` | 答題速度（使用者那一側） |

平台那一側的比較基準（`subject.duration_median_ms`）不是即時算的，
由 **每天 03:00（台北）的 `question-stat` Lambda** 重算。

---

## 頁面地圖

```
學習分析
├─ 總刷題數 / 總得分率 / 連續天數      GET /api/user/history      免費
├─ 學習熱點圖                          GET /api/user/history      免費
├─ 進步曲線                            GET /api/analysis/overview 訂閱
├─ 遺忘風險提示                        GET /api/analysis/overview 訂閱
├─ 答題速度分析                        GET /api/analysis/overview 訂閱
└─ 當前熟練度                          GET /api/user/stats        免費
```

三個訂閱區塊**共用一次請求**，因為它們共用一道付費閘門與同一塊頁面；
未訂閱時前端渲染 `LockedProCard`，而且後端根本不會回資料
（`requireSubscription` 擋在路徑前綴上，不是 handler 裡的 `if`——
忘記加 `if` 會無聲洩漏，忘記掛 middleware 會大聲失敗）。

> **新增一個 `/api/analysis/*` 的欄位時注意**：新*路由*會自動繼承付費閘門，新*欄位*不會繼承任何東西。
> 這條也寫在 AGENTS.md 的「Flag these to the author」裡。

---

## ① 三張統計卡

全部來自 `GET /api/user/history`，而它只讀 `user_stat_history`（**不碰 `reply`**）。

### 總刷題數 `totalAttempts`

```
totalAttempts = Σ user_stat_history.daily_attempts     （該使用者的全部列）
```

一次作答一題。題組（`parent_id` 不為 null 的子題）各算一題，所以一個三小題的題組算三題。

### 總得分率 `overallAccuracy`，顯示為「平均正確率 %」

```
overallAccuracy = (Σ daily_correct) / (Σ daily_attempts) / 10 × 100
```

**`daily_correct` 不是「答對幾題」，是「得分總和」**，而單題得分是 0–10 的連續值
（`DOUBLE`，不是整數）。所以這個數字是**平均得分率**，不是答對率：
一題 FILL 填對一半會貢獻 5 分，在這裡呈現為 50%。
標籤寫「平均正確率」，兩者在單選題上一致、在填空與克漏字上不一致。

### 連續天數 `streakDays`

`computeStreak`（`src/routes/user.ts:323`）：

1. 取有活動的日期，降序。
2. **最近一天不是今天也不是昨天 → 直接 0。**（所以斷掉的連續紀錄不會停在舊值）
3. 否則往回數，日期差剛好 1 天就 +1，一斷就停。

> ⚠️ **「今天」是 UTC 的今天。** 寫入端（`upsertStatHistory`）與這裡都用
> `new Date().toISOString().slice(0, 10)`，兩邊一致所以不會錯亂，
> 但日界線落在**台北時間早上 08:00**。凌晨 02:00 練的題會記在前一天，
> 而一個「每天凌晨讀書」的使用者的連續天數是正確的——只是他會覺得日期標錯了。

---

## ② 學習熱點圖

後端 `activityMap`：

```
每一天 → count = Σ（當天每個科目的 daily_attempts）
```

只有有活動的日期會出現在 `activityMap` 裡。前端（`LearningHeatmap`）把它補成
**過去 365 天**的完整格子，缺的那天就是 0。

顏色深淺（`toLevel`）**是相對於這個使用者自己的最高單日題數**，不是絕對刻度：

| 當日題數 | 色階 |
| --- | --- |
| 0 | 0（空） |
| ≤ 25% × 最高單日 | 1 |
| ≤ 50% | 2 |
| ≤ 75% | 3 |
| 其餘 | 4（最深） |

所以**兩個使用者的同一個顏色代表的題數不同**，而且某天爆衝 300 題會讓其他所有日子一起變淡。
這是刻意的（看自己的節奏，不是跟別人比），但看圖時要記得。

格子的日期字串在前端是用**本機時區**算的（`toDateString(new Date())`），
資料的鍵是 UTC 日期——同一個 08:00 位移，和連續天數一樣。

---

## ③ 進步曲線（訂閱）

`GET /api/analysis/overview` 的 `progress`，兩條線：`overall`（整體）與 `subjects`（各科）。
原料是 `user_stat_history.weighted_mastery`，而那個值是在**作答當下**由
`upsertStatHistory`（`src/routes/reply.ts`）寫的：

```
weighted_mastery（某使用者、某科目、某天）
  = Σ (user_concept_stat.mastery × concept.number_of_questions)
    ───────────────────────────────────────────────────────────
                 Σ concept.number_of_questions
    （範圍：該使用者在該科目「有 user_concept_stat 列」的每一個觀念）
```

每天每科最多一列（`UNIQUE (user_id, subject_id, date)`），同一天再作答就覆蓋成最新值，
所以曲線上的點是**那天最後一次作答後的狀態**，不是當天平均。

整體那條線（`buildOverallDailyMastery`）再把各科按**科目的總題數**加權平均，
然後 `fillDaily` 把沒練習的日子**延用前一天的值**（不內插、不歸零——
熟練度沒有下降，只是那天沒有重新取樣）。最後 `takeRecentDays(90)` 切成最近 90 天。

### 這一區最容易誤讀的三件事

1. **分母只含「練過的觀念」。** 一個科目有 50 個觀念、你只練過 3 個，
   這條線就是那 3 個的加權平均。所以曲線一開始通常很高，然後隨著你碰到更多觀念而**下降**——
   這不是退步，是分母變大。
2. **整體那條線每天的分母也會變。** `buildOverallDailyMastery` 只看「當天有列的科目」，
   所以某天只練了國文，那天的「整體」就只是國文的值。**換科目會讓整體曲線跳動。**
3. **它和「當前熟練度」卡片用的是不同的分母**（見 ⑥），兩個數字本來就不會相等，
   而且曲線那個總是比較高。

### 歷史列不能重算

`weighted_mastery` 是快照：要重建某一天的值，得知道那天有哪些觀念有列、各自多少，
而那些都沒有存下來。所以**任何 mastery 公式改版都會在曲線上留下一個階梯**，
而重算只能動 `user_concept_stat`、不能動這張表（重算用的 UPDATE 在
[`src/lib/mastery.ts`](backend_new/src/lib/mastery.ts) 的「Recomputing stored rows」）。

2026-12-10 那次改版剛好沒有留下階梯：那時這兩張表都還是空的。

---

## ④ 遺忘風險提示（訂閱）

`loadForgettingRisk`（`src/routes/analysis.ts`）。完全只讀 `user_concept_stat`
——不重播作答、不存新東西，成本是一次索引查詢，與練習量無關。

```
strengthDays = 7 × (1 + mastery/10 × 2)        // FORGETTING_BASE_DAYS、MASTERY_STRENGTH_MULTIPLIER
retention    = exp(−daysSinceReview / strengthDays)
```

Ebbinghaus 形狀：自上次作答起指數衰減，衰減速度被熟練度拖慢。

| mastery | strengthDays | 7 天後保留率 | 掉到 50% 要幾天 |
| --- | --- | --- | --- |
| 0 | 7.0 | 37% | 4.9 |
| 2（新人／PRIOR） | 9.8 | 49% | 6.8 |
| 5 | 14.0 | 61% | 9.7 |
| 8 | 18.2 | 68% | 12.6 |
| 10 | 21.0 | 72% | 14.6 |

風險等級（`riskLevelOf`）：`retention < 0.5` → 高、`< 0.75` → 中、其餘低。
排序是**按 retention 升序**，不是按最久沒練——所以一個三天沒練的弱觀念會排在
二十天沒練的強觀念前面。前端取 `riskLimit`（預設 20）筆。

兩個細節：

- `daysSinceReview` 是 `Math.floor` 的整天，且下限 0。今天剛練過 → 0 天 → retention = 1.0。
- 排序在 JS 裡做，不在 SQL：retention 要同時用 `last_attempt_at` 和 `mastery` 算，
  SQL 只能把同一條曲線再寫一次。
- `last_attempt_at` 或 `mastery` 為 NULL 的列被排除——**沒練過的觀念不會出現在這裡**
  （沒有東西可以忘記），所以這張清單永遠只含你碰過的觀念。

### 7 天這個常數出現兩次，但是兩個旋鈕

`FORGETTING_BASE_DAYS = 7`（這裡）和 `RECENT_DECAY_DAYS = 7`
（`src/lib/mastery.ts`，近期表現的衰減）目前同值，但**刻意不共用常數**：
一個是「假設多久會忘」，一個是「舊答案多久不算」。合成一個常數會讓調其中一個默默調到另一個。

---

## ⑤ 答題速度分析（訂閱）

`loadSpeedComparison`。每個科目一列，比的是**每題耗時的中位數**。

| 數字 | 怎麼算 |
| --- | --- |
| `userMedianMs` | 該使用者該科目近 **90 天**（`speedDays`）作答的 `duration_ms` 中位數 |
| `platformMedianMs` | 直接讀 `subject.duration_median_ms`，由排程 Lambda 算 |
| `deltaMs` | `userMedianMs − platformMedianMs`，但**不可比時給 null** |
| `accuracy` | 同一批作答的平均得分 × 10，顯示為 % |
| `sampleCount` | 那批作答的筆數 |

兩邊都**排除 `too_fast = true` 的作答**，所以是同一個母體。
兩邊也都用同一個線性內插百分位函式（`percentile`）——
這是刻意重複實作的：兩側用不同方法算中位數，會讓差距裡混進純粹的算術差。

`deltaMs` 在兩種情況下是 null，而不是硬給一個數字：

1. `subject.duration_median_ms` 還是 NULL（平台樣本不足 **30** 筆，`MIN_SUBJECT_SAMPLES`）。
2. 使用者自己近 90 天不到 **5** 筆計時作答（`MIN_USER_SAMPLES`）。

### 平台中位數的新鮮度

`subject.duration_median_ms` 由 `question-stat` Lambda 每天 **19:00 UTC（台北 03:00）** 重算
（`aws/cloudformation/template.yaml`）。它只挑「近 2 天有新作答」的科目來重算，
但重算時會拉**該科目的全部作答歷史**，所以它是完整統計量、不是滾動窗。
意思是：今天的練習最快明天凌晨才會反映到比較基準上，而使用者自己那一側是即時的。

---

## ⑥ 當前熟練度

`GET /api/user/stats`。科目卡 → 觀念組長條。

```
觀念組 mastery = Σ (觀念 mastery × 觀念 number_of_questions) / Σ number_of_questions
                 （範圍：該觀念組的「全部」觀念）
科目卡「平均」  = 同樣的加權平均，再跨該科目的全部觀念組（在前端 SubjectCard 算）
```

**關鍵差別：這裡沒練過的觀念算 0 分**（`masteryByConcept.get(id) ?? 0`），
而 ③ 的曲線根本不把它們放進分母。這是刻意的：

| | 沒練過的觀念 | 它在回答什麼 |
| --- | --- | --- |
| 當前熟練度（這裡） | 算 **0** | 「這個科目我掌握了多少」——含還沒碰的部分 |
| 進步曲線（③） | **不計入** | 「我練過的東西掌握得多好」 |
| 抽題（`question.ts`） | 讀 **PRIOR = 2** | 「系統對我的信念是什麼」——它要據此選下一題 |

三個數字、三個分母，都對，但不相等。**第三個 2026-12-10 才從 0 改成 2**，
前兩個刻意沒動：模型的信念不等於成績單（詳見 `src/lib/mastery.ts` 與 SELECTION.md）。

科目只在「該使用者在它底下至少有一列 `user_concept_stat`」時出現；
一旦出現，該科目的**每一個**觀念組都會列出來（沒碰過的顯示 0）。

長條（`MasteryBar`）是 `mastery / 10`，數字顯示到小數第二位（`Math.round(x*100)/100`），
遺忘風險那邊的同一個值顯示到小數第一位（`toFixed(1)`）。

---

## 熟練度本身

這一頁有四個地方印出熟練度，全部來自同一個 `user_concept_stat.mastery`，
而它的公式在 [`src/lib/mastery.ts`](backend_new/src/lib/mastery.ts)：

```
recent  = (weighted_sum + 3 × accuracy) / (decay_sum + 3)
skill   = 0.625 × accuracy + 0.375 × recent
w       = n / (n + 5)
mastery = w × skill + (1 − w) × 2
```

`recent` 那一行的 3 是 Kr（2026-12-11 加的）：久沒練之後 `decay_sum` 會塌回 1 附近，
不收縮的話回歸的第一題就等於整個 `recent`。這一頁顯示的數字因此在中斷後回來時穩定得多，
但**穩定狀態的值沒有變**。

**2026-12-10 改版前是 `0.5 × accuracy + 0.3 × recent + 0.2 × exposure`。**
對這一頁的連帶影響如下。那次改版剛好沒有任何使用者受影響（正式庫當時還沒有資料，
2026-12-11 確認），所以這三條是**下一次**改公式要預期的事，不是已經發生的事：

1. **所有顯示的熟練度數字下降。** 舊公式答對一題就是 8.455，新公式是 3.333；
   練熟的使用者從「約 0.8a + 2」降到「約 a」。
2. **遺忘風險清單變積極。** mastery 8.5 → 3.3 的使用者，`strengthDays` 從 18.9 天縮到 11.6 天，
   同樣幾天沒練，retention 掉得更快、更早被標成高風險。`MASTERY_STRENGTH_MULTIPLIER = 2`
   是在舊刻度下定的，**還沒有跟著重新校準**。
3. **進步曲線會在改版那天留下階梯。** 歷史快照不能重算（見 ③），所以階梯是永久的。
   2026-12-10 那次沒有留下階梯，只是因為當時沒有歷史列可以留。

---

## 已知的性質與缺陷

| # | 事情 | 影響 |
| --- | --- | --- |
| 1 | **整體曲線的分母每天在變** | 只含當天有作答的科目，所以換科目會讓「整體」跳動。要修得在 `buildOverallDailyMastery` 裡對缺席的科目延用前值，而不是忽略它們 |
| 2 | **「總得分率」是平均得分，不是答對率** | 標籤寫「平均正確率」。單選題上兩者相同，FILL／CLOZE 上不同 |
| 3 | **日界線在台北時間 08:00** | 連續天數與熱點圖都受影響。全線一致地用 UTC，所以不會對不起來，但凌晨練的題記在前一天 |
| 4 | **熱點圖色階是自我相對的** | 單日爆衝會讓整張圖變淡；跨使用者的顏色不可比 |
| 5 | **平台中位數有一天的延遲** | 使用者側即時、平台側每天 03:00 重算。新科目在累積 30 筆前 `deltaMs` 一律 null |
| 6 | **`MASTERY_STRENGTH_MULTIPLIER` 還是舊刻度** | mastery 的尺度在 2026-12-10 整體下移，遺忘曲線的乘數沒跟著重算 |
| 7 | **歷史快照永久不可重算** | `weighted_mastery` 是當天狀態，重建所需的資訊沒存。任何公式改版都留階梯 |
| 8 | **`user_stat_history` 沒有保留期** | `housekeep.ts` 清 `pending_reply`（7 天）和 `reply`（1 年），但不清這張表。一年後 `reply` 被清掉時，這張表的統計卡數字仍然完整——這是好事，但也意味著它只會長大 |
| 9 | **熱點圖抓 365 天、曲線只抓 90 天** | 前端的 `DATE_RANGES` 最寬 90 天，而 `progressDays` 就是從它算出來的（`PROGRESS_DAYS`）。**加一個「一年」頁籤要同時改前端常數**，否則新頁籤畫得出格子但沒有資料 |

---

## 改這一頁之前

1. **先確認你要的分母是哪一個**（見 ⑥ 的三欄表）。這一頁最常見的 bug 不是算錯，
   是把兩個不同問題的答案放在一起比較。
2. **動 mastery 公式 → 這一頁全部的數字都會變**，而且 ③ 會留下不可修補的階梯。
   先讀 `src/lib/mastery.ts` 與 POINTS.md。
3. **動取樣 → 不會直接改這一頁**，但會改使用者遇到的難度分布，間接改 mastery 與得分率。見 SELECTION.md。
4. **新增欄位到 `/analysis/overview` 要先確認它該是付費的**（AGENTS.md 有這一條）。
5. **測試**：`regression/routes/analysis.test.ts` 蓋了遺忘風險的排序與衰減、速度比較的
   可比性門檻、曲線的 carry-forward 與範圍切割；`regression/routes/user.test.ts`
   蓋了統計卡與 `/stats` 的加權（含「沒碰過的觀念組算 0」那條）。
   **沒有蓋的是**：UTC 日界線、熱點圖色階、以及 ③ 與 ⑥ 的分母差異——
   這三個都只存在於前端或兩個端點之間的關係裡，所以後端測試全綠也不代表畫面對。
