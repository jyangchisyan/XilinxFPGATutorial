# Nexys A7 USB 隨身碟讀取驗證

## 驗證範圍

Nexys A7 的 J5「USB Host」可透過板上輔助控制器讀取 FAT32 隨身碟根目錄的 `.bit` 檔，並以它設定 FPGA。這項測試驗證隨身碟辨識、檔案讀取與 FPGA 設定。現有 MicroBlaze／DHCP 設計沒有直接存取 USB 隨身碟一般檔案的控制器或檔案系統驅動，因此此流程不驗證應用程式讀取任意檔案。

## 測試映像

使用已在 JTAG 上板測試並聽到聲音的單聲道音訊映像：`build/usb/audio_tone.bit`。它是 `build/audio/audio_tone.bit` 的相同副本，SHA-256 為：

```text
2d564e6a597d37b281315bc92cdeef222e2780952a22a432b27b90d719f38344
```

若需重新產生，先執行 `audio/scripts/build.tcl`，再將新 bitstream 複製到 `build/usb/audio_tone.bit`。這個測試映像燒錄後由 SW0 控制約 1 kHz 聲音，詳見 [音訊驗證](../audio/README.md)。

## 隨身碟啟動步驟

1. 備份隨身碟資料；確認它使用 FAT32。若已是 FAT32，不需格式化。
2. 清除隨身碟根目錄中其他 `.bit` 檔，只保留一個 `audio_tone.bit`。從專案根目錄複製 `build/usb/audio_tone.bit` 到隨身碟根目錄，並安全退出／卸載。
3. 將隨身碟插入 Nexys A7 的 **J5 USB Host**，耳機或有源喇叭接至 **J8 audio jack**，音量先調低。
4. 將 **JP1** 設為 **USB/SD**，**JP2** 選擇 **USB**。J6 PROG/JTAG 線可繼續為板子供電。
5. 按板上的 **PROG** 按鈕或重新上電。這一步會清除先前由 JTAG 載入的暫存設定，重新從 JP1／JP2 指定的來源載入。
6. 觀察 BUSY LED：讀取中常亮；找不到媒體時慢速閃爍；設定出錯時快速閃爍。成功時 FPGA 的 **DONE LED** 亮起。
7. 將 SW0 切到 ON，確認 LED0 亮且 J8 可聽到測試音。這同時證明從隨身碟讀取的映像已實際執行。

請記錄 BUSY、DONE、LED0 與聲音四項結果。若只有 DONE 亮但沒有音訊，先核對 SW0、J8 與隨身碟上的 bitstream 是否為此測試檔。若 BUSY 持續快速閃爍，先核對 FAT32、根目錄唯一 `.bit`、JP1／JP2，以及檔案是否完整複製。

測試完畢後，可透過 JTAG 重新燒錄 `build/network/network.bit` 以恢復 DHCP 網路設計。

板上 USB／SD 設定流程與 BUSY LED 狀態依據：[Digilent Nexys A7 參考手冊，第 2.3 節](https://digilent.com/reference/_media/reference/programmable-logic/nexys-a7/nexys-a7_rm.pdf)。
