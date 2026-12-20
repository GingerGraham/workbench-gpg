#!/usr/bin/env bash
# shell/gpg-management.sh — workbench-gpg
# GPG key management — generation, subkey operations, export, import, rotation.
# Registered at tier: lazy (workbench.yml) — the last tier the loader
# sources, but sourced eagerly like every other tier. Ported from
# workbench-precursor's lazy/gpg-management.sh: that repo's "lazy" was a
# true stub mechanism deferring the source until first call to any function
# here; workbench-core's loader tiers (contracts/core-api.md) have no such
# stub-deferred loading yet — "lazy" here means "last in load order," not
# "deferred until called." Functionally equivalent either way (these
# functions are only ever invoked interactively, never at shell start), but
# worth knowing if you're expecting the old stub behaviour specifically.
#
# Best-practice key structure created by gpg-create-key:
#
#   Master key  [C]    — Certify only. Never used for day-to-day operations.
#     └─ Subkey [S]    — Sign: git commits, tags, files
#     └─ Subkey [E]    — Encrypt: files, secrets
#     └─ Subkey [A]    — Authenticate: SSH, API (optional)
#
# The master key's private material should be exported and stored offline
# (Bitwarden, encrypted USB, etc.) and then removed from the local keyring
# so only subkeys remain. Subkeys can be rotated without creating a new
# identity. If the master key is needed again (new subkey, expiry extension,
# certifying another key), import it from Bitwarden, perform the operation,
# then remove it again.
#
# Public functions:
#   gpg-create-key        Interactive wizard: master [C] + subkeys [S][E][A]
#   gpg-add-uid           Add an email address / identity to an existing key
#   gpg-add-subkey        Add a new subkey to an existing master key
#   gpg-extend-expiry     Extend expiry on a key or subkey
#   gpg-remove-master     Remove master secret key material from local keyring
#   gpg-revoke            Generate or apply a revocation certificate
#   gpg-export            Export public + secret keys to files
#   gpg-export-master     Export master key secret material only (for offline backup)
#   gpg-export-subkeys    Export subkeys-only secret material (for daily-use keyring)
#   gpg-export-bitwarden  Export keys and store them as Bitwarden secure notes
#   gpg-import            Import a key from a file
#   gpg-import-bitwarden  Pull a key from a Bitwarden secure note and import it
#   gpg-rotate-subkey     Expire current subkey and generate a replacement
#   gpg-trust             Set owner trust level on a key
#   gpg-push-github       Push a signing key to the authenticated GitHub account
#   gpg-push-keyserver    Publish a signing key to a keyserver
#   gpg-audit-keys        Say which keys to replace, against a dated policy

# ── Function availability predicates ──────────────────────────────────────────
# Consumed automatically by _get_functions_in/_get_aliases_in
# (workbench-core) to hide functions that can't actually be used on this
# host. See workbench-core's docs/guide/module-authoring.md, "Declaring
# function availability". gpg-push-github/gpg-push-gitlab's predicates
# are declared in gpg.sh alongside gpg-github-keys/gpg-gitlab-keys —
# predicates are just functions, sourced eagerly regardless of which
# file declares them.

# The vault functions build their JSON with python3. Install names are
# workbench-security's (bw-cli, op-cli).
_gpg_bw_ready()        { command -v bw &>/dev/null && command -v gpg &>/dev/null && command -v python3 &>/dev/null; }
_gpg_op_ready()        { command -v op &>/dev/null && command -v gpg &>/dev/null && command -v python3 &>/dev/null; }
_wb_alias_availability --needs "bw (Bitwarden CLI), gpg and python3" --install bw-cli \
    _gpg_bw_ready gpg-export-bitwarden gpg-import-bitwarden
_wb_alias_availability --needs "op (1Password CLI), gpg and python3" --install op-cli \
    _gpg_op_ready gpg-export-1password gpg-import-1password

# Every other function in this file needs gpg itself. This file has no
# load-time guard of its own (unlike gpg.sh) — these functions are always
# defined regardless of whether gpg is installed, they just fail when
# actually called. These predicates only affect the *listing*: without
# them, get-gpg-functions/wb functions would show all twelve even when
# gpg is missing.
_wb_declare_availability gpg gpg-create-key gpg-add-uid gpg-remove-master \
    gpg-add-subkey gpg-extend-expiry gpg-rotate-subkey gpg-revoke \
    gpg-export gpg-export-master gpg-export-subkeys gpg-import gpg-trust \
    gpg-push-keyserver gpg-audit-keys

# ── Portability helpers ───────────────────────────────────────────────────────

# _gpg_passphrase_ready_check <context_label>
# Gate prompt before any GPG operation that will invoke pinentry.
# Gives the user a chance to open Bitwarden / generate a passphrase before
# being dropped into a pinentry dialog they cannot easily escape.
#
# context_label controls the advisory text:
#   "new"    — creating a new passphrase (gpg-create-key)
#   "enter"  — entering an existing passphrase (import, add-subkey, etc.)
#
# Returns 1 if the user chooses to abort.
_gpg_passphrase_ready_check() {
    local context="${1:-enter}"

    # Point pinentry at the current terminal. Done here, at call time, because
    # stdin is the user's terminal now; at source time it may not have been
    # (see the GPG_TTY block at the end of gpg.sh). Also repoints an agent
    # that was started earlier from a different terminal.
    if [[ -t 0 ]]; then
        GPG_TTY="$(tty)"
        export GPG_TTY
        gpg-connect-agent updatestartuptty /bye >/dev/null 2>&1 || true
    fi

    echo
    echo "  ┌─────────────────────────────────────────────────────────────────┐"
    if [[ "${context}" == "new" ]]; then
        echo "  │  PASSPHRASE REQUIRED                                            │"
        echo "  │                                                                 │"
        echo "  │  GPG will prompt you to set a passphrase for the new key.       │"
        echo "  │  You will not be able to cancel the pinentry dialog cleanly     │"
        echo "  │  once it opens — have your passphrase ready now.                │"
        echo "  │                                                                 │"
        echo "  │  Recommended: generate a strong passphrase in Bitwarden first   │"
        echo "  │  and copy it to your clipboard before continuing.               │"
    else
        echo "  │  PASSPHRASE REQUIRED                                            │"
        echo "  │                                                                 │"
        echo "  │  GPG will prompt for your key passphrase via pinentry.          │"
        echo "  │  You will not be able to cancel the pinentry dialog cleanly     │"
        echo "  │  once it opens — have your passphrase ready now.                │"
        echo "  │                                                                 │"
        echo "  │  If your passphrase is in Bitwarden, copy it to your clipboard  │"
        echo "  │  before continuing.                                              │"
    fi
    echo "  └─────────────────────────────────────────────────────────────────┘"
    echo
    local _ready
    _read_prompt "  Ready to continue? [Y/n]: " _ready
    _ready="${_ready:-y}"
    if [[ "$(_str_lower "${_ready}")" != "y" ]]; then
        log_warn "Aborted — no changes made"
        return 1
    fi
    echo
    return 0
}

# _gpg_pinentry_cancel_hint <gpg_output>
# When gpg's output shows the passphrase prompt was cancelled, explain the
# usual cause: pinentry could not reach a terminal. Prints nothing otherwise.
_gpg_pinentry_cancel_hint() {
    case "${1:-}" in
        *"Operation cancelled"*)
            log_warn "pinentry could not prompt for the passphrase"
            log_warn "  GPG_TTY is currently: ${GPG_TTY:-<unset>}"
            log_warn "  In an interactive terminal, run: export GPG_TTY=\"\$(tty)\""
            log_warn "  then: gpg-connect-agent updatestartuptty /bye"
            ;;
    esac
}

# ── Internal helpers ──────────────────────────────────────────────────────────

_gpg_require_key() {
    local key_id="${1:-}"
    if [[ -z "${key_id}" ]]; then
        log_error "A key fingerprint or long key ID is required"
        return 1
    fi
    if ! gpg --list-secret-keys "${key_id}" &>/dev/null; then
        log_error "No secret key found for: ${key_id}"
        log_error "Run gpg-list-secret to see available keys"
        return 1
    fi
}

# _gpg_primary_is_stub <key>
# True when the keyring holds only a stub of the primary key, so its secret
# half is elsewhere. gpg reports that as '#' in field 15 of the sec record;
# field 2 is the validity and never says so.
_gpg_primary_is_stub() {
    local token=""
    token="$(gpg --list-secret-keys --with-colons "${1}" 2>/dev/null \
        | awk -F: '$1 == "sec" && !seen { print $15; seen = 1 }')"
    [[ "${token}" == "#" ]]
}

# ── Bitwarden CLI preflight helpers ────────────────────────────────────────────

_gpg_require_bw() {
    if ! command -v bw &>/dev/null; then
        log_error "Bitwarden CLI (bw) is not installed"
        log_error "Install it with: wb tools install bw-cli   # workbench-security"
        return 1
    fi
}

# _gpg_bw_unlock_cmd — the command that unlocks the vault in this shell.
# bw-unlock comes from workbench-security.
_gpg_bw_unlock_cmd() {
    if command -v bw-unlock &>/dev/null; then
        printf '%s\n' 'bw-unlock'
    else
        # shellcheck disable=SC2016  # printed for the user to run
        printf '%s\n' 'export BW_SESSION=$(bw unlock --raw)'
    fi
}

# Returns 0 when the vault is unlocked. Otherwise, with bw-unlock and a
# terminal, offers to unlock it here; if not, says what to run. Call it
# directly, never in $( ), or the BW_SESSION bw-unlock exports is lost.
_gpg_bw_logged_in() {
    local bw_status="" answer=""

    if [[ -z "${BW_SESSION:-}" ]]; then
        log_error "BW_SESSION is not set"
    else
        # Portable extraction — grep -P (PCRE lookbehind) is GNU-only and
        # errors on BSD grep (macOS default). sed's basic capture-group
        # syntax works identically on both.
        bw_status="$(bw status 2>/dev/null | sed -n 's/.*"status":"\([^"]*\)".*/\1/p')"
        [[ "${bw_status}" == "unlocked" ]] && return 0
        log_error "Bitwarden vault is not unlocked (status: ${bw_status:-unknown})"
    fi

    if command -v bw-unlock &>/dev/null && _wb_have_tty; then
        _read_prompt "  Unlock Bitwarden now? [Y/n]: " answer
        case "${answer}" in
            ''|y|Y|yes|Yes|YES)
                bw-unlock
                return $?
                ;;
        esac
    fi
    log_error "Run: $(_gpg_bw_unlock_cmd)"
    return 1
}

# ── 1Password CLI preflight helpers ──────────────────────────────────────────

_gpg_require_op() {
    if ! command -v op &>/dev/null; then
        log_error "1Password CLI (op) is not installed"
        log_error "Install it with: wb tools install op-cli   # workbench-security"
        return 1
    fi
}

_gpg_op_logged_in() {
    # A service account token needs no interactive sign-in.
    if [[ -n "${OP_SERVICE_ACCOUNT_TOKEN:-}" ]]; then
        return 0
    fi
    # Not `op whoami`: under the desktop app integration it reports
    # "account is not signed in" even after the app has authorised this
    # terminal, so it failed every desktop-app user. `op vault list`
    # authenticates through whichever method is set up (desktop app,
    # `op signin` session), and the app prompts here if it needs to.
    # stderr is kept for the message; stdout (the vault list) is dropped.
    local op_err
    if ! op_err="$(op vault list --format=json 2>&1 >/dev/null)"; then
        log_error "1Password CLI is not authenticated"
        [[ -n "${op_err}" ]] && log_error "op: ${op_err}"
        log_error "Enable: 1Password → Settings → Developer → Integrate with 1Password CLI"
        log_error "Or sign in with: eval \$(op signin)"
        return 1
    fi
    return 0
}

_gpg_require_python3() {
    if ! command -v python3 &>/dev/null; then
        log_error "python3 is not installed; the vault functions need it"
        return 1
    fi
}

# ── Choosing a key ────────────────────────────────────────────────────────────

# ymd(epoch) for awk, in UTC as gpg prints dates. BSD awk has no strftime,
# and one date(1) call per key would differ between GNU and BSD.
_GPG_AWK_YMD='
function ymd(t,    z, era, doe, yoe, doy, mp, y, m, d) {
    z = int(t / 86400) + 719468
    era = int(z / 146097)
    doe = z - era * 146097
    yoe = int((doe - int(doe / 1460) + int(doe / 36524) - int(doe / 146096)) / 365)
    y = yoe + era * 400
    doy = doe - (365 * yoe + int(yoe / 4) - int(yoe / 100))
    mp = int((5 * doy + 2) / 153)
    d = doy - int((153 * mp + 2) / 5) + 1
    m = mp < 10 ? mp + 3 : mp - 9
    if (m <= 2) y++
    return sprintf("%04d-%02d-%02d", y, m, d)
}
'

# _gpg_secret_key_rows
# One TAB-separated row per secret key: UID, key ID, created, expires, and a
# last cell that starts with the primary fingerprint. The rest of that cell
# is the subkey fingerprints and the other UIDs, so typing any of them in the
# picker finds the key; the caller keeps only the first word.
_gpg_secret_key_rows() {
    gpg --list-secret-keys --with-colons 2>/dev/null | awk -F: "${_GPG_AWK_YMD}"'
        function flush() {
            if (fpr == "") return
            if (shown == "") shown = "(no user ID)"
            if (uids > 1) shown = shown " (+" (uids - 1) " more)"
            printf "%s\t%s\t%s\t%s\t%s%s\n", shown, keyid, ymd(created), expires, fpr, others
        }
        $1 == "sec" {
            flush()
            keyid = $5; created = $6; fpr = ""; shown = ""; others = ""; uids = 0
            expires = ($2 == "r") ? "revoked" : (($7 == "" || $7 == "0") ? "never" : ymd($7))
            want = "primary"
            next
        }
        $1 == "ssb" { want = "sub"; next }
        $1 == "fpr" {
            if (want == "primary") fpr = $10
            else if (want == "sub") others = others " " $10
            want = ""
            next
        }
        $1 == "uid" {
            uid = $10
            gsub(/\\x3a/, ":", uid)
            uids++
            if (shown == "" && $2 != "r") shown = uid
            else others = others " " uid
        }
        END { flush() }'
}

# _gpg_prompt_key_id [<prompt>] [<default-row>]
# Asks which secret key to use and prints its fingerprint. Messages go to
# stderr. Returns 1, printing nothing, when the user gives up or there is no
# terminal. Every caller must stop on that: gpg reads an empty key ID as
# "every key".
_gpg_prompt_key_id() {
    local prompt_label="${1:-Key ID or fingerprint}" default_row="${2:-}"
    local rows="" key_id="" rc=0

    if command -v workbench_pick &>/dev/null && command -v workbench_table &>/dev/null; then
        rows="$(_gpg_secret_key_rows)"
        if [[ -z "${rows}" ]]; then
            log_error "No secret keys found. Run gpg-create-key to create one." >&2
            return 1
        fi
        # The ${default_row:+...} pair passes --default only when there is one.
        key_id="$(
            { printf 'UID\tKEY ID\tCREATED\tEXPIRES\tFINGERPRINT\n'; printf '%s\n' "${rows}"; } \
                | workbench_pick --prompt "${prompt_label}" --value-column 5 --hide-value \
                    ${default_row:+--default} ${default_row:+"${default_row}"}
        )" || rc=$?
        key_id="${key_id%% *}"
    else
        echo >&2
        log_info "Available secret keys:" >&2
        gpg --list-secret-keys --keyid-format long --with-fingerprint 2>/dev/null \
            | sed '/Key fingerprint/{s/[[:space:]]//g; s/Keyfingerprint=/ Key fingerprint = /}' >&2
        echo >&2
        if _wb_have_tty; then
            _read_prompt "  ${prompt_label} (q to quit): " key_id
            [[ "${key_id}" == "q" || "${key_id}" == "Q" ]] && key_id=""
        else
            rc=3
        fi
    fi

    if [[ ${rc} -eq 3 ]]; then
        log_error "No terminal to ask on. Pass the key fingerprint as an argument." >&2
        return 1
    fi
    if [[ ${rc} -ne 0 || -z "${key_id}" ]]; then
        log_info "No key chosen; nothing changed" >&2
        return 1
    fi
    printf '%s\n' "${key_id}"
}

