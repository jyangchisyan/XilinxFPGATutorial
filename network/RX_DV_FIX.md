# Nexys A7 RMII 接收時序修正與上板驗證

日期：2026-11-30。平台：Nexys A7-100T、MicroBlaze、EthernetLite、ADI RMII→MII 橋接器、LAN8720A。Vivado 2024.2。

## 問題與修正

先前 PHY 可協商為 100 Mb/s 全雙工，主機也看得到板子送出的 DHCP Discover，但板端 `RXiparp=0`、沒有 RX done 中斷。ILA 曾擷取到 FCS 正確的 ARP request；MAC 的 RX_DV 卻涵蓋 145 個 nibble，比完整訊框多一個尾端零 nibble。

在 `third_party/adi_mii_to_rmii/phy_mac_link.v`，`mii_rx_dv` 現在直接取自 `data_valid`，移除下降緣額外延遲一個 50 MHz 週期的路徑。修改後重建一般映像與雙 ILA 診斷映像。橋接器模擬通過兩種接收相位與兩種 carrier 尾端測試。一般映像建置結果為 DRC 0 errors、setup slack +1.280 ns、hold slack +0.020 ns；韌體 ELF 已寫入 BRAM INIT。

## 燒錄與擷取

一般映像是 `build/network/network.bit`。診斷時使用配對的 `build/network/dual_rx_ila/network.bit` 與 `build/network/dual_rx_ila/network.ltx`；可在 Vivado Hardware Manager 的 Program Device 選取這兩個檔案。

在 Hardware Manager Tcl Console 載入探針後執行：

```tcl
set dev [lindex [get_hw_devices -filter {PART =~ "xc7a100t*"}] 0]
set_property PROBES.FILE {/home/samueljiang/Workspace/FPGAGetStartedAgain/build/network/dual_rx_ila/network.ltx} $dev
refresh_hw_device $dev
source /home/samueljiang/Workspace/FPGAGetStartedAgain/network/scripts/arm_dual_rx_ila.tcl
```

從主機送出封包，例如 `sudo arping -I enp4s0 -c 5 192.168.1.10`。兩個 ILA 觸發後匯出 CSV：

```tcl
set out /home/samueljiang/Workspace/FPGAGetStartedAgain/build/network/dual_rx_ila
foreach ila [get_hw_ilas -of_objects $dev] {
    set data [upload_hw_ila_data $ila]
    write_hw_ila_data -force -csv_file "$out/${ila}.csv" $data
}
```

`hw_ila` 沒有 `STATUS` 或 `CONTROL.TRIGGER_STATE` 屬性。擷取後出現「not armed; uploading previously captured data」是正常訊息，表示上傳已觸發的資料。

## 實際結果

兩個 ILA 於 21:33:08 觸發，CSV 位於 `build/network/dual_rx_ila/hw_ila_1.csv` 與 `hw_ila_2.csv`。橋接器端 `mii_rx_dv` 有效 289 個 50 MHz 取樣；MAC 端 `phy_dv_reg` 有效 144 個 25 MHz 取樣，恰好包含 16 個前導碼／SFD nibble 與 128 個訊框／FCS nibble，沒有先前多出的尾端 nibble。擷取到的封包是 EtherType `0x8899` 廣播訊框，FCS 與重新計算的 CRC32 相符；這份擷取本身並非目標 ARP。

UART 顯示：

```text
RX DIAG: IRQ=1132 doneIRQ=1111 callback=1111 RXiparp=547 RSR=00000008/00000000 IER=00000003
```

`doneIRQ` 與 `callback` 已增加，韌體辨識到 547 個 IP／ARP 封包。使用者確認 `ping 192.168.1.10` 可收到回覆。這些結果共同驗證 RMII 接收、MAC 收包與固定 IP 的 ARP／ICMP 路徑已運作；DHCP 取得租約仍需另行驗證。

## DHCP 與 UDP 後續上板結果

將 `NET_USE_DHCP=1`，並將 `NET_PHY_LOOPBACK_TEST=0`，避免開機時切換 PHY loopback。2026-11-30 的上板 UART 顯示 PHY 為 100 Mb/s 全雙工，隨後透過 DHCP 取得 `192.168.1.103/24`，gateway `192.168.1.1`。較早的 `RXiparp=0` 訊息是在取得租約前擷取，不能代表後續仍無法接收。

主機執行 UDP echo 測試後回報：

```text
PASS: 100 packets x 1024 bytes echoed exactly through DDR2
```

這驗證本次租約與 100 筆 UDP 封包經 DDR2 收包槽回送。600 筆循環邊界、DHCP 續租與斷線恢復尚未實測。

## 2026-12-13 後續：上面的修正只對一半的開機有效

RTOS 版在 7 次開機中有 4 次整段 `RX=0`；裸機 `network.bit` 也在 3 次中失敗 1 次。用 ILA 比對成功與失敗的開機後發現：`data_valid` 一律持續 289 個 50 MHz 週期（奇數）。25 MHz 的 MII RX clock 依開機時決定的相位取樣 144 或 145 次。上面記錄的那次上板剛好是好的相位。原本的模擬只檢查 SFD 之後的 nibble，壞的相位在模擬中把多出的 nibble 放在前導碼之前，所以沒有被抓到。

現在 `phy_mac_link.v` 讓每個 nibble 帶自己的 valid 位元，與 RXD 一起經過 r1/r2 管線與 `clk_phase` 選擇。`tb_rmii_bridge.sv` 改為在 MII clock 的兩個邊緣檢查 RX_DV 期間的每一個取樣。修正後 RTOS 映像與重新建置的 `network.bit` 各 12 次開機，全部取得 DHCP 租約；`network.bit` 在第 12 次開機上 ping 200 筆 0% 遺失，兩組 `udp_check.py` 都 `PASS`。ILA 數據、模擬比較與重做方法見 [rtos/RX_ILA_DEBUG.md](../rtos/RX_ILA_DEBUG.md)。
