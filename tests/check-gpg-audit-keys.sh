#!/usr/bin/env bash
# tests/check-gpg-audit-keys.sh — workbench-gpg
# Plain bash, numbered OK:/FAIL: checks, no framework.
#
# gpg-audit-keys, in bash and zsh, against real keys generated in batch mode
# in throwaway keyrings, plus the verdict function against a table of
# algorithm, bits and curve. Kyber keys and smartcard keys can't be made
# everywhere, so those two come from a stub gpg.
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
work="$(mktemp -d /tmp/wbga.XXXXXX)"
cleanup() {
    local dir
    for dir in "${work}"/main "${work}"/other "${work}"/sound "${work}"/empty; do
        GNUPGHOME="${dir}" gpgconf --kill all >/dev/null 2>&1
        GNUPGHOME="${dir}" gpgconf --remove-socketdir >/dev/null 2>&1
    done
    rm -rf "${work}"
}
trap cleanup EXIT
mkdir -p "${work}/main" "${work}/other" "${work}/sound" "${work}/empty" "${work}/home" \
    "${work}/tmp" "${work}/bin"
chmod 700 "${work}/main" "${work}/other" "${work}/sound" "${work}/empty"

# ── The keys ────────────────────────────────────────────────────────────────

# g <keyring> <gpg args...>
g() {
    local ring="$1"
    shift
    HOME="${work}/home" GNUPGHOME="${work}/${ring}" \
        gpg --batch --pinentry-mode loopback --passphrase '' "$@" 2>>"${work}/gpg.err"
}
# new_key <keyring> <uid> <algo> — prints the new primary fingerprint.
new_key() {
    g "$1" --quick-generate-key "$2" "$3" cert never >/dev/null
    g "$1" --list-keys --with-colons "=$2" | awk -F: '/^fpr/ { print $10; exit }'
}
add_sub() { g "$1" --quick-add-key "$2" "$3" "$4" "$5" >/dev/null; }
# sub_fpr <keyring> <primary> <n> — the fingerprint of the nth subkey.
sub_fpr() {
    g "$1" --list-keys --with-colons "$2" \
        | awk -F: -v n="$3" '/^sub/ { i++ } /^fpr/ && i == n { print $10; exit }'
}
key_id() { printf '%s' "${1: -16}"; }

# The shape gpg-create-key makes.
ED="$(new_key main 'Ed Owner <ed@example.com>' ed25519)"
add_sub main "${ED}" ed25519 sign 2y
add_sub main "${ED}" cv25519 encr 2y

RSA="$(new_key main 'Rsa Owner <rsa@example.com>' rsa3072)"
add_sub main "${RSA}" rsa3072 sign 2y       # 1: ok
add_sub main "${RSA}" rsa3072 encr 2y       # 2: ok
add_sub main "${RSA}" rsa3072 sign seconds=1   # 3: expired
add_sub main "${RSA}" rsa3072 sign 2y       # 4: revoked
add_sub main "${RSA}" rsa3072 sign 30d      # 5: renew
add_sub main "${RSA}" dsa2048 sign 2y       # 6: weak
printf 'key 4\nrevkey\ny\n0\n\ny\nsave\n' \
    | HOME="${work}/home" GNUPGHOME="${work}/main" gpg --no-tty --pinentry-mode loopback --passphrase '' \
        --command-fd 0 --status-fd 1 --edit-key "${RSA}" >/dev/null 2>>"${work}/gpg.err"

OTHER="$(new_key other 'Someone Else <else@example.com>' ed25519)"
add_sub other "${OTHER}" cv25519 encr 2y
g other --armor --export "${OTHER}" > "${work}/other.asc"
g main --import "${work}/other.asc"

SOUND="$(new_key sound 'Sound Owner <sound@example.com>' rsa3072)"
add_sub sound "${SOUND}" rsa3072 encr 2y
add_sub sound "${SOUND}" nistp384 sign 2y

sleep 2   # past the seconds=1 expiry

if [[ -z "${ED}" || -z "${RSA}" || -z "${OTHER}" || -z "${SOUND}" ]]; then
    fail "could not generate the test keys:"
    sed 's/^/        /' "${work}/gpg.err"
    echo "${FAILED} of ${check_no} checks FAILED."
    exit 1
