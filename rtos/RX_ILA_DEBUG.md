# RMII 接收間歇失效：ILA 追查與修正

日期：2026-12-13。平台：Nexys A7-100T、MicroBlaze、AXI EthernetLite、ADI RMII→MII 橋接器、LAN8720A（100 Mb/s 全雙工）。Vivado 2024.2。

## 結論

部分開機整段收不到封包，原因在 RMII→MII 橋接器的 RX_DV。它持續奇數個 50 MHz 週期，25 MHz 的 MII RX clock 依相位取樣 144 或 145 次。
壞的相位會讓 MAC 在 FCS 之後多收一個 nibble，CRC 檢查失敗，訊框被丟掉。
相位在開機時決定，之後固定，所以一次開機要嘛全好、要嘛全壞。

修正在 `third_party/adi_mii_to_rmii/phy_mac_link.v`：每個 nibble 帶自己的 valid 位元，和資料走同一條管線。
修正後 `rtos.bit` 12 次開機全部取得 DHCP 租約；修正前是 7 次中 3 次。

## 症狀

| 觀察 | 失敗的開機 |
| --- | --- |
| PHY | 100M 全雙工 link up |
| TX | 正常；`NET DIAG` 的 `TX`、`DHCPtx`、`IRQ` 持續增加，主機看得到 DHCP DISCOVER |
| RX | `RX=0`、`DHCPrx=0`；EthernetLite RSR 的 done 位元從未被設起 |
| 恢復 | 整次開機都不會自行恢復；重新燒錄則有機會變好 |

這不是 FreeRTOS 的問題。2026-12-12 的交叉測試中，裸機 `network.bit` 3 次失敗 1 次，裸機 ELF 放進 RTOS 硬體 3 次失敗 1 次，`rtos.bit` 7 次失敗 4 次。

## 原本的懷疑

EthernetLite 的 RX 路徑是：IO 正反器 → 非同步 FIFO（`xpm_fifo_async`，寫入端 MII RX clock、讀出端 AXI clock）→ AXI 端的 RX 狀態機。
FIFO 只在 MAC 全域重置時重置。橋接器在 PHY 重置期間（約 1 ms）會停住 MII RX clock，所以一開始懷疑 FIFO 的重置與 RX clock 啟動之間有競爭。
ILA 結果推翻了這個假設：失敗時 FIFO 的重置狀態機正常回到 idle，資料也正常進出 FIFO。

## ILA 配置

`scripts/build_rx_ila.tcl` 讀取 `synth_1` 的網表，在記憶體中插入三個 ILA（深度 2048），再完成實作。專案的 run、`rtos.bit` 與 XSA 都不會被改動。

| ILA | 時脈 | 探針 |
| --- | --- | --- |
| `ila_br` | 50 MHz ref_clk | 取樣後的 CRS_DV／RXD、`data_valid`、nibble 暫存器、25 MHz RX clock、`clk_phase`、`sopack` |
| `ila_mrx` | MII RX clock | MAC 輸入正反器（DV、RXD）、FIFO 寫入端的 `rst_s`、`wr_rst_busy`、`full`、`wr_en`、寫入重置狀態機 |
| `ila_axi` | AXI clock | FIFO 輸出字組（6 bit）、RX 狀態機 9 個狀態、`empty`、`rd_en`、`rd_rst_busy`、讀出重置狀態機 |

每個 ILA 只能接自己時脈域的訊號。第一版把寫入端的 `fifo_wr_rst_ic` 接到 `ila_axi`，setup 時序差了 −0.125 ns，腳本因此拒絕產生映像。移到 `ila_mrx` 後時序通過（min +0.024 ns、max +0.999 ns）。

`scripts/capture_rx_ila.tcl` 燒錄映像，等 12 秒讓韌體開機並送出 DHCP，然後擷取：

- `ila_axi` 在 FIFO 輸出字組不為 0 時觸發，也就是有訊框進入讀出端。
- `ila_br` 在 CRS_DV 上升時觸發，`ila_mrx` 在 MAC 的 DV 上升時觸發。

## 擷取結果

先後燒錄 ILA 映像兩次。第 1 次（`f1`）取得租約，第 2 次（`f2`）`RX=0`。兩次各抓到一個主機 192.168.1.118 送往 192.168.1.255 的 64-byte UDP 廣播。

### RX 狀態機

