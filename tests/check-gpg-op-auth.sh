#!/usr/bin/env bash
# tests/check-gpg-op-auth.sh — workbench-gpg
# Plain bash, numbered OK:/FAIL: checks, no framework.
#
# _gpg_op_logged_in decides whether the gpg-*-1password commands may run.
# It used `op whoami`, which reports "account is not signed in" under the
# 1Password desktop app integration even after the app has authorised the
# terminal, so every desktop-app user was refused. It now checks with
# `op vault list`. bash and zsh, with a stub op that records its calls.
#
# SC2016: the -c body is single-quoted on purpose; the clean shell expands it.
# shellcheck disable=SC2016
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

work="$(mktemp -d "${TMPDIR:-/tmp}/wb-gpg-op.XXXXXX")"
trap 'rm -rf "${work}"' EXIT
mkdir -p "${work}/bin" "${work}/home" "${work}/gnupg"

# Stub op, modelled on the desktop app integration: `whoami` always fails,
# `vault list` succeeds unless OP_VAULT_FAILS=1. Every call is logged.
cat > "${work}/bin/op" <<'STUB'
#!/bin/sh
echo "$*" >> "${OP_CALLS}"
case "$1 $2" in
    "whoami "*)
        echo "[ERROR] 2026/12/20 18:02:34 account is not signed in" >&2
        exit 1 ;;
    "vault list")
        if [ "${OP_VAULT_FAILS:-0}" = 1 ]; then
            echo "[ERROR] 2026/12/20 18:02:34 authorization prompt dismissed, please try again" >&2
            exit 1
        fi
        echo '[{"id":"abc","name":"Private"}]'
        exit 0 ;;
esac
exit 0
STUB
chmod +x "${work}/bin/op"

cat > "${work}/prelude.sh" <<'PRELUDE'
_wb_declare_availability() { :; }
_wb_alias_availability() { :; }
log_info()  { echo "[INFO] $*"; }
log_warn()  { echo "[WARN] $*"; }
log_error() { echo "[ERROR] $*"; }
source "${REPO_ROOT}/shell/gpg-management.sh"
PRELUDE

# run <shell> [NAME=value...] — _gpg_op_logged_in in a fresh shell. Sets OUT
# (the function's output and status) and CALLS (the op calls it made).
run() {
    local shell_name="$1" flags
    shift
    case "${shell_name}" in
        bash) flags="--norc --noprofile" ;;
        *)    flags="-f" ;;
    esac
    : > "${work}/calls"
    # shellcheck disable=SC2086
    OUT="$(env -i HOME="${work}/home" GNUPGHOME="${work}/gnupg" PATH="${work}/bin:${PATH}" \
        REPO_ROOT="${REPO_ROOT}" OP_CALLS="${work}/calls" "$@" \
        "$(command -v "${shell_name}")" ${flags} -c \
        'source "$1"; _gpg_op_logged_in; echo "rc=$?"' \
        wb-test "${work}/prelude.sh" 2>&1 </dev/null)"
    CALLS="$(cat "${work}/calls")"
}

has() {
    case "${OUT}" in
        *"$2"*) ok "$1" ;;
        *) fail "$1 — expected '$2' in:"; printf '%s\n' "${OUT}" | sed 's/^/        /' ;;
    esac
}
hasnt() {
    case "${OUT}" in
        *"$2"*) fail "$1 — did not expect '$2' in:"; printf '%s\n' "${OUT}" | sed 's/^/        /' ;;
        *) ok "$1" ;;
    esac
}

# The structural-tests job doesn't install zsh, so install it on a CI Linux
# runner that lacks it (D95).
if ! command -v zsh >/dev/null 2>&1 && [[ -n "${CI:-}" ]] && command -v apt-get >/dev/null 2>&1; then
    sudo -n apt-get update -q >/dev/null 2>&1 && sudo -n apt-get install -y -q zsh >/dev/null 2>&1
fi
SHELLS="bash"
if command -v zsh >/dev/null 2>&1; then
    SHELLS="bash zsh"
elif [[ -n "${CI:-}" ]]; then
    fail "zsh is not installed; the zsh checks did not run"
else
    echo "SKIP: zsh not installed — zsh checks not run"
fi

for sh in ${SHELLS}; do
    # Desktop app integration: whoami fails, vault list works.
    run "${sh}"
    has "${sh}: desktop app integration (whoami fails, vault list works) is accepted" "rc=0"
    hasnt "${sh}: ... with no error" "[ERROR]"
    hasnt "${sh}: ... and the vault list is not printed" "Private"
    case "${CALLS}" in
        *"vault list"*) ok "${sh}: checks with op vault list" ;;
        *) fail "${sh}: op vault list was not called (calls: ${CALLS})" ;;
    esac
    case "${CALLS}" in
        *whoami*) fail "${sh}: still calls op whoami (calls: ${CALLS})" ;;
        *) ok "${sh}: does not call op whoami" ;;
    esac

    # Not signed in / prompt dismissed: refused, with op's own message.
    run "${sh}" OP_VAULT_FAILS=1
    has "${sh}: a failed vault list is refused" "rc=1"
    has "${sh}: ... with the usual first line" "[ERROR] 1Password CLI is not authenticated"
    has "${sh}: ... and op's own error" "[ERROR] op: [ERROR] 2026/12/20 18:02:34 authorization prompt dismissed"

    # Service account: accepted without calling op.
    run "${sh}" OP_SERVICE_ACCOUNT_TOKEN=ops_test OP_VAULT_FAILS=1
    has "${sh}: OP_SERVICE_ACCOUNT_TOKEN is accepted" "rc=0"
    if [[ -z "${CALLS}" ]]; then
        ok "${sh}: ... without calling op"
    else
        fail "${sh}: service account path called op: ${CALLS}"
    fi
done

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
fi
echo "${FAILED} of ${check_no} checks FAILED."
exit 1
