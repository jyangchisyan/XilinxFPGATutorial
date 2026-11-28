# 第一課：準備兩種開機檔案

在專案根目錄執行：

```bash
bash scripts/prepare_riscv_debian.sh
```

腳本從同一版 Release 下載下列檔案到 `build/riscv/v3.9.0/`，並比對兩個 SHA-256。看到 `Verified release files` 才進行下一步。[上游 Release](https://github.com/eugene-tarassov/vivado-risc-v/releases/tag/v3.9.0)

| 檔案 | 用途 |
| --- | --- |
| riscv-nexys-a7-100t.bit | 設定 Nexys A7-100T 上的 FPGA 電路 |
| debian-riscv64.sd.img.gz | 提供 microSD 的分割區、開機檔案及 Debian 系統 |

將 microSD 接到讀卡機，用支援 gzip 的磁碟映像工具，選取 SD 映像，再依容量與裝置名稱確認目標是要使用的整張卡。寫入會覆蓋該卡原有資料。完成並安全退出後，將卡插入板子。

**練習**：如果只把壓縮檔複製到既有分割區，卡片會得到映像內的分割表嗎？答案是不會；必須將映像寫入整張卡。[下一課](02-program.md)
