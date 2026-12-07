#!/bin/bash
# ЛР4 (NAT). Доказ трансляції, мультиплексування, PAT, односпрямованість.
line() { echo; echo "=============== $* ==============="; echo; }
RULE="-t nat -A POSTROUTING -s 10.0.0.0/8 -o enp0s1 -j MASQUERADE"
sudo iptables -t nat -F; sudo iptables $RULE; sudo sysctl -q -w net.ipv4.ip_forward=1

line "1. ЖИТТЄВИЙ ЦИКЛ ЗАПИСУ conntrack БЕЗ ПРАВИЛА NAT"
sudo iptables -t nat -F
sudo conntrack -F >/dev/null 2>&1
sudo timeout 12 conntrack -E -e NEW,DESTROY > /tmp/ev_no.txt 2>&1 &
sleep 2
sudo ip netns exec pc2 ping -c 2 -W 2 8.8.8.8 >/dev/null 2>&1
sleep 1
echo "--- знімок таблиці одразу після ping ---"
sudo conntrack -L 2>/dev/null | grep "src=10.0.0.10 dst=8.8.8.8" | head -2 || echo "(записів немає)"
wait 2>/dev/null
echo "--- події conntrack ---"
grep -E "icmp" /tmp/ev_no.txt | head -3

line "2. ТЕ САМЕ З ПРАВИЛОМ NAT"
sudo iptables $RULE
sudo conntrack -F >/dev/null 2>&1
sudo timeout 12 conntrack -E -e NEW,DESTROY > /tmp/ev_yes.txt 2>&1 &
sleep 2
sudo ip netns exec pc2 ping -c 2 -W 2 8.8.8.8 >/dev/null 2>&1
sleep 1
echo "--- знімок таблиці ---"
sudo conntrack -L 2>/dev/null | grep "src=10.0.0.10 dst=8.8.8.8" | head -2
wait 2>/dev/null
echo "--- події conntrack ---"
grep -E "icmp" /tmp/ev_yes.txt | head -3
echo
echo "Ключ: зворотний кортеж НЕ є дзеркалом прямого."
echo "Очікувалось би dst=10.0.0.10, а фактично dst=192.168.252.8 — це і є трансляція."

line "3. НЕГАТИВНИЙ КОНТРОЛЬ: трафік до самого шлюза не транслюється"
sudo iptables -t nat -Z >/dev/null 2>&1
sudo ip netns exec pc2 ping -c 3 -W 2 10.0.0.1 >/dev/null 2>&1
echo "після 3 ping до 10.0.0.1 лічильник MASQUERADE: $(sudo iptables -t nat -L POSTROUTING -n -v 2>/dev/null | awk '/MASQUERADE/{print $1" пакетів"; exit}')"
sudo iptables -t nat -Z >/dev/null 2>&1
sudo ip netns exec pc2 ping -c 3 -W 2 8.8.8.8 >/dev/null 2>&1
echo "після 3 ping до 8.8.8.8  лічильник MASQUERADE: $(sudo iptables -t nat -L POSTROUTING -n -v 2>/dev/null | awk '/MASQUERADE/{print $1" пакетів"; exit}')"
echo "(трафік до шлюза йде PREROUTING -> INPUT і таблицю nat POSTROUTING не проходить)"

line "4. МУЛЬТИПЛЕКСУВАННЯ: два внутрішні хости -> одна зовнішня адреса"
sudo conntrack -F >/dev/null 2>&1
sudo rm -f /tmp/mux.pcap
sudo nohup tshark -i enp0s1 -f "icmp and host 8.8.8.8" -w /tmp/mux.pcap -a duration:14 >/dev/null 2>&1 &
sleep 3
sudo ip netns exec pc2 ping -c 2 -W 2 8.8.8.8 >/dev/null 2>&1 &
sudo ip netns exec pc3 ping -c 2 -W 2 8.8.8.8 >/dev/null 2>&1 &
wait 2>/dev/null
echo "--- записи conntrack ---"
sudo conntrack -L 2>/dev/null | grep -E "src=10\.0\.0\.1[01] dst=8\.8\.8\.8" | \
  sed -E 's/.*src=(10\.0\.0\.[0-9]+) dst=8\.8\.8\.8.*id=([0-9]+) src=8\.8\.8\.8 dst=([0-9.]+).*/  \1 (id=\2)  ->  зовнішня \3/' | sort
