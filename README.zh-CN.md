# 让 Synology 在待机时继续读取 EcoFlow RIVER 3 Plus

[English](README.md) · [实测数据](docs/observations.csv) · [维护和排错](docs/operations.md)

**0.1.0-rc1 实验版。** DS923+、DSM 7.4.1-90080 Update 2、systemd 219、NUT 2.8.5 的原型完成了双 NAS 停电与恢复测试。新整理的安装器只做过离线检查。已有原型请保留原环境，切勿覆盖安装。其他架构、DSM 版本和电池耗尽后的恢复均未验证。

## 安装前

- 备份数据，暂停写入，准备好现场恢复方式。交换机和无线 AP 也要有备用电源。现有 UPS 客户端失联可能触发保护，请先安排迁移。
- 主 NAS 需要 x86-64、固定内网 IPv4、可执行的 /run tmpfs、/dev/md0 系统分区、Container Manager 和 runc。只接一台 3746:ffff。检查 USB 权限和 UID/GID 2039 是否冲突。
- 使用可信内网，TCP 3493 仅允许两台 NAS 和观察机访问，禁止公网转发。DSM 兼容账号使用公开的默认口令，按明文监控数据处理。
- 先读脚本再用 root 执行。安装时从本机复制 runc，按镜像 ID 校验 NUT 文件来源。运行时 NUT 使用 UID 2039，共享主机网络，挂载单个 USB 节点。上游更新不会自动更新这些副本。

## 新安装

把下列地址换成主 NAS 的固定地址，逐行执行，报错即停。

~~~sh
docker pull instantlinux/nut-upsd:2.8.5-r1
sh river-nut.sh plan 192.168.1.10
sh river-nut.sh install 192.168.1.10
~~~

plan 创建临时容器提取文件，隔离模拟 UPS 并检查 USB 元数据。install 重做检查，写入两个尚未启用的服务。确认没有别的驱动占用 USB，也没有别的进程监听 3493。停用旧服务及其自动启动后，在市电正常时执行：

~~~sh
sh river-nut.sh start --on-ac
upsc ups@192.168.1.10 ups.status
~~~

确认 OL。两台 DSM 都在控制面板 → 硬件和电源 → UPS 选择 Synology UPS 服务器，地址均填主 NAS 的局域网 IP。副机 3 分钟、主机 5 分钟是实测示例，需按实际续航留出停服务、卸载卷和重启的余量。

~~~sh
sh river-nut.sh status
sh river-nut.sh diagnose
sh river-nut.sh arm
~~~

确认两台客户端都已登录。arm 仅临时启用待机依赖，重启失效。不要手动启动 standby 或 safe-shutdown.target。按维护文档完成实机验证，来电、重启、卷挂载和客户端重连全部确认后执行：

~~~sh
sh river-nut.sh persist
sh river-nut.sh status
~~~

正常运行时 primary 应为 active，standby 应为 enabled 且 inactive。disarm 撤销待机集成。卸载前先迁移所有客户端，再在市电下执行 sh river-nut.sh uninstall --on-ac。卸载会删除专用目录和服务，不会恢复旧服务。暂不支持原地升级。

开发检查用 python3 tests/check.py。反馈问题请附型号、版本和去掉序列号、地址、口令的日志。本项目由社区维护，与两家厂商无隶属关系。
