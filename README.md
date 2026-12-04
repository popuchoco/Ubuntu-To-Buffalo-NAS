# Ubuntu 24.04 to Buffalo NAS (SMB/CIFS)

Interactive Bash setup for mounting a Buffalo NAS SMB share on Ubuntu 24.04, with secure credentials and systemd on-demand automount.

---

## 繁體中文

此專案將 NAS 的 SMB 分享掛載至 `/mnt/nas`，使用 systemd automount 延遲連線，並在閒置 10 分鐘後自動卸載。

> 下方附有去識別化的實機驗證紀錄。設備型號、網路位址、分享／掛載路徑、帳號、時間與容量數據均已省略或泛化。該次實測是手動設定，並非以此腳本完成端到端安裝。

### 功能

- 啟動時詢問 NAS IPv4、分享路徑、NAS 使用者名稱與隱藏輸入的密碼；網域／工作群組與 `sec=` 安全模式可選填。
- 檢查 sudo/root 權限、Ubuntu 24.04、`mount.cifs`／`cifs-utils` 與核心 CIFS 支援。沒有 sudo 權限時，需透過 `su` 提供 root 密碼；一般帳號的 sudo 密碼不會授予 sudoers 權限。
- 若缺少 `cifs-utils`，會先偵測 Ubuntu APT 設定中的第一個非 security 主鏡像，並允許在提示時覆寫；無法偵測時回退至 SOP 使用的台灣鏡像。僅更新 `noble main` 最小索引，不執行 `apt upgrade`，也不永久修改 APT 來源。最小來源安裝失敗時，使用完整 APT 來源前會先徵求確認；SOP 記錄慢速網路曾耗時約 78 分鐘。
- 先以 `vers=2.1` 測試；僅在 NAS 回報不支援時才回退至 `vers=2.0`。掛載測試使用固定的 C locale 診斷訊息，降低錯誤文字受系統語言影響的機會。
- 預設使用 `iocharset=utf8`，協助本機路徑名稱與 Unicode 檔名（例如中文）轉換。`sec=` 可指定認證模式；網域／工作群組會寫入 credentials 檔。兩者均可留空並使用 CIFS 預設協商。
- NAS 帳密預設儲存於 `/root/.nas-cred`（可覆寫），權限為 `0600`；密碼不放在命令列、fstab 或終端輸出中。
- 掛載與一般使用者讀寫測試成功後，才備份並更新 `/etc/fstab`。設定包含 `_netdev`、`nofail`、`x-systemd.automount` 和 `x-systemd.idle-timeout=600`。
- `NAS_MOUNTPOINT` 與 `NAS_CREDENTIALS_FILE` 環境變數可覆寫預設掛載點及 credentials 路徑；systemd automount 單元名稱會依掛載點自動產生。寫入 fstab 前也會檢查同一 UNC 是否已在其他掛載點設定或掛載，避免重複。

### 限制

目前腳本一次設定一個分享。預設掛載點為 `/mnt/nas`，預設 credentials 路徑為 `/root/.nas-cred`；可透過環境變數覆寫。掛載點必須位於 `/mnt` 底下；credentials 路徑必須位於 `/root` 或 `/etc/samba` 底下，其目錄須由 root 擁有且不可讓群組或其他使用者寫入。路徑不可含空白。此腳本不適用於同時管理多個分享。

### 執行

請在 NAS 所在網路的 Ubuntu 24.04 終端機執行：

```bash
git clone https://github.com/popuchoco/Ubuntu-To-Buffalo-NAS.git
cd Ubuntu-To-Buffalo-NAS
bash scripts/setup-smb-mount.sh
```

若要使用自訂掛載點或 credentials 路徑，執行時設定環境變數，例如：

```bash
NAS_MOUNTPOINT=/mnt/example-nas NAS_CREDENTIALS_FILE=/root/.example-nas-cred bash scripts/setup-smb-mount.sh
```

分享路徑是相對於 NAS 分享的路徑，例如 `share` 或 `share/photos`，不可含空白。NAS 帳號須有分享寫入權限，才能通過安裝前測試。若同一 UNC 已在其他掛載點的 fstab 或目前的 CIFS 掛載中，腳本會停止並要求先清理舊設定。若已存在該掛載點的 automount／CIFS 掛載，請先停止 automount 並卸載後再執行；腳本會拒絕覆蓋正在使用的掛載點。

### 驗證

存取掛載點會觸發 automount：

