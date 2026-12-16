#!/usr/bin/env bash
# tests/check-gpg-bw-unlock.sh — workbench-gpg
# Plain bash, numbered OK:/FAIL: checks, no framework.
#
# When the Bitwarden vault isn't unlocked, the gpg-*-bitwarden commands offer
# to run bw-unlock (workbench-security) in this shell, and otherwise say what
# to run. bash and zsh, with a stub bw and a stand-in bw-unlock.
#
# SC2016: the case bodies are single-quoted on purpose; the clean shell
# expands them, not this one.
# shellcheck disable=SC2016
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

work="$(mktemp -d "${TMPDIR:-/tmp}/wb-gpg-unlock.XXXXXX")"
trap 'rm -rf "${work}"' EXIT
mkdir -p "${work}/bin" "${work}/home" "${work}/gnupg"

cat > "${work}/bin/bw" <<'STUB'
#!/bin/sh
[ "$1" = status ] && printf '{"status":"%s"}\n' "${BW_STATUS:-locked}"
STUB
chmod +x "${work}/bin/bw"

cat > "${work}/prelude.sh" <<'PRELUDE'
_wb_declare_availability() { :; }
_wb_alias_availability() { :; }
log_info()  { echo "[INFO] $*"; }
log_warn()  { echo "[WARN] $*"; }
log_error() { echo "[ERROR] $*"; }
_wb_have_tty() { [ "${TEST_TTY:-1}" = 1 ]; }
_read_prompt() { echo "[PROMPT] $1"; eval "$2=\"\${PROMPT_ANSWER:-}\""; }
if [ "${HAS_UNLOCK:-1}" = 1 ]; then
    bw-unlock() {
        echo "[bw-unlock ran]"
        [ "${UNLOCK_FAILS:-0}" = 1 ] && return 1
        export BW_SESSION=new-session
    }
fi
source "${REPO_ROOT}/shell/gpg-management.sh"
PRELUDE

# run <shell> [NAME=value...] — _gpg_bw_logged_in in a fresh shell. Sets OUT.
# The last line reports its status and the shell's BW_SESSION afterwards.
run() {
    local shell_name="$1" flags
    shift
    case "${shell_name}" in
        bash) flags="--norc --noprofile" ;;
        *)    flags="-f" ;;
    esac
    # shellcheck disable=SC2086
    OUT="$(env -i HOME="${work}/home" GNUPGHOME="${work}/gnupg" PATH="${work}/bin:${PATH}" \
        REPO_ROOT="${REPO_ROOT}" "$@" \
        "$(command -v "${shell_name}")" ${flags} -c \
        'source "$1"; _gpg_bw_logged_in; echo "rc=$? session=${BW_SESSION:-none}"' \
        wb-test "${work}/prelude.sh" 2>&1 </dev/null)"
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
    run "${sh}"
    has "${sh}: with no session, offers to unlock" "[PROMPT]   Unlock Bitwarden now? [Y/n]: "
    has "${sh}: Enter runs bw-unlock, and its BW_SESSION stays in the shell" "rc=0 session=new-session"

    run "${sh}" BW_SESSION=old BW_STATUS=locked
    has "${sh}: a stale session is offered the same" "[bw-unlock ran]"

    run "${sh}" BW_SESSION=old BW_STATUS=unlocked
    has "${sh}: an unlocked vault just continues" "rc=0 session=old"
    hasnt "${sh}: ... without asking" "[PROMPT]"

    run "${sh}" PROMPT_ANSWER=n
    hasnt "${sh}: n leaves bw-unlock alone" "[bw-unlock ran]"
    has "${sh}: ... says to run it" "Run: bw-unlock"
    has "${sh}: ... and fails" "rc=1 session=none"

    run "${sh}" TEST_TTY=0
    hasnt "${sh}: with no terminal, nothing is asked" "[PROMPT]"
    hasnt "${sh}: ... or run" "[bw-unlock ran]"
    has "${sh}: ... and the message names bw-unlock" "Run: bw-unlock"

    run "${sh}" UNLOCK_FAILS=1
    has "${sh}: a failed bw-unlock fails the command" "rc=1 session=none"

    run "${sh}" HAS_UNLOCK=0
    hasnt "${sh}: without workbench-security, nothing is offered" "[PROMPT]"
    has "${sh}: ... and the raw command is shown" 'Run: export BW_SESSION=$(bw unlock --raw)'
    has "${sh}: ... and it fails" "rc=1 session=none"
done

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
fi
echo "${FAILED} of ${check_no} checks FAILED."
exit 1
