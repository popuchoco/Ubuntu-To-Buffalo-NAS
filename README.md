# Ubuntu 24.04 to Buffalo NAS (SMB/CIFS)

Interactive Bash setup for mounting a Buffalo NAS SMB share on Ubuntu 24.04, with secure credentials and systemd on-demand automount.

---

## 繁體中文

此專案將 NAS 的 SMB 分享掛載至 `/mnt/nas`，使用 systemd automount 延遲連線，並在閒置 10 分鐘後自動卸載。

> 下方附有去識別化的實機驗證紀錄。設備型號、網路位址、分享／掛載路徑、帳號、時間與容量數據均已省略或泛化。該次實測的掛載點與憑證路徑不同於本腳本預設值，因此驗證的是 CIFS 與 systemd automount 設定模式，不代表本腳本已在該 NAS 上完成端到端測試。

### 功能

- 啟動時詢問 NAS IPv4、分享路徑、NAS 使用者名稱與隱藏輸入的密碼；網域／工作群組與 `sec=` 安全模式可選填。
- 檢查 sudo/root 權限、Ubuntu 24.04、`mount.cifs`／`cifs-utils` 與核心 CIFS 支援。沒有 sudo 權限時，需透過 `su` 提供 root 密碼；一般帳號的 sudo 密碼不會授予 sudoers 權限。
- 若缺少 `cifs-utils`，會先偵測 Ubuntu APT 設定中的第一個非 security 主鏡像，並允許在提示時覆寫；無法偵測時回退至 SOP 使用的台灣鏡像。僅更新 `noble main` 最小索引，不執行 `apt upgrade`，也不永久修改 APT 來源。最小來源安裝失敗時，使用完整 APT 來源前會先徵求確認；SOP 記錄慢速網路曾耗時約 78 分鐘。
- 先以 `vers=2.1` 測試；僅在 NAS 回報不支援時才回退至 `vers=2.0`。掛載測試使用固定的 C locale 診斷訊息，降低錯誤文字受系統語言影響的機會。
- 預設使用 `iocharset=utf8`，協助本機路徑名稱與 Unicode 檔名（例如中文）轉換。`sec=` 可指定認證模式；網域／工作群組會寫入 credentials 檔。兩者均可留空並使用 CIFS 預設協商。
- NAS 帳密儲存於 `/root/.nas-cred`，權限為 `0600`；密碼不放在命令列、fstab 或終端輸出中。
- 掛載與一般使用者讀寫測試成功後，才備份並更新 `/etc/fstab`。設定包含 `_netdev`、`nofail`、`x-systemd.automount` 和 `x-systemd.idle-timeout=600`。

### 限制

目前腳本一次設定一個分享，掛載點固定為 `/mnt/nas`，credentials 固定為 `/root/.nas-cred`。若要改掛載點，需同步修改腳本中的常數、`mnt-nas.automount` 單元名稱及相關文件；此腳本不適用於同時管理多個分享。

### 執行

請在 NAS 所在網路的 Ubuntu 24.04 終端機執行：

```bash
git clone https://github.com/popuchoco/Ubuntu-To-Buffalo-NAS.git
cd Ubuntu-To-Buffalo-NAS
bash scripts/setup-smb-mount.sh
```

分享路徑是相對於 NAS 分享的路徑，例如 `share` 或 `share/photos`，不可含空白。NAS 帳號須有分享寫入權限，才能通過安裝前測試。

### 驗證

存取掛載點會觸發 automount：

```bash
ls -la /mnt/nas
findmnt /mnt/nas
systemctl show -p TimeoutIdleUSec mnt-nas.automount
```

預期 CIFS 連線使用 `vers=2.1`（若 NAS 不支援則為 `vers=2.0`），一般使用者可讀寫，`TimeoutIdleUSec` 為 `10min`。離開 NAS 網路後存取掛載點可能等待網路逾時；automount 可避免開機時主動等待 NAS。

### 實機驗證（去識別化）

以下紀錄來自一次實際 NAS 測試，識別資料已移除。設定格式如下，所有尖括號欄位均為泛化佔位符：

```fstab
//<NAS_IP>/<SHARE>/<SUBDIRECTORY> <MOUNTPOINT> cifs credentials=<ROOT_ONLY_CREDENTIALS_FILE>,vers=2.1,uid=<LOCAL_UID>,gid=<LOCAL_GID>,file_mode=0664,dir_mode=0775,_netdev,nofail,x-systemd.automount,x-systemd.idle-timeout=600 0 0
```

- NAS 區網連線可達；開機後 systemd automount 啟動。
- 閒置時沒有 CIFS 掛載是預期行為；存取掛載點後會觸發 `.mount` 單元並建立 CIFS 掛載。
- 一般使用者建立、讀回及刪除測試檔均成功；檔案 UID/GID 對應到設定的本機使用者。
- `df` 顯示的是底層檔案系統容量與使用量，不代表單一子目錄的大小；實測目標子目錄為空，容量數字不公開。
- 實測確認 SMB 2.1 可用；SMB 3.0 未在該次測試驗證。若 NAS 支援其他版本，應另行測試掛載與讀寫後再變更設定。
- 原測試使用了 NAS 管理權限帳號；正式使用建議建立僅能存取目標分享的專用帳號，並妥善保護 root-only credentials 檔。
- `findmnt -t cifs` 在閒置卸載期間可能沒有結果；可查看 automount 單元狀態，或存取掛載點觸發掛載後再檢查。

### 解除設定

