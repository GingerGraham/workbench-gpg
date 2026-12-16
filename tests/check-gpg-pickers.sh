#!/usr/bin/env bash
# tests/check-gpg-pickers.sh — workbench-gpg
# Plain bash, numbered OK:/FAIL: checks, no framework.
#
# Guards the choosing of a key or a vault item, in bash and zsh:
#   - gpg-import-bitwarden / gpg-import-1password never import one of several
#     matches without being told which, and read the note by ID;
#   - _gpg_prompt_key_id prints a fingerprint, and every command that calls it
#     stops before any other gpg call when no key is chosen (gpg reads an
#     empty key ID as "every key");
#   - the push commands pick a signing key.
#
# gpg, bw, op and gh are stubs, and workbench_pick is a stand-in that records
# what it was asked and answers with PICK_ROW (or gives up with PICK_RC).
# Nothing here reaches a real vault or keyring.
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

if ! command -v python3 &>/dev/null; then
    echo "SKIP: python3 not installed (the vault functions need it)"
    exit 0
fi

work="$(mktemp -d "${TMPDIR:-/tmp}/wb-gpg-pickers.XXXXXX")"
trap 'rm -rf "${work}"' EXIT
mkdir -p "${work}/bin" "${work}/home" "${work}/gnupg" "${work}/log"
LOG="${work}/log"

FPR1="1111111111111111111111111111111111111111"
FPR2="2222222222222222222222222222222222222222"

# ── Stubs on PATH ───────────────────────────────────────────────────────────

cat > "${work}/bin/gpg" <<'STUB'
#!/bin/sh
# Every call is logged as [arg][arg]..., so an empty argument shows as [].
{ for a in "$@"; do printf '[%s]' "$a"; done; echo; } >> "${LOG}/gpg.log"
case "$*" in
    *--import*) cat > "${LOG}/imported"; echo "gpg: key imported" ;;
    *--export*) echo "-----BEGIN PGP PUBLIC KEY BLOCK-----" ;;
    *--list-secret-keys*--with-colons*)
        cat <<'COLONS'
sec:u:255:22:AAAAAAAAAAAAAAA1:1765756800:::u:::cC:::+:::ed25519:::0:
fpr:::::::::1111111111111111111111111111111111111111:
uid:u::::1765756800::H1::Alice \x3a One <alice@example.com>::::::::::0:
uid:u::::1765756800::H2::Alice Work <alice@acme.example>::::::::::0:
ssb:u:255:22:AAAAAAAAAAAAAA51:1765756800:1828483200:::::s:::+:::ed25519::
fpr:::::::::3333333333333333333333333333333333333333:
sec:u:255:22:BBBBBBBBBBBBBBB2:1755043200:1828483200::u:::cC:::+:::ed25519:::0:
fpr:::::::::2222222222222222222222222222222222222222:
uid:u::::1755043200::H3::Bob <bob@example.com>::::::::::0:
ssb:u:255:22:BBBBBBBBBBBBBB52:1755043200:1943740800:::::s:::+:::ed25519::
fpr:::::::::4444444444444444444444444444444444444444:
COLONS
        ;;
    *--list-keys*) echo "fpr:::::::::1111111111111111111111111111111111111111:" ;;
esac
STUB

cat > "${work}/bin/bw" <<'STUB'
#!/bin/sh
printf '%s\n' "$*" >> "${LOG}/bw.log"
case "$1 ${2:-}" in
    "status ") printf '{"status":"%s"}\n' "${BW_STATUS:-unlocked}" ;;
    "list folders") echo '[{"id":"f1","name":"Keys"},{"id":null,"name":"No Folder"}]' ;;
    "list items") command cat "${BW_ITEMS}" ;;
    "get item")
        python3 -c '
import json, os, sys
for item in json.load(open(os.environ["BW_ITEMS"])):
    if item["id"] == sys.argv[1]:
        print(json.dumps(item))
' "$3" ;;
esac
STUB

