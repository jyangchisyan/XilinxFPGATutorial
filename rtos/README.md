# Nexys A7：MicroBlaze＋FreeRTOS＋lwIP 網路＋板上面板

這是原專案的獨立擴充版本。來源在 `rtos/`，產生的 Vivado 專案、BSP、ELF 與 bitstream 放在 `build/rtos/`。
原本的 MicroBlaze／LED 專案與其他擴充版本不受影響。

## 這一版要驗證什麼

裸機版本的 LED 延遲是 busy loop，CPU 一次只能做一件事。這一版改由 FreeRTOS 排程三個 task，並加上 lwIP 網路堆疊（socket 模式）：

| Task | 優先權 | 行為 |
| --- | --- | --- |
| `blink` | 4（最高） | 每 500 ms 以 `vTaskDelayUntil()` 切換 LED[0]，即 1 Hz 閃爍 |
| `tcpip` | 3 | lwIP 核心 thread：ARP、DHCP、ICMP、UDP 與所有 lwIP timer |
| `net` | 2 | 協商 PHY，接著以 BSD socket 提供 UDP echo（port 5001） |
| `rx` | 2 | `xemacif_input_thread`：把 MAC 中斷收進佇列的封包交給 lwIP |
| `monitor` | 2 | 每秒從 UART 印出狀態與網路計數；第 10 秒判定自我測試結果 |
| `panel` | 2 | 由按鈕／開關的 GPIO 中斷喚醒（task notification），去彈跳後更新七段顯示器 |
| `temp` | 2 | 每秒經 I2C 讀取 ADT7420 溫度感測器 |
| `ddr` | 1（最低） | 不停測試 DDR2 前 1 MiB，**從不主動讓出 CPU** |

重點在 `ddr` task：它是純計算迴圈，永遠不呼叫 `vTaskDelay()`。在裸機的主迴圈裡，這種程式會卡住其他工作。
這裡 AXI Timer 每 1 ms 送出 tick 中斷，FreeRTOS 在中斷中發現 `blink` 或 `monitor` 到期，就**搶佔**（preempt）`ddr`。
所以 LED 仍準確 1 Hz 閃爍，UART 也每秒準時輸出。

另外示範兩個 RTOS 物件：

- **Queue**：`ddr` 發現讀回錯誤時，把位址、期望值、實際值放進 queue，由 `monitor` 取出列印。
- **Mutex**：`ddr`、`monitor` 和 `net` 共用 UART；印字前先取得 mutex，避免兩行文字交錯。

網路部分的重點是**阻塞式 I/O 不再卡住整台機器**。`net` 呼叫 `lwip_recvfrom()` 等封包時只有自己被阻塞，排程器照常執行其他 task。
在裸機的 `network/` 版本裡，主迴圈必須自己輪詢 MAC、呼叫 ARP／DHCP timer；這裡由 `tcpip` thread 負責。
MAC 中斷只把封包放進佇列並 give semaphore，協定處理都在 task 中進行。
網路 task 的優先權都高於 `ddr`，所以封包一到就能搶佔它；`blink` 的優先權最高，網路流量不會影響 LED 時序。
如果沒有接網路線，`net` 印出訊息後刪除自己，其他 task 和自我測試照常進行。

板上面板（按鈕、開關、八位數七段顯示器、ADT7420 溫度感測器）的設計、除錯過程與驗收細節見 [PANEL.md](PANEL.md)。簡要說明：

- 七段顯示器輪流顯示 IP、溫度、開機時間、開關狀態。BTNR／BTNL 換頁，BTNC 回 IP 頁，BTND 關閉／開啟顯示。
- 掃描由 `rtl/seg7_scan.v` 硬體完成，CPU 只寫段圖樣。
- 對 UDP 5001 送出剛好 5 位元組的 `TEMP?`，板子回傳 `TEMP 32.12 C`；其他內容照常 echo。

## 架構

```text
MicroBlaze ┬→ ILMB/DLMB → 256 KiB 雙埠 BRAM（程式、FreeRTOS 48 KiB heap、啟動堆疊）
           └→ AXI Interconnect ┬→ MIG → 128 MiB DDR2（ddr 測試區、lwIP 記憶體、UDP 收包槽）
                              ├→ GPIO → LED[0]
                              ├→ GPIO（輸入）← SW[15:0]、BTN C/U/L/R/D ─ 中斷 ─┐
                              ├→ GPIO（輸出）→ seg7_scan.v → AN[7:0]、CA–CG、DP  │
                              ├→ AXI IIC → ADT7420（I2C 0x4B）                     │
                              ├→ UARTLite → USB-UART，115200 8N1
                              ├→ EthernetLite → ADI MII/RMII → LAN8720A → RJ45
                              ├→ AXI Timer（tick 來源）─┐                          │
                              └→ AXI INTC ←─ concat ←──┴─ EthernetLite 中斷 ←──────┘
                                    └→ MicroBlaze Interrupt
```

