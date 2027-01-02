#!/usr/bin/env bash
# ファイルの構文を、種類ごとの決まった方法で確かめる(中身は動かさない)
#
# 使い方: syntax-check.sh <ファイル>...
#   .sh … bash -n、.php … php -l、.js・.mjs・.cjs … node --check、.json … jq
#
# ai-conflict-resolve.yml の Claude Code が、コンフリクトを解消した後に使う。Claude Code に `bash -n` などをじかに渡すと、
# 後ろにオプションを足して(bash -n +n <ファイル>)中身を動かせてしまうので、ファイル名だけを受け取るこのスクリプトを渡す。
# 言語を足すときは、ここに足す(--allowedTools は変えなくてよい)。
#
# 終わりのコード: 0 … どれも正しい / 1 … 正しくない・確かめられなかったものがある / 2 … 引数の誤り
set -uo pipefail

[ $# -gt 0 ] || { echo '使い方: syntax-check.sh <ファイル>...' >&2; exit 2; }

ROOT=$(realpath "${GITHUB_WORKSPACE:-$PWD}")

check() {
  # 先頭の - をオプションと読ませないよう、相対パスには ./ を付ける
  local file=$1
  [[ $file == /* ]] || file="./$file"
  if [ ! -f "$file" ]; then echo "ファイルが無い: $1" >&2; return 1; fi
  # 誤りの知らせには中身の行が出るので、作業ディレクトリの外のファイル(外を指すリンクも)は見ない
  if [[ $(realpath "$file") != "$ROOT"/* ]]; then echo "作業ディレクトリの外のファイルは確かめない: $1" >&2; return 1; fi
  case "$file" in
    *.sh) bash -n "$file" ;;
    *.php) php -l "$file" ;;
    *.js | *.mjs | *.cjs) node --check "$file" ;;
    *.json)
      # 空のファイルと、混ぜそこねて 2 つ並んだものも誤りにする
      jq -es 'length == 1' "$file" >/dev/null 2>&1 || { echo "JSON として正しくない(コメント付きの JSON なら、ここでは確かめられないので Read で読んで確かめる): $1" >&2; return 1; }
      ;;
    *) echo "この種類の確かめ方は無い(Read で読んで確かめる): $1" >&2; return 1 ;;
  esac
}

failed=0
for file in "$@"; do
  if check "$file"; then echo "ok $file"; else echo "NG $file"; failed=1; fi
done
exit "$failed"
