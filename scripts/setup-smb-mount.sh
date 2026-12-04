#!/usr/bin/env bash
# Copyright 2026 popuchoco
# SPDX-License-Identifier: Apache-2.0

set -Eeuo pipefail
IFS=$'\n\t'

readonly MOUNTPOINT='/mnt/nas'
readonly CREDENTIALS_FILE='/root/.nas-cred'
readonly DEFAULT_APT_MIRROR='http://tw.archive.ubuntu.com/ubuntu'
CREDENTIALS_TMP=''

cleanup_credentials_temp() {
    if [[ -n ${CREDENTIALS_TMP:-} ]]; then
        rm -f -- "$CREDENTIALS_TMP"
        CREDENTIALS_TMP=''
    fi
    return 0
}
trap cleanup_credentials_temp EXIT

die() {
    printf '錯誤：%s\n' "$*" >&2
    exit 1
}

confirm() {
    local prompt=$1 default=${2:-no} answer
    if [[ $default == yes ]]; then
        read -r -p "$prompt [Y/n] " answer || return 1
        [[ -z $answer || $answer =~ ^[Yy]$ ]]
    else
        read -r -p "$prompt [y/N] " answer || return 1
        [[ $answer =~ ^[Yy]$ ]]
    fi
}

require_tty() {
    [[ -t 0 && -t 1 ]] || die '此安裝程式需要互動式終端機。請直接在 Ubuntu 終端機執行，不要透過管線傳入。'
}

script_path() {
    readlink -f -- "${BASH_SOURCE[0]}"
}

elevate_if_needed() {
    local script original_uid original_gid has_sudo
    [[ $EUID -eq 0 ]] && return 0

    require_tty
    script=$(script_path)
    original_uid=$(id -u)
    original_gid=$(id -g)

    printf '本程式需要 root 權限來安裝套件、建立掛載點並修改 /etc/fstab。\n'
    read -r -p '這個 Ubuntu 帳號有 sudo 權限嗎？[Y/n] ' has_sudo || die '無法讀取輸入。'
    if [[ -z $has_sudo || $has_sudo =~ ^[Yy]$ ]]; then
        if sudo -v; then
            exec sudo bash "$script" --root "$original_uid" "$original_gid"
        fi
        printf 'sudo 驗證失敗，或此帳號不在 sudoers。\n' >&2
    elif [[ ! $has_sudo =~ ^[Nn]$ ]]; then
        die '請回答 y 或 n。'
    fi

    printf '若帳號沒有 sudo 權限，必須透過 su 提供 root 密碼；單獨的 sudo 密碼不會授予 sudoers 權限。\n'
    confirm '現在以 su 取得 root 權限？' no || die '需要 root 權限，已停止。'
    # printf %q quotes the script path for the shell started by su. The numeric
    # uid/gid are safe arguments and preserve the invoking user's file ownership.
    exec su -c "exec bash $(printf '%q' "$script") --root $original_uid $original_gid" root
}

