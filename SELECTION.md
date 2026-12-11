# 抽題邏輯 — `GET /api/question/adaptive`

這份文件記錄「使用者按下練習時，系統怎麼決定出哪幾題」。

寫下來的理由：這段邏輯在 [`question.ts`](backend_new/src/routes/question.ts) 的 `/adaptive` handler 裡
約 300 行，**沒有任何測試涵蓋它的選題結果**，而它同時決定了兩件表面上無關的事——
使用者會不會覺得題目難度合適，以及[每題值幾分](POINTS.md)。
`reply.ts` 一行都不碰，只改這裡的取樣，積分發放率就會變。

讀這份文件的時機：要動取樣、要動難度、要查「為什麼某些題抽不到」、
或要處理這支 handler 的效能。計分公式本身在 [`POINTS.md`](POINTS.md)，不在這裡。

---

## 一句話版

**對每個觀念，拿它自己的 `mastery` 當基準，撈「不超過 mastery 裡最難的 N 題」和
「超過 mastery 裡最簡單的 N 題」，全部倒進一個池子，然後均勻隨機抽到湊滿要求的題數。
每個觀念的 N 按它的題數比例分配，所以題庫裡題目多的觀念會貢獻較多候選、比較容易被抽中。**

兩個設計意圖疊在一起：

- **難度**跟著使用者走（每個觀念各自夾著自己的 `mastery`）。這是積分能維持在每題幾十分的唯一原因
  （`gap = mastery − 難度 ≈ 0` 時期望值最大，見 POINTS.md）。
- **觀念的出現頻率**跟著題數走（`weightedTake`，見 ⑤d）。抽題端只有均勻隨機，
  權重完全靠「進池的候選數不同」實現。

---

## 流程

輸入：`subjectId`（必填）、`examIds` / `conceptIds` / `tagIds` / `types`（可選篩選）、
`count`（要幾題，1~50，預設 1）。

```
①  決定候選觀念            conceptWeights
②  解析篩選條件            examQuestionIds / tagQuestionIds（id 集合）、typeCondition（WHERE 條件）
③  撈未作答的 pending       pendingQuestionIds
④  pending 先占名額         matchedPendingIds        ← 優先序 1
⑤  名額還有空 → 進入取樣
    ⑤a 近 7 天答過的題       recentQuestionIds（降權，不是排除）
    ⑤b 每個觀念的 mastery    masteryByConcept
    ⑤c 每個觀念的池大小      poolSizeByConcept（無篩選＝計數器；有篩選＝一支 GROUP BY）
    ⑤d 算窗寬                baseCandidateTake → weightedTake
    ⑤e 每觀念兩支查詢        lessRows（≤ mastery，難度降序）
                            greaterRows（> mastery，難度升序）
    ⑤f 分流                 candidateIds / recentCandidateIds
⑥  均勻隨機抽               candidatePool 抽完才動 recentPool  ← 優先序 2、3
⑦  新抽到的寫入 pending_reply
⑧  答案遮罩成 •••• 後回傳
```

### ① 候選觀念：`conceptWeights`

| 情況 | 行為 |
| --- | --- |
| 有帶 `conceptIds` | 只用這些觀念，**即使該觀念現在 0 題也照收**（呼叫者明確要求了）。但 ⑤c 還是會把它跳掉，所以「照收」只影響 ④ 的 pending 比對 |
| 沒帶 | 該科目**全部**觀念，但跳過 `number_of_questions = 0` 的（否則會稀釋其他觀念的 `weightedTake`） |

**它的值（題數）就是跨觀念的權重**（⑤d），但只在**沒有篩選**時直接被讀——
那時每個觀念的池大小就是它的 `number_of_questions`，不用再查。
有篩選時權重改用 ⑤c 那支聚合算出來的精確值，因為篩選會讓各觀念的占比完全不同
（那個分岔正是當初的 bug，見 ⑤d）。

`conceptWeights.size`（觀念**個數**，不是題數）另外餵 `baseCandidateTake`；
值的加總 `totalQuestions` 只當 `> 0` 的守衛。

> 2026-12-10 之前，權重讀的是 `allowedIds.length`——直接數 `question_concept` 的列，
> 所以把題組的子題和停用的題也算進占比。現在兩條路都不含子題，`enabled` 則只有有篩選的那條
> 算得進去。這是這次改動唯一動到**抽題結果**的地方，見「成長曲線」。

