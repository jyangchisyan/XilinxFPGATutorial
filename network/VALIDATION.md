# 本機驗證紀錄

本頁記錄 2026-11-27 的早期狀態。2026-11-30 的 RX_DV 修正已上板驗證，固定 IP ping 可回覆；後續結果見 [RX_DV 修正與上板驗證](RX_DV_FIX.md)。

日期：2026-11-27。板型目標：Nexys A7-100T，`xc7a100tcsg324-1`。工具：Vivado／Vitis 2024.2。

這份紀錄包含離線建置、靜態檢查與使用者提供的上板 UART 診斷；尚無 DHCP 租約、ping 或 UDP echo 成功的實際結果。

## 已完成

| 項目 | 結果 |
| --- | --- |
| Block Design | 驗證與 XSA 匯出成功；BRAM 為 256 KiB |
| standalone＋lwIP BSP | 重新產生並 clean all 編譯成功；啟用 DHCP，保留應用程式管理 PHY 的策略 |
| 應用程式 | PHY 回環＋DHCP 診斷版以 `-Wall -Wextra -Werror` 編譯與連結成功；text 81472、data 1236、bss 161832 bytes；固定 IP 模式另通過相同警告設定的語法檢查 |
| 連結空間 | 總計 244540 bytes，包含 32 KiB heap；另保留至少 16 KiB stack 的連結檢查通過 |
| 韌體嵌入 | Vivado `Memdata 28-144` 確認 BRAM INIT 來自 `build/network/firmware/network.elf` |
| 最終 setup／hold | +1.316 ns／+0.034 ns；TNS、THS 均為 0 |
| RMII RX setup／hold | 最差 +1.412 ns／+1.251 ns；setup 為 22.5 ns 邊緣間距，hold 為 2.5 ns 邊緣間距 |
| MII 時脈 | TX、RX 均為 generated clock，master 為 50 MHz `clk_out3_system_clk_wiz_0_0`，period 40 ns |
| TX 實際位置 | TXD[0]、TXD[1]、TXEN 均位於 `OLOGIC` 的 `OUTFF` |
| RMII 包裝模組 | 無額外 BUFG；使用 MAC 內建緩衝 |
| Bus skew | 四項 FIFO gray-pointer 約束均通過 |
| DRC | 0 Errors，7 筆 Warning，見下節 |
| 產出 | `build/network/network.bit`、`system.xsa`、`routed_checked.dcp` |

本次在完成 RTL 合成與佈線後，透過 `finalize_hw.tcl` 重新載入修正的板級取樣約束並檢查相同的實體硬體，通過後才匯出產物。接著使用獨立的 `check_hw.tcl` 讀回 checkpoint 驗證。
`build_hw.tcl` 已整合這個收尾流程；最後的腳本版本尚未另外執行一次完整的乾淨重建。

主要成功訊息：

```text
NETWORK_BUILD_PASS: setup=1.316 hold=0.034
NETWORK_CHECK_PASS: setup=1.316 hold=0.034
```

DHCP 更新沿用原佈線，重新載入新 ELF 並執行 `write_bitstream`；`Memdata 28-144` 再次確認新韌體進入 BRAM INIT，XSA 內的 bitstream 也與輸出的 `network.bit` 完全相同。
DHCP fine／coarse timer 已連結進 ELF；實際 DHCP 租約取得、續租、失效與重新取得仍未實測。

最新韌體紀錄為 `build/network_dhcp_bsp.log`、`build/network_dhcp_bsp_compile.log`、`build/network_dhcp_firmware.log`、`build/network_dhcp_finalize.log`。原硬體檢查紀錄是 `build/network_check.log`，另有 `build/network/` 下的 timing、RMII、clock、bus skew、DRC、CDC 報告。
後續診斷版紀錄為 `build/network_dhcp_diag_firmware.log` 與 `build/network_dhcp_diag_finalize.log`，同樣通過 setup／hold 檢查。新增的發送呼叫計數不等於實體封包發送成功。
最新 PHY 回環版紀錄為 `build/network_loopback_firmware.log` 與 `build/network_loopback_finalize.log`，時序仍為 setup +1.316 ns、hold +0.034 ns。該版實板回報 `received=0 TSR0=00000000 RSR0=00000000`，隨後重新協商至 100 Mb/s 全雙工。
雙封包診斷版新增單播與廣播對照、送出提交結果及其他收包計數。建置紀錄見 `build/network_loopback_compare_firmware.log` 與 `build/network_loopback_compare_finalize.log`。
RMII 功能模擬以 XSI 通過 TX 序列比對及四個 RX frame 測試，涵蓋兩種起始相位及兩種 CRS_DV 尾端。此模型使用理想 I/O 與測試資料產生器，實體 MAC 及 PHY 仍需實板驗證。
較早的 `build/network_build.log` 保留取樣約束修正前的失敗結果，不能與最終 checkpoint 的報告混用。

本次檔案 SHA-256：

```text
network.bit  26d075851048cb376101fc616f1b77f80caa8941cfbacccc5d43f41169231ad9
network.elf  b55e0d8b935c7c5690fde010d0824e2a6e08dc609da3a8019b932d2e8072a53c
```

## 使用者提供的上板結果

UART 顯示 `DDR PASS: address probes + 1 MiB pattern test`、`PHY ID=0007:C0F1` 與 `PHY LINK: 100 Mb/s full duplex`。之後持續顯示 DHCP 等待訊息，尚未取得租約。
這些輸出支持記憶體啟動測試與 PHY 協商通過，不能推論 MAC／RMII 的資料封包已正常收發；完整 128 MiB RAM 測試也未完成。

使用者確認接到有 DHCP 功能的區域網路。後續診斷輸出為 `TXreq=4 TXerr=0 RXiparp=0 DHCPtx=4 DHCPrx=0 state=6 tries=4`，MAC 為 `GIER=80000000 TSR0=00000008 TSR1=00000000 RSR0=00000008 RSR1=00000000`。
這表示已提交 DHCP 發送呼叫，MAC 中斷使能，尚無 IPv4／ARP 送入 lwIP；不能單憑這些值證明線上 DISCOVER 已送達 server，也不能區分網路埠／VLAN／server 策略與板端資料路徑問題。

## 仍須確認

- DRC 保留 `CFGBVS-1`（未明示 configuration bank 電壓屬性）、5 筆 PDRC LUT 配置警告與 1 筆 MIG `REQP-1709`。沒有將 Warning 說成零告警簽核。
- CDC 保留 4 筆 `CDC-11 Critical`，位於 EthernetLite 內部 reset 同步分支；另有 2 筆 `CDC-8` 與 11 筆 `CDC-15` Warning。這些未新增 waiver，仍需配合 IP 的 reset／FIFO 行為檢查與實際反覆 reset 測試。
- MDIO 外部輸入／輸出延遲尚未完整建模。RMII 的 0.5 ns 板級裕量是假設，尚無 PCB trace skew 實測。
- DHCP 取得／續租、ping、UDP echo 與 600 筆循環邊界測試仍待成功結果；雙封包對照版的上板輸出尚待取得。

JTAG 預檢確認本執行環境無法開啟本機 TCP，且沒有 `/dev/bus/usb`；雖偵測到主機的 Digilent 裝置，對應 USB node 無法存取。因此沒有從此環境嘗試燒錄。
請依 [操作文件](README.md) 在主機終端機下載，開啟 115200 8N1 UART，再按 CPU RESET 取得完整診斷輸出。
