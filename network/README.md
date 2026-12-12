# Nexys A7：MicroBlaze 裸機網路與 DDR2

這是原專案的獨立擴充版本。來源在 `network/`，產生的 Vivado 專案、BSP、ELF 與 bitstream 放在 `build/network/`。
原本的 MicroBlaze／LED 專案與獨立計數器練習可繼續使用。

## 這一版要驗證什麼

1. 從 BRAM 開機並透過 USB-UART 印出診斷訊息。
2. DDR2 位址探測與前 1 MiB 的兩組 pattern 寫入／讀回比對。
3. MDIO 讀取 LAN8720A ID，僅協商 100 Mb/s 全雙工。
4. lwIP 回應 IPv4 ping，並提供 UDP echo。
5. 收到的 UDP payload 先寫進 DDR2，再從 DDR2 複製回送，以檢查網路與記憶體路徑。

固定 IP 版本已在實板通過 ping；DHCP 版本已取得租約，100 筆 1024-byte UDP echo 經 DDR2 回送通過。循環邊界與續租仍待上板驗證。
本機的時序、產物與剩餘告警見 [驗證紀錄](VALIDATION.md)。

## 架構

```text
MicroBlaze ┬→ ILMB/DLMB → 256 KiB 雙埠 BRAM（程式、堆積、堆疊）
           └→ AXI Interconnect ┬→ MIG → 128 MiB DDR2
                              ├→ EthernetLite → ADI MII/RMII → LAN8720A → RJ45
                              ├→ UARTLite → USB-UART，115200 8N1
                              ├→ AXI Timer → AXI INTC → CPU 中斷
                              └→ GPIO → LED[0]
```

CPU、AXI 與周邊暫存器使用 MIG UI 時脈，約 81.25 MHz。RMII 核心使用 50 MHz，PHY 參考時脈由另一個 50 MHz 輸出經 ODDR 轉送，設定為 −45°（提前 2.5 ns）。TX 在核心時脈下降緣更新並使用 I/O 暫存器；接收則在核心上升緣取樣。MII RX_DV 直接跟隨 frame-valid 狀態，避免尾端延後一個 50 MHz 週期而讓 MAC 多取樣一個 nibble。
RX_DV 修正的燒錄步驟、ILA 波形與實際 ping 結果見 [上板驗證紀錄](RX_DV_FIX.md)。
PHY reset 在時脈穩定後維持至少 1 ms；RMII 轉換器隨 PHY reset 啟動。

DHCP 版預設 `NET_PHY_LOOPBACK_TEST=0`，開機時直接使用正常 PHY 協商。內部 loopback 測試曾回報 FAIL，但固定 IP 版實際 ping 可回覆；需要重做該測試時才將此參數設為 `1`。

預設使用 DHCP 取得位址，沒有固定 IP fallback。停用 CPU cache、TCP、IPv6 與 IP fragmentation/reassembly，以聚焦 ICMP／UDP 與 DDR2 路徑。
使用 Xilinx RAW_API BSP，ARP timer 在主迴圈依 `ARP_TMR_INTERVAL`（此版本為 1 秒）服務；50 ms 硬體 timer 提供時間基準。
DHCP fine timer 每 500 ms、coarse timer 每 60 秒服務，負責重試與租約續租。未取得租約時每 30 秒顯示等待訊息，持續重試，不自動退回固定 IP；租約失效時停止 READY heartbeat，重新等待租約。
PHY 協商由應用程式負責；BSP 產生腳本會停用預設的 `CONFIG_LINKSPEED_AUTODETECT`，避免 `xemac_add()` 再次宣告 10/100 模式並覆寫已驗證的速率。Ethernet 中斷在收包佇列建立後才啟用。

## 位址配置

| 範圍／位址 | 用途 |
| --- | --- |
| `0x00000000–0x0003FFFF` | 256 KiB BRAM，ELF 由 bitstream 初始化 |
| `0x40000000` | LED GPIO |
| `0x40600000` | UARTLite |
| `0x40E00000` | AXI EthernetLite，啟用 MDIO、TX/RX ping-pong buffer |
| `0x41200000` | AXI Interrupt Controller |
| `0x41C00000` | AXI Timer |
| `0x80000000–0x87FFFFFF` | 128 MiB DDR2 |
| `0x80000000–0x800FFFFF` | 開機時的連續 pattern 測試範圍，1 MiB |
| `0x81000000–0x810FFFFF` | 512 個 2048-byte DDR2 收包槽，循環覆寫 |

