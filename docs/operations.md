# RC1 operations guide

[Installation guide](../README.md) · [简体中文](operations.zh-CN.md) · [Standby test](#standby-test) · [Troubleshooting](#troubleshooting) · [USB permissions](#usb-permissions) · [Uninstall](#uninstall-rc1)

Run commands on the **primary NAS** unless a step names the observer. After reconnecting over SSH, run `sudo -i` and return to the folder containing `river-nut.sh`.

## RC1 limitations

- The pilot used systemd 219 and NUT 2.8.5. Other NAS models and DSM builds, ARM and recovery after battery exhaustion are unverified. RC1 requires x86-64.
- RC1 can miss a symlink at `/run/river-nut` or a failed unit file check. [Inspect the paths](#interrupted-installation) if anything changed. Stop if the paths or service files are unfamiliar, even if the script continues.
- `arm` and `persist` check only the local login. Verify all clients yourself, especially before [removal](#uninstall-rc1).

## Check status

```sh
sh river-nut.sh status
```

On utility power, look for `enabled`, `active` and `running` under `river-primary.service`, an `OL` reading and each DSM client's address at the end. **The standby service should be `inactive` during normal operation.**

| Stage | UnitFileState of `river-standby.service` | Stays enabled after a reboot? |
| --- | --- | --- |
| Fresh install or after `disarm` | `disabled` | No |
| After `arm` | `enabled-runtime` | No |
| After `persist` and permanent link verification | `enabled` | Yes |

## Standby test

Use a separate test system during a staffed maintenance window. Back up your data, pause important writes and check the battery reserve and backup power for the switch. Be ready to restore utility power immediately. **Never start the standby service or `safe-shutdown.target` by hand.**

### 1. Verify a normal reboot first

With utility power on, restart the primary through DSM. Reconnect and [check status](#check-status). The primary service must start automatically and all clients must log back in. Stop if any are missing.

### 2. Enable standby for this boot

```sh
sh river-nut.sh arm
sh river-nut.sh status
```

Look for `enabled-runtime` and `inactive` under the standby service. The `Wants=` line should include `river-standby.service`. This setting expires at the next reboot.

### 3. Watch from another computer

Use a separately powered computer with the NUT client tool `upsc`. For two NAS devices, extract the project on that computer and open a terminal in the extracted folder. Use Python 3.8 or later and substitute the primary address first, then the secondary.

```sh
python3 -u tools/observe.py 192.168.1.10 192.168.1.11
```

For one NAS, repeat these commands on the observer using the primary's address.

```sh
upsc ups@192.168.1.10 ups.status
upsc -c ups@192.168.1.10
```

Check the initial power reading and client addresses. The observer's SMB result tells you whether TCP 445 accepted a connection. It cannot confirm a safe volume unmount.

### 4. Test in two stages

**Disconnect only the EcoFlow's AC input. Keep AC output on and USB connected throughout.** Restore the input immediately and stop the test if readings look wrong, communication fails or the battery reserve gets low. Never run the battery down for this test.

1. **Start with a brief interruption.** Look for `OB` and restore input before either NAS enters standby. Confirm `OL` returns and each DSM records both events.
2. **Test standby only after the first test passes.** Watch each NAS enter standby. Restore utility power as soon as you can read `OB` in standby and all clients have logged back in. If recovery stalls, keep utility power on and follow Synology's normal recovery procedure. Do not force power off.

### 5. Make standby persistent after recovery

On every NAS, check uptime, DSM events, storage pool health and mounted volumes. Read a file from a share. On the primary, check `status` again for automatic startup, `OL` and every client address. **Skip `persist` if any check is incomplete.**

```sh
sh river-nut.sh persist
sh river-nut.sh status
ls -l /etc/systemd/system/safe-shutdown.target.wants/river-standby.service
```

Expect `enabled` and `inactive` for standby, its name in `Wants=` and a permanent link to the project's standby unit. Check again after the next normal reboot.

To withdraw standby support, run `sh river-nut.sh disarm` during normal operation on utility power, then check status. The primary service keeps running.

## Troubleshooting

If `plan` failed, look up the error below. For an installed system, start with the service details. They remain useful even if the final UPS query fails.

```sh
sh river-nut.sh diagnose
```

| Message or symptom | What to check |
| --- | --- |
| `Address must belong to NAS` | Use the primary NAS's configured LAN address. Avoid secondary, EcoFlow and container addresses. |
| `Image differs` or a failed DSM compatibility check | Stop and review the image ID and DSM version. Keep the checks in place. |
| Memory or disk space check fails | Check for at least 256 MiB of available RAM, 128 MiB free on executable tmpfs at `/run` and more than 256 MiB free on `/dev/md0`. |
| `No matching USB device` or `Multiple matching devices` | Check the data cable and connect exactly one device matching `3746:ffff`. |
| `USB metadata probe failure` | Check [USB permissions](#usb-permissions). The simulation alone cannot verify real device access. |
| `Port in use` or `Check existing driver or server` | Identify the owner and migrate its clients before stopping it and disabling its automatic restart. |
| `Missing local DSM login` or a missing secondary | Recheck step 5 on the missing NAS, check firewall access to TCP `3493`, then inspect the client list again. |
| Primary keeps restarting or readings stay unavailable | Check the fixed IP, USB permissions, port and primary logs. If runc state remains, check for a live instance before any cleanup. |

### Interrupted installation

If you see `Already present`, `Review river-…` or a failed copy, inspect the paths and service state first.

```sh
ls -ld /usr/local/river-nut /run/river-nut
ls -l /etc/systemd/system/river-primary.service /etc/systemd/system/river-standby.service
systemctl show river-primary.service river-standby.service -p ActiveState -p FragmentPath -p DropInPaths
journalctl -b -u river-primary.service -n 40 --no-pager
```

Before the first start, `/run/river-nut` may be absent. RC1 cannot automatically roll back a partial install. Stop if a directory is a symlink, ownership or permissions look wrong, a verification tool fails, or a unit is missing or unfamiliar. Leave the files in place. Avoid reinstalling over them or using uninstall to clean up unknown files.

### USB permissions

The driver runs as UID/GID `2039:2039`. Check for conflicts with local users or groups and verify read/write access to the current USB node. Its number may change after a reboot or reconnect.

The following example is for administrators who have confirmed DSM supports the rule, group 2039 is dedicated and existing rules have been reviewed. Replace `YOUR_SERIAL` locally and keep it private. RC1 does not install this rule.

```udev
SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{idVendor}=="3746", ATTR{idProduct}=="ffff", ATTR{serial}=="YOUR_SERIAL", GROUP="2039", MODE="0660"
```

Never grant write access to the entire USB bus. If you corrected permissions before a fresh install, rerun the installation guide's `plan` step.

## Uninstall RC1

> [!WARNING]
> **Only use this procedure for a complete RC1 install.** Removal may proceed even if DSM settings cannot be read. RC1 does not check whether secondary clients have migrated. You must verify utility power yourself before passing `--on-ac`. If in doubt, keep the service running.

1. Prepare a replacement during a maintenance window. Verify steady utility power and normal DSM operation with no standby or shutdown in progress.
2. Move or disable the old UPS connection in DSM on **every** NAS, including the primary. Verify each change in DSM. Run `sh river-nut.sh status` and confirm `OL`, a successful client query and no remaining logins. An empty list alone cannot prove migration.
3. Check the [installation paths](#interrupted-installation). Verify that the units and directories belong to this installation and contain no unrelated data or mounted filesystems. Only then run the removal command.

```sh
sh river-nut.sh uninstall --on-ac
```

Removal disables both services, stops the primary and deletes the two unit files and two dedicated directories. It leaves DSM client settings and manual udev rules alone. Verify removal, restore and test the replacement service, then verify monitoring on every NAS.

## Updates and feedback

RC1 copies the local runc binary and NUT files from a pinned image. Updating Container Manager leaves those copies unchanged. RC1 has no in-place upgrade. Recheck startup and standby behavior after DSM updates.

Run `python3 tests/check.py` on a development machine for offline checks. When reporting a problem, include the model, DSM version, failed step and a short error summary. Omit addresses, hostnames, serial numbers and credentials.
