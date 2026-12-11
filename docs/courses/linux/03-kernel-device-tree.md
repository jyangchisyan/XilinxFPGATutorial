# 第 03 課：核心、驅動與裝置樹

[上一課](02-hardware.md) · [課程目錄](README.md) · [下一課](04-rootfs-boot.md)

## 學習目標

說明核心設定、硬體描述及驅動如何互相配合。

Linux 核心需要針對 MicroBlaze 與實際 CPU 指令功能編譯，也需要與硬體端序一致。本專案裸機韌體目前使用 little-endian MicroBlaze 工具鏈；Linux 使用者空間需要 Linux 目標工具鏈與相容的 C 函式庫。工具版本應和選用的核心、建置系統一起記錄。

裝置樹描述實際存在的硬體。核心依節點的 `compatible`、位址、中斷、時脈等屬性配對與初始化驅動。來源 DTS 編譯為 DTB 後由啟動流程交給核心，或依選定的核心建置方式整合。

| 核對項目 | 專案中的對照資料 |
| --- | --- |
| CPU 與記憶體 | MicroBlaze 設定、DDR2 的位址與容量 |
| UART、timer | IP 型號、暫存器位址、clock、中斷 |
| 中斷控制器 | 硬體線路順序與中斷規格 |
| Ethernet | EthernetLite、MDIO、PHY 位址和中斷 |
| console | 實際 UART 節點與 Linux console 名稱 |

裝置樹的實際格式與必填屬性應查選定核心版本內的 binding。硬體變動後應重新匯出 XSA，依該版本支援的工具生成或更新裝置樹，再和 Block Design 比對。根據核心的 MicroBlaze 啟動文件核對 DTB 傳遞方式。 [Linux 核心 MicroBlaze 文件](https://docs.kernel.org/arch/microblaze/index.html)

## 練習

找出 `network/scripts/create_hw.tcl` 的 UART 與中斷接線，畫出「IP → 中斷控制器 → CPU」路徑。列出核心驅動和裝置樹各自提供的資訊。

過關標準是能指出硬體地址、裝置樹及核心驅動必須互相對應。