每個收包槽的前兩個 32 bit word 是接收序號與 payload 長度，offset 8 起放 UDP payload，最多 1472 bytes。
啟動時的稀疏位址探測還會寫入 DDR2 的 2 次冪位移位置，涵蓋整個映射範圍的相關位址線。
這些都是破壞性測試，僅適用於本應用獨占 DDR2、尚未使用收包槽的啟動階段。它們不等於完整 128 MiB 測試。

## 建置

以下從專案根目錄執行。工具沿用目前的 Vivado／Vitis 2024.2 安裝位置。

### 1. 產生獨立硬體專案與 XSA

```bash
mkdir -p build
/tools/Xilinx/Vivado/2024.2/bin/vivado -mode batch -source network/scripts/create_hw.tcl -log build/network_create.log -journal build/network_create.jou
```

腳本會重新建立 `build/network/FPGAGetStartedAgain.srcs` 與對應 `.gen`，將原設計擴充後儲存到 `build/network/hw/network.xpr`。
要修改此擴充設計，請修改 `network/` 的來源與腳本；不要把唯一的修改只留在這些產生目錄中。

### 2. 產生並編譯 standalone＋lwIP BSP

```bash
/tools/Xilinx/Vitis/2024.2/bin/xsct -nodisp network/scripts/create_bsp.tcl
PATH=/tools/Xilinx/Vitis/2024.2/gnu/microblaze/lin/bin:$PATH make -C build/network/bsp clean all
make -C network/firmware
```

這裡使用本機仍提供的 XSCT/HSI，直接從 XSA 產生 BSP，不依賴 GUI workspace server。
XSCT 在 2024.2 已標示 deprecated，未來工具版本需另行驗證。`-nodisp` 避免依賴 X display 輔助程式。

### 3. 完整綜合、實作與韌體嵌入

```bash
/tools/Xilinx/Vivado/2024.2/bin/vivado -mode batch -source network/scripts/build_hw.tcl -log build/network_build.log -journal build/network_build.jou
/tools/Xilinx/Vivado/2024.2/bin/vivado -mode batch -source network/scripts/check_hw.tcl -log build/network_check.log -journal build/network_check.jou
```

成功後的主要產出：

- `build/network/network.bit`：含網路 ELF 的 FPGA 設定。
- `build/network/system.xsa`：包含 bitstream 的硬體平台。
- `build/network/firmware/network.elf`、`network.map`、`network.dis`。
- `build/network/timing_summary.rpt`、`drc.rpt`、`cdc.rpt`。
- `build/network/routed_checked.dcp`：已套用目前板級約束並通過 setup／hold 檢查的佈線結果。
- `build/network/clocks.rpt`、`rmii_rx_setup.rpt`、`rmii_rx_hold.rpt`：分頻時脈與 RX 取樣窗口。

建置檢查會要求 setup／hold slack 非負。這是對目前約束的檢查；RMII 的外部時序、板級偏移與實際 PHY 收發仍須上板驗證。

若只更改韌體或 DHCP／固定 IP 設定，完成 BSP 與韌體編譯後，可重用現有佈線結果，重新嵌入 ELF、產生 bitstream 與 XSA：

```bash
/tools/Xilinx/Vivado/2024.2/bin/vivado -mode batch -source network/scripts/finalize_hw.tcl -log build/network_finalize.log -journal build/network_finalize.jou
```

此腳本會拒絕比 RTL／Block Design 舊的佈線結果；硬體來源有改動時仍需執行完整建置。

## 下載與觀察

先接好 USB PROG/JTAG 與 Ethernet。使用支援 100 Mb/s 的測試主機或交換器。
在可存取 USB/JTAG 與本機 TCP 的主機終端機執行：

```bash
/tools/Xilinx/Vivado/2024.2/bin/vivado -mode batch -source scripts/program.tcl -log build/network_program.log -journal build/network_program.jou -tclargs build/network/network.bit
```

這是 JTAG 下載到 FPGA 的流程；未寫入 QSPI Flash，斷電後需要重新下載。

開啟對應 USB-UART，設定 **115200、8N1、無流量控制**，按一次 CPU RESET。
下列是 2026-12-13 的實板輸出（節錄，預設設定 `NET_USE_DHCP=1`、`NET_PHY_LOOPBACK_TEST=0`）：

