# RTOS 板上面板：按鈕、開關、七段顯示器、溫度感測器

> 狀態（2026-12-13）：已完成並上板驗證（時序 setup +0.889 ns、hold +0.019 ns），結果見文末「實板驗證」。

## 目標

把 Nexys A7 的板上外設接進 FreeRTOS 設計，做成一個「板子狀態面板」：

- 七段顯示器輪流顯示 IP、溫度、開機時間、開關狀態
- 按鈕切換頁面（中斷驅動，不輪詢）
- ADT7420 溫度感測器每秒讀一次，也可以用 UDP 查詢

## 硬體（`rtos/scripts/create_hw.tcl`）

| 外設 | IP | 位址 | AXI 埠 | 中斷 |
|---|---|---|---|---|
| SW[15:0] + BTN C/U/L/R/D | `axi_gpio_panel`（雙通道輸入，含中斷） | 0x40010000 | M06 | INTC In2 |
| 七段顯示器圖樣 | `axi_gpio_seg`（雙通道 32 位元輸出） | 0x40020000 | M07 | 無 |
| ADT7420（I2C 0x4B） | `axi_iic_0`（100 kHz） | 0x40800000 | M08 | 無（輪詢） |

- `axi_interconnect_0` 的 NUM_MI 從 6 增為 9；`net_irq` xlconcat 從 2 埠增為 3 埠。
- 中斷編號：0 = AXI Timer（tick）、1 = EthernetLite、2 = 面板 GPIO。

### 七段掃描 RTL（`rtos/rtl/seg7_scan.v`）

- CPU 只寫 64 位元的段圖樣（每位數 8 位元：bit0–6 = a–g，bit7 = 小數點），掃描完全由硬體做，CPU 不必為了刷新而喚醒。
- 通道 1 = 第 3..0 位（右側），通道 2 = 第 7..4 位（左側）。
- 時脈是 81.25 MHz 的 `ui_clk`，每位數亮 2^17 個週期（約 1.6 ms），整幀約 12.9 ms（77 Hz）。
- 每個時槽的前 1/16 全暗，避免前一位數的段殘影（ghosting）。
- 板上的陽極與段都是低態有效，反相由模組處理。

### 腳位（`rtos/constraints/rtos.xdc`）

- 腳位取自 Digilent master XDC。
- **SW[8]、SW[9] 在 bank 34（DDR2 的 1.8 V bank），必須用 LVCMOS18**，其他腳位用 LVCMOS33。
- BTN[0..4] = BTNC、BTNU、BTNL、BTNR、BTND。CPU_RESETN 仍然是重置鍵。
- `TMP_scl_io` / `TMP_sda_io` 加上 PULLUP。
- 人手操作速度的 I/O（開關、按鈕、七段、I2C）一律 `set_false_path`：GPIO 與 IIC 內部本來就會同步輸入。

### build 腳本的配合修改

- `build_hw.tcl`：一併重設 `system_seg7_scan_0_0_synth_1`，避免只改 RTL 內容時 module reference 的 checkpoint 沒被重跑。
- `finalize_hw.tcl`：時間戳檢查加入 `rtos/rtl/*.v`。

## 韌體（`rtos/firmware/panel.c`、`panel.h`）

### 任務

| 任務 | 優先權 | 作用 |
|---|---|---|
| `panel` | 2 | 等待 GPIO 中斷的 task notification（最多 100 ms），去彈跳後重畫顯示器 |
| `temp` | 2 | 開機先讀 ID 暫存器（0x0B 應為 0xCB）確認 ADT7420 存在，之後每秒讀一次溫度 |

開機橫幅變成：`tasks: blink(4) tcpip(3) net(2) rx(2) monitor(2) panel(2) temp(2) ddr(1)`。

### 中斷與去彈跳

- ISR 只做三件事：計數 `panel_irqs`、清除 GPIO 的中斷狀態、`vTaskNotifyGiveFromISR` 喚醒 panel 任務。
- 去彈跳在任務裡做：被喚醒後先等 20 ms，丟掉這段期間彈跳造成的通知，再讀取按鈕狀態並只取「新按下」的位元。
- 開關變化同樣會觸發中斷，所以開關頁也是即時更新。

