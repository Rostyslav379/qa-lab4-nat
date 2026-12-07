#!/bin/bash
# ЛР4 (NAT). Дефектні конфігурації NAT і їх діагностичні ознаки.
line() { echo; echo "=============== $* ==============="; echo; }
GOOD="-t nat -A POSTROUTING -s 10.0.0.0/8 -o enp0s1 -j MASQUERADE"

probe() { # $1 = мітка
  sudo conntrack -F >/dev/null 2>&1
  sudo iptables -t nat -Z
  sudo rm -f /tmp/$1.pcap
  sudo nohup tshark -i enp0s1 -f "icmp and host 8.8.8.8" -w /tmp/$1.pcap -a duration:12 >/dev/null 2>&1 &
  sleep 3
  sudo ip netns exec pc2 ping -c 3 -W 2 8.8.8.8 > /tmp/$1.ping 2>&1
  echo "результат ping: $(grep -oE '[0-9]+% packet loss' /tmp/$1.ping)"
  sleep 9
  sudo cp /tmp/$1.pcap /home/ubuntu/$1.pcap; sudo chown ubuntu:ubuntu /home/ubuntu/$1.pcap
  echo "лічильник правила MASQUERADE: $(sudo iptables -t nat -L POSTROUTING -n -v 2>/dev/null | grep MASQUERADE | awk '{print $1" пакетів"}' | head -1)"
  echo "адреса відправника на enp0s1: $(tshark -r /home/ubuntu/$1.pcap -Y 'icmp.type==8' -T fields -e ip.src 2>/dev/null | sort -u | tr '\n' ' ')"
  echo "пакетів на enp0s1 усього: $(tshark -r /home/ubuntu/$1.pcap 2>/dev/null | wc -l)"
}

line "ЕТАЛОН. Коректна конфігурація"
sudo iptables -t nat -F; sudo iptables $GOOD
sudo sysctl -q -w net.ipv4.ip_forward=1
sudo iptables -t nat -L POSTROUTING -n | tail -1
probe OK

line "ДЕФЕКТ 1. Вимкнена маршрутизація в ядрі (ip_forward=0)"
echo "правило NAT на місці, але:"
sudo sysctl -w net.ipv4.ip_forward=0
probe D1
echo
echo "Ознака: на зовнішньому інтерфейсі НЕМАЄ жодного пакета, лічильник правила 0."
echo "Пакет гине на PC1 до стадії POSTROUTING — ядро не маршрутизує чужий трафік."

line "ДЕФЕКТ 2. Неправильна внутрішня мережа у правилі (-s)"
sudo sysctl -q -w net.ipv4.ip_forward=1
sudo iptables -t nat -F
sudo iptables -t nat -A POSTROUTING -s 192.168.50.0/24 -o enp0s1 -j MASQUERADE
echo "правило: $(sudo iptables -t nat -L POSTROUTING -n | tail -1)"
echo "(клієнт має адресу 10.0.0.10, під 192.168.50.0/24 не підпадає)"
probe D2
echo
echo "Ознака: пакети НА зовнішньому інтерфейсі Є, але з приватною адресою 10.0.0.10."
echo "Лічильник правила 0 — умова -s не збіглася, трансляція не виконується."

line "ДЕФЕКТ 3. Правило на неправильному вихідному інтерфейсі (-o)"
sudo iptables -t nat -F
sudo iptables -t nat -A POSTROUTING -s 10.0.0.0/8 -o br0 -j MASQUERADE
echo "правило: $(sudo iptables -t nat -L POSTROUTING -n 2>/dev/null | tail -1)"
echo "(трафік назовні йде через enp0s1, а правило прив'язане до внутрішнього br0)"
probe D3
echo
echo "Ознака така сама, як у дефекті 2: трафік виходить нетрансльованим."
echo "Розрізнити їх можна лише переглядом самого правила."

line "ВІДНОВЛЕННЯ КОРЕКТНОЇ КОНФІГУРАЦІЇ"
sudo iptables -t nat -F
sudo iptables $GOOD
sudo sysctl -q -w net.ipv4.ip_forward=1
sudo iptables -t nat -L POSTROUTING -n | tail -1
probe FIX