fi

# ── The shell under test ────────────────────────────────────────────────────

cat > "${work}/prelude.sh" <<'PRELUDE'
_wb_declare_availability() { :; }
_wb_alias_availability() { :; }
log_info()  { echo "[INFO] $*"; }
log_warn()  { echo "[WARN] $*"; }
log_error() { echo "[ERROR] $*"; }
if [ "${TABLE:-0}" = 1 ]; then
    workbench_table() { echo "[workbench_table $*]"; command cat; }
fi
if [ "${SSH_AUDIT:-0}" = 1 ]; then
    ssh-audit-keys() { :; }
fi
source "${REPO_ROOT}/shell/gpg-management.sh"
PRELUDE

SH=bash
RING=main
# run <body> [NAME=value...] — a fresh ${SH} on keyring ${RING}. Sets OUT, RC.
run() {
    local body="$1" flags
    shift
    case "${SH}" in
        bash) flags="--norc --noprofile" ;;
        *)    flags="-f" ;;
    esac
    # shellcheck disable=SC2086
    OUT="$(env -i HOME="${work}/home" GNUPGHOME="${work}/${RING}" PATH="${PATH}" \
        TMPDIR="${work}/tmp" XDG_RUNTIME_DIR="${work}/tmp" REPO_ROOT="${REPO_ROOT}" "$@" \
        "$(command -v "${SH}")" ${flags} -c 'source "$1"; eval "$2"' \
        wb-test "${work}/prelude.sh" "${body}" 2>&1 </dev/null)"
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
# row <fingerprint> — the table row for that key or subkey.
row() { awk -F '\t' -v id="$(key_id "$1")" '$1 == id' <<< "${OUT}"; }
# row_is <fingerprint> <part> <verdict> <algo>
row_is() {
    local got
    got="$(row "$1" | awk -F '\t' '{ print $2 " " $3 " " $4 }')"
    [[ "${got}" == "$2 $3 $4" ]]
}