### ② 篩選條件

- `examIds` → `question_exam`，解析成 **id 集合**
- `tagIds` → `question_tag`，解析成 **id 集合**
- `types` → `question` 自己的欄位，直接當成一個 **WHERE 條件**（`typeCondition`）

試卷和標籤解析成 Set 而不是直接 JOIN，是因為同一題可能同時命中多個試卷／標籤，
Set 才不會重複計算；而且 ④ 的 pending 比對需要這些 id。它們的大小跟著**使用者選了多少東西**走
（一份試卷幾十題），不是跟著題庫走。

題型不需要 id 集合：它是被服務那一列自己的欄位，所以和 `/question/count` 一樣直接塞進 WHERE。
2026-12-10 之前它也被物化成 id 集合（該科目全部符合題型的頂層題），理由是 pending 比對和池大小
都只認 id——現在 pending 讀自己那列的 `type`、池大小在 SQL 裡算，兩個理由都不成立了。

### ③④ pending：最高優先序

`pending_reply` 是「已經發給這個使用者、但他還沒作答」的題。存在的理由：客戶端慢或重整時，
同一份練習不該換成不同的題目。

pending 仍然要通過**這次請求的**篩選條件和觀念條件才會被取用——否則上一場試卷 A 的殘留會跑到
這場試卷 B 來，而且還占掉名額。不符合的 pending 留在表裡繼續 pending（它同時也被排除在候選池外），
下次在它該出現的地方才會被撈回來。

`matchedPendingIds.slice(0, count)`，所以 pending 夠多的話整份練習都是舊的。

### ⑤a 近 7 天：降權，不是排除

近 7 天在這個科目答過的題 → 丟進 `recentCandidateIds`，只有在新鮮候選不夠時才拿來墊。
題組的作答記在**子題**上（`reply.parent_id` 指回題組），所以這裡用 `parentId ?? questionId`
收斂到題組本身——那才是抽題服務的單位。

### ⑤d 窗寬：`weightedTake`

```
baseCandidateTake = 觀念個數 × (5 + ceil(近7天答過的題數 / 2))
weightedTake      = max(1, ceil(baseCandidateTake × (該觀念篩選後的題數 / 全部篩選後的題數)))
```

觀念大小平均時，`weightedTake ≈ 5 + ceil(近7天題數 / 2)`。

**用意：這是跨觀念的隱形權重，不只是候選數的上限。** 抽題端（⑥）是均勻隨機、沒有任何加權，
所以「某個觀念該被抽得多一點」唯一的實現方式就是**讓它貢獻更多候選進池**。
`weightedTake` 按題數比例分配名額，於是題目多的觀念在池子裡占比大、比較容易被抽中；
題目少的觀念占比小。

這讓**題庫的題數分布本身成為一個產品旋鈕**：出題者在某個觀念出得多，那個觀念就會被多練。
它是編輯決定，不是隱藏的演算法行為——想調整某觀念的出現頻率，就調它的題數，
不需要動這支程式。

實現上有三處偏離「純比例」，都偏向小觀念：

| 來源 | 效果 |
| --- | --- |
| `Math.ceil` | 向上取整 |
| `Math.max(1, …)` | 比例算出來不到 1 的觀念仍保底 1 題（每個方向），所以極小的觀念不會完全消失 |
| 難度帶的供給 | 一個觀念實際貢獻的是 `min(weightedTake, 帶內有幾題)`。題多但難度全都離使用者很遠的觀念，貢獻會低於它的名額 |

所以真正的抽中機率是「題數比例 → 向上取整並保底 → 再被難度帶能供應的題數截斷」。
另外跨觀念的候選是倒進同一個 Set（⑥），一題掛兩個觀念只進池一次，
所以觀念之間重疊愈多，這個權重被稀釋得愈多。

另外兩件要記住的事：

1. **窗寬與題池大小無關。** 一個觀念有 10 題或 600 題，候選都只有 `2 × weightedTake` 題。
   權重是「觀念之間的相對占比」，不是「每個觀念的覆蓋率」——這兩件事被同一個數字決定，
   是缺陷 1 的根源。