cat > "${work}/bin/op" <<'STUB'
#!/bin/sh
{ for a in "$@"; do printf '[%s]' "$a"; done; echo; } >> "${LOG}/op.log"
case "$1 ${2:-}" in
    "item list") command cat "${OP_ITEMS}" ;;
    "item get") printf '{"id":"notesPlain","type":"STRING","value":"NOTE-%s\\nsecond line"}\n' "$3" ;;
esac
exit 0
STUB

cat > "${work}/bin/gh" <<'STUB'
#!/bin/sh
printf '%s\n' "$*" >> "${LOG}/gh.log"
[ "$1" = api ] && echo tester
exit 0
STUB
chmod +x "${work}/bin/gpg" "${work}/bin/bw" "${work}/bin/op" "${work}/bin/gh"

# Three notes, two sharing "Secret Key", and a passphrase Login item.
cat > "${work}/bw-items.json" <<'JSON'
[
 {"id":"id-one","folderId":"f1","name":"GPG Secret Key - [laptop]","notes":"NOTE-id-one","revisionDate":"2026-01-02T10:00:00Z"},
 {"id":"id-two","folderId":null,"name":"GPG Secret Key - [desktop]","notes":"NOTE-id-two","revisionDate":"2025-03-04T10:00:00Z"},
 {"id":"id-three","folderId":"f1","name":"GPG Public Key — [laptop]","notes":"NOTE-id-three","revisionDate":"2026-05-06T10:00:00Z"},
 {"id":"id-pass","folderId":null,"name":"GPG Key Passphrase - [laptop]","notes":null,"revisionDate":"2026-05-06T10:00:00Z"}
]
JSON
cat > "${work}/op-items.json" <<'JSON'
[
 {"id":"id-one","title":"GPG Secret Key - [laptop]","vault":{"name":"Private"},"updated_at":"2026-01-02T10:00:00Z"},
 {"id":"id-two","title":"GPG Secret Key - [desktop]","vault":{"name":"Private"},"updated_at":"2025-03-04T10:00:00Z"},
 {"id":"id-three","title":"GPG Public Key — [laptop]","vault":{"name":"Secrets"},"updated_at":"2026-05-06T10:00:00Z"}
]
JSON
cat > "${work}/op-dup.json" <<'JSON'
[
 {"id":"id-one","title":"GPG Secret Key","vault":{"name":"Private"},"updated_at":"2026-01-02T10:00:00Z"},
 {"id":"id-two","title":"GPG Secret Key","vault":{"name":"Secrets"},"updated_at":"2025-03-04T10:00:00Z"}
]
JSON
echo '[{"id":"x","folderId":null,"name":"Email","notes":"n","revisionDate":""}]' > "${work}/bw-none.json"

# ── The shell under test ────────────────────────────────────────────────────

cat > "${work}/prelude.sh" <<'PRELUDE'
_wb_declare_availability() { :; }
_wb_alias_availability() { :; }
workbench_alias_define() { :; }
log_info()  { echo "[INFO] $*"; }
log_warn()  { echo "[WARN] $*"; }
log_error() { echo "[ERROR] $*"; }
_str_lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
_wb_have_tty() { [ "${TEST_TTY:-1}" = 1 ]; }
# The "Ready to continue?" passphrase gate is always accepted.
_read_prompt() {
    case "$1" in
        *"Ready to continue"*) eval "$2=''" ;;
        *) eval "$2=\"\${PROMPT_ANSWER:-}\"" ;;
    esac
}
_read_prompt_silent() { eval "$2=''"; }
if [ "${PICKER:-1}" = 1 ]; then
    workbench_table() { command cat; }
    workbench_pick() {
        local column=1
        { for a in "$@"; do printf '[%s]' "$a"; done; echo; } >> "${LOG}/pick.args"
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
_gpg-push-github-available() { return 0; }
PRELUDE

# run <shell> <command line> [NAME=value...] — a fresh shell with the stubs.
# Sets OUT (stdout and stderr) and RC.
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
        TMPDIR="${work}" LOG="${LOG}" REPO_ROOT="${REPO_ROOT}" \
        BW_ITEMS="${work}/bw-items.json" OP_ITEMS="${work}/op-items.json" \
        BW_SESSION=test-session OP_SERVICE_ACCOUNT_TOKEN=test-token "$@" \
        "$(command -v "${shell_name}")" ${flags} -c 'source "$1"; eval "$2"' \
        wb-test "${work}/prelude.sh" "${body}" 2>&1 </dev/null)"
    RC=$?
}

