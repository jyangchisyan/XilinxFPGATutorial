# 第 02 課：CPU、記憶體與周邊

[上一課](01-overview.md) · [課程目錄](README.md) · [下一課](03-kernel-device-tree.md)

## 學習目標

對照現有 Block Design，列出 Linux 版本需要確認的 CPU 功能、位址與中斷。

## MMU 與 cache

MMU 將程式使用的虛擬位址轉換成實體位址，也參與存取權限管理。指令與資料 cache 儲存近期使用的資料，讓 CPU 減少等待外部 DDR 的時間。

在 Vivado 的 MicroBlaze Configuration Wizard 可查看 Linux with MMU 或 Low-end Linux with MMU 預設。記錄啟用的處理器功能，再和選定核心及工具鏈的設定核對。現有 [網路硬體腳本](../../../network/scripts/create_hw.tcl) 設定 `C_USE_ICACHE=0`、`C_USE_DCACHE=0`，尚未建立 Linux 專用配置。修改後還要檢查 cache 可快取的 DDR 範圍及周邊 MMIO 屬性。 [AMD MicroBlaze 設定說明](https://docs.amd.com/r/2022.1-English/ug1579-microblaze-embedded-design/MicroBlaze-Configuration-Wizard-Welcome-Page)

## 記憶體容量與周邊

現有 128 MiB DDR2 測試支持基本讀寫，仍需驗證實際 Linux 映像及執行時的容量。AMD 的 PetaLinux 硬體指南列出 MicroBlaze 平台至少 512 MB 的要求，因此本板不符合該指南列出的容量條件。精簡 Linux 的可行性需要選定版本後實測，不能預先保證成功。 [AMD PetaLinux 2024.1 硬體需求](https://docs.amd.com/r/2024.1-English/ug1144-petalinux-tools-reference-guide/Configuring-a-Hardware-Platform-for-Linux)

該指南也列出雙通道 timer、中斷、UART 等要求。檢查 UART interrupt 是否接入中斷控制器，並核對 timer 的實際 IP 設定與接線。Linux 版本應重新檢查 reset、時脈、MIG calibration 與 setup／hold。

## 練習

在 Block Design 填寫 CPU、DDR2、UART、timer 和 interrupt controller 的 IP 名稱、位址、時脈與中斷。對照 `network/scripts/create_hw.tcl`，列出每個仍需確認的欄位。

過關標準是能解釋 MMU 和 cache 的用途，並指出 128 MiB 與廠商指南的容量差異。
