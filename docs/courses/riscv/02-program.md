# 第二課：透過 JTAG 設定 FPGA

先接 USB-JTAG，在主機上開啟可互動的串列終端機。這塊板在本次實驗使用 /dev/ttyUSB1；重新插拔後可用 ls -l /dev/serial/by-id/ 確認。若使用 pySerial：

```bash
python3 -m serial.tools.miniterm /dev/ttyUSB1 115200
```

使用 8N1、關閉流量控制。保持終端機開啟，在另一個終端機從專案根目錄執行：

```bash
/tools/Xilinx/Vivado/2024.2/bin/vivado -mode batch \
  -source scripts/program.tcl \
  -tclargs build/riscv/v3.9.0/riscv-nexys-a7-100t.bit
```

確認 Vivado 印出的 FPGA_PROGRAM_FILE 是本次的 RISC-V 檔案。FPGA_PROGRAM_DONE=1 代表 FPGA 已完成設定。JTAG 暫時設定會在斷電後消失。

**觀察**：切回串列終端機，依序找出 OpenSBI、U-Boot、Linux 與 debian login。若終端機顯示 Permission denied，先檢查主機串列埠的存取權限。若 U-Boot 已有輸出卻停在讀卡錯誤，記錄最後一行並檢查卡片與映像寫入方式。[下一課](03-verify.md)