2. **`+ 近7天/2` 是防餓死的機制，而且有效。** 答了 r 題之後窗寬變成 `10 + r`，長得比 r 快，
   所以連續練的人永遠有新鮮候選。代價是**停練 7 天後窗會縮回 10 題**。

分母用「篩選後」的池而不是 `conceptWeights` 的題數，是 2026 年修掉的一個 bug：
試卷 A 只有 3 題、都落在一個占全科 203 題中 3 題的觀念裡，share 算成 3/203、
`weightedTake` 變成 1——使用者挑了一份 3 題的試卷、要 5 題，只拿到 1 題。

### ⑤e 兩支查詢：夾著 mastery

每個觀念跑兩支，都 `JOIN question_concept ON question_id = question.id AND concept_id = ?`
（PK 精確查找），共同條件 `servableConditions` 是
`parent_id IS NULL AND enabled = 1 AND subject_id = ?` 再加上篩選（題型進 WHERE、
試卷／標籤各一個 `id IN`）。同一組條件也餵 ⑤c 的池大小聚合，所以占比和 `LIMIT`
不可能算在不同的集合上：

| | 條件 | 排序 | 取 | 意義 |
| --- | --- | --- | --- | --- |
| `lessRows` | `adjusted_difficulty <= mastery` | 難度**降**序 | `weightedTake` | 「我能應付的裡面最難的」 |
| `greaterRows` | `adjusted_difficulty > mastery` | 難度**升**序 | `weightedTake` | 「超過我的裡面最簡單的」 |

- 讀的是 **`adjusted_difficulty`**（會隨作答漂移），不是作者填的 `difficulty`。
- `mastery` 查不到時預設 **0**，所以全新使用者的 `lessRows` 是空的，候選全部來自 `greaterRows`
  升序——**最簡單的題就是新人的第一批**。
- `enabled = 1` 這個審核閘刻意放在候選查詢裡而不是最後的挑選，這樣一題被停用的題不會擠掉
  一題它本來在難度上贏不過的、已啟用的題。
- 這兩支**沒辦法合批**：JOIN 的觀念、比較的 `mastery`、`LIMIT` 都是逐觀念不同的，
  而 MySQL 沒有 per-partition LIMIT。所以這裡是 `2 × 觀念數` 支查詢，
  現在它是這支 handler 的固定成本主項（見「成長曲線」）。

### ⑥ 隨機：池內均勻，沒有加權

兩個方向、所有觀念的候選**倒進同一個 Set**（所以一題掛兩個觀念不會有雙倍機率，
但它有兩次「進得了池」的機會），然後 `pickRandom` 均勻取、取後從陣列移除（一次請求內不重複）。

**池內每一題機率相同**，和它離 `mastery` 多遠無關。所有加權都已經在 ⑤d 發生了：
每個觀念貢獻的候選數不同（按題數比例），這就是「題多的觀念比較容易被抽中」的實現方式。
這裡刻意不再加權，兩層混在一起會很難推理。

要注意的是這個權重**只看題數，不看使用者的弱點**：mastery 低的觀念不會因此多拿名額。
adaptive 只體現在「每個觀念的窗心在它自己的 `mastery`」。想要「弱點加強」的話，
⑤d 的 `weightedTake` 是唯一該動的地方——而那會同時改變難度分布，所以會動到積分發放率。

填不滿 `count` 時就回傳比要求少的題數，不會報錯。

### ⑦⑧ 收尾

新抽到的題寫進 `pending_reply`（pending 來的那些本來就在表裡）。
回傳前答案被遮成等長的 `•`——保留「有沒有答案」的真假值和 FILL 的空格數，但不洩漏內容。
歷史與複習端點給的是真答案，這支不能給。

---

## mastery 從哪裡來

不在這支程式裡。公式在 [`src/lib/mastery.ts`](backend_new/src/lib/mastery.ts)，
由 `reply.ts` 在每次作答時寫進 `user_concept_stat.mastery`（全站唯一的寫入者）。
抽題只讀這個值：

```
recent  = (weighted_sum + 3 × accuracy) / (decay_sum + 3)   // 3 = Kr
skill   = 0.625 × accuracy + 0.375 × recent     // 都是 0–10 的得分
w       = n / (n + 5)                            // n = attempt_count
mastery = w × skill + (1 − w) × 2                // 2 = PRIOR
```

