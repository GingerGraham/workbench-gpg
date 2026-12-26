#!/usr/bin/env bash
# tests/check-gpg-agent-pinentry.sh — workbench-gpg
# Plain bash, numbered OK:/FAIL: checks, no framework.
#
# workbench-core D162: gpg-agent-pinentry shows and sets the pinentry
# gpg-agent uses, install-pinentry on macOS offers to set pinentry-mac, and
# gpg-test-sign signs a test line. gpg-agent.conf is the user's file, so
# this suite proves the writer:
#   - changes nothing when the path is already set, or another is set
#     without --replace;
#   - backs the file up before any change, keeps every other line in order,
#     comments out (never deletes) a replaced line, and keeps one block;
#   - refuses a path that isn't an absolute, executable, one-line file;
#   - honours GNUPGHOME and creates a missing directory as mode 700;
# and that the offer never fails an install and never writes without a yes.
# The shell functions run under bash and, when installed, zsh. No real gpg
# or gpg-agent is used: gpgconf and gpg are stubs.
#
# SC2015: '[[ cond ]] && ok || fail' is this suite's assertion idiom.
# SC2016: snippets for run_driver are single-quoted on purpose.
# shellcheck disable=SC2015,SC2016
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

WORK="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "${WORK}"' EXIT

# Stubs: two pinentries, a gpgconf that records its arguments, a gpg whose
# result the test chooses, and a gpg-connect-agent that does nothing.
BIN="${WORK}/bin"
mkdir -p "${BIN}"
for tool in pinentry-mac pinentry-other; do
    printf '#!/bin/sh\nexit 0\n' > "${BIN}/${tool}"
done
printf '#!/bin/sh\necho "$*" >> "${WORK_LOG:-/dev/null}"\n' > "${BIN}/gpgconf"
printf '#!/bin/sh\nexit 0\n' > "${BIN}/gpg-connect-agent"
cat > "${BIN}/gpg" <<'GPG'
#!/bin/sh
echo "gpg $*" >> "${WORK_LOG:-/dev/null}"
cat >/dev/null
if [ "${GPG_STUB_FAIL:-}" = 1 ]; then
    echo "gpg: signing failed: Inappropriate ioctl for device" >&2
    exit 2
