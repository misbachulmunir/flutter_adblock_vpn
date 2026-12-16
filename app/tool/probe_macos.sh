#!/bin/bash
# E2E probe host macOS AdBlock DNS.
#
# Membuktikan alur penuh: install helper (1x dialog admin) -> start ->
# /etc/hosts terisi & domain benar-benar diblokir -> stop -> hosts bersih ->
# start lagi TANPA dialog admin -> stop.
#
# Pakai:  tool/probe_macos.sh            (pakai helper yang sudah terpasang)
#         tool/probe_macos.sh --reset    (hapus helper dulu, uji install dari nol)
set -u
cd "$(dirname "$0")/.."

APP="build/macos/Build/Products/Debug/flutter_adblock_vpn.app"
BIN="$APP/Contents/MacOS/flutter_adblock_vpn"
HELPER=/usr/local/libexec/adblock-dns/adblock.sh
SUDOERS=/etc/sudoers.d/adblock-dns
HOSTS=/etc/hosts
BEGIN='# >>> AdBlock DNS >>>'
LOG=/tmp/probe_macos.log

pass=0; fail=0
ok()  { echo "PASS: $1"; pass=$((pass+1)); }
bad() { echo "FAIL: $1"; fail=$((fail+1)); }

admin() { osascript -e "do shell script \"$1\" with administrator privileges" >/dev/null 2>&1; }

if [ "${1:-}" = "--reset" ]; then
  echo "== 0. reset: hapus helper, sudoers, dan marker hosts =="
  admin "rm -rf /usr/local/libexec/adblock-dns /etc/sudoers.d/adblock-dns /etc/sudoers.d/.adblock-dns.tmp /var/tmp/adblock-dns-payload"
  admin "/usr/bin/sed -i '' '/^# >>> AdBlock DNS >>>/,/^# <<< AdBlock DNS <<</d' /etc/hosts; dscacheutil -flushcache; killall -HUP mDNSResponder"
  [ -f "$SUDOERS" ] && { bad "sudoers masih ada setelah reset"; exit 1; }
  ok "state bersih (helper & sudoers dihapus)"
fi

if grep -qF "$BEGIN" "$HOSTS"; then
  bad "/etc/hosts sudah punya marker sebelum tes (jalankan dengan --reset)"
  exit 1
fi
ok "baseline /etc/hosts bersih"

echo "== 1. build probe =="
flutter build macos --debug -t lib/probe_main.dart > "$LOG" 2>&1 \
  && ok "build -t lib/probe_main.dart" || { bad "build gagal"; tail -20 "$LOG"; exit 1; }

echo "== 2. jalankan probe =="
"$BIN" > "$LOG" 2>&1 &
RUN_PID=$!
for i in $(seq 1 150); do
  kill -0 "$RUN_PID" 2>/dev/null || break
  grep -qE "PROBE_STATS_ON2|PROBE_FAIL" "$LOG" 2>/dev/null && sleep 2 && break
  sleep 1
done
kill "$RUN_PID" 2>/dev/null; wait "$RUN_PID" 2>/dev/null
echo "--- log probe ---"; cat "$LOG"; echo "-----------------"

echo "== 3. assertion hasil probe =="
grep -q "PROBE_INSTALL=true"  "$LOG" && ok "installHelper OK" || bad "installHelper gagal"
grep -q "PROBE_START=true"    "$LOG" && ok "start pertama OK" || bad "start pertama gagal"
grep -qE "PROBE_STATS_ON=.*running: true"   "$LOG" && ok "stats ON: running" || bad "stats ON salah"
grep -qE "PROBE_STATS_OFF=.*running: false" "$LOG" && ok "stats OFF: stopped" || bad "stats OFF salah"
grep -qE "PROBE_STATS_OFF=.*entries: 0"     "$LOG" && ok "0 entry setelah stop" || bad "entry tersisa setelah stop"
grep -q "PROBE_RESTART=true"  "$LOG" && ok "start kedua tanpa dialog admin" || bad "start kedua gagal (sudoers?)"
grep -qE "PROBE_STATS_ON2=.*entries: 79" "$LOG" && ok "79 entry aktif saat ON lagi" || bad "jumlah entry tidak sesuai"

echo "== 4. verifikasi blokir nyata (helper langsung) =="
if [ -x "$HELPER" ]; then
  /usr/bin/sudo -n "$HELPER" start >/dev/null 2>&1
  sleep 1
  blocked_ip=$(python3 -c "import socket;print(socket.getaddrinfo('doubleclick.net',443,socket.AF_INET,socket.SOCK_STREAM)[0][4][0])" 2>/dev/null)
  [ "$blocked_ip" = "0.0.0.0" ] && ok "doubleclick.net -> 0.0.0.0" || bad "doubleclick.net masih resolve ($blocked_ip)"
  curl -s -o /dev/null --max-time 4 https://doubleclick.net
  [ $? -ne 0 ] && ok "koneksi ke doubleclick.net gagal (terblokir)" || bad "doubleclick.net masih bisa diakses"
  /usr/bin/sudo -n "$HELPER" stop >/dev/null 2>&1
  sleep 1
  ip_after=$(python3 -c "import socket;print(socket.getaddrinfo('doubleclick.net',443,socket.AF_INET,socket.SOCK_STREAM)[0][4][0])" 2>/dev/null)
  [ "$ip_after" != "0.0.0.0" ] && ok "doubleclick.net kembali normal setelah stop ($ip_after)" || bad "masih 0.0.0.0 setelah stop"
else
  bad "helper tidak ada, tidak bisa verifikasi blokir"
fi

echo "== 5. /etc/hosts bersih di akhir =="
grep -qF "$BEGIN" "$HOSTS" && bad "marker tersisa di /etc/hosts" || ok "/etc/hosts bersih"

echo "== ringkasan: $pass lulus, $fail gagal =="
exit "$fail"