audit_checks() {
    local line

    RING=main
    run 'gpg-audit-keys'
    check "${SH}: flagged keys give exit 1" test "${RC}" -eq 1
    check "${SH}: the header names the columns" contains "${OUT}" "KEY ID	PART	VERDICT	ALGO	EXPIRES	UID	NOTE"
    check "${SH}: ed25519 primary is rotate" row_is "${ED}" primary rotate ed25519
    check "${SH}: ed25519 signing subkey is rotate" row_is "$(sub_fpr main "${ED}" 1)" sign rotate ed25519
    line="$(row "$(sub_fpr main "${ED}" 2)")"
    check "${SH}: cv25519 encryption subkey is rotate" contains "${line}" "encr	rotate	cv25519"
    check "${SH}: ... with the exposure note" contains "${line}" "exposed now"
    check "${SH}: ... explained under the table" contains "${OUT}" "exposed now: what is encrypted to that key today"
    check "${SH}: a signing subkey has no exposure note" lacks "$(row "$(sub_fpr main "${ED}" 1)")" "exposed"
    check "${SH}: a row carries the key's UID" contains "${line}" "Ed Owner <ed@example.com>"
    check "${SH}: RSA-3072 primary is ok" row_is "${RSA}" primary ok rsa3072
    check "${SH}: a primary with no expiry says never" contains "$(row "${RSA}")" "never"
    check "${SH}: RSA-3072 signing subkey is ok" row_is "$(sub_fpr main "${RSA}" 1)" sign ok rsa3072
    check "${SH}: RSA-3072 encryption subkey is ok" row_is "$(sub_fpr main "${RSA}" 2)" encr ok rsa3072
    line="$(row "$(sub_fpr main "${RSA}" 3)")"
    check "${SH}: an expired subkey is retired" contains "${line}" "sign	retired	rsa3072"
    check "${SH}: ... and says expired" contains "${line}" "expired"
    line="$(row "$(sub_fpr main "${RSA}" 4)")"
    check "${SH}: a revoked subkey is retired" contains "${line}" "sign	retired	rsa3072"
    check "${SH}: ... and says revoked" contains "${line}" "revoked"
    line="$(row "$(sub_fpr main "${RSA}" 5)")"
    check "${SH}: a subkey expiring in 30 days gets a renew note" contains "${line}" "renew: gpg-extend-expiry"
    check "${SH}: a DSA subkey is weak" row_is "$(sub_fpr main "${RSA}" 6)" sign weak dsa2048
    check "${SH}: other people's keys are left out" lacks "${OUT}" "Someone Else"
    check "${SH}: the summary counts each verdict" contains "${OUT}" "4 ok, 3 rotate, 1 weak, 2 retired"
    check "${SH}: next steps: a flagged primary needs a new key" contains "${OUT}" "$(key_id "${ED}")  Ed Owner <ed@example.com>: the primary key is flagged"
    check "${SH}: ... and gets no subkey command" lacks "${OUT}" "--quick-add-key ${ED}"
    check "${SH}: next steps: retire the flagged subkey of a sound key" \
        contains "${OUT}" "gpg --quick-set-expire ${RSA} seconds=1 $(sub_fpr main "${RSA}" 6)"
    check "${SH}: ... without adding one where an ok subkey of that use exists" lacks "${OUT}" "--quick-add-key ${RSA}"
    check "${SH}: no ssh line without ssh-audit-keys" lacks "${OUT}" "ssh-audit-keys"
    check "${SH}: no temporary folder is left behind" test -z "$(find "${work}/tmp" -name 'wb-gpg.*')"

    run 'gpg-audit-keys --all'
    check "${SH}: --all adds the public-only key" row_is "${OTHER}" primary rotate ed25519
    check "${SH}: ... marked public only" contains "$(row "${OTHER}")" "public only"
    check "${SH}: ... counted in the summary" contains "${OUT}" "4 ok, 5 rotate, 1 weak, 2 retired"
    check "${SH}: ... with advice to ask its owner" contains "${OUT}" "are not yours"
    check "${SH}: ... and no command to change it" lacks "${OUT}" "${OTHER}"

    run 'gpg-audit-keys' TABLE=1 SSH_AUDIT=1
    check "${SH}: the table goes through workbench_table" contains "${OUT}" "[workbench_table --title-columns 2]"
    check "${SH}: the last line names ssh-audit-keys when it is loaded" \
        test "$(tail -n 1 <<< "${OUT}")" = "SSH keys: run ssh-audit-keys"

    RING=sound
    run 'gpg-audit-keys'
    check "${SH}: only RSA-3072 and P-384 keys give exit 0" test "${RC}" -eq 0
    check "${SH}: ... with the summary" contains "${OUT}" "3 ok, 0 rotate, 0 weak"
    check "${SH}: ... no retired count" lacks "${OUT}" "retired"
    check "${SH}: ... no next steps" lacks "${OUT}" "Next steps"
    check "${SH}: ... and no NOTE column" lacks "${OUT}" "NOTE"
    check "${SH}: ... nor the exposure line" lacks "${OUT}" "exposed now"

    RING=empty
    run 'gpg-audit-keys'
    check "${SH}: an empty keyring is not flagged" test "${RC}" -eq 0
    run 'gpg-audit-keys --all'
    check "${SH}: ... nor with --all" test "${RC}" -eq 0

    run 'gpg-audit-keys --bogus'
    check "${SH}: an unknown option is exit 2" test "${RC}" -eq 2
}

# The verdict function: algorithm, bits, curve -> verdict and name.
VERDICTS='1 1024  - weak rsa1024
1 2047  - weak rsa2047
1 2048  - rotate rsa2048
3 3071  - rotate rsa3071
1 3072  - ok rsa3072
2 4096  - ok rsa4096
17 2048 - weak dsa2048
17 4096 - weak dsa4096
16 4096 - weak elg4096
20 4096 - weak elg4096
22 255  ed25519 rotate ed25519
18 255  cv25519 rotate cv25519
22 456  ed448 rotate ed448
18 448  cv448 rotate cv448
19 256  nistp256 rotate nistp256
19 384  nistp384 ok nistp384
18 521  nistp521 ok nistp521
19 256  brainpoolP256r1 rotate brainpoolP256r1
19 384  brainpoolP384r1 ok brainpoolP384r1
19 512  brainpoolP512r1 ok brainpoolP512r1
19 256  secp256k1 rotate secp256k1
8 768   ky768_bp256 ok ky768_bp256
8 1024  - ok kyber1024'

