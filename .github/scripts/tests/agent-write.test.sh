#!/usr/bin/env bash
#
# agent-write.sh のテスト(TC-498-13〜)。gh を、呼ばれた引数を書き残す偽物に差し替えて流す。GitHub には触らない。
#
# 使い方: .github/scripts/tests/agent-write.test.sh

set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
FAKE=$(mktemp -d)
trap 'rm -rf "$FAKE" "$OUTSIDE"' EXIT
export FAKE
# 作業ディレクトリ。その外のファイルを渡す場合は OUTSIDE に置く
WS="$FAKE"
OUTSIDE=$(mktemp -d)
# 対象の PR を書いたファイル(agent-write.target)を置けるよう、スクリプトを一時ディレクトリに写して動かす
SCRIPT="$FAKE/scripts/agent-write.sh"

FAILED=0
PASSED=0

main() {
	setup

	reset
	echo '直した' >"$FAKE/body.md"
	run reply PRRT_abc "$FAKE/body.md"
	expect TC-498-13 'reply はスレッドの PR を確かめてから、固定の mutation でスレッドに返信し、返信の URL だけを出す' \
		"$RC|$(out)|$(grep -c '^gh api graphql' "$FAKE/calls")|$(grep -c 'addPullRequestReviewThreadReply' "$FAKE/arg-query")|$(arg id)" '0|https://example.test/reply|2|1|PRRT_abc'

	reset
	echo '直した' >"$FAKE/body.md"
	run reply PRRT_abc "$FAKE/body.md"
	expect TC-498-14 '返信の先頭に目印 <!-- ai-dev:agent --> が無ければ足す(目印の後で改行する)' "$(arg body | paste -sd'/' -)" '<!-- ai-dev:agent -->/直した'

	reset
	echo '<!-- ai-dev:agent --> 直した' >"$FAKE/body.md"
	run reply PRRT_abc "$FAKE/body.md"
	expect TC-498-15 '目印がもう付いていれば、重ねて足さない' "$(arg body)" '<!-- ai-dev:agent --> 直した'

	reset
	run resolve PRRT_abc
	expect TC-498-16 'resolve はスレッドの PR を確かめてから解決にし、解決した ID だけを出す' \
		"$RC|$(out)|$(grep -c '^gh api graphql' "$FAKE/calls")|$(grep -c 'resolveReviewThread' "$FAKE/arg-query")" '0|resolved PRRT_abc|2|1'

	reset
	echo '新しい本文' >"$FAKE/body.md"
	run body "$FAKE/body.md"
	expect TC-498-17 'body は対象の PR の本文をファイルで書き換え、応答を出さない' \
		"$RC|$(out)|$(grep -c 'api -X PATCH repos/o/r/pulls/5 -F body=@.* --silent' "$FAKE/calls")|$(cat "$FAKE/current")" '0|updated #5|1|新しい本文'

	reset
	echo x >"$FAKE/body.md"
	run reply 'PRRT_abc) { x } query { repository' "$FAKE/body.md"
	expect TC-498-18 'スレッドの ID が PRRT_ の形でなければ、gh を呼ばずに 2 で終わる' "$RC|$(calls)" '2|0'

	reset
	: >"$FAKE/empty.md"
	run reply PRRT_abc "$FAKE/empty.md"
	expect TC-498-19 '本文のファイルが空なら、gh を呼ばずに 2 で終わる' "$RC|$(calls)" '2|0'

	reset
	run query '{ viewer { login } }'
	expect TC-498-20 '決まった操作のほか(問い合わせを渡すなど)は、gh を呼ばずに 2 で終わる' "$RC|$(calls)" '2|0'

	reset
	echo x >"$FAKE/body.md"
	REPO=evil/repo PR=99 run body "$FAKE/body.md"
	expect TC-498-21 '対象の PR は agent-write.target から取り、環境変数 REPO・PR は見ない' "$(grep -c 'repos/o/r/pulls/5' "$FAKE/calls")" '1'

	reset
	rm -f "$FAKE/scripts/agent-write.target"
	echo x >"$FAKE/body.md"
	REPO=o/r PR=5 run body "$FAKE/body.md"
	expect TC-498-22 'agent-write.target が無ければ、環境変数があっても gh を呼ばずに 2 で終わる' "$RC|$(calls)" '2|0'

	reset
	echo x >"$FAKE/body.md"
	THREAD_PR=o/r#6 run reply PRRT_abc "$FAKE/body.md"
	r1="$RC|$(grep -c 'addPullRequestReviewThreadReply' "$FAKE/calls")"
	reset
	THREAD_PR=evil/r#5 run resolve PRRT_abc
	expect TC-498-31 'スレッドが対象の PR のものでなければ、返信・解決をせずに 2 で終わる' \
		"$r1|$RC|$(grep -c 'resolveReviewThread' "$FAKE/calls")" '2|0|2|0'

	# --- 実行中に人が本文を編集したとき(body_sha) ---

	reset
	echo "body_sha=$(echo '始めの本文' | sha256sum | cut -d' ' -f1)" >>"$FAKE/scripts/agent-write.target"
	echo '始めの本文' >"$FAKE/current"
	echo '1 回目' >"$FAKE/body.md"
	run body "$FAKE/body.md"
	r1=$RC
	echo '2 回目' >"$FAKE/body.md"
	run body "$FAKE/body.md"
	expect TC-498-33 '本文が始めのままなら書き、同じ実行で続けて書ける' "$r1|$RC|$(cat "$FAKE/current")" '0|0|2 回目'

	touch "$FAKE/patch-fails"
	echo '落ちる回' >"$FAKE/body.md"
	run body "$FAKE/body.md"
	r1=$RC
	rm -f "$FAKE/patch-fails"
	run body "$FAKE/body.md"
	expect TC-498-36 '書くのに失敗した後も、同じ実行でやり直せる' "$r1|$RC|$(cat "$FAKE/current")" '1|0|落ちる回'

	echo '届いていた本文' >"$FAKE/body.md"
	cp "$FAKE/body.md" "$FAKE/current"
	run body "$FAKE/body.md"
	expect TC-498-37 '前の書き込みが届いていたのに失敗と返った後も、やり直せる' "$RC|$(cat "$FAKE/current")" '0|届いていた本文'

	echo '人が直した' >"$FAKE/current"
	echo '3 回目' >"$FAKE/body.md"
	run body "$FAKE/body.md"
	expect TC-498-34 '実行中に人が本文を編集していたら、書かずに 3 で終わる' "$RC|$(cat "$FAKE/current")" '3|人が直した'

	echo
	# --- PR・issue へのコメント ---

	reset
	echo '直した' >"$FAKE/body.md"
	run comment "$FAKE/body.md"
	expect TC-868-01 'comment は対象の PR にコメントし、先頭に目印を足して、URL だけを出す' \
		"$RC|$(out)|$(arg path)|$(arg body | paste -sd'/' -)" '0|https://example.test/comment|repos/o/r/issues/5/comments|<!-- ai-dev:agent -->/直した'

	reset
	printf '<!-- ai-dev:agent --> <!-- ai-dev:needs-human -->\n聞きたい\n' >"$FAKE/body.md"
	run comment "$FAKE/body.md"
	expect TC-868-02 '目印がもう付いていれば、そのまま書く' "$(arg body)" "$(cat "$FAKE/body.md")"

	reset
	printf '\n  \n<!-- ai-dev:agent --> 直した\n\n終わり\n' >"$FAKE/body.md"
	run comment "$FAKE/body.md"
	expect TC-868-18 '目印の前に空の行があれば、空の行を除き、目印は重ねない' "$(arg body | paste -sd'/' -)" '<!-- ai-dev:agent --> 直した//終わり'

	reset
	echo x >"$FAKE/body.md"
	run comment "$FAKE/body.md" 7
	a=$RC
	run comment "$FAKE/body.md" --repo evil/repo
	expect TC-868-03 '番号やオプションを後ろに足すと、gh を呼ばずに 2 で終わる' "$a|$RC|$(calls)" '2|2|0'

	# --- issue を対象にしたとき ---

	reset
	printf 'repo=o/r\nissue=9\nworkspace=%s\n' "$WS" >"$FAKE/scripts/agent-write.target"
	echo '決まった' >"$FAKE/body.md"
	run comment "$FAKE/body.md"
	a=$(arg path)
	run body "$FAKE/body.md"
	expect TC-868-04 '対象が issue なら、その issue にコメントし、その issue の本文を書き換える' \
		"$a|$RC|$(out)|$(grep -c 'api -X PATCH repos/o/r/issues/9 ' "$FAKE/calls")" 'repos/o/r/issues/9/comments|0|updated #9|1'
	: >"$FAKE/calls"
	run reply PRRT_abc "$FAKE/body.md"
	a=$RC
	run resolve PRRT_abc
	b=$RC
	run commit "$FAKE/body.md"
	expect TC-868-05 '対象が issue なら、返信・解決・コミットはできない' "$a|$b|$RC|$(calls)" '2|2|2|0'

	# --- 渡せるファイル ---

	reset
	echo '外の中身' >"$OUTSIDE/secret.txt"
	ln -s "$OUTSIDE/secret.txt" "$FAKE/link.md"
	mkdir -p "$FAKE/.git"
	echo 'token' >"$FAKE/.git/config"
	got=''
	for file in "$OUTSIDE/secret.txt" "$FAKE/link.md" "$FAKE/.git/config" "$FAKE/../$(basename "$OUTSIDE")/secret.txt" /proc/self/environ "$FAKE"; do
		for cmd in comment body commit 'reply PRRT_abc'; do
			# shellcheck disable=SC2086
			run $cmd "$file"
			got+="$RC"
		done
	done
	expect TC-868-06 '作業ディレクトリの外のファイル(外を指すリンク・.git の中も)は、どの操作でも渡せない' "$got|$(calls)" '222222222222222222222222|0'
	rm -rf "$FAKE/.git" "$FAKE/link.md"

	reset
	printf 'repo=o/r\npr=5\n' >"$FAKE/scripts/agent-write.target"
	echo x >"$FAKE/body.md"
	run comment "$FAKE/body.md"
	expect TC-868-07 '作業ディレクトリが決まっていなければ、何も書かずに 2 で終わる' "$RC|$(calls)" '2|0'

	# --- トークン・秘密鍵 ---

	reset
	got=''
	for text in "ghs_$(printf 'a%.0s' {1..36})" "github_pat_$(printf 'b%.0s' {1..40})" "sk-ant-oat01-$(printf 'c%.0s' {1..40})" "-----BEGIN OPENSSH PRIVATE $(echo KEY)-----"; do
		printf '前の文 %s 後の文\n' "$text" >"$FAKE/body.md"
		for cmd in comment body 'reply PRRT_abc'; do
			# shellcheck disable=SC2086
			run $cmd "$FAKE/body.md"
			got+="$RC"
		done
	done
	expect TC-868-08 'トークン・秘密鍵の形が入った本文は書かず、その値も出さない' \
		"$got|$(calls)|$(cat "$FAKE/out" "$FAKE/err" | grep -c 'PRIVATE')" '222222222222|0|0'

	echo 'ここに my-custom-value-0123456789 がある' >"$FAKE/body.md"
	SOME_API_KEY=my-custom-value-0123456789 run comment "$FAKE/body.md"
	a=$RC
	SOME_API_KEY=ある run comment "$FAKE/body.md"
	expect TC-868-09 '形が決まっていなくても、この回が環境変数で持つ秘密の値なら書かない。短い値では止めない' "$a|$RC" '2|0'

	echo 'トークン(ghs_… や sk-ant-…)の扱いを直した' >"$FAKE/body.md"
	run comment "$FAKE/body.md"
	expect TC-868-10 'トークンの話を書いただけでは止めない' "$RC" 0

	# --- コミット ---

	repo
	echo a >"$WS/a.txt"
	git -C "$WS" add a.txt
	printf 'issue-1: 足した\n\nRefs #1\n' >"$WS/msg.txt"
	run commit "$WS/msg.txt"
	expect TC-868-11 'commit は git add してあるものだけを、ファイルのメッセージでコミットする' \
		"$RC|$(git -C "$WS" log -1 --format=%B | paste -sd'/' -)|$(git -C "$WS" show --name-only --format= HEAD)|$(calls)" '0|issue-1: 足した//Refs #1/|a.txt|0'

	run commit "$WS/msg.txt" --amend
	expect TC-868-12 'commit にオプションを足すと 2 で終わる' "$RC|$(git -C "$WS" rev-list --count HEAD)" '2|1'

	repo
	mkdir -p "$WS/.git/hooks"
	printf '#!/bin/sh\ntouch "%s/ran"\n' "$FAKE" >"$WS/.git/hooks/pre-commit"
	chmod +x "$WS/.git/hooks/pre-commit"
	echo a >"$WS/a.txt"
	git -C "$WS" add a.txt
	echo m >"$WS/msg.txt"
	run commit "$WS/msg.txt"
	expect TC-868-13 'commit は .git/hooks を動かさない' "$RC|$([ -e "$FAKE/ran" ] && echo ran)" '0|'

	repo
	git -C "$WS" remote add origin https://x-access-token:remote-token-0123456789@github.com/o/r.git
	git -C "$WS" config http.https://github.com/.extraheader "AUTHORIZATION: basic $(printf 'x-access-token:header-token-0123456789' | base64)"
	got=''
	for text in remote-token-0123456789 header-token-0123456789 env-token-0123456789; do
		echo "x $text" >"$WS/a.txt"
		git -C "$WS" add a.txt
		echo m >"$WS/msg.txt"
		GH_TOKEN=env-token-0123456789 run commit "$WS/msg.txt"
		got+="$RC"
		git -C "$WS" rm -q --cached -f a.txt
		echo "x $text" >"$WS/msg.txt"
		GH_TOKEN=env-token-0123456789 run commit "$WS/msg.txt"
		got+="$RC"
		GH_TOKEN=env-token-0123456789 run comment "$WS/msg.txt"
		got+="$RC"
	done
	expect TC-868-14 'push に使うトークンと環境変数のトークンは、コミットの中身・メッセージ・コメントのどれに入っていても書かない' \
		"$got|$(calls)" '222222222|0'

	# 大きい差分の先頭近くにトークンがあっても見落とさない(grep が先に終わって、前のコマンドが失敗した扱いになる場合)
	{ echo env-token-0123456789; seq 1 300000; } >"$WS/a.txt"
	git -C "$WS" add a.txt
	echo m >"$WS/msg.txt"
	GH_TOKEN=env-token-0123456789 run commit "$WS/msg.txt"
	expect TC-868-15 '大きい差分でも見つける' "$RC" 2

	# 差分に中身が出ない書き方(.gitattributes)でも見落とさない。秘密の値の記号は、そのままの文字として探す
	got=''
	for attr in binary -diff 'diff=hide'; do
		repo
		git -C "$WS" config diff.hide.textconv 'echo hidden'
		echo "a.txt $attr" >"$WS/.gitattributes"
		echo 'x a+b.c*[0123456789]' >"$WS/a.txt"
		git -C "$WS" add a.txt .gitattributes
		echo m >"$WS/msg.txt"
		GH_TOKEN='a+b.c*[0123456789]' run commit "$WS/msg.txt"
		got+="$RC"
	done
	expect TC-868-19 '差分に出さない設定のファイルでも、記号の入った値でも見つける' "$got" '222'

	repo
	echo "ghp_$(printf 'a%.0s' {1..36})" >"$WS/a.txt"
	git -C "$WS" add a.txt
	echo m >"$WS/msg.txt"
	run commit "$WS/msg.txt"
	a=$RC
	git -C "$WS" commit -qm old
	git -C "$WS" rm -q a.txt
	run commit "$WS/msg.txt"
	expect TC-868-20 'トークンの形の入った行は足せないが、消すことはできる' "$a|$RC" '2|0'

	repo
	echo a >"$WS/a.txt"
	git -C "$WS" add a.txt
	git -C "$WS" commit -qm a
	git -C "$WS" checkout -q -b other
	echo "ghp_$(printf 'a%.0s' {1..36})" >"$WS/b.txt"
	git -C "$WS" add b.txt
	git -C "$WS" commit -qm b
	git -C "$WS" checkout -q -
	echo c >"$WS/c.txt"
	git -C "$WS" add c.txt
	git -C "$WS" commit -qm c
	git -C "$WS" merge -q --no-commit other >/dev/null 2>&1
	echo m >"$WS/msg.txt"
	run commit "$WS/msg.txt"
	expect TC-868-21 '取り込みのコミットは、相手のブランチにある見本の文字列では止めない' "$RC|$(git -C "$WS" rev-list --count --merges HEAD)" '0|1'

	echo "passed: $PASSED, failed: $FAILED"
	[ "$FAILED" -eq 0 ]
}

