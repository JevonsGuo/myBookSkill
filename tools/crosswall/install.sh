#!/bin/bash

# ==========================================
# 纯净版 Trojan-Go 一键部署脚本 (TCP直连)
# ==========================================

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
NC='\033[0m'

if [ "$EUID" -ne 0 ]; then
  echo -e "${RED}请使用 root 权限运行此脚本 (sudo -i)${NC}"
  exit 1
fi

# 定义主菜单
menu() {
    clear
    echo -e "${GREEN}=========================================${NC}"
    echo -e "${GREEN}      纯净版 Trojan-Go 管理脚本          ${NC}"
    echo -e "${GREEN}=========================================${NC}"
    echo -e "1. 安装 Trojan-Go"
    echo -e "2. 卸载 Trojan-Go"
    echo -e "0. 退出脚本"
    echo -e "${GREEN}=========================================${NC}"
    read -p "请输入数字 [0-2]: " choice

    case "$choice" in
        1) install_all ;;
        2) uninstall_all ;;
        0) exit 0 ;;
        *) echo -e "${RED}输入错误，请重新输入${NC}"; sleep 1; menu ;;
    esac
}

# ================= 卸载逻辑 =================
uninstall_all() {
    echo -e "${YELLOW}>>> 正在卸载 Trojan-Go 及清理相关文件...${NC}"
    systemctl stop trojan-go >/dev/null 2>&1
    systemctl disable trojan-go >/dev/null 2>&1
    rm -f /etc/systemd/system/trojan-go.service
    rm -rf /etc/trojan-go
    rm -f /usr/local/bin/trojan-go
    systemctl daemon-reload
    echo -e "${GREEN}>>> 卸载完成！(Nginx 和证书保留，如需删除请手动清理)${NC}"
    exit 0
}

# ================= 安装逻辑 =================
install_all() {
    read -p "请输入你的域名 (例如 hk.mydomain.com): " DOMAIN
    read -p "请输入你的邮箱 (用于申请证书): " EMAIL
    read -p "请设置 Trojan 密码 (请勿包含特殊字符): " PASSWORD

    # 1. 安装基础依赖
    echo -e "${YELLOW}>>> 正在更新系统并安装依赖...${NC}"
    apt update && apt install -y curl wget socat unzip nginx
    systemctl start nginx
    systemctl enable nginx >/dev/null 2>&1
    echo -e "${GREEN}>>> 依赖安装完成，Nginx 已启动.${NC}"

    # 2. 申请并安装 SSL 证书
    echo -e "${YELLOW}>>> 正在申请 SSL 证书 (Let's Encrypt)...${NC}"
    systemctl stop nginx # 释放 80 端口
    curl https://get.acme.sh | sh -s email=$EMAIL
    ~/.acme.sh/acme.sh --issue -d $DOMAIN --standalone --keylength ec-256 --server letsencrypt --force
    
    if [ $? -ne 0 ]; then
        echo -e "${RED}>>> 证书申请失败！请检查：1. 域名是否已解析到本机；2. 80端口是否被防火墙放行。${NC}"
        systemctl start nginx
        exit 1
    fi

    mkdir -p /etc/trojan/
    ~/.acme.sh/acme.sh --install-cert -d $DOMAIN --ecc \
        --key-file /etc/trojan/private.key \
        --fullchain-file /etc/trojan/fullchain.cer \
        --reloadcmd "systemctl restart trojan-go"
    systemctl start nginx # 恢复伪装站
    echo -e "${GREEN}>>> 证书安装完成.${NC}"

    # 3. 安装 Trojan-Go
    echo -e "${YELLOW}>>> 正在下载并安装 Trojan-Go...${NC}"
    wget -q https://github.com/p4gefau1t/trojan-go/releases/download/v0.10.6/trojan-go-linux-amd64.zip
    unzip -o -q trojan-go-linux-amd64.zip
    mv trojan-go /usr/local/bin/
    chmod +x /usr/local/bin/trojan-go
    rm -f trojan-go-linux-amd64.zip geoip.dat geosite.dat

    # 4. 生成配置文件（【彻底修复】统一使用带横杠的 /etc/trojan-go/）
    echo -e "${YELLOW}>>> 正在生成配置文件...${NC}"
    mkdir -p /etc/trojan-go
    cat > /etc/trojan-go/config.json <<EOF
{
  "run_type": "server",
  "local_addr": "0.0.0.0",
  "local_port": 443,
  "remote_addr": "127.0.0.1",
  "remote_port": 80,
  "password": [
    "$PASSWORD"
  ],
  "ssl": {
    "cert": "/etc/trojan/fullchain.cer",
    "key": "/etc/trojan/private.key",
    "sni": "$DOMAIN"
  }
}
EOF

    # 5. 生成系统服务
    cat > /etc/systemd/system/trojan-go.service <<EOF
[Unit]
Description=Trojan-Go
After=network.target

[Service]
Type=simple
ExecStart=/usr/local/bin/trojan-go -config /etc/trojan-go/config.json
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload
    systemctl enable trojan-go >/dev/null 2>&1
    systemctl restart trojan-go
    
    # 6. 最终输出
    echo -e "${GREEN}=========================================${NC}"
    if systemctl is-active --quiet trojan-go; then
        echo -e "${GREEN}🎉 部署成功！服务正在运行。${NC}"
    else
        echo -e "${RED}⚠️ 服务未运行，请执行 journalctl -u trojan-go 检查。${NC}"
    fi
    echo -e "${GREEN}-----------------------------------------${NC}"
    echo -e "${YELLOW}📱 客户端配置信息：${NC}"
    echo -e "地址: ${GREEN}$DOMAIN${NC}"
    echo -e "端口: ${GREEN}443${NC}"
    echo -e "密码: ${GREEN}$PASSWORD${NC}"
    echo -e "协议: ${GREEN}Trojan${NC}"
    echo -e "传输: ${GREEN}TCP${NC}"
    echo -e "SNI : ${GREEN}$DOMAIN${NC}"
    echo -e "${GREEN}=========================================${NC}"
}

# 启动主菜单
menu