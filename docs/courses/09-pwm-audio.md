# 第 09 課：用 PWM 產生單聲道測試音

[上一課：DHCP 與 DDR2 UDP](08-dhcp-and-udp.md) · [課程目錄](README.md) · [下一課：USB 隨身碟啟動](10-usb-bitstream.md)

## 目標

從計數器產生 1 kHz 測試音，理解 PWM 占空比如何經板上濾波器轉成 J8 的類比音訊。

## 對照專案

[音訊 RTL](../../audio/rtl/audio_tone.v) 使用 100 MHz 時脈、8-bit PWM 計數器與音調計數器：`100 MHz / 256 = 390.625 kHz` PWM；每 50,000 個時脈切換 25%／75% 占空比，因此完整週期為 100,000 個時脈，音調約 1 kHz。

Nexys A7 的 `AUD_PWM` 腳位須以低電位／高阻抗方式驅動。RTL 使用 `OBUFT`，不直接推高；板上的 pull-up 與濾波器形成輸出波形。`SW0` 控制 `AUD_SD`，`LED0` 提示啟用狀態。接腳見 [audio.xdc](../../audio/constraints/audio.xdc)。

## 動手檢查

1. 計算 8-bit PWM 的週期與 1 kHz 音調的週期。
2. 依 [音訊操作文件](../../audio/README.md) 建置與燒錄獨立映像，耳機或有源喇叭接 J8，音量先調低。
3. 將 SW0 切到 ON，觀察是否聽到測試音；再切到 OFF，觀察是否靜音。

## 結果與驗收

Vivado DRC 0 errors，setup／hold slack +6.176／+0.250 ns。使用者已回報「有聲音」，確認 J8 音訊輸出鏈路可用。SW0 靜音、LED0 狀態、實際頻率與失真尚未另外記錄。

**驗收：** 能說明為何需要 open-drain、為何 PWM 頻率要高於音調頻率，並區分「聽到聲音」與「音質已量測」。