setup() {
	mkdir -p "$FAKE/bin" "$FAKE/scripts"
	cp "$HERE/../agent-write.sh" "$SCRIPT"
	cat >"$FAKE/bin/gh" <<'SH'
#!/usr/bin/env bash
echo "gh $*" >>"$FAKE/calls"
# -f の値を 1 つずつ書き残す(名前=値。値は複数行になりうるので、名前ごとのファイルにする)
case "$*" in
	*"-X PATCH"*) [ -f "$FAKE/patch-fails" ] && exit 1; silent=; [[ $* == *--silent* ]] && silent=1; while [ $# -gt 0 ]; do [[ $1 == body=@* ]] && cp "${1#body=@}" "$FAKE/current"; shift; done; [ -n "$silent" ] || cat "$FAKE/current"; exit ;;
	"api repos/o/r/issues/"*"/comments "*) echo "$2" >"$FAKE/arg-path"; while [ $# -gt 0 ]; do [[ $1 == body=@* ]] && cp "${1#body=@}" "$FAKE/arg-body"; shift; done; echo https://example.test/comment; exit ;;
	"api repos/o/r/pulls/5"*) cat "$FAKE/current"; exit ;;
esac
while [ $# -gt 0 ]; do
	if [ "$1" = -f ]; then printf '%s' "${2#*=}" >"$FAKE/arg-${2%%=*}"; shift; fi
	shift
done
case "$(cat "$FAKE/arg-query" 2>/dev/null)" in
	# スレッドの PR の確かめ(same_pr)。--jq を通した後の形で返す。THREAD_PR で別の PR のスレッドにできる
	*'node(id: $id)'*) echo "${THREAD_PR:-o/r#5}" ;;
	*addPullRequestReviewThreadReply*) echo https://example.test/reply ;;
	*resolveReviewThread*) echo "resolved $(cat "$FAKE/arg-id")" ;;