# ── Key creation ──────────────────────────────────────────────────────────────

# gpg-create-key
# Interactive wizard to create a master [C] key + [S][E] subkeys.
# Optionally adds an [A] authentication subkey.
#
# Master key gets a long or no expiry — it is stored offline.
# Subkeys get a shorter expiry for day-to-day use.
#
# After running:
#   1. Generate a revocation certificate immediately
#   2. Export and back up to Bitwarden
#   3. Remove master secret key from local keyring with gpg-remove-master
#
# Usage:
#   gpg-create-key
gpg-create-key() {
    echo
    echo "═══════════════════════════════════════════════════════════"
    echo "  GPG Key Creation Wizard"
    echo "  Creates: master [C] + sign [S] + encrypt [E] subkeys"
    echo "═══════════════════════════════════════════════════════════"
    echo
    echo "  Best practice key structure:"
    echo "    Master key  [C]  — certify only, store offline after creation"
    echo "    Subkey      [S]  — sign commits, tags, files"
    echo "    Subkey      [E]  — encrypt files and secrets"
    echo "    Subkey      [A]  — authenticate (SSH, optional)"
    echo

    # Collect identity
    local name email comment auth_subkey
    _read_prompt "  Full name:  " name
    [[ -z "${name}" ]] && { log_error "Name is required"; return 1; }

    _read_prompt "  Email:      " email
    [[ -z "${email}" ]] && { log_error "Email is required"; return 1; }

    _read_prompt "  Comment (optional, e.g. 'personal' or 'work'): " comment

    # Collect expiry — master and subkeys separately
    echo
    echo "  Master key expiry."
    echo "  The master [C] key is used only to certify subkeys and is stored"
    echo "  offline after creation. A very long expiry or no expiry is fine here."
    local master_expiry_input subkey_expiry_years
    _read_prompt "  Master key expiry (e.g. 10y, 0 for no expiry) [0]: " master_expiry_input
    master_expiry_input="${master_expiry_input:-0}"
    local master_expiry="${master_expiry_input}"

    echo
    echo "  Subkey expiry. Subkeys are used daily — a shorter expiry limits"
    echo "  exposure if a subkey is compromised. You can always extend."
    _read_prompt "  Subkey expiry in years [2]: " subkey_expiry_years
    subkey_expiry_years="${subkey_expiry_years:-2}"
    local subkey_expiry="${subkey_expiry_years}y"

    echo
    _read_prompt "  Add authentication [A] subkey for SSH? [y/N]: " auth_subkey

    # Build the UID string
    local uid="${name}"
    [[ -n "${comment}" ]] && uid="${uid} (${comment})"
    uid="${uid} <${email}>"

    echo
    log_info "Creating master key [C] for: ${uid}"
    log_info "Master expiry: ${master_expiry} | Subkey expiry: ${subkey_expiry}"
    _gpg_passphrase_ready_check "new" || return 1

    local param_file
    param_file="$(_gpg_tmp_new gpg-keygen)" || return 1
    _gpg_tmp_guard "${param_file}"

    cat > "${param_file}" <<EOF
%echo Generating master key (Certify only)
Key-Type: eddsa
Key-Curve: ed25519
Key-Usage: cert
Name-Real: ${name}
$([ -n "${comment}" ] && echo "Name-Comment: ${comment}")
Name-Email: ${email}
Expire-Date: ${master_expiry}
%ask-passphrase
%commit
%echo Master key done
EOF

    # Snapshot existing secret-key fingerprints before generation so the
    # newly created key can be identified unambiguously afterwards. Do NOT
    # rely on `gpg --list-keys <email>` — this keyring may contain other
    # keys (including older keys being replaced) that share the same
    # email/UID, and an email-based lookup would match those too.
    local fps_before
    fps_before="$(gpg --list-secret-keys --with-colons 2>/dev/null \
        | awk -F: '$1=="fpr"{print $10}')"

    local gpg_output gen_rc pinentry_retried=false install_now

    while true; do
        gpg_output="$(gpg --full-generate-key --expert --batch "${param_file}" 2>&1)"
        gen_rc=$?
        [[ -n "${gpg_output}" ]] && echo "${gpg_output}"

        [[ ${gen_rc} -eq 0 ]] && break

        if [[ "${pinentry_retried}" == "false" ]] && grep -qi "no pinentry" <<< "${gpg_output}"; then
            pinentry_retried=true
            echo
            log_error "Master key generation failed — no pinentry program is installed"
            log_warn "GPG needs pinentry to prompt for your passphrase"
            _read_prompt "  Install pinentry now and retry? [Y/n]: " install_now
            install_now="${install_now:-y}"
            if [[ "$(_str_lower "${install_now}")" != "y" ]]; then
                log_error "Install it manually, then re-run: gpg-create-key"
                log_error "  wb tools install pinentry"
                _gpg_tmp_release "${param_file}"
                return 1
            fi
            # Through 'wb tools': installer files are never sourced into the
            # interactive shell, so a direct install-pinentry call failed
            # with "command not found" (workbench-core D94).
            wb tools install pinentry || {
                log_error "pinentry install failed — install manually and re-run: gpg-create-key"
                _gpg_tmp_release "${param_file}"
                return 1
            }
            gpg-agent-restart
            log_info "Retrying key generation..."
            continue
        fi

        log_error "Master key generation failed (exit ${gen_rc})"
        _gpg_tmp_release "${param_file}"
        return 1
    done

    _gpg_tmp_release "${param_file}"

    # Identify the new key as the fingerprint present after generation but
    # not before.
    local fps_after fp
    fps_after="$(gpg --list-secret-keys --with-colons 2>/dev/null \
        | awk -F: '$1=="fpr"{print $10}')"

    fp="$(comm -13 <(echo "${fps_before}" | sort) <(echo "${fps_after}" | sort) | head -n1)"

    if [[ -z "${fp}" ]]; then
        log_error "Could not determine fingerprint of the newly created key."
        log_error "Check 'gpg-list-secret' manually and verify no subkeys were"
        log_error "added to an unintended existing key before retrying."
        return 1
    fi

    log_info "Master key created: ${fp}"
    echo
    log_info "Adding sign [S] subkey..."
    gpg --batch --yes --quick-add-key "${fp}" ed25519 sign "${subkey_expiry}"

    log_info "Adding encrypt [E] subkey..."
    gpg --batch --yes --quick-add-key "${fp}" cv25519 encr "${subkey_expiry}"

    if [[ "$(_str_lower "${auth_subkey}")" == "y" ]]; then
        log_info "Adding authenticate [A] subkey..."
        gpg --batch --yes --quick-add-key "${fp}" ed25519 auth "${subkey_expiry}"
    fi

    echo
    log_info "Key creation complete. Summary:"
    gpg --list-secret-keys --keyid-format long "${fp}"

    echo "═══════════════════════════════════════════════════════════════════"
    echo "  Key created: ${fp}"
    echo
    echo "  Complete these steps before using the key:"
    echo
    echo "  1. Add any additional email addresses (GitHub noreply, work alias, etc.):"
    echo "       gpg-add-uid ${fp}"
    echo "     Then re-export to Bitwarden after adding UIDs."
    echo
    echo "  2. Generate a revocation certificate:"
    echo "       gpg-revoke ${fp}"
    echo
    echo "  3. Export and back up to Bitwarden (includes revocation cert):"
    echo "       gpg-export-bitwarden ${fp}"
    echo "     or export to file:"
    echo "       gpg-export-master ${fp}"
    echo
    echo "  4. Remove master secret key from this machine:"
    echo "       gpg-remove-master ${fp}"
    echo
    echo "  5. Wire up git signing:"
    echo "       gpg-list-signing-keys ${email}"
    echo "       git-add-project <context> <provider> ${email} <signing-subkey-id>"
    echo "═══════════════════════════════════════════════════════════════════"
}

# ── UID management ────────────────────────────────────────────────────────────

# gpg-add-uid
# Add an email address / identity to an existing key.
# Useful for: GitHub noreply addresses, work aliases, alternate emails.
#
# Usage:
#   gpg-add-uid
#   gpg-add-uid <fingerprint>
gpg-add-uid() {
    local fp="${1:-}"

    echo
    echo "═══════════════════════════════════════════════════════════"
    echo "  Add UID to GPG Key"
    echo "  Adds an email address / identity to an existing key."
    echo "  Useful for: GitHub noreply, work aliases, alternate emails."
    echo "═══════════════════════════════════════════════════════════"

    if [[ -z "${fp}" ]]; then
        fp="$(_gpg_prompt_key_id "Key to add a UID to" 1)" || return 1
    fi

    _gpg_require_key "${fp}" || return 1

    log_info "Selected: $(gpg --list-keys --with-colons "${fp}" 2>/dev/null \
        | awk -F: '/^uid/{print $10; exit}')"

    echo
    log_info "Current UIDs on this key:"
    gpg --list-keys --with-colons "${fp}" 2>/dev/null \
        | awk -F: '/^uid/{print "  • " $10}'

    echo
    echo "  Enter details for the new UID."
    echo "  For a GitHub noreply address, leave name blank to reuse the"
    echo "  existing name and enter: <id>+username@users.noreply.github.com"
    echo

    # Name — blank reuses existing primary UID name
    local existing_name
    existing_name="$(gpg --list-keys --with-colons "${fp}" 2>/dev/null \
        | awk -F: '/^uid/{print $10; exit}' \
        | sed 's/ (.*//' | sed 's/ <.*//')"

    local new_name
    _read_prompt "  Full name (blank to reuse existing name): " new_name
    if [[ -z "${new_name}" ]]; then
        new_name="${existing_name}"
        log_info "Using existing name: ${new_name}"
    fi

    local new_email
    _read_prompt "  Email: " new_email
    [[ -z "${new_email}" ]] && { log_error "Email is required"; return 1; }

    local new_comment
    _read_prompt "  Comment (optional, e.g. 'github' or 'work'): " new_comment

    # Build UID string
    local new_uid="${new_name}"
    [[ -n "${new_comment}" ]] && new_uid="${new_uid} (${new_comment})"
    new_uid="${new_uid} <${new_email}>"

    echo
    log_info "New UID:  ${new_uid}"
    log_info "On key:   ${fp}"
    local confirm
    _read_prompt "  Confirm? [Y/n]: " confirm
    [[ "$(_str_lower "${confirm}")" == "n" ]] && { log_info "Cancelled"; return 0; }

    gpg --batch --yes --quick-add-uid "${fp}" "${new_uid}"
    local add_rc=$?
    if [[ ${add_rc} -ne 0 ]]; then
        log_error "Failed to add UID (exit ${add_rc})"
        return 1
    fi

    log_info "UID added successfully."

    # Re-apply ultimate ownertrust — GPG marks newly-added UIDs [unknown]
    # until ownertrust is re-asserted on the key.
    if echo "${fp}:6:" | gpg --import-ownertrust 2>/dev/null && \
            gpg --check-trustdb 2>/dev/null; then
        :
    else
        log_warn "Could not set ownertrust automatically; run: gpg-trust ${fp}"
    fi

    echo
    echo "  Your existing primary UID is unchanged."
    echo "  For a GitHub noreply address, leaving your real email as primary"
    echo "  is usually correct — GitHub verifies against any UID on the key."
    echo

    # Offer to change primary UID
    local make_primary
    _read_prompt "  Set '${new_uid}' as the primary UID? [y/N]: " make_primary
    if [[ "$(_str_lower "${make_primary}")" == "y" ]]; then
        gpg --batch --yes --quick-set-primary-uid "${fp}" "${new_uid}"
        log_info "Primary UID updated."
    fi

    echo
    log_info "Updated key:"
    gpg --list-secret-keys --keyid-format long "${fp}"

    echo
    echo "  Re-export to keep your Bitwarden backup current:"
    echo "    gpg-export-bitwarden ${fp}"
}

