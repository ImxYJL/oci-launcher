#!/usr/bin/env bash
# 맥에 이미 있는 ~/.oci 설정을 읽어서 GitHub 레포 시크릿 10개를 한 번에 등록
# 사용: ./scripts/set-secrets.sh <owner/repo>
# 필요: gh CLI 로그인(gh auth login). 값은 터미널에 출력하지 않고 바로 GitHub로 보내요.
set -euo pipefail

REPO="${1:?사용법: $0 <owner/repo>}"
CONFIG="${OCI_CONFIG:-$HOME/.oci/config}"
ENV_FILE="${ENV_FILE:-$HOME/.oci/chunkbook-launch.env}"
SSH_PUB="${SSH_KEY_FILE:-$HOME/.ssh/oci_chunkbook.pub}"

# ~/.oci/config 의 [DEFAULT] 섹션에서 key=value 읽기
cfg() { awk -F= -v k="$1" '/^\[/{s=($0=="[DEFAULT]")} s && $1==k {sub(/^[^=]*=/,""); print; exit}' "$CONFIG"; }

key_file=$(cfg key_file); key_file="${key_file/#\~/$HOME}"
# shellcheck disable=SC1090
source "$ENV_FILE" # COMPARTMENT_ID SUBNET_ID IMAGE_ID AD

set_secret() { printf '%s' "$2" | gh secret set "$1" --repo "$REPO"; }

set_secret OCI_USER_OCID      "$(cfg user)"
set_secret OCI_TENANCY_OCID   "$(cfg tenancy)"
set_secret OCI_FINGERPRINT    "$(cfg fingerprint)"
set_secret OCI_REGION         "$(cfg region)"
gh secret set OCI_PRIVATE_KEY    --repo "$REPO" < "$key_file"
gh secret set OCI_SSH_PUBLIC_KEY --repo "$REPO" < "$SSH_PUB"
set_secret OCI_COMPARTMENT_ID "$COMPARTMENT_ID"
set_secret OCI_SUBNET_ID      "$SUBNET_ID"
set_secret OCI_IMAGE_ID       "$IMAGE_ID"
set_secret OCI_AD             "$AD"

echo "등록된 시크릿:"
gh secret list --repo "$REPO"