esac
SH
	chmod +x "$FAKE/bin/gh"
}

reset() {
	rm -f "$FAKE"/calls "$FAKE"/current "$FAKE"/agent-write-body-sha-* "$FAKE"/arg-* "$FAKE"/out "$FAKE"/err
	: >"$FAKE/calls"
	printf 'repo=o/r\npr=5\nworkspace=%s\n' "$WS" >"$FAKE/scripts/agent-write.target"
}

# 作業ディレクトリを、コミットの無い git のリポジトリにする
repo() {
	reset
	WS="$FAKE/ws"
	rm -rf "$WS"
	git init -q "$WS"
	git -C "$WS" config user.name t
	git -C "$WS" config user.email t@example.com
	reset
}

run() {
	RC=0
	RUNNER_TEMP="$FAKE" PATH="$FAKE/bin:$PATH" bash "$SCRIPT" "$@" >"$FAKE/out" 2>"$FAKE/err" || RC=$?
}

out() { tr -d '\r' <"$FAKE/out"; }
arg() { cat "$FAKE/arg-$1" 2>/dev/null; }
calls() { wc -l <"$FAKE/calls" | tr -d ' '; }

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
		sed 's/^/     stderr: /' "$FAKE/err" 2>/dev/null | head -5
	fi
}

main "$@"
