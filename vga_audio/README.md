# Nexys A7：VGA Nyan Cat 搭配音樂

上板結果：**使用者確認合併映像有音樂輸出**。畫面已在先前獨立 VGA 映像上確認顯示正常；合併映像的畫面結果尚未單獨回報。

此獨立映像同時輸出 [VGA Nyan Cat 像素圖](../vga/README.md)與 J8 單聲道音訊。畫面沿用已上板顯示正常的 [`nyan_vga.v`](../vga/rtl/nyan_vga.v)。新增 [`nyan_music.v`](rtl/nyan_music.v) 用一段循環的 Nyan Cat 主旋律 chiptune 編曲取代原本固定 1 kHz 測試音；它是音符合成，不含原錄音檔。音符輪廓參考 [Nyan Cat 鋼琴音符整理](https://pianoletternotes.blogspot.com/2017/02/nyan-cat.html)。

## 電路與控制

- 100 MHz 板載時脈供 VGA 與音訊使用；VGA 輸出 640×480、約 59.5 Hz。
- 音符每 100 ms 前進一步，32 步循環約 3.2 秒；每步尾端短暫回到 50% PWM 占空比，讓音符分離。
- 8-bit PWM 載波為 390.625 kHz，音符在 C#5、D5、D#5、F#5 與 G#5 間切換。`AUD_PWM` 使用低電位／高阻抗輸出，以符合 Nexys A7 音訊輸入要求。
- `SW0=ON` 時 J8 播放、LED0 亮；`SW0=OFF` 時音訊關閉，VGA 畫面繼續顯示。按 CPU RESET 會重新開始畫面與旋律。

頂層是 [`nyan_show.v`](rtl/nyan_show.v)，接腳見 [`nyan_show.xdc`](constraints/nyan_show.xdc)。

## 建置

從專案根目錄執行：

```bash
/tools/Xilinx/Vivado/2024.2/bin/vivado -mode batch -source vga_audio/scripts/build.tcl -log build/vga_audio_build.log -journal build/vga_audio_build.jou
```

成功後輸出 `build/vga_audio/nyan_show.bit`、`timing.rpt` 與 `drc.rpt`。腳本要求 setup、hold slack 均非負。

本次 Vivado 2024.2 建置已完成：DRC 0 errors，setup slack **+3.010 ns**、hold slack **+0.223 ns**，bitstream 已產生。

## 上板驗證

1. VGA 螢幕接板上 VGA 埠，耳機或有源喇叭接 J8，先將音量調低。
2. 燒錄：

   ```bash
   /tools/Xilinx/Vivado/2024.2/bin/vivado -mode batch -source scripts/program.tcl -tclargs build/vga_audio/nyan_show.bit
   ```

3. 確認螢幕顯示貓、彩虹與星點；將 SW0 切到 ON，確認 J8 播放循環旋律，切到 OFF 確認聲音停止而畫面仍在。

先前的 VGA 畫面與固定 1 kHz 測試音各自已上板成功；合併映像現在也已由使用者確認有音樂輸出。尚未分別回報合併映像的 VGA 畫面、SW0 靜音切換或旋律頻率量測。燒錄它會取代原本的 DHCP 網路設計；要恢復網路功能，重新燒錄 `build/network/network.bit`。
