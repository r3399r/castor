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
②  解析篩選條件為 id 集合    examQuestionIds / tagQuestionIds / typeQuestionIds
③  撈未作答的 pending       pendingQuestionIds
④  pending 先占名額         matchedPendingIds        ← 優先序 1
⑤  名額還有空 → 進入取樣
    ⑤a 近 7 天答過的題       recentQuestionIds（降權，不是排除）
    ⑤b 每個觀念的 mastery    masteryByConcept
    ⑤c 每個觀念的題目 id     questionIdsByConcept → allowedIdsByConcept（套篩選）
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
| 有帶 `conceptIds` | 只用這些觀念，**即使該觀念現在 0 題也照收**（呼叫者明確要求了） |
| 沒帶 | 該科目**全部**觀念，但跳過 `number_of_questions = 0` 的（否則會稀釋其他觀念的 `weightedTake`） |

**`conceptWeights` 的值（題數）幾乎沒在用。** 它只餵兩個地方：`totalQuestions`（加總後只當
`> 0` 的守衛）和上面那個跳過空觀念的判斷。進到 `baseCandidateTake` 的是
**`conceptWeights.size`（觀念個數）**，不是題數。

這不代表題數不影響抽題——**題數就是跨觀念的權重**（⑤d），只是那個權重讀的是 ⑤c 算出來的
**篩選後**池大小 `allowedIds.length`，不是這張表的值。沒有篩選時兩者相等
（`allowedIds.length == number_of_questions`，前提是那個計數器準），有篩選時才會分岔，
而那個分岔正是當初的 bug（見 ⑤d）。所以這個名字留著的是「權重來自題數」這個正確的直覺，
指向的卻不再是實際被讀的欄位。

### ② 篩選條件

三個篩選都先解析成 question id 集合（而不是直接 JOIN），因為同一題可能同時命中多個試卷／標籤，
解析成 Set 才不會重複計算；而且 ④ 的 pending 比對和 ⑤d 的池大小都需要先知道這些 id。

- `examIds` → `question_exam`
- `tagIds` → `question_tag`
- `types` → `question` 自己的欄位，但這裡**仍然要物化成 id 集合**（`/question/count` 可以直接塞進 WHERE，
  `/adaptive` 不行，理由同上）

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

每個觀念跑兩支，共同條件是 `parent_id IS NULL AND enabled = 1 AND subject_id = ? AND id IN (該觀念篩選後的 id)`：

| | 條件 | 排序 | 取 | 意義 |
| --- | --- | --- | --- | --- |
| `lessRows` | `adjusted_difficulty <= mastery` | 難度**降**序 | `weightedTake` | 「我能應付的裡面最難的」 |
| `greaterRows` | `adjusted_difficulty > mastery` | 難度**升**序 | `weightedTake` | 「超過我的裡面最簡單的」 |

- 讀的是 **`adjusted_difficulty`**（會隨作答漂移），不是作者填的 `difficulty`。
- `mastery` 查不到時預設 **0**，所以全新使用者的 `lessRows` 是空的，候選全部來自 `greaterRows`
  升序——**最簡單的題就是新人的第一批**。
- `enabled = 1` 這個審核閘刻意放在候選查詢裡而不是最後的挑選，這樣一題被停用的題不會擠掉
  一題它本來在難度上贏不過的、已啟用的題。
- 這兩支**沒辦法合批**：`LIMIT` 和 `id IN` 都是逐觀念不同的，而 MySQL 沒有 per-partition LIMIT。
  所以這裡是 `2 × 觀念數` 支查詢。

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

不在這支程式裡。`user_concept_stat.mastery` 由 `reply.ts` 在每次作答時更新：

```
mastery = 0.5 × accuracy + 0.3 × recent + 0.2 × exposure
exposure = attemp_count >= 20 ? 10 : 10 × log10(n+1) / log10(21)
```

抽題只讀這個值。兩個會讓人意外的性質：

