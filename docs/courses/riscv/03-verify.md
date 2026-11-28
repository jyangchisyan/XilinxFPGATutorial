# 第三課：登入並驗證 RISC-V Linux

在板子的 UART 終端機看到 debian login 後，使用上游映像的帳號 debian、密碼 debian 登入。輸入密碼時終端機通常不回顯字元。

```sh
uname -a
uname -m
```

本次實板的 uname -a 輸出如下：

```text
Linux debian 7.0.12-dirty #1 SMP PREEMPT Sun Jul 12 11:30:32 PDT 2026 riscv64 GNU/Linux
```

debian 是主機名稱，7.0.12-dirty 是核心版本字串，riscv64 是執行中核心回報的架構。這組輸出連同 UART 開機紀錄，確認板子已經啟動到能執行命令的使用者空間。

**驗收**：在同一個 UART shell 執行 uname -m，預期得到 riscv64。再執行 cat /proc/uptime，隔幾秒重試，觀察第一欄的開機秒數增加。這兩項練習可在沒有網路連線時完成。[返回課程目錄](README.md)