sleep 10
sudo cp /tmp/mux.pcap /home/ubuntu/mux.pcap; sudo chown ubuntu:ubuntu /home/ubuntu/mux.pcap
echo
echo "--- унікальні адреси відправника на enp0s1 ---"
tshark -r /home/ubuntu/mux.pcap -Y 'icmp.type==8' -T fields -e ip.src 2>/dev/null | sort -u
echo "обидва хости вийшли назовні під однією адресою"

line "5. PAT: примусова колізія портів"
echo "Без колізії MASQUERADE ЗБЕРІГАЄ вихідний порт, тому різні порти"
echo "у двох клієнтів нічого не доводять. Створюємо колізію штучно:"
echo "обидва хости займають ОДИН І ТОЙ САМИЙ локальний порт 40000."
sudo conntrack -F >/dev/null 2>&1
cat > /tmp/coll.py <<'PY'
import socket, sys, time
src = sys.argv[1]
s = socket.socket()
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind((src, 40000))
s.settimeout(5)
try:
    s.connect(("8.8.8.8", 53))
    print(f"  {src}:40000 -> 8.8.8.8:53  з'єднання встановлено")
    time.sleep(6)
except Exception as e:
    print(f"  {src}:40000 -> помилка: {e}")
PY
sudo cp /tmp/coll.py /tmp/coll2.py
sudo ip netns exec pc2 python3 /tmp/coll.py 10.0.0.10 &
sleep 1
sudo ip netns exec pc3 python3 /tmp/coll2.py 10.0.0.11 &
sleep 4
echo
echo "--- трансляція портів у conntrack ---"
sudo conntrack -L -p tcp 2>/dev/null | grep "dport=53" | \
  sed -E 's/.*src=(10\.0\.0\.[0-9]+) dst=8\.8\.8\.8 sport=([0-9]+) dport=53.*dport=([0-9]+).*/  внутрішньо \1:\2  ->  зовнішньо 192.168.252.8:\3/' | sort
wait 2>/dev/null
echo
echo "Один потік зберіг порт 40000, другий був ПЕРЕМАПЛЕНИЙ —"
echo "це і є Port Address Translation."

line "6. ОДНОСПРЯМОВАНІСТЬ NAT"
echo "> спроба звернутись ззовні (з root namespace PC1 через зовнішню адресу)"
echo "> до внутрішнього хоста 10.0.0.10 ззовні сегмента не існує маршруту:"
sudo ip netns exec pc2 timeout 5 python3 -c "
import socket
s=socket.socket(); s.bind(('10.0.0.10',45000)); s.listen(1)
print('  pc2 слухає 10.0.0.10:45000')
import time; time.sleep(4)" &
sleep 2
timeout 4 bash -c 'exec 3<>/dev/tcp/192.168.252.8/45000' 2>&1 && echo "  з'єднання пройшло" || echo "  з'єднання НЕ пройшло: ззовні внутрішній хост недосяжний"
wait 2>/dev/null
echo
echo "NAT без правил PREROUTING/DNAT пропускає лише з'єднання, ініційовані зсередини."

line "7. ПОДВІЙНИЙ NAT: яка адреса видна в Інтернеті насправді"
echo "зовнішня адреса PC1 : 192.168.252.8  (теж приватна, RFC1918)"
PUB=$(sudo ip netns exec pc2 timeout 10 curl -4 -s https://ifconfig.me 2>/dev/null)
echo "адреса, яку бачить зовнішній сервіс: ${PUB:-(не вдалося визначити)}"
echo
echo "Отже в ланцюгу ДВА NAT: перший — наш на PC1 (10.0.0.0/8 -> 192.168.252.8),"
echo "другий — гіпервізора/хоста (192.168.252.0/24 -> публічна адреса провайдера)."