和原設計的差別只有這些：

- BRAM 從 64 KiB 加大到 256 KiB。
- 新增 UARTLite、AXI Timer、AXI INTC 與 EthernetLite。
- 新增面板用的兩個 AXI GPIO、AXI IIC 與 `rtl/seg7_scan.v`。
- 原本 MicroBlaze 的中斷輸入固定接 0，現在改接 INTC。INTC 輸入 0 是 timer，1 是 EthernetLite，2 是面板 GPIO。
- LMB 控制器改名為 `instruction_bram_ctrl`／`data_bram_ctrl`。原名稱會和 BSP 產生的 `XPAR_ILMB_CNTLR_*` 巨集衝突。

Ethernet 硬體完全沿用已上板驗證的 `network/` 設計：`network/rtl/net_rmii_bridge.v`、`third_party/adi_mii_to_rmii/`、50 MHz 核心時脈，以及 −45° 的 PHY REF_CLK。
`constraints/rtos.xdc` 的 Ethernet 段落與 `network/constraints/network.xdc` 相同；修改其中一份時，另一份也要同步修改。
這份 XDC 引用 OOC 合成後才出現的 IP 內部腳位，所以設為 `PROCESSING_ORDER LATE`，不參與合成。
細節與時序依據見 [network/README.md](../network/README.md)。

CPU 與周邊仍使用 MIG UI 時脈，約 81.25 MHz，未啟用快取。

| 位址 | 裝置 |
| --- | --- |
| `0x00000000–0x0003FFFF` | BRAM，ELF 由 bitstream 初始化 |
| `0x40000000` | LED GPIO |
| `0x40010000` | 面板 GPIO：通道 1 = SW[15:0]，通道 2 = BTN C/U/L/R/D，有中斷 |
| `0x40020000` | 七段 GPIO：通道 1 = 第 3..0 位，通道 2 = 第 7..4 位，每位 8 bit（a–g、DP） |
| `0x40600000` | UARTLite |
| `0x40800000` | AXI IIC，100 kHz，連到 ADT7420 |
| `0x40E00000` | AXI EthernetLite，啟用 MDIO、TX/RX ping-pong buffer |
| `0x41200000` | AXI INTC |
| `0x41C00000` | AXI Timer |
| `0x80000000–0x800FFFFF` | DDR2：`ddr` task 反覆測試的 1 MiB |
| `0x80100000–0x80FFFFFF` | DDR2：lwIP 的 `.bss`（64 KiB heap、pbuf pool、memp pools），目前約 219 KiB |
| `0x81000000–0x810FFFFF` | DDR2：512 個 2048-byte UDP 收包槽，循環覆寫 |

收包槽格式和 `network/` 相同：前兩個 32-bit word 是序號與 payload 長度，offset 8 起放 UDP payload。
`lwip_recvfrom()` 直接把 payload 收進槽內，`lwip_sendto()` 再從同一個槽送回，所以 echo 也會經過 DDR2。

### 記憶體怎麼分

lwIP socket 模式的程式碼約 90 KB，128 KiB BRAM 放不下，因此 BRAM 加大到 256 KiB。
目前 BRAM 用到約 213 KiB：程式約 152 KiB，FreeRTOS heap 48 KiB，其餘是資料與啟動堆疊。
lwIP 自己的大陣列共約 219 KiB，BRAM 已經放不下，所以 `lscript.ld` 用 `*liblwip4.a:*(.bss ...)` 規則把它們整批放進 DDR2 的 `.ddr_bss`。
crt0 只會清除 BRAM 中的 `.bss`，所以 `main()` 第一件事就是把 `__ddr_bss_start`～`__ddr_bss_end` 清零。

task 堆疊和 FreeRTOS heap 刻意留在 BRAM。CPU 沒有快取，每次存取 DDR2 都要經過 AXI 和 MIG，速度比 BRAM 慢很多。
如果把堆疊放進 DDR2，每次函式呼叫和 context switch 都會變慢；封包緩衝區即使放在 DDR2，影響也小得多。

### FreeRTOS 怎麼接上硬體

BSP 使用 Vitis 2024.2 內附的 `freertos10_xilinx` v1.16（FreeRTOS kernel 10.x 的 Xilinx 移植）。

