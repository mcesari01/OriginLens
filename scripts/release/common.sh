#!/usr/bin/env bash
# Shared helpers for the OriginLens release scripts. Source, do not execute.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
PROJECT="$REPO_ROOT/OriginLens.xcodeproj"
SCHEME="OriginLens"
APP_NAME="OriginLens"

# Distribution signing mode (RELEASE_SIGNING), set by load_env from release.defaults.env:
#   developer-id : needs a paid Apple Developer Program membership; the result can be notarized.
#   adhoc        : free path. The app carries an ad-hoc signature, Apple never sees it, so it cannot be
#                  notarized and Gatekeeper warns on other Macs. Nothing may claim otherwise.

# Consumes a leading --adhoc / --developer-id argument. Call after load_env so the flag wins over release.env.
take_signing_flag() {
  case "${1:-}" in
    --adhoc) RELEASE_SIGNING=adhoc; export RELEASE_SIGNING; return 0 ;;
    --developer-id) RELEASE_SIGNING=developer-id; export RELEASE_SIGNING; return 0 ;;
  esac
  return 1
}

is_adhoc() { [[ "${RELEASE_SIGNING:-}" == "adhoc" ]]; }

log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mwarning:\033[0m %s\n' "$*" >&2; }
fail() { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

load_env() {
  # The public configuration is tracked, so a fresh clone releases the same app with the same links.
  # shellcheck disable=SC1091
  source "$SCRIPT_DIR/release.defaults.env"
  # Machine-specific additions (git-ignored, optional): Team ID, Developer ID identity, notary profile.
  local env_file="${RELEASE_ENV_FILE:-$SCRIPT_DIR/release.env}"
  if [[ -f "$env_file" ]]; then
    # shellcheck disable=SC1090
    source "$env_file"
  fi
}

require_vars() {
  local missing=()
  for name in "$@"; do
    local value="${!name:-}"
    if [[ -z "$value" || "$value" == *REPLACE_WITH* ]]; then
      missing+=("$name")
    fi
  done
  if (( ${#missing[@]} > 0 )); then
    fail "Set these in scripts/release/release.env or the environment: ${missing[*]}"
  fi
}

require_https() {
  local name="$1" value="${!1:-}"
  [[ "$value" == https://* ]] || fail "$name must be an https:// URL (got '$value')."
}

marketing_version() {
  xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release -showBuildSettings 2>/dev/null \
    | awk -F' = ' '/ MARKETING_VERSION = / { print $2; exit }'
}

build_number() {
  xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release -showBuildSettings 2>/dev/null \
    | awk -F' = ' '/ CURRENT_PROJECT_VERSION = / { print $2; exit }'
}

# Output folder for one version. Existing folders are never deleted: they are moved aside.
release_dir() {
  local version="$1"
  local dir="$REPO_ROOT/build/release/$version"
  echo "$dir"
}

prepare_release_dir() {
  local dir="$1"
  if [[ -d "$dir" ]]; then
    local aside="$dir.previous-$(date +%Y%m%d-%H%M%S)"
    warn "Moving existing $dir aside to $aside"
    mv "$dir" "$aside"
  fi
  mkdir -p "$dir"
}

# xcconfig treats // as a comment, so URLs are passed as https:/$()/host.
xcconfig_url() {
  printf '%s' "$1" | sed 's#://#:/$()/#'
}
