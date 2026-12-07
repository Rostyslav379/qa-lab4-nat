#!/bin/bash
# ЛР4 (NAT). Чек-лист траблшутінгу за методичкою + діагностика DNS.
line() { echo; echo "=============== $* ==============="; echo; }

line "ДІАГНОСТИКА DNS: симптом, який легко сплутати з несправністю NAT"
sudo mv /etc/netns/pc2/resolv.conf /tmp/pc2_resolv.bak 2>/dev/null
echo ">>> перевірка за IP-адресою"
sudo ip netns exec pc2 ping -c 2 -W 2 8.8.8.8 2>&1 | tail -2
echo
echo ">>> перевірка за доменним іменем"
sudo ip netns exec pc2 timeout 8 ping -c 2 -W 2 google.com 2>&1 | tail -2
echo
echo ">>> що DHCP-сервер ВІДДАЄ клієнту"
grep domain-name-servers /etc/dhcp/dhcpd.conf
echo ">>> опція, яку клієнт реально ОТРИМАВ (lease-файл)"
sudo grep -h "domain-name-servers" /var/lib/dhcp/dhclient* 2>/dev/null | tail -1 || echo "(lease-файл недоступний)"
echo ">>> резолвер, який ефективно бачить PC2"
sudo ip netns exec pc2 cat /etc/resolv.conf | grep -v '^#' | grep -v '^$'
echo
echo "Причина НЕ в тому, що DHCP не віддає DNS — він віддає."
echo "Клієнт у namespace успадковує /etc/resolv.conf хоста, який є symlink"
echo "на stub-resolv.conf з адресою 127.0.0.53 (systemd-resolved),"
echo "а цей loopback-сервіс із namespace недосяжний."

line "ВИПРАВЛЕННЯ DNS"
sudo mkdir -p /etc/netns/pc2
sudo mv /tmp/pc2_resolv.bak /etc/netns/pc2/resolv.conf 2>/dev/null || echo "nameserver 8.8.8.8" | sudo tee /etc/netns/pc2/resolv.conf >/dev/null
cat /etc/netns/pc2/resolv.conf
echo "(bind-mount /etc/netns/pc2 діє з моменту запуску процесу в namespace)"
sudo ip netns exec pc2 timeout 10 ping -c 2 -W 3 google.com 2>&1 | tail -2

line "ЧЕК-ЛИСТ 1. Локальний зв'язок PC1 <-> PC2 і протокол ARP"
sudo ip netns exec pc2 ip neigh flush all; sudo ip neigh flush dev br0
sudo rm -f /tmp/T_arp.pcap
sudo nohup tshark -i br0 -f "arp or icmp" -w /tmp/T_arp.pcap -a duration:12 >/dev/null 2>&1 &
sleep 3
echo ">>> PC2 -> PC1"; sudo ip netns exec pc2 ping -c 2 -W 2 10.0.0.1 2>&1 | tail -2
echo ">>> PC1 -> PC2"; ping -c 2 -W 2 10.0.0.10 2>&1 | tail -2
sleep 7
sudo cp /tmp/T_arp.pcap /home/ubuntu/T_arp.pcap; sudo chown ubuntu:ubuntu /home/ubuntu/T_arp.pcap
echo; echo "--- ARP у захопленні ---"
tshark -r /home/ubuntu/T_arp.pcap -Y arp 2>/dev/null | head -4

line "ЧЕК-ЛИСТ 2. Доступ PC1 до Інтернету"
ping -c 2 -W 2 google.com 2>&1 | tail -2

line "ЧЕК-ЛИСТ 3. Таблиці маршрутизації"
echo "--- PC1: шлюз має бути маршрутизатор мережі ---"; route -n
echo; echo "--- PC2: шлюз має бути PC1 (10.0.0.1) ---"; sudo ip netns exec pc2 route -n
echo; echo "--- PC3 ---"; sudo ip netns exec pc3 route -n | tail -2

line "ЧЕК-ЛИСТ 4. Конфігурація DHCP-сервера на PC1"
grep -v '^$' /etc/dhcp/dhcpd.conf

line "ЧЕК-ЛИСТ 5. Стан DHCP-сервера"
pgrep -x dhcpd >/dev/null && echo "dhcpd працює, PID $(pgrep -x dhcpd)" || echo "dhcpd НЕ працює"
sudo ss -lunp 2>/dev/null | grep ":67" | head -1
echo "--- видані оренди ---"
sudo grep -E "^lease" /var/lib/dhcp/dhcpd.leases | sort -u

line "ЧЕК-ЛИСТ 6. Правила NAT на PC1"
echo "--- активний бекенд (nf_tables) ---"
sudo iptables -t nat -L POSTROUTING -n -v 2>/dev/null | grep -v Warning
echo "--- legacy-бекенд (має бути порожній) ---"
sudo iptables-legacy -t nat -L POSTROUTING -n 2>/dev/null | tail -1
echo "--- авторитетний знімок через nft ---"
sudo nft list table ip nat 2>/dev/null | grep masquerade
echo
echo "маршрутизація: net.ipv4.ip_forward = $(cat /proc/sys/net/ipv4/ip_forward)"

line "ЧЕК-ЛИСТ 7. Зв'язок PC2 з DNS-сервером"
sudo ip netns exec pc2 ping -c 2 -W 2 8.8.8.8 2>&1 | tail -2
echo; sudo ip netns exec pc2 timeout 8 getent hosts github.com || echo "(резолвінг не вдався)"

line "ЧЕК-ЛИСТ 8. Примусове отримання адреси клієнтом"
echo "для клієнта зі статичним налаштуванням: sudo dhclient <інтерфейс>"
sudo ip netns exec pc2 ip -br addr show veth-a1