- **Tick**：`portmicroblaze.c` 用 `XPAR_TMRCTR_0` 設定 AXI Timer 為自動重載、向下計數，並把 `vPortTickISR` 註冊到 INTC。`configTICK_RATE_HZ` 設為 1000。
- **中斷入口**：`crt0` 的 0x10 中斷向量跳到 FreeRTOS 的 `_interrupt_handler`。它先保存 task context，再交給 INTC driver 分派。
- **Context switch**：`portYIELD()` 直接呼叫 `VPortYieldASM`，不使用 0x08 軟體例外向量。
- **EthernetLite 中斷**：lwIP 的 adapter 以 `XIntc_RegisterHandler()` 把 MAC ISR 寫進 INTC driver 的 handler 表；FreeRTOS 分派中斷時用的是同一張表。

BSP 設定在 `scripts/create_bsp.tcl`：tick 1000 Hz、heap 48 KiB、優先權 6 級、最小堆疊 256 word。堆疊溢位檢查用 method 2，並啟用 malloc-failed hook。
腳本另外在產生的 `FreeRTOSConfig.h` 加入 `INCLUDE_uxTaskGetStackHighWaterMark`，因為 BSP 沒有這個選項，而 `monitor` 要印出各 task 剩餘的堆疊。
`use_port_optimized_task_selection` 必須關閉。這個最佳化用 `clz` 指令找最高優先權，但 `clz` 只在 MicroBlaze 設定 `C_USE_PCMP_INSTR=1` 時存在，而這顆 CPU 沒有。
BSP 產生器不會檢查這一點。第一次上板時，排程器因此算錯優先權，開機後立刻出現 `Assert failed in file tasks.c, line 3123`。
現在腳本會在 CPU 沒有 PCMP 指令時拒絕開啟這個選項，改用 FreeRTOS 的通用 C 版本。

`use_stats_formatting_functions` 刻意關閉：它會連進 newlib 的 `printf`，約 50 KB，BRAM 剩餘空間不夠。

### lwIP 怎麼接上 FreeRTOS

BSP 加入 `lwip220` v1.1，`api_mode=SOCKET_API`（Xilinx 只允許在 `freertos10_xilinx` 上使用）。設定沿用 `network/` 的範圍：

- 啟用 DHCP、UDP；關閉 TCP、IPv6、IP 分片與重組。關閉 TCP 時也必須把 `tcp_queue_ooseq` 設為 0，否則 lwIP 的 `init.c` 會以 `#error` 中止編譯。
- `socket_mode_thread_prio=2`：BSP 依此把 `DEFAULT_THREAD_PRIO` 設為 2、`TCPIP_THREAD_PRIO` 設為 3。兩者都高於 `ddr`。
- 和 `network/` 一樣，腳本會刪掉產生的 `CONFIG_LINKSPEED_AUTODETECT`。PHY 由 `net.c` 自己協商，只宣告 100 Mb/s 全雙工，因為 RMII 轉換器固定為 100 Mb/s。
- `NO_SYS=0` 時，ARP 與 DHCP 的 fine／coarse timer 都由 `tcpip` thread 執行。應用程式不必，也不應自行呼叫 `dhcp_fine_tmr()`，否則會和 tcpip thread 同時操作 lwIP 狀態。

初始化順序（`net.c`）：

1. `net` 用另一個 `XEmacLite` 實例走 MDIO：讀 PHY ID，只宣告 100M 全雙工，等待 link。等待期間用 `vTaskDelay()`，不佔用 CPU。
2. `lwip_init()`：Xilinx 版本會呼叫 `tcpip_init()`，建立 `tcpip` thread，並等它初始化完成。
3. `tcpip_callback(interface_setup)`：在 tcpip thread 內執行 `xemac_add()`、`netif_set_up()`、`dhcp_start()`，避免與 lwIP 核心同時存取。
4. 建立 `rx` thread（`xemacif_input_thread`），然後 `net` 進入 UDP echo 迴圈。

Xilinx adapter 的 `xemac_add()` 有個時間窗：它會先開啟 MAC 中斷，之後才建立收包 semaphore 和佇列。
如果這段期間剛好收到廣播封包，ISR 會對尚未建立的 semaphore 呼叫 give。
裸機 `network/` 的做法是等佇列建立後才開啟 INTC 上的 MAC 中斷。這裡則在呼叫 `xemac_add()` 期間，暫時關閉 INTC 的 master enable（`XIntc_MasterDisable()`）。

不能改用 `vTaskSuspendAll()` 或 critical section 包住它，因為 `xemac_add()` 內部的 `mem_malloc()` 會 take lwIP 的 `mem_mutex`。
第一次上板時就是這樣寫的，結果 PHY link 一建立，就出現 `Assert failed in file queue.c, line 1591`。
這個 assert 表示在 scheduler 暫停期間呼叫了可能阻塞的 semaphore take。
關閉 MER 只會擋住送往 CPU 的中斷，排程與 mutex 照常運作。期間到期的 tick 會在重新開啟後補送一次。

