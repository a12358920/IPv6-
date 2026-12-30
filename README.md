
```markdown
# IPv6 动态前缀代理池一键部署脚本

一个面向 **Ubuntu 22.04 / Debian** 的一键安装脚本，用于在 IPv6 动态前缀环境下部署随机源地址轮换代理。脚本自动完成 Go 环境、`ndppd`、`go-proxy-ipv6-pool-auto` 和 `Vanta` 的安装与配置，并通过 systemd 托管两个代理服务，配合 cron 在前缀变化时自动同步 Vanta 配置。

## 功能特性

- **一键部署**：自动安装 Go、`ndppd`、`go-proxy-ipv6-pool-auto` 和 `Vanta`，无需手动编译。
- **动态前缀适配**：`go-proxy-ipv6-pool-auto` 自动探测运营商下发的 IPv6 前缀，重写 `ndppd` 配置并拉起 NDP 代答，整段 `/64` 可用于随机源地址出站。
- **双代理服务**：`go-proxy-ipv6-pool-auto` 提供 HTTP（3128）和 SOCKS5（3129）；`Vanta` 提供 HTTP/SOCKS5（8080），支持粘性会话。
- **前缀自动同步**：cron 每分钟检查 `/etc/ndppd.conf` 中的前缀变化，自动更新 Vanta 的 `bind_prefixes` 并发送 `SIGHUP` 重载。
- **systemd 托管**：两个服务均配置为开机自启、失败自动重启，`ipv6-pool` 显式指定 `WorkingDirectory` 以正确加载 `.env`。
- **无认证模式**：Vanta 默认关闭账号密码认证，适合内网或受防火墙保护的场景。

## 适用场景

- 运营商每次拨号都会更换 IPv6 前缀，但希望整个 `/64` 都能作为出口地址池。
- 需要“每个连接随机选一个源地址”的代理能力，用于爬虫、测试或隐私保护。
- 希望用 systemd 统一管理代理服务，并在前缀变化后自动恢复可用性。

## 快速开始

```bash
chmod +x install-ipv6-proxy.sh
sudo ./install-ipv6-proxy.sh
```

安装完成后：

```bash
# 测试代理池 HTTP
curl -x http://127.0.0.1:3128 https://api64.ipify.org

# 测试 Vanta（HTTP 或 SOCKS5 均可）
curl -x http://127.0.0.1:8080 https://api64.ipify.org
curl -x socks5h://127.0.0.1:8080 https://api64.ipify.org
```

## 前置条件

- 系统为 Ubuntu 22.04 或 Debian 11/12，以 root 运行。
- 网卡已通过 SLAAC 获取到公网 IPv6 前缀（`ip -6 addr show scope global` 有输出）。
- 运营商前缀是 **routed 到你设备** 的；如果是 on-link 前缀，脚本会通过 `ndppd` 的 `static` 模式代答整段 `/64`。
- 需要能访问 GitHub 和 `goproxy.cn`（脚本已配置国内 Go 模块代理）。

## 端口说明

| 服务 | 端口 | 协议 |
|------|------|------|
| `go-proxy-ipv6-pool-auto` | 3128 | HTTP |
| `go-proxy-ipv6-pool-auto` | 3129 | SOCKS5 |
| `Vanta` | 8080 | HTTP / SOCKS5（同端口） |

## 注意事项

- **关闭认证的风险**：Vanta 默认无认证，任何能访问 8080 端口的设备都可以使用代理。建议用防火墙限制来源，或自行在 `/etc/vanta/config.yaml` 中添加 `auth` 段。
- **前缀变化同步延迟**：cron 每分钟检查一次，前缀变化后最多等待约一分钟 Vanta 才会重载。如果需要即时生效，可改用 systemd path unit 监控 `/etc/ndppd.conf`。
- **同一 `/64` 不要跑两个实例**：多个 `go-proxy-ipv6-pool` 实例在同一前缀上会互相抢答 NDP，导致随机出口超时。
- **`ndppd` 的 `static` 警告**：日志中的 `Low prefix length (64 <= 120) when using 'static' method` 是预期警告，不影响功能。

## 文件结构

```
install-ipv6-proxy.sh                # 一键安装脚本
/usr/local/bin/sync-vanta-prefix.sh  # 前缀同步脚本（由安装脚本生成）
/etc/systemd/system/ipv6-pool.service
/etc/systemd/system/vanta.service
/etc/vanta/config.yaml
/etc/ndppd.conf                      # 由 go-proxy-ipv6-pool-auto 自动生成
```

## 致谢

- [go-proxy-ipv6-pool-auto](https://github.com/guanzhujiaran/go-proxy-ipv6-pool-auto)
- [Vanta](https://github.com/muxover/vanta)
- [ndppd](https://github.com/DanielOgorchock/ndppd)
```
