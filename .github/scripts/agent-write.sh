#!/usr/bin/env bash
# Actions の Claude Code の書き込み(コメント・レビューのスレッドへの返信と解決・本文の書き換え・コミット)を受け持つ(書き込むだけで、何も読まない)
#
# 使い方:
#   agent-write.sh comment <本文のファイル>                              … 対象の PR・issue にコメントし、その URL を出す
#   agent-write.sh reply <スレッドの ID(PRRT_…)> <返信の本文のファイル>   … 書いた返信の URL を出す
#   agent-write.sh resolve <スレッドの ID(PRRT_…)>                      … 「resolved <ID>」を出す
#   agent-write.sh body <本文のファイル>                                 … 対象の PR・issue の本文を書き換え、「updated #<番号>」を出す
#   agent-write.sh commit <コミットメッセージのファイル>                  … git add してあるものをコミットする
# 対象は、このスクリプトと同じディレクトリの agent-write.target(repo=<owner/repo>、pr=<番号> か issue=<番号>、workspace=<作業ディレクトリ> の行)で
# 受け取り、引数では受け取らない(動かす人に、別の PR・issue を選ばせない)
#
# 書くだけで読まないことが、このスクリプトの役目(#498)。そのため GraphQL の問い合わせはここに固定で書き、
# 返すものは書いたものの URL・ID だけにする(問い合わせを渡せると、返信と一緒にスレッドのほかのコメントを返させて読めてしまう)
#
# gh pr comment・git commit をじかに渡さないのは、後ろにオプションを足せて、作業ディレクトリの外のファイルを本文にできるため
# (--body-file・-F <ファイル>)。ここでは次の 2 つを確かめてから書く
# - 本文のファイルは、リンクをたどった先が作業ディレクトリの中(.git の中は除く)にある
# - 本文・コミットで足す行に、トークンや秘密鍵が入っていない。うっかり書いたものを止めるためで、形を変えて(符号化するなどして)書かれたものは
#   見つからない。トークンを読ませない役目は、ワークフローの側(allowed_bots・--allowedTools)にある
set -euo pipefail

USAGE="使い方: agent-write.sh comment <本文のファイル> | reply <スレッドの ID> <本文のファイル> | resolve <スレッドの ID> | body <本文のファイル> | commit <メッセージのファイル>"
MARK='<!-- ai-dev:agent -->'
HERE=$(cd "$(dirname "$0")" && pwd)

