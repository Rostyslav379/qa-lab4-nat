#!/bin/bash
# ЛР4 (NAT). Стенд: Ethernet-сегмент на мосту з ДВОМА клієнтами.
#
#                    PC1 (root namespace)
#        enp0s1 192.168.252.8/24  ── uplink
#               br0 10.0.0.1/8    ── внутрішній сегмент
#                 │         │
#            veth-a0    veth-b0
#                 │         │
#            veth-a1    veth-b1
#              [pc2]     [pc3]
#
# Міст робить сегмент справжнім Ethernet-доменом: у ньому більше одного
# клієнта, працює ARP і широкомовлення, DHCP видає адреси з діапазону.
set -e
line() { echo; echo "=============== $* ==============="; echo; }

line "КРОК 1. Прибирання попереднього стенда"
sudo pkill -x dhcpd 2>/dev/null || true
for ns in pc2 pc3; do sudo ip netns del $ns 2>/dev/null || true; done
sudo ip link del veth-srv 2>/dev/null || true
sudo ip link del br0 2>/dev/null || true
echo "очищено"

line "КРОК 2. Створення моста та двох клієнтів"
sudo ip link add br0 type bridge
sudo ip addr add 10.0.0.1/8 dev br0
sudo ip link set br0 up

for pair in "pc2 a" "pc3 b"; do
  set -- $pair; NS=$1; S=$2
  sudo ip netns add $NS
  sudo ip link add veth-${S}0 type veth peer name veth-${S}1
  sudo ip link set veth-${S}0 master br0
  sudo ip link set veth-${S}0 up
  sudo ip link set veth-${S}1 netns $NS
  sudo ip netns exec $NS ip link set lo up
  sudo ip netns exec $NS ip link set veth-${S}1 up
  echo "створено $NS -> veth-${S}1"
done

line "КРОК 3. DNS для namespace клієнтів"
for ns in pc2 pc3; do
  sudo mkdir -p /etc/netns/$ns
  echo "nameserver 8.8.8.8" | sudo tee /etc/netns/$ns/resolv.conf >/dev/null
done
echo "створено /etc/netns/{pc2,pc3}/resolv.conf"

line "КРОК 4. Запуск DHCP-сервера на мосту"
sudo sed -i 's/^INTERFACESv4=.*/INTERFACESv4="br0"/' /etc/default/isc-dhcp-server
sudo rm -f /var/lib/dhcp/dhcpd.leases; sudo touch /var/lib/dhcp/dhcpd.leases
sudo chmod 777 /var/lib/dhcp/dhcpd.leases
sudo rm -f /var/lib/dhcp/dhclient*.leases
sudo dhcpd -cf /etc/dhcp/dhcpd.conf br0 2>&1 | grep -E "^Listening"

line "КРОК 5. Отримання адрес клієнтами по DHCP"
for pair in "pc2 a" "pc3 b"; do
  set -- $pair; NS=$1; S=$2
  echo "--- $NS ---"
  sudo ip netns exec $NS timeout 20 dhclient -v veth-${S}1 2>&1 | grep -E "DHCPOFFER|DHCPACK|bound"
done

line "КРОК 6. Підсумкова топологія"
echo "--- PC1 ---"
ip -br addr show enp0s1 | awk '{print "  enp0s1 (uplink): "$3}'
ip -br addr show br0    | awk '{print "  br0 (внутрішній): "$3}'
echo "  порти моста: $(ls /sys/class/net/br0/brif/ | tr '\n' ' ')"
echo "  MAC br0: $(cat /sys/class/net/br0/address)"
echo
for pair in "pc2 a" "pc3 b"; do
  set -- $pair; NS=$1; S=$2
  A=$(sudo ip netns exec $NS ip -4 -br addr show veth-${S}1 | awk '{print $3}')
  M=$(sudo ip netns exec $NS cat /sys/class/net/veth-${S}1/address)
  G=$(sudo ip netns exec $NS ip route | awk '/^default/{print $3}')
  echo "  $NS: IP=$A  MAC=$M  шлюз=$G"
done
echo
echo "--- оренди на сервері ---"
sudo grep -E "^lease|hardware ethernet" /var/lib/dhcp/dhcpd.leases | paste - - | sed 's/^/  /'