**mastery 不是「實力」，是「對實力的估計」**：`skill` 是作答說了什麼，`w` 是這句話被相信多少。
`accuracy` 是終身平均分；`recent` 是衰減後的近期平均分（每 7 天衰減到 1/e，**半衰期約 4.85 天**，
不是 7 天），再往 `accuracy` 收縮 Kr=3 個「衰減後題數」的份量。兩者比例維持 5:3。

收縮是 2026-12-11 加的：中斷之後 `decay_sum` 會塌回 1 附近，不收縮的話回歸的第一題**就等於**
整個 `recent`，於是一次擲硬幣決定 3.27 分的 mastery（6.06 對 2.79）。Kr=3 把擺幅壓到 1.11。
收縮目標取 `accuracy` 而不是 PRIOR，所以近期證據薄的時候是趨勢項閉嘴，不是倒退成新手。
**對穩定狀態沒有影響**——持續練習的人 `recent ≈ accuracy`，收縮是恆等運算，所以 POINTS.md
的發放率與捐款數字不受影響（已驗算）。

**2026-12-10 改版。** 在那之前第三項是獨立的 `0.2 × exposure`（題數的 log 曲線，20 題飽和在 10），
造成三件事，新形式一次修掉：答對一題 mastery 就跳到 8.455；答錯 20 題 mastery 反而漲到 2.0
（exposure 只會往上）；練熟的使用者穩定在 `0.8a + 2` 附近，系統性高估約 2 格。
舊版的 `exposure` 把「練了多少」當成實力的一部分，新版把它當成對實力的信心。

四個對抽題有直接影響的性質：

- **沒有紀錄的觀念讀 2.0，不是 0**（`question.ts` 的 `?? MASTERY_PRIOR`，同日改）。
  讀 0 會與寫入端矛盾：第一題答錯存進去是 1.67，於是答錯會把窗口往**上**推。
- **2.0 是起點，不是下限。** shrinkage 只在證據少的時候把估計拉向 PRIOR；證據一多就讓 `skill`
  說話，所以持續答錯的人會**穿過** 2.0 往下掉。全錯時 mastery 就是 `10 / (n + 5)`：
  第 5 題掉到 1.0、第 20 題 0.4、第 100 題 0.095，沒有下界（只趨近 0）。
  **舊公式反而有下界**：`0.2 × exposure` 在 n ≥ 20 時把全錯的人托在 2.0 且只升不降。
  兩者在 n ≈ 4~5 交叉，之後新公式一路更低。所以難度 1~2 那批題的出口沒有關閉，反而變寬了，
  只是領到的人換了：從「每個新人」換成「已經證明自己需要它的人」。
- **真正改掉的是新人第一批題的難度**。mastery 0 時 `lessRows` 是空的，候選全來自升序分支、
  從難度 1 開始；mastery 2.0 時 `lessRows = adjusted_difficulty <= 2` 降序，於是難度 2 排在
  難度 1 前面（缺陷 1 的窗寬一旦被難度 2 那組吃滿，難度 1 就輪不到）。
  也就是說新人的入門題從「題庫最簡單的」變成「難度 2 附近的」。這是 PRIOR = 2 的本意。
- **mastery 永遠不會到 10**（`w < 1`），所以缺陷 8 的上界端被推遠了，但沒有消失。

每題分數與捐款金額怎麼跟著動，在 [`POINTS.md`](POINTS.md)：穩定狀態下 **每題分數 = 10 × mastery**，
而 **可負擔捐款 ≈ 4,200 ÷ 每題分數**，所以這三行公式直接連到一個已定案的新台幣數字。
使用者在學習分析頁上看到的熟練度（以及它的三種不同分母）在 [`ANALYSIS.md`](ANALYSIS.md)。

---

## 已知的性質與缺陷

