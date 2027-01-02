#!/usr/bin/env bash
#
# deploy-smoke.sh のテスト(#865・#866)。手元に小さな HTTP サーバー(python3)を起こし、本物の curl で流す。ssh は、渡されたコマンドを手元の
# bash で動かす偽物に差し替える。外には出ない。
#
# 使い方: .github/scripts/tests/deploy-smoke.test.sh

set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
SCRIPT="$HERE/../deploy-smoke.sh"
WORKFLOWS="$ROOT/.github/workflows"
WORK=$(mktemp -d)
SERVER_PID=''
trap cleanup EXIT

# 資格情報。curl の設定の中で特別な意味を持つ文字(" と \)と空白を入れておく
# shellcheck disable=SC2016
AUTH='user:p"a\s s$1'

FAILED=0
PASSED=0

cleanup() {
	[ -z "$SERVER_PID" ] || kill "$SERVER_PID" 2>/dev/null
	rm -rf "$WORK"
}

main() {
	start_server

	mode closed
	run check "$APP"
	expect TC-865-01 '資格情報なしで 401、資格情報つきで 200 なら 0' "$RC|$(grep -c '^::' "$WORK/out")" '0|0'

	mode closed
	run check "$APP/"
	expect TC-865-02 'APP_URL の末尾に / があっても同じ' "$RC" 0

	mode app-realm
	run check "$APP"
	expect TC-865-03 '401 をアプリが返したときは、落とさずに警告を出す' "$RC|$(grep -c '^::warning::.*アプリが返した' "$WORK/out")" '0|3'

	mode open
	run check "$APP"
	expect TC-865-04 '資格情報なしで 200 のアプリのページが返ったら 1(閉じていない)' "$RC|$(grep -c '^::error::資格情報なしで .* が 200 を返した' "$WORK/out")" '1|3'

	mode open-hello
	run check "$APP"
	expect TC-865-05 '1 つのパスだけ閉じていなくても 1' "$RC" 1

	mode bot
	run check "$APP"
	expect TC-865-06 '確認のページが 200 で返ったら 4(確かめられなかった)で、::error:: は出さない' "$RC|$(grep -c '^::error::' "$WORK/out")" '4|0'

	mode bot-and-open
	run check "$APP"
	expect TC-865-07 '確認のページが混ざっていても、閉じていないパスがあれば 1' "$RC" 1

	mode bot-with-auth
	run check "$APP"
	expect TC-865-08 '資格情報つきのときだけ確認のページが返っても、アプリが応えたとは数えない' "$RC" 4

	mode app-down
	run check "$APP"
	expect TC-865-09 '資格情報つきで 500 なら 1' "$RC" 1

	mode closed
	AUTH_GIVEN='user:wrong' run check "$APP"
	expect TC-865-10 '資格情報が違えば(資格情報つきで 401)1' "$RC" 1

	run check "http://127.0.0.1:$(unused_port)"
	expect TC-865-11 'つながらなければ 4' "$RC" 4

	AUTH_GIVEN='' run check "$APP"
	a=$RC
	run check
	b=$RC
	run other
	expect TC-865-12 '資格情報・URL・操作が無いか違うと 2' "$a|$b|$RC" '2|2|2'

	got=''
	for pair in '0 0' '0 4' '4 0' '4 4' '0 1' '1 0' '1 4' '4 1' '255 0' '0 2'; do
		# shellcheck disable=SC2086
		run verdict $pair
		got+="$RC"
	done
	expect TC-865-13 '片方で通り、もう片方が通ったか確かめられなかっただけのときだけ通す' "$got" '0001111111'

	# --- deploy-env.yml の手順をそのまま流す ---

	mode closed
	step
	expect TC-865-14 '手順: サーバーの上(標準入力で渡したスクリプト)と GitHub Actions の両方で確かめて 0' \
		"$RC|$(grep -c '^資格情報つきの /api/hello: 200' "$WORK/out")" '0|2'
	expect TC-865-15 '手順: 資格情報は、ssh・curl の引数にもログにも出ない' \
		"$(grep -cF 'p"a' "$WORK/out" "$WORK/argv" | paste -sd' ' -)" "$WORK/out:0 $WORK/argv:0"

	mode bot-first
	step
	expect TC-865-16 '手順: 片方だけ確認のページが返ったら、警告を出して 0' "$RC|$(grep -c '^::warning::サーバーの上からは確かめられなかった' "$WORK/out")" '0|1'

	mode bot
	step
	expect TC-865-17 '手順: 両方とも確認のページなら落とす' "$RC" 1

	mode open
	step
	expect TC-865-18 '手順: 閉じていなければ落とす' "$RC" 1

	mode closed
	touch "$WORK/ssh-fails"
	step
	rm -f "$WORK/ssh-fails"
	expect TC-865-19 '手順: サーバーにつながらない(ssh が 255)ときは落とす' "$RC" 1

	# --- 本番(閉じていない。#866) ---

	mode public
	run check-public "$APP/"
	expect TC-866-01 '本番: /up が 200 で、/api/hello がアプリの中身なら 0' "$RC|$(grep -c '^::' "$WORK/out")" '0|0'

	mode bot
	run check-public "$APP"
	expect TC-866-02 '本番: 確認のページが 200 で返ったら 4(確かめられなかった)' "$RC|$(grep -c '^::error::' "$WORK/out")" '4|0'

	mode public-other
	run check-public "$APP"
	expect TC-866-03 '本番: 200 でも、/api/hello の中身がアプリのものでなければ 1' \
		"$RC|$(grep -c '^::error::/api/hello は 200 だが' "$WORK/out")" '1|1'

	mode public-down
	run check-public "$APP"
	expect TC-866-04 '本番: アプリが 500 なら 1' "$RC" 1

	mode public-bot-and-down
	run check-public "$APP"
	expect TC-866-05 '本番: 確認のページが混ざっていても、500 のパスがあれば 1' "$RC" 1

	run check-public "http://127.0.0.1:$(unused_port)"
	a=$RC
	run check-public
	b=$RC
	run check-public ''
	expect TC-866-06 '本番: つながらなければ 4、URL が無いか空なら 2' "$a|$b|$RC" '4|2|2'

	# --- deploy.yml の手順をそのまま流す ---

	mode public
	step deploy.yml
	expect TC-866-07 '本番の手順: サーバーの上と GitHub Actions の両方で確かめて 0' \
		"$RC|$(grep -c '^/api/hello: 200' "$WORK/out")|$(grep -c '^ssh ' "$WORK/argv")" '0|2|1'

	mode public-bot-first
	step deploy.yml
	expect TC-866-08 '本番の手順: 片方だけ確認のページが返ったら、警告を出して 0' "$RC|$(grep -c '^::warning::サーバーの上からは確かめられなかった' "$WORK/out")" '0|1'

	mode bot
	step deploy.yml
	expect TC-866-09 '本番の手順: 両方とも確認のページなら落とす' "$RC" 1

	mode public-bot-first-then-down
	step deploy.yml
	expect TC-866-10 '本番の手順: 片方が確認のページで、もう片方でアプリが落ちていれば落とす' "$RC" 1

	mode public
	touch "$WORK/ssh-fails"
	step deploy.yml
	rm -f "$WORK/ssh-fails"
	expect TC-866-11 '本番の手順: サーバーにつながらない(ssh が 255)ときは落とす' "$RC" 1

	printf '\n%d passed, %d failed\n' "$PASSED" "$FAILED"
	[ "$FAILED" -eq 0 ]
}

