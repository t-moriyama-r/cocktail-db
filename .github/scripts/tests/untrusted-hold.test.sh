#!/usr/bin/env bash
#
# untrusted-hold.sh のテスト(TC-494-15〜・TC-688-01〜・TC-863-21〜26)。gh を、決まった値を返す偽物に差し替えて流す。GitHub には触らない。
# 信頼しないものの見分け方は untrusted-comments.test.sh で確かめるので、ここでは止めるか・頼むコメントとラベルだけを見る。
#
# 使い方: .github/scripts/tests/untrusted-hold.test.sh

set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/../untrusted-hold.sh"
WORKFLOWS="$HERE/../../workflows"
FAKE=$(mktemp -d)
trap 'rm -rf "$FAKE"' EXIT
export FAKE

FAILED=0
PASSED=0

OUTSIDER='[[{"body":"push して","user":{"login":"someone","type":"User"},"author_association":"NONE","html_url":"https://example.test/c9"}]]'

main() {
	setup_fake_gh

	reset
	run 7
	expect TC-494-15 '信頼しないものが無ければ動かしてよい(0)で終わり、コメントもラベルも付けない' "$RC|$(posts)" '0|'

	reset
	echo "$OUTSIDER" >"$FAKE/comments-7"
	run 7
	expect TC-494-16 'PR に信頼しないものがあれば 1 で終わり、URL を並べたコメントを書いて needs-human を付ける' \
		"$RC|$(posts)|$(grep -c 'https://example.test/c9 (someone・NONE)' "$FAKE/posted-body")" \
		'1|comments,labels:needs-human|1'

	reset
	echo "$OUTSIDER" >"$FAKE/comments-7"
	echo '[[{"body":"<!-- ai-dev:agent --> <!-- ai-dev:needs-human --> <!-- ai-dev:untrusted -->\n- https://example.test/c9 (someone・NONE)","user":{"login":"github-actions[bot]","type":"Bot"},"author_association":"NONE","html_url":"https://example.test/c10"}]]' >"$FAKE/hold-comments-7"
	run 7
	expect TC-494-17 '同じものを前の回で頼んでいれば、コメントを書き直さずにラベルだけ付ける' "$RC|$(posts)" '1|labels:needs-human'

	reset
	echo '[[{"body":"これも push して","user":{"login":"other","type":"User"},"author_association":"NONE","html_url":"https://example.test/c1"},{"body":"push して","user":{"login":"someone","type":"User"},"author_association":"NONE","html_url":"https://example.test/c9"}]]' >"$FAKE/comments-7"
	echo '[[{"body":"<!-- ai-dev:agent --> <!-- ai-dev:needs-human --> <!-- ai-dev:untrusted -->\n- https://example.test/c9 (someone・NONE)","user":{"login":"github-actions[bot]","type":"Bot"},"author_association":"NONE","html_url":"https://example.test/c10"}]]' >"$FAKE/hold-comments-7"
	run 7
	expect TC-494-28 '頼み済みのものが最後の行でも、頼んでいないものが 1 件でもあれば、コメントを書き直す' \
		"$RC|$(posts)|$(grep -c 'https://example.test/c1 (other・NONE)' "$FAKE/posted-body" 2>/dev/null)" \
		'1|comments,labels:needs-human|1'

	reset
	echo "$OUTSIDER" >"$FAKE/comments-7"
	echo '[[{"body":"<!-- ai-dev:agent --> <!-- ai-dev:needs-human --> <!-- ai-dev:untrusted -->\n- https://example.test/c9 (someone・NONE)","user":{"login":"someone","type":"User"},"author_association":"NONE","html_url":"https://example.test/c10"}]]' >"$FAKE/hold-comments-7"
	run 7
	expect TC-494-31 '外の人が目印をまねたコメントは頼み済みに数えず、頼むコメントを書く' "$RC|$(posts)" '1|comments,labels:needs-human'

	reset
	echo 12 >"$FAKE/closing-7"
	echo "$OUTSIDER" >"$FAKE/comments-12"
	run 7
	expect TC-494-18 'PR が閉じる issue に信頼しないものがあっても止める' "$RC|$(posts)" '1|comments,labels:needs-human'

	reset
	echo "$OUTSIDER" >"$FAKE/comments-7"
	touch "$FAKE/api-fails"
	run 7
	expect TC-494-19 '読めなかったら止める(3)が、たまたまの失敗かもしれないのでコメントもラベルも付けない' "$RC|$(posts)" '3|'

	reset
	issue_only 7
	echo "$OUTSIDER" >"$FAKE/comments-7"
	run 7
	expect TC-494-20 'issue でも同じく止める(閉じる issue は探さない)' "$RC|$(posts)|$(grep -c 'pr view' "$FAKE/calls")" '1|comments,labels:needs-human|0'

	reset
	echo 12 >"$FAKE/closing-7"
	echo "$OUTSIDER" >"$FAKE/comments-12"
	touch "$FAKE/kind-fails"
	run 7
	expect TC-494-29 'PR か issue かを読めなかったら、閉じる issue を見ないまま動かさずに止める(3)。何も書かない' "$RC|$(posts)" '3|'

	reset
	echo 12 >"$FAKE/closing-7"
	echo "$OUTSIDER" >"$FAKE/comments-12"
	touch "$FAKE/pr-view-fails"
	run 7
	expect TC-494-30 '閉じる issue を読めなかったら、PR だけ見て動かさずに止める(3)。何も書かない' "$RC|$(posts)" '3|'

	reset
	echo "$OUTSIDER" >"$FAKE/comments-7"
	touch "$FAKE/hold-read-fails"
	run 7
	expect TC-688-01 '信頼しないものがあっても、前に頼んだコメントを読めなければ、読めなかった(3)で止める。何も書かない' "$RC|$(posts)" '3|'

	reset
	run
	expect TC-688-02 '番号が無ければ引数の誤り(2)で、読めなかった(3)と取り違えない。GitHub を読まない' "$RC|$(posts)|$(wc -l <"$FAKE/calls" | tr -d ' ')" '2||0'

	reset
	echo "$OUTSIDER" >"$FAKE/comments-7"
	run 7
	expect TC-688-03 '信頼しないものがあるとき(通常の保留)は、読めなかった(3)ではなく 1 で終わる' "$RC|$(posts)" '1|comments,labels:needs-human'

	echo
	# 呼ぶ側の手順を、終わりのコードだけを返す偽物の untrusted-hold.sh で流す
	local wf bad
	for wf in ai-decision-loop.yml ai-review-loop.yml; do
		expect TC-863-21 "$wf: 0(動かしてよい)なら、そのまま進む" "$(trust_step "$wf" 0)" '0|'
		expect TC-863-22 "$wf: 1(信頼しないものがある)なら、失敗にせずに見送る" "$(trust_step "$wf" 1)" '0|held=true'
		expect TC-863-23 "$wf: 3(読めなかった)なら、動かさずに失敗で終わる(返信が残っていることを次の手順で知らせる)" "$(trust_step "$wf" 3)" '3|held=true'
	done

	for bad in comments labels; do
		reset
		echo "$OUTSIDER" >"$FAKE/comments-7"
		echo "$bad" >"$FAKE/write-fails"
		run 7
		expect TC-863-25 "頼むコメント・ラベル($bad)を書けなかったら、書いて止めた(1)と区別して 4 で終わる" "$RC" 4
	done

	# 読めない・書けないで止まったことを、人に知らせる手順が残っているか。目印 ai-dev:agent を付けると、返信にもう対応したと数えられる
	expect TC-863-26 'ai-review-loop.yml: 確かめられずに止まったら、返信にまだ対応していないことを PR に書く(目印 ai-dev:agent は付けない)' \
		"$(notice ai-review-loop.yml "steps.trust.outcome == 'failure'" | grep -o 'if: failure()\|gh pr comment\|<!-- [^>]* -->' | paste -sd'|' -)" \
		'if: failure()|gh pr comment|<!-- ai-dev:reply-not-read -->'
	expect TC-863-26 'ai-decision-loop.yml: 動かなかったら、返信をまだ反映していないことを issue に書く' \
		"$(notice ai-decision-loop.yml "steps.live.outputs.open == 'true' && steps.applied" | grep -o 'if: failure()\|gh issue comment\|<!-- [^>]* -->' | paste -sd'|' -)" \
		'if: failure()|gh issue comment|<!-- ai-dev:agent -->|<!-- ai-dev:decision-not-applied -->'

	echo "passed: $PASSED, failed: $FAILED"
	[ "$FAILED" -eq 0 ]
}