| # | 事情 | 影響 |
| --- | --- | --- |
| 1 | **窗寬 `2 × weightedTake` 與題池大小無關** | 難度分散的大觀念裡，離 mastery 較遠的題抽不到。mastery 8、take 5、難度 1~10 各 6 題的觀念：5 個名額全被難度 8 那組吃掉，難度 1~7 的 42 題一題都出不來 |
| 2 | **平手組沒有隨機 tiebreak** | `adjusted_difficulty` 建題時等於整數 `difficulty`，而漂移權重是 `min(1, attemp_count/1068)`，極慢。所以未作答的題大量平手，而 `ORDER BY ... LIMIT` 在平手組裡挑哪幾題是未指定的、且很可能每次都同一批 |
| 3 | **平手不會自己解開** | 被抽到過的題拿到獨特的 double 值而脫離平手組；**停在整數的正好是抽不到的那群**。而且分數高的題 `adjusted_difficulty` 微幅下降，在升序方向排得更前面 → 常客愈排愈前 |
| 4 | **題組的 `attemp_count` 永遠是 0** | `reply.ts` 只對被作答的列加 1，而題組作答的是子題；題組 parent 只有 `adjusted_difficulty` 被重算成子題平均。所以任何「用 `attemp_count` 判斷冷題」的規則都會給題組永久最高優先權 |
| 5 | **冷啟動要 ~153 次作答才校正一格** | `weight = n/1068`。一題作者填 1、實際難度 8 的題，要把 `adjusted_difficulty` 推到 2 需要約 153 次作答。每個新人大約只貢獻 1 次 |
| 6 | **admin 改 `difficulty` 不動 `adjusted_difficulty`** | 刻意的（它是漂移值不是種子值），但後果是：改難度在該題被抽中一次之前完全不影響它的位置，而它抽不中的原因就是那個舊值。第一次作答時 `(1−w) × difficulty` 會把它拉到新難度附近 |
| 7 | **跨觀念分配按題數，不按弱點** | 題多的觀念被抽得多，這是刻意的（⑤d 的隱形權重），出題者用題數控制。但它的另一面是：使用者弱的觀念不會被多練，`mastery` 只影響難度、不影響配額 |
| 8 | **兩端是單邊的** | mastery 2.0（新人的起點）→ 候選幾乎全部比他難；mastery 趨近 10 → 全部比他簡單。POINTS.md 的「gap≈0」只在中段成立。2026-12-10 後新人的起點從 0 變成 2.0，但那不是下限（全錯的人會穿過它掉到 `10/(n+5)`，比舊公式托在 2.0 的行為更低），上界則不再真正到 10 |
| 9 | **弱者拿到的題比他該拿的難，強者拿到的比他該拿的簡單** | 不是取樣的 bug。穩定條件是「拿到的分數＝拿到的難度」，而實力相當的題只給 5 分，所以唯一不偏的能力是 5，其他人被往 5 拉：真實能力差被壓成約七成（`mastery ≈ 5 + 0.70 × (a − 5)`）。a=3 穩定在 3.62（高報 0.62、題目偏難），a=9 穩定在 7.69（低報 1.31、題目偏易）。推導見 POINTS.md「為什麼不動點不是真實能力」 |

### 成長曲線：2026-12-10 改過一次

**改之前**，`weightedTake` 的 `LIMIT` 守住的是最便宜的那一段。有兩支查詢的成本跟著整個題庫走，
跟這次請求要幾題無關：

- `conceptLinkRows`：整個科目的 `question_concept` 全部撈進 Lambda 記憶體，**每次請求都跑**，
  只為了組出每個候選查詢的 `id IN (...)` 和算池大小。
- `typeQuestionIds`：用 `types` 篩選時，撈該科目全部頂層題的 id。而題型篩選很粗，通常命中大半個題庫。

**改之後**：

| 需求 | 現在怎麼做 |
| --- | --- |
| 「這題屬於這個觀念」 | 候選查詢 `JOIN question_concept`（PK 是 `(question_id, concept_id)`，逐列精確查找），不再有 id 清單 |
| 無篩選時的池大小 | `concept.number_of_questions`，`conceptWeights` 已經有了，**零查詢** |
| 有篩選時的池大小 | 一支 `GROUP BY` 聚合，最多一列一個觀念；篩選的 id 集合讓它便宜 |
| 題型篩選 | 直接進候選查詢的 `WHERE`（type 是欄位），pending 比對讀 pending 自己那列的 `type` |

量過的結果（本機 Docker MySQL、20 個觀念、mastery 5.5、take 5、難度與觀念不相關的合成題庫，
各 20 次取中位數）：