logged()   { command cat "${LOG}/$1" 2>/dev/null; }
imported() { logged imported; }

# check <label> <condition...> — the condition is run as a command.
check() {
    local label="$1"
    shift
    if "$@"; then
        ok "${label}"
    else
        fail "${label} (rc ${RC}); output:"
        printf '%s\n' "${OUT}" | sed 's/^/        /'
    fi
}
contains() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }
lacks()    { ! contains "$1" "$2"; }
nothing_imported() { [[ ! -e "${LOG}/imported" ]]; }
# No gpg call but the listing the key picker reads, and no empty argument.
only_listed_keys() {
    local calls
    calls="$(logged gpg.log)"
    ! grep -v -e '^\[--list-secret-keys\]' -e '^$' <<< "${calls}" >/dev/null && lacks "${calls}" "[]"
}

# ── Imports ─────────────────────────────────────────────────────────────────

import_checks() {
    local sh="$1" cmd="$2" get_log="$3" get_call="$4"

    run "${sh}" "${cmd} 'Secret Key'" PICK_RC=1
    check "${sh}: ${cmd}: an ambiguous name opens the picker" test -s "${LOG}/pick.rows"
    check "${sh}: ${cmd}: ... and imports nothing when the user quits" nothing_imported
    check "${sh}: ${cmd}: ... fetching no note" lacks "$(logged "${get_log}")" "${get_call}"
    check "${sh}: ${cmd}: ... and returns non-zero" test "${RC}" -ne 0
    check "${sh}: ${cmd}: ... listing only the two matches" \
        test "$(grep -c . "${LOG}/pick.rows")" -eq 3

    run "${sh}" "${cmd} 'Secret Key'" PICK_RC=3
    check "${sh}: ${cmd}: ambiguous with no terminal imports nothing" nothing_imported
    check "${sh}: ${cmd}: ... lists both matches with their IDs" contains "${OUT}" "id-two"
    check "${sh}: ${cmd}: ... and fails" test "${RC}" -ne 0

    run "${sh}" "${cmd} 'Secret Key'" PICK_ROW=2
    check "${sh}: ${cmd}: the chosen note is fetched by ID" contains "$(logged "${get_log}")" "${get_call}id-two"
    check "${sh}: ${cmd}: ... and it is what gpg imports" contains "$(imported)" "NOTE-id-two"

    run "${sh}" "${cmd} 'desktop'"
    check "${sh}: ${cmd}: a single partial match is used without asking" test ! -e "${LOG}/pick.rows"
    check "${sh}: ${cmd}: ... and named" contains "${OUT}" "Fetching note: GPG Secret Key - [desktop]"
    check "${sh}: ${cmd}: ... and imported" contains "$(imported)" "NOTE-id-two"

    run "${sh}" "${cmd} 'gpg secret key - [LAPTOP]'"
    check "${sh}: ${cmd}: matching ignores case" contains "$(imported)" "NOTE-id-one"

    run "${sh}" "${cmd} 'GPG Public Key — [laptop]'"
    check "${sh}: ${cmd}: an exact name is used" contains "$(imported)" "NOTE-id-three"

    run "${sh}" "${cmd} id-two"
    check "${sh}: ${cmd}: an ID is accepted" contains "$(imported)" "NOTE-id-two"

    run "${sh}" "${cmd} nothing-like-it"
    check "${sh}: ${cmd}: no match fails" test "${RC}" -ne 0
    check "${sh}: ${cmd}: ... and imports nothing" nothing_imported

    run "${sh}" "${cmd}" PICK_ROW=3
    check "${sh}: ${cmd}: with no name, the picker lists the GPG notes" \
        test "$(grep -c . "${LOG}/pick.rows")" -eq 4
    check "${sh}: ${cmd}: ... with the ID hidden" contains "$(logged pick.args)" "[--value-column][4][--hide-value]"
    check "${sh}: ${cmd}: ... and imports the chosen one" contains "$(imported)" "NOTE-id-three"

    run "${sh}" "${cmd} 'Secret Key'" PICKER=0 PROMPT_ANSWER=Secret
    check "${sh}: ${cmd}: without workbench_pick, part of a name is not enough" nothing_imported
    run "${sh}" "${cmd} 'Secret Key'" PICKER=0 PROMPT_ANSWER=id-two
    check "${sh}: ${cmd}: without workbench_pick, a typed ID is imported" contains "$(imported)" "NOTE-id-two"
    run "${sh}" "${cmd} 'Secret Key'" PICKER=0 TEST_TTY=0
    check "${sh}: ${cmd}: without workbench_pick or a terminal, nothing is imported" nothing_imported
}

