# Nexys A7 VGA：Nyan Cat 畫面驗證

上板結果：**使用者確認畫面顯示正常，VGA 輸出通過實體驗證。**

這份獨立 FPGA 映像使用板載 100 MHz 時脈，每四個時脈更新一個像素，輸出 25 MHz 像素速率、640×480 畫面，約 59.5 Hz。圖案是以 RTL 繪製的 Nyan Cat 風格像素貓、彩虹尾跡與星點；貓每八個 frame 上下移動四個像素。VGA 使用每色 4 bit 的板載輸出，HS／VS 低有效。

來源為 [`rtl/nyan_vga.v`](rtl/nyan_vga.v)，接腳設定為 [`constraints/vga.xdc`](constraints/vga.xdc)。此映像不含 MicroBlaze、DDR2、網路或音訊。

## 建置

從專案根目錄執行：

```bash
/tools/Xilinx/Vivado/2024.2/bin/vivado -mode batch -source vga/scripts/build.tcl -log build/vga_build.log -journal build/vga_build.jou
```

成功後得到 `build/vga/nyan_vga.bit`、`timing.rpt` 和 `drc.rpt`。腳本要求 setup 與 hold slack 均非負。

本次 Vivado 2024.2 建置已完成：DRC 0 errors，setup slack **+5.044 ns**、hold slack **+0.216 ns**，bitstream 已產生。

## 上板驗證

1. 用 VGA 線連接 Nexys A7 與支援 640×480 的顯示器，選擇顯示器的 VGA 輸入。
2. 從專案根目錄燒錄：

   ```bash
   /tools/Xilinx/Vivado/2024.2/bin/vivado -mode batch -source scripts/program.tcl -tclargs build/vga/nyan_vga.bit
   ```

3. 觀察 FPGA DONE LED 與顯示器：預期有深藍背景、彩虹、貓與星點，貓會緩慢上下移動。
4. 按 CPU RESET，畫面會重新從初始掃描位置開始；若顯示器短暫重新同步屬預期現象。

若顯示器沒有訊號，先檢查 VGA 線、輸入來源與 DONE；若有畫面但色彩錯誤，核對 VGA R/G/B 的 12 個接腳；若畫面偏移或無法鎖定，檢查 HS／VS 接腳與 25 MHz 像素速率。

燒錄這份映像會取代先前的音訊或 DHCP 映像。要恢復網路功能，重新燒錄 `build/network/network.bit`。

## 實際結果與範圍

使用者回報「畫面顯示正常」，確認 VGA 同步、RGB 輸出與像素圖在實際顯示器上可用。尚未分別量測像素時脈、水平／垂直同步頻率或每色電壓；本次驗證範圍是畫面能正常顯示。