verdict_checks() {
    local algo bits curve want name got
    RING=empty
    while read -r algo bits curve want name; do
        [[ "${curve}" == "-" ]] && curve=""
        run "printf '%s\\t%s\\t%s\\tprimary\\n' '${algo}' '${bits}' '${curve}' | _gpg_audit_policy"
        got="$(awk -F '\t' '{ print $1 " " $2 }' <<< "${OUT}")"
        check "${SH}: algorithm ${algo}, ${bits} bits ${curve:+${curve} }is ${want}" test "${got}" = "${want} ${name}"
    done <<< "${VERDICTS}"

    run "printf '18\\t448\\tcv448\\tencr\\tkept\\n' | _gpg_audit_policy"
    check "${SH}: a 448-bit curve is marked lower priority, and later fields pass through" \
        test "${OUT}" = "rotate	cv448	448-bit curve; lower priority	kept"
}

# A card key, a Kyber subkey, a stub primary and an expired primary: a stub
# gpg supplies the listings.
cat > "${work}/bin/gpg" <<'STUB'
#!/bin/sh
case "$*" in
    *--list-secret-keys*) command cat <<'COLONS'
sec:u:255:22:AAAAAAAAAAAAAAA1:1765756800:::u:::cC:::#::ed25519:::0:
fpr:::::::::AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA1:
ssb:u:768:8:AAAAAAAAAAAAAAE1:1765756800::::::e:::D2760001240103040006::ky768_bp256:
fpr:::::::::AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAE1:
ssb:u:256:19:AAAAAAAAAAAAAA51:1765756800::::::s:::+::nistp256:
fpr:::::::::AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA51:
sec:e:4096:1:BBBBBBBBBBBBBBB2:1500000000:1600000000::u:::c:::+:::::0:
fpr:::::::::BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB2:
ssb:u:4096:1:BBBBBBBBBBBBBB52:1500000000::::::s:::+:::::
fpr:::::::::BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB52:
COLONS
        ;;
    *) command cat <<'COLONS'
pub:u:255:22:AAAAAAAAAAAAAAA1:1765756800:::u:::cC:::::ed25519:::0:
fpr:::::::::AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA1:
uid:u::::1765756800::H1::Card Owner <card@example.com>::::::::::0:
sub:u:768:8:AAAAAAAAAAAAAAE1:1765756800::::::e:::::ky768_bp256:
fpr:::::::::AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAE1:
sub:u:256:19:AAAAAAAAAAAAAA51:1765756800::::::s:::::nistp256:
fpr:::::::::AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA51:
pub:e:4096:1:BBBBBBBBBBBBBBB2:1500000000:1600000000::u:::c::::::::0:
fpr:::::::::BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB2:
uid:e::::1500000000::H2::Old Owner <old@example.com>::::::::::0:
sub:u:4096:1:BBBBBBBBBBBBBB52:1500000000::::::s::::::::
fpr:::::::::BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB52:
COLONS
        ;;
esac
STUB
chmod +x "${work}/bin/gpg"

stub_checks() {
    local line
    RING=empty
    run 'gpg-audit-keys' PATH="${work}/bin:${PATH}"
    check "${SH}: a stub primary key shows offline" contains "$(row AAAAAAAAAAAAAAA1)" "offline"
    line="$(row AAAAAAAAAAAAAAE1)"
    check "${SH}: a Kyber composite subkey is ok" contains "${line}" "encr	ok	ky768_bp256"
    check "${SH}: a key on a card shows card" contains "${line}" "card"
    check "${SH}: the subkeys of an expired primary are retired" \
        contains "$(row BBBBBBBBBBBBBB52)" "sign	retired	rsa4096"
    check "${SH}: a flagged primary is listed, not its subkey" contains "${OUT}" "1 ok, 2 rotate, 0 weak, 2 retired"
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

for SH in ${SHELLS}; do
    audit_checks
    verdict_checks
    stub_checks
done

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
fi
echo "${FAILED} of ${check_no} checks FAILED."
exit 1