```text
Nexys A7: MicroBlaze + DDR2 + RMII/lwIP
DDR PASS: address probes + 1 MiB pattern test
PHY ID=0007:C0F1
PHY LOOPBACK: skipped for RX comparison
PHY LINK: 100 Mb/s full duplex
DHCP: waiting for a lease; no static fallback
MDIO DIAG: ms=1650 BMCR=1100 BMSR=782D/782D link=1/1 AN=1 HCD=6 SYMERR=0 RXiparp=0
RX DIAG: IRQ=1 doneIRQ=0 callback=0 RXiparp=0 RSR=00000008/00000000 IER=00000003
READY: 192.168.1.113 UDP 5001; RX ring @81000000
NETMASK: 255.255.255.0 GATEWAY: 192.168.1.1
MDIO DIAG: ms=6650 BMCR=1100 BMSR=782D/782D link=1/1 AN=1 HCD=6 SYMERR=0 RXiparp=8
RX DIAG: IRQ=17 doneIRQ=13 callback=13 RXiparp=8 RSR=00000008/00000000 IER=00000003
```

`C0F1` 的最後一個十六進位數字是 PHY revision；程式會忽略該 revision nibble 進行識別。
`MDIO DIAG` 與 `RX DIAG` 每 5 秒印一次。`RXiparp` 與 `doneIRQ` 持續增加，代表 MAC 確實在接收訊框；若 `IRQ` 增加而 `doneIRQ=0`，見 [RX ILA 追查紀錄](../rtos/RX_ILA_DEBUG.md)。
把 `NET_PHY_LOOPBACK_TEST` 設為 `1` 時，開機會先做 PHY 數位回送測試，印出 `PHY LOOPBACK unicast:`／`broadcast:` 的 PASS 或 FAIL；失敗時仍會嘗試恢復正常協商並繼續 DHCP。
IP、遮罩與 gateway 以你的 UART 實際輸出為準。續租後 IP 改變時會再印出新位址。
READY 後 LED[0] 每秒切換一次，作為主迴圈 heartbeat；它不代表每一個網路封包都已成功。

沒有線路或無法協商 100M 全雙工時，程式會印出失敗訊息並停止。接好線後按 CPU RESET 重新啟動。

## 主機測試

DHCP 模式請將板子接至有 DHCP 服務的網路。UART 顯示 READY 後，將下列位址改為它印出的租用位址：

```bash
read -rp '輸入 UART 顯示的租用位址: ' BOARD_IP
ping -c 4 "$BOARD_IP"
python3 network/tools/udp_check.py --ip "$BOARD_IP" --count 100 --size 1024
python3 network/tools/udp_check.py --ip "$BOARD_IP" --count 600 --size 1472
```

第二組 UDP 測試會跨過 512 個槽的循環邊界。主機逐筆發送並比對完整 echo，不是頻寬壓力測試。
成功時會列印 `PASS: ... echoed exactly through DDR2`；這必須由真實封包回覆支持，不能只用編譯成功代替。

若要暫時改回固定 IP，將 `network/firmware/net_config.h` 的 `NET_USE_DHCP` 改為 `0`，重新編譯韌體、執行 `finalize_hw.tcl` 並下載。

### 實板驗收結果（2026-12-13）

使用含 RX_DV 修正的橋接器重新建置的 `network.bit`（`build_hw.tcl` 與 `check_hw.tcl` 都通過，setup +1.239 ns、hold +0.034 ns）。

| 項目 | 結果 |
| --- | --- |
| 重複燒錄 | 12 次開機都印出 `READY: 192.168.1.113`，每次 `RXiparp` 都大於 0（修正前的 `network.bit` 3 次中 1 次 `RX=0`） |
| DDR2、PHY | 每次 `DDR PASS`；`PHY ID=0007:C0F1`，100 Mb/s 全雙工，`SYMERR=0` |
| ping | 10/10，平均 0.275 ms；`ping -i 0.01` 連續 200 筆 0% 遺失 |
| `udp_check.py` | 100 × 1024 B 與 600 × 1472 B 都 `PASS` |

ping 與 UDP 在第 12 次開機上執行。尚未測試的項目：DHCP 續租、實體斷線後恢復、長時間連續運作。修正的原因與 ILA 數據見 [RX ILA 追查紀錄](../rtos/RX_ILA_DEBUG.md)。

## 排錯與驗證範圍

