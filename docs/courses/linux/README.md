# MicroBlaze Linux 移植課程

[返回課程目錄](../README.md)

這組課程以 Nexys A7-100T 的現有 MicroBlaze、DDR2、UART 和 Ethernet 設計為例，從硬體需求開始，逐步理解 Linux 映像如何建立與啟動。建議先完成原課程 01、02、06。

| 順序 | 課程 | 學習成果 |
| --- | --- | --- |
| 01 | [現況與啟動流程](01-overview.md) | 說明 bitstream、核心、裝置樹與根檔案系統的關係 |
| 02 | [CPU、記憶體與周邊](02-hardware.md) | 列出 MMU、cache、中斷與記憶體的檢查項目 |
| 03 | [核心、驅動與裝置樹](03-kernel-device-tree.md) | 對照硬體描述與核心驅動 |
| 04 | [根檔案系統與啟動](04-rootfs-boot.md) | 解釋 initramfs、載入位置和 UART console |
| 05 | [驗證與除錯](05-validation.md) | 依啟動階段讀取訊息並定位問題 |

課程先提供移植的學習路線，Linux 硬體平台、映像與上板結果仍待建立與驗證。每一課可記下預測、操作、實際結果與解釋。