| | `f1` 成功 | `f2` 失敗 |
| --- | --- | --- |
| 前導碼與 SFD 偵測 | `waitForSfd1` → `sfd1CheckBusFifoEmpty` → `startReadDestAdrNib` | 相同 |
| 讀取資料 | `startReadDataNib` | 相同 |
| 結尾 | `crcCheck` → **`rxDone`** | `crcCheck` → **`rxAbortRst`** |
| FIFO 讀出、DV 為 1 的 nibble | 144 | 145 |

從 FIFO 讀出的位元組重新計算 CRC32，兩次都正確。失敗那次在 FCS 之後多了一個值為 `0`、DV 為 1 的 nibble。MAC 把它算進 CRC，於是中止接收。

### MAC 輸入端

| 擷取 | DV 取樣數 | 前導碼 `5` 的個數 | 結果 |
| --- | --- | --- | --- |
| `f1` | 144 | 15 | 正確 |
| `f2` | 237 | 15 | 多 1 個（較長的訊框） |
| `bad1`（另一次失敗的開機） | 271 | 15 | 多 1 個 |

前導碼都是 15 個 `5`，多出的 nibble 都在最後。

### 橋接器

| 擷取 | `data_valid` 長度（50 MHz 週期） | `data_valid` 上升時的 RX clock | `clk_phase` |
| --- | --- | --- | --- |
| `f1` 成功 | 289 | 1 | 0 |
| `f2` 失敗 | 473 | 0 | 1 |
| `bad1` 失敗 | 541 | 0 | 1 |

長度永遠是奇數。成敗只取決於 `data_valid` 開始時 25 MHz RX clock 的相位。

## 原因

ADI 橋接器在偵測到前導碼時（`sopack`）把 `data_valid` 設為 1，在 CRS_DV 連續兩個 dibit 為 0 後（`eopack`）清為 0。
這段區間是 `4 × 訊框位元組數 + 1` 個 50 MHz 週期，比資料多半個 nibble。
MII RX clock 由 ref_clk 二分頻產生，自由運轉。長度 `2k + 1` 的區間會被它取樣 `k` 次或 `k + 1` 次，取決於區間起點落在哪個相位。

LAN8720A 內部的 nibble 時序和 FPGA 的二分頻都來自同一個 50 MHz，兩者之間的相位在每次開機（PHY 重置與橋接器重置）時決定。
所以每次開機都有約一半的機率落在壞的相位，而且之後所有訊框都一樣壞。

### 為什麼先前的修正與模擬沒有抓到

2026-11-30 的修正（`network/RX_DV_FIX.md`）讓 `mii_rx_dv` 直接跟隨 `data_valid`，拿掉一個額外延遲的下降緣。那次上板剛好是好的相位，所以看起來修好了。

原本的 `tb_rmii_bridge.sv` 只檢查 SFD 之後的 128 個 nibble。在模擬中把每次取樣都印出來：

| 模擬相位 | MAC 取樣數 | 前導碼 `5` 的個數 | 原測試 |
| --- | --- | --- | --- |
| `clk_phase=1` | 144 | 15 | 通過 |
| `clk_phase=0` | 145 | 0（第一個取樣是雜訊） | 通過 |

模擬的壞相位把多出的 nibble 放在前導碼之前，MAC 不在乎；板子上的壞相位則把它放在 FCS 之後。
時序報告顯示 MAC 輸入正反器的 same-edge hold 有 +0.494 ns，RTL 模型本身沒有錯。只是它和板上哪一端多出 nibble 的對應，和實際硬體不同。
重點是：只要 RX_DV 長度是奇數，總有一個相位會多取樣一次。測試必須檢查每一個取樣，不能只看 SFD 之後。

## 修正

`phy_mac_link.v`（100 Mb/s 路徑）：

```verilog
// 每次載入 mii_rxd_r1 時，一併記下這個 nibble 是否有效
if (nibble_valid | sopack_w) begin
  mii_rxd_r1   <= mii_rxd_r0;
  nibble_dv_r1 <= nibble_dv_w;
end
mii_rxd_r2   <= mii_rxd_r1;
nibble_dv_r2 <= nibble_dv_r1;

// 屬於這個訊框，且兩個 dibit 中至少一個 CRS_DV 為 1
assign nibble_dv_w = (sopack_w | data_valid) & (mii_rx_dv_r0 | mii_rx_dv_r1);
assign mii_rx_dv   = RATE_10_100 ? data_valid :
                     (clk_phase_res ? nibble_dv_r1 : nibble_dv_r2);
```

RX_DV 和 RXD 在同一個邊緣改變，每個 nibble 恰好維持兩個 ref_clk 週期，所以不論 MAC 在哪個相位取樣，都恰好取到訊框的每一個 nibble 各一次。
「至少一個 dibit 的 CRS_DV 為 1」是為了 RMII 的尾端規則：carrier 先消失時，PHY 會以 nibble 為單位切換 CRS_DV，直到資料送完。
10 Mb/s 路徑沒有改動。