| UART／主機現象 | 檢查方向 |
| --- | --- |
| 沒有 UART 輸出 | 確認下載的檔案、UART 埠／速率、CPU reset、DDR2 calibration |
| `DDR FAIL` | 記錄位址；先處理記憶體，不繼續測網路 |
| `Timer IRQ did not advance` | 中斷向量、AXI INTC、timer 連線 |
| PHY ID 全 0 或全 1 | MDIO、PHY address 1、reset 與 50 MHz clock |
| PHY link timeout | 網路線、對端 100M 全雙工能力、參考時脈 |
| DHCP 一直等待 | DHCP server 是否啟用、網路／VLAN、MAC/RMII 收發；直連時是否根本沒有 DHCP server |
| 有 READY，ping 不通 | MAC/RMII 收發、ARP、主機路由與防火牆 |
| UDP echo timeout／內容不同 | 記錄封包編號、ARP、RX queue、DDR2 槽與中斷狀態 |

### DHCP 等待時的診斷版

啟動時若顯示 `TX submit failed`，表示驅動程式無法提交該封包。若顯示 `submitted=1`，表示已提交；`received` 是符合測試內容的回包長度，`other` 是輪詢期間收到但內容不同的封包數。若只有廣播通過，可優先檢查 MAC 本機位址設定及單播接收過濾，並再次冷啟動確認結果是否一致。

每 30 秒的等待訊息後會列出 `NET DIAG` 與 `MAC DIAG`。必須先下載含此診斷功能的新 bitstream，舊版只會顯示等待訊息。

- `TXreq`／`DHCPtx`：交給 MAC 驅動的發送呼叫／UDP 68→67 發送呼叫次數，**不是線路上已成功送出的證明**。`TXerr` 為該呼叫回傳的錯誤數。
- `RXiparp`：驅動交給 lwIP 的 IPv4／ARP 封包數；`DHCPrx` 為其中 UDP 67→68 的封包數，尚未核對 DHCP transaction ID，可能包含其他主機的廣播回覆。
- DHCP `state=6` 為 SELECTING（等 OFFER），`state=1` 為 REQUESTING（要求租約），`state=8` 為位址檢查，`state=10` 為 BOUND。`tries` 是目前狀態的嘗試次數。
- `GIER` 的 bit31 是 MAC 全域中斷使能。`TSR0/1` 的 bit0 為 TX busy，`RSR0/1` 的 bit0 為 RX done；兩組是 ping-pong buffer。不要把單次 busy 快照判定成故障，需比較多次輸出。

若 `DHCPtx` 持續增加、`DHCPrx=0`，仍無法單憑此區分 server／網路問題與板子 TX/RX 問題。下一步應在 DHCP server、直連主機或交換器鏡像埠抓包：

```bash
sudo tcpdump -ni <測試介面> -e -vv 'udp port 67 or udp port 68'
```

板子的 MAC 為 `02:00:00:00:00:10`。確認 DISCOVER 是否真的到達 server，以及 OFFER／ACK 是否送回；一般交換器上的其他主機不一定看得到送給板子的 unicast 回覆。PHY LINK 訊息僅證明連線協商，不證明 DHCP 封包路徑。

### 用 ILA 擷取 ARP 接收波形

完成網路硬體與韌體建置後，可用下列指令產生診斷映像：

```bash
/tools/Xilinx/Vivado/2024.2/bin/vivado -mode batch -source network/scripts/build_rx_ila.tcl
```

在 Hardware Manager 連接板子，使用 Program Device 載入同一個 `build/network/rx_ila/` 目錄的 `network.bit` 與 `network.ltx`。等 UART 顯示 READY，在 Vivado Tcl Console 執行：

```tcl
source network/scripts/arm_rx_ila.tcl
```

腳本以 50 MHz 取樣，將觸發條件設成 RMII 橋接器第一級取樣後的 `ETH_CRSDV` 上升緣，保留 256 筆觸發前資料。五組探針依序觀察取樣後的 CRS_DV、RXD、RXERR，以及橋接器輸出的 MII RX_DV、RXD。ILA 等待觸發後，從電腦執行 `ping -I enp4s0 -c 3 192.168.1.10`。任何接收活動都可能觸發；板子與電腦直連可減少其他封包。擷取完成後在 Hardware Manager 上傳波形，檢查 CRS_DV 活動後有沒有 MII RX_DV，以及資料是否對應 ARP。

### RMII 功能模擬

```bash
bash network/sim/run.sh
```

