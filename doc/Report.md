# RV32I 5-stage Pipeline CPU 報告

## 目錄

1. [規格](#1-規格)
2. [CPU layout](#2-cpu-layout)
3. [設計與運作](#3-設計與運作)
4. [除錯與測試](#4-除錯與測試)
5. [AI 的使用方式](#5-ai-的使用方式)
6. [下一版](#6-下一版)
7. [心得](#7-心得)
8. [附錄](#8-附錄)

---

## 1. 規格

### 1.1 指令

| 類型 | 指令 |
|---|---|
| R | `add` `sub` `and` `or` `slt` |
| I | `addi` `slli` `lw` |
| S | `sw` |
| B | `beq` |
| J | `jal` |

> NOTE:
> - decoder 對 load / store / branch 不檢查 `func3`，所以 `lb`、`sh`、`bne` 這類指令不會報錯，而是被當成 `lw`、`sw`、`beq` 執行。
> - 未知的 opcode 所有控制訊號為 0，效果等同 nop。

### 1.2 Memory map

| 位址 | 大小 | 用途 | data memory | fetch memory |
|---|---|---|---|---|
| `0x000` ~ `0x3ff` | 1K | MMIO | RW | 非法 |
| `0x400` ~ `0x7ff` | 1K | RAM | RW（經 D-cache） | 非法 |
| `0x800` ~ `0xfff` | 2K | instruction memory | 非法 | R（經 I-cache） |

非法存取目前沒有 exception，處理方式是讓 pipeline 繼續走，避免卡死：

- 非法 data memory 行為：寫入忽略，讀到 0。
- 非法 fetch memory 行為：拿到 0，等同 nop。

> NOTE: 沒有對齊的存取行為未定義。

### 1.3 MMIO

| 位址 | 裝置 | 說明 |
|---|---|---|
| `0x100` ~ `0x103` | LED（16 bit） | `sw` 寫入低 16 bit |

讀任何 MMIO 位址都會回傳 LED 的值；寫入 LED 以外的位址會被忽略，這是暫時的作法，
目前沒有 system bus，也只有一個裝置。

```
# led 位置： 0x100 ~ 0x103
addi t0, zero, 0x100       # t0 = 0x100
addi t1, zero, 0b10000001  # 點亮第 7 和 0 個 led 燈
sw t1, 0(t0)  # 寫入對應位址
```

### 1.4 記憶體與 cache

| | I-cache | D-cache |
|---|---|---|
| 容量 | 128B | 128B |
| 組織 | direct-mapped，8 個 block | 2-way，4 個 set |
| block | 16B（4 word） | 16B（4 word） |
| 寫入 | 唯讀 | write-back、write-allocate，沒有 dirty bit |
| miss 的 stall | 3 cycle | 3 cycle；需要寫回時 5 cycle |

底下是一顆 4KB 的 dual-port BRAM（512 x 64 bit），port A 給 I-cache，port B 給
D-cache。

讀取資料在下一個 clock 才回來這是 xilinx vivado bram 的限制，在這裡我們完整的模擬出來。
> 文件與行為根據你當前使用的 vivado 為主，這邊附上 [其他文章參考](https://fpga.eetrend.com/content/2022/100560941.html)。

> 為什麼 D-cache 沒有 dirty bit？ 因為當初的我覺得麻煩，所以沒有實做。

### 1.5 其他

- 時脈：pipeline register 用 posedge，register file 在 negedge 寫入，見 [Structural hazard](#structural-hazard)
- 初始狀態：PC = `0x800`，register 與 cache 清為 0
- 沒有 reset 訊號

---

## 2. CPU layout

![Cpu 方塊圖](cpu.jpg)

- 白線：data line
- 藍線：control single
- 綠線：hazard unit single

| Stage | 做什麼 | 主要模組 |
|---|---|---|
| Fetch(F) | 取指令、算 PC+4 與 PC+imm、decode 控制訊號、預測 next PC | `Instr_memory`（`I_cache`）、`Sext`、`Controller`、`Branch_prediction` |
| Decode(D) | 讀 register file | `Register_file` |
| Execute(E) | forwarding、ALU 運算、判斷 `beq` 是否成立 | `ALU` |
| Memory access(M) | 讀寫 RAM 或 MMIO | `Data_memory`（`D_cache`、`MMIO_handler`） |
| Write back(W) | 選擇寫回的值，寫入 register file | |

`pipeline_hazard_handler` 橫跨所有 stage，決定每一級要 stall、flush 還是 forwarding。

---

## 3. 設計與運作

專案是暑假的時候開始寫的，原本在 Xilinx Vivado 上開發（`riscv_pipelineCpu/`），使用 Vivado 的 Block
RAM IP。之後移植到 Verilator：

1. 把 BRAM 移到 `Cpu` 外面，用 C++ 的 `Bram` 模擬「下一個 clock 才回傳」的行為
   （`module/bram.h`）。
2. 由小到大補單元測試：BRAM、ALU、register file、I-cache、D-cache、branch
   prediction、hazard unit。
3. 整合測試，以及測試過程中找到的 bug 修正。

### 3.1 Branch Prediction 的設計

![Branch_prediction schematic](images/branch_prediction.png)

Controller 放在 F，而不是 D 的理由是因為 PC+4 需要在 F 階段就完成，因此 Branch Prediction 就必須要在 F 階段就要完成預測。

Branch Prediction 所需內容包含：
- 當前指令是不是 brcnch？ 決定是否要啟動 Branch Prediction，否則 PC+4。
- 當前指令是不是 jump？ 立刻算出位址，跳到正確的 PC。

> NOTE: 邏輯上來說，jump 永遠都不會預測錯誤。

因此 Controller 也一起移動到 F 而不是 D，因為 Branch Prediction 需要 Controller 提供的訊號，
  判斷是不是 Branch 或者 Jump。同時解析 imm 立刻算出地址並且更新 PC。

> NOTE: 把整個 Controller 前移不是最好的選擇，我認為可以改成解碼部份，減少線材與 register 儲存的消耗。

在 F 階段，把算好的 PC+4 和 PC+imm 一路帶到 E。
當預測錯誤時只要依實際結果二選一，不需要第二個加法器。

> NOTE: 這種設計是否耗掉我不清楚，理論上對於 Register(Flip-Flop) 而言，用越多越耗電。
> 這是一個取捨問題。

#### 證明： Branch Prediction 永遠行為正確

「行為正確」指的是：不論猜得準不準，最後執行完的指令都和程式的實際路徑相同。猜錯
只影響效能。

問題在於，F 用當下的 FSM 狀態做預測，但 `mispredict` 是幾個 cycle 後在 E 用那時的
狀態判斷。如果中間預測方向變了，E 就會搞錯當初猜的是什麼。

FSM 只能在相鄰狀態間移動，所以窮舉目前狀態與實際結果即可：

| 目前狀態 (預測) | 實際 taken | 實際 not taken |
|---|---|---|
| 0 (taken) | 0，猜對 | 1，猜錯，方向不變 |
| 1 (taken) | 0，猜對 | 2，猜錯，**方向翻轉** |
| 2 (not taken) | 1，猜錯，**方向翻轉** | 3，猜對 |
| 3 (not taken) | 2，猜錯，方向不變 | 3，猜對 |

要檢查這類系統沒有 bug，重點是讓某些事情是確定的：
- 當前 state 永遠是上一次 PC 的決定

如此，算出來的 mispredict 永遠和上一次 PC 有掛勾。
更詳細的說明略過，有興趣可以閱讀相關代碼。

另外兩個前提：

- 每個 `beq` 只更新 FSM 一次：D-cache miss 停住時，`branch_stall` 會擋住更新
- 被丟掉的指令不會更新 FSM：flush 後的 bubble `branchE = 0`

### 3.2 Pipeline hazard 的處理

Pipeline hazard 被拆解成經典的三類：

| 類型 | 遇到的情況 | 處理方式簡述 |
|---|---|---|
| Data hazard | RAW：要讀的值前面的指令還沒寫回 | forwarding 或 stall |
| Structural hazard | register file 同時讀寫、cache miss | write-first 或 stall |
| Control hazard | `beq` 到 E 才知道結果 | branch prediction 或 flush |

#### Data hazard

觀察 pipeline 的架構，資料在 E 階段後基本上就固定了，語意上來說它執行完了。
我們只需要將 M、W 的資料往前搬動，就可以趕上 E 階段。

因此 Data hazard 的 forwarding 邏輯主要都是把資料傳遞到 E 階段，以下是幾個需要考慮的點：

- M 的指令比 W 新，所以 M 優先
- `x0` 不能 forward

Load-use hazard：資料要等到 M 才有，因此只能 stall。
stall 的範圍：F 和 D，E 則是 flush（丟棄那一份資料）。

> NOTE: load-use 的判斷沒有排除 `x0`，也沒有確認 D 的指令是否真的用到 rs1 / rs2，
> 有時會多停一個 cycle。

> NOTE: jal 當時沒有設計好，後續被發現是 bug（見 [4.4 找到的 bug](#44-找到的-bug)
> 第 3 項）。`jal` 寫回的是 PC+4，但從 M forward 出去的是 ALU 的輸出，下一道指令
> 讀 `rd` 會拿到錯的值。因此才用 ALU 後面加上 mux 補上。

#### Structural hazard

**Register file**：W 要寫、D 要讀，同一個 cycle 搶同一份硬體。

做法是 write-first，經典作法是讓 clock 的行為錯開：讓寫入發生在 negedge，讀取則無所謂。

因此仔細看 Cpu layout 圖，你會看到 Register file 的 clock 有一個 bubble。

**Cache miss**：記憶體當下無法提供資料，只能 stall。

- D-cache miss：M 拿不到資料，F / D / E / M 全部停住，W 保持原值。penalty 是 3
  cycle，需要寫回時 5 cycle。
- I-cache miss：只有抓指令這件事做不下去，所以只停 F，往 D 送 bubble，已經在
  pipeline 裡的指令照常做完。penalty 是 3 cycle。

> NOTE: W 是「保持」而不是「清掉」。E 停住時可能正在 forward W 的值，清掉之後 E
> 會拿回舊值。一開始的版本就是清掉，後來才發現這個 bug (見 4.4)。

#### Control hazard

`beq` 到 E 才知道結果，F 先用預測的位址抓指令。

- 預測錯誤時 IF/ID 與 ID/EX flush
- PC 改到正確位址，代價是 2 個 cycle
- `jal` 在 F 就跳，邏輯上不需要 flush

#### 同時發生多個 hazard

這是我思考最久的地方，下文的設計精神只有兩點：
1. 讓錯誤再次發生
2. 寫入行為需要注意副作用

stall 與 flush 不能各自判斷再合起來，例如同一級同時被要求停住和清掉，結果就不
對了。因此排出優先順序，一次只採用一種：

1. D-cache miss：整條 pipeline 凍結。E 的指令沒有往前走，`beq` 還不算 resolve，
   所以也要用 `branch_stall` 擋住 Branch Prediction 的狀態更新。
2. 預測錯誤、load-use：E 裡不是 `beq` 就是 `lw`，邏輯上兩者不會同時成立。
3. I-cache miss：影響範圍只有最前面，優先度最低。

> NOTE: stall 永遠不會錯，除非其他寫入行為發生，呼應最上面的兩點精神。

### 3.3 Cache

#### 讀取

I-cache 與 D-cache 在 hit 時都停在 state 0，miss 時才會離開。

**I-cache**

| 情況 | state 變化 | stall |
|---|---|---|
| hit | 0 → 0 | 0 |
| miss | 0 → 1 → 2 → 0 | 3 |

- state 0：發現 miss，讀前半
- state 1：填入前半，讀後半
- state 2：填入後半

**D-cache**

| 情況 | state 變化 | stall |
|---|---|---|
| hit | 0 → 0 | 0 |
| miss，victim 是空的 | 0 → 3 → 4 → 0 | 3 |
| miss，victim 有資料 | 0 → 1 → 2 → 3 → 4 → 0 | 5 |

- state 0：發現 miss。victim 有資料就寫回前半，空的就直接讀前半
- state 1：寫回後半
- state 2：讀前半
- state 3：填入前半，讀後半
- state 4：填入後半

回到 state 0 之後就是 hit。

#### 寫入

只有 D-cache 能寫入。

| 情況 | state 變化 | stall |
|---|---|---|
| hit | 0 → 0 | 0 |
| miss，victim 是空的 | 0 → 3 → 4 → 0 | 3 |
| miss，victim 有資料 | 0 → 1 → 2 → 3 → 4 → 0 | 5 |

- hit：在 state 0 直接寫進 cache，不寫 BRAM
- miss：先照讀取的流程把 block 搬進來 (write-allocate)，回到 state 0 變成 hit 再寫入
- 寫進 cache 的資料，等到 block 被當成 victim 時才寫回 BRAM (write-back)

#### Miss penalty

| 情況 | 寫回 | 讀取 | 回到 state 0 | 合計 |
|---|---|---|---|---|
| I-cache miss | - | 2 | 1 | 3 cycle |
| D-cache miss，victim 是空的 | - | 2 | 1 | 3 cycle |
| D-cache miss，victim 有資料 | 2 | 2 | 1 | 5 cycle |

- BRAM bus 是 64 bit，一個 16B 的 block 要分 2 次搬。
- 最後 1 cycle 是因為資料在下一個 clock 才回來，填完才能回 state 0 判定 hit。
- 沒有 dirty bit，victim 只要有資料就寫回，即使沒被改過也要付這 2 cycle。
- 兩個 cache 各用 BRAM 的一個 port，同時 miss 時可以重疊處理。

#### 核心設計/精神

核心設計/精神：把所有人當傻瓜，包括自己

「透明」是在 OS 裡面最重要的一部分，這部份我會寫在心得中。
詳見 [心得](#7-心得)。

---

## 4. 除錯與測試

主要由 ai 推動。

### 4.1 測試分成三層

| 層級 | 位置 | 做法 |
|---|---|---|
| 單元測試 | `test/*.cpp` | 一個 module 一個測試，直接給輸入、看輸出與內部狀態 |
| 載入測試 | `test/private/` | 組譯並連結一小段程式，載入 BRAM，確認 fetch 到的指令正確 |
| 整合測試 | `app/` | 整顆 CPU 執行組語，比對 LED 的輸出序列 |

載入測試主要是避免大端緒和小端緒的問題，這邊選擇用 I cache 測試，比較單純和簡單。

單元測試測的內容：

| 測試 | 重點 | 為什麼 |
|---|---|---|
| `ALU` | 各運算，含 `slt` 的 overflow | 有號比較在 overflow 時容易錯 |
| `Register_file` | 讀寫、`x0`、寫入的時機 | 整個 pipeline 依賴 negedge 寫入 |
| `BRAM` | 讀取延遲一個 cycle | cache 的 FSM 建立在這個時序上 |
| `I_cache` | miss / hit / conflict、refill 途中位址改變 | 位址改變是實際發生過的 bug |
| `D_cache` | 替換、寫回、RLU、`req_valid = 0` | 寫回錯了資料會默默遺失 |
| `Branch_prediction` | FSM 轉移、next PC、`en = 0` | 停住時不能更新 |
| `pipeline_hazard_handler` | forwarding、優先順序、load-use | 純組合邏輯，適合列舉 |

### 4.2 整合測試

`app/Cpu.S` 每完成一個情境就用 `sw` 把結果寫到 LED，`app/Cpu.cpp` 記錄 LED 的
變化並和預期序列比對。這樣不需要看內部訊號，就能知道錯在哪一段。

涵蓋的情境：

- **指令流程**：`jal` 後立刻讀 `rd`、連續 `jal`、連續 `beq`（taken / not taken 的
  組合）、往回跳的迴圈。
- **hazard 組合**：`beq` 在 E 被 D-cache miss 停住；forwarding 遇上 D-cache miss
  （給 ALU、給 `sw` 的資料、給 `beq` 比較）。
- **資料存取**：`sw` 後 `lw`、load-use、多個 block 的讀寫。
- **邊界**：非法存取、MMIO 以外的位址、I-cache 的初始狀態。

另外有兩項直接檢查內部訊號：`jal` 不能產生 mispredict；branch 被停住的 clock，
FSM 狀態不能改變。

重點放在「組合」，因為單元測試全部通過之後，剩下的 bug 都出在兩個功能同時發生
的時候。

為了抓出沒有初始化的問題，整合測試用 `randReset(1)` 讓未初始化的 bit 是 1。
Verilator 預設是 0，剛好會把問題藏起來。

### 4.3 變異法：測試本身有沒有用

測試通過只代表「沒有失敗」。為了確認測試真的在檢查某個行為，故意把 RTL 改壞，
看測試會不會 FAIL。

| 改壞的地方 | 結果 |
|---|---|
| Branch FSM 的 10 種變異 | 單元測試全部抓到 |
| `takenE` 反相、修正位址對調、忽略 `mispredict`、FSM 方向相反 | 整合測試抓到 |
| `enE` 不看 `branch_stall` | 一開始沒抓到，補了測試後抓到 |

最後一項表示原本的連續 branch 測試雖然全過，其實沒有覆蓋「branch 在 E 被停住」。

### 4.4 找到的 bug

| # | 問題 | 症狀 | 原因 | 修法 | 怎麼發現 |
|---|---|---|---|---|---|
| 1 | I-cache 太早回報 ready | refill 還沒結束就回報 hit | `imReady` 沒有看 FSM state | 只在 state 0 回報 | 寫 I-cache 測試時【待確認】 |
| 2 | I-cache refill 填錯位置 | refill 用到新的位址 | miss 途中 PC 改變 | 鎖住 `addr_reg` | 【待確認】 |
| 3 | `jal` 後讀 `rd` 拿到錯值 | 從 M forward 到 ALU 輸出 | `jal` 的結果是 PC+4 | ALU 後加 mux | 先列為疑似問題再查證【待確認】 |
| 4 | D-cache miss 途中位址改變 | 同 2 | 同 2 | 鎖住 `addr_reg` | 先列為待實測項目【待確認】 |
| 5 | I-cache 與 LED 沒有初值 | 沒填過的 entry 可能被判成 hit | 缺 `initial` | 清為 0 | GPT 審查 |
| 6 | D-cache miss 時 forwarding 的值消失 | 拿到舊的 register 值 | 見下 | `flush_w` 改 `stall_w` | GPT 審查 |
| 7 | D-cache 讀 hit 不更新 RLU | 剛讀過的 block 可能被換掉 | 只有寫入時更新 | 讀寫都更新 | GPT 審查列為效能問題 |

**第 6 項**

原本 miss 的操作：
- W flush，其餘 stall

錯誤原因，見以下例子：
- D cache miss：stall F, D, E, M ； flush W
- W 參與 forwarding，丟到 E
- E 因為被 stall，所以 forwarding 的結果沒有被存起來
- 下一個 clock
- 因為 flush W，資料不見了
- E 此時如果要 forwarding，但是 flush W 的原因，最後失敗成為 bug

解法：
- W 參與 stall

### 4.5 其他驗證

以下做過，但程式沒有放進 repo：

- 1530 支不同 taken / not taken 排列的 branch 程式，沒有失敗。
- 請 GPT 做隨機差分測試，它回報 9000 輪、0 錯誤，涵蓋支援的指令與合法、對齊的
  存取。這個結果沒有在本地重現，且是在第 7 項修正之前的版本。

所有驗證都在 Verilator 模擬上進行，移植後沒有在 FPGA 上跑過。

---

## 5. AI 的使用方式

### 5.1 分工

| 我 | AI |
|---|---|
| CPU 的架構與 RTL 設計與撰寫 | 單元測試與整合測試的撰寫、補上更多註解 |
| 決定要測什麼、哪些問題先不處理 | 重現與分析疑似的 bug、提出修法 |
| 審查測試與結果、決定修法 | 方塊圖的初版 |
| 方塊圖的手動調整 | 註解整理、文件初稿 |

使用的工具：Claude Code（在 repo 裡讀寫程式、執行測試），以及 GPT（拿打包的原始
碼做第二次審查）。

### 5.2 實際怎麼用

- 分配 ai 的工作，例如測試只驗一個 module、預期值要手算
- 我檢查我在意的測試
- AI 交叉審查：ai 邏輯嚴謹，很適合找 bug
- 小步 commit：一個邏輯變更一個 commit，方便回頭檢查

---

## 6. 下一版

直接重新來過，下一次的 cpu 要實做雙核心、有 bus 且可以跑作業系統的版本。
預計寒假的時候執行。

---

## 7. 心得

開發的經隨在於：
1. 我要什麼？列出功能、確認邊界（功能不能無限制的增加、擴充）
2. 為這個系統建模（這很難，超級難）：
  - 職責與模塊劃分
  - MVP 不確定的地方
  - 列出限制、可能會錯的地方（i.e. `x0` 不能被改）
  - 列出系統問題、討論被列出的問題；這一步不能太深，要紀錄起來以後自己參考（TDD 的概念）
  - 透明與行為保證：把所有人包括我自己當傻子
3. 開發中：
  - 建立工作環境、自動化繁瑣的流程
  - 讓便宜的 ai 撰寫測試、找出問題：讓問題提早被發現
  - 撰寫註解，在 v1 階段不建議引入文件
  - 版本控制並且紀錄，方便回朔決策
  - 紀錄發現的問題，以免明天忘記
4. 其他
  - brief view 與 深入挖掘（這也很難！）：要找出某種工作模式，減少文件與代碼的閱讀量
    為什麼？因為人類（我）的注意力是有限的，太多資訊頭會痛。
  - 對問題建模：這個問題是否能被規約或者被某種解法支配？ / 縮小問題
  - 期望行為要被精確定義

我還在學習，特別是某些部份真的很難！

透明與行為保證在大型系統我認為尤其重要，你要把所有人當作傻子，包括自己。
舉以下例子：
- D cache 的輸入不會有變化，FSM 期間可以省略 register 存 address？

大錯特錯！在沒有明確的證明之前不能假設這種東西
要假設他會變、會錯。

只有這樣，開發出來的系統它的 bug 才會少
因為「正確性」才是第一性要求，後面的安全與優化才是後續在討論的問題。

---

## 8. 附錄

### 8.1 已知限制

- 未支援的 load / store / branch 變體會被當成 `lw` / `sw` / `beq`。
- 非法存取沒有任何回報。
- 非法的 fetch 位址仍會讓 I-cache 去讀 BRAM，可能換掉原本的內容。
- 讀任何 MMIO 位址都回傳 LED 的值。
- 沒有對齊的存取行為未定義。
- `rtl/BRAM.sv` 是空殼，目前的版本不能直接合成。
- load-use 判斷偏保守，可能多停 1 cycle。

### 8.2 指令

```sh
make help                  # 幫助
make test                  # 單元測試
make app && make run       # 整合測試
make -C test/private test  # 載入測試
make format                # clang-format
make clean
```