| 科目題數 | 舊 | 新 | 搬回 Lambda 的列數 |
| --- | --- | --- | --- |
| 6,000 | 77.1 ms | **36.6 ms** | 6,200 → 200 |
| 24,000 | 227.0 ms | **73.7 ms** | 24,200 → 200 |

斜率從每千題 8.3 ms 降到 2.1 ms（約 1/4），固定成本約 24 ms——那是 40 支查詢的往返，
也就是 `2 × 觀念數` 的 N+1，現在它才是主要項。

**沒有變成完全不隨題庫成長**，原因值得記著：候選查詢的執行計畫由優化器選，而它選的是
**從 `question_concept` 驅動**（`concept_id` 覆蓋索引掃出該觀念的全部題，再逐列回 PK 查 `question`），
不是沿 `idx_subject_difficulty` 走到湊滿 `LIMIT` 就停。所以每支候選查詢的成本是
`O(該觀念的題數)`，不是 `O(take)`。

用 `/*+ JOIN_ORDER(q, qc) */` 可以逼它走難度索引，但那條路有自己的最壞情況：量過一次
（難度與觀念高度相關的合成資料）要掃 12,010 列、29 ms 才湊滿 5 題——因為該觀念的題全擠在
難度刻度的一端，反向走難度索引要先經過所有不屬於這個觀念的題。兩個計畫的最壞情況是互補的，
所以**現在刻意不下 hint**，讓優化器自己選；`question_concept` 驅動的那個至少被該觀念自己的
題數綁住，不會被整個科目綁住。真的需要固定上限時，下 hint 要寫原始 SQL（Drizzle 的 builder
送不出優化器提示），而且要連最壞情況一起量。

**順便改掉的計數語意**，這是一個會動到積分發放率的改動，不是純重構：
舊的 `allowedIds.length` 直接數 `question_concept` 的列，所以把**題組的子題**、
**停用的題**、理論上還有**別科目的題**都算進某個觀念的占比裡。
`createOneQuestion` 維護 `number_of_questions` 時的註解正好說了不該這樣
（「counting the children would inflate that concept's share of the candidate pool by the
size of the group」），所以舊碼在做它自己註解要防的事。現在無篩選走那個計數器、
有篩選走精確聚合，兩者都不含子題。**題組多或待審題多的觀念，占比會比以前小**，
`weightedTake` 跟著變，難度窗跟著變，每題分數跟著變——幅度取決於題庫裡題組的比例。

計數器唯一不知道的是 `enabled`：某個觀念的題大多還沒啟用時，它的占比會偏高，
多出來的 `LIMIT` 是空轉（候選查詢本身還是會拒絕停用的題），代價只是鄰居的名額被稀釋。
題目建立時就是啟用的，所以這是例外而非常態；有篩選的請求拿到的是精確值。

剩下兩個仍然會隨請求範圍成長的 id 集合是 `examQuestionIds` 和 `tagQuestionIds`——
它們的大小跟著**使用者選了多少東西**走（一份試卷幾十題），不是跟著題庫走，
這是個可以接受的界線。要連它們一起拿掉就得改成 `EXISTS`，而 pending 比對也要跟著改讀自己的連結。

---

## 相關的生命週期

| 表 | 清理 | 在哪 |
| --- | --- | --- |
| `pending_reply` | 7 天（抽到沒答就是練習被放棄了） | `lib/housekeep.ts` |
| `reply` | 1 年 | 同上。**`question.attemp_count` / `scoring_total` 不會跟著減**，所以 `adjusted_difficulty` 依據的計數會比資料本身活得久 |

降權窗（7 天）和 `pending_reply` 的保留期（7 天）是同一個數字，但它們是兩個獨立的常數。

---

## 改這支程式之前

1. **先讀 [`POINTS.md`](POINTS.md)。** 改取樣就是改積分發放率，`reply.ts` 不用動也會變。
   難度分布改變 → `gap` 偏離 0 → 每題分數下降，這是直接的因果。
2. **判斷你的改動會不會動到 `gap`。** 平手組內的隨機化**不會**（平手代表 `adjusted_difficulty`
   相同，`gap` 不變），是唯一能改覆蓋率而不重算積分的改法。加寬窗**會**。
3. **量過再決定效能改動**：