# ── Keys ────────────────────────────────────────────────────────────────────

KEY_COMMANDS="gpg-trust gpg-revoke gpg-export gpg-export-master gpg-export-subkeys
gpg-extend-expiry gpg-add-subkey gpg-rotate-subkey gpg-remove-master gpg-add-uid
gpg-export-bitwarden gpg-export-1password"

key_checks() {
    local sh="$1" cmd rows

    run "${sh}" 'out="$(_gpg_prompt_key_id "Which key")"; echo "rc=$? [${out}]"' PICK_ROW=2
    check "${sh}: _gpg_prompt_key_id prints the chosen fingerprint" contains "${OUT}" "rc=0 [${FPR2}]"
    rows="$(logged pick.rows)"
    check "${sh}: the key rows have UID, KEY ID, CREATED and EXPIRES" \
        contains "${rows}" "Bob <bob@example.com>	BBBBBBBBBBBBBBB2	2025-08-13	2027-12-11	${FPR2} "
    check "${sh}: a second UID, a \\x3a and a subkey fingerprint can be typed" \
        contains "${rows}" "Alice : One <alice@example.com> (+1 more)	AAAAAAAAAAAAAAA1	2025-12-15	never	${FPR1} Alice Work <alice@acme.example> 3333333333333333333333333333333333333333"
    check "${sh}: the fingerprint column is the hidden value" \
        contains "$(logged pick.args)" "[--prompt][Which key][--value-column][5][--hide-value]"
    check "${sh}: ... with no default unless asked" lacks "$(logged pick.args)" "--default"

    run "${sh}" 'out="$(_gpg_prompt_key_id "Which key" 1)"; echo "[${out}]"'
    check "${sh}: a default row is passed on" contains "$(logged pick.args)" "[--default][1]"
    check "${sh}: only the fingerprint is printed, not the other words" contains "${OUT}" "[${FPR1}]"

    run "${sh}" 'out="$(_gpg_prompt_key_id)"; echo "rc=$? [${out}]"' PICK_RC=1
    check "${sh}: q returns 1 and prints no key" contains "${OUT}" "rc=1 []"

    run "${sh}" 'out="$(_gpg_prompt_key_id)"; echo "rc=$? [${out}]"' PICK_RC=3
    check "${sh}: no terminal returns 1 and prints no key" contains "${OUT}" "rc=1 []"
    check "${sh}: ... and says to pass it as an argument" contains "${OUT}" "as an argument"

    # shellcheck disable=SC2086  # a list of names, split on purpose
    for cmd in ${KEY_COMMANDS}; do
        run "${sh}" "${cmd}" PICK_RC=1
        check "${sh}: ${cmd}: q stops before any other gpg call" only_listed_keys
        check "${sh}: ${cmd}: ... and returns non-zero" test "${RC}" -ne 0
        run "${sh}" "${cmd}" PICKER=0 PROMPT_ANSWER=
        check "${sh}: ${cmd}: an empty typed answer stops too" only_listed_keys
    done

    run "${sh}" "gpg-trust" PICK_ROW=1
    check "${sh}: gpg-trust with a chosen key looks that key up" contains "$(logged gpg.log)" "[--with-colons][${FPR1}]"
    run "${sh}" "gpg-trust" PICKER=0 PROMPT_ANSWER=q
    check "${sh}: gpg-trust without workbench_pick: q stops" only_listed_keys

    run "${sh}" "gpg-rotate-subkey ${FPR1}" PROMPT_ANSWER=
    check "${sh}: gpg-rotate-subkey: an empty subkey changes nothing" lacks "$(logged gpg.log)" "quick-set-expire"
}