## 建置

以下從專案根目錄執行。

```bash
mkdir -p build
# 1. 硬體專案與 XSA
/tools/Xilinx/Vivado/2024.2/bin/vivado -mode batch -source rtos/scripts/create_hw.tcl -log build/rtos_create.log -journal build/rtos_create.jou
# 2. FreeRTOS BSP 與韌體
/tools/Xilinx/Vitis/2024.2/bin/xsct -nodisp rtos/scripts/create_bsp.tcl
PATH=/tools/Xilinx/Vitis/2024.2/gnu/microblaze/lin/bin:$PATH make -C build/rtos/bsp clean all
make -C rtos/firmware
# 3. 綜合、實作、嵌入 ELF、時序檢查
/tools/Xilinx/Vivado/2024.2/bin/vivado -mode batch -source rtos/scripts/build_hw.tcl -log build/rtos_build.log -journal build/rtos_build.jou
```

`create_hw.tcl` 會刪除並重建 `build/rtos/FPGAGetStartedAgain.srcs`。要修改設計時，請改 `rtos/` 的來源與腳本，不要只改產生出來的目錄。

只修改 `main.c`、`net.c` 時，重新 `make -C rtos/firmware`，再執行下列指令。它會沿用佈線結果，只重新嵌入 ELF：

```bash
/tools/Xilinx/Vivado/2024.2/bin/vivado -mode batch -source rtos/scripts/finalize_hw.tcl -log build/rtos_finalize.log -journal build/rtos_finalize.jou
```

成功時 log 會出現 `RTOS_BUILD_PASS: setup=… hold=…`。主要產出：

- `build/rtos/rtos.bit`：含 FreeRTOS ELF 的 bitstream
- `build/rtos/system.xsa`：含 bitstream 的硬體平台
- `build/rtos/firmware/rtos.elf`、`rtos.map`、`rtos.dis`
- `build/rtos/timing_summary.rpt`、`utilization.rpt`、`drc.rpt`、`cdc.rpt`
- `build/rtos/rmii_rx_setup.rpt`、`rmii_rx_hold.rpt`：RMII RX 取樣窗口，setup 與 hold 要成對閱讀

## 下載與驗收

先接好 USB PROG/JTAG，並把網路線接到有 DHCP 服務、支援 100 Mb/s 的路由器或交換器。

```bash
/tools/Xilinx/Vivado/2024.2/bin/vivado -mode batch -source scripts/program.tcl -log build/rtos_program.log -journal build/rtos_program.jou -tclargs build/rtos/rtos.bit
python3 rtos/tools/uart_check.py --port /dev/ttyUSB1 --net
```

`uart_check.py` 只用 Python 標準函式庫，以唯讀方式開啟 UART。執行後按一次 CPU RESET。
JTAG 燒錄完成後 CPU 會直接開機，所以只要先啟動 `uart_check.py` 再燒錄，就能收到開機訊息，不必另外按 RESET。
`--net` 會額外等待 `NET_READY`（最多約 70 秒），並在最後印出 `BOARD_IP=…`。不加 `--net` 時，只檢查 RTOS 自我測試，與網路是否連線無關。

以下是 2026-12-13 上板輸出（節錄）。IP 以你的 UART 實際輸出為準：

```text
=== FreeRTOS V10.6.1 on MicroBlaze, tick 1000 Hz ===
tasks: blink(4) tcpip(3) net(2) rx(2) monitor(2) ddr(1); self-test verdict after 10 s
net: PHY ID=0007:C0F1
t= 1000 ms led_toggles=2 ddr_passes=14 ddr_fail=0 heap_free=33652 stack_free(words) blink=208 monitor=948 ddr=456 net=931 net_stage=1 udp_rx=0 udp_tx=0 udp_drop=0
ddr: first full 1 MiB sweep done at tick 1150
net: PHY LINK 100 Mb/s full duplex
net: DHCP started; waiting for a lease (no static fallback)
t= 2000 ms led_toggles=4 ddr_passes=27 ddr_fail=0 heap_free=26556 stack_free(words) blink=208 monitor=894 ddr=394 net=873 net_stage=2 udp_rx=0 udp_tx=0 udp_drop=0
NET_READY: 192.168.1.113 UDP 5001; RX ring @81000000
NETMASK: 255.255.255.0 GATEWAY: 192.168.1.1
…
RTOS_SELFTEST PASS: blink=ok (delta 0) ddr=ok preemption=ok
```

