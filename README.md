# Ubuntu 24.04 to Buffalo NAS (SMB/CIFS)

以互動式 Bash 腳本設定 Ubuntu 24.04 將 SMB 分享掛載至 `/mnt/nas`，並使用 systemd automount 延遲連線、閒置 10 分鐘自動卸載。

> 腳本依據此專案的 Ubuntu 24.04 掛載 SOP 編寫。開發環境沒有可供驗證的 Buffalo NAS；請在 NAS 可連線的 Ubuntu 主機上執行並完成下方驗證。

## 功能

- 啟動時詢問 NAS IPv4、分享路徑、NAS 使用者名稱及隱藏輸入的密碼。
- 先確認 sudo/root 權限。沒有 sudo 權限時，可透過 `su` 輸入 root 密碼；一般 sudo 密碼本身不能授予 sudoers 權限。
- 明確檢查 Ubuntu 24.04、`mount.cifs`/`cifs-utils` 和核心 CIFS 支援。
- 若缺少 `cifs-utils`，先從 Ubuntu APT 設定偵測主鏡像（可在提示時覆寫；偵測不到時回退至 SOP 使用的台灣鏡像），再用 `noble main` 最小索引安裝；不執行 `apt upgrade`，不永久改寫 APT 來源。若最小來源失敗，只有在使用者確認後才改用目前完整來源更新。
- 先測試 `vers=2.1`；僅在 NAS 回報不支援時才回退至 `vers=2.0`。
- 預設加入 `iocharset=utf8`，供中文等 Unicode 檔名使用；網域/工作群組與 `sec=` 安全模式可選填，留空時使用 CIFS 預設協商。
- credentials 儲存在 `/root/.nas-cred`，權限為 `0600`；密碼不放在命令列、fstab 或終端輸出中。
- 先測試掛載及一般使用者的讀寫，再備份並更新 `/etc/fstab`；使用 `_netdev`、`nofail`、`x-systemd.automount` 及 `x-systemd.idle-timeout=600`。

目前腳本一次設定一個分享，掛載點固定為 `/mnt/nas`，credentials 固定為 `/root/.nas-cred`。若要改掛載點，需自行修改腳本中的常數並同步更新對應的 systemd automount 單元名稱及文件；不要同時用此腳本管理多個分享。

## 執行方式

在 Ubuntu 24.04 終端機中執行（請在 NAS 所在網路內）：

```bash
git clone https://github.com/popuchoco/Ubuntu-To-Buffalo-NAS.git
cd Ubuntu-To-Buffalo-NAS
bash scripts/setup-smb-mount.sh
```

腳本會在安裝 `cifs-utils` 前告知 CIFS/SMB 環境檢查結果。若需要 APT，預設只抓取 SOP 指定的最小索引；若這一步失敗，使用完整 APT 來源前會先徵求確認，因為在極慢網路上可能耗時很久。

輸入的分享路徑是相對於 NAS 的 SMB 分享，例如 `share` 或 `share/photos`，不可含空白。一般使用者需能以該 NAS 帳號對分享寫入，才能通過安裝前測試。`sec=` 與網域/工作群組均可留空；只有 NAS 管理員要求時才指定。

## 驗證

安裝完成後，存取掛載點會觸發 automount：

```bash
ls -la /mnt/nas
findmnt /mnt/nas
systemctl show -p TimeoutIdleUSec mnt-nas.automount
```

預期 CIFS 連線使用 `vers=2.1`（或 NAS 不支援時的 `vers=2.0`），一般使用者可讀寫，`TimeoutIdleUSec` 為 `10min`。離開 NAS 網路後，存取掛載點可能等待網路逾時；閒置卸載設定可避免開機時主動等待 NAS。

## 解除設定

1. 備份 `/etc/fstab`（腳本第一次使用 `/etc/fstab.bak`，若該檔已存在則使用帶時間戳的備份）。
2. 編輯 `/etc/fstab`，刪除掛載點 `/mnt/nas` 的 CIFS 行。
3. 執行 `sudo systemctl stop mnt-nas.automount`（若仍啟動中）及 `sudo systemctl daemon-reload`；刪除 fstab 行後，systemd 不會再於開機產生此 automount。
4. 若不再需要 NAS credentials，執行 `sudo rm -f /root/.nas-cred`。

## 授權

本專案以 Apache License 2.0 發佈，詳見 [LICENSE](LICENSE)。