mode() {
	echo "$1" >"$WORK/mode"
	: >"$WORK/count"
}

run() {
	RC=0
	BASIC_AUTH=${AUTH_GIVEN-$AUTH} PATH="$WORK/bin:$PATH" bash "$SCRIPT" "$@" >"$WORK/out" 2>&1 || RC=$?
}

# ワークフロー(省くと deploy-env.yml)の Smoke test の run を取り出して、Actions と同じ bash -e で流す
step() {
	# shellcheck disable=SC2016
	awk '/^      - name: Smoke test$/ { s = 1; next } s && /^      (- |#)/ { exit } s && r { sub(/^          /, ""); print } s && /^        run: \|$/ { r = 1 }' \
		"$WORKFLOWS/${1:-deploy-env.yml}" | sed 's/\${{ secrets\.[A-Z_]* }}/x/g' >"$WORK/step.sh"
	: >"$WORK/argv"
	RC=0
	(cd "$ROOT" && BASIC_AUTH=$AUTH APP_URL=$APP PATH="$WORK/bin:$PATH" bash -e "$WORK/step.sh") >"$WORK/out" 2>&1 || RC=$?
}

unused_port() {
	python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])'
}

start_server() {
	local i
	mkdir -p "$WORK/bin"
	# サーバーの上には、手元の環境変数は渡らない
	cat >"$WORK/bin/ssh" <<EOF
#!/usr/bin/env bash
printf '%s\n' "ssh \$*" >>"$WORK/argv"
[ ! -f "$WORK/ssh-fails" ] || exit 255
exec env -i HOME="\$HOME" PATH="$WORK/bin:/usr/local/bin:/usr/bin:/bin" bash -c "\${@: -1}"
EOF
	cat >"$WORK/bin/curl" <<EOF
#!/usr/bin/env bash
printf '%s\n' "curl \$*" >>"$WORK/argv"
exec $(command -v curl) --noproxy 127.0.0.1 "\$@"
EOF
	chmod +x "$WORK/bin/ssh" "$WORK/bin/curl"
	cat >"$WORK/server.py" <<'EOF'
import base64, http.server, sys

work, auth = sys.argv[1], sys.argv[2]
BOT = b"<!DOCTYPE html>\n<html><head>\n  <title>One moment, please...</title>\n</head><body>x</body></html>"
GOOD = "Basic " + base64.b64encode(auth.encode()).decode()

class Handler(http.server.BaseHTTPRequestHandler):
    def reply(self, status, body, realm=None):
        self.send_response(status)
        if realm:
            self.send_header("WWW-Authenticate", 'Basic realm="%s"' % realm)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        mode = open(work + "/mode").read().strip()
        with open(work + "/count", "a+") as f:
            f.write("x")
            f.seek(0)
            count = len(f.read())
        given = self.headers.get("Authorization")
        if mode.startswith("public"):
            return self.public(mode, count)
        if mode == "bot" or (mode == "bot-first" and count <= 5) or (mode == "bot-with-auth" and given) or (mode == "bot-and-open" and self.path == "/"):
            return self.reply(200, BOT)
        if mode in ("open", "bot-and-open") or (mode == "open-hello" and self.path == "/api/hello"):
            return self.reply(200, b"<title>cocktail</title>")
        if given != GOOD:
            return self.reply(401, b"", "cocktail-db app" if mode == "app-realm" else "dev")
        self.reply(500 if mode == "app-down" else 200, b"{}")

    # 閉じていない本番。deploy.yml の手順では、サーバーの上からの 2 回が先に来る
    def public(self, mode, count):
        if (mode.startswith("public-bot-first") and count <= 2) or (mode == "public-bot-and-down" and self.path == "/up"):
            return self.reply(200, BOT)
        if mode.endswith("down"):
            return self.reply(500, b"")
        if mode == "public-other" or self.path != "/api/hello":
            return self.reply(200, b"<title>cocktail</title>")
        self.reply(200, b'{"message":"Hello World from Laravel"}')

    def log_message(self, *args):
        pass

server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
print(server.server_address[1], flush=True)
server.serve_forever()
EOF
	mode closed
	python3 -I "$WORK/server.py" "$WORK" "$AUTH" >"$WORK/port" &
	SERVER_PID=$!
	for i in $(seq 50); do
		[ -s "$WORK/port" ] && break
		sleep 0.1
	done
	[ -s "$WORK/port" ] || { echo "HTTP サーバーが起きない($i 回待った)"; exit 1; }
	APP="http://127.0.0.1:$(cat "$WORK/port")"
}

expect() {
	local id=$1 what=$2 got=$3 want=$4
	if [ "$got" = "$want" ]; then
		echo "ok   $id $what"
		PASSED=$((PASSED + 1))
	else
		echo "FAIL $id $what"
		echo "  期待: $want"
		echo "  結果: $got"
		sed 's/^/  | /' "$WORK/out"
		FAILED=$((FAILED + 1))
	fi
}

main
