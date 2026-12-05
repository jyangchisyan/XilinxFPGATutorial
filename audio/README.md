# Nexys A7 單聲道音訊輸出驗證

上板結果：**使用者已聽到聲音，單聲道音訊輸出通過實體驗證**。這份文件記錄測試映像、建置方式與觀察結果。

## 測試設計

此獨立映像使用 100 MHz 板載時脈產生 390.625 kHz PWM，交替使用 25% 與 75% 占空比，形成約 1 kHz 測試音。`AUD_PWM` 使用低電位／高阻抗輸出，符合 Nexys A7 音訊濾波器的 open-drain 輸入要求。`AUD_SD` 用於啟用音訊電路。

訊號路徑為 `CLK100MHZ → 音調計數器 → PWM → AUD_PWM（A11）→ 板上濾波與放大器 → J8`。`SW0` 控制音訊啟用，`LED0` 顯示啟用狀態。來源是 [`rtl/audio_tone.v`](rtl/audio_tone.v)，接腳設定是 [`constraints/audio.xdc`](constraints/audio.xdc)。

## 建置

從專案根目錄執行：

```bash
/tools/Xilinx/Vivado/2024.2/bin/vivado -mode batch -source audio/scripts/build.tcl -log build/audio_build.log -journal build/audio_build.jou
```

成功後產生 `build/audio/audio_tone.bit`、`timing.rpt` 與 `drc.rpt`。

本次 Vivado 2024.2 建置結果為 DRC 0 errors、setup slack **+6.176 ns**、hold slack **+0.250 ns**；`write_bitstream` 成功。這證明映像可實作並符合目前的時序約束。

## 上板驗證

將耳機或有源喇叭接至板上的單聲道 audio jack J8，先把音量調低。燒錄：

```bash
/tools/Xilinx/Vivado/2024.2/bin/vivado -mode batch -source scripts/program.tcl -tclargs build/audio/audio_tone.bit
```

將 `SW0` 切到 ON 時，設計預期 `LED0` 亮且 J8 輸出約 1 kHz 的音；切到 OFF 時，設計預期 LED 熄滅且音訊關閉。按 `CPU RESET` 時也會關閉音訊。這份獨立映像會暫時取代目前的 MicroBlaze／DHCP 設計；要恢復網路功能，重新燒錄 `build/network/network.bit`。

## 實際結果與範圍

使用者回報「有聲音」，確認 J8 音訊輸出鏈路在板上可用。尚未另外記錄 SW0 關閉時是否完全靜音、LED0 狀態、實際頻率、輸出幅度或失真；因此這次驗證範圍是**可聽見測試音**，不包含音質量測。

若後續重測時 LED 有反應但無聲，先確認插在 J8、喇叭有供電且音量已開啟，再量測 A11 的 PWM 波形與 D12 的啟用電位。

接腳與 open-drain 要求參考 [Digilent Nexys A7 參考手冊](https://digilent.com/reference/_media/reference/programmable-logic/nexys-a7/nexys-a7_rm.pdf)。
