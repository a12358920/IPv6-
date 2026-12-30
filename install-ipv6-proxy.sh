#!/bin/bash
set -euo pipefail

# ========== 可修改变量 ==========
GO_PKG="golang-1.26-go"           # Ubuntu 22.04 源里的 Go 包
GO_BIN_DIR="/usr/lib/go-1.26/bin"  # apt 安装后的路径
VANTA_PORT="8080"
POOL_PORT="3128"
PREFIX_LEN="64"
WORK_DIR="/root"                   # 家目录
# ================================

echo "[1/7] 安装基础依赖 (git, curl, ndppd)..."
apt update
apt install -y git curl ndppd

echo "[2/7] 安装 Go..."
if ! command -v go &>/dev/null; then
    apt install -y "${GO_PKG}"
fi
if ! command -v go &>/dev/null; then
    export PATH=$PATH:${GO_BIN_DIR}
fi
if ! grep -q "${GO_BIN_DIR}" /root/.bashrc 2>/dev/null; then
    echo "export PATH=\$PATH:${GO_BIN_DIR}" >> /root/.bashrc
fi
go version

echo "[3/7] 配置 Go 模块代理..."
go env -w GOPROXY=https://goproxy.cn,direct

echo "[4/7] 开启内核参数..."
echo 'net.ipv6.ip_nonlocal_bind=1' > /etc/sysctl.d/99-ipv6-pool.conf
sysctl -p /etc/sysctl.d/99-ipv6-pool.conf

echo "[5/7] 编译 go-proxy-ipv6-pool-auto..."
cd "${WORK_DIR}"
if [ ! -d go-proxy-ipv6-pool-auto ]; then
    git clone https://github.com/guanzhujiaran/go-proxy-ipv6-pool-auto.git
fi
cd go-proxy-ipv6-pool-auto/go-proxy-ipv6-pool
printf 'RUN_ENV=prod\n' > .env
go build -o go-proxy-ipv6-pool .

echo "[6/7] 安装 Vanta..."
go install github.com/muxover/vanta@latest

# 探测当前 IPv6 前缀
CURRENT_PREFIX=$(ip -6 addr show scope global | grep -oP 'inet6 \K[0-9a-f:]+' | head -1 | cut -d: -f1-4)
if [ -z "$CURRENT_PREFIX" ]; then
    echo "错误：无法探测到公网 IPv6 前缀，请检查网络"
    exit 1
fi
PREFIX="${CURRENT_PREFIX}::/64"
echo "探测到前缀: ${PREFIX}"

# 写 Vanta 配置（无认证）
mkdir -p /etc/vanta
cat > /etc/vanta/config.yaml <<EOF
listen_port: ${VANTA_PORT}
bind_prefixes:
  - "${PREFIX}"
EOF

# 校验 Vanta 配置
/root/go/bin/vanta -config /etc/vanta/config.yaml -check

echo "[7/7] 创建 systemd 服务..."

# go-proxy-ipv6-pool-auto 服务（注意 WorkingDirectory）
cat > /etc/systemd/system/ipv6-pool.service <<EOF
[Unit]
Description=IPv6 Proxy Pool (go-proxy-ipv6-pool-auto)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=${WORK_DIR}/go-proxy-ipv6-pool-auto/go-proxy-ipv6-pool
ExecStart=${WORK_DIR}/go-proxy-ipv6-pool-auto/go-proxy-ipv6-pool/go-proxy-ipv6-pool --port ${POOL_PORT} --prefix ${PREFIX_LEN}
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF

# Vanta 服务
cat > /etc/systemd/system/vanta.service <<EOF
[Unit]
Description=Vanta IPv6 rotating proxy
After=network-online.target ipv6-pool.service
Wants=network-online.target

[Service]
Type=simple
ExecStart=/root/go/bin/vanta -config /etc/vanta/config.yaml
ExecReload=/bin/kill -HUP \$MAINPID
Restart=on-failure
RestartSec=10
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
EOF

# 前缀同步脚本（Vanta 配置跟随 ndppd 变化）
cat > /usr/local/bin/sync-vanta-prefix.sh <<'EOF'
#!/bin/bash
CONFIG="/etc/vanta/config.yaml"
NDPPD_CONF="/etc/ndppd.conf"

NEW_PREFIX=$(grep -oP 'rule \K[0-9a-f:]+/\d+' "$NDPPD_CONF" | head -1)
[ -z "$NEW_PREFIX" ] && exit 1

CURRENT=$(grep -oP '[0-9a-f:]+/\d+' "$CONFIG" | head -1)
[ "$CURRENT" = "$NEW_PREFIX" ] && exit 0

sed -i "s|${CURRENT}|${NEW_PREFIX}|" "$CONFIG"
pkill -HUP vanta 2>/dev/null || true
EOF
chmod +x /usr/local/bin/sync-vanta-prefix.sh

# 添加 cron（使用临时文件，避免 pipefail 导致 crontab - 不执行）
TMP_CRON=$(mktemp)
crontab -l 2>/dev/null | grep -v sync-vanta-prefix > "$TMP_CRON" || true
echo "* * * * * /usr/local/bin/sync-vanta-prefix.sh >> /var/log/vanta-prefix-sync.log 2>&1" >> "$TMP_CRON"
crontab "$TMP_CRON"
rm -f "$TMP_CRON"

echo "重载 systemd 并启动服务..."
systemctl daemon-reload
systemctl enable --now ipv6-pool.service
systemctl enable --now vanta.service
systemctl enable ndppd.service 2>/dev/null || true

echo ""
echo "========== 安装完成 =========="
echo "代理池 HTTP:   0.0.0.0:${POOL_PORT}"
echo "代理池 SOCKS5: 0.0.0.0:$((POOL_PORT+1))"
echo "Vanta:         0.0.0.0:${VANTA_PORT}"
echo "前缀:          ${PREFIX}"
echo ""
echo "检查状态:"
systemctl status ipv6-pool.service --no-pager
systemctl status vanta.service --no-pager
