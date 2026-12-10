#!/bin/bash
# One-time setup for the Oracle Cloud Ubuntu VM. Run as the default user (ubuntu), not root:
#   bash host-setup.sh
set -euo pipefail

if ! command -v docker >/dev/null 2>&1; then
    echo "==> Installing Docker"
    curl -fsSL https://get.docker.com | sudo sh
    sudo usermod -aG docker "$USER"
    echo "Docker installed. Log out, log back in, then run this script again."
    exit 0
fi

echo "==> Opening ports 80 and 443 in the VM firewall"
# Oracle's Ubuntu images ship with iptables rules that reject traffic not listed above the REJECT rule.
for port in 80 443; do
    if ! sudo iptables -C INPUT -p tcp --dport "$port" -m state --state NEW -j ACCEPT 2>/dev/null; then
        sudo iptables -I INPUT 6 -p tcp --dport "$port" -m state --state NEW -j ACCEPT
    fi
done

if ! dpkg -s iptables-persistent >/dev/null 2>&1; then
    echo "iptables-persistent iptables-persistent/autosave_v4 boolean true" | sudo debconf-set-selections
    echo "iptables-persistent iptables-persistent/autosave_v6 boolean true" | sudo debconf-set-selections
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y iptables-persistent
fi
sudo netfilter-persistent save

echo
echo "Host ready. Next steps:"
echo "  1. cp .env.example .env   and fill in the values"
echo "  2. docker compose up -d"
echo "  3. docker compose logs -f frappe   (first run takes 20-40 minutes)"