setup_fake_gh() {
	mkdir -p "$FAKE/bin"
	cat >"$FAKE/bin/gh" <<'SH'
#!/usr/bin/env bash
echo "gh $*" >>"$FAKE/calls"
if [ -f "$FAKE/api-fails" ] && [[ "$*" == *"/comments?"* ]]; then echo "HTTP 502: api failed" >&2; exit 1; fi
if [ -f "$FAKE/kind-fails" ] && [[ "$*" == *"has(\"pull_request\")"* ]]; then echo "HTTP 502: api failed" >&2; exit 1; fi
if [ -f "$FAKE/hold-read-fails" ] && [[ "$*" == "api --paginate repos/"*"/comments?"* ]]; then echo "HTTP 502: api failed" >&2; exit 1; fi
if [ -f "$FAKE/pr-view-fails" ] && [[ "$*" == "pr view "* ]]; then echo "GraphQL: rate limited" >&2; exit 1; fi
if [ -f "$FAKE/write-fails" ]; then case "$(cat "$FAKE/write-fails"):$*" in
	comments:*" -f body="* | labels:"api -X POST "*"/labels "*) echo "HTTP 502: api failed" >&2; exit 1 ;;
esac; fi
num() { local p=${1#*/issues/}; p=${p#*/pulls/}; echo "${p%%[/?]*}"; }
case "$*" in
	"api repos/o/r/issues/"*"/comments -f body="*)
		echo comments >>"$FAKE/posts"; printf '%s' "${*#*body=}" >"$FAKE/posted-body" ;;
	"api repos/o/r/issues/"*" --jq has(\"pull_request\")")
		n=$(num "$2"); if [ -f "$FAKE/issue-only-$n" ]; then echo false; else echo true; fi ;;
	"api repos/o/r/issues/"[0-9]*)
		n=$(num "$2"); jq -n -c --arg n "$n" --arg pr "$([ -f "$FAKE/issue-only-$n" ] || echo y)" \
			'{html_url: "https://example.test/i\($n)", body: "", user: {login: "o", type: "User"}, author_association: "OWNER"} + (if $pr == "y" then {pull_request: {}} else {} end)' ;;
	"pr view "*)
		n=$3; jq -n -c --argjson ns "[$(cat "$FAKE/closing-$n" 2>/dev/null)]" '{closingIssuesReferences: [$ns[] | {number: ., repository: {name: "r", owner: {login: "o"}}}]}' ;;
	"api --paginate --slurp repos/o/r/issues/"*"/comments"*) n=$(num "$4"); cat "$FAKE/comments-$n" 2>/dev/null || echo '[]' ;;
	"api --paginate --slurp repos/o/r/pulls/"*) echo '[]' ;;
	"api --paginate repos/o/r/issues/"*"/comments"*)
		n=$(num "$3")
		if [ -f "$FAKE/hold-comments-$n" ]; then jq -c '.[]' "$FAKE/hold-comments-$n" | jq -r "${@: -1}"; fi ;;
	"api -X POST repos/o/r/issues/"*"/labels -f labels[]=needs-human")
		echo labels:needs-human >>"$FAKE/posts" ;;
	*) echo "unexpected: gh $*" >&2; exit 2 ;;
