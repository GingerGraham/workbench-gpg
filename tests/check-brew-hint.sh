#!/usr/bin/env bash
# tests/check-brew-hint.sh — workbench-gpg
# Plain bash, numbered OK:/FAIL: checks, no framework. When Homebrew is
# missing on macOS, the install stops and says how to get it: `wb tools
# install brew` on a host that has that tool (workbench-distro, workbench-core
# D134), a link to Homebrew everywhere else.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

LOG="$(mktemp)"
trap 'rm -f "${LOG}"' EXIT
# shellcheck disable=SC2329  # stubs are called by the sourced file
log_error() { printf '%s\n' "$*" >> "${LOG}"; }
# shellcheck disable=SC2329
log_info()  { :; }
# shellcheck disable=SC2329
log_warn()  { :; }
# shellcheck disable=SC2329
get-elevation-command() { echo ""; }

# shellcheck disable=SC1091
source "${REPO_ROOT}/shell/installers.sh"

# A PATH with no brew in it, whatever the machine running this has.
NO_BREW_PATH="$(mktemp -d)"
trap 'rm -f "${LOG}"; rm -rf "${NO_BREW_PATH}"' EXIT
for tool in cat grep; do ln -s "$(command -v "${tool}")" "${NO_BREW_PATH}/${tool}"; done

# 1. wb tools knows `brew` (workbench-distro is installed): name the command.
: > "${LOG}"
# shellcheck disable=SC2329
workbench_tools_lookup() { [[ "$1" == "brew" ]] && echo "distro|/x|install-brew"; }
( PATH="${NO_BREW_PATH}"; _pinentry-install-mac ); rc=$?
if [[ "${rc}" -ne 0 ]] && grep -q "brew is required on macOS. Install it with: wb tools install brew" "${LOG}"; then
    ok "no brew, wb tools has it: stops and names 'wb tools install brew'"
else
    fail "no brew, wb tools has it: rc=${rc}, message: $(cat "${LOG}")"
fi

# 2. wb tools has no `brew`: link Homebrew instead, and don't name the command.
: > "${LOG}"
# shellcheck disable=SC2329
workbench_tools_lookup() { return 1; }
( PATH="${NO_BREW_PATH}"; _pinentry-install-mac ); rc=$?
if [[ "${rc}" -ne 0 ]] && grep -q "https://brew.sh" "${LOG}" && ! grep -q "wb tools install brew" "${LOG}"; then
    ok "no brew, wb tools lacks it: stops and links https://brew.sh"
else
    fail "no brew, wb tools lacks it: rc=${rc}, message: $(cat "${LOG}")"
fi

# 3. Sourced outside `wb tools`, where the lookup doesn't exist: same fallback.
: > "${LOG}"
unset -f workbench_tools_lookup
( PATH="${NO_BREW_PATH}"; _pinentry-install-mac ); rc=$?
if [[ "${rc}" -ne 0 ]] && grep -q "https://brew.sh" "${LOG}" && ! grep -q "wb tools install brew" "${LOG}"; then
    ok "no workbench_tools_lookup at all: stops and links https://brew.sh"
else
    fail "no lookup function: rc=${rc}, message: $(cat "${LOG}")"
fi

# 4. With brew present, nothing is said and the install goes ahead.
: > "${LOG}"
FAKE="$(mktemp -d)"
printf '#!/bin/sh\necho "brew $*" >> "%s.calls"\n' "${LOG}" > "${FAKE}/brew"
chmod +x "${FAKE}/brew"
( PATH="${FAKE}:${NO_BREW_PATH}"; _pinentry-install-mac ); rc=$?
if [[ "${rc}" -eq 0 && ! -s "${LOG}" ]] && grep -q "^brew install pinentry-mac" "${LOG}.calls" 2>/dev/null; then
    ok "brew present: no stop message, pinentry-mac is installed"
else
    fail "brew present: rc=${rc}, message: $(cat "${LOG}")"
fi
rm -rf "${FAKE}" "${LOG}.calls"

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
fi
echo "${FAILED} of ${check_no} checks failed."
exit 1