測試以 EthernetLite 相同的 MII 上升緣輸出方式檢查 TX dibit 序列。RX 方向送出 16 個訊框：兩種相對於 25 MHz 時脈的起始相位、連續或尾端交替的 CRS_DV、前導碼前 0～3 個閒置 dibit（LAN8720A 會先送 `00`）。
兩個檢查器分別在 MII RX clock 的上升與下降緣取樣，RX_DV 期間的每一個取樣都要符合：恰好 144 個 nibble，依序是前導碼、SFD、訊框與 FCS。多出一個 nibble，無論在前導碼之前或 FCS 之後都算失敗。修正前的橋接器會在這裡失敗。
ODDR 使用理想時脈轉送模型，這不是含板級延遲或實體 MAC 的模擬。透過 Vivado XSI 執行，log 位於 `build/network/rmii_sim/`。腳本檢查模擬狀態及所有比對完成後設定的 passed 訊號。

可透過 JTAG 檢查 `network_stage`、`ddr_failed_addr`、`udp_rx`、`udp_tx`、`udp_dropped`。
stage 1 為 DDR 測試，2 為 IRQ／PHY，3 為 lwIP 初始化／等待 DHCP，4 為 IP 可用的主迴圈；失敗時高位加入 `0xDEAD0000`。

初版不支援 10 Mb/s、TCP、IPv6、分片、實體鏈路斷線後自動恢復或生產環境強健性保證。DHCP 租約重試／續租不等於實體 PHY 斷線恢復。
DDR2、PHY ID、link、ping、UDP 及長時間測試應逐項記錄，不把其中一項成功推論成全部通過。

## RMII 來源與時序依據

Vivado 2024.2 本機沒有舊教學中的 `mii_to_rmii` IP，因此使用固定版本的 ADI 開源 RTL，保留其授權與原始通知，選用 GPL v2 授權分支。
詳細來源見 [third_party 說明](../third_party/adi_mii_to_rmii/README.md)。

`network.xdc` 的 PHY 邊界值參考 LAN8720A 的 REF_CLK In Mode：RX output valid 最大 14 ns、hold 最小 3 ns、TX setup 最小 4 ns。
TX hold 使用 2 ns 的保守值（datasheet 最小 1.5 ns），另外加入假設的 0.5 ns 板級裕量：RX max/min 為 14.5/2.5 ns，TX max/min 為 4.5/−2.5 ns。目前沒有實測 PCB trace skew，這份初版邊界約束不能代替板級時序量測。

PHY 時脈為 −45°，RX 取樣使用前一個 PHY 參考邊緣送出的 dibit。四個 RX 輸入到第一級取樣暫存器使用 setup multicycle 2，保留其預設的下一次更新 hold 檢查，沒有另設 `-hold 1` 把 hold 檢查退回較早邊緣。請成對閱讀 RX setup／hold 報告，不能只看 setup slack。

EthernetLite 自帶的獨立 MII primary clocks 由本設計真正的 50 MHz ÷ 2 generated clocks 取代。carrier／collision 跨入 AXI 時脈的兩級同步器標示 `ASYNC_REG`，例外僅到第一級 D pin；資料路徑仍需符合時序。MDIO 外部管理介面的輸入／輸出延遲尚未完整建模，因此 timing pass 不能解讀成所有板級介面均已完成簽核。

- [Digilent Nexys A7 官方手冊](https://digilent.com/reference/_media/reference/programmable-logic/nexys-a7/nexys-a7_rm.pdf)，Ethernet 與 DDR2 章節。
- [Microchip LAN8720A datasheet](https://ww1.microchip.com/downloads/en/DeviceDoc/00002165B.pdf)，RMII REF_CLK In Mode timing。
- [ADI 轉換核心說明](https://developer.analog.com/docs/hdl/library/util_mii_to_rmii/index.html)。

### EthernetLite MAC 時鐘下篩選指定 ARP

載入 `build/network/dual_rx_ila/network.bit` 和同目錄的 `network.ltx` 後，在 Vivado Tcl Console 執行：

```tcl
source /home/samueljiang/Workspace/FPGAGetStartedAgain/network/scripts/capture_mac_arp.tcl
```

腳本以 MAC RX 暫存器的 `phy_dv_reg` 上升緣觸發，每次擷取後檢查 EthernetLite 已鎖存的 nibble 串流。它只接受目的 MAC 為廣播、來源 MAC 為 `3c:cd:36:63:18:ef`、ARP sender IP `192.168.1.123`、target IP `192.168.1.10` 的 Request。其他訊框會被略過並重新擷取，符合時輸出 `MAC_ARP_MATCH=...` 的 CSV 路徑。最多嘗試 50 個訊框。

腳本等待時，在電腦執行：

```bash
sudo arping -I enp4s0 -s 192.168.1.123 -c 30 192.168.1.10
```

