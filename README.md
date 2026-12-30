# EcoFlow RIVER 3 Plus UPS for Synology NAS

[简体中文](README.zh-CN.md) · [Install](#which-nas-needs-the-script) · [Standby test](docs/operations.md#standby-test) · [Troubleshooting](docs/operations.md#troubleshooting) · [Uninstall](docs/operations.md#uninstall-rc1)

I use one RIVER 3 Plus as a UPS for two Synology NAS units. [EcoFlow's manual](https://manuals.ecoflow.com/us/product/river-3-plus?lang=en_US) says it switches to battery power within **10 ms**. My problem was that **the NAS kept running, but DSM had no idea the power was out.**

When I plugged the USB cable into my DS923+, DSM didn't recognize the RIVER 3 Plus as a USB UPS. Even with EcoFlow's Power Manager for NAS installed, DSM's built-in UPS support couldn't read its status out of the box.

In 2025, I [blogged about patching the package](https://www.sandcomp.com/blog/en/2025/06/22/using-ecoflow-river-3-plus-as-a-ups-how-to-configure-synology-nas/). Changing the UPS name and port let DSM read the battery level. Only recently did I realize that after some NAS reboots, monitoring stayed offline until I manually restarted the package.

I didn't want the next power outage to be how I found out monitoring had stopped. So I tried vibe coding my own solution with AI.

The primary NAS reads the UPS over USB and shares its status with both DSM clients through Network UPS Tools (NUT). When DSM enters standby and stops Container Manager, a second service takes over from RAM so DSM can detect when power returns.

> [!WARNING]
> **0.1.0-rc1 is for fresh installs on a separate test NAS only.** The pilot ran on a DS923+ with DSM 7.4.1-90080 Update 2. RC1 has passed offline checks only. Installation, standby recovery and removal still need hardware testing. Leave existing pilot and production systems in place. [Known limitations](docs/operations.md#rc1-limitations)

## Which NAS needs the script?

| Device | What to do | Example address |
| --- | --- | --- |
| Primary NAS | Connect the RIVER 3 Plus by USB data cable. Complete all steps here. | `192.168.1.10` |
| Secondary NAS (optional) | Configure DSM in step 5 only. | `192.168.1.11` |

**Both DSM clients use the primary NAS's fixed LAN address.** If you have one NAS, complete step 5 on that NAS too.

## 1. Prepare the primary NAS

- Use an **x86-64 NAS with Container Manager running**. Connect one RIVER 3 Plus and check [USB permissions](docs/operations.md#usb-permissions). Keep the NAS devices and switch on backup power.
- Schedule a **maintenance window** with stable utility power and current backups. Plan a migration for existing UPS clients.
- **Restrict TCP `3493`** to trusted NAS clients and the computer you use for testing. Never forward it to the internet. The monitor password is public. Treat traffic as unencrypted.

Choose **Code → Download ZIP** in this repository. Extract the archive and review [river-nut.sh](river-nut.sh). In File Station, upload just that file to a folder only administrators can write to. This guide uses `/volume1/ups-setup`.

[Connect to the primary over SSH](https://kb.synology.com/en-global/DSM/tutorial/How_to_login_to_DSM_with_root_permission_via_SSH_Telnet) as an administrator. Run one line at a time, substituting your folder and the primary's IP address.

```sh
sudo -i
cd /volume1/ups-setup
ls -l river-nut.sh
NAS_IP=192.168.1.10
```

Check that the script is listed. Stay in this terminal for the next steps. **If a command fails, stop and check [Troubleshooting](docs/operations.md#troubleshooting).**

## 2. Check compatibility

```sh
docker pull instantlinux/nut-upsd:2.8.5-r1
sh river-nut.sh plan "$NAS_IP"
```

Wait for `PLAN PASS` and a clean exit. This runs an isolated simulation and checks USB permissions. It does not read the actual battery level or install services.

## 3. Install the services

```sh
sh river-nut.sh install "$NAS_IP"
```

The installer repeats the checks. Wait for `Staged disabled units` at the end. Both services are now installed and stopped. If installation was interrupted, [inspect the remaining files](docs/operations.md#interrupted-installation) before trying again.

## 4. Start the service and check the UPS

Confirm utility power is on and both the USB device and TCP `3493` are free. If an old driver or container owns either, migrate its clients before stopping it and disabling its automatic restart.

```sh
sh river-nut.sh start --on-ac
```

After `Primary enabled` appears, check the model and power source.

```sh
upsc "ups@$NAS_IP" device.model
upsc "ups@$NAS_IP" ups.status
```

Expect `EF-UPS-RIVER 3 Plus` and a status containing `OL` (utility power), such as `OL CHRG`. If you see `OB` (on battery), a low battery warning or an alarm, stop here and check the power supply.

## 5. Configure UPS support on each NAS

Open **Control Panel → Hardware & Power → UPS** and select **Enable UPS support**. Use the settings below, then click **Apply**. See [Synology's UPS settings](https://kb.synology.com/en-ph/DSM/help/DSM/AdminCenter/system_hardware_ups?version=7).

| Setting | On both the primary and secondary |
| --- | --- |
| UPS type | **Synology UPS server**. Choose this on the primary too, since the script already handles USB. |
| Network UPS server IP | The primary's fixed LAN address, e.g. `192.168.1.10` |
| Time before Standby Mode | Choose a custom delay that leaves enough battery runtime at your actual load to stop services and unmount volumes. |

Leave DSM's separate **Enable network UPS server** option off. Back in the primary's terminal, check the connection.

```sh
sh river-nut.sh status
```

| Check | Expected at this point |
| --- | --- |
| `river-primary.service` | `enabled`, `active`, `running` |
| `river-standby.service` | `disabled`, `inactive` |
| UPS status | Contains `OL` |
| Client list at the end | One address per configured NAS. Look for two distinct addresses in a two-NAS setup. |

## 6. Keep monitoring during standby

DSM can now read the UPS during normal operation. **Standby monitoring is still disabled.**

Follow the [standby test](docs/operations.md#standby-test). Check a normal reboot first, then use `arm` for one boot. Use `persist` only after standby, recovery and all client logins have been verified. RC1 checks only the local login automatically, so verify the secondary yourself.

## Try it and tell me how it went

If you have a spare test NAS, I'd love to hear what worked, where you got stuck or which steps could be clearer. Open a GitHub issue with your NAS model and DSM version. Please [remove sensitive details](docs/operations.md#updates-and-feedback) before sharing any logs.

[Operations guide](docs/operations.md) · [MIT license](LICENSE) · Independent community project with no affiliation to Synology or EcoFlow.