```bash
MOUNTPOINT="${NAS_MOUNTPOINT:-/mnt/nas}"
AUTOMOUNT_UNIT=$(systemd-escape -p --suffix=automount "$MOUNTPOINT")
ls -la "$MOUNTPOINT"
findmnt "$MOUNTPOINT"
systemctl show -p TimeoutIdleUSec "$AUTOMOUNT_UNIT"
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

使用安裝時相同的環境變數計算單元名稱並解除掛載：

```bash
MOUNTPOINT="${NAS_MOUNTPOINT:-/mnt/nas}"
CREDENTIALS_FILE="${NAS_CREDENTIALS_FILE:-/root/.nas-cred}"
AUTOMOUNT_UNIT=$(systemd-escape -p --suffix=automount "$MOUNTPOINT")
sudo systemctl stop "$AUTOMOUNT_UNIT"
sudo umount "$MOUNTPOINT" 2>/dev/null || true
```

1. 備份 `/etc/fstab` 並刪除對應掛載點的 CIFS 行。腳本第一次使用 `/etc/fstab.bak`；若該檔已存在，則建立帶時間戳的備份。
2. 執行 `sudo systemctl daemon-reload`。刪除 fstab 行後，systemd 不會再於開機產生此 automount。
3. 若不再需要 NAS credentials，執行 `sudo rm -f -- "$CREDENTIALS_FILE"`。

---

## English

This project mounts an SMB share from a Buffalo NAS at `/mnt/nas` on Ubuntu 24.04. It uses systemd automount to connect on first access and unmounts after 10 minutes of inactivity.

> An anonymized real-device validation record is included below. Device model, network address, share/mount paths, account names, timestamps, and capacity figures are omitted or generalized. That test was configured manually, not installed end-to-end by this script.

### Features

- Prompts for the NAS IPv4 address, share path, username, and a hidden password. Domain/workgroup and `sec=` security mode are optional.
- Checks sudo/root access, Ubuntu 24.04, `mount.cifs`/`cifs-utils`, and kernel CIFS support. Without sudo access, a root password must be supplied through `su`; a regular account's sudo password does not grant sudoers privileges.
- If `cifs-utils` is missing, detects the first non-security primary mirror in Ubuntu's APT configuration and lets you override it at the prompt. If no mirror is detected, it falls back to the Taiwan mirror used by the SOP. It updates only a minimal `noble main` index, does not run `apt upgrade`, and does not permanently modify APT sources. If that minimal install fails, the script asks before updating the full configured sources; the SOP recorded about 78 minutes on a very slow connection.
- Tests `vers=2.1` first and retries with `vers=2.0` only when the NAS reports that the protocol is unsupported. Mount diagnostics use the C locale to reduce localization-related matching issues.
- Sets `iocharset=utf8` by default to help convert local path names to and from Unicode filenames, including Chinese names. `sec=` can select an authentication mode; an optional domain/workgroup is stored in the credentials file. Leave either blank to use CIFS defaults.
- Stores NAS credentials in `/root/.nas-cred` by default (overridable) with mode `0600`; the password is not placed on the command line, in `/etc/fstab`, or in terminal output.
- Updates `/etc/fstab` only after the mount and regular-user read/write tests pass. The entry uses `_netdev`, `nofail`, `x-systemd.automount`, and `x-systemd.idle-timeout=600`.
- `NAS_MOUNTPOINT` and `NAS_CREDENTIALS_FILE` environment variables override the default mount point and credentials path; the systemd automount unit name is generated from the mount point. Before editing fstab, the script checks whether the same UNC is already configured or mounted elsewhere.

### Scope

The script configures one share only. The default mount point is `/mnt/nas` and the default credentials file is `/root/.nas-cred`; both can be overridden with environment variables. Mount points must be under `/mnt`; credentials paths must be under `/root` or `/etc/samba`. The credentials directory must be root-owned and not writable by group or others. Paths cannot contain spaces. The script is not intended to manage multiple shares at once.

### Run

Run this from an Ubuntu 24.04 terminal while connected to the NAS network:

```bash
git clone https://github.com/popuchoco/Ubuntu-To-Buffalo-NAS.git
cd Ubuntu-To-Buffalo-NAS
bash scripts/setup-smb-mount.sh
```

To use a custom mount point or credentials path, set the environment variables when running the script, for example:

```bash
NAS_MOUNTPOINT=/mnt/example-nas NAS_CREDENTIALS_FILE=/root/.example-nas-cred bash scripts/setup-smb-mount.sh
```

Enter the share path relative to the SMB share, for example `share` or `share/photos`; spaces are not accepted. The NAS account must have write access to pass the pre-install test. If the same UNC is already in fstab or mounted at another path, the script stops and asks you to remove the old entry first. If the selected mount point already has an active automount/CIFS mount, stop and unmount it before running the script; it refuses to overwrite an in-use mount point.

### Verify

Accessing the mount point triggers automount:

```bash
MOUNTPOINT="${NAS_MOUNTPOINT:-/mnt/nas}"
AUTOMOUNT_UNIT=$(systemd-escape -p --suffix=automount "$MOUNTPOINT")
ls -la "$MOUNTPOINT"
findmnt "$MOUNTPOINT"
systemctl show -p TimeoutIdleUSec "$AUTOMOUNT_UNIT"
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

Use the same environment variables as during setup to derive the unit name and unmount:

```bash
MOUNTPOINT="${NAS_MOUNTPOINT:-/mnt/nas}"
CREDENTIALS_FILE="${NAS_CREDENTIALS_FILE:-/root/.nas-cred}"
AUTOMOUNT_UNIT=$(systemd-escape -p --suffix=automount "$MOUNTPOINT")
sudo systemctl stop "$AUTOMOUNT_UNIT"
sudo umount "$MOUNTPOINT" 2>/dev/null || true
```

1. Back up `/etc/fstab` and remove the CIFS entry for that mount point. The script creates `/etc/fstab.bak` on first use, or a timestamped backup if that file already exists.
2. Run `sudo systemctl daemon-reload`. After the fstab entry is removed, systemd will no longer generate this automount at boot.
3. If the NAS credentials are no longer needed, run `sudo rm -f -- "$CREDENTIALS_FILE"`.

---

## License / 授權

Released under the Apache License 2.0. See [LICENSE](LICENSE).