取得位址後，在主機上執行：

```bash
read -rp '輸入 UART 顯示的位址: ' BOARD_IP
ping -c 4 "$BOARD_IP"
python3 network/tools/udp_check.py --ip "$BOARD_IP" --count 100 --size 1024
python3 network/tools/udp_check.py --ip "$BOARD_IP" --count 600 --size 1472
```

`udp_check.py` 與裸機版共用。第二組測試會跨過 512 個槽的循環邊界。測試期間 monitor 每秒印出的 `udp_rx`／`udp_tx` 應該持續增加，LED 仍然維持 1 Hz。

2026-12-13 完整驗收結果。使用的是含 RX_DV 修正的 `rtos.bit`（01:02 建置）：先啟動 `uart_check.py --port /dev/ttyUSB1 --net`，再以 JTAG 燒錄，從開機訊息開始完整擷取：

| 項目 | 結果 |
| --- | --- |
| PHY | `PHY ID=0007:C0F1`，100 Mb/s 全雙工 |
| DHCP | 開機約 3 秒取得 `192.168.1.113/24`，gateway `192.168.1.1` |
| `RTOS_SELFTEST` | PASS：blink delta 0、ddr ok、preemption ok |
| tick 與主機時鐘 | 板上 9.000 s 對主機 9.008 s（−0.09%，標準為 ±1%） |
| `uart_check.py --net` | `PASS`，結束碼 0，印出 `BOARD_IP=192.168.1.113` |
| ping | 10/10，平均 0.573 ms；`-i 0.01` 連續 200 筆 0% 遺失 |
| `udp_check.py` | 100 × 1024 B 與 600 × 1472 B 都 `PASS`；之後 monitor 顯示 `udp_rx=700 udp_tx=700 udp_drop=0` |
| 網路流量期間 | `ddr_fail=0`；LED 每秒剛好 2 次切換（36 秒時 `led_toggles=72`） |
| 最低剩餘堆疊（word） | blink 208、monitor 871、ddr 394、net 775；FreeRTOS heap 剩 26556 bytes |

本節後面「驗收標準」的 5 項全部符合。12 次重複燒錄的租約統計見下一節。

加入板上面板後（2026-12-13 晚間建置，setup +0.889 ns、hold +0.019 ns）重新驗收，開機訊息多了：

```text
tasks: blink(4) tcpip(3) net(2) rx(2) monitor(2) panel(2) temp(2) ddr(1); self-test verdict after 10 s
panel: ADT7420 ID=CB at I2C 0x4B
```

monitor 每行尾端也多了 `temp=32.06C temp_err=0/0 sw=0000 btn_presses=0 btn_irqs=0`。

| 項目 | 結果 |
| --- | --- |
| `uart_check.py --net` | `PASS`，tick −0.09%，`NET_READY: 192.168.1.113` |
| ping | 200/200，0% 遺失，平均 0.55 ms |
| `udp_check.py` | 100 × 1024 B 與 600 × 1472 B 都 `PASS` |
| `TEMP?` | 回 `TEMP 32.12 C`；其他內容照常 echo |
| 按鈕、開關、七段顯示器 | 手動測試正常：27 次按壓每次只計一次；SW0、SW1、SW2、SW15 在 log 中可見 |
| 約 11 分鐘後 | `ddr_fail=0`、`udp_drop=0`；heap 剩 22252 bytes（多兩個 task 前為 26556），panel 429、temp 432 word |

ADT7420 一開始用 BSP 的 `xiic_l.c` 輪詢驅動，先是讀錯暫存器，接著卡死在沒有逾時的迴圈；改為直接操作 AXI IIC 暫存器並加逾時。經過見 [PANEL.md](PANEL.md)。

### 長時間穩定性測試

`rtos/tools/soak_test.py` 對已在執行的板子做長時間測試，只用 Python 標準函式庫：

```bash
python3 rtos/tools/soak_test.py --ip 192.168.1.113 --hours 4
```

- UART 以唯讀方式全程記錄。工具追蹤每個 task 的最低剩餘堆疊、最低 heap、`ddr_fail`、`udp_drop`、LED 是否剛好 1 Hz、重新開機（板上時間倒退或再次出現開機訊息），以及每一行非 monitor 訊息。
- 主機每 60 秒 ping 10 次，每 5 分鐘執行一次 `udp_check.py`（100 × 1024 B，每小時一次改為 600 × 1472 B，跨過 512 槽的循環邊界）。
- 結果寫在 `build/rtos/soak/<開始時間>/`：`uart.log`、`host.log`，以及每 10 分鐘更新一次的 `summary.md`。可以中途用 Ctrl-C 停止，摘要仍會寫出。
- 最後印出 `SOAK_PASS` 或 `SOAK_FAIL`。PASS 需要：沒有重新開機、`ddr_fail` 與 `udp_drop` 為 0、LED 每秒都正確、ping 沒有遺失、每次 UDP 測試都通過、沒有 `RTOS_FATAL`。
- 測試期間不要重新燒錄或重置板子，也不要讓其他程式寫入 `/dev/ttyUSB1`。