# ── Master key removal ────────────────────────────────────────────────────────

# gpg-remove-master
# Remove master secret key material from the local keyring.
# Subkeys remain — they are sufficient for signing, encryption, and SSH.
#
# After removal the key shows as 'sec#' (stub only) in gpg --list-secret-keys.
# To restore the master key: gpg-import-bitwarden or gpg-import <backup-file>
#
# When you need the master key again (adding subkeys, extending expiry,
# certifying another key), import it, do the work, then remove it again.
#
# Usage:
#   gpg-remove-master <fingerprint>
#   gpg-remove-master                   # interactive key selection
gpg-remove-master() {
    local fp="${1:-}"

    echo
    echo "═══════════════════════════════════════════════════════════════════"
    echo "  Remove Master Secret Key"
    echo "  Removes the master [C] key's private material from this machine."
    echo "  Subkeys remain intact for day-to-day use."
    echo "═══════════════════════════════════════════════════════════════════"

    if [[ -z "${fp}" ]]; then
        fp="$(_gpg_prompt_key_id "Master key fingerprint")" || return 1
    fi
    _gpg_require_key "${fp}" || return 1

    # Check whether master secret is actually present (not already sec#)
    if _gpg_primary_is_stub "${fp}"; then
        log_warn "Master secret key is already absent from local keyring (sec#)"
        log_warn "Nothing to remove. Key in Bitwarden/offline backup is authoritative."
        return 0
    fi

    echo
    log_info "Key to remove master secret from:"
    gpg --list-secret-keys --keyid-format long "${fp}"

    echo
    echo "  ┌─────────────────────────────────────────────────────────────┐"
    echo "  │  BEFORE YOU CONTINUE                                        │"
    echo "  │                                                             │"
    echo "  │  Ensure you have a backup of the master key:               │"
    echo "  │    • Bitwarden (recommended): gpg-export-bitwarden ${fp: -16}  │"
    echo "  │    • File backup:             gpg-export-master ${fp: -16}     │"
    echo "  │                                                             │"
    echo "  │  Without a backup you cannot add subkeys, extend expiry,   │"
    echo "  │  or certify other keys. Recovery will not be possible.     │"
    echo "  └─────────────────────────────────────────────────────────────┘"
    echo
    local backed_up
    _read_prompt "  Have you backed up the master key? [y/N]: " backed_up
    if [[ "$(_str_lower "${backed_up}")" != "y" ]]; then
        echo
        log_warn "Aborting. Back up the key first:"
        echo "    gpg-export-bitwarden ${fp}"
        echo "  or:"
        echo "    gpg-export-master ${fp}"
        return 1
    fi

    echo
    echo "  This will remove the master [C] key secret material from:"
    echo "    ${GNUPGHOME:-~/.gnupg}"
    echo
    echo "  Type 'yes' to confirm (anything else cancels):"
    local confirm
    _read_prompt "  > " confirm
    if [[ "${confirm}" != "yes" ]]; then
        log_info "Cancelled — master key not removed"
        return 0
    fi

    # The '!' suffix targets only the primary key, leaving subkeys intact.
    # GnuPG 2.1+ retains a sec# stub so the public key and subkeys remain usable.
    log_info "Removing master secret key material..."
    gpg --batch --yes --delete-secret-keys "${fp}!"
    local del_rc=$?

    if [[ ${del_rc} -ne 0 ]]; then
        log_error "Deletion failed (exit ${del_rc})"
        log_error "You can retry manually:"
        log_error "  gpg --delete-secret-keys ${fp}!"
        return 1
    fi

    echo
    log_info "Master secret key removed. Updated key:"
    gpg --list-secret-keys --keyid-format long "${fp}"
    echo
    log_info "The 'sec#' marker confirms the master secret is no longer stored locally."
    echo
    echo "  To restore the master key when needed:"
    echo "    $(_gpg_bw_unlock_cmd)"
    echo "    gpg-import-bitwarden"
    echo "  or:"
    echo "    gpg-import <path-to-backup.asc>"
    echo
    echo "  After completing any master-key operations, remove it again:"
    echo "    gpg-remove-master ${fp}"
}

# ── Subkey management ─────────────────────────────────────────────────────────

# gpg-add-subkey
# Add a new subkey to an existing master key.
#
# Usage:
#   gpg-add-subkey <fingerprint> <type> <expiry>
#   gpg-add-subkey                               # interactive prompts
#
# Types: sign | encr | auth
# Expiry: e.g. 1y, 2y, 0 (no expiry)
gpg-add-subkey() {
    local fp="${1:-}" type="${2:-}" expiry="${3:-}"

    if [[ -z "${fp}" ]]; then
        fp="$(_gpg_prompt_key_id "Master key fingerprint")" || return 1
    fi
    _gpg_require_key "${fp}" || return 1

    # Warn if master secret is absent — adding subkeys requires it
    if _gpg_primary_is_stub "${fp}"; then
        log_error "Master secret key is not present locally (sec#)"
        log_error "Import it first, then re-run this command:"
        log_error "  gpg-import-bitwarden   or   gpg-import <backup.asc>"
        return 1
    fi

    if [[ -z "${type}" ]]; then
        echo "  Subkey type:"
        echo "    sign  — signing (git commits, tags, files)"
        echo "    encr  — encryption"
        echo "    auth  — authentication (SSH)"
        _read_prompt "  Type [sign]: " type
        type="${type:-sign}"
    fi

    case "${type}" in
        sign) local algo="ed25519" ;;
        encr) local algo="cv25519" ;;
        auth) local algo="ed25519" ;;
        *) log_error "Unknown type '${type}'. Use: sign | encr | auth"; return 1 ;;
    esac

    if [[ -z "${expiry}" ]]; then
        _read_prompt "  Expiry (e.g. 2y, 1y, 0 for none) [2y]: " expiry
        expiry="${expiry:-2y}"
    fi

    _gpg_passphrase_ready_check "enter" || return 1
    log_info "Adding ${type} subkey (${algo}) to ${fp}, expiry: ${expiry}"
    gpg --batch --yes --quick-add-key "${fp}" "${algo}" "${type}" "${expiry}"

    echo
    log_info "Updated key:"
    gpg --list-secret-keys --keyid-format long "${fp}"
    echo
    echo "  Re-export to keep your Bitwarden backup current:"
    echo "    gpg-export-bitwarden ${fp}"
    echo
    echo "  When done, remove the master secret key again:"
    echo "    gpg-remove-master ${fp}"
}

# gpg-extend-expiry
# Extend the expiry on a key and all its subkeys.
#
# Usage:
#   gpg-extend-expiry <fingerprint> <new-expiry>   e.g. 2y, 1y
#   gpg-extend-expiry                              # interactive
gpg-extend-expiry() {
    local fp="${1:-}" expiry="${2:-}"

    if [[ -z "${fp}" ]]; then
        fp="$(_gpg_prompt_key_id "Key fingerprint to extend")" || return 1
    fi
    _gpg_require_key "${fp}" || return 1

    # Warn if master secret is absent — extending expiry requires it
    if _gpg_primary_is_stub "${fp}"; then
        log_error "Master secret key is not present locally (sec#)"
        log_error "Import it first, then re-run this command:"
        log_error "  gpg-import-bitwarden   or   gpg-import <backup.asc>"
        return 1
    fi

    if [[ -z "${expiry}" ]]; then
        _read_prompt "  New expiry (e.g. 2y, 1y): " expiry
        [[ -z "${expiry}" ]] && { log_error "Expiry is required"; return 1; }
    fi

    _gpg_passphrase_ready_check "enter" || return 1
    log_info "Extending expiry for ${fp} and all subkeys to ${expiry}..."
    # quick-set-expire with '*' extends all subkeys; without it extends the primary
    gpg --batch --yes --quick-set-expire "${fp}" "${expiry}" '*'
    gpg --batch --yes --quick-set-expire "${fp}" "${expiry}"

    echo
    log_info "Updated key:"
    gpg --list-secret-keys --keyid-format long "${fp}"
    echo
    echo "  Re-export to keep your Bitwarden backup current:"
    echo "    gpg-export-bitwarden ${fp}"
    echo
    echo "  When done, remove the master secret key again:"
    echo "    gpg-remove-master ${fp}"
}

# gpg-rotate-subkey
# Mark a specific subkey as expired and generate a replacement.
# Useful for annual rotation without replacing your identity.
#
# Usage:
#   gpg-rotate-subkey <master-fp> <subkey-fp> <type> <new-expiry>
#   gpg-rotate-subkey                                              # interactive
gpg-rotate-subkey() {
    local master_fp="${1:-}" subkey_fp="${2:-}" type="${3:-}" expiry="${4:-2y}"

    if [[ -z "${master_fp}" ]]; then
        master_fp="$(_gpg_prompt_key_id "Master key fingerprint")" || return 1
    fi
    _gpg_require_key "${master_fp}" || return 1

    # Warn if master secret is absent
    if _gpg_primary_is_stub "${master_fp}"; then
        log_error "Master secret key is not present locally (sec#)"
        log_error "Import it first, then re-run this command:"
        log_error "  gpg-import-bitwarden   or   gpg-import <backup.asc>"
        return 1
    fi

    if [[ -z "${subkey_fp}" ]]; then
        echo
        log_info "Subkeys for ${master_fp}:"
        # The fpr record that follows each ssb record, never the sec's own.
        gpg --list-secret-keys --with-colons "${master_fp}" 2>/dev/null \
            | awk -F: '/^ssb/ { want = 1; next } /^fpr/ && want { print "  " $10; want = 0 } /^sec/ { want = 0 }'
        echo
        _read_prompt "  Subkey fingerprint to retire: " subkey_fp
        [[ -z "${subkey_fp}" ]] && { log_error "No subkey given; nothing changed"; return 1; }
    fi

    if [[ -z "${type}" ]]; then
        echo "  Replacement subkey type (sign | encr | auth):"
        _read_prompt "  Type [sign]: " type
        type="${type:-sign}"
    fi

    case "${type}" in
        sign) local algo="ed25519" ;;
        encr) local algo="cv25519" ;;
        auth) local algo="ed25519" ;;
        *) log_error "Unknown type '${type}'"; return 1 ;;
    esac

    _gpg_passphrase_ready_check "enter" || return 1
    log_info "Setting subkey ${subkey_fp} to expire now..."
    gpg --batch --yes --quick-set-expire "${master_fp}" seconds=1 "${subkey_fp}"

    log_info "Generating replacement ${type} subkey..."
    gpg --batch --yes --quick-add-key "${master_fp}" "${algo}" "${type}" "${expiry}"

    echo
    log_info "Rotation complete. Updated key:"
    gpg --list-secret-keys --keyid-format long "${master_fp}"
    echo
    echo "  Re-export to keep your Bitwarden backup current:"
    echo "    gpg-export-bitwarden ${master_fp}"
    echo
    echo "  When done, remove the master secret key again:"
    echo "    gpg-remove-master ${master_fp}"
}

# ── Revocation ────────────────────────────────────────────────────────────────

# gpg-revoke
# Generate a revocation certificate, or apply an existing one.
#
# Usage:
#   gpg-revoke <fingerprint>           # generate certificate
#   gpg-revoke <fingerprint> --apply   # generate and apply immediately
gpg-revoke() {
    local fp="${1:-}" apply="${2:-}"

    if [[ -z "${fp}" ]]; then
        fp="$(_gpg_prompt_key_id "Key fingerprint to revoke")" || return 1
    fi
    _gpg_require_key "${fp}" || return 1

    local rev_dir="${GNUPGHOME:-${HOME}/.gnupg}/revocations"
    mkdir -p "${rev_dir}"
    chmod 700 "${rev_dir}"
    local rev_file="${rev_dir}/${fp}-revocation.asc"

    log_info "Generating revocation certificate for ${fp}..."
    # Created 0600 from the start (umask 077) -- no window at the default umask.
    ( umask 077; gpg --output "${rev_file}" --gen-revoke "${fp}" )
    local gen_rc=$?

    if [[ ${gen_rc} -ne 0 ]]; then
        log_error "Failed to generate revocation certificate"
        return 1
    fi

    chmod 600 "${rev_file}"  # belt-and-braces for a pre-existing file
    log_info "Revocation certificate saved: ${rev_file}"

    if [[ "${apply}" == "--apply" ]]; then
        echo
        log_warn "Applying the revocation certificate will immediately revoke this key."
        log_warn "This cannot be undone. Type 'yes' to confirm:"
        local confirm
        _read_prompt "  > " confirm
        if [[ "${confirm}" == "yes" ]]; then
            gpg --import "${rev_file}"
            log_info "Key revoked. Upload to keyserver to propagate:"
            log_info "  gpg --keyserver keys.openpgp.org --send-keys ${fp}"
        else
            log_info "Revocation not applied — certificate saved for future use"
        fi
    fi
}

# ── Export functions ──────────────────────────────────────────────────────────

# gpg-export
# Export both public and secret key material to armoured ASCII files.
# Secret key includes all subkeys and the master key.
#
# Usage:
#   gpg-export <fingerprint> [output-dir]
gpg-export() {
    local fp="${1:-}" output_dir="${2:-${HOME}}"

    if [[ -z "${fp}" ]]; then
        fp="$(_gpg_prompt_key_id "Key fingerprint to export")" || return 1
    fi
    _gpg_require_key "${fp}" || return 1

    mkdir -p "${output_dir}"
    local pub_file="${output_dir}/gpg-${fp}-public.asc"
    local sec_file="${output_dir}/gpg-${fp}-secret.asc"
    local rev_dir="${GNUPGHOME:-${HOME}/.gnupg}/revocations"
    local rev_file="${rev_dir}/${fp}-revocation.asc"

    log_info "Exporting public key to ${pub_file}..."
    gpg --armor --export "${fp}" > "${pub_file}"

    log_info "Exporting secret key to ${sec_file}..."
    ( umask 077; gpg --armor --export-secret-keys "${fp}" > "${sec_file}" )

    echo
    log_info "Exported:"
    echo "  Public:  ${pub_file}"
    echo "  Secret:  ${sec_file}"
    [[ -f "${rev_file}" ]] && echo "  Revoke:  ${rev_file}"
    echo
    echo "  The secret key file is armoured and passphrase-protected."
    echo "  Treat it as you would an SSH private key."
}

