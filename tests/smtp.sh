#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
TMP="$(mktemp -d)"; PID=""
cleanup(){ [[ -z "$PID" ]] || { kill "$PID" 2>/dev/null || true; wait "$PID" 2>/dev/null || true; }; rm -rf "$TMP"; }
trap cleanup EXIT
source "$ROOT/src/integrations/smtp/transport.sh"
python3 - "$TMP/port" "$TMP/message" <<'PY' &
import socket,sys
s=socket.socket(); s.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1); s.bind(("127.0.0.1",0)); s.listen(1); s.settimeout(15)
open(sys.argv[1],"w").write(str(s.getsockname()[1]))
c,_=s.accept(); f=c.makefile("rwb"); f.write(b"220 localhost ESMTP mock\r\n"); f.flush(); data=bytearray(); inside=False
while True:
 line=f.readline()
 if not line: break
 text=line.decode("utf-8","replace").rstrip("\r\n")
 if inside:
  if text==".": open(sys.argv[2],"wb").write(data); inside=False; f.write(b"250 queued\r\n")
  else: data.extend(line)
 elif text.upper().startswith(("EHLO","HELO")): f.write(b"250-localhost\r\n250 SIZE 1048576\r\n")
 elif text.upper().startswith(("MAIL FROM:","RCPT TO:")): f.write(b"250 accepted\r\n")
 elif text.upper()=="DATA": inside=True; f.write(b"354 end with dot\r\n")
 elif text.upper()=="QUIT": f.write(b"221 bye\r\n"); f.flush(); break
 else: f.write(b"250 ok\r\n")
 f.flush()
c.close(); s.close()
PY
PID=$!
for _ in {1..100}; do [[ -s "$TMP/port" ]] && break; sleep 0.05; done
[[ -s "$TMP/port" ]] || { echo "FAIL: SMTP mock did not start" >&2; exit 1; }
SMTP_HOST=127.0.0.1 SMTP_PORT="$(<"$TMP/port")" SMTP_SECURITY=none SMTP_TIMEOUT=5 SMTP_USERNAME="" SMTP_PASSWORD="" SMTP_FROM=watchdog@example.test SMTP_TO="ops@example.test, admin@example.test"
watchdog_smtp_publish "Docker Watchdog test" "Container web is down."
wait "$PID"; PID=""
grep -Fq 'Subject: Docker Watchdog test' "$TMP/message"
grep -Fq 'To: ops@example.test, admin@example.test' "$TMP/message"
grep -Fq 'Container web is down.' "$TMP/message"
echo "PASS: SMTP protocol delivery against local mock server"
SMTP_HOST=mail.example.test SMTP_PORT=587 SMTP_SECURITY=starttls SMTP_TIMEOUT=5 SMTP_USERNAME=smtp-user SMTP_PASSWORD=smtp-secret SMTP_FROM=watchdog@example.test SMTP_TO=ops@example.test
export SMTP_ARGS_CAPTURE="$TMP/args" SMTP_CONFIG_CAPTURE="$TMP/config"
curl(){ printf '%s\n' "$@" > "$SMTP_ARGS_CAPTURE"; cat > "$SMTP_CONFIG_CAPTURE"; }
watchdog_smtp_publish "Authenticated test" "Body"
args="$(<"$TMP/args")"; config="$(<"$TMP/config")"
[[ "$config" == *'user = "smtp-user:smtp-secret"'* ]]
[[ "$args" != *smtp-secret* && "$args" != *smtp-user* ]]
[[ "$args" == *"--config"* && "$args" == *"-"* ]]
echo "PASS: SMTP credentials are absent from process arguments"
if watchdog_smtp_publish $'Injected\r\nBcc: attacker@example.test' Body >/dev/null 2>&1; then echo "FAIL: SMTP header injection accepted" >&2; exit 1; fi
echo "PASS: SMTP header injection rejected"
