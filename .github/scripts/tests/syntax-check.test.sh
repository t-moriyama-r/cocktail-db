#!/usr/bin/env bash
#
# syntax-check.sh のテスト(TC-863-11〜20・24)。一時ディレクトリのファイルで流す。
#
# 使い方: .github/scripts/tests/syntax-check.test.sh

set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/../syntax-check.sh"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

FAILED=0
PASSED=0

main() {
	cd "$WORK" || return 1
	printf 'touch ran\n' >good.sh
	printf 'if true\n' >bad.sh
	printf '{"a": 1}\n' >good.json
	printf '{"a": \n' >bad.json
	printf 'a\n' >note.txt
	cp good.sh -- -c.sh

	run good.sh good.json
	expect TC-863-11 '正しいファイルは 0 で終わる' "$RC" 0
	run good.sh bad.sh good.json
	expect TC-863-12 '1 つでも正しくなければ 1 で終わり、残りも確かめる' "$RC|$(grep -c '^ok' out)|$(grep '^NG' out)" '1|2|NG bad.sh'
	run bad.json
	expect TC-863-13 'JSON の誤りも見つける' "$RC" 1
	: >empty.json
	printf '{"a":1}{"b":2}\n' >two.json
	run empty.json two.json
	expect TC-863-19 '空の JSON と、2 つ並んだ JSON も誤りにする' "$RC|$(grep -c '^NG' out)" '1|2'
	run note.txt
	expect TC-863-14 '確かめ方の無い種類は、正しいことにしない' "$RC" 1
	run +n good.sh
	expect TC-863-15 'bash のオプションを渡しても、ファイルの名前として扱う(中身を動かさない)' "$RC|$([ -e ran ] && echo ran)" '1|'
	run -c 'touch ran'
	expect TC-863-16 'コマンドを渡しても動かさない' "$RC|$([ -e ran ] && echo ran)" '1|'
	run -c.sh
	expect TC-863-17 '- で始まる名前のファイルも確かめる' "$RC|$([ -e ran ] && echo ran)" '0|'
	run
	expect TC-863-18 'ファイルが無ければ 2 で終わる' "$RC" 2

	printf '<?php touch("ran");\n' >good.php
	printf 'require("fs").writeFileSync("ran", "");\n' >good.js
	run good.php good.js
	expect TC-863-20 'PHP・JavaScript も、確かめるだけで中身を動かさない' "$RC|$([ -e ran ] && echo ran)" '0|'
	printf '<?php if (\n' >bad.php
	printf 'if (\n' >bad.js
	run bad.php bad.js
	expect TC-863-24 'PHP・JavaScript の誤りも見つける' "$RC|$(grep -c '^NG' out)" '1|2'

	mkdir -p inside
	printf 'if true\nSECRET_LINE )\n' >outside.sh
	ln -s ../outside.sh inside/link.sh
	ROOT_DIR="$WORK/inside" run outside.sh inside/link.sh "$WORK/inside/../outside.sh"
	expect TC-868-17 '作業ディレクトリの外のファイル(外を指すリンクも)は確かめず、中身も出さない' "$RC|$(grep -c '^NG' out)|$(grep -c SECRET_LINE out)" '1|3|0'

	echo "passed: $PASSED, failed: $FAILED"
	[ "$FAILED" -eq 0 ]
}

run() {
	RC=0
	GITHUB_WORKSPACE=${ROOT_DIR:-$WORK} bash "$SCRIPT" "$@" >out 2>err || RC=$?
}

expect() {
	local id=$1 name=$2 actual=$3 expected=$4
	if [ "$actual" = "$expected" ]; then
		PASSED=$((PASSED + 1))
		echo "ok   $id: $name"
	else
		FAILED=$((FAILED + 1))
		echo "FAIL $id: $name"
		echo "     expected: $expected"
		echo "     actual:   $actual"
	fi
}

main