# gpg-export-master
# Export ONLY the master key secret material — no subkeys.
# Use this when you want to move the master offline and keep only subkeys
# on the daily-use machine.
#
# Usage:
#   gpg-export-master <fingerprint> [output-dir]
gpg-export-master() {
    local fp="${1:-}" output_dir="${2:-${HOME}}"

    if [[ -z "${fp}" ]]; then
        fp="$(_gpg_prompt_key_id "Master key fingerprint")" || return 1
    fi
    _gpg_require_key "${fp}" || return 1

    mkdir -p "${output_dir}"
    local out_file="${output_dir}/gpg-${fp}-master-only.asc"

    log_info "Exporting master key only (no subkeys) to ${out_file}..."
    ( umask 077; gpg --armor --export-secret-keys --export-options export-minimal "${fp}" \
        > "${out_file}" )

    log_info "Master key exported to: ${out_file}"
    echo
    echo "  This contains your master [C] key material only."
    echo "  Store it offline (Bitwarden, encrypted USB, etc.)."
    echo
    echo "  When ready to take the master offline:"
    echo "    gpg-remove-master ${fp}"
}

# gpg-export-subkeys
# Export subkeys only (no master key secret material).
# Import this on a machine that should not hold the master key.
#
# Usage:
#   gpg-export-subkeys <fingerprint> [output-dir]
gpg-export-subkeys() {
    local fp="${1:-}" output_dir="${2:-${HOME}}"

    if [[ -z "${fp}" ]]; then
        fp="$(_gpg_prompt_key_id "Master key fingerprint")" || return 1
    fi
    _gpg_require_key "${fp}" || return 1

    mkdir -p "${output_dir}"
    local out_file="${output_dir}/gpg-${fp}-subkeys-only.asc"

    log_info "Exporting subkeys only (master key material excluded) to ${out_file}..."
    ( umask 077; gpg --armor --export-secret-subkeys "${fp}" > "${out_file}" )

    log_info "Subkeys exported to: ${out_file}"
    echo
    echo "  This export contains only subkey material."
    echo "  The master [C] key is NOT included — it remains on this machine."
    echo "  Import with: gpg-import ${out_file}"
}

# _gpg_tmp_new <name>
# Prints the path of a fresh private (mode 0600, created under umask 077)
# temp file via mktemp -- never a predictable /tmp name. XXXXXX stays last
# so it is portable to BSD/macOS mktemp.
_gpg_tmp_new() {
    ( umask 077; mktemp "${TMPDIR:-/tmp}/${1:-gpg}.XXXXXX" )
}

# _gpg_tmp_guard <file>
# Arrange for <file> to be removed on EXIT/INT/TERM (bash) or INT/TERM
# (zsh), saving any traps the caller already had (this file is sourced into
# interactive shells, so it must not clobber them). Pair with
# _gpg_tmp_release on every return path.
#
# zsh differs from bash in two ways that matter here:
#   - zsh's trap has no -p. `trap -p ...` set "-p" as the trap command, so
#     the subshell printed "command not found: -p" on exit and nothing was
#     saved.
#   - zsh runs an EXIT trap set inside a function when that function
#     returns. Set here, it deleted <file> as soon as this guard returned,
#     and the caller then recreated it at its default umask (0644).
# So under zsh no EXIT trap is set (every caller already calls
# _gpg_tmp_release on each return path), and the existing INT/TERM traps are
# read from `trap` written to a private file: zsh clears traps inside $(...)
# subshells, so $(trap) would always be empty. Only single-line trap commands
# are saved; a multi-line one is not restored.
#
# NOTE: the INT/TERM trap only removes the file; it does not abort the
# running function. On Ctrl-C in an interactive shell the file is gone but
# the function keeps going, so later steps may fail on the missing file.
# To abort fully, run the command in a subshell or close the shell. See
# docs/troubleshooting.md, "Interrupting a command with Ctrl-C".
_gpg_tmp_guard() {
    if [[ -n "${ZSH_VERSION:-}" ]]; then
        local traps_file
        _GPG_SAVED_TRAPS=""
        if traps_file="$(_gpg_tmp_new gpg-traps)"; then
            trap >| "${traps_file}"
            _GPG_SAVED_TRAPS="$(grep -E ' (INT|TERM)$' "${traps_file}")"
            rm -f "${traps_file}"
        fi
        # shellcheck disable=SC2064  # expand the path now, deliberately
        trap "rm -f '$1'" INT TERM
        return 0
    fi
    _GPG_SAVED_TRAPS="$(trap -p EXIT INT TERM)"
    # shellcheck disable=SC2064  # expand the path now, deliberately
    trap "rm -f '$1'" EXIT INT TERM
}

# _gpg_tmp_release <file>
# Remove <file> and restore the traps saved by _gpg_tmp_guard.
_gpg_tmp_release() {
    rm -f "$1"
    trap - EXIT INT TERM
    if [[ -n "${_GPG_SAVED_TRAPS:-}" ]]; then
        eval "${_GPG_SAVED_TRAPS}"
    fi
    _GPG_SAVED_TRAPS=""
}

# _gpg_secret_tmpdir
# Prints a fresh 0700 directory for transient plaintext secret material.
# Prefers $XDG_RUNTIME_DIR (per-user tmpfs, removed at logout), then /dev/shm,
# then mktemp's default ($TMPDIR — per-user on macOS). First sweeps this
# user's leftovers older than 60 minutes from earlier interrupted runs, since
# an interactive shell function can't guarantee its own cleanup on Ctrl-C in
# both bash and zsh (security review M6).
_gpg_secret_tmpdir() {
    local base=""
    if [[ -n "${XDG_RUNTIME_DIR:-}" && -d "${XDG_RUNTIME_DIR}" && -w "${XDG_RUNTIME_DIR}" ]]; then
        base="${XDG_RUNTIME_DIR}"
    elif [[ -d /dev/shm && -w /dev/shm ]]; then
        base="/dev/shm"
    else
        base="${TMPDIR:-/tmp}"
    fi
    find "${base}" -maxdepth 1 -type d -name 'wb-gpg.*' -user "$(id -u)" -mmin +60 -exec rm -rf {} + 2>/dev/null
    ( umask 077; mktemp -d "${base%/}/wb-gpg.XXXXXX" )
}

# _gpg_bw_note_json <name> <body_file>
# Prints a Bitwarden secure-note item. The body is read from the file, never
# passed as an argument (security review M5).
_gpg_bw_note_json() {
    python3 -c '
import json, sys
with open(sys.argv[2]) as f:
    body = f.read()
print(json.dumps({
    "organizationId": None, "folderId": None, "type": 2,
    "name": sys.argv[1], "notes": body, "favorite": False,
    "secureNote": {"type": 0}, "fields": []
}))
' "$1" "$2"
}

# _gpg_bw_login_json <name> <username>
# Prints a Bitwarden Login item. The password is read from stdin.
_gpg_bw_login_json() {
    python3 -c '
import json, sys
print(json.dumps({
    "organizationId": None, "folderId": None, "type": 1,
    "name": sys.argv[1], "notes": None, "favorite": False,
    "login": {"username": sys.argv[2], "password": sys.stdin.read(), "uris": []},
    "fields": []
}))
' "$1" "$2"
}

# _gpg_bw_find_item_id <name>
# Prints the id of the item whose name matches exactly, or nothing.
_gpg_bw_find_item_id() {
    bw list items --search "$1" 2>/dev/null | python3 -c '
import json, sys
items = json.load(sys.stdin)
match = [i for i in items if i.get("name") == sys.argv[1]]
print(match[0]["id"] if match else "")
' "$1" 2>/dev/null || true
}

# _gpg_op_fill_template <category> <out_file> <title> [<field-id> ...]
# Writes an op item template to <out_file> with the title set. Values for the
# listed field ids arrive on stdin, one per field, separated by NUL bytes, so
# no value is ever an argument.
_gpg_op_fill_template() {
    local category="$1" out_file="$2" title="$3"
    shift 3
    local template
    template="$(op item template get "${category}" 2>/dev/null)" || return 1
    ( umask 077; python3 -c '
import json, sys
tpl = json.loads(sys.argv[1])
out_path, title, ids = sys.argv[2], sys.argv[3], sys.argv[4:]
values = sys.stdin.read().split("\0")
tpl["title"] = title
for field in tpl.get("fields", []):
    if field.get("id") in ids:
        field["value"] = values[ids.index(field["id"])]
with open(out_path, "w") as out:
    json.dump(tpl, out)
' "${template}" "${out_file}" "${title}" "$@" )
}

# gpg-export-bitwarden
# Export public key, secret key, and revocation certificate as Bitwarden
# secure notes. Passphrase is stored as a separate Bitwarden Login item so it
# benefits from breach monitoring and masked password history.
#
# Note naming convention:
#   <type> — [<qualifier>] <uid> (<fingerprint>)
#
# The qualifier defaults to the short hostname (hostname -s, or uname -n
# where hostname is missing) so backups from different machines are
# distinct and never clobber each other on upsert.
# Use --name to override the qualifier when the hostname is not meaningful.
#
# Requires: bw CLI and an unlocked vault (bw-unlock, from workbench-security).
#
# Usage:
#   gpg-export-bitwarden <fingerprint>
#   gpg-export-bitwarden <fingerprint> --name "work-laptop"
#   gpg-export-bitwarden <fingerprint> --master-only
#   gpg-export-bitwarden <fingerprint> --name "work-laptop" --master-only
gpg-export-bitwarden() {
    local fp="${1:-}" custom_qualifier="" master_only="" failed=0

    shift || true
    while [[ $# -gt 0 ]]; do
        case "${1}" in
            --name)        custom_qualifier="${2:-}"; shift 2 ;;
            --master-only) master_only="--master-only";  shift ;;
            *)             shift ;;
        esac
    done

    _gpg_require_bw   || return 1
    _gpg_bw_logged_in || return 1

    if [[ -z "${fp}" ]]; then
        fp="$(_gpg_prompt_key_id "Key fingerprint to back up")" || return 1
    fi
    _gpg_require_key "${fp}" || return 1

    # Qualifier: --name wins, otherwise short hostname
    local qualifier="${custom_qualifier:-$(hostname -s 2>/dev/null || uname -n)}"

    # UID from key — always included regardless of qualifier
    local uid
    uid="$(gpg --list-keys --with-colons "${fp}" 2>/dev/null \
        | awk -F: '/^uid/{print $10; exit}')"
    local uid_part="${uid:-${fp}}"

    # Shared label used in all note names
    local note_label="[${qualifier}] ${uid_part} (${fp})"

    # ── Passphrase capture ────────────────────────────────────────────────────
    # Prompt before any GPG operations so the user can bail cleanly if they
    # haven't copied the passphrase from Bitwarden yet. Empty input skips
    # Login item creation with a reminder to add it manually.
    echo
    echo "  ┌─────────────────────────────────────────────────────────────────┐"
    echo "  │  PASSPHRASE CAPTURE                                             │"
    echo "  │                                                                 │"
    echo "  │  The passphrase will be stored as a Bitwarden Login item with   │"
    echo "  │  breach monitoring. Copy it from Bitwarden before continuing.   │"
    echo "  │                                                                 │"
    echo "  │  Press Enter with no input to skip (add manually later).        │"
    echo "  └─────────────────────────────────────────────────────────────────┘"
    echo
    local passphrase=""
    _read_prompt_silent "  Passphrase (Enter to skip): " passphrase

    local store_passphrase=false
    if [[ -n "${passphrase}" ]]; then
        local passphrase_confirm=""
        _read_prompt_silent "  Confirm passphrase: " passphrase_confirm
        if [[ "${passphrase}" != "${passphrase_confirm}" ]]; then
            log_error "Passphrases do not match — skipping passphrase storage"
            log_warn  "Re-run or add the passphrase manually in Bitwarden"
            passphrase=""
        else
            store_passphrase=true
            log_info "Passphrase confirmed — will store as Login item after key export"
        fi
    else
        log_warn "No passphrase entered — skipping Login item creation"
        log_warn "Add manually in Bitwarden: GPG Key Passphrase — ${note_label}"
    fi
    echo

    log_info "Exporting keys to Bitwarden for: ${note_label}"
    echo

    local tmp_dir
    tmp_dir="$(_gpg_secret_tmpdir)" || { log_error "Could not create a private temp directory"; return 1; }

    local pub_file="${tmp_dir}/public.asc"
    local sec_file="${tmp_dir}/secret.asc"
    local sub_file="${tmp_dir}/subkeys.asc"
    local rev_dir="${GNUPGHOME:-${HOME}/.gnupg}/revocations"
    local rev_file="${rev_dir}/${fp}-revocation.asc"

    gpg --armor --export "${fp}" > "${pub_file}"
    # Created 0600 from the start — no window at the default umask.
    ( umask 077; gpg --armor --export-secret-keys "${fp}" > "${sec_file}" )

    if [[ "${master_only}" != "--master-only" ]]; then
        ( umask 077; gpg --armor --export-secret-subkeys "${fp}" > "${sub_file}" )
    fi

    # Ensure revocation cert exists
    if [[ ! -f "${rev_file}" ]]; then
        log_warn "No revocation certificate found — generating one now..."
        mkdir -p "${rev_dir}"
        chmod 700 "${rev_dir}"
        ( umask 077; gpg --output "${rev_file}" --gen-revoke "${fp}" ) || true
        chmod 600 "${rev_file}" 2>/dev/null || true
    fi

    # _bw_upsert_note <note_name> <body_file>
    # Returns non-zero if the item wasn't stored. The JSON is built first, so
    # a python3 failure is caught on its own; a pipeline's status is only its
    # last command's. The item JSON goes to bw through printf, a builtin, so
    # nothing secret reaches argv (security review M5).
    _bw_upsert_note() {
        local note_name="${1}" note_body_file="${2}" existing_id item_json
        if ! item_json="$(_gpg_bw_note_json "${note_name}" "${note_body_file}")" || [[ -z "${item_json}" ]]; then
            log_error "Could not build the Bitwarden item for: ${note_name}"
            return 1
        fi
        existing_id="$(_gpg_bw_find_item_id "${note_name}")"
        if [[ -n "${existing_id}" ]]; then
            log_info "Updating existing Bitwarden note: ${note_name}"
            printf '%s' "${item_json}" | bw encode | bw edit item "${existing_id}" >/dev/null \
                || { log_error "Bitwarden did not update: ${note_name}"; return 1; }
        else
            log_info "Creating Bitwarden note: ${note_name}"
            printf '%s' "${item_json}" | bw encode | bw create item >/dev/null \
                || { log_error "Bitwarden did not create: ${note_name}"; return 1; }
            [[ -n "$(_gpg_bw_find_item_id "${note_name}")" ]] \
                || { log_error "Bitwarden reports no item named: ${note_name}"; return 1; }
        fi
    }

    # _bw_upsert_login <item_name> <username> <password>
    # Same shape as _bw_upsert_note. The password reaches python on stdin via
    # printf (a builtin), never argv; the JSON holding it is cleared on every
    # path out.
    _bw_upsert_login() {
        local item_name="${1}" username="${2}" password="${3}" existing_id item_json
        if ! item_json="$(printf '%s' "${password}" | _gpg_bw_login_json "${item_name}" "${username}")" \
                || [[ -z "${item_json}" ]]; then
            item_json=""
            log_error "Could not build the Bitwarden Login item for: ${item_name}"
            return 1
        fi
        existing_id="$(_gpg_bw_find_item_id "${item_name}")"
        if [[ -n "${existing_id}" ]]; then
            log_info "Updating existing Bitwarden Login item: ${item_name}"
            if ! printf '%s' "${item_json}" | bw encode | bw edit item "${existing_id}" >/dev/null; then
                item_json=""
                log_error "Bitwarden did not update: ${item_name}"
                return 1
            fi
        else
            log_info "Creating Bitwarden Login item: ${item_name}"
            if ! printf '%s' "${item_json}" | bw encode | bw create item >/dev/null; then
                item_json=""
                log_error "Bitwarden did not create: ${item_name}"
                return 1
            fi
            item_json=""
            if [[ -z "$(_gpg_bw_find_item_id "${item_name}")" ]]; then
                log_error "Bitwarden reports no item named: ${item_name}"
                return 1
            fi
        fi
        item_json=""
    }

    _bw_upsert_note "GPG Public Key — ${note_label}"    "${pub_file}" || failed=$((failed + 1))
    _bw_upsert_note "GPG Secret Key — ${note_label}"    "${sec_file}" || failed=$((failed + 1))

    if [[ -f "${sub_file}" ]]; then
        _bw_upsert_note "GPG Subkeys Only — ${note_label}" "${sub_file}" || failed=$((failed + 1))
    fi

    if [[ -f "${rev_file}" ]]; then
        _bw_upsert_note "GPG Revocation Certificate — ${note_label}" "${rev_file}" || failed=$((failed + 1))
    else
        log_warn "No revocation certificate to store — generate one with: gpg-revoke ${fp}"
    fi

    if [[ "${store_passphrase}" == "true" ]]; then
        _bw_upsert_login \
            "GPG Key Passphrase — ${note_label}" \
            "${fp}" \
            "${passphrase}" || failed=$((failed + 1))
        # Clear from memory immediately after use
        passphrase=""
        passphrase_confirm=""
    fi

    rm -rf "${tmp_dir}"

    if [[ "${failed}" -gt 0 ]]; then
        echo
        log_error "Bitwarden backup INCOMPLETE for ${fp}: ${failed} item(s) were not stored — see above."
        log_error "Do not remove the master key. Fix the problem and run this again; existing items are updated, not duplicated."
        return 1
    fi

    echo
    log_info "Bitwarden backup complete for ${fp}"
    echo "  Stored notes:"
    echo "    • GPG Public Key — ${note_label}"
    echo "    • GPG Secret Key — ${note_label}"
    [[ "${master_only}" != "--master-only" ]] && \
        echo "    • GPG Subkeys Only — ${note_label}"
    [[ -f "${rev_file}" ]] && \
        echo "    • GPG Revocation Certificate — ${note_label}"
    [[ "${store_passphrase}" == "true" ]] && \
        echo "    • GPG Key Passphrase — ${note_label}  (Login item)"
    echo
    log_info "Sync to ensure notes are persisted: bw sync"
    echo
    echo "  When ready to take the master key offline:"
    echo "    gpg-remove-master ${fp}"
}