1. 執行 `sudo systemctl stop mnt-nas.automount` 停止 automount；若 CIFS 分享已連線，先執行 `sudo umount /mnt/nas`。
2. 備份 `/etc/fstab` 並刪除掛載點 `/mnt/nas` 的 CIFS 行。腳本第一次使用 `/etc/fstab.bak`；若該檔已存在，則建立帶時間戳的備份。
3. 執行 `sudo systemctl daemon-reload`。刪除 fstab 行後，systemd 不會再於開機產生此 automount。
4. 若不再需要 NAS credentials，執行 `sudo rm -f /root/.nas-cred`。

---

## English

This project mounts an SMB share from a Buffalo NAS at `/mnt/nas` on Ubuntu 24.04. It uses systemd automount to connect on first access and unmounts after 10 minutes of inactivity.

> An anonymized real-device validation record is included below. Device model, network address, share/mount paths, account names, timestamps, and capacity figures are omitted or generalized. The tested mount point and credentials path differed from this script's defaults, so the record validates the CIFS/systemd automount pattern—not an end-to-end run of this exact script on that NAS.

### Features

- Prompts for the NAS IPv4 address, share path, username, and a hidden password. Domain/workgroup and `sec=` security mode are optional.
- Checks sudo/root access, Ubuntu 24.04, `mount.cifs`/`cifs-utils`, and kernel CIFS support. Without sudo access, a root password must be supplied through `su`; a regular account's sudo password does not grant sudoers privileges.
- If `cifs-utils` is missing, detects the first non-security primary mirror in Ubuntu's APT configuration and lets you override it at the prompt. If no mirror is detected, it falls back to the Taiwan mirror used by the SOP. It updates only a minimal `noble main` index, does not run `apt upgrade`, and does not permanently modify APT sources. If that minimal install fails, the script asks before updating the full configured sources; the SOP recorded about 78 minutes on a very slow connection.
- Tests `vers=2.1` first and retries with `vers=2.0` only when the NAS reports that the protocol is unsupported. Mount diagnostics use the C locale to reduce localization-related matching issues.
- Sets `iocharset=utf8` by default to help convert local path names to and from Unicode filenames, including Chinese names. `sec=` can select an authentication mode; an optional domain/workgroup is stored in the credentials file. Leave either blank to use CIFS defaults.
- Stores NAS credentials in `/root/.nas-cred` with mode `0600`; the password is not placed on the command line, in `/etc/fstab`, or in terminal output.
- Updates `/etc/fstab` only after the mount and regular-user read/write tests pass. The entry uses `_netdev`, `nofail`, `x-systemd.automount`, and `x-systemd.idle-timeout=600`.

### Scope

The script configures one share only. The mount point is fixed at `/mnt/nas`, and the credentials file is fixed at `/root/.nas-cred`. If you change the mount point, also update the script constants, the `mnt-nas.automount` unit name, and the related documentation. This script is not intended to manage multiple shares at once.

### Run

Run this from an Ubuntu 24.04 terminal while connected to the NAS network:

```bash
git clone https://github.com/popuchoco/Ubuntu-To-Buffalo-NAS.git
cd Ubuntu-To-Buffalo-NAS
bash scripts/setup-smb-mount.sh
```

Enter the share path relative to the SMB share, for example `share` or `share/photos`; spaces are not accepted. The NAS account must have write access to pass the pre-install test.

### Verify

Accessing the mount point triggers automount:

```bash
ls -la /mnt/nas
findmnt /mnt/nas
systemctl show -p TimeoutIdleUSec mnt-nas.automount
```

The CIFS connection should use `vers=2.1` (or `vers=2.0` if the NAS does not support 2.1), the regular user should be able to read and write, and `TimeoutIdleUSec` should be `10min`. Accessing the path while away from the NAS network may wait for a network timeout; automount avoids waiting for the NAS during boot.

### Real-device validation (anonymized)

The following results come from a real NAS test with identifying details removed. The fstab template below uses generalized placeholders in angle brackets:

```fstab
//<NAS_IP>/<SHARE>/<SUBDIRECTORY> <MOUNTPOINT> cifs credentials=<ROOT_ONLY_CREDENTIALS_FILE>,vers=2.1,uid=<LOCAL_UID>,gid=<LOCAL_GID>,file_mode=0664,dir_mode=0775,_netdev,nofail,x-systemd.automount,x-systemd.idle-timeout=600 0 0
```

- The NAS was reachable on the local network, and the systemd automount unit started at boot.
- No CIFS mount while idle is expected; accessing the mount point triggers the `.mount` unit and creates the CIFS mount.
- The regular user successfully created, read back, and deleted a test file; file UID/GID mapped to the configured local user.
- `df` reports the backing filesystem's capacity and usage, not the size of an individual subdirectory. The tested target subdirectory was empty; capacity figures are not published.
- SMB 2.1 was confirmed working. SMB 3.0 was not tested in that run. If the NAS supports another dialect, test mounting and read/write access before changing the configuration.
- The original test used a NAS account with administrative privileges. For production, use a dedicated account limited to the target share and protect the root-only credentials file.
- `findmnt -t cifs` may return no result while idle unmounting is in effect. Check the automount unit or access the mount point to trigger the CIFS mount before inspecting it.

### Uninstall

1. Run `sudo systemctl stop mnt-nas.automount` to stop the automount; if the CIFS share is connected, run `sudo umount /mnt/nas` first.
2. Back up `/etc/fstab` and remove the CIFS entry for `/mnt/nas`. The script creates `/etc/fstab.bak` on first use, or a timestamped backup if that file already exists.
3. Run `sudo systemctl daemon-reload`. After the fstab entry is removed, systemd will no longer generate this automount at boot.
4. If the NAS credentials are no longer needed, run `sudo rm -f /root/.nas-cred`.

---

## License / 授權

Released under the Apache License 2.0. See [LICENSE](LICENSE).
