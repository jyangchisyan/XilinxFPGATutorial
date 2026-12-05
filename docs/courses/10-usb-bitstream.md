# 第 10 課：從 USB 隨身碟讀取 FPGA 映像

[上一課：PWM 音訊](09-pwm-audio.md) · [課程目錄](README.md) · [下一課：VGA 像素圖](11-vga-nyan-cat.md)

## 目標

理解 Nexys A7 的 J5 USB Host 如何透過板上輔助控制器從隨身碟讀取 `.bit`，並用已驗證的音訊映像確認開機來源。

## 先分清兩種 USB

J6 PROG 是 JTAG／UART 連接；J5 USB Host 的輔助控制器可從 FAT32 隨身碟載入 FPGA bitstream。現有 MicroBlaze 設計沒有可直接讀取隨身碟任意檔案的 USB mass-storage 控制器與檔案系統驅動。這一課驗證的是 **FPGA 設定檔讀取**。

## 動手操作

1. 閱讀 [USB 隨身碟操作文件](../../usb/README.md)。先備份隨身碟，確認 FAT32，根目錄只放一個 `audio_tone.bit`。
2. 把 `build/usb/audio_tone.bit` 複製到根目錄；設定 JP1 為 USB/SD、JP2 為 USB，插入 J5。
3. 按 PROG 或重新上電，觀察 BUSY 與 DONE；成功後 SW0 切到 ON，從 J8 聽測試音。

## 驗收狀態

音訊映像已經由 JTAG 上板聽到聲音，USB 測試檔與原映像 SHA-256 相同。**USB 隨身碟開機本身尚未取得上板結果。** 待記錄 BUSY、DONE、LED0 與聲音四項結果後，才能宣稱 USB 讀取通過。

**驗收：** 能指出輔助控制器與 FPGA 的分工，並說明為何 JTAG 已能燒錄不等於 USB 隨身碟已驗證。