- **答對一題就跳到 8.455**（首答分支是 `0.8 × score + 0.455`），所以使用者停留在低 mastery 的時間
  通常只有每個觀念的第一題。
- **`0.2 × exposure` 的保底是 2.0**，與實力無關。所以窗底永遠比實力該有的位置高 2 格，
  每題分數因此少約四成。是否刻意，POINTS.md 列為未決。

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
| 8 | **兩端是單邊的** | mastery 0 → 候選全部比他難；mastery 飽和在 10 → 全部比他簡單。POINTS.md 的「gap≈0」只在中段成立 |

### 成長曲線：哪些查詢沒有上限

`weightedTake` 的 `LIMIT` 守住的是最便宜的那一段。以 Q = 科目頂層題數、C = 觀念數、
L = `question_concept` 列數（通常 1.5~2 倍的 Q）計：

| 查詢 | 列數 | 隨 Q 成長 |
| --- | --- | --- |
| `conceptLinkRows`（整個科目的 link） | **L** | 線性，**無上限** |
| `typeQuestionIds`（用 `types` 篩選時） | 該科目全部頂層題 | 線性，**無上限** |
| 2C 支帶 `LIMIT` 的候選查詢 | `2C × weightedTake` | 不成長 |
| exam／tag 的 id 集合 | 篩選集合大小 | 篩選集合通常很小 |

所以題庫長大時，這支 handler 會**先死在 `conceptLinkRows`**，不是死在候選查詢。
這兩支沒有上限的查詢之所以存在，是因為候選查詢用 `id IN (...)` 表達「屬於這個觀念」；
改成 JOIN `question_concept`（PK 是 `(question_id, concept_id)`，是精確查找）就能同時拿掉
那支大撈和那些 IN list，讓整支請求變成 `O(C)` 支查詢 × `O(weightedTake)` 列。
無篩選時池大小可以直接用 `concept.number_of_questions`（`conceptWeights` 已經是這個值）；
有篩選時 link 只要撈篩選集合內的題，而那本來就小。

要注意的是：那之後 `ORDER BY adjusted_difficulty DESC, RAND()` 就不能用了——排序鍵不再是
`idx_subject_difficulty` 的前綴，MySQL 會對該觀念整個池 filesort，剛救回來的上限立刻破掉。
**「加隨機 tiebreak」和「維持查詢上限」是互斥的**，除非把隨機性放進索引
（例如加一欄建題時隨機的 `sort_seed`，索引 `(subject_id, adjusted_difficulty, sort_seed)`，
用 seek 述詞從隨機起點切進去）。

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

4. **沒有測試會擋你。** 選題結果目前零覆蓋。要加測試，`weightedTake` 的算法和
   「候選池怎麼組出來」是最值得先包起來的兩塊——它們是純函式，只要把查詢結果餵進去。

---

## 待決

| 項目 | 狀態 |
| --- | --- |
| 平手組隨機化 | 未做。效果取決於難度分布，愈集中愈有效；不影響積分發放率 |
| 冷題保底名額 | 未做。建議是每次請求保留 1 個名額給 `attemp_count = 0` 的題，而不是全面優先——全面優先會把「校準未驗證難度」的成本集中在一個使用者身上。**做之前要先修缺陷 4** |
| 題組 `attemp_count` 聚合 | 未做。這是現況就存在的資料缺口，與上面兩項獨立，可以單獨先修 |
| `conceptLinkRows` 改 JOIN | 未做。不動任何選題規則、不碰積分發放率，純粹把成長曲線壓平 |
| 窗寬要不要跟題池走 | 未決。`take` 改成 `max(5, ceil(池大小 × k))` 會提高覆蓋率但壓低每題分數，要連 POINTS.md 的表一起重算 |
| `conceptWeights` 改名 | 權重的概念是對的（題數決定觀念的出現頻率），但實現它的是 `allowedIdsByConcept` 的大小，不是這張表的值。叫 `conceptQuestionCounts` 之類的會更誠實 |
