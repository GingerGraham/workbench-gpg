#!/usr/bin/env bash
# tests/check-pinentry-install.sh — workbench-gpg
# Plain bash, numbered OK:/FAIL: checks, no framework. install-pinentry's
# exit code is what `wb tools install` reports, so it must be 0 whenever
# pinentry ends up on PATH — on every OS, not just the one its last log line
# is about — and 1 when it doesn't.
# shellcheck disable=SC2123  # each check sets a test-only PATH on purpose
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

LOG="$(mktemp)"
WORK="$(mktemp -d)"
trap 'rm -f "${LOG}"; rm -rf "${WORK}"' EXIT

# shellcheck disable=SC2329  # stubs are called by the sourced file
log_error() { printf 'ERROR %s\n' "$*" >> "${LOG}"; }
# shellcheck disable=SC2329
log_info()  { printf 'INFO %s\n' "$*" >> "${LOG}"; }
# shellcheck disable=SC2329
log_warn()  { printf 'WARN %s\n' "$*" >> "${LOG}"; }
# shellcheck disable=SC2329
get-elevation-command() { echo ""; }

# shellcheck disable=SC1091
source "${REPO_ROOT}/shell/installers.sh"

# The package-manager step is not under test: each check stubs it to succeed.
# shellcheck disable=SC2329
_pinentry-install-debian() { return 0; }
# shellcheck disable=SC2329
_pinentry-install-rhel()   { return 0; }
# shellcheck disable=SC2329
_pinentry-install-mac()    { return 0; }

# A bin dir holding only the given tools, as executable stubs.
make_bin() {
    local dir="$1"; shift
    mkdir -p "${dir}"
    local tool
    for tool in "$@"; do
        printf '#!/bin/sh\nexit 0\n' > "${dir}/${tool}"
        chmod +x "${dir}/${tool}"
    done
}

# Real coreutils that _pinentry_ensure_generic needs, linked into a bin dir,
# so a test PATH can exclude /usr/bin (which may hold a real pinentry).
link_real() {
    local dir="$1"; shift
    mkdir -p "${dir}"
    local tool
    for tool in "$@"; do
        ln -s "$(command -v "${tool}")" "${dir}/${tool}"
    done
}

# 1. Linux (debian), pinentry already on PATH — the Ubuntu 26.04 report:
#    apt says "already the newest version", pinentry is found, exit must be 0.
: > "${LOG}"
make_bin "${WORK}/deb" pinentry pinentry-curses
( HOME="${WORK}/home1"; PATH="${WORK}/deb"; WORKBENCH_OS=Linux; WORKBENCH_DISTRO=debian; install-pinentry ); rc=$?
if [[ "${rc}" -eq 0 ]] && grep -q "^INFO pinentry installed: ${WORK}/deb/pinentry" "${LOG}" && ! grep -q "^ERROR" "${LOG}"; then
    ok "Linux/debian, pinentry present: exit 0 and reports the path"
else
    fail "Linux/debian, pinentry present: rc=${rc}, log: $(cat "${LOG}")"
fi

# 2. Linux (rhel): same, on the other common family.
: > "${LOG}"
make_bin "${WORK}/rhel" pinentry pinentry-tty
( HOME="${WORK}/home2"; PATH="${WORK}/rhel"; WORKBENCH_OS=Linux; WORKBENCH_DISTRO=rhel; install-pinentry ); rc=$?
if [[ "${rc}" -eq 0 ]]; then
    ok "Linux/rhel, pinentry present: exit 0"
else
    fail "Linux/rhel, pinentry present: rc=${rc}, log: $(cat "${LOG}")"
fi

# 3. Linux, only a frontend installed: linked into ~/.local/bin, exit 0.
: > "${LOG}"
make_bin "${WORK}/fe" pinentry-curses
link_real "${WORK}/fe" ln mkdir basename
( HOME="${WORK}/home3"; PATH="${WORK}/home3/.local/bin:${WORK}/fe"; WORKBENCH_OS=Linux; WORKBENCH_DISTRO=debian; install-pinentry ); rc=$?
if [[ "${rc}" -eq 0 && -L "${WORK}/home3/.local/bin/pinentry" ]] && grep -q "linked pinentry-curses" "${LOG}"; then
    ok "Linux, frontend only: linked as ~/.local/bin/pinentry, exit 0"
else
    fail "Linux, frontend only: rc=${rc}, log: $(cat "${LOG}")"
fi

# 4. macOS, nobody to ask: exit 0, gpg-agent.conf untouched, and the
#    gpg-agent-pinentry command is logged (D162; the offer itself is in
#    tests/check-gpg-agent-pinentry.sh).
: > "${LOG}"
make_bin "${WORK}/mac" pinentry pinentry-mac
( HOME="${WORK}/home4"; PATH="${WORK}/mac"; WORKBENCH_OS=Mac
  _pinentry_can_ask() { return 1; }
  install-pinentry ); rc=$?
if [[ "${rc}" -eq 0 && ! -e "${WORK}/home4/.gnupg/gpg-agent.conf" ]] \
    && grep -qF "gpg-agent-pinentry \"${WORK}/mac/pinentry-mac\"" "${LOG}"; then
    ok "macOS, no terminal: exit 0, gpg-agent.conf untouched, gpg-agent-pinentry command logged"
else
    fail "macOS: rc=${rc}, log: $(cat "${LOG}")"
fi

# 5. Linux: the macOS hint is not logged.
: > "${LOG}"
( HOME="${WORK}/home5"; PATH="${WORK}/deb"; WORKBENCH_OS=Linux; WORKBENCH_DISTRO=debian; install-pinentry )
if ! grep -q "pinentry-program\|gpg-agent-pinentry" "${LOG}"; then
    ok "Linux: no macOS pinentry-program hint"
else
    fail "Linux: macOS hint was logged"
fi

# 6. Nothing on PATH after install: exit 1 with a warning.
: > "${LOG}"
mkdir -p "${WORK}/empty"
( HOME="${WORK}/home6"; PATH="${WORK}/empty"; WORKBENCH_OS=Linux; WORKBENCH_DISTRO=debian; install-pinentry ); rc=$?
if [[ "${rc}" -ne 0 ]] && grep -q "^WARN" "${LOG}"; then
    ok "no pinentry after install: exit non-zero with a warning"
else
    fail "no pinentry after install: rc=${rc}, log: $(cat "${LOG}")"
fi

# 7. macOS: Homebrew gnupg's terminal `pinentry` alone is not "installed".
make_bin "${WORK}/mac-generic" pinentry
if ( HOME="${WORK}/home7"; PATH="${WORK}/mac-generic"; WORKBENCH_OS=Mac; installed-pinentry ); then
    fail "macOS, only pinentry: reported as installed"
else
    ok "macOS, only pinentry: not installed"
fi

# 8. macOS with pinentry-mac: installed.
make_bin "${WORK}/mac-only" pinentry-mac
if ( HOME="${WORK}/home8"; PATH="${WORK}/mac-only"; WORKBENCH_OS=Mac; installed-pinentry ); then
    ok "macOS, pinentry-mac: installed"
else
    fail "macOS, pinentry-mac: reported as not installed"
fi

# 9. Linux: the generic pinentry alone still counts.
if ( HOME="${WORK}/home9"; PATH="${WORK}/mac-generic"; WORKBENCH_OS=Linux; installed-pinentry ); then
    ok "Linux, only pinentry: installed"
else
    fail "Linux, only pinentry: reported as not installed"
fi

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
fi
echo "${FAILED} of ${check_no} checks failed."
exit 1