### 按鈕與頁面

| 按鈕 | 動作 |
|---|---|
| R | 下一頁 |
| L | 上一頁 |
| C | 回到 IP 頁 |
| D | 顯示器關閉／開啟 |
| U | 目前未使用 |

| 頁面 | 顯示 |
|---|---|
| IP | 例如 `192.168.1.113`，超過 8 位數時往左捲動（每 400 ms 一格，間隔三格空白）；未取得位址時顯示 `no IP` |
| 溫度 | `t 25.43°C`；尚未讀到時顯示 `t----` |
| 開機時間 | `H.MM.SS`（小時最多到 9999） |
| 開關 | `S   ` 加上 SW[15:0] 的 4 位十六進位 |

點號利用前一位數的小數點，不另外佔用一個位數。

### ADT7420 讀取

- 不用 BSP 的 `xiic_l.c`，直接照 PG090 的 dynamic mode 操作 AXI IIC 暫存器，整筆讀取是一個交易：
  1. 軟體重置（SOFTR = 0xA），設定 RX_FIFO_PIRQ，CR 只寫 enable（0x1），MSMS 交給 dynamic mode 控制。
  2. 依序寫入 TX FIFO：`START | addr<<1`、暫存器號碼、`START | addr<<1 | 1`（repeated start）、`STOP | 位元組數`。
  3. 等 RX FIFO 收滿。
- 每一段等待都有 20 ms 逾時，輪詢之間 `vTaskDelay(1)`，所以 I2C 出問題也不會餓死低優先權任務。
- 從機沒有 ACK（ISR 的 TX_ERR）就回傳 NACK。
- 錯誤碼：0 = OK、1 = 匯流排忙、2 = NACK、3 = 逾時；monitor 顯示為 `temp_err=次數/最後錯誤碼`。
- 預設 13 位元模式：bit15..3 有效，每 LSB 為 0.0625 °C。換算成百分之一度：`(value >> 3) * 25 / 4`。
- 如果開機時讀不到 ID 0xCB，任務會印出狀態碼後自行刪除，其他任務照常運作。

### 除錯紀錄：Xilinx 輪詢 I2C 驅動在這塊板子上失效

1. **第一版**用 `XIic_Send`（寫暫存器指標，STOP）加 `XIic_Recv`。
   - ID 讀到 `0x10` 而不是 `0xCB`，兩個函式都回報成功。
   - `0x10` 正好是溫度的高位元組（約 32 °C）。由此判斷：位址有 ACK，但暫存器指標那個位元組實際上沒送出去，感測器回的是預設的暫存器 0。
   - 推測原因：legacy 模式在送最後一個位元組前就清掉 MSMS，控制器先送了 STOP。驅動只算「寫進 FIFO 的位元組」，所以照樣回報成功。
2. **改用 `XIic_DynInit` / `XIic_DynSend` / `XIic_DynRecv`**之後，`temp` 任務卡死，`ddr` 任務完全拿不到 CPU（`ddr_passes=0`），self-test FAIL。
3. **用 XSCT 經 JTAG 停住 MicroBlaze**：
   - PC 停在 `xiic_l.c:677`，也就是 `XIic_DynRecv` 等「匯流排變忙」的無逾時迴圈。
   - CR = 0x09：還留著上一筆的 TX 方向位元，而且沒有 MSMS。
   - SR：TX FIFO 空、BB = 0。也就是 START 加位址已經被吃掉，卻沒有產生 START。
4. **結論與修正**：
   - 不再混用 legacy 與 dynamic 驅動。改成上面那種每筆交易前先軟體重置的暫存器操作，並且一律加逾時。
   - 改完後 ID = 0xCB，溫度正常。
   - 期間 I2C 腳位也用 routed checkpoint 確認過：C14、C15，LVCMOS33，PULLUP。

工具指令（停 CPU 讀 IIC 暫存器）：`xsct -nodisp peek.tcl`，內容為 `connect; targets -set -filter {name =~ "MicroBlaze #0*"}; stop; rrd pc; mrd -value 0x40800104; con`。Linux 上沒有 `xlsclients` 時一定要加 `-nodisp`。

