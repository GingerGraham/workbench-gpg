#!/usr/bin/env bash
# tests/check-gpg-pick-signing-key.sh — workbench-gpg
# Plain bash, numbered OK:/FAIL: checks, no framework.
#
# Guards gpg-pick-signing-key, the public function workbench-git's "gpg"
# signing-key keyword calls, in bash and zsh:
#   - it prints the long ID of the [S] subkey that was picked, and only that
#     on stdout: the list, the question and every log line go elsewhere;
#   - it fails with 1 when gpg is missing or the keyring has no signing key,
#     naming gpg-create-key in the second case;
#   - it passes workbench_pick's "no terminal" code (3) on, and without
#     workbench_pick it asks by typed key ID: 2 for one that isn't listed.
#
# gpg is a stub on PATH and workbench_pick is a stand-in that answers with
# PICK_ROW (or gives up with PICK_RC). Nothing here reads a real keyring.
#
# SC2016: the case bodies are single-quoted on purpose; the clean shell
# expands them, not this one.
# SC2329: the condition helpers are run by check(), as arguments.
# shellcheck disable=SC2016,SC2329
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

work="$(mktemp -d "${TMPDIR:-/tmp}/wb-gpg-pick-signing-key.XXXXXX")"
trap 'rm -rf "${work}"' EXIT
mkdir -p "${work}/bin" "${work}/nobin" "${work}/home" "${work}/gnupg" "${work}/log"
LOG="${work}/log"

SUBKEY="AAAAAAAAAAAAAA51"

# ── Stubs on PATH ───────────────────────────────────────────────────────────

# KEYRING=nosign lists a key with no [S] subkey; KEYRING=empty lists nothing.
cat > "${work}/bin/gpg" <<'STUB'
#!/bin/sh
case "$*" in
    *--list-secret-keys*--with-colons*)
        case "${KEYRING:-signing}" in
            empty) ;;
            nosign)
                cat <<'COLONS'
sec:u:255:22:AAAAAAAAAAAAAAA1:1765756800:::u:::cC:::+:::ed25519:::0:
fpr:::::::::1111111111111111111111111111111111111111:
uid:u::::1765756800::H1::Alice One <alice@example.com>::::::::::0:
ssb:u:255:18:CCCCCCCCCCCCCC52:1765756800:1828483200:::::e:::+:::cv25519::
fpr:::::::::3333333333333333333333333333333333333333:
COLONS
                ;;
            *)
                cat <<'COLONS'
sec:u:255:22:AAAAAAAAAAAAAAA1:1765756800:::u:::cC:::+:::ed25519:::0:
fpr:::::::::1111111111111111111111111111111111111111:
uid:u::::1765756800::H1::Alice One <alice@example.com>::::::::::0:
ssb:u:255:22:AAAAAAAAAAAAAA51:1765756800:1828483200:::::s:::+:::ed25519::
fpr:::::::::3333333333333333333333333333333333333333:
ssb:u:255:18:CCCCCCCCCCCCCC52:1765756800:1828483200:::::e:::+:::cv25519::
fpr:::::::::4444444444444444444444444444444444444444:
COLONS
                ;;
        esac
        ;;
esac
STUB
chmod +x "${work}/bin/gpg"

# ── The shell under test ────────────────────────────────────────────────────

# The log_* stand-ins write to stdout, as a host logger may: gpg-pick-signing-key
# has to send its own messages to stderr.
cat > "${work}/prelude.sh" <<'PRELUDE'
_wb_declare_availability() { :; }
_wb_alias_availability() { :; }
workbench_alias_define() { :; }
log_info()  { echo "[INFO] $*"; }
log_warn()  { echo "[WARN] $*"; }
log_error() { echo "[ERROR] $*"; }
_str_lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
_wb_have_tty() { [ "${TEST_TTY:-1}" = 1 ]; }
_read_prompt() { eval "$2=\"\${PROMPT_ANSWER:-}\""; }
if [ "${PICKER:-1}" = 1 ]; then
    workbench_table() { command cat; }
    workbench_pick() {
        local column=1
        command cat > "${LOG}/pick.rows"
        while [ $# -gt 0 ]; do
            [ "$1" = "--value-column" ] && column="$2"
            shift
        done
        [ "${PICK_RC:-0}" -eq 0 ] || return "${PICK_RC}"
        awk -F '\t' -v row="$((${PICK_ROW:-1} + 1))" -v col="${column}" 'NR == row { print $col }' "${LOG}/pick.rows"
    }
fi
source "${REPO_ROOT}/shell/gpg.sh"
source "${REPO_ROOT}/shell/gpg-management.sh"
PRELUDE

# run <shell> <command line> [NAME=value...] — a fresh shell with the stubs.
# Sets OUT (stdout only), ERR (stderr only) and RC.
run() {
    local shell_name="$1" body="$2" flags
    shift 2
    case "${shell_name}" in
        bash) flags="--norc --noprofile" ;;
        *)    flags="-f" ;;
    esac
    rm -rf "${LOG}"
    mkdir -p "${LOG}"
    # shellcheck disable=SC2086
    OUT="$(env -i HOME="${work}/home" GNUPGHOME="${work}/gnupg" PATH="${work}/bin:${PATH}" \
        TMPDIR="${work}" LOG="${LOG}" REPO_ROOT="${REPO_ROOT}" NOBIN="${work}/nobin" "$@" \
        "$(command -v "${shell_name}")" ${flags} -c 'source "$1"; eval "$2"' \
        wb-test "${work}/prelude.sh" "${body}" 2>"${work}/stderr" </dev/null)"
    RC=$?
    ERR="$(command cat "${work}/stderr")"
}