# ── Push ────────────────────────────────────────────────────────────────────

push_checks() {
    local sh="$1"

    run "${sh}" "gpg-push-github" PICK_ROW=2
    check "${sh}: gpg-push-github exports the chosen signing key" contains "$(logged gpg.log)" "[--export][BBBBBBBBBBBBBB52]"
    check "${sh}: ... and uploads it" contains "$(logged gh.log)" "gpg-key add"

    run "${sh}" "gpg-push-github" PICK_RC=1
    check "${sh}: gpg-push-github: q aborts with success" test "${RC}" -eq 0
    check "${sh}: ... and uploads nothing" lacks "$(logged gh.log)" "gpg-key add"

    run "${sh}" "gpg-push-github" PICK_RC=3
    check "${sh}: gpg-push-github: no terminal fails" test "${RC}" -ne 0
    check "${sh}: ... naming the argument to pass" contains "${OUT}" "gpg-push-github <key-id>"

    run "${sh}" "gpg-push-keyserver '' openpgp" PICK_ROW=1
    check "${sh}: gpg-push-keyserver sends the chosen key" contains "$(logged gpg.log)" "[--send-keys][AAAAAAAAAAAAAA51]"

    run "${sh}" "gpg-push-github" PICKER=0 PROMPT_ANSWER=BBBBBBBBBBBBBB52
    check "${sh}: without workbench_pick a typed key ID is used" contains "$(logged gpg.log)" "[--export][BBBBBBBBBBBBBB52]"
    run "${sh}" "gpg-push-github" PICKER=0 PROMPT_ANSWER=BBBB
    check "${sh}: ... and an unlisted one is refused" lacks "$(logged gh.log)" "gpg-key add"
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
    import_checks "${sh}" gpg-import-bitwarden bw.log "get item "
    import_checks "${sh}" gpg-import-1password op.log "[item][get]["

    run "${sh}" "gpg-import-bitwarden" PICK_ROW=1
    check "${sh}: the Bitwarden rows carry folder and date, and no Login item" \
        test "$(sed -n '2p' "${LOG}/pick.rows")" = "GPG Secret Key - [laptop]	Keys	2026-01-02	id-one"
    check "${sh}: ... under NAME, FOLDER and UPDATED" \
        test "$(sed -n '1p' "${LOG}/pick.rows")" = "NAME	FOLDER	UPDATED	ID"

    run "${sh}" "gpg-import-bitwarden" BW_ITEMS="${work}/bw-none.json"
    check "${sh}: no GPG note: says to pass the name" contains "${OUT}" 'gpg-import-bitwarden "<name>"'

    run "${sh}" "gpg-import-1password --vault 'My Secrets'" PICK_ROW=1
    check "${sh}: --vault is passed to the list and the read" \
        test "$(grep -c '\[--vault\]\[My Secrets\]' "${LOG}/op.log")" -eq 2
    check "${sh}: ... under TITLE, VAULT and UPDATED" \
        test "$(sed -n '1p' "${LOG}/pick.rows")" = "TITLE	VAULT	UPDATED	ID"

    run "${sh}" "gpg-import-1password 'GPG Secret Key'" OP_ITEMS="${work}/op-dup.json" PICK_ROW=2
    check "${sh}: two items with one title open the picker" test -s "${LOG}/pick.rows"
    check "${sh}: ... and the chosen ID is read" contains "$(imported)" "NOTE-id-two"

    key_checks "${sh}"
    push_checks "${sh}"
done

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
fi
echo "${FAILED} of ${check_no} checks FAILED."
exit 1