2026-12-13 結果（`rtos.bit`，含 RX_DV 修正，JTAG 載入；這是加入板上面板**之前**的版本，面板版尚未跑長時間測試）：

| 項目 | 結果 |
| --- | --- |
| 時間 | 12:00:50～16:00:51，4.00 小時；結束時板上已運行 14649 秒 |
| 結論 | `SOAK_PASS` |
| 重新開機 | 0 次；14401 秒都在 `net_stage=3` |
| `ddr_fail`／`udp_drop` | 0／0；DDR 測試共完成 202985 輪 |
| LED | 每一秒都剛好 1 Hz |
| 最低剩餘 heap | 26556 bytes，4 小時內沒有變化，沒有記憶體洩漏 |
| 最低剩餘堆疊（word） | blink 208、ddr 394、monitor 871、net 775，與開機後相同 |
| ping | 240 輪共 2400/2400，無遺失 |
| `udp_check.py` | 48/48 PASS（44 次 100 × 1024 B、4 次 600 × 1472 B）；板上 `udp_rx=7700 udp_tx=7700` |

觀察到的兩點：

- 14:53:52 有一筆 ping 耗時 201 ms，其餘 2399 筆都在 5 ms 以內，240 輪中有 222 輪的最大值不超過 1 ms。這段時間板上每秒的 monitor 輸出準時、計數正常、沒有任何事件，所以看不出板子端的異常；原因可能在主機、交換器或一次 ARP 重新解析，沒有確認。
- UART 沒有任何事件訊息。lwIP 在 IP 不變時續租不會印出訊息，所以這次無法判斷 4 小時內是否發生過續租；租約全程都維持，代表續租成功，或租期長於 4 小時。要確認續租，需查路由器的租期或 DHCP 紀錄。

### 寫入 QSPI Flash（斷電後保留）

上面的 JTAG 下載是揮發性的，斷電就消失。要讓板子上電自動開機，把映像寫進板上的 QSPI Flash（Spansion S25FL128S，16 MiB）：

```bash
/tools/Xilinx/Vivado/2024.2/bin/vivado -mode batch -source rtos/scripts/flash_qspi.tcl -log build/rtos/flash/program.log -journal build/rtos/flash/program.jou
```

腳本分兩步，也可以用 `-tclargs image` 或 `-tclargs program` 只做其中一步：

1. **image**：開啟已實作的設計（`open_run` 會把 ELF 載入 BRAM），以 SPI x4、33 MHz 設定時脈與壓縮另外寫出 `build/rtos/flash/rtos_qspi.bit`，再用 `write_cfgmem` 產生 `rtos_qspi.mcs`。佈線結果與 `rtos.bit` 相同，`rtos.bit` 與專案的 run 都不會被改動。不加這些設定時，FPGA 會以 x1、約 3 MHz 讀取 3.8 MB 的 bitstream，開機要等約 10 秒；壓縮後只有 2.28 MB。
2. **program**：先載入 Vivado 的 flash loader，對 Flash 執行抹除、寫入、驗證，再拉一次 PROGRAM_B，讓 FPGA 從 Flash 重新設定。

`impl_1` 不是最新時，腳本會拒絕產生映像。只有檔案時間改變而內容沒變時（例如 git 切換分支），Vivado 也會把 run 標為過期；確認 `git diff` 為空後，才可以用 `set_property NEEDS_REFRESH false` 把 run 標回最新，否則請重新執行 `build_hw.tcl`。

上電時要從 Flash 開機，板子的模式跳線 JP1 必須在 QSPI。若跳線在 JTAG，拉 PROGRAM_B 後 DONE 會維持 0。

2026-12-13 實測結果：

| 項目 | 結果 |
| --- | --- |
| 映像 | 先以 JTAG 載入 `rtos_qspi.bit` 確認可開機（`NET_READY`、`RTOS_SELFTEST PASS`），再寫入 Flash |
| Flash | `Program/Verify Operation successful` |
| 從 Flash 重新設定 | `DONE=1`；UART 印出開機訊息、`NET_READY: 192.168.1.113` 與 `RTOS_SELFTEST PASS`，ping 3/3 |
| 斷電再上電 | 不接 JTAG 下載，板子自行從 Flash 開機。上電 28 秒時 monitor 顯示 `net_stage=3`、`led_toggles=56`、`ddr_fail=0`，ping 3/3 |

