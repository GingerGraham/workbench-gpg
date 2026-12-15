#!/usr/bin/env bash
# tests/check-gpg-key-collect.sh — workbench-gpg
# Plain bash, numbered OK:/FAIL: checks, no framework.
#
# Guards the signing-key lists that gpg-push-github / gpg-push-gitlab
# (_gpg_collect_signing_keys) and gpg-list-signing-keys print, in BOTH bash
# and zsh. Under zsh, a bare `local x` re-declared inside a loop prints
# "x=value" to stdout; _gpg_collect_signing_keys' output is captured, so
# those lines became extra menu entries (13 "keys" for 4 real ones).
# workbench-core docs/decisions-log.md D157.
#
# A fake gpg replays a four-key keyring: key 1 has two UIDs, a signing and
# an encryption subkey; key 2 has a signing and an auth subkey; keys 3 and 4
# have one signing subkey each. Expected: exactly four signing keys.
set -uo pipefail

SCRIPT_DIR="$(builtin cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
REPO_ROOT="$(builtin cd -- "${SCRIPT_DIR}/.." >/dev/null 2>&1 && pwd)"
GPG_SH="${REPO_ROOT}/shell/gpg.sh"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

work="$(mktemp -d "${TMPDIR:-/tmp}/wb-gpg-collect.XXXXXX")"
trap 'rm -rf "${work}"' EXIT

cat > "${work}/gpg" <<'GPG_EOF'
#!/bin/sh
# Fake gpg: ignores its arguments and prints a --with-colons secret keyring.
cat <<'COLONS'
sec:u:255:22:AAAAAAAAAAAAAAA1:1765756800:::u:::cC:::+:::ed25519:::0:
fpr:::::::::AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA1:
uid:u::::1765756800::H1::Test User <one@example.com>::::::::::0:
uid:u::::1765756800::H2::Test User (Work) <two@example.com>::::::::::0:
ssb:u:255:22:AAAAAAAAAAAAAA51:1765756800:1828483200:::::s:::+:::ed25519::
fpr:::::::::AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA51:
ssb:u:255:18:AAAAAAAAAAAAAAE1:1765756800:1828483200:::::e:::+:::cv25519::
sec:u:255:22:BBBBBBBBBBBBBBB2:1755043200:::u:::cC:::+:::ed25519:::0:
uid:u::::1755043200::H3::Test User (Personal) <p@example.com>::::::::::0:
ssb:u:255:22:BBBBBBBBBBBBBB52:1755043200:1943740800:::::s:::+:::ed25519::
ssb:u:255:22:BBBBBBBBBBBBBBA2:1755043200:1943740800:::::a:::+:::ed25519::
sec:u:255:22:CCCCCCCCCCCCCCC3:1755043200:::u:::cC:::+:::ed25519:::0:
uid:u::::1755043200::H4::Test User (Org) <c@example.com>::::::::::0:
ssb:u:255:22:CCCCCCCCCCCCCC53:1755043200:1943740800:::::s:::+:::ed25519::
sec:u:255:22:DDDDDDDDDDDDDDD4:1755388800:::u:::cC:::+:::ed25519:::0:
uid:u::::1755388800::H5::Test User (Org GitHub) <g@example.com>::::::::::0:
ssb:u:255:22:DDDDDDDDDDDDDD54:1755388800:1944086400:::::s:::+:::ed25519::
COLONS
GPG_EOF
chmod +x "${work}/gpg"

cat > "${work}/stubs.sh" <<'STUBS'
_wb_declare_availability() { :; }
_wb_alias_availability() { :; }
workbench_alias_define() { :; }
log_info()  { :; }
log_warn()  { :; }
log_error() { :; }
log_debug() { :; }
STUBS

# run_in <shell> <function> — source the stubs and gpg.sh in a fresh <shell>
# with the fake gpg first on PATH, call <function>, print its stdout.
run_in() {
    local shell_name="$1" fn="$2"
    PATH="${work}:${PATH}" STUBS="${work}/stubs.sh" GPG_SH="${GPG_SH}" FN="${fn}" \
        "${shell_name}" -c 'source "${STUBS}"; source "${GPG_SH}"; "${FN}"' < /dev/null 2>/dev/null
}

# check_shell <shell> — the assertions, for one shell.
check_shell() {
    local sh="$1" out rows good stray

    out="$(run_in "${sh}" _gpg_collect_signing_keys)"
    rows="$(printf '%s\n' "${out}" | grep -c .)"
    good="$(printf '%s\n' "${out}" | grep -cE '^[0-9A-F]{16}	.+\[(expires: [0-9]{4}-[0-9]{2}-[0-9]{2}|no expiry)\]$')"
    if [[ "${rows}" -eq 4 && "${good}" -eq 4 ]]; then
        ok "${sh}: _gpg_collect_signing_keys prints exactly 4 '<keyid><TAB><label>' rows"
    else
        fail "${sh}: _gpg_collect_signing_keys printed ${rows} rows, ${good} well-formed (want 4 and 4):"
        printf '%s\n' "${out}" | sed 's/^/        /'
    fi

    local ids
    ids="$(printf '%s\n' "${out}" | cut -f1 | tr '\n' ' ')"
    if [[ "${ids}" == "AAAAAAAAAAAAAA51 BBBBBBBBBBBBBB52 CCCCCCCCCCCCCC53 DDDDDDDDDDDDDD54 " ]]; then
        ok "${sh}: the rows are the four signing subkeys, in keyring order"
    else
        fail "${sh}: unexpected key IDs: ${ids}"
    fi

    out="$(run_in "${sh}" gpg-list-signing-keys)"
    stray="$(printf '%s\n' "${out}" | grep -cE '^[A-Za-z_][A-Za-z0-9_]*=')"
    if [[ "${stray}" -eq 0 && "$(printf '%s\n' "${out}" | grep -c 'Key ID:')" -eq 4 ]]; then
        ok "${sh}: gpg-list-signing-keys shows 4 keys and no stray 'name=value' lines"
    else
        fail "${sh}: gpg-list-signing-keys output is wrong (${stray} stray lines):"
        printf '%s\n' "${out}" | sed 's/^/        /'
    fi
}

check_shell bash

# zsh is where the bug lives. Install it on a CI Linux runner that lacks it
# (the structural-tests job does not install it), the way
# check-clean-shell.sh does (D95). Locally, a missing zsh is a skip.
if ! command -v zsh >/dev/null 2>&1 && [[ -n "${CI:-}" ]] && command -v apt-get >/dev/null 2>&1; then
    sudo -n apt-get update -q >/dev/null 2>&1 && sudo -n apt-get install -y -q zsh >/dev/null 2>&1
fi
if command -v zsh >/dev/null 2>&1; then
    check_shell zsh
elif [[ -n "${CI:-}" ]]; then
    fail "zsh is not installed and could not be installed; the zsh checks did not run"
else
    ok "zsh not installed locally — zsh checks skipped (they run in CI)"
fi

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
else
    echo "${FAILED} of ${check_no} checks failed."
    exit 1
fi