# gpg-export-1password
# Export public key, secret key, and revocation certificate as 1Password
# Secure Note items. Passphrase stored as a Login item.
#
# Note naming convention is identical to gpg-export-bitwarden:
#   <type> — [<qualifier>] <uid> (<fingerprint>)
#
# Requires: op CLI, authenticated via desktop app integration or service account
#
# Usage:
#   gpg-export-1password <fingerprint>
#   gpg-export-1password <fingerprint> --name "work-laptop"
#   gpg-export-1password <fingerprint> --vault "Secrets"
#   gpg-export-1password <fingerprint> --master-only
gpg-export-1password() {
    local fp="${1:-}" custom_qualifier="" master_only="" vault_flag="" failed=0

    shift || true
    while [[ $# -gt 0 ]]; do
        case "${1}" in
            --name)        custom_qualifier="${2:-}"; shift 2 ;;
            --vault)       vault_flag="${2:-}";       shift 2 ;;
            --master-only) master_only="--master-only";  shift ;;
            *)             shift ;;
        esac
    done

    _gpg_require_op   || return 1
    _gpg_op_logged_in || return 1

    if [[ -z "${fp}" ]]; then
        fp="$(_gpg_prompt_key_id "Key fingerprint to back up")" || return 1
    fi
    _gpg_require_key "${fp}" || return 1

    local qualifier="${custom_qualifier:-$(hostname -s 2>/dev/null || uname -n)}"
    local uid
    uid="$(gpg --list-keys --with-colons "${fp}" 2>/dev/null \
        | awk -F: '/^uid/{print $10; exit}')"
    local uid_part="${uid:-${fp}}"
    local note_label="[${qualifier}] ${uid_part} (${fp})"

    # Optional vault argument for op commands
    local vault_arg=()
    [[ -n "${vault_flag}" ]] && vault_arg=("--vault" "${vault_flag}")

    # ── Passphrase capture ────────────────────────────────────────────────────
    echo
    echo "  ┌─────────────────────────────────────────────────────────────────┐"
    echo "  │  PASSPHRASE CAPTURE                                             │"
    echo "  │                                                                 │"
    echo "  │  The passphrase will be stored as a 1Password Login item.       │"
    echo "  │  Copy it from 1Password before continuing.                      │"
    echo "  │                                                                 │"
    echo "  │  Press Enter with no input to skip (add manually later).        │"
    echo "  └─────────────────────────────────────────────────────────────────┘"
    echo
    local passphrase=""
    _read_prompt_silent "  Passphrase (Enter to skip): " passphrase

    local store_passphrase=false
    if [[ -n "${passphrase}" ]]; then
        local passphrase_confirm=""
        _read_prompt_silent "  Confirm passphrase: " passphrase_confirm
        if [[ "${passphrase}" != "${passphrase_confirm}" ]]; then
            log_error "Passphrases do not match — skipping passphrase storage"
            log_warn  "Re-run or add the passphrase manually in 1Password"
            passphrase=""
        else
            store_passphrase=true
        fi
    else
        log_warn "No passphrase entered — skipping Login item creation"
    fi
    echo

    log_info "Exporting keys to 1Password for: ${note_label}"
    echo

    local tmp_dir
    tmp_dir="$(_gpg_secret_tmpdir)" || { log_error "Could not create a private temp directory"; return 1; }

    local pub_file="${tmp_dir}/public.asc"
    local sec_file="${tmp_dir}/secret.asc"
    local sub_file="${tmp_dir}/subkeys.asc"
    local rev_dir="${GNUPGHOME:-${HOME}/.gnupg}/revocations"
    local rev_file="${rev_dir}/${fp}-revocation.asc"

    gpg --armor --export "${fp}" > "${pub_file}"
    # Created 0600 from the start — no window at the default umask.
    ( umask 077; gpg --armor --export-secret-keys "${fp}" > "${sec_file}" )

    if [[ "${master_only}" != "--master-only" ]]; then
        ( umask 077; gpg --armor --export-secret-subkeys "${fp}" > "${sub_file}" )
    fi

    if [[ ! -f "${rev_file}" ]]; then
        log_warn "No revocation certificate found — generating one now..."
        mkdir -p "${rev_dir}"
        chmod 700 "${rev_dir}"
        ( umask 077; gpg --output "${rev_file}" --gen-revoke "${fp}" ) || true
        chmod 600 "${rev_file}" 2>/dev/null || true
    fi

    # _op_upsert_note <title> <body_file>
    # Item built from `op item template get` and passed via --template, a
    # 0600 file in the private tmp_dir — never "notesPlain[text]=<secret>" in
    # argv (security review M5).
    _op_upsert_note() {
        local item_title="${1}" body_file="${2}" tpl_file rc
        tpl_file="${tmp_dir}/op-item.json"
        if ! _gpg_op_fill_template "Secure Note" "${tpl_file}" "${item_title}" notesPlain < "${body_file}"; then
            log_error "Failed to build 1Password item for: ${item_title}"
            rm -f "${tpl_file}"
            return 1
        fi
        if op item get "${item_title}" ${vault_arg[@]+"${vault_arg[@]}"} &>/dev/null; then
            log_info "Updating existing 1Password note: ${item_title}"
            op item edit "${item_title}" ${vault_arg[@]+"${vault_arg[@]}"} --template "${tpl_file}" >/dev/null
        else
            log_info "Creating 1Password note: ${item_title}"
            op item create ${vault_arg[@]+"${vault_arg[@]}"} --template "${tpl_file}" >/dev/null
        fi
        rc=$?
        rm -f "${tpl_file}"
        return ${rc}
    }

    # _op_upsert_login <title> <username> <password>
    _op_upsert_login() {
        local item_title="${1}" username="${2}" password="${3}" tpl_file rc
        tpl_file="${tmp_dir}/op-login.json"
        if ! printf '%s\0%s' "${username}" "${password}" \
                | _gpg_op_fill_template "Login" "${tpl_file}" "${item_title}" username password; then
            log_error "Failed to build 1Password Login item for: ${item_title}"
            rm -f "${tpl_file}"
            return 1
        fi
        if op item get "${item_title}" ${vault_arg[@]+"${vault_arg[@]}"} &>/dev/null; then
            log_info "Updating existing 1Password Login item: ${item_title}"
            op item edit "${item_title}" ${vault_arg[@]+"${vault_arg[@]}"} --template "${tpl_file}" >/dev/null
        else
            log_info "Creating 1Password Login item: ${item_title}"
            op item create ${vault_arg[@]+"${vault_arg[@]}"} --template "${tpl_file}" >/dev/null
        fi
        rc=$?
        rm -f "${tpl_file}"
        return ${rc}
    }

    _op_upsert_note "GPG Public Key — ${note_label}"    "${pub_file}" || failed=$((failed + 1))
    _op_upsert_note "GPG Secret Key — ${note_label}"    "${sec_file}" || failed=$((failed + 1))

    if [[ -f "${sub_file}" ]]; then
        _op_upsert_note "GPG Subkeys Only — ${note_label}" "${sub_file}" || failed=$((failed + 1))
    fi

    if [[ -f "${rev_file}" ]]; then
        _op_upsert_note "GPG Revocation Certificate — ${note_label}" "${rev_file}" || failed=$((failed + 1))
    else
        log_warn "No revocation certificate to store — generate one with: gpg-revoke ${fp}"
    fi

    if [[ "${store_passphrase}" == "true" ]]; then
        _op_upsert_login \
            "GPG Key Passphrase — ${note_label}" \
            "${fp}" \
            "${passphrase}" || failed=$((failed + 1))
        passphrase=""
        passphrase_confirm=""
    fi

    rm -rf "${tmp_dir}"

    if [[ "${failed}" -gt 0 ]]; then
        echo
        log_error "1Password backup INCOMPLETE for ${fp}: ${failed} item(s) were not stored — see above."
        log_error "Do not remove the master key. Fix the problem and run this again; existing items are updated, not duplicated."
        return 1
    fi

    echo
    log_info "1Password backup complete for ${fp}"
    echo "  Stored items:"
    echo "    • GPG Public Key — ${note_label}"
    echo "    • GPG Secret Key — ${note_label}"
    [[ "${master_only}" != "--master-only" ]] && \
        echo "    • GPG Subkeys Only — ${note_label}"
    [[ -f "${rev_file}" ]] && \
        echo "    • GPG Revocation Certificate — ${note_label}"
    [[ "${store_passphrase}" == "true" ]] && \
        echo "    • GPG Key Passphrase — ${note_label}  (Login item)"
    [[ -n "${vault_flag}" ]] && \
        echo "  Vault: ${vault_flag}"
    echo
    echo "  When ready to take the master key offline:"
    echo "    gpg-remove-master ${fp}"
}

# ── Import functions ──────────────────────────────────────────────────────────

