# RC1 运行手册

[返回安装指南](../README.zh-CN.md) · [English](operations.md) · [待机测试](#待机测试) · [故障排查](#故障排查) · [USB 权限](#usb-权限) · [卸载](#卸载-rc1)

除观察机外，以下命令都在**主 NAS** 上执行。每次重新登录后，用 `sudo -i` 切换到 root，再进入保存 `river-nut.sh` 的目录。

## RC1 的限制

- 原型使用 systemd 219 和 NUT 2.8.5。其他机型、其他 DSM 版本、ARM 和电池耗尽后的恢复均未验证。RC1 要求 x86-64。
- RC1 可能漏掉 `/run/river-nut` 指向符号链接或服务文件校验失败的情况。如有变动，请[检查安装路径](#安装中断)。目录或服务文件来源不明时，即使脚本继续运行也要停下。
- `arm` 和 `persist` 只检查本机登录。请手动核对所有客户端，尤其要在[卸载前](#卸载-rc1)逐台确认。

## 检查状态

```sh
sh river-nut.sh status
```

市电正常时，`river-primary.service` 应为 `enabled`、`active`、`running`，UPS 状态含 `OL`，末尾列出每台 DSM 客户端的地址。**待机服务平时显示 `inactive` 是正常的。**

| 当前阶段 | `river-standby.service` 的 UnitFileState | 重启后仍启用吗？ |
| --- | --- | --- |
| 刚安装或已执行 `disarm` | `disabled` | 否 |
| 已执行 `arm` | `enabled-runtime` | 否 |
| 已执行 `persist` 并核实永久链接 | `enabled` | 是 |

## 待机测试

仅在独立测试环境、有人值守的维护窗口进行。先备份，暂停重要写入，确认电量充足、交换机有备用电源，且随时能恢复市电。**不要手动启动待机服务或 `safe-shutdown.target`。**

### 1. 先验证正常重启

在市电下通过 DSM 正常重启主 NAS。重新登录，运行[状态检查](#检查状态)。主服务应自动运行，所有客户端应重新登录。缺少任何一台都先停止测试。

### 2. 临时启用接管

```sh
sh river-nut.sh arm
sh river-nut.sh status
```

确认待机服务为 `enabled-runtime`、`inactive`，且 `Wants=` 包含 `river-standby.service`。这个设置仅在本次开机期间有效。

### 3. 从另一台电脑观察

使用有独立供电、装有 NUT 客户端工具 `upsc` 的电脑。双机环境请在这台电脑上解压项目，在解压后的目录打开终端。用 Python 3.8 或更高版本运行以下命令，依次替换主机和副机地址。

```sh
python3 -u tools/observe.py 192.168.1.10 192.168.1.11
```

只有一台 NAS 时，在观察机上重复执行以下两条命令即可。

```sh
upsc ups@192.168.1.10 ups.status
upsc -c ups@192.168.1.10
```

先核对市电状态及客户端地址。观察工具中的 SMB 结果只表示 TCP 445 能否连接，无法证明存储空间已安全卸载。

### 4. 分两次验证

**只断开 EcoFlow 的市电输入，始终保持交流输出和 USB 连接。** 如果读数异常、通信丢失或电量余量不足，立即恢复输入并停止测试。不要等到电池耗尽。

1. **先短时断开市电输入。** 看到 `OB` 后，在任何 NAS 进入待机前恢复输入。确认状态回到 `OL`，每台 DSM 都收到了停电和来电通知。
2. **短测成功后再验证待机。** 再次断开市电输入，观察各台 DSM 进入待机。当待机期间再次读到 `OB` 且所有客户端都已重新登录时，立即恢复市电。若恢复停滞，保持市电，按群晖的正常恢复流程处理，切勿强制断电。

### 5. 恢复后再永久启用

在每台 DSM 上核对运行时间、事件日志、存储池健康和存储空间挂载情况，并实际读取共享文件。回到主 NAS 检查 `status`，确认主服务已自动启动、状态含 `OL` 且所有地址都已出现。**任一项未确认，就不要执行 `persist`。**

```sh
sh river-nut.sh persist
sh river-nut.sh status
ls -l /etc/systemd/system/safe-shutdown.target.wants/river-standby.service
```

确认待机服务为 `enabled`、`inactive`，`Wants=` 包含它，永久链接指向项目的待机单元。下次正常重启后再核对一次。

如需撤销接管，在市电正常、DSM 正常运行时执行 `sh river-nut.sh disarm`，再检查状态。主服务会继续运行。

## 故障排查

如果 `plan` 失败，直接按下表查找提示。已安装服务时，先运行诊断。即使最后的 UPS 查询失败，前面的服务信息仍有用。

```sh
sh river-nut.sh diagnose
```

| 现象或提示 | 下一步 |
| --- | --- |
| `Address must belong to NAS` | 检查输入的地址是否已配置在主 NAS 上。不要填副机、EcoFlow 或容器地址。 |
| `Image differs` 或 DSM 兼容性检查失败 | 停止安装，核对镜像 ID 和 DSM 版本。不要跳过检查。 |
| 内存或磁盘空间检查失败 | 确认可用内存至少 256 MiB，`/run` 是可执行的 tmpfs 且至少空闲 128 MiB，系统分区 `/dev/md0` 空闲超过 256 MiB。 |
| `No matching USB device` 或 `Multiple matching devices` | 检查数据线，确保只有一台匹配 `3746:ffff` 的设备。 |
| `USB metadata probe failure` | 检查[USB 权限](#usb-权限)。模拟成功无法证明真实设备可读。 |
| `Port in use` 或 `Check existing driver or server` | 查明原服务和依赖它的客户端。完成迁移后再处理旧服务及其自启设置。 |
| `Missing local DSM login` 或缺少副机 | 在缺失的 DSM 上复查第 5 步，核对防火墙与 TCP `3493`，再看客户端列表。 |
| 主服务反复重启或状态长期不可读 | 检查固定 IP、USB 权限、端口和主服务日志。若有 runc 残留，先查明是否仍有实例运行，不要直接删除状态目录。 |

### 安装中断

遇到 `Already present`、`Review river-…` 或复制失败时，先检查以下路径和服务状态。

```sh
ls -ld /usr/local/river-nut /run/river-nut
ls -l /etc/systemd/system/river-primary.service /etc/systemd/system/river-standby.service
systemctl show river-primary.service river-standby.service -p ActiveState -p FragmentPath -p DropInPaths
journalctl -b -u river-primary.service -n 40 --no-pager
```

首次启动前可以没有 `/run/river-nut`。RC1 不会自动回滚部分安装。如果目录是符号链接、属主或权限异常、校验工具报错、单元缺失或来源不明，请停止操作。保留现场，不要覆盖安装，也不要用卸载命令清理未知文件。

### USB 权限

驱动以 UID/GID `2039:2039` 运行。先确认这两个编号没有与其他账号或组冲突，再核对当前 USB 节点的读写权限。重插或重启后，节点编号可能变化。

仅当 DSM 支持相应的 udev 规则、组 2039 专用且已检查已有规则时，管理员才可参考以下单设备示例。用本机序列号替换 `YOUR_SERIAL`，不要公开该值。RC1 不会安装该规则。

```udev
SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{idVendor}=="3746", ATTR{idProduct}=="ffff", ATTR{serial}=="YOUR_SERIAL", GROUP="2039", MODE="0660"
```

不要放宽整个 USB 总线的权限。全新安装前若已修正权限，重新执行安装指南的 `plan` 检查。

## 卸载 RC1

> [!WARNING]
> **仅用于完整的 RC1 安装。** RC1 读取 DSM 配置失败时仍可能继续卸载，也不会确认副机已迁移。`--on-ac` 由操作人确认市电状态。任何条件无法核实时，保留服务。

1. 仅在维护窗口、市电稳定且 DSM 未进入待机或关机流程时操作。准备好替代方案。
2. 逐台在 DSM 中迁移或停用原 UPS 客户端，包括主机。逐台确认设置已生效。运行 `sh river-nut.sh status`，确认状态含 `OL`、客户端查询成功且没有剩余登录。单凭空列表无法证明已经迁移。
3. 对照[安装路径](#安装中断)，确认服务和目录都属于本次安装，目录下没有其他数据或挂载。确认无误后再执行以下命令。

```sh
sh river-nut.sh uninstall --on-ac
```

卸载会停用两个服务、停止主服务，并删除两个单元文件和两个专用目录。它不会恢复旧服务、修改 DSM 客户端或删除手动添加的 udev 规则。核实文件已移除，恢复并验证替代服务，再逐台确认监控已恢复。

## 更新与反馈

RC1 复制本机的 runc 和固定镜像中的 NUT 文件。更新 Container Manager 不会更新这些副本。RC1 不支持原地升级。DSM 更新后请重新核对启动与待机行为。

开发机可运行 `python3 tests/check.py` 做离线检查。反馈问题时附上型号、DSM 版本、失败步骤和脱敏后的错误摘要，去掉地址、主机名、序列号和凭据。
