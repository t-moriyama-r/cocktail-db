#!/usr/bin/env bash
#
# Claude Code を動かすワークフローすべてで、渡すツールが広がっていないことのテスト(TC-863-01〜)。GitHub には触らない。
# ワークフローごとの一覧と、そのまま比べる(ai-review-loop.yml の一覧は review-loop-tools.test.sh が確かめる)。
# 一覧を直すときに広い形を書いてしまわないよう、広い形の決まった書き方も別に探す。
#
# 使い方: .github/scripts/tests/claude-tools.test.sh

# ${{ … }} を文字のまま比べるので、シングルクォートの中で展開されないのは意図どおり
# shellcheck disable=SC2016

set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
WORKFLOWS="$HERE/../../workflows"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

FAILED=0
PASSED=0

# ワークフローと、その中で Claude Code を動かすところの数
RUNS='ai-claude-review.yml 1
ai-conflict-resolve.yml 1
ai-decision-loop.yml 1
ai-draft-sweep.yml 1
ai-review-loop.yml 2'

# どのワークフローでも止めるツール(この形のまま)。git remote・git config の読み取りは、許すツールに無くても Claude Code が通すので、止める側に書く。
# .git の中を名指しするコマンドは止まるが、作業ディレクトリを丸ごと探すものは止まらない。push のトークンを .git/config に置かないこと(allowed_bots)と合わせて守る
DENY='--disallowedTools "Read(./.git/**),Edit(./.git/**),Bash(git remote:*),Bash(git ls-remote:*),Bash(git config:*)"'

# 許すツール(この並びのまま。変えるときは、ここも同じ PR で直す。黙って広げさせないため)。
# ai-review-loop.yml の一覧は review-loop-tools.test.sh にある
tools_of() {
	case $1 in
	ai-claude-review.yml) echo 'Read(./**)
