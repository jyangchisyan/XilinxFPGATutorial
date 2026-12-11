# 第 05 課：驗證與除錯

[上一課](04-rootfs-boot.md) · [課程目錄](README.md)

## 學習目標

依可觀察到的啟動階段收集證據，逐步找出下一個檢查位置。

| 階段 | 觀察與檢查 |
| --- | --- |
| FPGA 設定 | 確認所下載 bitstream、DONE、reset 和 MIG calibration |
| 核心早期啟動 | UART 接線與速率、載入位址、CPU 設定、console 驅動及時脈 |
| 核心初始化 | 保存完整 log，檢查記憶體、裝置樹、timer 和中斷 |
| 根檔案系統 | 檢查 initramfs 是否載入、`/init` 是否存在且可執行，以及工具鏈 ABI |
| Shell | 檢查記憶體、裝置節點、`/proc`、`/sys` 和計時 |
| 網路 | 先完成板上 MAC／RMII／PHY 收發診斷，再驗證介面、DHCP、ping 與 UDP |

目前上板結果顯示 DDR 位址探測和 1 MiB pattern 測試通過，PHY ID 可讀且連線協商成功。單播與廣播近端回環都顯示已提交，但沒有收到回包，尚無 DHCP 租約。完整 DDR2、Linux 啟動及網路收發尚待驗證。

可用 UART 擷取開機日誌，記錄映像版本、bitstream 雜湊、設定、測試時間及從第一行開始的輸出。改動一次後重測，將結果與預測比較。

## 練習

假設看見核心訊息，最後出現無法執行 init。寫出兩個應檢查的根檔案系統項目。若連核心第一行都沒有，先列出兩個硬體或載入項目。

<details><summary>參考答案</summary>

檢查 initramfs 是否正確載入，以及 `/init` 是否存在、可執行並使用相容 ABI。沒有核心訊息時，可先查 UART 設定、核心載入位址及 CPU reset。
</details>

過關標準是能依最後一條可靠訊息選擇下一個檢查項目。