# gpg-import
# Import a key from an armoured ASCII file.
#
# Usage:
#   gpg-import <file.asc>
gpg-import() {
    local file="${1:-}"
    if [[ -z "${file}" ]]; then
        _read_prompt "  Path to key file (.asc): " file
    fi
    [[ ! -f "${file}" ]] && { log_error "File not found: ${file}"; return 1; }

    _gpg_passphrase_ready_check "enter" || return 1
    log_info "Importing key from: ${file}"
    local gpg_output rc
    gpg_output="$(gpg --import "${file}" 2>&1)"
    rc=$?
    printf '%s\n' "${gpg_output}"
    _gpg_pinentry_cancel_hint "${gpg_output}"
    if [[ ${rc} -ne 0 ]]; then
        log_error "Import failed"
        return ${rc}
    fi

    echo
    log_info "Imported. Current secret keys:"
    gpg --list-secret-keys --keyid-format long
}

# _gpg_vault_item_rows <query> [<bitwarden folders JSON>]
# stdin: the JSON from 'bw list items' or 'op item list --format json'.
# Prints NAME, FOLDER or VAULT, UPDATED and ID, TAB-separated, one item per
# line. With no query: the items with GPG in their name. With one: the items
# whose name or ID is exactly that, or else those whose name contains it,
# ignoring case.
_gpg_vault_item_rows() {
    PYTHONIOENCODING=utf-8 python3 -c '
import json, sys
query = sys.argv[1]
try:
    folders = dict((f.get("id"), f.get("name")) for f in json.loads(sys.argv[2] or "[]"))
except (ValueError, AttributeError):
    folders = {}

def name(item):
    return item.get("title") or item.get("name") or ""

def row(item):
    if "title" in item:
        place = (item.get("vault") or {}).get("name")
        updated = item.get("updated_at")
    else:
        place = folders.get(item.get("folderId"))
        updated = item.get("revisionDate")
    cells = [name(item), place or "", (updated or "")[:10], item.get("id") or ""]
    return "\t".join(c.replace("\t", " ").replace("\r", " ").replace("\n", " ") for c in cells)

# Bitwarden lists the note with the item, so items without one (the
# passphrase Login items) are left out. 1Password is asked for notes only.
items = [i for i in json.load(sys.stdin) if "title" in i or i.get("notes")]
if query:
    found = [i for i in items if query in (name(i), i.get("id"))]
    if not found:
        found = [i for i in items if query.lower() in name(i).lower()]
else:
    found = [i for i in items if "GPG" in name(i)]
for item in found:
    print(row(item))
' "$1" "${2:-}" 2>/dev/null
}

# _gpg_show_table — TAB rows on stdin, header first, to stderr.
_gpg_show_table() {
    if command -v workbench_table &>/dev/null; then
        workbench_table >&2
    else
        command cat >&2
    fi
}

# _gpg_vault_choose <rows> <query> <name-heading> <place-heading>
# Prints the ID of the one item to import. A single match for a query is
# used; anything else is asked about, never guessed. Messages go to stderr.
_gpg_vault_choose() {
    local rows="$1" query="$2" name_head="$3" place_head="$4"
    local table="" answer="" chosen="" rc=0

    if [[ -n "${query}" && "${rows}" != *$'\n'* ]]; then
        cut -f4 <<< "${rows}"
        return 0
    fi

    table="$(printf '%s\t%s\tUPDATED\tID\n' "${name_head}" "${place_head}"; printf '%s\n' "${rows}")"
    [[ -n "${query}" ]] && log_info "More than one item matches '${query}'" >&2

    if command -v workbench_pick &>/dev/null && command -v workbench_table &>/dev/null; then
        chosen="$(workbench_pick --prompt "Item to import" --value-column 4 --hide-value <<< "${table}")" || rc=$?
    elif _wb_have_tty; then
        _gpg_show_table <<< "${table}"
        _read_prompt "  Full name or ID (q to quit): " answer
        case "${answer}" in
            ''|q|Q) rc=1 ;;
            *)
                chosen="$(_WB_GPG_ANSWER="${answer}" awk -F '\t' '
                    $1 == ENVIRON["_WB_GPG_ANSWER"] || $4 == ENVIRON["_WB_GPG_ANSWER"] { id = $4; n++ }
                    END { if (n == 1) print id }' <<< "${rows}")"
                [[ -n "${chosen}" ]] || log_error "'${answer}' doesn't name exactly one item" >&2
                ;;
        esac
    else
        rc=3
    fi

    if [[ ${rc} -eq 3 ]]; then
        _gpg_show_table <<< "${table}"
        log_error "No terminal to ask on. Pass the full name or the ID of one item." >&2
        return 1
    fi
    if [[ ${rc} -ne 0 || -z "${chosen}" ]]; then
        log_info "Nothing imported" >&2
        return 1
    fi
    printf '%s\n' "${chosen}"
}

# _gpg_vault_item_name <rows> <id>
_gpg_vault_item_name() {
    awk -F '\t' -v id="$2" '$4 == id { print $1; exit }' <<< "$1"
}

# gpg-import-bitwarden
# Pull a secret key from a Bitwarden secure note and import it into the keyring.
#
# Usage:
#   gpg-import-bitwarden                       # choose from the GPG items
#   gpg-import-bitwarden "GPG Secret Key — …"  # by name, part of a name or ID
gpg-import-bitwarden() {
    local query="${1:-}" folders="" rows="" item_id="" note_content=""
    _gpg_require_bw      || return 1
    _gpg_require_python3 || return 1
    _gpg_bw_logged_in    || return 1

    log_info "Searching Bitwarden..."
    folders="$(bw list folders 2>/dev/null)"
    rows="$(bw list items --search "${query:-GPG}" 2>/dev/null \
        | _gpg_vault_item_rows "${query}" "${folders}")" \
        || { log_error "Could not list the Bitwarden items"; return 1; }

    if [[ -z "${rows}" ]]; then
        if [[ -n "${query}" ]]; then
            log_error "No matching note found or note is empty: ${query}"
        else
            log_error "No Bitwarden note has GPG in its name"
            log_error "Pass the note's name: gpg-import-bitwarden \"<name>\""
        fi
        return 1
    fi

    item_id="$(_gpg_vault_choose "${rows}" "${query}" NAME FOLDER)" || return 1
    [[ -n "${item_id}" ]] || return 1

    log_info "Fetching note: $(_gpg_vault_item_name "${rows}" "${item_id}")"
    note_content="$(bw get item "${item_id}" 2>/dev/null \
        | PYTHONIOENCODING=utf-8 python3 -c '
import json, sys
print(json.load(sys.stdin).get("notes") or "")
' 2>/dev/null)"

    if [[ -z "${note_content}" ]]; then
        log_error "No matching note found or note is empty"
        return 1
    fi

    _gpg_passphrase_ready_check "enter" || return 1
    log_info "Importing key..."
    # Straight from memory to gpg on stdin — no plaintext file (security
    # review M6). The passphrase prompt comes from pinentry, not stdin.
    local gpg_output rc
    gpg_output="$(printf '%s\n' "${note_content}" | gpg --import 2>&1)"
    rc=$?
    printf '%s\n' "${gpg_output}"
    _gpg_pinentry_cancel_hint "${gpg_output}"

    # shellcheck disable=SC2015
    [[ ${rc} -eq 0 ]] && log_info "Import complete" || log_error "Import failed"
    return ${rc}
}

# gpg-import-1password
# Pull a secret key from a 1Password Secure Note and import it into the keyring.
#
# Usage:
#   gpg-import-1password                       # choose from the GPG items
#   gpg-import-1password "GPG Secret Key — …"  # by title, part of a title or ID
#   gpg-import-1password "GPG Secret Key — …" --vault "Secrets"
gpg-import-1password() {
    local query="" vault_flag="" rows="" item_id="" note_content=""

    while [[ $# -gt 0 ]]; do
        case "${1}" in
            --vault)   vault_flag="${2:-}"; shift; [[ $# -gt 0 ]] && shift ;;
            --vault=*) vault_flag="${1#--vault=}"; shift ;;
            *)         [[ -z "${query}" ]] && query="$1"; shift ;;
        esac
    done

    _gpg_require_op      || return 1
    _gpg_require_python3 || return 1
    _gpg_op_logged_in    || return 1

    # ${vault_flag:+...} passes --vault and its value only when one was given.
    log_info "Searching 1Password..."
    rows="$(op item list ${vault_flag:+--vault} ${vault_flag:+"${vault_flag}"} \
            --categories "Secure Note" --format json 2>/dev/null \
        | _gpg_vault_item_rows "${query}")" \
        || { log_error "Could not list the 1Password items"; return 1; }

    if [[ -z "${rows}" ]]; then
        if [[ -n "${query}" ]]; then
            log_error "No matching note found or note is empty: ${query}"
        else
            log_error "No 1Password secure note has GPG in its title"
            log_error "Pass the note's title: gpg-import-1password \"<title>\""
        fi
        return 1
    fi

    item_id="$(_gpg_vault_choose "${rows}" "${query}" TITLE VAULT)" || return 1
    [[ -n "${item_id}" ]] || return 1

    log_info "Fetching note: $(_gpg_vault_item_name "${rows}" "${item_id}")"
    # --format json: the plain output of --fields puts quotes round a value
    # with more than one line.
    note_content="$(op item get "${item_id}" ${vault_flag:+--vault} ${vault_flag:+"${vault_flag}"} \
            --fields notesPlain --format json 2>/dev/null \
        | PYTHONIOENCODING=utf-8 python3 -c '
import json, sys
field = json.load(sys.stdin)
if isinstance(field, list):
    field = field[0]
print(field.get("value") or "")
' 2>/dev/null)"

    if [[ -z "${note_content}" ]]; then
        log_error "No matching note found or note is empty"
        return 1
    fi

    _gpg_passphrase_ready_check "enter" || return 1
    log_info "Importing key..."
    # Straight from memory to gpg on stdin — no plaintext file (security
    # review M6). The passphrase prompt comes from pinentry, not stdin.
    local gpg_output rc
    gpg_output="$(printf '%s\n' "${note_content}" | gpg --import 2>&1)"
    rc=$?
    printf '%s\n' "${gpg_output}"
    _gpg_pinentry_cancel_hint "${gpg_output}"

    # shellcheck disable=SC2015
    [[ ${rc} -eq 0 ]] && log_info "Import complete" || log_error "Import failed"
    return ${rc}
}

# ── Trust ─────────────────────────────────────────────────────────────────────

# gpg-trust
# Set the owner trust level on a key.
# You almost always want 'ultimate' for your own keys.
#
# Trust levels: 2=unknown 3=none 4=marginal 5=full 6=ultimate
#
# Usage:
#   gpg-trust <fingerprint> [level]    level: unknown|none|marginal|full|ultimate
gpg-trust() {
    local fp="${1:-}" level="${2:-ultimate}"

    if [[ -z "${fp}" ]]; then
        fp="$(_gpg_prompt_key_id "Key fingerprint to set trust on")" || return 1
    fi

    # Resolve to full 40-char fingerprint — --import-ownertrust silently
    # ignores short key IDs (exits 0 but writes nothing)
    local full_fp
    full_fp="$(gpg --list-keys --with-colons "${fp}" 2>/dev/null \
        | awk -F: '/^fpr/{print $10; exit}')"
    if [[ -z "${full_fp}" ]]; then
        log_error "Could not resolve fingerprint for: ${fp}"
        return 1
    fi

    local trust_val
    case "${level}" in
        unknown)   trust_val=2 ;;
        none)      trust_val=3 ;;
        marginal)  trust_val=4 ;;
        full)      trust_val=5 ;;
        ultimate)  trust_val=6 ;;
        [1-6])     trust_val="${level}" ;;
        *) log_error "Unknown trust level '${level}'. Use: unknown|none|marginal|full|ultimate"; return 1 ;;
    esac

    log_info "Setting trust level ${level} (${trust_val}) on ${full_fp}..."
    echo "${full_fp}:${trust_val}:" | gpg --import-ownertrust 2>/dev/null
    local rc=$?
    if [[ ${rc} -ne 0 ]]; then
        log_error "Failed to set ownertrust (exit ${rc})"
        return 1
    fi
    gpg --check-trustdb 2>/dev/null
    log_info "Trust level set"

    echo
    log_info "Updated key:"
    gpg --list-secret-keys --keyid-format long "${full_fp}"
}

# ── GitHub integration ────────────────────────────────────────────────────────