Glob(./**)
Grep(./**)
Edit(./.ai-review/**)
Bash(git diff origin/${{ steps.pr.outputs.base }}...HEAD)
Bash(git diff origin/${{ steps.pr.outputs.base }}...HEAD --stat)
Bash(git diff origin/${{ steps.pr.outputs.base }}...HEAD -- *)
Bash(git log origin/${{ steps.pr.outputs.base }}..HEAD)
Bash(git log origin/${{ steps.pr.outputs.base }}..HEAD -- *)
Bash(git log -p origin/${{ steps.pr.outputs.base }}..HEAD -- *)' ;;
	ai-conflict-resolve.yml) echo 'Read(./**)
Read(/${{ runner.temp }}/ai-context.json)
Edit(./**)
Glob(./**)
Grep(./**)
Bash(git merge --no-commit ${{ env.BASE }})
Bash(git merge --abort)
Bash(git diff)
Bash(git diff --stat)
Bash(git diff --name-only)
Bash(git diff --name-only --diff-filter=U)
Bash(git diff --check)
Bash(git diff --cached)
Bash(git diff --cached --stat)
Bash(git diff --cached --name-only)
Bash(git diff HEAD)
Bash(git diff -- *)
Bash(git diff --cached -- *)
Bash(git diff HEAD -- *)
Bash(git log ${{ env.BASE }}..HEAD -- *)
Bash(git log HEAD..${{ env.BASE }} -- *)
Bash(git log --oneline -30)
Bash(git log --oneline -30 -- *)
Bash(git log -p -5 -- *)
Bash(git show HEAD)
Bash(git show --stat HEAD)
Bash(git show HEAD -- *)
Bash(git status:*)
Bash(git ls-files)
Bash(git ls-files -- *)
Bash(git rev-parse HEAD)
Bash(git checkout --ours -- *)
Bash(git checkout --theirs -- *)
Bash(git add -- *)
Bash(git add --chmod=+x -- *)
Bash(git push origin HEAD:${{ matrix.pr.branch }})
Bash(gh pr diff ${{ env.PR }})
Bash(gh pr diff ${{ env.PR }} --name-only)
Bash(gh pr edit ${{ env.PR }} --add-label needs-human)
Bash(gh pr edit ${{ env.PR }} --add-label needs-local)
Bash(bash ${{ runner.temp }}/ai-dev/syntax-check.sh:*)
Bash(bash ${{ runner.temp }}/ai-dev/agent-write.sh:*)' ;;
	ai-decision-loop.yml) echo 'Read(./**)
Read(/${{ runner.temp }}/ai-context.json)
Edit(./.ai-decision/**)
Glob(./**)
Grep(./**)
Bash(gh issue edit ${{ env.ISSUE }} --remove-label needs-decision)
Bash(bash ${{ runner.temp }}/ai-dev/agent-write.sh:*)' ;;
	ai-draft-sweep.yml) echo 'Read(./**)
Read(/${{ runner.temp }}/ai-context.json)
Read(/${{ runner.temp }}/ci-failed-logs.md)
Edit(./**)
Glob(./**)
Grep(./**)
Bash(git status:*)
Bash(git diff)
Bash(git diff --stat)
Bash(git diff --name-only)
Bash(git diff --check)
Bash(git diff --cached)
Bash(git diff --cached --stat)
Bash(git diff --cached --name-only)
Bash(git diff HEAD)
Bash(git diff -- *)
Bash(git diff --cached -- *)
Bash(git diff HEAD -- *)
Bash(git log --oneline -30)
Bash(git log --oneline -30 -- *)
Bash(git log -p -5 -- *)
Bash(git show HEAD)
Bash(git show --stat HEAD)
Bash(git show HEAD -- *)
Bash(git add -- *)
Bash(git add --chmod=+x -- *)
Bash(git push)
Bash(git push origin HEAD)
Bash(gh pr diff ${{ env.PR }})
Bash(gh pr diff ${{ env.PR }} --name-only)
Bash(gh pr checks ${{ env.PR }})
Bash(gh pr ready ${{ env.PR }})
Bash(bash ${{ runner.temp }}/ai-dev/agent-write.sh:*)
Bash(gh pr edit ${{ env.PR }} --add-label needs-human)
Bash(gh pr edit ${{ env.PR }} --add-label needs-local)
Bash(gh pr edit ${{ env.PR }} --add-label needs-manual)
Bash(gh pr edit ${{ env.PR }} --remove-label ai-in-actions)' ;;
	esac
}

main() {
	expect TC-863-01 'Claude Code を動かすワークフローと、許すツールを書いたところの数が、一覧のとおり(増えたら下の確かめに入る)' \
		"$(for f in "$WORKFLOWS"/*.yml; do runs "$f"; done)" "$RUNS"

	local name file
	while read -r name _; do
		file="$WORKFLOWS/$name"
		expect TC-863-02 "$name: 引数を絞れていない形・決まった場所の外に書ける形・その場でコメントを読める形が無い" "$(entries "$file" | broad)" ''
		[ "$name" = ai-review-loop.yml ] ||
			expect TC-863-08 "$name: 許すツールが一覧のとおり(増えても減っても落ちる)" "$(entries "$file")" "$(tools_of "$name")"
		expect TC-863-03 "$name: --allowedTools のほかに、権限を変える書き方が無い" "$(other_grants "$file")" ''
		expect TC-868-16 "$name: Claude Code を動かすところのすべてで、止めるツールが決まった形のとおり" "$(grep -cxF -- "            $DENY" "$file")" "$(grep -c 'uses: anthropics/claude-code-action' "$file")"
		expect TC-868-22 "$name: Claude Code を動かすところのすべてに allowed_bots がある(action が push のトークンを .git/config に書かない)" \
			"$(grep -c '^          allowed_bots: .*github-actions\[bot\]$' "$file")" "$(grep -c 'uses: anthropics/claude-code-action' "$file")"
	done <<<"$RUNS"

	expect TC-863-04 '判断を写す・代わりにレビューする Claude Code が書けるのは、結果を置く場所の中だけ' \
		"$(for f in ai-decision-loop ai-claude-review; do entries "$WORKFLOWS/$f.yml" | grep -E '^(Edit|Write)'; done | paste -sd'|' -)" \
		'Edit(./.ai-decision/**)|Edit(./.ai-review/**)'
	expect TC-863-05 'コンフリクトの解消で動かせるスクリプトは、構文の確かめ(syntax-check.sh)と書き込み(agent-write.sh)だけ' \
		"$(entries "$WORKFLOWS/ai-conflict-resolve.yml" | grep -E '^Bash\((bash|sh|php|node) ')" \
		'Bash(bash ${{ runner.temp }}/ai-dev/syntax-check.sh:*)
Bash(bash ${{ runner.temp }}/ai-dev/agent-write.sh:*)'

	local shape
	shape=$(sed -n "s/^SECRET_SHAPE='\(.*\)|-----BEGIN.*'$/\1/p" "$HERE/../agent-write.sh")
	expect TC-868-23 'ai-claude-review.yml は、レビューを付ける前に、agent-write.sh が止めるのと同じ形のトークンを伏せる' \
		"$([ -n "$shape" ] && grep -cF "sed -i -E 's/$shape/" "$WORKFLOWS/ai-claude-review.yml")" 1

	# 確かめ方が空振りしていないこと(広げた形を足すと見つかること)
	local widened='Read
Grep
Glob
Edit
Write
Write(./**)
Edit(~/**)
Edit(../**)
Read(//**)
Read(~/**)
Read(./../**)
Read(/${{ runner.temp }}/**)
Grep(//tmp/**)
Bash
WebFetch
Bash(git:*)
Bash(git mv:*)
Bash(git grep:*)
Bash(git config:*)
Bash(git config --get remote.origin.url)
Bash(git diff:*)
Bash(git log:*)
Bash(git show:*)
Bash(git push:*)
Bash(git add:*)
Bash(git add *)
Bash(git rm:*)
Bash(git restore:*)
Bash(git commit:*)
Bash(git commit -m:*)
Bash(git merge:*)
Bash(git ls-files:*)
Bash(git rev-parse:*)
Bash(git checkout --ours:*)
Bash(git remote -v)
Bash(bash:*)
Bash(bash -n:*)
Bash(php -l:*)
Bash(node:*)
Bash(cat:*)
Bash(curl:*)
Bash(gh api:*)
Bash(gh pr:*)
Bash(gh pr view:*)
Bash(gh issue view:*)
Bash(gh run view:*)
Bash(gh pr merge:*)
Bash(gh pr comment ${{ env.PR }} --body:*)
Bash(gh pr comment ${{ env.PR }} --body-file:*)
Bash(gh issue edit ${{ env.ISSUE }} --body-file:*)'
	expect TC-863-06 '広い形を足すと、TC-863-02 の確かめで見つかる' "$(broad <<<"$widened")" "$widened"

	local bad missed=''
	while IFS= read -r bad; do
		sed "s#^            --max-turns .*#&\\n            $bad#" "$WORKFLOWS/ai-draft-sweep.yml" >"$WORK/widened.yml"
		[ -n "$(other_grants "$WORK/widened.yml")" ] || missed+="$bad "
	done <<'BAD'
--allowedTools Bash
--allowedTools "Bash"
--allowed-tools "Bash"
--permission-mode bypassPermissions
--dangerously-skip-permissions
--max-turns 5 --permission-mode acceptEdits
--disallowedTools "WebFetch"
BAD
	sed 's#^          claude_args: |#          settings: "{}"\n&#' "$WORKFLOWS/ai-draft-sweep.yml" >"$WORK/widened.yml"
	[ -n "$(other_grants "$WORK/widened.yml")" ] || missed+='settings '
	expect TC-863-07 '別の書き方で権限を足すと、TC-863-03 の確かめで見つかる' "$missed" ''

	echo "passed: $PASSED, failed: $FAILED"
	[ "$FAILED" -eq 0 ]
}

# Claude Code を動かすところがあれば「<ファイル> <数>」。許すツールの数と合わなければ、そうと分かる形で出す
runs() {
	local uses tools
	uses=$(grep -c 'uses: anthropics/claude-code-action' "$1")
	tools=$(grep -c -- '^            --allowedTools "[^"]*"$' "$1")
	[ "$uses" -eq 0 ] && [ "$tools" -eq 0 ] && return
	if [ "$uses" -eq "$tools" ]; then echo "$(basename "$1") $uses"; else echo "$(basename "$1") 動かす所 $uses・許すツール $tools"; fi
}

# 許すツールを 1 行に 1 つ出す
entries() { sed -n 's/^            --allowedTools "\([^"]*\)"$/\1/p' "$1" | tr ',' '\n'; }

# 渡してはいけない形を出す(1 行に 1 つ読む)。引数が自由だと、仕事に要らないことまでできるもの
broad() {
	awk '
		# 道具の名前だけ・ほかの道具
		/^(Read|Grep|Glob|Edit|Write|Bash|Web.*|Write\(.*)$/ { print; next }
		# 範囲は作業ディレクトリの中(./…)。読むのは $RUNNER_TEMP の名指ししたものも
		/^(Edit|Grep|Glob)\(/ { if ($0 !~ /^[A-Za-z]+\(\.\/[^)]*\)$/ || /\.\./) print; next }
		/^Read\(/ { if (($0 !~ /^Read\(\.\/[^)]*\)$/ && $0 !~ /^Read\(\/\$\{\{ runner\.temp \}\}\/[a-z][^)*]*(\/\*\*)?\)$/) || /\.\./) print; next }
		# 後ろを自由にしてよいのは、git status と、引数を確かめるスクリプトだけ
		/^Bash\(.*:\*\)$/ { if ($0 !~ /^Bash\((git status|bash \$\{\{ runner\.temp \}\}\/ai-dev\/(agent-write|syntax-check)\.sh):\*\)$/) print; next }
		# ほかは決まった形のまま。自由にするのは git の -- の後ろだけ
		/^Bash\(gh (pr (diff|checks|ready|edit)|issue edit) \$\{\{ env\.(PR|ISSUE) \}\}( [^*]*)?\)$/ { next }
		/^Bash\(git (diff|log|show|add|rm|restore|checkout --(ours|theirs)|ls-files|rev-parse|merge|push)( [^*]*)?( -- \*)?\)$/ { next }
		{ print }
	'
}

# Claude Code のアクションに渡すもののうち、知っている項目と、claude_args の決まった 4 つ(1 行に 1 つ)でないものを出す
other_grants() {
	awk -v deny="$DENY" '
		/uses: anthropics\/claude-code-action/ { on = 1; args = 0; next }
		on && (/^      - / || /^  [a-z]/) { on = 0 }
		!on || /^ *#/ || /^ *$/ { next }
		/^          [a-z_]+:/ {
			args = ($1 == "claude_args:")
			if ($1 !~ /^(claude_code_oauth_token|github_token|allowed_bots|additional_permissions|claude_args|prompt):$/) print
			if (args && $0 !~ /^          claude_args: \|$/) print
			if (args) tools = denied = 0
			next
		}
		!args { next }
		/^            --max-turns [0-9]+$/ { next }
		/^            --model \$\{\{ vars\.CLAUDE_LIGHT_MODEL \|\| .claude-[a-z0-9-]+. \}\}$/ { next }
		/^            --allowedTools "[^"]*"$/ && !tools { tools = 1; next }
		$0 == "            " deny && !denied { denied = 1; next }
		{ print }
	' "$1"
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
