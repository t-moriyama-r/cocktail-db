#!/usr/bin/env bash
# デプロイの動作確認。dev・stg(#865)は、資格情報なしでは 401 で閉じていること、資格情報があればアプリが応えることを見る。
# 本番(#866)は閉じていないので、アプリが応えることだけを見る
#
# 使い方:
#   BASIC_AUTH=<ユーザー名>:<パスワード> deploy-smoke.sh check <APP_URL>   dev・stg
#   deploy-smoke.sh check-public <APP_URL>                                  本番
#   deploy-smoke.sh verdict <サーバーの上の check の終了コード> <GitHub Actions からの check の終了コード>
#
# check・check-public の終了コード: 0 = 通った / 1 = 閉じていない(check だけ)か、アプリが応えない / 2 = 使い方の誤り
#                     4 = 確かめられなかった(サーバー会社のボット確認のページが返った・つながらなかった)
# verdict の終了コード: 0 = 通してよい / 1 = 落とす
#
# サーバー会社は、接続元によって、アプリの代わりに確認のページ(題名が「One moment, please...」)を 200 で返す。「閉じていない」と
# 取り違えないよう分けて数え、サーバーの上と GitHub Actions の 2 か所から確かめて、少なくとも片方で通ったときだけ通す。
#
# サーバーの上では `bash -s` に標準入力で渡して流す。全部読み終えてから動かすため、処理は関数に入れて最後に main を呼ぶ。
# 資格情報は curl の引数に書かず(ほかのユーザーから見える)、標準入力の設定で渡す。返ってきた中身はログに出さない
set -euo pipefail

USAGE='使い方: BASIC_AUTH=<資格情報> deploy-smoke.sh check <APP_URL> | check-public <APP_URL> | verdict <サーバーの上の終了コード> <GitHub Actions の終了コード>'
CANNOT_CHECK=4
# /api/hello(HelloController)が返す中身。200 だけでは、アプリの代わりに何かのページが返っても分からない
HELLO='"message":"Hello World from Laravel"'

main() {
  case "${1:-}" in
    check)
      [ $# -eq 2 ] && [ -n "$2" ] && [ -n "${BASIC_AUTH:-}" ] || usage
      check "${2%/}"
      ;;
    check-public)
      [ $# -eq 2 ] && [ -n "$2" ] || usage
      check_public "${2%/}"
      ;;
    verdict)
      [ $# -eq 3 ] || usage
      verdict "$2" "$3"
      ;;
    *) usage ;;
  esac
}

usage() {
  echo "$USAGE" >&2
  exit 2
}

check() {
  local url=$1 path result=0 rc
  WORK=$(mktemp -d)
  trap 'rm -rf "$WORK"' EXIT

  for path in / /up /api/hello; do
    rc=0
    closed "$url" "$path" || rc=$?
    result=$(worse "$result" "$rc")
  done
  for path in /up /api/hello; do
    rc=0
    answers "$url" "$path" || rc=$?
    result=$(worse "$result" "$rc")
  done
  return "$result"
}

check_public() {
  local url=$1 path result=0 rc
  WORK=$(mktemp -d)
  trap 'rm -rf "$WORK"' EXIT

  for path in /up /api/hello; do
    rc=0
    public_answers "$url" "$path" || rc=$?
    result=$(worse "$result" "$rc")
  done
  return "$result"
}

# 「落ちている・閉じていない」(1)は、ほかのパスが「確かめられなかった」(4)でも消さない
worse() {
  if [ "$1" = 1 ] || [ "$2" = 1 ]; then echo 1
  elif [ "$1" = "$CANNOT_CHECK" ] || [ "$2" = "$CANNOT_CHECK" ]; then echo "$CANNOT_CHECK"
  else echo 0; fi
}

# 資格情報なしでは 401。サーバーの設定とアプリ(SiteBasicAuth)のどちらが返しても閉じている。
# サーバーの設定が返していなければ、閉じてはいるので落とさず、警告で知らせる(realm で見分ける)
closed() {
  local url=$1 path=$2 status
  status=$(fetch "$url$path" </dev/null) || { echo "資格情報なしの $path: つながらなかった"; return "$CANNOT_CHECK"; }
  if [ "$status" = 401 ]; then
    echo "資格情報なしの $path: 401(閉じている)"
    if grep -qi '^www-authenticate:.*cocktail-db app' "$WORK/headers"; then
      echo "::warning::$path の 401 は、サーバーの設定ではなくアプリが返した(README の「dev 環境・stg 環境」)"
    fi
    return 0
  fi
  if bot_page; then
    echo "資格情報なしの $path: サーバー会社の確認のページが返った($status)"
    return "$CANNOT_CHECK"
  fi
  echo "::error::資格情報なしで $path が $status を返した(401 のはず)"
  return 1
}

answers() {
  local url=$1 path=$2 status
  status=$(curl_auth | fetch "$url$path" -K -) || { echo "資格情報つきの $path: つながらなかった"; return "$CANNOT_CHECK"; }
  if bot_page; then
    echo "資格情報つきの $path: サーバー会社の確認のページが返った($status)"
    return "$CANNOT_CHECK"
  fi
  if [ "$status" = 200 ]; then
    echo "資格情報つきの $path: 200"
    return 0
  fi
  echo "::error::資格情報つきで $path が $status を返した(200 のはず)"
  return 1
}

public_answers() {
  local url=$1 path=$2 status
  status=$(fetch "$url$path" </dev/null) || { echo "$path: つながらなかった"; return "$CANNOT_CHECK"; }
  if bot_page; then
    echo "$path: サーバー会社の確認のページが返った($status)"
    return "$CANNOT_CHECK"
  fi
  if [ "$status" != 200 ]; then
    echo "::error::$path が $status を返した(200 のはず)"
    return 1
  fi
  if [ "$path" = /api/hello ] && ! grep -qF "$HELLO" "$WORK/body"; then
    echo "::error::$path は 200 だが、中身がアプリの応答ではない"
    return 1
  fi
  echo "$path: 200"
}

# 状態コードを出す。ヘッダーと中身は WORK に置く
fetch() {
  local url=$1
  shift
  : >"$WORK/headers"
  : >"$WORK/body"
  curl -s --max-time 30 -D "$WORK/headers" -o "$WORK/body" -w '%{http_code}' "$@" "$url"
}

# curl の設定の形にした資格情報。引用符の中では \ と " に \ を付ける
curl_auth() {
  local value=${BASIC_AUTH//\\/\\\\}
  printf 'user = "%s"\n' "${value//\"/\\\"}"
}

bot_page() {
  grep -qi '<title>[[:space:]]*One moment, please' "$WORK/body"
}

verdict() {
  local server=$1 runner=$2
  case "$server:$runner" in
    0:0) ;;
    0:4) echo '::warning::GitHub Actions からは確かめられなかった(サーバー会社の確認のページが返ったか、つながらなかった)。サーバーの上からの確かめは通っている' ;;
    4:0) echo '::warning::サーバーの上からは確かめられなかった。GitHub Actions からの確かめは通っている' ;;
    4:4) echo '::error::サーバーの上からも GitHub Actions からも確かめられなかった。アプリが動いているか(dev・stg では閉じているかも)が分からない'; return 1 ;;
    *) echo "::error::動作確認が通らなかった(サーバーの上: $server、GitHub Actions: $runner)"; return 1 ;;
  esac
}

main "$@"
