#!/usr/bin/env bash
# tests/check-gpg-stub-primary.sh — workbench-gpg
# Plain bash, numbered OK:/FAIL: checks, no framework.
#
# The commands that need the master key notice when only a stub of it is here
# (sec#), and carry on when it is present. bash and zsh, against a real key
# generated in throwaway keyrings.
#
# Never touches ~/.gnupg: HOME and GNUPGHOME point at temporary folders.
#
# SC2016: the case bodies are single-quoted on purpose; the clean shell
# expands them, not this one.
# SC2329: the condition helpers are run by check() and trap, as arguments.
# shellcheck disable=SC2016,SC2329
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

if ! command -v gpg &>/dev/null; then
    echo "SKIP: gpg not installed"
    exit 0
fi

# Under /tmp, not $TMPDIR: the agent's socket path has a short limit, and
# macOS's $TMPDIR uses most of it.
work="$(mktemp -d /tmp/wbsp.XXXXXX)"
cleanup() {
    local dir
    for dir in "${work}"/ring-*; do
        GNUPGHOME="${dir}" gpgconf --kill all >/dev/null 2>&1
        GNUPGHOME="${dir}" gpgconf --remove-socketdir >/dev/null 2>&1
    done
    rm -rf "${work}"
}
trap cleanup EXIT
mkdir -p "${work}/home" "${work}/tmp" "${work}/bin"

# The commands under test leave the passphrase to pinentry. These keys have
# none, so answer that here; a real prompt would hang the suite.
printf '#!/bin/sh\nexec "%s" --pinentry-mode loopback --passphrase "" "$@"\n' \
    "$(command -v gpg)" > "${work}/bin/gpg"
chmod +x "${work}/bin/gpg"

# ── The keys ────────────────────────────────────────────────────────────────

# new_ring <name> — an empty keyring at ${work}/ring-<name>. Its agent has no
# pinentry, so nothing can ever open a dialog on the machine running the suite.
new_ring() {
    mkdir -p "${work}/ring-$1" && chmod 700 "${work}/ring-$1"
    echo "pinentry-program ${work}/no-pinentry" > "${work}/ring-$1/gpg-agent.conf"
}
# g <name> <gpg args...>
g() {
    local ring="$1"
    shift
    HOME="${work}/home" GNUPGHOME="${work}/ring-${ring}" \
        gpg --batch --pinentry-mode loopback --passphrase '' "$@" 2>>"${work}/gpg.err"
}
# listing <name> — the secret key records, with their token field (15).
listing() { g "$1" --list-secret-keys --with-colons "${FPR}"; }
# token <name> — field 15 of the sec record.
token() { listing "$1" | awk -F: '$1 == "sec" { print $15 }'; }
# state <name> — changes when any key or subkey is added, expired or removed.
state() { listing "$1" | awk -F: '$1 == "sec" || $1 == "ssb" { print $1, $5, $7, $15 }'; }
subkeys() { listing "$1" | awk -F: '$1 == "ssb" { n++ } END { print n + 0 }'; }

new_ring source
g source --quick-generate-key 'Stub Owner <stub@example.com>' ed25519 cert 1y >/dev/null
FPR="$(g source --list-keys --with-colons | awk -F: '/^fpr/ { print $10; exit }')"
g source --quick-add-key "${FPR}" ed25519 sign 1y >/dev/null
g source --quick-add-key "${FPR}" cv25519 encr 1y >/dev/null
SUB="$(g source --list-keys --with-colons "${FPR}" \
    | awk -F: '/^sub/ { want = 1 } /^fpr/ && want { print $10; exit }')"
g source --armor --export-secret-keys "${FPR}" > "${work}/full.asc"
g source --armor --export-secret-subkeys "${FPR}" > "${work}/subkeys.asc"

new_ring stub
g stub --import "${work}/subkeys.asc"

if [[ -z "${FPR}" || -z "${SUB}" || "$(token stub)" != "#" || "$(token source)" != "+" ]]; then
    fail "could not build the test keyrings:"
    sed 's/^/        /' "${work}/gpg.err"
    echo "${FAILED} of ${check_no} checks FAILED."
    exit 1
fi

# ── The shell under test ────────────────────────────────────────────────────

# _read_prompt answers from stdin, one line per prompt.
cat > "${work}/prelude.sh" <<'PRELUDE'
_wb_declare_availability() { :; }
_wb_alias_availability() { :; }
log_info()  { echo "[INFO] $*"; }
log_warn()  { echo "[WARN] $*"; }
log_error() { echo "[ERROR] $*"; }
_str_lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
_read_prompt() {
    local _rp_answer=""
    IFS= read -r _rp_answer
    eval "$2=\${_rp_answer}"
}
source "${REPO_ROOT}/shell/gpg-management.sh"
PRELUDE