```sql
-- 每個科目的 link 列數（現行每次請求都搬這麼多）與觀念數
SELECT cg.subject_id, COUNT(*) AS links, COUNT(DISTINCT c.id) AS concepts
FROM question_concept qc
JOIN concept c ON c.id = qc.concept_id
JOIN concept_group cg ON cg.id = c.concept_group_id
GROUP BY cg.subject_id;

-- 難度分布（決定「平手組隨機化」有多少效果：愈集中愈有效）
SELECT subject_id, FLOOR(adjusted_difficulty) AS d, COUNT(*)
FROM question WHERE parent_id IS NULL AND enabled = 1
GROUP BY subject_id, d ORDER BY subject_id, d;

-- 從來沒被抽到過的題（冷庫存）
SELECT subject_id, COUNT(*) FROM question
WHERE parent_id IS NULL AND enabled = 1 AND attemp_count = 0
GROUP BY subject_id;
```

   第三支查詢對題組無意義（缺陷 4）。

4. **有測試會擋你，但擋不住全部。** `regression/routes/question.test.ts` 的 `GET /adaptive`
   有 15 個案例，涵蓋 pending 的穩定性與越界、試卷／題型篩選、小試卷不被
   `weightedTake` 餓死（就是那個 3 題試卷的 bug）、新鮮優先於七天內答過、停用的題不出、
   以及湊不滿時不報錯。**沒有涵蓋的是**：平手組挑中誰、候選池相對於 `mastery` 的組成、
   `weightedTake` 的算術本身。所以改排序或改窗寬，整套測試會全綠。

   要補，`weightedTake` 的算法和「候選池怎麼組出來」是最值得先包成純函式的兩塊——
   把查詢結果餵進去就能單獨測。

---

## 待決

| 項目 | 狀態 |
| --- | --- |
| 平手組隨機化 | 未做。效果取決於難度分布，愈集中愈有效；不影響積分發放率 |
| 冷題保底名額 | 未做。冷題抽不到的原因是**平手**不是難度低（缺陷 2/3：未作答的題停在整數 `adjusted_difficulty`，平手組裡挑誰未指定且很可能每次同一批），所以它們散布在 1~10 整個難度帶上，不是「底層那批」——mastery 改版與這件事無關。建議是每次請求保留 1 個名額給 `attemp_count = 0` 的題，而不是全面優先——全面優先會把「校準未驗證難度」的成本集中在一個使用者身上。**做之前要先修缺陷 4** |
| 題組 `attemp_count` 聚合 | 未做。這是現況就存在的資料缺口，與上面兩項獨立，可以單獨先修 |
| ~~mastery 公式改成 shrinkage~~ | ✅ 2026-12-10 完成。`w × skill + (1−w) × PRIOR`，K=5、PRIOR=2，無紀錄的觀念也讀 PRIOR。既有資料可原地重算，不必重播作答（mastery 是那四個累加量的純函式；UPDATE 連同它的 DECIMAL 陷阱記在 `src/lib/mastery.ts` 的「Recomputing stored rows」）。**這次不必跑**——2026-12-11 確認正式庫的 `user_concept_stat` 還是空的。POINTS.md 的發放率與捐款表已重算 |
| ~~`conceptLinkRows` 改 JOIN~~ | ✅ 2026-12-10 完成。連 `typeQuestionIds` 一起拿掉。斜率降為 1/4，見「成長曲線」。**它確實動到了占比的計數語意**（不再含題組子題與停用題），所以積分發放率有變，幅度取決於題庫裡題組的比例 |
| N+1：`2 × 觀念數` 支候選查詢 | 未決。現在是固定成本的主要項（20 個觀念約 24 ms）。沒有 per-partition LIMIT 可以合批，要省就得改成一支 UNION ALL 或下 hint 走難度索引 |
| 窗寬要不要跟題池走 | 未決。`take` 改成 `max(5, ceil(池大小 × k))` 會提高覆蓋率但壓低每題分數，要連 POINTS.md 的表一起重算 |
| `conceptWeights` 改名 | 2026-12-10 之後它的值在無篩選時**真的**就是權重了，所以這個名字沒那麼糟；但它同時還兼著「候選觀念清單」和 `.size` 兩個身分。叫 `conceptQuestionCounts` 仍然會更誠實 |