之後同日改寫入含板上面板的映像（`rtos_qspi.bit` 2,291,721 bytes）：

| 項目 | 結果 |
| --- | --- |
| JTAG 預先驗證 | ping 50/50、`udp_check.py` 100 × 1024 B `PASS`、`TEMP?` 回 `TEMP 32.18 C` |
| Flash | `Program/Verify Operation successful`；從 Flash 重新設定後 `DONE=1` |
| 從 Flash 開機後 | ping 50/50、`udp_check.py` `PASS`、`TEMP 31.93 C` |
| 斷電再上電 | 使用者確認會自行從 Flash 開機 |

當時 UART 被 `picocom` 占用，所以這次改從網路驗證；要跑 `uart_check.py` 前先關掉其他開著 `/dev/ttyUSB1` 的程式。

### 已修正：RMII 接收有時整段失效

修正前，並不是每次燒錄都能收到封包。有些次 PHY 能連上 100M 全雙工，TX 也正常，DHCP DISCOVER 照常送出（`NET DIAG` 的 `TX`、`DHCPtx`、`IRQ` 都會增加），但 `RX=0`，而且整次開機都不會恢復。
這是 `network/` 共用的 RMII 橋接器的問題，與 FreeRTOS 無關。

**ILA 追查（2026-12-13）。** `scripts/build_rx_ila.tcl` 在 RTOS 映像上放三個 ILA，分別看橋接器（50 MHz）、MAC 的 RX FIFO 寫入端（MII RX clock）、RX 狀態機與 FIFO 讀出端（AXI clock）。`scripts/capture_rx_ila.tcl` 燒錄後等待開機，再擷取一個訊框。成功與失敗的開機各抓到一個主機送出的 64-byte UDP 廣播：

| | 成功 | 失敗 |
| --- | --- | --- |
| 橋接器 `data_valid` 長度（50 MHz 週期） | 289 | 289 |
| `data_valid` 上升時的 `clk_phase` | 0 | 1 |
| MAC 取樣到的 nibble | 144 | 145（FCS 後多一個 `0`） |
| RX 狀態機 | `crcCheck` → `rxDone` | `crcCheck` → `rxAbortRst` |

兩次從 FIFO 讀出的訊框，重新計算 CRC 都正確，FIFO 重置也都正常。失敗只因 RX_DV 多涵蓋一個 nibble，MAC 把它算進 CRC 而丟掉訊框。
橋接器的 `data_valid` 持續奇數個 50 MHz 週期，25 MHz 的 MII RX clock 依相位會取樣 144 或 145 次。PHY 內部的 nibble 時序與 FPGA 分頻出的 RX clock 之間的相位，在每次開機時隨機決定，之後就固定，所以約一半的開機整段收不到。
`network/` 先前的修正（`mii_rx_dv` 直接跟隨 `data_valid`）只在那一次上板剛好遇到的相位下有效。
原本的模擬只檢查 SFD 之後的 128 個 nibble。另一個相位把多出的 nibble 放在前導碼之前，所以模擬也沒有抓到。

完整的追查過程、擷取數據與模擬比較見 [RX_ILA_DEBUG.md](RX_ILA_DEBUG.md)。

**修正。** `third_party/adi_mii_to_rmii/phy_mac_link.v` 讓每個 nibble 帶自己的 valid 位元，和 RXD 走同一條 r1/r2 管線與 `clk_phase` 選擇。RX_DV 恰好涵蓋訊框的 nibble，與相位無關。
`network/sim/tb_rmii_bridge.sv` 改為檢查 RX_DV 期間的每一個取樣（恰好 144 個）：MII clock 的兩個邊緣都檢查，涵蓋兩種起始相位、兩種 carrier 尾端，以及前導碼前 0～3 個閒置 dibit。舊橋接器在這個測試會失敗（FCS 後多一個 nibble），新橋接器通過。

| 映像 | 收到 DHCP 租約的開機次數 |
| --- | --- |
| 修正前的 `rtos.bit`（2026-12-12） | 7 次中 3 次 |
| 修正後的 `rtos.bit`（2026-12-13） | 12 次中 12 次；12 次 `RTOS_SELFTEST PASS` |

修正後的建置結果為 setup +0.964 ns、hold +0.013 ns。第 12 次開機後，ping 10/10、`-i 0.01` 連續 200 筆 0% 遺失，兩組 `udp_check.py` 都 `PASS`。
`network/` 的裸機映像使用同一份橋接器。重新建置後（setup +1.239 ns、hold +0.034 ns），12 次開機都取得租約（修正前 3 次中 1 次失敗），ping 與兩組 `udp_check.py` 都通過。

