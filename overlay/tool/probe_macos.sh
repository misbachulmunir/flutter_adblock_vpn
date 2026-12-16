#!/bin/bash
# E2E probe untuk host macOS AdBlock DNS.
# Membuktikan: install helper (1x admin) -> start -> /etc/hosts terisi ->
# stop -> hosts bersih -> start lagi TANPA dialog admin (sudoers NOPASSWD).
#
# Prasyarat: dialog admin muncul sekali saat installHelper; setujui.
set -u
cd "$(dirname "$0")/.."

APP="build/macos/Build/Products/Debug/flutter_adblock_vpn.app"
BIN="$APP/Contents/MacOS/flutter_adblock_vpn"
HOSTS=/etc/hosts
BEGIN='# >>> AdBlock DNS >>>'
LOG=/tmp/probe_macos.log

pass=0; fail=0
ok()  { echo "PASS: $1"; pass=$((pass+1)); }
bad() { echo "FAIL: $1"; fail=$((fail+1)); }

echo "== 0. reset penuh: hapus helper & sudoers lama =="
if grep -qF "$BEGIN" "$HOSTS"; then
  echo "  ada marker sisa di /etc/hosts, membersihkan..."
  osascript -e "do shell script \"rm -f /etc/sudoers.d/adblock-dns; if [ -f /etc/hosts.pre_adblock ]; then cp /etc/hosts.pre_adblock /etc/hosts; else awk 'BEGIN{b=\\\"# >>> AdBlock DNS >>>\\\"; e=\\\"# <<< AdBlock DNS <<<\\\"} \\$0==b{s=1;next} \\$0==e{s=0;next} !s{print}' /etc/hosts > /etc/hosts.tmp && cat /etc/hosts.tmp > /etc/hosts && rm -f /etc/hosts.tmp; fi; dscacheutil -flushcache; killall -HUP mDNSResponder\" with administrator privileges" >/dev/null 2>&1
fi
osascript -e "do shell script \"rm -rf /usr/local/libexec/adblock-dns /etc/sudoers.d/adblock-dns /etc/sudoers.d/.adblock-dns.tmp /var/tmp/adblock-dns-payload\" with administrator privileges" >/dev/null 2>&1
sleep 0.5
grep -qF "$BEGIN" "$HOSTS" && { bad "hosts masih kotor, hentikan"; exit 1; }
[ -f /etc/sudoers.d/adblock-dns ] && { bad "sudoers lama masih ada"; exit 1; }
ok "baseline bersih (helper & sudoers dihapus dulu)"

echo "== 1. build probe =="
flutter build macos --debug -t lib/probe_main.dart > "$LOG" 2>&1 \
  && ok "build -t lib/probe_main.dart" || { bad "build gagal"; tail -20 "$LOG"; exit 1; }

echo "== 2. jalankan probe (setujui dialog admin SEKALI saat install helper) =="
"$BIN" > "$LOG" 2>&1 &
RUN_PID=$!
for i in $(seq 1 120); do
  kill -0 "$RUN_PID" 2>/dev/null || break
  grep -qE "PROBE_STATS_ON2|PROBE_FAIL" "$LOG" && sleep 2 && break
  sleep 1
done
kill "$RUN_PID" 2>/dev/null; wait "$RUN_PID" 2>/dev/null
echo "--- log probe ---"; cat "$LOG"; echo "-----------------"

echo "== 3. assertion =="
grep -q "PROBE_INSTALL=true" "$LOG" && ok "helper terpasang" || bad "installHelper gagal"
grep -q "PROBE_START=true"   "$LOG" && ok "start OK"  || bad "start gagal"
grep -qE "PROBE_STATS_ON=.*running: true"  "$LOG" && ok "stats ON (running)" || bad "stats ON salah"
grep -qE "PROBE_STATS_OFF=.*running: false" "$LOG" && ok "stats OFF (stopped)" || bad "stats OFF salah"
grep -qE "PROBE_STATS_ON2=.*running: true" "$LOG" && ok "start kedua tanpa dialog admin" || bad "start kedua gagal (sudoers?)"
[ -f /etc/sudoers.d/adblock-dns ] && ok "sudoers.d terpasang" || bad "sudoers.d tidak ada"
[ -x /usr/local/libexec/adblock-dns/adblock.sh ] && ok "helper executable" || bad "helper tidak executable"

echo "== 4. hosts bersih setelah probe =="
if grep -qF "$BEGIN" "$HOSTS"; then bad "marker tersisa di /etc/hosts"; else ok "/etc/hosts bersih"; fi

echo "== ringkasan: $pass lulus, $fail gagal =="
exit "$fail"