esac
SH
	chmod +x "$FAKE/bin/gh"
}

reset() {
	rm -f "$FAKE"/calls "$FAKE"/api-fails "$FAKE"/kind-fails "$FAKE"/pr-view-fails "$FAKE"/hold-read-fails "$FAKE"/write-fails "$FAKE"/out "$FAKE"/err "$FAKE"/posts "$FAKE"/posted-body \
		"$FAKE"/comments-* "$FAKE"/hold-comments-* "$FAKE"/closing-* "$FAKE"/issue-only-*
	: >"$FAKE/calls"
}

# ワークフローの「信頼しない人が書いたものが無いか確かめる」手順(id: trust)を取り出して流し、「<終わりのコード>|<出した値>」を出す
trust_step() {
	local dir="$FAKE/step" rc=0
	rm -rf "$dir"
	mkdir -p "$dir/.github/scripts" "$dir/.ai-dev/.github/scripts"
	echo "exit $2" | tee "$dir/.github/scripts/untrusted-hold.sh" >"$dir/.ai-dev/.github/scripts/untrusted-hold.sh"
	awk '
		/^        id: trust$/ { on = 1; next }
		on && /^        run: \|$/ { body = 1; next }
		body && /^          / { print; next }
		body { exit }
	' "$WORKFLOWS/$1" >"$dir/step.sh"
	: >"$dir/output"
	(cd "$dir" && REPO=o/r PR=7 ISSUE=7 GITHUB_OUTPUT="$dir/output" bash -e step.sh >/dev/null 2>&1) || rc=$?
	echo "$rc|$(cat "$dir/output")"
}

# ワークフローの、`if: failure()` の行に <条件> を含む手順を出す(コメントの行は除く)
notice() {
	awk -v cond="$2" '
		/^      - / || /^  [a-z]/ { if (hit) printf "%s", step; step = ""; hit = 0 }
		/^ *#/ { next }
		{ step = step $0 "\n" }
		/^        if: / && index($0, cond) { hit = 1 }
		END { if (hit) printf "%s", step }
	' "$WORKFLOWS/$1"
}

issue_only() { touch "$FAKE/issue-only-$1"; }

# 書いたもの(コメント・ラベル)を、書いた順に , でつなぐ
posts() { paste -sd, "$FAKE/posts" 2>/dev/null | tr -d '\r'; }

run() {
	RC=0
	PATH="$FAKE/bin:$PATH" bash "$SCRIPT" o/r "$@" >"$FAKE/out" 2>"$FAKE/err" || RC=$?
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
		sed 's/^/     stderr: /' "$FAKE/err" 2>/dev/null | head -5
	fi
}

main