重做 ILA 擷取：

```bash
/tools/Xilinx/Vivado/2024.2/bin/vivado -mode batch -source rtos/scripts/build_rx_ila.tcl -log build/rtos/rx_ila/build.log -journal build/rtos/rx_ila/build.jou
/tools/Xilinx/Vivado/2024.2/bin/vivado -mode batch -source rtos/scripts/capture_rx_ila.tcl -log build/rtos/rx_ila/boot1.log -journal build/rtos/rx_ila/boot1.jou -tclargs boot1
python3 rtos/tools/ila_summary.py build/rtos/rx_ila boot1
```

`build_rx_ila.tcl` 需要目前的 `synth_1` 結果（先跑過 `build_hw.tcl`），輸出在 `build/rtos/rx_ila/`。`capture_rx_ila.tcl` 加上第二個參數 `keep` 時不重新燒錄，直接擷取目前正在執行的映像。

驗收標準：

1. LED[0] 以 1 Hz 閃爍（亮 0.5 秒、滅 0.5 秒），有網路流量時也一樣。
2. 第 10 秒出現 `RTOS_SELFTEST PASS`。代表 `ddr` 不停占用 CPU 的期間，`blink` 在 10 秒內切換了 20 次（容許 ±1），而且 DDR2 沒有讀回錯誤。
3. `uart_check.py` 拿板上的 tick 和主機時鐘比對，誤差在 ±1% 以內。這可確認 tick 真的是 1 ms，不只是板子自己說 1 ms。
4. `stack_free` 的數值始終大於 0；若堆疊用盡，會改印 `RTOS_FATAL: stack overflow` 並停止。
5. 出現 `NET_READY`，`ping` 有回應，兩組 `udp_check.py` 都印出 `PASS`。若卡在 `RX=0`，先確認橋接器包含上面的修正，再用 ILA 擷取。

`net_stage` 的值：1 表示等待 PHY link，2 表示等待 DHCP，3 表示可以使用，`dead` 表示網路初始化失敗（其他 task 繼續執行）。
沒有 DHCP 時每 30 秒會提醒一次，不會自動退回固定 IP。

等待租約期間，前 30 秒每 5 秒、之後每 30 秒會印出：

- `NET DIAG`：`TX`／`TXerr` 是交給 MAC 驅動的發送次數與錯誤數；`RX` 是送進 lwIP 的訊框數；`DHCPtx`／`DHCPrx` 是 UDP 68→67 與 67→68 的封包數；`IRQ` 是 MAC 中斷次數。
- `MAC DIAG`：EthernetLite 的 GIER、TSR、RSR，以及 INTC 的 ISR、IER、MER。

如果 `TX` 和 `IRQ` 一直增加而 `RX=0`，代表 MAC 沒有接受任何訊框，可用上面的 ILA 腳本看 RX 狀態機停在哪裡。

網路加入前的 RTOS 版本也已於 2026-12-12 上板通過：`RTOS_SELFTEST PASS`，tick 誤差 −0.09%，堆疊最低剩餘量為 blink 208、monitor 898、ddr 394 word。

沒有接 UART 時，可透過 JTAG 讀取 ELF 符號 `rtos_status`（1：執行中，2：通過，`0xDEAD`：失敗），以及 `blink_toggles`、`ddr_passes`、`ddr_failures`、`net_stage`、`udp_rx`、`udp_tx`、`udp_dropped`、`temp_centi`（溫度 ×100）、`panel_switches`、`panel_presses`、`panel_irqs`。

排錯時，PHY、link 與 DHCP 的問題請先參考 [network/README.md](../network/README.md) 的排錯表；兩版使用相同的硬體與 MAC 位址 `02:00:00:00:00:10`。

## 可以接著做的練習

- 把 `ddr` 的優先權調到 5，高於所有 task。LED、UART 和網路都會停住，因為 `ddr` 從不讓出 CPU，較低優先權的 task 永遠等不到執行機會（starvation）。
- 把 `ddr` 調到 3，與 `tcpip` 同級。網路仍然會動，但 ping 延遲會明顯變長，因為同級 task 要靠時間片輪流執行。
- 在 `ddr` 迴圈尾端加 `taskYIELD()` 或 `vTaskDelay(1)`，觀察 `ddr_passes` 增加速度的變化。
- 將 UARTLite 的中斷也接到 INTC，用 queue 實作非阻塞的 UART 接收 task。
- 在 BSP 開啟 `lwip_tcp`，用 `lwip_accept()` 為每個連線建立一個 task，做一個 TCP echo server。