agent_write() {
  local cmd=${1:-} REPO PR ISSUE NUMBER ITEM BODY_SHA now written
  REPO=$(target repo)
  PR=$(target pr)
  ISSUE=$(target issue)
  WORKSPACE=$(target workspace)
  BODY_SHA=$(target body_sha)
  NUMBER=${PR:-$ISSUE}
  if [ -z "$REPO" ] || [ -z "$NUMBER" ] || [ -z "$WORKSPACE" ]; then
    echo "対象のリポジトリ・番号・作業ディレクトリが分からない(agent-write.target が無いか、行が足りない)" >&2
    return 2
  fi
  # 本文の読み書きの先。PR は pulls、issue は issues
  ITEM="repos/$REPO/issues/$NUMBER"
  [ -z "$PR" ] || ITEM="repos/$REPO/pulls/$PR"
  WORK=$(mktemp -d)
  trap 'rm -rf "$WORK"' EXIT
  case "$cmd" in
    comment)
      [ $# -eq 2 ] || usage
      body_file "$2"
      marked
      gh api "repos/$REPO/issues/$NUMBER/comments" -F body=@"$WORK/body" --jq .html_url
      ;;
    reply)
      [ $# -eq 3 ] && [ -n "$PR" ] || usage
      thread_id "$2"
      body_file "$3"
      same_pr "$2" "$REPO" "$PR"
      reply "$2"
      ;;
    resolve)
      [ $# -eq 2 ] && [ -n "$PR" ] || usage
      thread_id "$2"
      same_pr "$2" "$REPO" "$PR"
      gh api graphql -f id="$2" -f query='
        mutation($id: ID!) { resolveReviewThread(input: {threadId: $id}) { thread { id } } }' \
        --jq '"resolved \(.data.resolveReviewThread.thread.id)"'
      ;;
    body)
      [ $# -eq 2 ] || usage
      body_file "$2"
      # 実行の開始時の本文の sha256(agent-write.target の body_sha=)があれば、いまの本文と比べ、実行中に人が編集していたら書かない
      if [ -n "$BODY_SHA" ]; then
        [ -s "$(body_sha_state "$REPO" "$NUMBER")" ] && BODY_SHA=$(cat "$(body_sha_state "$REPO" "$NUMBER")")
        now=$(gh api "$ITEM" --jq '.body // ""' | sha256sum | cut -d' ' -f1)
        # いまの本文が書こうとしているものと同じなら、前に失敗と返った書き込みが届いていただけなので、止めない
        if [ "$now" != "$BODY_SHA" ] && [ "$now" != "$(jq -Rrs . "$WORK/body" | sha256sum | cut -d' ' -f1)" ] && [ "$now" != "$(sha256sum "$WORK/body" | cut -d' ' -f1)" ]; then
          echo "本文が実行中に編集されたので書かない(人の編集を消さないため)" >&2
          return 3
        fi
      fi
      # 同じ実行内で本文を続けて書けるよう、書いた後の本文の sha256 を次の比較の基準にする(その後の人の編集は引き続き見つける)。
      # 基準は PATCH の応答の本文から作る(PATCH と取り直しの間の人の編集を、基準に取り込まないため)。
      # agent-write.target は読み取り専用の置き場にあって書き換えられないので、基準は別のファイルに残す
      if [ -n "$BODY_SHA" ]; then
        # 書けなかったときに、空の応答から基準を作らない(次のやり直しが「人が編集した」と取り違えて止まる)
        written="$WORK/written"
        if ! gh api -X PATCH "$ITEM" -F body=@"$WORK/body" --jq '.body // ""' >"$written"; then
          echo "本文を書けなかった" >&2
          return 1
        fi
        sha256sum "$written" | cut -d' ' -f1 >"$(body_sha_state "$REPO" "$NUMBER")"
      else
        gh api -X PATCH "$ITEM" -F body=@"$WORK/body" --silent
      fi
      echo "updated #$NUMBER"
      ;;
    commit)
      [ $# -eq 2 ] && [ -n "$PR" ] || usage
      body_file "$2"
      commit
      ;;
    *) usage ;;
  esac
}

target() {
  sed -n "s/^$1=//p" "$HERE/agent-write.target" 2>/dev/null || true
}

# 本文を書いた後の sha256 を残すファイル(実行ごとの一時の置き場。PR・issue ごとに分ける)
body_sha_state() {
  echo "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/agent-write-body-sha-${1//\//_}-$2"
}

usage() {
  echo "$USAGE" >&2
  exit 2
}

# スレッドの ID は GraphQL の node ID(PRRT_…)だけを受け取る
thread_id() {
  if ! [[ $1 =~ ^PRRT_[A-Za-z0-9_-]+$ ]]; then
    echo "スレッドの ID は PRRT_ で始まる ID を渡す: $1" >&2
    exit 2
  fi
}