valid_ipv4() {
    local ip=$1 octet
    local -a octets
    [[ $ip =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || return 1
    IFS='.' read -r -a octets <<< "$ip"
    for octet in "${octets[@]}"; do
        (( 10#$octet <= 255 )) || return 1
    done
}

detect_apt_mirror() {
    local mirror=''
    if [[ -r /etc/apt/sources.list.d/ubuntu.sources ]]; then
        mirror=$(awk 'tolower($1) == "uris:" { for (i = 2; i <= NF; i++) if ($i !~ /security\.ubuntu\.com/) { print $i; exit } }' /etc/apt/sources.list.d/ubuntu.sources || true)
    fi
    if [[ -z $mirror && -r /etc/apt/sources.list ]]; then
        mirror=$(awk '$1 == "deb" && $2 !~ /security\.ubuntu\.com/ { print $2; exit }' /etc/apt/sources.list || true)
    fi
    printf '%s' "${mirror:-$DEFAULT_APT_MIRROR}"
}

install_cifs_utils() {
    local codename=$1 source_file apt_ok=0 default_mirror mirror_input
    default_mirror=$(detect_apt_mirror)
    read -r -p "最小 APT 索引使用的鏡像 URI [${default_mirror}]（直接 Enter 使用預設）：" mirror_input || die '無法讀取 APT 鏡像。'
    APT_MIRROR=${mirror_input:-$default_mirror}
    [[ $APT_MIRROR =~ ^https?://[A-Za-z0-9.-]+(:[0-9]{1,5})?(/[A-Za-z0-9._~:/+-]*)?$ ]] || \
        die 'APT 鏡像必須是有效的 http(s) URI，例如 https://archive.ubuntu.com/ubuntu。'

    source_file=$(mktemp)
    trap 'rm -f -- "${source_file:-}"' RETURN
    printf 'deb %s %s main\n' "$APT_MIRROR" "$codename" > "$source_file"

    local -a minimal_apt=(
        -o Acquire::ForceIPv4=true
        -o Acquire::Languages=none
        -o "Dir::Etc::sourcelist=$source_file"
        -o Dir::Etc::sourceparts=-
    )

    printf '\nCIFS/SMB 環境檢測：找不到 mount.cifs（套件 cifs-utils）。\n'
    printf '將依 SOP 使用臨時 noble main 最小來源更新索引並安裝 cifs-utils；不執行 apt upgrade，也不永久修改 APT 來源。\n'
    if apt-get "${minimal_apt[@]}" update && \
       apt-get "${minimal_apt[@]}" install -y --no-install-recommends cifs-utils; then
        apt_ok=1
    fi
    rm -f -- "$source_file"
    trap - RETURN

    if (( apt_ok == 0 )); then
        printf '\nSOP 的最小來源安裝未成功。使用現有完整 APT 來源可能會下載大量索引；SOP 記錄的慢速網路曾需約 78 分鐘。\n' >&2
        confirm '是否改用現有來源執行 apt update，再安裝 cifs-utils？' no || die '套件未安裝，請檢查網路或稍後重試。'
        apt-get \
            -o Acquire::ForceIPv4=true \
            -o Acquire::Languages=none \
            -o Acquire::http::No-Cache=true \
            -o Acquire::http::Pipeline-Depth=0 \
            -o Acquire::By-Hash=force \
            update || die 'apt update 失敗。'
        apt-get install -y --no-install-recommends cifs-utils || die 'cifs-utils 安裝失敗。'
    fi

    command -v mount.cifs >/dev/null 2>&1 || die '安裝後仍找不到 mount.cifs，請檢查 cifs-utils 套件狀態。'
}

check_cifs_environment() {
    local codename=${VERSION_CODENAME:-}
    printf '\nCIFS/SMB 環境檢測：檢查 Ubuntu 版本、mount.cifs/cifs-utils 與核心 CIFS 支援。\n'

    [[ ${ID:-} == ubuntu && ${VERSION_ID:-} == '24.04' ]] || \
        die "此 SOP 自動化腳本限定 Ubuntu 24.04；偵測到 ${PRETTY_NAME:-未知系統}。"
    [[ $codename == noble ]] || die "預期 Ubuntu 24.04 codename=noble，實際為 ${codename:-未知}。"

    if ! command -v mount.cifs >/dev/null 2>&1; then
        install_cifs_utils "$codename"
    else
        printf '已安裝 mount.cifs。\n'
    fi

    if ! grep -qw cifs /proc/filesystems; then
        if ! modprobe cifs 2>/dev/null && ! grep -qw cifs /proc/filesystems; then
            die '核心未提供 CIFS 檔案系統支援（modprobe cifs 失敗）。'
        fi
    fi
    printf '核心 CIFS 支援可用。\n'
}

resolve_target_user() {
    local requested_user
    if [[ -n ${ROOT_TARGET_UID:-} && -n ${ROOT_TARGET_GID:-} ]]; then
        TARGET_UID=$ROOT_TARGET_UID
        TARGET_GID=$ROOT_TARGET_GID
        [[ $TARGET_UID =~ ^[0-9]+$ && $TARGET_GID =~ ^[0-9]+$ ]] || die '傳遞的 uid/gid 格式無效。'
        TARGET_USER=$(getent passwd "$TARGET_UID" | cut -d: -f1)
        [[ -n $TARGET_USER ]] || die "找不到 uid=$TARGET_UID 對應的 Ubuntu 使用者。"
        return
    fi

    if [[ -n ${SUDO_USER:-} && ${SUDO_USER} != root ]]; then
        requested_user=$SUDO_USER
    else
        read -r -p '掛載檔案要對應哪個一般 Ubuntu 使用者？請輸入帳號名稱：' requested_user || die '無法讀取使用者名稱。'
    fi
    [[ -n $requested_user && $requested_user != root ]] || die '請指定一般使用者帳號，不能使用 root。'
    id "$requested_user" >/dev/null 2>&1 || die "找不到使用者：$requested_user"
    TARGET_USER=$requested_user
    TARGET_UID=$(id -u -- "$TARGET_USER")
    TARGET_GID=$(id -g -- "$TARGET_USER")
}

prompt_connection() {
    read -r -p 'NAS IPv4 位址：' NAS_IP || die '無法讀取 NAS IP。'
    valid_ipv4 "$NAS_IP" || die 'NAS 位址必須是有效的 IPv4，例如 192.168.1.20。'

    read -r -p 'SMB 分享路徑（分享名稱，可含子目錄，例如 share/folder）：' SHARE_PATH || die '無法讀取分享路徑。'
    [[ -n $SHARE_PATH && $SHARE_PATH != /* && $SHARE_PATH != */ && $SHARE_PATH != *' '* ]] || \
        die '分享路徑不可為空、不可有前置/結尾斜線或空白。'
    [[ $SHARE_PATH =~ ^[A-Za-z0-9._@/-]+$ ]] || \
        die '分享路徑僅接受英數字、點、底線、@、連字號與斜線。'
    [[ $SHARE_PATH != *//* ]] || die '分享路徑不可包含連續斜線。'
    [[ "/$SHARE_PATH/" != *'/../'* && "/$SHARE_PATH/" != *'/./'* ]] || die '分享路徑不可包含 . 或 .. 路徑段。'

    read -r -p 'NAS 使用者名稱：' NAS_USER || die '無法讀取 NAS 使用者名稱。'
    [[ -n $NAS_USER ]] || die 'NAS 使用者名稱不可為空。'
    read -r -p 'NAS 網域/工作群組（選填，留空略過）：' SMB_DOMAIN || die '無法讀取網域/工作群組。'
    if [[ -n $SMB_DOMAIN && ! $SMB_DOMAIN =~ ^[A-Za-z0-9._-]+$ ]]; then
        die '網域/工作群組只接受英數字、點、底線與連字號。'
    fi
    read -r -p 'SMB sec 安全模式（選填，留空使用系統預設）：' SMB_SEC || die '無法讀取 SMB 安全模式。'
    if [[ -n $SMB_SEC && ! $SMB_SEC =~ ^[A-Za-z0-9_-]+$ ]]; then
        die 'sec 安全模式只接受英數字、底線與連字號。'
    fi
    SMB_SEC=${SMB_SEC,,}
    read -r -s -p 'NAS 密碼（輸入不會顯示）：' NAS_PASSWORD || die '無法讀取 NAS 密碼。'
    printf '\n'
    [[ -n $NAS_PASSWORD ]] || die 'NAS 密碼不可為空。'

    UNC="//$NAS_IP/$SHARE_PATH"
}

write_credentials() {
    if [[ -e $CREDENTIALS_FILE ]]; then
        printf '已存在 %s。替換會更新此掛載設定使用的 NAS 帳密。\n' "$CREDENTIALS_FILE"
        confirm '是否取代現有 credentials 檔？' no || die '保留現有檔案，已停止。'
    fi

    umask 077
    CREDENTIALS_TMP=$(mktemp /root/.nas-cred.XXXXXX)
    {
        printf 'username=%s\n' "$NAS_USER"
        if [[ -n ${SMB_DOMAIN:-} ]]; then
            printf 'domain=%s\n' "$SMB_DOMAIN"
        fi
        printf 'password=%s\n' "$NAS_PASSWORD"
    } > "$CREDENTIALS_TMP"
    chmod 600 "$CREDENTIALS_TMP"
    chown root:root "$CREDENTIALS_TMP"
    mv -f -- "$CREDENTIALS_TMP" "$CREDENTIALS_FILE"
    CREDENTIALS_TMP=''
    unset NAS_PASSWORD
}

cifs_mount_options() {
    local version=$1
    printf 'credentials=%s,vers=%s,uid=%s,gid=%s,forceuid,forcegid,file_mode=0664,dir_mode=0775,iocharset=utf8' \
        "$CREDENTIALS_FILE" "$version" "$TARGET_UID" "$TARGET_GID"
    if [[ -n ${SMB_SEC:-} ]]; then
        printf ',sec=%s' "$SMB_SEC"
    fi
}

attempt_mount() {
    local version=$1 log_file options
    log_file=$(mktemp)
    options=$(cifs_mount_options "$version")
    # Force stable English diagnostics; Linux mount(2) does not expose a
    # structured CIFS errno through the mount helper's process exit status.
    if LC_ALL=C mount -t cifs "$UNC" "$MOUNTPOINT" -o \
        "$options" \
        >"$log_file" 2>&1; then
        if [[ -s $log_file ]]; then
            cat -- "$log_file"
        fi
        rm -f -- "$log_file"
        SMB_VERSION=$version
        return 0
    fi

    LAST_MOUNT_ERROR=$(cat -- "$log_file")
    rm -f -- "$log_file"
    printf '%s\n' "$LAST_MOUNT_ERROR" >&2
    return 1
}

test_mount() {
    [[ -d $MOUNTPOINT ]] || mkdir -p -- "$MOUNTPOINT"
    if mountpoint -q -- "$MOUNTPOINT"; then
        die "$MOUNTPOINT 已經掛載（可能是既有 CIFS 或 automount）；請先確認後卸載再重跑。"
    fi

    printf '\n測試 SMB 掛載：先依 SOP 使用 vers=2.1。\n'
    if ! attempt_mount 2.1; then
        if [[ ${LAST_MOUNT_ERROR:-} == *'error(95)'* || ${LAST_MOUNT_ERROR:-} == *'Operation not supported'* ]]; then
            printf 'NAS 不支援 SMB 2.1，改依 SOP 嘗試 vers=2.0。\n'
            attempt_mount 2.0 || die 'vers=2.0 也掛載失敗；請檢查 NAS 分享名稱、帳密、網路及 NAS SMB 設定。'
        else
            die 'vers=2.1 掛載失敗；未套用 /etc/fstab。請檢查 NAS IP、分享路徑、帳密與網路。'
        fi
    fi

    local test_file="$MOUNTPOINT/.nas-setup-write-test-$$"
    if ! runuser -u "$TARGET_USER" -- touch -- "$test_file"; then
        umount -- "$MOUNTPOINT" || true
        die "掛載成功，但 $TARGET_USER 無法寫入；已中止 fstab 設定。請確認 NAS 帳號具分享寫入權限。"
    fi
    if ! rm -f -- "$test_file"; then
        umount -- "$MOUNTPOINT" || true
        die '測試檔無法刪除；已中止 fstab 設定。請檢查 NAS 分享的刪除權限。'
    fi
    umount -- "$MOUNTPOINT" || die '測試完成但卸載失敗；已中止 fstab 設定。'
    printf '測試成功：vers=%s，使用者 %s 可讀寫。\n' "$SMB_VERSION" "$TARGET_USER"
}

update_fstab() {
    local fstab=/etc/fstab existing backup tmp options line
    command -v systemctl >/dev/null 2>&1 || die '找不到 systemctl；不會修改 /etc/fstab。'
    existing=$(awk -v mp="$MOUNTPOINT" 'NF >= 2 && $1 !~ /^#/ && $2 == mp { print; found=1 } END { if (!found) exit 1 }' "$fstab" || true)
    if [[ -n $existing ]]; then
        printf '以下 /etc/fstab 設定已使用掛載點 %s：\n%s\n' "$MOUNTPOINT" "$existing"
        confirm '是否備份後取代這些設定？' no || die '保留原有 /etc/fstab，已停止。'
    fi

    if [[ ! -e /etc/fstab.bak ]]; then
        backup=/etc/fstab.bak
    else
        backup="/etc/fstab.bak.$(date '+%Y%m%d-%H%M%S')"
    fi
    cp -a -- "$fstab" "$backup"
    printf '已備份 /etc/fstab：%s\n' "$backup"

    options="$(cifs_mount_options "$SMB_VERSION"),_netdev,nofail,x-systemd.automount,x-systemd.idle-timeout=600"
    line="$UNC $MOUNTPOINT cifs $options 0 0"
    tmp=$(mktemp /etc/fstab.tmp.XXXXXX)
    awk -v mp="$MOUNTPOINT" 'NF >= 2 && $1 !~ /^#/ && $2 == mp { next } { print }' "$fstab" > "$tmp"
    printf '%s\n' "$line" >> "$tmp"
    chown --reference="$fstab" "$tmp"
    chmod --reference="$fstab" "$tmp"
    mv -f -- "$tmp" "$fstab"

    systemctl daemon-reload || die 'systemctl daemon-reload 失敗；fstab 已寫入，請檢查 systemd。'
    systemctl start mnt-nas.automount || die '啟動 mnt-nas.automount 失敗；fstab 已寫入，請執行 systemctl status mnt-nas.automount 檢查。'
    printf '已啟動 mnt-nas.automount；fstab 會使它在開機時自動建立，閒置 10 分鐘後自動卸載。\n'
}

main() {
    local os_release=/etc/os-release
    ROOT_TARGET_UID=''
    ROOT_TARGET_GID=''
    if [[ ${1:-} == '--root' ]]; then
        ROOT_TARGET_UID=${2:-}
        ROOT_TARGET_GID=${3:-}
    fi

    elevate_if_needed
    require_tty
    [[ -r $os_release ]] || die '找不到 /etc/os-release。'
    # shellcheck disable=SC1091
    . "$os_release"

    printf 'Ubuntu 24.04 SMB/CIFS 網路磁碟自動設定\n'
    printf '掛載點：%s；預設 SMB 版本：2.1；閒置卸載：10 分鐘。\n' "$MOUNTPOINT"
    if [[ $EUID -eq 0 ]]; then
        printf '權限檢查：目前已在 root 權限下執行。\n'
    fi

    resolve_target_user
    prompt_connection
    check_cifs_environment
    write_credentials
    test_mount
    update_fstab

    printf '\n完成。\n'
    printf 'NAS credentials：%s（root:root，權限 600）\n' "$CREDENTIALS_FILE"
    printf '掛載來源：%s\n' "$UNC"
    printf '下次確認：執行 ls -la %s 觸發 automount，再用 findmnt %s 檢查 CIFS。\n' "$MOUNTPOINT" "$MOUNTPOINT"
    printf '若要測試一般使用者寫入，可建立並刪除 %s/test-write。\n' "$MOUNTPOINT"
}

main "$@"
