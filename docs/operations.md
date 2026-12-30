# Operations / 运行手册

## USB access / 设备权限

The pilot had a pre-existing udev rule. Check the current node after every reboot or reconnect. The driver must read and write the device as 2039:2039. If unavailable, stop the installation. A narrow example for an administrator who has verified group 2039 is dedicated follows. Check DSM udev support and other matching rules first. The installer never writes this rule.

实测机器已有 udev 规则。新机器若权限探测失败，先核对设备节点与组归属。仅在确认组 2039 专用且系统支持该规则后，才考虑下面的单设备规则。自行替换序列号。避免全局 chmod。安装器不会写入该规则。

~~~udev
SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{idVendor}=="3746", ATTR{idProduct}=="ffff", ATTR{serial}=="YOUR_SERIAL", GROUP="2039", MODE="0660"
~~~

## Acceptance / 验收

1. On AC, verify the model, OL, two DSM logins and automatic startup after a normal reboot. Arm **after** reboot. Log from a battery-backed third machine with Python 3.8+ and upsc. Substitute primary and secondary IPs.
2. Start with a short AC input interruption. Confirm OB, then OL and DSM notifications. Keep the AC output enabled and the USB cable connected. Only attempt longer tests on site, with backups, stopped workloads, plenty of reserve and a recovery plan.
3. Observe the secondary and primary entering standby. Restore AC as soon as both clients return on battery. Stop early for unusual behavior or loss of telemetry. Never drain the battery for this test. If recovery stalls, maintain AC and follow the NAS vendor's normal recovery procedure. Do not force power off.
4. Verify uptime, mounted volumes, storage health, DSM events, actual share access and both UPS logins before persist. A port check alone cannot confirm an unmount. The ready check has a bounded window and the real unit permits failure to avoid blocking DSM shutdown.

~~~sh
python3 -u tools/observe.py 192.168.1.10 192.168.1.11 | tee river-test.log
~~~

市电下先验证开机自动启动，然后 arm。第三台设备记录日志。先短时断开 EcoFlow 市电输入，验证 OB、OL 和两台 DSM 的通知。保持 UPS 输出和 USB 连接。长测需现场值守、有备份、暂停写入且续航充足。两台待机后看到客户端重新连上即可恢复市电。通信异常或电量余量不足立即恢复。不要耗尽电池或强制断电。恢复后检查 uptime、卷、存储池、共享读写、DSM 日志和两台 UPS 登录。正式服务允许就绪探测失败，避免拖住 DSM 关机流程。

## Recovery / 故障处理

~~~sh
systemctl show river-primary.service river-standby.service -p ActiveState -p UnitFileState
systemctl show safe-shutdown.target -p Wants
journalctl -b -u river-primary.service -n 40 --no-pager
grep -Ei 'upsmsg|upsmon|safe shutdown' /var/log/messages | tail -30
grep -E ' /volume[0-9]+ ' /proc/mounts
~~~

Check the LAN address, USB permissions and port owner if startup fails. Stop testing if DSM updates change the shutdown scripts. To roll back in normal operation on AC, migrate clients, disarm, uninstall and restore the previous supplier before reconnecting clients. Reinstall to refresh the copied runtime. If staging was interrupted, inspect /usr/local/river-nut, /run/river-nut and the two unit files under /etc/systemd/system before any retry. Never remove a live mount. Remove any manually installed udev rule separately.

启动失败先查 IP、USB 权限、端口占用。DSM 更新后重新检查启动顺序和待机脚本。回退时迁移客户端、disarm、卸载、恢复旧服务并验证后再接回客户端。运行时副本需重新安装才会更新。安装中断请先检查以上专用路径和挂载，手动添加的 udev 规则需自行撤销。

## Field data / 数据说明

observations.csv contains 355 sequential samples from an external Mac on 2026-12-29, local Pacific time. Requests were sequential and may time out. UNKNOWN denotes failed readings. DOWN means TCP 445 did not connect within one second. Client flags reflect IP presence in upsc -c. The CSV omits hostnames, addresses and raw errors. No test of unattended cold startup after battery exhaustion.

CSV 为外部 Mac 顺序采样，使用当地太平洋时间。UNKNOWN 表示查询失败，DOWN 表示一秒内未连上 TCP 445。登录列表示该地址是否出现在客户端列表。采样间隔受超时影响。