# スレッドが対象の PR のものかを確かめる(node ID はリポジトリをまたいで効くので、別の PR のスレッドを書かせない)。返すのは真偽だけ
same_pr() {
  local id=$1 repo=$2 pr=$3 got
  got=$(gh api graphql -f id="$id" -f query='
    query($id: ID!) { node(id: $id) { ... on PullRequestReviewThread { pullRequest { number repository { nameWithOwner } } } } }' \
    --jq '.data.node.pullRequest | "\(.repository.nameWithOwner)#\(.number)"' 2>/dev/null || true)
  if [ "$got" != "$repo#$pr" ]; then
    echo "そのスレッドは対象の PR のものではない" >&2
    exit 2
  fi
}

# 本文のファイルを確かめて、WORK/body に写す(確かめた後に差し替えられないよう、この後は写しだけを使う)
body_file() {
  local real root
  if ! [ -s "$1" ]; then
    echo "本文のファイルが無いか空です: $1" >&2
    exit 2
  fi
  root=$(realpath "$WORKSPACE")
  real=$(realpath "$1")
  if ! [ -f "$real" ] || [[ $real != "$root"/* ]] || [[ $real == "$root"/.git/* ]]; then
    echo "本文のファイルは、作業ディレクトリの中に置いたものだけを渡せる: $1" >&2
    exit 2
  fi
  cat "$real" >"$WORK/body"
  secret_values >"$WORK/secrets"
  if has_shape "$WORK/body" || has_secret "$WORK/body"; then
    echo "本文にトークンか秘密鍵とみられるものが入っているので書かない(見本の文字列なら、途中を … にして短くする)" >&2
    exit 2
  fi
}

# トークンと秘密鍵の形
SECRET_SHAPE='gh[oprsu]_[A-Za-z0-9_]{30,}|github_pat_[A-Za-z0-9_]{30,}|sk-ant-[A-Za-z0-9_-]{20,}|-----BEGIN [A-Z ]*PRIVATE KEY-----'

# この回が持っている秘密の値(1 行に 1 つ)。環境変数のうち名前が秘密らしいものと、git が push に使うトークン。
# 短い値は、ふつうの文にも現れるので除く
secret_values() {
  local name value
  {
    while IFS= read -r name; do
      value=${!name}
      # 改行のある値(秘密鍵など)は、行ごとに探す
      printf '%s\n' "$value"
    done < <(compgen -e | grep -E 'TOKEN|SECRET|PASSWORD|KEY')
    # https://x-access-token:<トークン>@github.com/… と、AUTHORIZATION: basic <base64>
    git -C "$WORKSPACE" config --get-regexp '^remote\..*url$' 2>/dev/null | sed -nE 's#^[^ ]+ https?://([^:@/]*:)?([^@/]+)@.*#\2#p' || true
    git -C "$WORKSPACE" config --get-regexp '^http\..*extraheader$' 2>/dev/null | awk '{ print $NF }' | while IFS= read -r value; do
      printf '%s\n' "$value"
      base64 -d <<<"$value" 2>/dev/null | sed 's/^[^:]*://' || true
      echo
    done || true
  } | awk 'length($0) >= 16' | sort -u
}

# 探せなかった(grep が 1 でも 0 でもない)ときは、入っているものとして扱う
has_secret() {
  [ -s "$WORK/secrets" ] || return 1
  found -Ff "$WORK/secrets" "$1"
}

has_shape() {
  found -Ee "$SECRET_SHAPE" "$1"
}

found() {
  local rc=0
  grep -aq "$@" || rc=$?
  [ "$rc" -ne 1 ]
}

# 先頭にエージェントの目印を付ける(付いていなければ足す)。人の書いたものと取り違えて、ワークフローが起きないようにするため。
# 目印の後は改行する(同じ行に続けると、GitHub が見出しや表として読まない)
marked() {
  sed -i '/[^[:space:]]/,$!d' "$WORK/body"
  [[ $(head -n 1 "$WORK/body") == "$MARK"* ]] || sed -i "1s/^/$MARK\\n/" "$WORK/body"
}

reply() {
  local id=$1
  marked
  gh api graphql -f id="$id" -f body="$(cat "$WORK/body")" -f query='
    mutation($id: ID!, $body: String!) {
      addPullRequestReviewThreadReply(input: {pullRequestReviewThreadId: $id, body: $body}) { comment { url } }
    }' --jq '.data.addPullRequestReviewThreadReply.comment.url'
}

# git add してあるものを、メッセージのファイルでコミットする。フックは動かさない(Claude Code が書き換えたファイルを、ここから動かさないため)
commit() {
  # 足す行だけを見る(トークンの書かれた行を消すコミットは止めない)
  git -C "$WORKSPACE" diff --cached --no-ext-diff --no-textconv --text >"$WORK/diff"
  grep -a '^+' "$WORK/diff" >"$WORK/added" || true
  if has_secret "$WORK/added"; then
    echo "コミットするものに、この回のトークンが入っているのでコミットしない" >&2
    exit 2
  fi
  # 取り込みのコミットには、相手のブランチにもうある見本の文字列も入るので、形では止めない
  if ! git -C "$WORKSPACE" rev-parse -q --verify MERGE_HEAD >/dev/null && has_shape "$WORK/added"; then
    echo "足した行に、トークンか秘密鍵とみられるものが入っているのでコミットしない(テストの見本なら、2 つの文字列をつなぐ形で書く)" >&2
    exit 2
  fi
  git -C "$WORKSPACE" -c core.hooksPath=/dev/null commit -F "$WORK/body"
}

agent_write "$@"
