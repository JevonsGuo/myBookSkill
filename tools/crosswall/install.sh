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

read -p "请输入你的域名 (例如 hk.mydomain.com): " DOMAIN
read -p "请输入你的邮箱 (用于申请证书): " EMAIL
read -p "请设置 Trojan 密码 (请勿包含特殊字符): " PASSWORD

# 1. 安装基础依赖
install_deps() {
    echo -e "${YELLOW}>>> 正在更新系统并安装依赖...${NC}"
    apt update && apt install -y curl wget socat unzip nginx
    systemctl start nginx
    systemctl enable nginx >/dev/null 2>&1
    echo -e "${GREEN}>>> 依赖安装完成，Nginx 已启动.${NC}"
}

# 2. 申请并安装 SSL 证书
install_cert() {
    echo -e "${YELLOW}>>> 正在申请 SSL 证书 (Let's Encrypt)...${NC}"
    
    # 【避坑】先停掉 Nginx，释放 80 端口给 acme.sh 验证
    systemctl stop nginx
    
    curl https://get.acme.sh | sh -s email=$EMAIL
    
    # 【修复】指定使用 Let's Encrypt，并加上 --force 规避旧版本报错
    ~/.acme.sh/acme.sh --issue -d $DOMAIN --standalone --keylength ec-256 --server letsencrypt --force
    
    if [ $? -ne 0 ]; then
        echo -e "${RED}>>> 证书申请失败！请检查：1. 域名是否已解析到本机；2. 80端口是否被防火墙放行。${NC}"
        # 申请失败记得把 Nginx 拉起来
        systemctl start nginx
        exit 1
    fi

    echo -e "${YELLOW}>>> 正在安装证书到 /etc/trojan/ ...${NC}"
    mkdir -p /etc/trojan/
    ~/.acme.sh/acme.sh --install-cert -d $DOMAIN --ecc \
        --key-file /etc/trojan/private.key \
        --fullchain-file /etc/trojan/fullchain.cer \
        --reloadcmd "systemctl restart trojan-go"
        
    # 【避坑】证书搞定了，把 Nginx 重新启动，作为 Trojan 的伪装站
    systemctl start nginx
    echo -e "${GREEN}>>> 证书安装完成（已配置自动续期后重启服务）.${NC}"
}

# 3. 安装并配置 Trojan-Go
install_trojan() {
    echo -e "${YELLOW}>>> 正在下载并安装 Trojan-Go...${NC}"
    wget -q https://github.com/p4gefau1t/trojan-go/releases/download/v0.10.6/trojan-go-linux-amd64.zip
    unzip -o -q trojan-go-linux-amd64.zip
    mv trojan-go /usr/local/bin/
    chmod +x /usr/local/bin/trojan-go
    rm -f trojan-go-linux-amd64.zip geoip.dat geosite.dat

    echo -e "${YELLOW}>>> 正在生成配置文件...${NC}"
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

    echo -e "${YELLOW}>>> 正在配置系统服务...${NC}"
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
    
    echo -e "${GREEN}>>> Trojan-Go 部署完成！${NC}"
}

# 执行主流程
echo -e "${YELLOW}开始部署纯净版 Trojan-Go...${NC}"
install_deps
install_cert
install_trojan

echo -e "${GREEN}=========================================${NC}"
if systemctl is-active --quiet trojan-go; then
    echo -e "${GREEN}🎉 部署成功！服务正在运行。${NC}"
else
    echo -e "${RED}⚠️ 部署完成，但服务未运行，请执行 journalctl -u trojan-go 检查.${NC}"
fi
echo -e "${GREEN}-----------------------------------------${NC}"
echo -e "客户端配置：\n地址: $DOMAIN\n端口: 443\n密码: $PASSWORD\n传输: TCP\nSNI: $DOMAIN"
echo -e "${GREEN}=========================================${NC}"