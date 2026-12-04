# Ubuntu 24.04 to Buffalo NAS (SMB/CIFS)

[繁體中文版](README.md)

This project mounts an SMB share from a Buffalo NAS on Ubuntu 24.04. The default mount point is `/mnt/nas` and can be overridden. It uses systemd automount to connect on first access and unmounts after 10 minutes of inactivity.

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

### Applying fstab option changes

After editing `/etc/fstab`, run `daemon-reload`. To remount and apply new options, stop the `.mount` unit while leaving the `.automount` unit active. Do not run `umount` directly on an active automount path: it may detach autofs itself, leaving only the local empty directory temporarily and causing the automount unit to fail.

```bash
MOUNTPOINT="${NAS_MOUNTPOINT:-/mnt/nas}"
MOUNT_UNIT=$(systemd-escape -p --suffix=mount "$MOUNTPOINT")
sudo systemctl daemon-reload
sudo systemctl stop "$MOUNT_UNIT"   # Stop CIFS while keeping automount active
ls "$MOUNTPOINT" >/dev/null         # Trigger the mount again
findmnt -t cifs -no OPTIONS "$MOUNTPOINT"
```

If the automount unit has already failed after a manual unmount, recover it before accessing the path:

```bash
MOUNTPOINT="${NAS_MOUNTPOINT:-/mnt/nas}"
AUTOMOUNT_UNIT=$(systemd-escape -p --suffix=automount "$MOUNTPOINT")
sudo systemctl reset-failed "$AUTOMOUNT_UNIT"
sudo systemctl start "$AUTOMOUNT_UNIT"
ls "$MOUNTPOINT" >/dev/null
```

### Real-device validation (anonymized)

The following results come from a real NAS test with identifying details removed. The fstab template below uses generalized placeholders in angle brackets:

```fstab
//<NAS_IP>/<SHARE>/<SUBDIRECTORY> <MOUNTPOINT> cifs credentials=<ROOT_ONLY_CREDENTIALS_FILE>,vers=2.1,uid=<LOCAL_UID>,gid=<LOCAL_GID>,file_mode=0664,dir_mode=0775,_netdev,nofail,x-systemd.automount,x-systemd.idle-timeout=600 0 0
```

- The NAS was reachable on the local network, and the systemd automount unit started at boot.
- No CIFS mount while idle is expected; accessing the mount point triggers the `.mount` unit and creates the CIFS mount.
- The regular user successfully created, read back, and deleted a test file; file UID/GID mapped to the configured local user.
- After `iocharset=utf8` was added to the existing fstab entry and the share was remounted, `findmnt` confirmed the option was active; creating, reading, and deleting a file with a Chinese filename and contents succeeded.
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

## License

Released under the Apache License 2.0. See [LICENSE](LICENSE).
