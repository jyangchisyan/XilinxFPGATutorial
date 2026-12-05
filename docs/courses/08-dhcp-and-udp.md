# 第 08 課：DHCP 租約與 DDR2 UDP 回送

[上一課：RMII 接收](07-rmii-receive.md) · [課程目錄](README.md) · [下一課：PWM 音訊](09-pwm-audio.md)

## 目標

理解 MAC 收包修正後，如何讓 MicroBlaze 透過 DHCP 取得位址，並用 UDP echo 驗證資料確實經過 DDR2。

## 對照專案

- [網路設定](../../network/firmware/net_config.h)：`NET_USE_DHCP=1`，沒有固定 IP fallback；`NET_PHY_LOOPBACK_TEST=0`，開機直接使用正常 PHY 協商。
- [韌體主程式](../../network/firmware/main.c)：`dhcp_start()`、fine／coarse timer、`RX DIAG` 和 UDP 回送。
- [網路操作文件](../../network/README.md)：建置、燒錄與主機測試。

## 動手檢查

1. 畫出 `DHCP Discover → Offer → Request → ACK → READY`。指出 `NET DIAG` 的 `DHCPtx` 僅表示韌體提出發送請求，`READY` 才表示已取得租約。
2. 讀 UART 紀錄中的 `READY`、`NETMASK`、`GATEWAY`。這次上板取得 `192.168.1.103/24`，gateway `192.168.1.1`；下次租用位址可能不同。
3. 用 UART 印出的位址執行 `ping`，再執行：

   ```bash
   read -rp '輸入 UART 顯示的租用位址: ' BOARD_IP
   python3 network/tools/udp_check.py --ip "$BOARD_IP" --count 100 --size 1024
   ```

## 結果與驗收

實板已取得 DHCP 租約，且主機回報 `PASS: 100 packets x 1024 bytes echoed exactly through DDR2`。這確認 100 筆 UDP payload 經 DDR2 收包槽回送並逐筆比對成功。512 槽的循環邊界、600 筆測試、續租與斷線恢復尚未實測。

**驗收：** 能區分「PHY link 已建立」「已取得 DHCP 位址」「UDP payload 經 DDR2 正確回送」三種不同的證據。