fi
echo "-----BEGIN PGP SIGNED MESSAGE-----"
GPG
chmod +x "${BIN}"/*
printf 'not executable\n' > "${WORK}/plain-file"
PM="${BIN}/pinentry-mac"
OTHER="${BIN}/pinentry-other"

cat > "${WORK}/driver.sh" <<'DRIVER'
log_info()  { echo "INFO $*"; }
log_warn()  { echo "WARN $*"; }
log_error() { echo "ERROR $*"; }
workbench_alias_define() { :; }
_wb_alias_availability() { :; }
_wb_declare_availability() { :; }
_str_lower() { printf '%s\n' "$1" | tr '[:upper:]' '[:lower:]'; }
# shellcheck disable=SC1090
. "${REPO_ROOT}/shell/gpg-agent-conf.sh"
# shellcheck disable=SC1090
. "${REPO_ROOT}/shell/gpg.sh" </dev/null
eval "$1"
DRIVER

# run_driver <shell> <snippet> — HOME is ${WORK}/home, kept between runs
# unless the caller clears it. Output in ${WORK}/out.log, stub calls in
# ${WORK}/calls.log.
run_driver() {
    local sh="$1" snippet="$2"
    : > "${WORK}/calls.log"
    # shellcheck disable=SC2016  # $0/$@ are for the inner shell
    (cd "${WORK}" && env -i HOME="${WORK}/home" PATH="${BIN}:${PATH}" REPO_ROOT="${REPO_ROOT}" \
        WORK_LOG="${WORK}/calls.log" ${GNUPGHOME_SET:+GNUPGHOME="${GNUPGHOME_SET}"} \
        ${GPG_STUB_FAIL:+GPG_STUB_FAIL="${GPG_STUB_FAIL}"} \
        "${sh}" -c '. "$0" "$@"' "${WORK}/driver.sh" "${snippet}") >"${WORK}/out.log" 2>&1
    return 0
}
show() { echo "--- output:"; cat "${WORK}/out.log"; }
CONF="${WORK}/home/.gnupg/gpg-agent.conf"
reset_home() { rm -rf "${WORK:?}/home"; mkdir -p "${WORK}/home"; }
backups() { find "${WORK}/home/.gnupg" -name 'gpg-agent.conf.workbench-*.bak' 2>/dev/null | wc -l | tr -d ' '; }
mode_of() { stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1"; }

run_suite() { # <shell>
    local sh_name="$1" sh got
    sh="$(command -v "${sh_name}" 2>/dev/null)"
    [[ -n "${sh}" ]] || { echo "SKIP: ${sh_name} not installed — checks not run under it"; return 0; }
    local tag="[${sh_name}]"

    # ── 1. show, with nothing set ────────────────────────────────────────────
    reset_home
    run_driver "${sh}" 'gpg-agent-pinentry; echo "RC $?"'
    grep -q '^No pinentry-program in .*gpg-agent.conf' "${WORK}/out.log" && grep -qF "gpg-agent-pinentry \"${PM}\"" "${WORK}/out.log" \
        && grep -qx 'RC 0' "${WORK}/out.log" && [[ ! -e "${WORK}/home/.gnupg" ]] \
        && ok "${tag} with nothing set: says so, suggests pinentry-mac when installed, creates nothing" || { fail "${tag} show, nothing set"; show; }

    # macOS without pinentry-mac: the default only works in a terminal, so say
    # how to get the dialog. A PATH of its own keeps a real pinentry-mac out.
    local nopm="${WORK}/nopm-bin" tool
    mkdir -p "${nopm}"
    for tool in awk grep sed tail; do ln -sf "$(command -v "${tool}")" "${nopm}/${tool}"; done
    reset_home
    run_driver "${sh}" "PATH='${nopm}'; WORKBENCH_OS=Mac; gpg-agent-pinentry; echo \"RC \$?\""
    grep -qF 'wb tools install pinentry' "${WORK}/out.log" && grep -qx 'RC 0' "${WORK}/out.log" \
        && ok "${tag} macOS, no pinentry-mac: says to run wb tools install pinentry" || { fail "${tag} macOS hint"; show; }
    reset_home
    run_driver "${sh}" "PATH='${nopm}'; WORKBENCH_OS=Linux; gpg-agent-pinentry"
    grep -q 'built-in default' "${WORK}/out.log" && ! grep -qF 'wb tools install pinentry' "${WORK}/out.log" \
        && ok "${tag} Linux, no pinentry-mac: no macOS hint" || { fail "${tag} Linux, no macOS hint"; show; }

    # ── 2. set, no file and no directory yet ─────────────────────────────────
    reset_home
    run_driver "${sh}" "gpg-agent-pinentry '${PM}'; echo \"RC \$?\""
    [[ -f "${CONF}" && "$(mode_of "${CONF}")" == "600" && "$(mode_of "${WORK}/home/.gnupg")" == "700" ]] \
        && grep -qx "pinentry-program ${PM}" "${CONF}" && [[ "$(backups)" == "0" ]] \
        && grep -qx 'RC 0' "${WORK}/out.log" && grep -qx -- '--kill gpg-agent' "${WORK}/calls.log" \
        && ok "${tag} set from nothing: file 600 in a new 700 directory, no backup, agent stopped" || { fail "${tag} set from nothing"; show; ls -la "${WORK}/home/.gnupg"; }
    run_driver "${sh}" 'gpg-agent-pinentry'
    grep -qF "pinentry-program ${PM}  (from " "${WORK}/out.log" && ok "${tag} show reports the path set" || { fail "${tag} show after set"; show; }

    # ── 3. the same path again: nothing changes ──────────────────────────────
    cp "${CONF}" "${WORK}/before"
    run_driver "${sh}" "gpg-agent-pinentry '${PM}'; echo \"RC \$?\""
    cmp -s "${CONF}" "${WORK}/before" && [[ "$(backups)" == "0" ]] && grep -q '^INFO gpg-agent already uses' "${WORK}/out.log" \
        && grep -qx 'RC 0' "${WORK}/out.log" && [[ ! -s "${WORK}/calls.log" ]] \
        && ok "${tag} the same path again: file untouched, no backup, agent left running" || { fail "${tag} same path"; show; }

    # ── 4. the user's own line, no --replace: refused, untouched ─────────────
    reset_home
    mkdir -p "${WORK}/home/.gnupg"
    printf 'default-cache-ttl 600\npinentry-program %s\nmax-cache-ttl 7200' "${OTHER}" > "${CONF}"
    cp "${CONF}" "${WORK}/before"
    run_driver "${sh}" "gpg-agent-pinentry '${PM}'; echo \"RC \$?\""
    cmp -s "${CONF}" "${WORK}/before" && [[ "$(backups)" == "0" ]] && grep -qx 'RC 1' "${WORK}/out.log" \
        && grep -qF -- "--replace" "${WORK}/out.log" \
        && ok "${tag} another pinentry set and no --replace: exit 1, file untouched, says how to replace" || { fail "${tag} refuse without --replace"; show; }

    # ── 5. --replace: backup, comment out, keep the rest in order ────────────
    run_driver "${sh}" "gpg-agent-pinentry '${PM}' --replace; echo \"RC \$?\""
    got="$(cat "${CONF}")"
    [[ "$(backups)" == "1" ]] && cmp -s "$(find "${WORK}/home/.gnupg" -name 'gpg-agent.conf.workbench-*.bak')" "${WORK}/before" \
        && [[ "$(sed -n 1p "${CONF}")" == "default-cache-ttl 600" \
           && "$(sed -n 2p "${CONF}")" == "# replaced by gpg-agent-pinentry: pinentry-program ${OTHER}" \
           && "$(sed -n 3p "${CONF}")" == "max-cache-ttl 7200" \
           && "$(sed -n 5p "${CONF}")" == "pinentry-program ${PM}" ]] \
        && [[ "$(grep -c '^pinentry-program' "${CONF}")" == "1" ]] && grep -qx 'RC 0' "${WORK}/out.log" \
        && ok "${tag} --replace: byte-identical backup, old line commented, other lines kept in order (a missing final newline too), one active line" \
        || { fail "${tag} --replace"; echo "${got}"; show; }

    # ── 6. replacing workbench's own block leaves one block ──────────────────
    run_driver "${sh}" "gpg-agent-pinentry '${OTHER}' --replace"
    [[ "$(grep -c '^# >>> workbench-gpg: pinentry' "${CONF}")" == "1" && "$(grep -c '^pinentry-program' "${CONF}")" == "1" ]] \
        && grep -qx "pinentry-program ${OTHER}" "${CONF}" && ! grep -q "replaced by gpg-agent-pinentry: pinentry-program ${PM}" "${CONF}" \
        && [[ "$(backups)" -ge 1 ]] \
        && ok "${tag} replacing its own block: one block, the old block dropped rather than commented" || { fail "${tag} own block"; cat "${CONF}"; }

    # ── 7. bad paths are refused before anything is written ──────────────────
    cp "${CONF}" "${WORK}/before"
    got=""
    for p in "relative/pinentry" "${WORK}/plain-file" "${BIN}" "${WORK}/nothing-here"; do
        run_driver "${sh}" "gpg-agent-pinentry '${p}' --replace; echo \"RC \$?\""
        grep -qx 'RC 1' "${WORK}/out.log" && grep -q '^ERROR' "${WORK}/out.log" || got="${got} [${p}]"
    done
    cmp -s "${CONF}" "${WORK}/before" && [[ -z "${got}" ]] \
        && ok "${tag} relative, non-executable, directory and missing paths: refused, file untouched" || { fail "${tag} bad paths accepted:${got}"; }

    # ── 8. last uncommented line wins, as in gpg-agent ───────────────────────
    printf 'pinentry-program /a\n# pinentry-program /b\n  pinentry-program /c  \n' > "${CONF}"
    run_driver "${sh}" '_gpg_agent_pinentry_current'
    [[ "$(cat "${WORK}/out.log")" == "/c" ]] && ok "${tag} the pinentry in force is the last uncommented line" || { fail "${tag} current"; show; }

    # ── 9. GNUPGHOME ─────────────────────────────────────────────────────────
    reset_home
    GNUPGHOME_SET="${WORK}/home/alt-gnupg" run_driver "${sh}" "gpg-agent-pinentry '${PM}'"
    grep -qx "pinentry-program ${PM}" "${WORK}/home/alt-gnupg/gpg-agent.conf" && [[ ! -e "${CONF}" ]] \
        && ok "${tag} GNUPGHOME is honoured" || { fail "${tag} GNUPGHOME"; show; }

    # ── 10. gpg-test-sign ────────────────────────────────────────────────────
    reset_home
    run_driver "${sh}" 'gpg-test-sign "ssh-ed25519 AAAAkey"; echo "RC $?"'
    grep -qx 'RC 1' "${WORK}/out.log" && grep -q 'SSH signing key' "${WORK}/out.log" && ! grep -q '^gpg ' "${WORK}/calls.log" \
        && ok "${tag} gpg-test-sign refuses an SSH key without running gpg" || { fail "${tag} test-sign ssh"; show; }
    run_driver "${sh}" 'gpg-test-sign AAAA1111BBBB2222; echo "RC $?"'
    grep -qx 'RC 0' "${WORK}/out.log" && grep -q '^INFO Signing works with AAAA1111BBBB2222' "${WORK}/out.log" \
        && grep -qx 'gpg --clearsign --local-user AAAA1111BBBB2222' "${WORK}/calls.log" \
        && ok "${tag} gpg-test-sign <key>: clearsigns with that key and reports success" || { fail "${tag} test-sign ok"; show; cat "${WORK}/calls.log"; }
    GPG_STUB_FAIL=1 run_driver "${sh}" 'gpg-test-sign AAAA1111BBBB2222; echo "RC $?"'
    grep -qx 'RC 1' "${WORK}/out.log" && grep -q 'Inappropriate ioctl for device' "${WORK}/out.log" && grep -q 'gpg-agent-pinentry' "${WORK}/out.log" \
        && ok "${tag} gpg-test-sign failure: exit 1, gpg's error shown, points at gpg-agent-pinentry" || { fail "${tag} test-sign fail"; show; }
    mkdir -p "${WORK}/home/repo" && git -C "${WORK}/home/repo" init -q && git -C "${WORK}/home/repo" config user.signingkey CCCC3333DDDD4444
    run_driver "${sh}" 'cd "${HOME}/repo" && gpg-test-sign; echo "RC $?"'
    grep -qx 'gpg --clearsign --local-user CCCC3333DDDD4444' "${WORK}/calls.log" && grep -q "git's user.signingkey here" "${WORK}/out.log" \
        && ok "${tag} gpg-test-sign with no key uses git's user.signingkey where it runs" || { fail "${tag} test-sign default"; show; }
}

run_suite bash
run_suite zsh

# ── install-pinentry's offer (bash only: installers run inside wb) ───────────
ILOG="${WORK}/install.log"
offer() { # <answer|-> <can-ask:0|1>
    : > "${ILOG}"
    (
        HOME="${WORK}/home"; PATH="${BIN}:${PATH}"; WORKBENCH_OS=Mac
        unset GNUPGHOME
        log_error() { printf 'ERROR %s\n' "$*" >> "${ILOG}"; }
        log_info()  { printf 'INFO %s\n' "$*" >> "${ILOG}"; }
        log_warn()  { printf 'WARN %s\n' "$*" >> "${ILOG}"; }
        _read_prompt() { printf 'ASKED\n' >> "${ILOG}"; [[ "${ANSWER}" == "-" ]] && ANSWER=""; eval "$2=\${ANSWER}"; }
        get-elevation-command() { echo ""; }
        ANSWER="$1"; CAN_ASK="$2"
        # shellcheck disable=SC1091
        . "${REPO_ROOT}/shell/installers.sh"
        _pinentry-install-mac() { return 0; }
        _pinentry_can_ask() { [[ "${CAN_ASK}" == 1 ]]; }
        install-pinentry
    ) >/dev/null 2>&1
}

reset_home
offer - 1; rc=$?
[[ "${rc}" -eq 0 ]] && grep -qx ASKED "${ILOG}" && grep -qx "pinentry-program ${PM}" "${CONF}" \
    && ok "offer, Enter: asks, writes pinentry-mac, exit 0" || { fail "offer, Enter: rc=${rc}"; cat "${ILOG}"; }
reset_home
offer n 1; rc=$?
[[ "${rc}" -eq 0 && ! -e "${CONF}" ]] && grep -q 'Left gpg-agent.conf alone' "${ILOG}" \
    && ok "offer, n: nothing written, says how to do it later, exit 0" || { fail "offer, n: rc=${rc}"; cat "${ILOG}"; }
reset_home
mkdir -p "${WORK}/home/.gnupg" && printf 'pinentry-program %s\n' "${OTHER}" > "${CONF}" && cp "${CONF}" "${WORK}/before"
offer - 1; rc=$?
[[ "${rc}" -eq 0 ]] && ! grep -qx ASKED "${ILOG}" && cmp -s "${CONF}" "${WORK}/before" && grep -q -- '--replace' "${ILOG}" \
    && ok "offer, another pinentry set: not asked, untouched, --replace command logged, exit 0" || { fail "offer, other set: rc=${rc}"; cat "${ILOG}"; }
reset_home
mkdir -p "${WORK}/home/.gnupg" && printf 'pinentry-program %s\n' "${PM}" > "${CONF}"
offer - 1; rc=$?
[[ "${rc}" -eq 0 ]] && ! grep -qx ASKED "${ILOG}" && grep -q 'already uses pinentry-mac' "${ILOG}" \
    && ok "offer, pinentry-mac already set: not asked, exit 0" || { fail "offer, already set: rc=${rc}"; cat "${ILOG}"; }
reset_home
mkdir -p "${WORK}/home/.gnupg" && chmod 500 "${WORK}/home/.gnupg"
offer - 1; rc=$?
chmod 700 "${WORK}/home/.gnupg"
if [[ "$(id -u)" -eq 0 ]]; then
    echo "SKIP: running as root — an unwritable ~/.gnupg can't be simulated"
else
    [[ "${rc}" -eq 0 && ! -e "${CONF}" ]] && grep -q '^ERROR' "${ILOG}" \
        && ok "offer, write fails: error logged, install still exit 0" || { fail "offer, write fails: rc=${rc}"; cat "${ILOG}"; }
fi

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
fi
echo "${FAILED} of ${check_no} checks failed."
exit 1