# check <label> <condition...> — the condition is run as a command.
check() {
    local label="$1"
    shift
    if "$@"; then
        ok "${label}"
    else
        fail "${label} (rc ${RC}); stdout:"
        printf '%s\n' "${OUT}" | sed 's/^/        /'
        echo "      stderr:"
        printf '%s\n' "${ERR}" | sed 's/^/        /'
    fi
}
contains() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }
lacks()    { ! contains "$1" "$2"; }
is()       { [[ "$1" == "$2" ]]; }

SHELLS="bash"
if command -v zsh &>/dev/null; then
    SHELLS="bash zsh"
elif [[ -n "${CI:-}" ]]; then
    fail "zsh is not installed; the zsh checks did not run"
else
    echo "SKIP: zsh not installed — zsh checks not run"
fi

for sh in ${SHELLS}; do
    # One signing subkey, and the pick chooses it.
    run "${sh}" 'gpg-pick-signing-key' PICK_ROW=1
    check "${sh}: the picked subkey's long ID is printed" is "${OUT}" "${SUBKEY}"
    check "${sh}: ... and the exit status is 0" test "${RC}" -eq 0
    check "${sh}: ... the list holds the signing subkey, not the encryption one" \
        test "$(grep -c "${SUBKEY}" "${LOG}/pick.rows")" -eq 1 -a "$(grep -c CCCCCCCCCCCCCC52 "${LOG}/pick.rows")" -eq 0
    check "${sh}: ... and stdout holds only the key ID, no log lines" lacks "${OUT}" "["

    # No gpg: the function was defined while gpg was on PATH, then gpg goes.
    run "${sh}" 'PATH="${NOBIN}"; gpg-pick-signing-key'
    check "${sh}: no gpg: exits 1" test "${RC}" -eq 1
    check "${sh}: ... prints nothing on stdout" is "${OUT}" ""
    check "${sh}: ... and says gpg is not installed, on stderr" contains "${ERR}" "gpg is not installed"

    # A keyring with nothing to sign with.
    run "${sh}" 'gpg-pick-signing-key' KEYRING=nosign
    check "${sh}: no [S] subkey: exits 1" test "${RC}" -eq 1
    check "${sh}: ... names gpg-create-key" contains "${ERR}" "gpg-create-key"
    check "${sh}: ... prints nothing on stdout" is "${OUT}" ""
    check "${sh}: ... and never opens the picker" test ! -e "${LOG}/pick.rows"

    run "${sh}" 'gpg-pick-signing-key' KEYRING=empty
    check "${sh}: an empty keyring: exits 1" test "${RC}" -eq 1
    check "${sh}: ... naming gpg-create-key" contains "${ERR}" "gpg-create-key"

    # workbench_pick's codes pass through.
    run "${sh}" 'gpg-pick-signing-key' PICK_RC=3
    check "${sh}: no terminal (workbench_pick 3): returns 3" test "${RC}" -eq 3
    check "${sh}: ... with nothing on stdout" is "${OUT}" ""

    run "${sh}" 'gpg-pick-signing-key' PICK_RC=1
    check "${sh}: the user gives up (workbench_pick 1): returns 1" test "${RC}" -eq 1
    check "${sh}: ... with nothing on stdout" is "${OUT}" ""

    # Without workbench_pick: a typed key ID.
    run "${sh}" 'gpg-pick-signing-key' PICKER=0 PROMPT_ANSWER="${SUBKEY}"
    check "${sh}: without workbench_pick, a listed key ID is printed" is "${OUT}" "${SUBKEY}"
    check "${sh}: ... with exit status 0" test "${RC}" -eq 0
    check "${sh}: ... and the list went to stderr" contains "${ERR}" "${SUBKEY}"

    run "${sh}" 'gpg-pick-signing-key' PICKER=0 PROMPT_ANSWER=ZZZZZZZZZZZZZZZZ
    check "${sh}: ... a key ID that isn't listed returns 2" test "${RC}" -eq 2
    check "${sh}: ... with nothing on stdout" is "${OUT}" ""

    run "${sh}" 'gpg-pick-signing-key' PICKER=0 PROMPT_ANSWER=q
    check "${sh}: ... q gives up with 1" test "${RC}" -eq 1

    run "${sh}" 'gpg-pick-signing-key' PICKER=0 TEST_TTY=0
    check "${sh}: ... with no terminal returns 3" test "${RC}" -eq 3
    check "${sh}: ... with nothing on stdout" is "${OUT}" ""

    # The move out of gpg-management.sh: the push commands still find it.
    run "${sh}" 'type _gpg_pick_signing_key >/dev/null 2>&1 && echo defined'
    check "${sh}: _gpg_pick_signing_key is still defined for the push commands" is "${OUT}" "defined"
done

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
fi
echo "${FAILED} of ${check_no} checks FAILED."
exit 1
