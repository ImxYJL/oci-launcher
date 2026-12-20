#!/usr/bin/env bash
# OCI A1.Flex 인스턴스 생성 재시도 (GitHub Actions용)
# 맥용 launch-retry.sh와 같은 로직. 차이점:
#  - 무한 루프 대신 RUN_MINUTES 동안만 돌고 끝남 (다음 cron 실행이 이어받음)
#  - 시작할 때 같은 이름의 인스턴스가 이미 있으면 바로 성공 처리 (중복 생성 방지)
#  - 결과를 $GITHUB_OUTPUT 으로 넘겨서 워크플로가 "성공 시 멈춤"을 처리
#
# 필요한 환경변수: COMPARTMENT_ID SUBNET_ID IMAGE_ID AD SSH_KEY_FILE
# 선택: DISPLAY_NAME OCPUS MEMORY_GB INTERVAL BACKOFF RUN_MINUTES
set -u

: "${COMPARTMENT_ID:?}" "${SUBNET_ID:?}" "${IMAGE_ID:?}" "${AD:?}" "${SSH_KEY_FILE:?}"
DISPLAY_NAME="${DISPLAY_NAME:-chunkbook-server}"
OCPUS="${OCPUS:-1}"
MEMORY_GB="${MEMORY_GB:-6}"
INTERVAL="${INTERVAL:-60}"       # 자리 없을 때 다음 시도까지(초)
BACKOFF="${BACKOFF:-300}"        # 429 받으면 쉬는 시간(초)
RUN_MINUTES="${RUN_MINUTES:-25}" # 이번 실행에서 재시도할 최대 시간(분)
OUT="${GITHUB_OUTPUT:-/dev/null}"

log() { echo "[$(date -u '+%F %T')Z] $*"; }
mask() { [ -n "${1:-}" ] && [ -n "${GITHUB_ACTIONS:-}" ] && echo "::add-mask::$1"; return 0; }
# public 레포 대비: 에러 출력에 섞인 OCID와 IP를 전부 가린 뒤에 출력
print_masked() {
  for t in $(echo "$1" | grep -oE 'ocid1\.[A-Za-z0-9._-]+|([0-9]{1,3}\.){3}[0-9]{1,3}' | sort -u); do mask "$t"; done
  echo "$1"
}

finish() { # result instance_id
  echo "result=$1" >> "$OUT"
  echo "instance_id=${2:-}" >> "$OUT"
}

# 1) 이미 만들어진 인스턴스가 있는지 먼저 확인 (맥 스크립트나 이전 실행이 성공했을 수도 있음)
existing=$(oci compute instance list \
  --compartment-id "$COMPARTMENT_ID" \
  --display-name "$DISPLAY_NAME" \
  --query 'data[?"lifecycle-state"!=`TERMINATED` && "lifecycle-state"!=`TERMINATING`].id | [0]' \
  --raw-output 2>/tmp/oci-list.err)
code=$?
if [ $code -ne 0 ]; then
  log "인스턴스 목록 조회 실패 (인증/설정 문제일 가능성 큼):"
  print_masked "$(cat /tmp/oci-list.err)"
  finish error; exit 1
fi
# 결과가 비었을 때 CLI가 안내 문구를 찍을 수 있어서 OCID 모양일 때만 '있음'으로 판단
existing=$(echo "$existing" | grep -o 'ocid1\.instance[^" ]*' | head -1)
if [ -n "$existing" ]; then
  mask "$existing"
  log "'$DISPLAY_NAME' 인스턴스가 이미 있어요. 재시도 없이 성공 처리."
  finish exists "$existing"; exit 0
fi

# 2) 재시도 루프
deadline=$(( $(date +%s) + RUN_MINUTES * 60 ))
attempt=0
while [ "$(date +%s)" -lt "$deadline" ]; do
  attempt=$((attempt + 1))
  out=$(oci compute instance launch \
    --compartment-id "$COMPARTMENT_ID" \
    --availability-domain "$AD" \
    --display-name "$DISPLAY_NAME" \
    --shape VM.Standard.A1.Flex \
    --shape-config "{\"ocpus\": $OCPUS, \"memoryInGBs\": $MEMORY_GB}" \
    --image-id "$IMAGE_ID" \
    --subnet-id "$SUBNET_ID" \
    --assign-public-ip true \
    --ssh-authorized-keys-file "$SSH_KEY_FILE" \
    --wait-for-state RUNNING --max-wait-seconds 600 \
    --query 'data.id' --raw-output 2>&1)
  code=$?

  if [ $code -eq 0 ]; then
    id=$(echo "$out" | grep -o 'ocid1\.instance[^" ]*' | head -1)
    mask "$id"
    log "#$attempt 성공! 인스턴스가 RUNNING 상태예요."
    finish success "$id"; exit 0
  fi

  if echo "$out" | grep -qi "Out of host capacity\|Out of capacity"; then
    log "#$attempt 자리 없음, ${INTERVAL}초 후 재시도"
    sleep "$INTERVAL"
  elif echo "$out" | grep -q "TooManyRequests\|\"status\": 429"; then
    log "#$attempt 429 요청 과다, ${BACKOFF}초 쉼"
    sleep "$BACKOFF"
  elif echo "$out" | grep -q "LimitExceeded"; then
    log "#$attempt 무료 한도 초과 (이미 인스턴스가 있을 수 있음). 중단:"
    print_masked "$out"
    finish error; exit 1
  else
    log "#$attempt 예상 못 한 에러로 중단:"
    print_masked "$out"
    finish error; exit 1
  fi
done

log "이번 실행 시간(${RUN_MINUTES}분) 끝, 총 ${attempt}번 시도. 다음 스케줄에서 이어서 해요."
finish timeout; exit 0