## 驗證

### 模擬

`network/sim/tb_rmii_bridge.sv` 改為在 RX_DV 期間檢查每一個取樣：恰好 144 個 nibble，依序是 15 個前導碼、SFD、128 個訊框與 FCS nibble。
有兩個檢查器，分別在 MII RX clock 的上升與下降緣取樣，讓結果不依賴 MAC 實際落在哪個 50 MHz 邊緣。
測試涵蓋 16 個訊框：兩種起始相位 × 兩種 carrier 尾端 × 前導碼前 0～3 個閒置 dibit（LAN8720A 會在 CRS_DV 拉高後先送幾個 `00`）。

| 橋接器 | 結果 |
| --- | --- |
| 修正前 | `Fatal: checker 1: RX_DV longer than 144 nibbles` |
| 修正後 | `PASS`（`network/sim/run.sh` 與直接 `xsim` 都通過） |

### 上板

`build_hw.tcl` 完整重建：setup +0.964 ns、hold +0.013 ns。並確認繞線後的網表含有 `nibble_dv_r1_reg`、`nibble_dv_r2_reg`。

| 映像 | 取得 DHCP 租約 | `RTOS_SELFTEST` |
| --- | --- | --- |
| 修正前 `rtos.bit`（2026-12-12） | 7 次中 3 次 | — |
| 修正後 `rtos.bit`（2026-12-13） | 12 次中 12 次 | 12 次 PASS |

在第 12 次開機上：

- `ping` 10/10，平均 0.566 ms；`ping -i 0.01` 連續 200 筆 0% 遺失。
- `udp_check.py` 100 × 1024 B 與 600 × 1472 B 都 `PASS`。

`network/` 的裸機映像使用同一份橋接器，以 `network/scripts/build_hw.tcl` 與 `check_hw.tcl` 重新建置：setup +1.239 ns、hold +0.034 ns，網表含有 `nibble_dv_r1_reg`、`nibble_dv_r2_reg`。

| 映像 | 取得 DHCP 租約 |
| --- | --- |
| 修正前 `network.bit`（2026-12-12） | 3 次中 2 次 |
| 修正後 `network.bit`（2026-12-13） | 12 次中 12 次；每次 `RXiparp` 都大於 0 |

在第 12 次開機上：`ping` 10/10，平均 0.275 ms；`ping -i 0.01` 連續 200 筆 0% 遺失；`udp_check.py` 100 × 1024 B 與 600 × 1472 B 都 `PASS`。

## 重做擷取

先跑過 `build_hw.tcl`，讓 `synth_1` 是最新的：

```bash
/tools/Xilinx/Vivado/2024.2/bin/vivado -mode batch -source rtos/scripts/build_rx_ila.tcl \
    -log build/rtos/rx_ila/build.log -journal build/rtos/rx_ila/build.jou
/tools/Xilinx/Vivado/2024.2/bin/vivado -mode batch -source rtos/scripts/capture_rx_ila.tcl \
    -log build/rtos/rx_ila/boot1.log -journal build/rtos/rx_ila/boot1.jou -tclargs boot1
python3 rtos/tools/ila_summary.py build/rtos/rx_ila boot1
```

- `build_rx_ila.tcl` 的輸出在 `build/rtos/rx_ila/`：`rtos_ila.bit`、`rtos_ila.ltx`、`routed.dcp`、`timing.rpt`。時序不合格時會中止，不產生映像。
- `capture_rx_ila.tcl` 的第二個參數 `keep` 表示不重新燒錄，直接擷取目前正在執行的映像，適合在已經確認失敗的開機上使用。
- 某個 ILA 在時限內沒有觸發時，會印出 `RX_ILA_TIMEOUT`。`ila_axi` 沒觸發代表沒有任何訊框進入 FIFO 讀出端，此時改存一份立即擷取的 `*_ila_axi_idle.csv`。
- `ila_summary.py` 從 `build.log` 的 `ILA_PROBE` 行取得探針名稱，列出每個探針的首末值與變化次數。只要看 `rxDone` 與 `rxAbortRst` 哪一個有變化，就知道訊框是被接受還是被丟掉。

FIFO 輸出字組 `doutb[5:0]` 的位元順序：`doutb[5:2]` 是 nibble 的 bit 0～3（反序），`doutb[1]` 是 DV，`doutb[0]` 是 RX_ER。