# gpg-push-github
# Push a GPG public key to the authenticated GitHub account.
#
# Presents the list of local signing-capable keys, prompts for selection,
# verifies gh CLI authentication, then uploads the public key.
# Handles duplicate detection — GitHub rejects keys already present.
#
# Usage:
#   gpg-push-github              # interactive key selection
#   gpg-push-github <key-id>     # skip selection prompt
gpg-push-github() {
    local selected_keyid="${1:-}" rc=0

    # ── Preflight: gh CLI present and authenticated ───────────────────────────
    _gpg-push-github-available || {
        log_error "GitHub CLI (gh) is not installed"
        log_error "Install it with: sudo dnf install gh   # Fedora"
        log_error "                 sudo apt install gh   # Debian/Ubuntu"
        log_error "Then authenticate: gh auth login"
        return 1
    }

    local gh_user
    if ! gh_user="$(gh api user --jq '.login' 2>/dev/null)"; then
        log_error "GitHub CLI is not authenticated (or the API call failed)"
        log_error "Run: gh auth login"
        log_error "     gh auth status   # to verify scope"
        return 1
    fi
    log_info "Authenticated to GitHub as: ${gh_user}"

    # ── Collect available signing keys ────────────────────────────────────────
    local signing_keys
    signing_keys="$(_gpg_collect_signing_keys)"

    if [[ -z "${signing_keys}" ]]; then
        log_error "No signing-capable keys found in local keyring"
        log_error "Create one with: gpg-create-key"
        return 1
    fi

    # ── Key selection ─────────────────────────────────────────────────────────
    if [[ -n "${selected_keyid}" ]]; then
        local signing_ids
        signing_ids="$(cut -f1 <<< "${signing_keys}")"
        if ! grep -qx "${selected_keyid}" <<< "${signing_ids}"; then
            log_error "Key ID '${selected_keyid}' not found among local signing keys"
            log_error "Run gpg-list-signing-keys to see available keys"
            return 1
        fi
    else
        echo
        echo "═══════════════════════════════════════════════════════════════════"
        echo "  Push GPG Signing Key to GitHub"
        echo "  GitHub account: ${gh_user}"
        echo "═══════════════════════════════════════════════════════════════════"
        echo
        selected_keyid="$(_gpg_pick_signing_key "${signing_keys}")" || rc=$?
        if [[ ${rc} -eq 1 ]]; then
            log_info "Aborted"
            return 0
        fi
        if [[ ${rc} -eq 3 ]]; then
            log_error "No terminal to ask on. Pass the key ID: gpg-push-github <key-id>"
        fi
        [[ ${rc} -eq 0 && -n "${selected_keyid}" ]] || return 1
    fi

    log_info "Selected key: ${selected_keyid}"

    # ── Key title (label shown on GitHub) ─────────────────────────────────────
    local default_title
    default_title="$(hostname -s 2>/dev/null || hostname)"
    local key_title
    echo
    _read_prompt "  Key title for GitHub [${default_title}]: " key_title
    key_title="${key_title:-${default_title}}"
    log_info "Key will be uploaded as: ${key_title}"

    # ── Export public key to temp file ────────────────────────────────────────
    local tmp_file
    tmp_file="$(_gpg_tmp_new gpg-github)" || return 1
    _gpg_tmp_guard "${tmp_file}"

    if ! gpg --armor --export "${selected_keyid}" > "${tmp_file}" 2>/dev/null \
            || [[ ! -s "${tmp_file}" ]]; then
        log_error "Failed to export public key for ${selected_keyid}"
        _gpg_tmp_release "${tmp_file}"
        return 1
    fi

    # ── Upload via gh CLI ─────────────────────────────────────────────────────
    log_info "Uploading GPG key to GitHub..."
    local gh_output gh_exit
    gh_output="$(gh gpg-key add "${tmp_file}" --title "${key_title}" 2>&1)"
    gh_exit=$?

    _gpg_tmp_release "${tmp_file}"

    if [[ ${gh_exit} -eq 0 ]]; then
        log_info "GPG key uploaded successfully"
        log_info "View at: https://github.com/settings/keys"
        log_info "Note: GitHub will list the master key ID and all subkeys (sign/encrypt/auth)"
        log_info "for this entry — GPG always exports the full key block, this is expected."
    else
        log_warn "gh gpg-key add exited ${gh_exit}"
        if grep -qi "already exists\|duplicate\|already registered" <<< "${gh_output}"; then
            log_warn "Key appears to already be registered on this GitHub account"
        else
            log_error "Upload failed: ${gh_output}"
        fi
        log_info "Check: https://github.com/settings/keys"
        return 1
    fi
}

# ── GitLab integration ────────────────────────────────────────────────────────

# gpg-push-gitlab
# Push a GPG public key to the authenticated GitLab account.
#
# Usage:
#   gpg-push-gitlab              # interactive key selection
#   gpg-push-gitlab <key-id>     # skip selection prompt
gpg-push-gitlab() {
    local selected_keyid="${1:-}" rc=0

    _gpg-push-gitlab-available || {
        log_error "GitLab CLI (glab) is not installed"
        log_error "Install it with: wb tools install glab   # workbench-git"
        log_error "Then authenticate: glab auth login"
        return 1
    }

    local glab_status glab_user
    if ! glab_status="$(glab auth status 2>&1)"; then
        log_error "GitLab CLI is not authenticated"
        log_error "Run: glab auth login"
        return 1
    fi

    # Parse the username out of "✓ Logged in to gitlab.com as <user> (...)"
    glab_user="$(printf '%s\n' "${glab_status}" | grep -oE 'as [^ ]+' | head -1 | cut -d' ' -f2)"
    [[ -z "${glab_user}" ]] && glab_user="(unknown)"

    # ── Collect available signing keys ────────────────────────────────────────
    local signing_keys
    signing_keys="$(_gpg_collect_signing_keys)"

    if [[ -z "${signing_keys}" ]]; then
        log_error "No signing-capable keys found in local keyring"
        log_error "Create one with: gpg-create-key"
        return 1
    fi

    # ── Key selection ─────────────────────────────────────────────────────────
    if [[ -n "${selected_keyid}" ]]; then
        local signing_ids
        signing_ids="$(cut -f1 <<< "${signing_keys}")"
        if ! grep -qx "${selected_keyid}" <<< "${signing_ids}"; then
            log_error "Key ID '${selected_keyid}' not found among local signing keys"
            log_error "Run gpg-list-signing-keys to see available keys"
            return 1
        fi
    else
        echo
        echo "═══════════════════════════════════════════════════════════════════"
        echo "  Push GPG Signing Key to GitLab"
        echo "  GitLab account: ${glab_user}"
        echo "═══════════════════════════════════════════════════════════════════"
        echo
        selected_keyid="$(_gpg_pick_signing_key "${signing_keys}")" || rc=$?
        if [[ ${rc} -eq 1 ]]; then
            log_info "Aborted"
            return 0
        fi
        if [[ ${rc} -eq 3 ]]; then
            log_error "No terminal to ask on. Pass the key ID: gpg-push-gitlab <key-id>"
        fi
        [[ ${rc} -eq 0 && -n "${selected_keyid}" ]] || return 1
    fi

    log_info "Selected key: ${selected_keyid}"

    # ── Export public key to temp file ────────────────────────────────────────
    local tmp_file
    tmp_file="$(_gpg_tmp_new gpg-gitlab)" || return 1
    _gpg_tmp_guard "${tmp_file}"

    if ! gpg --armor --export "${selected_keyid}" > "${tmp_file}" 2>/dev/null \
            || [[ ! -s "${tmp_file}" ]]; then
        log_error "Failed to export public key for ${selected_keyid}"
        _gpg_tmp_release "${tmp_file}"
        return 1
    fi

    # glab gpg-key add takes a file path directly (no --title flag)
    log_info "Uploading GPG key to GitLab..."
    rc=0
    if glab gpg-key add "${tmp_file}" 2>/dev/null; then
        log_info "GPG key uploaded successfully"
        log_info "View at: https://gitlab.com/-/profile/gpg_keys"
    else
        local glab_exit=$?
        rc=1
        log_warn "glab gpg-key add exited ${glab_exit} — key may already be registered"
        log_warn "Check: https://gitlab.com/-/profile/gpg_keys"
    fi

    _gpg_tmp_release "${tmp_file}"
    return "${rc:-0}"
}

# ── Keyserver integration ─────────────────────────────────────────────────────

# _gpg_resolve_keyserver_candidates <alias-or-host-or-url>
# Resolve keyserver input to one or more candidate URLs to try, in order,
# printed one per line:
#   - 'openpgp'/'ubuntu' (case-insensitive)  -> single hkps:// candidate
#   - explicit hkps://... or hkp://...       -> that single candidate,
#                                                unchanged (the caller's
#                                                protocol choice is
#                                                honoured, no fallback
#                                                added)
#   - a bare hostname, no scheme             -> TWO candidates in order:
#                                                hkps://<host>, then
#                                                hkp://<host> -- the
#                                                caller tries hkps first
#                                                and only falls back to
#                                                unencrypted hkp if that
#                                                fails
# Anything else (empty, whitespace, or an explicit non-keyserver scheme
# like ftp://) is rejected outright: return 1, nothing on stdout.
#
# Self-contained — no Core API calls — so it can be sourced and unit
# tested in isolation (tests/check-gpg-push-keyserver.sh).
_gpg_resolve_keyserver_candidates() {
    local input="${1:-}" lower
    # tr, not shopt nocasematch: this file is sourced into zsh too, which has
    # no shopt. Self-contained, so no _str_lower.
    lower="$(printf '%s' "${input}" | tr '[:upper:]' '[:lower:]')"

    local -a candidates=()
    case "${lower}" in
        "")
            ;;
        openpgp)
            candidates=("hkps://keys.openpgp.org")
            ;;
        ubuntu)
            candidates=("hkps://keyserver.ubuntu.com")
            ;;
        hkps://*|hkp://*)
            candidates=("${input}")
            ;;
        *://*)
            # explicit but unsupported scheme (ftp://, https://, ...) --
            # reject rather than reinterpret as a bare host
            ;;
        *[[:space:]]*)
            ;;
        *)
            # bare hostname -- hkps first, hkp only as a fallback
            candidates=("hkps://${input}" "hkp://${input}")
            ;;
    esac

    [[ "${#candidates[@]}" -gt 0 ]] || return 1
    printf '%s\n' "${candidates[@]}"
}

# gpg-push-keyserver
# Publish a public signing key to a keyserver.
#
# Presents the same signing-key selection as gpg-push-github/gpg-push-gitlab,
# then either resolves the keyserver argument (alias, bare hostname, or
# explicit URL) or prompts for one. A bare hostname is tried over hkps
# first, falling back to unencrypted hkp only if that attempt fails, with
# a warning printed at the point of fallback so the downgrade is visible.
# Needs no CLI tool or authentication beyond gpg itself -- every keyserver
# speaks the same HKP protocol, so one parametrised function covers
# keys.openpgp.org, keyserver.ubuntu.com, and any other keyserver, rather
# than a per-server duplicate the way gpg-push-github/gpg-push-gitlab are
# per-provider (those differ because gh/glab are genuinely different
# APIs; keyservers are not).
#
# Usage:
#   gpg-push-keyserver                                 # interactive key + keyserver selection
#   gpg-push-keyserver <key-id>                         # interactive keyserver selection only
#   gpg-push-keyserver <key-id> openpgp                  # keys.openpgp.org
#   gpg-push-keyserver <key-id> ubuntu                   # keyserver.ubuntu.com
#   gpg-push-keyserver <key-id> my.keyserver.example     # bare host: hkps, then hkp on failure
#   gpg-push-keyserver <key-id> hkps://my.keyserver.example
gpg-push-keyserver() {
    local selected_keyid="${1:-}" rc=0
    local keyserver_input="${2:-}"

    # ── Collect available signing keys ────────────────────────────────────────
    local signing_keys
    signing_keys="$(_gpg_collect_signing_keys)"

    if [[ -z "${signing_keys}" ]]; then
        log_error "No signing-capable keys found in local keyring"
        log_error "Create one with: gpg-create-key"
        return 1
    fi

    # ── Key selection ─────────────────────────────────────────────────────────
    if [[ -n "${selected_keyid}" ]]; then
        local signing_ids
        signing_ids="$(cut -f1 <<< "${signing_keys}")"
        if ! grep -qx "${selected_keyid}" <<< "${signing_ids}"; then
            log_error "Key ID '${selected_keyid}' not found among local signing keys"
            log_error "Run gpg-list-signing-keys to see available keys"
            return 1
        fi
    else
        echo
        echo "═══════════════════════════════════════════════════════════════════"
        echo "  Push GPG Signing Key to a Keyserver"
        echo "═══════════════════════════════════════════════════════════════════"
        echo
        selected_keyid="$(_gpg_pick_signing_key "${signing_keys}")" || rc=$?
        if [[ ${rc} -eq 1 ]]; then
            log_info "Aborted"
            return 0
        fi
        if [[ ${rc} -eq 3 ]]; then
            log_error "No terminal to ask on. Pass the key ID: gpg-push-keyserver <key-id>"
        fi
        [[ ${rc} -eq 0 && -n "${selected_keyid}" ]] || return 1
    fi

    log_info "Selected key: ${selected_keyid}"

    # ── Keyserver selection ────────────────────────────────────────────────────
    # Bash-3.2-safe way to turn _gpg_resolve_keyserver_candidates' newline
    # output into an indexed array -- no mapfile/readarray, no nameref.
    local -a candidates=()
    local resolve_output line
    if [[ -n "${keyserver_input}" ]]; then
        if ! resolve_output="$(_gpg_resolve_keyserver_candidates "${keyserver_input}")"; then
            log_error "Unrecognised keyserver '${keyserver_input}'"
            log_error "Use 'openpgp', 'ubuntu', a bare hostname (tried via hkps, falling"
            log_error "back to hkp), or a full hkps://<host> / hkp://<host> URL"
            return 1
        fi
        while IFS= read -r line; do
            [[ -n "${line}" ]] && candidates+=("${line}")
        done <<< "${resolve_output}"
    else
        echo
        echo "  Select a keyserver:"
        echo
        echo "    1)  keys.openpgp.org      (hkps://keys.openpgp.org)"
        echo "    2)  keyserver.ubuntu.com  (hkps://keyserver.ubuntu.com)"
        echo "    3)  Custom host or URL"
        echo

        local ks_choice custom_input
        while true; do
            _read_prompt "  Select keyserver (1-3, or q to quit): " ks_choice
            [[ "${ks_choice}" == "q" || "${ks_choice}" == "Q" ]] && {
                log_info "Aborted"
                return 0
            }
            case "${ks_choice}" in
                1)
                    candidates=("hkps://keys.openpgp.org")
                    break
                    ;;
                2)
                    candidates=("hkps://keyserver.ubuntu.com")
                    break
                    ;;
                3)
                    echo
                    echo "  A bare hostname is tried over hkps:// first, falling back to"
                    echo "  hkp:// only if that fails. Enter a full hkps://... or hkp://..."
                    echo "  URL instead to use only that protocol."
                    _read_prompt "  Keyserver hostname or URL: " custom_input
                    if resolve_output="$(_gpg_resolve_keyserver_candidates "${custom_input}")"; then
                        candidates=()
                        while IFS= read -r line; do
                            [[ -n "${line}" ]] && candidates+=("${line}")
                        done <<< "${resolve_output}"
                        break
                    fi
                    log_warn "Enter a hostname, or a hkps://... / hkp://... URL"
                    ;;
                *)
                    log_warn "Invalid selection — enter 1, 2, 3, or q"
                    ;;
            esac
        done
    fi

    # ── Send the key ───────────────────────────────────────────────────────────
    # Try each candidate in order. For a bare hostname this is [hkps, hkp]
    # -- stop at the first success; only warn-and-continue past a failure
    # when there's another candidate left to try.
    local resolved_url="" gpg_output="" gpg_exit=1
    local candidate
    for candidate in "${candidates[@]}"; do
        # Only warn when this candidate is the hkp fallback of a bare-host
        # [hkps, hkp] pair (#candidates > 1) -- an explicitly requested
        # hkp:// URL is always the sole candidate, so no fallback occurred
        # and no warning is warranted for it.
        if [[ "${#candidates[@]}" -gt 1 ]]; then
            case "${candidate}" in
                hkp://*)
                    log_warn "Falling back to unencrypted hkp:// (hkps attempt failed): ${candidate}"
                    ;;
            esac
        fi
        log_info "Sending key ${selected_keyid} to ${candidate}..."
        gpg_output="$(gpg --keyserver "${candidate}" --send-keys "${selected_keyid}" 2>&1)"
        gpg_exit=$?
        if [[ ${gpg_exit} -eq 0 ]]; then
            resolved_url="${candidate}"
            break
        fi
        log_warn "${candidate} failed (exit ${gpg_exit})"
        [[ -n "${gpg_output}" ]] && log_warn "${gpg_output}"
    done

    if [[ -n "${resolved_url}" ]]; then
        log_info "Key sent successfully to ${resolved_url}"

        local is_openpgp_org=false
        case "$(printf '%s' "${resolved_url}" | tr '[:upper:]' '[:lower:]')" in
            *keys.openpgp.org*) is_openpgp_org=true ;;
        esac

        if [[ "${is_openpgp_org}" == "true" ]]; then
            echo
            log_info "keys.openpgp.org requires each UID's email address to be verified"
            log_info "before it becomes publicly searchable — gpg reporting success only"
            log_info "means the key was accepted, not that it's discoverable yet. Check"
            log_info "your inbox for a confirmation link, or manage verification at:"
            log_info "https://keys.openpgp.org/manage"
        fi
    else
        log_error "Key upload failed on every keyserver tried"
        log_info "Check network connectivity and that dirmngr is reachable"
        log_info "(try: gpgconf --kill dirmngr, then retry)"
        return 1
    fi
}

