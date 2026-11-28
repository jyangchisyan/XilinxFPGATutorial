# Nexys A7-100T 實作課：從 FPGA 設定到 Debian 登入

這三課使用 vivado-risc-v v3.9.0。先前的 LED 實驗由 MicroBlaze 從 BRAM 執行韌體。這次下載的 bitstream 會在 FPGA 建立 64 位元 RISC-V 處理器，開機程式再從 microSD 載入 Debian。保留兩種設計各自的 bitstream 和軟體，才能重現各自的實驗。

1. [準備 bitstream 與 microSD](01-media.md)
2. [透過 JTAG 設定 FPGA，從 UART 觀察開機](02-program.md)
3. [登入 Debian 並驗證 CPU 架構](03-verify.md)

實驗紀錄中已看到 OpenSBI v1.8.1、U-Boot 2022.01、Linux 7.0.12-dirty 及 Debian 登入提示。上板驗收以學員在板上執行的指令為準。
