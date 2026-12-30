# IPv6-
一个面向 Ubuntu 22.04 / Debian 的一键安装脚本，用于在 IPv6 动态前缀环境下部署 随机源地址轮换代理。脚本自动完成 Go 环境、ndppd、go-proxy-ipv6-pool-auto 和 Vanta 的安装与配置，并通过 systemd 托管两个代理服务，配合 cron 在前缀变化时自动同步 Vanta 配置。