# ── Key audit ─────────────────────────────────────────────────────────────────

# _gpg_audit_policy
# The verdict rules: policy as of December 2026 (NSA advisory, 1 Dec 2026).
# Change them here and nowhere else.
#
# stdin:  TAB-separated algorithm ID, bits, curve, part, then anything.
# stdout: verdict (ok, rotate or weak), algorithm name, note, then the
#         fields after the part, unchanged.
# Algorithm IDs are gpg's: 1-3 RSA, 8 Kyber composite, 16 and 20 Elgamal,
# 17 DSA, 18 ECDH, 19 ECDSA, 22 EdDSA.
_gpg_audit_policy() {
    awk 'BEGIN { FS = OFS = "\t" }
    {
        algo = $1 + 0; bits = $2 + 0; curve = tolower($3); part = $4
        name = $3; note = ""
        if (algo >= 1 && algo <= 3) {
            name = "rsa" bits
            verdict = bits < 2048 ? "weak" : (bits < 3072 ? "rotate" : "ok")
        } else if (algo == 16 || algo == 20) {
            name = "elg" bits; verdict = "weak"
        } else if (algo == 17) {
            name = "dsa" bits; verdict = "weak"
        } else if (algo == 8) {
            if (curve !~ /^ky/) name = "kyber" bits
            verdict = "ok"
        } else if (algo == 18 || algo == 19 || algo == 22) {
            if (curve == "nistp384" || curve == "nistp521" ||
                curve == "brainpoolp384r1" || curve == "brainpoolp512r1") {
                verdict = "ok"
            } else {
                verdict = "rotate"
                if (curve == "ed448" || curve == "cv448") {
                    note = "448-bit curve; lower priority"
                } else if (curve == "ed25519" || curve == "cv25519" || curve == "nistp256" ||
                           curve == "brainpoolp256r1" || curve == "secp256k1") {
                    if (index(part, "encr"))
                        note = "exposed now"
                } else {
                    note = "curve not covered by the policy; check it"
                }
            }
        } else {
            name = "algo" algo; verdict = "rotate"
            note = "algorithm not covered by the policy; check it"
        }
        out = verdict OFS name OFS note
        for (i = 5; i <= NF; i++) out = out OFS $i
        print out
    }'
}

# _gpg_audit_parts <secret-listing> <public-listing> <all: 0|1>
# Both listings are gpg --with-colons output. Prints one TAB-separated line
# per primary key and subkey:
#   algorithm, bits, curve, part, key ID, part, state (revoked, expired or
#   empty), expiry, token ('#' stub, card serial or '+'), own (1 when there
#   is a secret key), primary fingerprint, fingerprint, UID
# The first four are _gpg_audit_policy's input.
_gpg_audit_parts() {
    awk -F: -v show_all="$3" -v now="$(date +%s)" '
        FNR == 1 { files++ }
        files == 1 {
            if ($1 == "sec" || $1 == "ssb") { token = $15; secret = 1 }
            else if ($1 == "fpr" && secret) { tokens[$10] = token; secret = 0 }
            next
        }
        function flush(i, own) {
            own = (primary in tokens)
            if (count && (own || show_all == 1)) {
                if (uid == "") uid = revoked_uid
                for (i = 1; i <= count; i++)
                    printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%d\t%s\t%s\t%s\n", \
                        algo[i], bits[i], curve[i], part[i], keyid[i], part[i], state[i], \
                        expiry[i], tokens[fpr[i]], own, primary, fpr[i], uid
            }
            count = 0
        }
        $1 == "pub" || $1 == "sub" {
            if ($1 == "pub") { flush(); primary = ""; uid = ""; revoked_uid = ""; dead = "" }
            count++
            algo[count] = $4; bits[count] = $3; curve[count] = $17; keyid[count] = $5
            expiry[count] = $7; fpr[count] = ""
            state[count] = ""
            if ($2 == "r") state[count] = "revoked"
            else if ($2 == "e" || ($7 + 0 > 0 && $7 + 0 <= now + 0)) state[count] = "expired"
            # Nothing under a revoked or expired primary key can be used.
            if ($1 == "pub") {
                part[count] = "primary"
                dead = state[count]
            } else {
                what = ""
                if (index($12, "s")) what = what ",sign"
                if (index($12, "e")) what = what ",encr"
                if (index($12, "a")) what = what ",auth"
                part[count] = what == "" ? "sub" : substr(what, 2)
                if (dead != "" && state[count] == "") state[count] = dead
            }
            next
        }
        $1 == "fpr" && count && fpr[count] == "" {
            fpr[count] = $10
            if (count == 1) primary = $10
            next
        }
        $1 == "uid" {
            text = $10
            gsub(/\\x3a/, ":", text)
            if ($2 == "r") { if (revoked_uid == "") revoked_uid = text }
            else if (uid == "") uid = text
        }
        END { flush() }
    ' "$1" "$2"
}

# _gpg_audit_report <verdicts-file> <table-file> <summary-file> <steps-file>
# Turns _gpg_audit_policy's output into the table, the summary line and the
# next steps (empty when nothing is flagged).
_gpg_audit_report() {
    awk -F '\t' -v now="$(date +%s)" -v table="$2" -v summary="$3" -v steps="$4" \
        "${_GPG_AWK_YMD}"'
        function add(text) { note = note == "" ? text : note "; " text }
        {
            verdict = $1; name = $2; note = ""
            keyid = $4; part = $5; state = $6; expiry = $7; token = $8
            own = $9; pfpr = $10; sfpr = $11; uid = $12

            expires = (expiry == "" || expiry == "0") ? "never" : ymd(expiry)
            if (token == "#") add("offline")
            else if (token != "" && token != "+") add("card")
            if (state != "") {
                verdict = "retired"
                add(state)
            } else {
                if (expires != "never" && expiry - now <= 60 * 86400)
                    add(own == 1 ? "renew: gpg-extend-expiry" : "expires soon")
                if ($3 != "") add($3)
            }
            if (own != 1) add("public only")

            total[verdict]++
            n++
            row[n] = keyid "\t" part "\t" verdict "\t" name "\t" expires "\t" uid
            notes[n] = note
            if (note != "") noted = 1

            if (part == "primary" && token == "#") offline[pfpr] = 1
            use = part
            sub(/,.*/, "", use)
            if (verdict == "ok" && part != "primary") replaced[pfpr, use] = 1
            if (verdict != "rotate" && verdict != "weak") next
            if (own != 1) { if (!(pfpr in others)) { others[pfpr] = 1; nothers++ }; next }
            if (part == "primary") { newkey[++nnew] = pfpr; flagged[pfpr] = 1; who[pfpr] = keyid "  " uid; next }
            nsub++
            sub_primary[nsub] = pfpr; sub_use[nsub] = use; sub_fpr[nsub] = sfpr
        }
        END {
            header = "KEY ID\tPART\tVERDICT\tALGO\tEXPIRES\tUID"
            print header (noted ? "\tNOTE" : "") > table
            for (i = 1; i <= n; i++) print row[i] (noted ? "\t" notes[i] : "") > table

            line = sprintf("%d ok, %d rotate, %d weak", total["ok"], total["rotate"], total["weak"])
            if (total["retired"]) line = line sprintf(", %d retired", total["retired"])
            print line > summary

            printf "" > steps
            for (i = 1; i <= nnew; i++) {
                p = newkey[i]
                print "  " who[p] ": the primary key is flagged, and a new subkey cannot fix that." > steps
                print "    You need a new key. See: wb module docs gpg lifecycle" > steps
            }
            for (i = 1; i <= nsub; i++) {
                p = sub_primary[i]
                if (p in flagged) continue
                use = sub_use[i]
                if (use != "sub" && !((p, use) in replaced) && !((p, use) in added)) {
                    added[p, use] = 1
                    add_lines[++nadd] = "    gpg --quick-add-key " p " rsa4096 " use " 2y"
                }
                if (p in offline) need_master = 1
                retire_lines[++nretire] = "    gpg --quick-set-expire " p " seconds=1 " sub_fpr[i]
            }
            if (nretire) {
                if (need_master)
                    print "  Import the master key first: gpg-import-bitwarden, gpg-import-1password or gpg-import." > steps
                if (nadd) {
                    print "  Add a replacement subkey:" > steps
                    for (i = 1; i <= nadd; i++) print add_lines[i] > steps
                }
                print "  Retire each flagged subkey once its replacement is in use:" > steps
                for (i = 1; i <= nretire; i++) print retire_lines[i] > steps
                print "  Then back the key up again, and publish it: gpg-push-github, gpg-push-gitlab." > steps
            }
            if (nothers)
                print "  " nothers " flagged key(s) are not yours. Ask each owner for a new key." > steps
        }' "$1"
}

# gpg-audit-keys [--all]
# Checks each primary key and subkey against the policy in
# _gpg_audit_policy. Read-only, and never asks for a passphrase.
#
# Usage:
#   gpg-audit-keys          # your own keys
#   gpg-audit-keys --all    # and the public keys of other people
#
# Exit status: 0 nothing flagged, 1 something to rotate or weak, 2 bad usage
# or the keys could not be read.
gpg-audit-keys() {
    local show_all=0 tmp_dir="" rc=0

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --all)     show_all=1; shift ;;
            -h|--help) printf '%s\n' "Usage: gpg-audit-keys [--all]"; return 0 ;;
            *)
                log_error "Unknown option '$1'. Usage: gpg-audit-keys [--all]"
                return 2
                ;;
        esac
    done

    if ! command -v gpg &>/dev/null; then
        log_error "gpg is not installed"
        return 2
    fi

    tmp_dir="$(_gpg_secret_tmpdir)" || { log_error "Could not create a private temp directory"; return 2; }

    if ! gpg --list-secret-keys --with-colons > "${tmp_dir}/secret" 2>/dev/null \
            || ! gpg --list-keys --with-colons > "${tmp_dir}/public" 2>/dev/null; then
        log_error "gpg could not list the keys"
        rm -rf "${tmp_dir}"
        return 2
    fi

    # An empty listing would leave awk unable to tell the two files apart.
    printf 'tru\n' >> "${tmp_dir}/secret"
    # Step by step, so that a failure is never reported as nothing flagged.
    if ! _gpg_audit_parts "${tmp_dir}/secret" "${tmp_dir}/public" "${show_all}" > "${tmp_dir}/parts" \
            || ! _gpg_audit_policy < "${tmp_dir}/parts" > "${tmp_dir}/verdicts" \
            || ! _gpg_audit_report "${tmp_dir}/verdicts" "${tmp_dir}/table" \
                    "${tmp_dir}/summary" "${tmp_dir}/steps"; then
        log_error "Could not work through the key listing"
        rm -rf "${tmp_dir}"
        return 2
    fi

    if [[ ! -s "${tmp_dir}/verdicts" ]]; then
        log_info "No keys to audit"
    else
        if command -v workbench_table &>/dev/null; then
            workbench_table --title-columns 2 < "${tmp_dir}/table"
        else
            command cat "${tmp_dir}/table"
        fi
        printf '\n'
        command cat "${tmp_dir}/summary"
        if grep -q 'exposed now' "${tmp_dir}/table"; then
            printf '%s\n' "exposed now: what is encrypted to that key today can be recorded and decrypted later."
        fi
        # Only rotate and weak parts make next steps.
        if [[ -s "${tmp_dir}/steps" ]]; then
            rc=1
            printf '\nNext steps:\n'
            command cat "${tmp_dir}/steps"
        fi
    fi
    rm -rf "${tmp_dir}"

    if command -v ssh-audit-keys &>/dev/null; then
        printf '\n%s\n' "SSH keys: run ssh-audit-keys"
    fi
    return ${rc}
}
