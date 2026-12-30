# 用 EcoFlow RIVER 3 Plus 保护群晖 NAS

[English](README.md) · [开始安装](#哪台-nas-需要安装脚本) · [待机测试](docs/operations.zh-CN.md#待机测试) · [故障排查](docs/operations.zh-CN.md#故障排查) · [卸载](docs/operations.zh-CN.md#卸载-rc1)

我用一台 RIVER 3 Plus 给两台群晖做 UPS。按 [EcoFlow 官方手册](https://manuals.ecoflow.com/cn/product/river-3-plus?lang=zh_CN)的说明，停电后它能在 **10 毫秒内**切换到电池供电。我遇到的麻烦是，**NAS 还有电，DSM 却不知道停电了。**

我把 USB 线接到 DS923+ 上，DSM 没能把 RIVER 3 Plus 识别为 USB UPS。装上 EcoFlow 官方的 Power Manager for NAS 套件，DSM 自带的 UPS 功能也没法直接读取它的状态。

2025 年，我在[博客里写过怎么给套件打补丁](https://www.sandcomp.com/blog/2025/06/22/用ecoflow-river-3-plus作ups-如何配置-synology-nas/)。改了 UPS 名称和端口，DSM 终于能读到电量了。最近我才发现，NAS 重启后，有时还得手动重启套件，监控才会恢复。

我不想等到下次停电，才发现上次重启后监控就没了。于是我和 AI 一起 vibe coding，做了这个项目。

主 NAS 通过 USB 读取电源状态，再用 Network UPS Tools（NUT）把状态分享给两台 NAS 上的 DSM。主机进入待机、Container Manager 停止后，备用服务从内存接手，让 DSM 仍有机会检测到来电。

> [!WARNING]
> **0.1.0-rc1 仅供在独立测试机上全新安装。** 原型在 DS923+、DSM 7.4.1-90080 Update 2 上验证过。RC1 仅通过离线检查，尚未完成实机安装、待机恢复和卸载验证。请保留现有原型或生产环境，不要覆盖安装。[查看已知限制](docs/operations.zh-CN.md#rc1-的限制)

## 哪台 NAS 需要安装脚本？

| 设备 | 要做什么 | 示例地址 |
| --- | --- | --- |
| 主 NAS | 用 USB 数据线连接 RIVER 3 Plus，完成全部步骤 | `192.168.1.10` |
| 副 NAS（可选） | 主机准备好后，只需在副机上做第 5 步 | `192.168.1.11` |

**两台 DSM 都填主 NAS 的固定内网地址。** 即使只有一台 NAS，也要在主机上完成第 5 步。

## 1. 准备主 NAS

- 使用 **x86-64 主机**，安装并启动 Container Manager。只连接一台 RIVER 3 Plus，先核对 [USB 权限](docs/operations.zh-CN.md#usb-权限)。NAS 和交换机都要有备用电源。
- 安排**维护窗口**，确认市电正常、备份可用。若有客户端依赖旧 UPS 服务，先安排迁移。
- **限制 TCP `3493` 的访问来源**，只允许受信任的 NAS 和测试用电脑连接，禁止公网转发。监控账号使用公开默认口令，请按明文通信处理。

从本仓库选择 **Code → Download ZIP**，解压后检查 [river-nut.sh](river-nut.sh)。用 File Station 把这个文件上传到只有管理员能写入的目录。下文以 `/volume1/ups-setup` 为例。

按 [群晖 SSH 说明](https://kb.synology.cn/zh-cn/DSM/tutorial/How_to_login_to_DSM_with_root_permission_via_SSH_Telnet) 以管理员身份登录主 NAS，逐行执行。把目录和 IP 换成自己的值。

```sh
sudo -i
cd /volume1/ups-setup
ls -l river-nut.sh
NAS_IP=192.168.1.10
```

确认能看到脚本。接下来在同一个终端逐步操作。**任何命令报错就停下，参照[故障排查](docs/operations.zh-CN.md#故障排查)处理。**

## 2. 检查环境

```sh
docker pull instantlinux/nut-upsd:2.8.5-r1
sh river-nut.sh plan "$NAS_IP"
```

看到 `PLAN PASS` 且命令正常结束后再继续。此时只做了隔离模拟和 USB 权限检查，还没有读取真实电量，也没有安装服务。

## 3. 安装服务

```sh
sh river-nut.sh install "$NAS_IP"
```

安装会重新做一遍检查。等到最后出现 `Staged disabled units`。这时两个服务都已安装，尚未启动。若安装中断，请先[检查残留文件](docs/operations.zh-CN.md#安装中断)，不要直接重装。

## 4. 启动服务，核对电源状态

确认市电正常，没有其他程序占用 UPS 的 USB 接口或 TCP `3493`。如有旧驱动或容器，先迁移客户端，再停止旧服务并关闭其自动启动。

```sh
sh river-nut.sh start --on-ac
```

看到 `Primary enabled` 后，核对型号和供电状态。

```sh
upsc "ups@$NAS_IP" device.model
upsc "ups@$NAS_IP" ups.status
```

型号应为 `EF-UPS-RIVER 3 Plus`，状态应含 `OL`（市电供电），例如 `OL CHRG`。如果看到 `OB`（电池供电）、低电量或告警，先停止安装并检查电源。

## 5. 在每台 DSM 上启用 UPS

打开 **控制面板 → 硬件和电源 → UPS**，勾选 **启用 UPS 支持**。按下表设置后点击 **应用**。[群晖 UPS 设置说明](https://kb.synology.cn/zh-cn/DSM/help/DSM/AdminCenter/system_hardware_ups?version=7)

| 设置 | 主 NAS 和副 NAS 都这样填 |
| --- | --- |
| UPS 类型 | **Synology UPS 服务器**。主机也选这一项，USB 已由脚本接管 |
| 网络 UPS 服务器 IP | 主 NAS 的固定内网地址，例如 `192.168.1.10` |
| 进入待机模式前的时间 | 选择自定义时间，按实际负载和续航给停服务、卸载存储空间留足余量 |

无需另外勾选“启用网络 UPS 服务器”。回到主 NAS 终端检查连接。

```sh
sh river-nut.sh status
```

| 检查项 | 此时应看到 |
| --- | --- |
| `river-primary.service` | `enabled`、`active`、`running` |
| `river-standby.service` | `disabled`、`inactive` |
| UPS 状态 | 含 `OL` |
| 最后的客户端列表 | 每台已配置的 NAS 各有一个地址。双机时要看到两个不同地址 |

## 6. 让 DSM 在待机时继续监控 UPS

到这里，DSM 已能在正常运行时读取 UPS。**待机监控还没有启用。**

按[待机测试指南](docs/operations.zh-CN.md#待机测试)先验证普通重启，再用 `arm` 临时启用。确认待机、来电恢复和所有客户端重连都成功后，才用 `persist` 永久启用。RC1 只自动检查本机登录，副机需要手动核对。

## 欢迎试用和反馈

如果你手边有合适的测试机，欢迎试试。无论是顺利跑通、卡在某一步，还是觉得说明没写清楚，都欢迎在 GitHub Issues 里告诉我。请带上 NAS 型号和 DSM 版本，发日志前记得[隐去敏感信息](docs/operations.zh-CN.md#更新与反馈)。

[运行手册](docs/operations.zh-CN.md) · [MIT 许可证](LICENSE) · 社区独立项目，与 Synology 和 EcoFlow 无隶属关系。
