# ワークフローの実行(REST の actions/runs の 1 件)が、CI ではなく PR の上で動く開発の仕組みのものか
#
# ci-check-runs.sh(自動マージの判定)と ci-failed-logs.sh(CI の失敗のログ)が、CI でないものを除くのに使う。
#
# - automation_events: CI が使わないイベント。これで動いた回はすべて開発の仕組みのもの
# - automation_workflows: pull_request でも動く開発の仕組みのワークフロー。CI も pull_request で動くので、イベントの名前では
#   見分けられず、ファイルの名前で見分ける(#855)。CI の回と取り違えないよう、どのイベントで動いた回でも除く。
#   pull_request で動くワークフローを足すとき、CI でなければここにも足す(ci-check-runs.test.sh の TC-855-06 が漏れを見つける)。
#   branch-flow.yml は必須のチェックになる CI なので入れない

def automation_events: ["pull_request_target", "pull_request_review", "pull_request_review_comment", "issue_comment", "workflow_run"];

def automation_workflows: ["ai-auto-merge.yml", "ci-rerun.yml", "evidence-capture.yml", "notify-needs-human.yml", "notify-workflow-merged.yml", "pr-status.yml"];

def automation:
  (.event as $e | automation_events | index($e)) != null
  or ((.path // "" | split("/") | last) as $f | automation_workflows | index($f)) != null;
