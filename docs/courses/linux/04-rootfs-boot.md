# 第 04 課：根檔案系統與啟動

[上一課](03-kernel-device-tree.md) · [課程目錄](README.md) · [下一課](05-validation.md)

## 學習目標

理解根檔案系統、第一個使用者空間程式，以及啟動資料放置的位置。

根檔案系統可使用 initramfs，內含 `/init`、shell 和必要工具。核心啟動後執行 init，init 設定環境並啟動 shell。最小系統仍需處理 `/dev`、`/proc` 與 `/sys` 等執行環境。

可選擇精簡建置系統產生與 MicroBlaze Linux ABI、端序和核心相容的使用者空間。已安裝的裸機 `mb-gcc` 是否可建立 Linux 程式，應依其 target 和 sysroot 確認，不能只看指令名稱。

## 規劃記憶體

核心映像、DTB、initramfs、載入器與各自工作區都要位於有效 DDR2 範圍；解壓縮時的來源、目的地及暫存空間也要一併計算。實際載入位址取決於選定的映像格式、載入器與核心配置。畫出位址區間並逐一檢查是否重疊，再執行載入。

UART console 設定要與核心驅動、裝置樹及實際 UART 配合。本板既有串列設定為 115200、8N1。Linux 的 console 名稱應由選定驅動與實際啟動日誌確認。

## 練習

假設 DDR2 從 `0x80000000` 開始、長 128 MiB，計算最後一個位址，再列出需要保留空間的開機資料。

<details><summary>參考答案</summary>

最後位址為 `0x87ffffff`。需要考慮核心、DTB、initramfs、載入器以及解壓與執行時使用的空間。
</details>

過關標準是能解釋為什麼核心啟動成功仍需要可執行的 init。
