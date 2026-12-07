#!/bin/bash
# ЛР4 (NAT). Матриця 2x2: маршрутизація в ядрі x правило NAT.
line() { echo; echo "=============== $* ==============="; echo; }
RULE="-t nat -A POSTROUTING -s 10.0.0.0/8 -o enp0s1 -j MASQUERADE"

snmp() { # $1 = назва лічильника з рядка Ip:
  awk -v want="$1" '/^Ip:/{ if(!h){for(i=1;i<=NF;i++)k[i]=$i; h=1; next}
                            for(i=1;i<=NF;i++) if(k[i]==want) print $i }' /proc/net/snmp
}

cell() { # $1=мітка $2=ip_forward $3=rule(yes/no) $4=опис
  echo
  echo "-------- $1: ip_forward=$2, правило NAT: $3 --------"
  sudo iptables -t nat -F
  [ "$3" = "yes" ] && sudo iptables $RULE
  sudo sysctl -q -w net.ipv4.ip_forward=$2
  sudo conntrack -F >/dev/null 2>&1
  sudo iptables -t nat -Z >/dev/null 2>&1

  # позитивний контроль аплінку
  UP=$(ping -c 1 -W 2 8.8.8.8 >/dev/null 2>&1 && echo OK || echo FAIL)

  F0=$(snmp ForwDatagrams); E0=$(snmp InAddrErrors)
  sudo rm -f /tmp/$1.pcap
  sudo nohup tshark -i enp0s1 -f "icmp and host 8.8.8.8" -w /tmp/$1.pcap -a duration:12 >/dev/null 2>&1 &
  sleep 3
  sudo ip netns exec pc2 ping -c 3 -W 2 -i 0.3 8.8.8.8 > /tmp/$1.ping 2>&1
  RC=$?
  CT=$(sudo conntrack -L 2>/dev/null | grep "src=10.0.0.10 dst=8.8.8.8" | head -1)
  sleep 9
  sudo cp /tmp/$1.pcap /home/ubuntu/$1.pcap; sudo chown ubuntu:ubuntu /home/ubuntu/$1.pcap
  F1=$(snmp ForwDatagrams); E1=$(snmp InAddrErrors)

  echo "аплінк PC1              : $UP"
  echo "ping PC2 -> 8.8.8.8     : $(grep -oE '[0-9]+% packet loss' /tmp/$1.ping), код $RC"
  echo "ForwDatagrams (дельта)  : $((F1-F0))"
  echo "InAddrErrors  (дельта)  : $((E1-E0))"
  echo "лічильник MASQUERADE    : $(sudo iptables -t nat -L POSTROUTING -n -v 2>/dev/null | awk '/MASQUERADE/{print $1; exit}' || echo '-')"
  echo "пакетів на enp0s1       : $(tshark -r /home/ubuntu/$1.pcap 2>/dev/null | wc -l)"
  echo "src на enp0s1           : $(tshark -r /home/ubuntu/$1.pcap -Y 'icmp.type==8' -T fields -e ip.src 2>/dev/null | sort -u | tr '\n' ' ')"
  echo "запис conntrack         : ${CT:-(відсутній)}"
}

line "СЕРЕДОВИЩЕ"
echo "ядро            : $(uname -r)"
echo "iptables        : $(sudo iptables --version)"
echo "rp_filter (all) : $(cat /proc/sys/net/ipv4/conf/all/rp_filter)"
echo "FORWARD policy  : $(sudo iptables -L FORWARD -n 2>/dev/null | head -1 | grep -oE 'policy [A-Z]+')"
echo "conntrack max   : $(cat /proc/sys/net/netfilter/nf_conntrack_max)"

line "МАТРИЦЯ: два бінарні фактори, чотири стани"
cell M1 0 no
cell M2 1 no
cell M3 0 yes
cell M4 1 yes

line "ЛОКАЛІЗАЦІЯ ВІДМОВИ ПРИ ip_forward=0"
sudo sysctl -q -w net.ipv4.ip_forward=0
echo "> ip route get 8.8.8.8 from 10.0.0.10 iif br0"
sudo ip route get 8.8.8.8 from 10.0.0.10 iif br0 2>&1 | head -2
echo
sudo sysctl -q -w net.ipv4.ip_forward=1
echo "> те саме при ip_forward=1"
sudo ip route get 8.8.8.8 from 10.0.0.10 iif br0 2>&1 | head -2

line "ПОІНТЕРФЕЙСНІ ЗНАЧЕННЯ forwarding"
sudo sysctl net.ipv4.ip_forward net.ipv4.conf.all.forwarding net.ipv4.conf.br0.forwarding net.ipv4.conf.enp0s1.forwarding

line "ВІДНОВЛЕННЯ РОБОЧОЇ КОНФІГУРАЦІЇ"
sudo iptables -t nat -F; sudo iptables $RULE
sudo sysctl -q -w net.ipv4.ip_forward=1
sudo iptables -t nat -L POSTROUTING -n | tail -1
