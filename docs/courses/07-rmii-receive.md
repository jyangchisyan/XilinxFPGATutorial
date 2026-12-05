# 第 07 課：用波形找出 RMII 接收尾端錯誤

[上一課：DDR2、重置與時序](06-ddr-reset-and-timing.md) · [課程目錄](README.md) · [下一課：DHCP 與 DDR2 UDP](08-dhcp-and-udp.md)

## 目標

追蹤封包從 LAN8720A 到 EthernetLite MAC 的路徑，理解為何 PHY link 正常不等於 MAC 已收到封包，並用 ILA 檢查 RX_DV 結束時序。

## 訊號路徑

```text
RJ45 → LAN8720A → RMII CRS_DV/RXD → RMII→MII 橋接器
     → MII RX_DV/RXD → EthernetLite → 中斷 → lwIP
```

在 [橋接器 RTL](../../third_party/adi_mii_to_rmii/phy_mac_link.v) 尋找 `mii_rx_dv`。修正前，frame-valid 的下降緣延後了一個 50 MHz 週期；MAC 的 25 MHz RX clock 因此可能多取樣一個 nibble。現在 `mii_rx_dv` 直接跟隨 `data_valid`。

## 動手檢查

1. 先讀 [RX_DV 上板驗證紀錄](../../network/RX_DV_FIX.md)，找出修正前 `145` 與修正後 `144` 個 MAC 取樣的差別。
2. 在 [ILA 建置腳本](../../network/scripts/build_rx_ila.tcl) 找出 bridge 與 MAC 各自使用的取樣時脈。
3. 比較 UART 的 `RX DIAG`：`doneIRQ` 是 MAC RX done 中斷數，`callback` 是接收 callback 次數，`RXiparp` 是送入 lwIP 的 IPv4／ARP 封包數。

## 思考與驗收

對一個含 8-byte 前導碼／SFD 與 64-byte 訊框／FCS 的封包，MAC 應看到 `(8 + 64) × 2 = 144` 個 nibble。請說明為何多一個 nibble 可能讓 MAC 不接受訊框。

**已驗證：** 修正後 ILA 顯示 144 個有效 nibble、擷取訊框的 FCS 正確；UART 的 RX done、callback 與 IPv4／ARP 計數增加，固定 IP `192.168.1.10` 可 ping 回覆。

**驗收：** 能指出 `PHY LINK`、`RX_DV`、`RX done`、`lwIP` 四層各自證明什麼，以及哪一步仍需實際封包確認。
