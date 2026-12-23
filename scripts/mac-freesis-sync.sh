#!/bin/bash
# FREESIS 세 계열을 받아 저장소에 올린다 — 맥미니(한국 IP)에서 launchd 로 돈다(§51).
#
# 왜 여기서 도나: 2026-11 말부터 KOFIA 가 GitHub Actions 러너 주소의 접속을 막는다.
# HTTP 오류가 아니라 TCP 연결 자체가 안 선다(ConnectTimeoutError, freesis.kofia.or.kr:443).
# 같은 요청이 한국 IP 에서는 39ms 만에 붙는다. 러너 IP 는 우리가 못 고르므로, 이 세 계열만
# 한국 IP 를 가진 맥미니에서 받아 push 하고, 나머지(네이버·FINRA·iShares·CSOP)와 분석·빌드는
# 그대로 GitHub Actions 가 한다.
#
# 겹쳐 쓰지 않는다: 이 스크립트가 건드리는 것은 data/ 의 FREESIS 산출물 셋뿐이고,
# 분석·리포트·status 는 Actions 만 쓴다. 두 쪽이 같은 파일을 두고 다투지 않는다.
# 시간도 떼어 둔다 — 이쪽이 19:10·08:10, Actions 가 19:30·08:30(KST).
#
# 수동 실행: ~/dev/jj-liquidity-analysis/scripts/mac-freesis-sync.sh
# 로그:      ~/Library/Logs/jj-freesis-sync.log
set -uo pipefail

REPO="${JJ_REPO:-$HOME/dev/jj-liquidity-analysis}"
NODE="${JJ_NODE:-$HOME/.local/node/bin/node}"
LOG="$HOME/Library/Logs/jj-freesis-sync.log"

mkdir -p "$(dirname "$LOG")"
exec >>"$LOG" 2>&1
echo "=== $(date '+%Y-%m-%d %H:%M:%S %Z') 시작 ==="

[ -x "$NODE" ] || { echo "node 없음: $NODE"; exit 1; }
cd "$REPO" || { echo "저장소 없음: $REPO"; exit 1; }

# 남이 올린 것 위에서 시작한다. 받아온 데이터만 커밋하므로 로컬에 쌓인 변경은 없어야 한다 —
# 있으면(앞선 실행이 push 에 실패한 경우 등) 그대로 두고 아래 커밋 단계가 같이 올린다.
git fetch -q origin main && git merge -q --ff-only origin/main 2>/dev/null \
  || echo "주의: ff-only 병합 실패 — 로컬 커밋이 남아 있는지 확인할 것"

FAILED=""
for s in fetch-kofia.mjs fetch-lending.mjs fetch-stock-flows.mjs; do
  if "$NODE" "scripts/$s" >/dev/null 2>&1; then
    echo "  $s OK"
  else
    echo "  $s 실패"
    FAILED="$FAILED $s"
  fi
done

# 한 계열이라도 실패하면 나머지는 그대로 올린다 — 받은 만큼은 최신으로 둔다.
# 전부 실패했으면 올릴 것도 없다(수집기들이 실패 시 파일을 덮지 않는다).
if [ -z "$(git status --porcelain -- data/)" ]; then
  echo "변경 없음 — 새 데이터가 아직 없다.${FAILED:+ (실패:$FAILED)}"
  echo "=== 종료 ==="
  exit 0
fi

git add -- data/
LAST=$("$NODE" -e "const s=require('./data/kofia-daily.json').series.filter(r=>r.OS0026!=null);console.log(s.at(-1).date)" 2>/dev/null || echo unknown)
git commit -q -m "Sync FREESIS data from Mac mini through ${LAST}

GitHub 러너에서는 freesis.kofia.or.kr 연결이 막혀 이 세 계열만 한국 IP 에서 받는다(§51).${FAILED:+
이번 실행 실패: $FAILED}"

for i in 1 2 3; do
  if git push -q origin main; then
    echo "push 완료 — ${LAST}까지${FAILED:+ (실패:$FAILED)}"
    echo "=== 종료 ==="
    exit 0
  fi
  echo "push 거절 ($i/3) — rebase 후 재시도"
  # 우리가 올리는 것은 방금 받은 원본 데이터다. 겹치면 이쪽이 최신이므로 이쪽을 택한다
  # (rebase 에서 '적용 중인 커밋'은 -X theirs 다 — Actions 쪽 커밋 단계와 같은 이유).
  git pull -q --rebase -X theirs origin main || {
    echo "rebase 실패 — 이번 실행은 포기한다(다음 스케줄이 다시 받는다)"
    git rebase --abort 2>/dev/null
    exit 1
  }
done
echo "push 3회 실패"
exit 1