SH=bash
RING=stub
# run <body> [<stdin>] — a fresh ${SH} on keyring ${RING}. Sets OUT, RC.
run() {
    local body="$1" input="${2:-}" flags
    case "${SH}" in
        bash) flags="--norc --noprofile" ;;
        *)    flags="-f" ;;
    esac
    # shellcheck disable=SC2086
    OUT="$(printf '%s' "${input}" | env -i HOME="${work}/home" \
        GNUPGHOME="${work}/ring-${RING}" PATH="${work}/bin:${PATH}" TMPDIR="${work}/tmp" \
        REPO_ROOT="${REPO_ROOT}" FPR="${FPR}" SUB="${SUB}" \
        "$(command -v "${SH}")" ${flags} -c 'source "$1"; eval "$2"' \
        wb-test "${work}/prelude.sh" "${body}" 2>&1)"
    RC=$?
}

show() { printf '%s\n' "${OUT}" | sed 's/^/        /'; }
check() {
    local label="$1"
    shift
    if "$@"; then
        ok "${label}"
    else
        fail "${label} (rc ${RC}); output:"
        show
    fi
}
contains() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }
lacks()    { ! contains "$1" "$2"; }

ABSENT="Master secret key is not present locally (sec#)"

# refuses <command line> <text it prints only once past the check>
refuses() {
    local name="${1%% *}" before
    before="$(state stub)"
    RING=stub
    run "$1"
    check "${SH}: ${name} fails on a stub primary" test "${RC}" -eq 1
    check "${SH}: ${name} says the master key is absent" contains "${OUT}" "${ABSENT}"
    check "${SH}: ${name} goes no further" lacks "${OUT}" "$2"
    check "${SH}: ${name} changes nothing" test "$(state stub)" = "${before}"
}

# proceeds <command line>
proceeds() {
    local name="${1%% *}"
    run "$1"
    check "${SH}: ${name} succeeds with the master key present" test "${RC}" -eq 0
    check "${SH}: ${name} does not call it absent" lacks "${OUT}" "sec#)"
}

stub_checks() {
    local before

    refuses 'gpg-add-subkey "${FPR}" sign 1y' "Adding sign subkey"
    refuses 'gpg-extend-expiry "${FPR}" 2y' "Extending expiry"
    refuses 'gpg-rotate-subkey "${FPR}" "${SUB}" sign 2y' "Setting subkey"

    before="$(state stub)"
    RING=stub
    run 'gpg-remove-master "${FPR}"' $'y\nyes\n'
    check "${SH}: gpg-remove-master returns 0 on a stub primary" test "${RC}" -eq 0
    check "${SH}: gpg-remove-master says it is already absent" contains "${OUT}" "already absent"
    check "${SH}: gpg-remove-master asks nothing" lacks "${OUT}" "BEFORE YOU CONTINUE"
    check "${SH}: gpg-remove-master changes nothing" test "$(state stub)" = "${before}"
}

# The same commands on a copy of the whole key, then removal of its master.
present_checks() {
    local count

    RING="full-${SH}"
    new_ring "${RING}"
    g "${RING}" --import "${work}/full.asc"

    count="$(subkeys "${RING}")"
    proceeds 'gpg-add-subkey "${FPR}" sign 1y'
    check "${SH}: the subkey was added" test "$(subkeys "${RING}")" -eq $((count + 1))
    proceeds 'gpg-extend-expiry "${FPR}" 2y'
    count="$(subkeys "${RING}")"
    proceeds 'gpg-rotate-subkey "${FPR}" "${SUB}" sign 2y'
    check "${SH}: a replacement subkey was added" test "$(subkeys "${RING}")" -eq $((count + 1))

    run 'gpg-remove-master "${FPR}"' $'y\nyes\n'
    check "${SH}: gpg-remove-master succeeds with the master key present" test "${RC}" -eq 0
    check "${SH}: only a stub of the master key is left" test "$(token "${RING}")" = "#"
}

# The structural-tests job doesn't install zsh, so install it on a CI Linux
# runner.
if ! command -v zsh >/dev/null 2>&1 && [[ -n "${CI:-}" ]] && command -v apt-get >/dev/null 2>&1; then
    sudo -n apt-get update -q >/dev/null 2>&1 && sudo -n apt-get install -y -q zsh >/dev/null 2>&1
fi

if command -v zsh >/dev/null 2>&1; then
    SHELLS="bash zsh"
else
    SHELLS="bash"
    if [[ -n "${CI:-}" ]]; then
        fail "zsh is not installed; the zsh checks did not run"
    else
        echo "SKIP: zsh not installed — zsh checks not run"
    fi
fi

for SH in ${SHELLS}; do
    stub_checks
    present_checks
done

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
fi
echo "${FAILED} of ${check_no} checks FAILED."
exit 1
