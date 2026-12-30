# Synology EcoFlow UPS

[中文安装说明](README.zh-CN.md) · [Field observations](docs/observations.csv) · [MIT](LICENSE)

A USB-connected EcoFlow RIVER 3 Plus can keep a Synology NAS powered long after DSM stops Container Manager. This project lets DSM keep reading the UPS during that interval. Two systemd units take turns running a small NUT bundle from RAM with runc. DSM owns the standby timers and recovery decisions.

**0.1.0-rc1 · experimental · independent project.** The pilot on a DS923+ with DSM 7.4.1-90080 Update 2, systemd 219 and NUT 2.8.5 passed a two-NAS outage test. The consolidated installer has offline tests only. Never install over a pilot. No support claim for other models, ARM, other DSM builds or full battery depletion.

## Before using root

* Keep a current backup and an independent way to restore power. Pause writes and use a maintenance window. Keep the switch and access point on backup power.
* The primary needs a fixed private IPv4 address, x86-64 DSM, an executable tmpfs at /run, system partition /dev/md0, Container Manager for staging, local runc, one USB 3746:ffff and a free TCP 3493. Use a trusted LAN. Restrict inbound TCP 3493 to the NAS clients and observer. The DSM-compatible monitor account has a publicly known password. Treat telemetry as unencrypted. Never forward this port to the internet.
* Review river-nut.sh. It runs as root, copies the local runc and libraries from a pinned image ID, and runs NUT as UID/GID 2039 with a single USB device and host networking. Examine UID/GID collisions. Keep runtimes patched. Updating Container Manager does not update the copy. No third-party binaries are included.
* The pilot inherited USB permissions. A fresh NAS may fail the metadata probe. See [USB and recovery](docs/operations.md). Do not loosen permissions on the entire bus.

## Fresh install

Use a root shell on the primary. Replace 192.168.1.10 throughout. Stop competing UPS drivers and prevent automatic restarts before starting the new driver. Migrate any existing clients deliberately. Interrupting a monitored endpoint can trigger DSM protection.

~~~sh
docker pull instantlinux/nut-upsd:2.8.5-r1
sh river-nut.sh plan 192.168.1.10
sh river-nut.sh install 192.168.1.10
sh river-nut.sh start --on-ac
~~~

Run one line at a time. Stop on any error. Plan creates a temporary stopped container, runs a private dummy UPS and probes USB metadata. Install repeats the checks and stages disabled units. Start opens the real USB device and enables the primary after an online reading. Confirm OL and model on the NAS.

In DSM → Control Panel → Hardware & Power → UPS, select Synology UPS Server as the source on **both** machines. Use the primary LAN IP on both. Example delays are 3 minutes on the secondary and 5 on the primary. Choose delays below measured runtime with ample shutdown margin. Verify two distinct clients.

~~~sh
sh river-nut.sh status
sh river-nut.sh diagnose
sh river-nut.sh arm
~~~

Arm enables the standby dependency for this boot only. Never manually start the standby unit or the shutdown target. [Follow the test procedure](docs/operations.md). After a successful standby and recovery test, verify clients again and run the following while on mains.

~~~sh
sh river-nut.sh persist
sh river-nut.sh status
~~~

Expect primary active, standby enabled but inactive, and both clients listed. To withdraw standby integration use **disarm**. For removal, move or disable clients first and run **sh river-nut.sh uninstall --on-ac**. This deletes the project units and its two dedicated directories. It does not restore previous services or edit DSM client settings. No in-place upgrades. See operations before updating.

## Development

Run **python3 tests/check.py** on a development machine. The checks cover embedded shell syntax, address validation, template invariants and optional systemd verification. Report model, DSM build, service states and redacted logs. Exclude credentials, serials and private addresses. No affiliation with Synology or EcoFlow.
