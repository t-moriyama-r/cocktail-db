# 証跡を頼むコメントの形

証跡(CLAUDE.md の「ブランチ・コミット・PR」の 5)を撮れない環境のエージェントが、撮影を頼むコメント(先頭が `<!-- ai-dev:agent --> <!-- ai-dev:needs-local kind=evidence -->`)に、何を撮るかを機械が読める形で書く決まり(#599)。

撮る側(Actions の `evidence-capture.yml` と、撮れなかったものを拾う手元の見回り。#487)が、コメントの文章を読み解かなくても、同じ画面・同じリクエストを同じデータで撮れるようにするため。撮り方と置き方は下の「Actions で撮る」。

- 頼むコメントには、` ```evidence ` のコードブロックを **1 つだけ** 置き、中身を YAML で書く。撮るものが複数あるときは、1 つのブロックの `items` に並べる
- ブロックの外には、今までどおり人が読む説明(引き継いでしたこと・何を見てほしいか)を書く。ブロックには撮るものだけを書く
- 書いたら、`bash .github/scripts/evidence-request.sh <本文のファイル>` で確かめてから投稿する。必須の項目が足りないと、足りないところを出して 1 で終わる。通れば、既定の値を埋めた中身を JSON で出す
- `evidence-request.sh` は YAML を Ruby の標準の Psych で読むので、`ruby` が要る(GitHub のランナーには入っている)。テストは `.github/scripts/tests/evidence-request.test.sh` で、この文書の例も取り出して流す(例を変えたら、テストも通ることを確かめる)

## Actions で撮る

頼むコメントを書いて `needs-local` を付けると、`evidence-capture.yml` が撮って PR 本文に貼る(#600・#601)。

```mermaid
flowchart LR
  A[頼むコメント<br>needs-local] --> B[gate<br>撮ってよいか]
  B -->|よい| C[修正前後を<br>起こして撮る]
  B -->|だめ| X[撮らない]
  C -->|撮れた| D[evidence<br>ブランチに置く]
  D --> E[本文に貼り<br>ラベルを外す]
  C -->|撮れない| F[コメントして<br>手元に残す]
```

- **起こし方**: PR に `needs-local` が付いたとき(`pull_request` の `labeled`。コンフリクトしている PR では `pull_request` の回が作られないので起きない)と、PR の番号での `workflow_dispatch`。`GITHUB_TOKEN` で付けたラベルではワークフローが起きないので、Actions の中から頼んだときは `workflow_dispatch` で起こす。`ai-review-loop.yml`・`ai-draft-sweep.yml` では、Claude Code を動かさない後ろのジョブ(`actions: write` を持つのはこのジョブだけ。RC-02)が、この回に `needs-local` が付き、いちばん新しい頼むコメントが `kind=evidence` の PR で起こす(`evidence-kick.sh`。決め方はラベルで起きた回と同じ `evidence-target.sh --labeled`。#686)
- **撮らない PR**(`evidence-target.sh`): 開いていない PR・フォークからの PR・昇格の PR(`staging`・`release` 向け)。ラベルで起きた回は、いまも `needs-local` が付いていて、信頼する人・bot のいちばん新しい手元に頼むコメント(`<!-- ai-dev:needs-local kind=… -->`)が `kind=evidence` のときだけ撮る(`push`・`other` の頼みでは撮らない)
- **信頼しない人の書き込み**: 撮る前に `untrusted-hold.sh` で、PR と閉じる issue に、オーナー・コラボレーター・決まった bot 以外の人が書いたものが無いかを見る。あれば撮らず、URL を並べたコメントと `needs-human` を付ける(CLAUDE.md の手順 8。撮る側はブロックの `run` をシェルで流すため)。確かめるための読み取り(PR・閉じる issue・コメント)に失敗したとき(`untrusted-hold.sh` の終わりのコード 3)も撮らず、下の「撮れなかったとき」と同じく、`needs-local` を残して読めなかったことをコメントする(#688)
- **撮るもの**: 信頼する人が書いたいちばん新しい頼むコメント(`evidence-pick.sh`)のブロック。修正前(PR の向き先のブランチの今の先頭か `before`)と修正後(PR の head か `after`)を `APP_DEBUG=false` で起こして撮る。データは項目ごとに入れ、`steps` のある画面は撮る回ごとに入れ直す(下の `kind: screen`)。画面は、撮る前に修正後の画面の HTTP の状態を見て、5xx なら撮らない
- **置き場所**: 証跡だけの孤立したブランチ `evidence`(保護しない)の `pr-<番号>/<修正後の短い SHA>/`。ファイルの名前は `<連番 2 桁>-<kind>[-<幅>]-<before|after|compare>.<png|mp4|gif>` と `manifest.json`。同じ SHA で撮り直すと、そのディレクトリを入れ替える。撮った画面・応答・コマンドの結果にランナーのパス・ホスト名が出ていたら、置かずに落ちる(`evidence-leak-check.sh`・`evidence-publish.sh`)
- **貼り方**(`evidence-report.sh`): 本文の「## 証跡」の見出しのすぐ下に、`<!-- ai-dev:evidence-capture start -->` 〜 `<!-- ai-dev:evidence-capture end -->` の塊を入れる(撮り直したら塊を入れ替える。見出しが無ければ末尾に足す)。塊には、項目ごとの比較画像(`raw.githubusercontent.com` の `evidence` ブランチの URL の `<img>`)・修正前後の静止画・mp4 へのリンク・GIF・撮った幅(`<数字>px`)を書く(`evidence-gate.sh` が数える形)。貼ったら `needs-local` を外し、先頭が `<!-- ai-dev:agent --> <!-- ai-dev:local-done kind=evidence -->` のコメントに、撮った回と `evidence-gate.sh` の結果を書く
- **撮れなかったとき**(信頼の確認で読めなかった・指定が無い・形の誤り・アプリの起動やデータの投入の失敗・修正後の画面がエラー・置けなかった): `needs-local` を残し(外されていれば付け直し)、先頭が `<!-- ai-dev:agent --> <!-- ai-dev:needs-local kind=evidence -->` のコメントに、どこで止まったかと撮った回の URL を書く。手元の見回りがそれを拾って撮る
- 見た目の案を人に選んでもらう PR の撮影(案ごとに手元で一時的に書き換えて撮るもの)は、今までどおり手元で撮る(#487 の対象外)

## 形

先頭の項目:

| 項目 | 必須 | 中身 |
|---|---|---|
| `version` | ○ | `1`(形を変えるときに上げる) |
| `before` | | 修正前に撮るコミットの SHA(16 進 7〜40 桁)。省くと、手元に 1 つだけ置く共有の `develop` の環境(CLAUDE.md の「ブランチ・コミット・PR」の 5。#604)。ほかの PR の上に積んだ PR など、`develop` 以外と比べるときだけ書く |
| `after` | | 修正後に撮るコミットの SHA。省くと PR の head。見た目の案を選ぶ PR で「決める前」と「最終」を比べるときは、両方書く |
| `items` | ○ | 撮るものを 1 つ以上並べる(下) |

`items` の 1 つずつ(どの種類でも共通):

| 項目 | 必須 | 中身 |
|---|---|---|
| `kind` | ○ | `screen`(画面)・`api`(API の応答)・`command`(コマンドの結果)のどれか |
| `cases` | ○ | この証跡で確かめるテストケースの ID の配列(`[TC-599-01]`。PR 本文の表の ID) |
| `note` | | 撮る人への補足(何を見ればよいか) |
| `data` | | 入れるデータ。`seed: <シーダーのクラス名>`。省くと `E2eSeeder`(E2E と同じデータ) |

### `kind: screen`(画面)

| 項目 | 必須 | 中身 |
|---|---|---|
| `path` | ○ | 開く画面のパス(`/` で始める。クエリを含めてよい)。ホスト・スキームは書かない(撮る側が起こしたアプリに付ける) |
| `widths` | | 静止画を撮る幅の配列。省くと `[375, 768, 1024, 1440]`(`docs/design/style.md` の「証跡を撮る幅」)。書くときは、xs と lg に入る幅を必ず入れる。`.css` を変えず `.tsx` だけを変えた PR は `[375, 1440]` と書いて 2 幅にする。`.css` を変えた PR は sm・md も入れる(境目の 599/600px・959/960px を足すときも書く。#604) |
| `video` | | 動画を撮る幅の配列。`widths` の中から選び、xs と lg の幅を 1 つ以上入れる。省くと `widths` のいちばん狭い幅と広い幅 |
| `steps` | | 開いた後にする操作の配列(下)。省くと開いたところを撮る |
| `login` | | 開く前にログインする人。書けるのは `admin`(`E2eSeeder` の管理者 `e2e-admin@example.com`)だけ。管理画面(`/admin` 以下)はログインしていないとログインの画面へ移るので、管理画面を撮るときに書く(#768)。省くとログインしない |

`login: admin` の画面は、撮る回(修正前・修正後・幅ごと・動画)ごとに、その側の checkout で `php artisan admin:login-link e2e-admin@example.com` を流して、1 回だけ使えるログインの URL を出す(`APP_URL` はその側のアプリ。URL の署名にホストが入るため)。URL にはトークンが入るので、`evidence-shoot.js` は capture.js の設定ファイルに書かず環境変数で渡し、撮った画面の文字(`texts/`)に出ていたら置かずに落ち、エラーの文(ジョブのログ)では伏せる。`data.seed` を変えるときは、そのシーダーも `e2e-admin@example.com` の管理者を作るものにする(いなければ URL を出せずに落ちる)。

データ(`data.seed`)は、項目の先頭で修正前・修正後の DB に入れる。`steps` のある画面は、そのうえで、撮る回(修正前・修正後 × 幅ごと・動画)ごとに、撮る前にその側の DB を入れ直す(その側の 1 回目は先頭で入れたまま撮る。#802)。前の回で保存した行は次の回に残らないので、`steps` に、同じ値で保存して「保存しました」を待つ手順(管理画面の新規など)を書いてよい。入れ直しは 1 回あたり数秒(`E2eSeeder` で 2〜4 秒)で、2 幅・動画 2 幅なら 1 項目で 6 回増える。`steps` の無い画面は DB を変えないので入れ直さない。

`steps` の 1 つずつは「操作: 値」を 1 つだけ書く。何に対して(`click` などの値・`target`)は Playwright のロケーター(`role=button[name="検索"]`・`text=ジン` など)で書く。

| 操作 | 値 |
|---|---|
| `goto` | 移るパス(`/` で始める) |
| `click` | 押すもの |
| `fill` | `target`(入れる欄)と `value`(入れる文字) |
| `select` | `target`(選ぶ欄)と `value`(選ぶ値) |
| `press` | 押すキー(`Enter` など) |
| `hover` | 指を載せるもの |
| `wait_for` | 出るまで待つもの |
| `scroll_to` | 見えるところまで動かすもの |

### `kind: api`(API の応答)

修正前と修正後に同じリクエストを送り、応答を `curl -si` で撮る(新しい API なら修正前は 404)。

| 項目 | 必須 | 中身 |
|---|---|---|
| `request.method` | ○ | `GET`・`POST`・`PUT`・`PATCH`・`DELETE` |
| `request.path` | ○ | `/api/` で始まるパス(クエリを含めてよい)。ホストは書かない |
| `request.headers` | | 送るヘッダー(「名前: 値」)。`Authorization`・`Cookie` など秘密の入るものは書けない |
| `request.body` | | 送る本文(対応表なら JSON にして送る)。`GET`・`DELETE` には書かない |

### `kind: command`(コマンドの結果)

API にも出ない変更(マイグレーション・モデル・サービスの中だけ)の、`SHOW CREATE TABLE`・`php artisan tinker`・テストの実行結果を撮る。

| 項目 | 必須 | 中身 |
|---|---|---|
| `run` | ○ | 流すコマンド |
| `workdir` | | 流すディレクトリ(リポジトリの中の相対パス。`/` で始めない・`..` を使わない)。省くとリポジトリの直下 |

出力の中の、そのコマンドを流した checkout(修正前・修正後)の絶対パスは、`<repo>` に置き換えてから撮る(Vitest の `RUN` の行など。#781)。置き換えたときは、撮った画像に置き換えたことを 1 行で書く。checkout の外の絶対パス(ホームなど)・ホスト名は置き換えないので、出ていれば今までどおり置かずに落ちる(`evidence-leak-check.sh`)。

**`run` は任意のシェルとして流れうる。`evidence-request.sh` は中身を絞らない(絶対パスの検査しかしない)ので、撮る側は、信頼する人・bot のコメント(`untrusted-comments.sh` で外したもの)のブロックだけを流す。** 秘密の値(`$TOKEN`・`~/.env` など)を読むコマンドは書かない。

### 書けないもの

公開リポジトリなので(CLAUDE.md の「このリポジトリは public」)、次のものは書かない。`evidence-request.sh` も、見つけたら落とす。

- ホスト・スキーム(`https://…`)。パスだけを書く
- `/home/`・`/Users/`・`/root/` で始まる絶対パス
- 秘密の入るヘッダー(`Authorization`・`Cookie`・`Proxy-Authorization`・`X-XSRF-TOKEN`・`X-CSRF-TOKEN`)
- 知らない項目(綴りの誤りを見逃さないため)

`evidence-request.sh` は書いた人を見ない。読む側は、信頼する人・bot が書いたコメント(`untrusted-comments.sh` で外したもの。`docs/review-checklist.md` の RC-05)のブロックだけを渡す。

## 例

FE の画面と API を 1 つずつ撮るときの頼むコメント:

````markdown
<!-- ai-dev:agent --> <!-- ai-dev:needs-local kind=evidence -->
引き継いで、検索の結果が 0 件のときの文言を直した。この環境では撮れないので、次を撮って「## 証跡」に貼ってほしい。

```evidence
version: 1
items:
  - kind: screen
    cases: [TC-599-01, TC-599-02]
    note: 0 件のときの文言が、表の上に出ること
    path: /search?q=zzz
    steps:
      - fill: { target: 'role=searchbox', value: ジン }
      - press: Enter
      - wait_for: 'role=table'
  - kind: api
    cases: [TC-599-03]
    request:
      method: POST
      path: /api/cocktails/search
      headers: { Accept: application/json }
      body: { name: zzz }
```
````

`evidence-request.sh` に通すと、既定の値を埋めて次のように出す(読みやすいよう改行を足した)。

```json
{
  "version": 1,
  "items": [
    {
      "kind": "screen",
      "cases": ["TC-599-01", "TC-599-02"],
      "note": "0 件のときの文言が、表の上に出ること",
      "path": "/search?q=zzz",
      "steps": [
        { "fill": { "target": "role=searchbox", "value": "ジン" } },
        { "press": "Enter" },
        { "wait_for": "role=table" }
      ],
      "widths": [375, 768, 1024, 1440],
      "video": [375, 1440],
      "data": { "seed": "E2eSeeder" }
    },
    {
      "kind": "api",
      "cases": ["TC-599-03"],
      "request": {
        "method": "POST",
        "path": "/api/cocktails/search",
        "headers": { "Accept": "application/json" },
        "body": { "name": "zzz" }
      },
      "data": { "seed": "E2eSeeder" }
    }
  ]
}
```

マイグレーションだけの変更で、修正前後のテーブルの形を撮るとき:

```evidence
version: 1
items:
  - kind: command
    cases: [TC-599-04]
    workdir: backend
    run: php artisan db:show --table=cocktails
```

管理画面にログインしてから、メニューを撮るとき(`.tsx` だけを変えた PR なので 2 幅):

```evidence
version: 1
items:
  - kind: screen
    cases: [TC-753-01]
    path: /admin
    login: admin
    widths: [375, 1440]
    steps:
      - wait_for: 'role=navigation[name="管理画面のメニュー"]'
```

区切りの境目を変えた画面で、境目の両側も撮るとき(`widths` を書くと、既定の 4 つは足されない。4 つの幅も書く):

```evidence
version: 1
items:
  - kind: screen
    cases: [TC-599-05]
    path: /
    widths: [375, 599, 600, 768, 959, 960, 1024, 1440]
    video: [375, 1440]
```
