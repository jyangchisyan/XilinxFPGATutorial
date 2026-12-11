# 第 01 課：現況與啟動流程

[課程目錄](README.md) · [下一課](02-hardware.md)

## 學習目標

辨認 FPGA 設定檔與 Linux 開機所需的資料，並說出現有設計的驗證範圍。

## 系統現況

現有網路版本的 CPU 經 AXI 連接 DDR2、UART、計時器、中斷控制器及 EthernetLite。DDR2 映射在 `0x80000000–0x87ffffff`，容量 128 MiB。UART 使用 115200、8N1。上板已通過位址探測及前 1 MiB 的 DDR 測試。

PHY 可辨識並協商 100 Mb/s 全雙工，但使用者回報單播與廣播近端回環皆無回包，DHCP 尚無租約。相關細節見 [網路驗證紀錄](../../../network/VALIDATION.md)。

## 啟動時有哪些部分？

```text
FPGA bitstream → MicroBlaze 硬體與周邊
                     ↓
開機載入程式或 JTAG → Linux 核心 + 裝置樹 + 根檔案系統
                     ↓
Linux 初始化記憶體與驅動 → 啟動使用者空間 → shell
```

bitstream 定義硬體電路。核心管理記憶體、行程及驅動。裝置樹描述 CPU、記憶體和周邊的位置與中斷。根檔案系統提供 init 程式、shell 和其他工具。載入方式決定各映像如何放進 DDR，以及如何交給核心。

建議先研究透過 JTAG 載入的 UART 啟動路線，再規劃獨立儲存裝置開機。每一種路線都需要依實際工具版本與核心建立啟動配置。

## 練習

將 bitstream、核心、裝置樹、根檔案系統各用一句話描述，再指出目前專案哪個資料夾保存裸機網路韌體。

<details><summary>參考答案</summary>

裸機網路韌體位於 `network/firmware/`。四項組件各自負責硬體、系統管理、硬體描述和使用者空間。
</details>

過關標準是能畫出從 FPGA 設定到 shell 的流程，並指出尚未完成 Linux 實板驗證。