### UDP 溫度查詢

- 對 UDP 5001 埠送出**剛好 5 位元組的 `TEMP?`**，板子會回傳 `TEMP 25.43 C\n`；尚未讀到溫度時回傳 `TEMP none\n`。
- 其他內容一律照舊 echo。`udp_check.py` 的封包是序號加隨機資料，不會和查詢字串撞到。
- 範例：`echo -n 'TEMP?' | nc -u -w1 192.168.1.113 5001`

### monitor 每秒輸出新增欄位

```
... net=865 panel=436 temp=432 net_stage=3 udp_rx=0 udp_tx=0 udp_drop=0 temp=32.06C temp_err=0/0 sw=0000 btn_presses=0 btn_irqs=0
```

- `soak_test.py` 的正規表示式仍然相容：新增的堆疊欄位落在 `stack_free(words) (.*?) net_stage=` 的群組裡，會被一起統計。
- 這些值也可以在沒有 UART 時經 JTAG 讀取：`panel_switches`、`panel_presses`、`panel_irqs`、`temp_centi`。

### `net.c` 的小改動

- 新增 `net_address()`：DHCP 綁定後回傳 IPv4 位址（網路位元組順序），否則回傳 0，供 IP 頁使用。

## 資源

- 韌體 text 從 161584 增為 168696 位元組（改用自寫 I2C 後比用 BSP 驅動小），BRAM 使用約 220 KiB／256 KiB。
- 兩個新任務的堆疊各為 `configMINIMAL_STACK_SIZE * 2`，從 FreeRTOS heap 配置：heap 剩餘從 26556 降為 22252 位元組。

## 實板驗證（2026-12-13）

| 項目 | 結果 |
|---|---|
| 完整硬體 build | RTOS_BUILD_PASS，setup +0.889 ns、hold +0.019 ns |
| 開機 | `panel: ADT7420 ID=CB at I2C 0x4B`；RTOS_SELFTEST PASS |
| `uart_check.py --net` | PASS，tick 誤差 −0.09%，NET_READY 192.168.1.113 |
| ping | 200/200，0% loss，平均 0.55 ms |
| `udp_check.py` | 100×1024 與 600×1472 皆 PASS |
| `TEMP?` 查詢 | 回 `TEMP 32.12 C`；`TEMP!` 等其他內容照常 echo |
| 溫度 | 約 32.0–32.8 °C，`temp_err=0/0`（感測器靠近 FPGA，比室溫高） |
| 七段顯示器 | 使用者目視確認正常：IP 捲動、溫度、開機時間、開關頁，無閃爍 |
| 按鈕 | 27 次按壓，每次約 2 個中斷（按下＋放開），去彈跳後每次只算一次，換頁正確 |
| 開關 | log 看到 `0001`、`0002`、`0004`、`0003`、`0005`、`0007`、`8000`（SW0、SW1、SW2、SW15）；SW0 彈跳時 1 秒內最多 51 個中斷，讀值仍正確 |
| SW8／SW9（1.8 V bank） | 使用者表示開關都測過，但 log 中沒出現 `0100`／`0200`（有一行擷取被截斷），**未由 log 證實** |
| 約 11 分鐘後狀態 | ddr_fail 0、udp_drop 0、heap 22252 不變、stack：blink 208、monitor 867、ddr 394、net 767、panel 429、temp 432 |
| QSPI flash | 新映像（2,291,721 位元組，SPI x4、壓縮）先經 JTAG 驗證（ping 50/50、udp_check 100×1024、`TEMP?`），再 erase／program／verify 成功；從 flash 開機後 DONE=1，ping 50/50、udp_check PASS、`TEMP 31.93 C` |
| 斷電重開 | 使用者確認拔電再上電後會自己從 flash 開機 |

## 後續可做

- 用 log 補確認 SW8／SW9。
- 重跑 4 小時 soak test，確認多了兩個任務與 GPIO 中斷後仍然穩定。
- 更新 `rtos/README.md` 的任務列表與驗收表。
