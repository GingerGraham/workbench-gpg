#!/usr/bin/env bash
# shell/gpg-agent-conf.sh — workbench-gpg
# Which pinentry gpg-agent uses, read from and written to gpg-agent.conf
# (workbench-core D162). Function definitions only, nothing runs at source
# time: shell/installers.sh sources this file inside `wb tools`, where
# shell/gpg.sh is not loaded, so install-pinentry and gpg-agent-pinentry
# share one writer.
#
# gpg-agent.conf is the user's file. workbench-gpg writes to it only when
# asked — by gpg-agent-pinentry, or by a yes to install-pinentry's offer —
# backs it up first, and touches nothing but pinentry-program lines.
# gpg-agent.conf has no include directive, so a D82 layer can't be used.
#
# Bash 3.2 and zsh: no associative arrays, no mapfile, no ${var,,}.

_GPG_AGENT_PINENTRY_MARK_START='# >>> workbench-gpg: pinentry (gpg-agent-pinentry) >>>'
_GPG_AGENT_PINENTRY_MARK_END='# <<< workbench-gpg: pinentry <<<'

# _gpg_agent_conf_path — gpg-agent.conf in $GNUPGHOME (default ~/.gnupg).
_gpg_agent_conf_path() {
    printf '%s/gpg-agent.conf\n' "${GNUPGHOME:-${HOME}/.gnupg}"
}

# _gpg_agent_pinentry_current — the pinentry-program gpg-agent.conf sets,
# empty when it sets none. gpg-agent reads options top to bottom and the
# last one wins, so the last uncommented line is the one in force.
_gpg_agent_pinentry_current() {
    local conf; conf="$(_gpg_agent_conf_path)"
    [[ -f "${conf}" ]] || return 0
    awk '/^[[:space:]]*pinentry-program[[:space:]]/ {
            sub(/^[[:space:]]*pinentry-program[[:space:]]+/, "")
            sub(/[[:space:]]+$/, "")
            v = $0
         }
         END { if (v != "") print v }' "${conf}"
}

# _gpg_agent_pinentry_path_ok <path> — an absolute path to an executable
# file, on one line. Anything else could break the conf file or point the
# agent at nothing.
_gpg_agent_pinentry_path_ok() {
    local p="${1:-}"
    case "${p}" in
        /*) ;;
        *) log_error "pinentry path must be absolute: '${p}'"; return 1 ;;
    esac
    case "${p}" in
        *$'\n'*|*$'\r'*) log_error "pinentry path must be on one line"; return 1 ;;
    esac
    if [[ -d "${p}" || ! -x "${p}" ]]; then
        log_error "not an executable file: ${p}"
        return 1
    fi
    return 0
}

# _gpg_agent_pinentry_write <path> <replace:true|false>
# Sets pinentry-program in gpg-agent.conf. Returns 0 when the file now sets
# <path>, 1 when it was left alone or the write failed. Steps:
#   - the same path already set: nothing to do;
#   - another path set and replace=false: report it, change nothing;
#   - otherwise: back up the file (when it exists), comment out every
#     pinentry-program line outside workbench-gpg's block, drop the old
#     block, append a new block, and tell the running agent to stop so the
#     next gpg call starts one that reads it.
# zsh ties a variable named "path" to PATH: never use it as a local here.
_gpg_agent_pinentry_write() {
    local pin_path="$1" replace="${2:-false}"
    _gpg_agent_pinentry_path_ok "${pin_path}" || return 1

    local conf dir current
    conf="$(_gpg_agent_conf_path)"
    dir="$(dirname "${conf}")"
    current="$(_gpg_agent_pinentry_current)"

    if [[ "${current}" == "${pin_path}" ]]; then
        log_info "gpg-agent already uses ${pin_path} (${conf})"
        return 0
    fi
    if [[ -n "${current}" && "${replace}" != "true" ]]; then
        log_warn "${conf} already sets pinentry-program ${current}"
        log_warn "Left as it is. To use ${pin_path} instead: gpg-agent-pinentry '${pin_path}' --replace"
        return 1
    fi

    if [[ ! -d "${dir}" ]]; then
        if ! mkdir -p "${dir}" || ! chmod 700 "${dir}"; then
            log_error "could not create ${dir}"
            return 1
        fi
    fi

    local backup=""
    if [[ -f "${conf}" ]]; then
        backup="${conf}.workbench-$(date +%Y%m%d%H%M%S).bak"
        cp -p "${conf}" "${backup}" || { log_error "could not back up ${conf}; nothing changed"; return 1; }
    fi

    local tmp
    tmp="$(mktemp "${dir}/.gpg-agent.conf.XXXXXX")" || { log_error "could not write in ${dir}; nothing changed"; return 1; }
    {
        if [[ -f "${conf}" ]]; then
            awk -v s="${_GPG_AGENT_PINENTRY_MARK_START}" -v e="${_GPG_AGENT_PINENTRY_MARK_END}" '
                $0 == s { inblock = 1; next }
                inblock && $0 == e { inblock = 0; next }
                inblock { next }
                /^[[:space:]]*pinentry-program[[:space:]]/ { print "# replaced by gpg-agent-pinentry: " $0; next }
                { print }
            ' "${conf}"
        fi
        printf '%s\n' "${_GPG_AGENT_PINENTRY_MARK_START}"
        printf 'pinentry-program %s\n' "${pin_path}"
        printf '%s\n' "${_GPG_AGENT_PINENTRY_MARK_END}"
    } > "${tmp}" || { rm -f "${tmp}"; log_error "could not write ${conf}; nothing changed"; return 1; }

    chmod 600 "${tmp}"
    mv -f "${tmp}" "${conf}" || { rm -f "${tmp}"; log_error "could not replace ${conf}; nothing changed"; return 1; }

    log_info "gpg-agent will use ${pin_path} (${conf})"
    [[ -n "${backup}" ]] && log_info "Previous file kept as ${backup}"
    if command -v gpgconf &>/dev/null; then
        gpgconf --kill gpg-agent 2>/dev/null || true
        log_info "Stopped gpg-agent; the next gpg command starts it with the new pinentry"
    fi
    return 0
}

# gpg-agent-pinentry [path] [--replace]
# With no path, shows which pinentry gpg-agent uses. With a path, sets it in
# gpg-agent.conf: only when none is set, or with --replace. The file is
# backed up first and other lines are left alone.
gpg-agent-pinentry() {
    local pin_path="" replace=false
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --replace) replace=true; shift ;;
            -h|--help)
                echo "Usage: gpg-agent-pinentry [path] [--replace]"
                echo "  no path    show which pinentry gpg-agent uses"
                echo "  path       set it in $(_gpg_agent_conf_path), when none is set"
                echo "  --replace  set it even when another one is set"
                return 0 ;;
            -*) log_error "Unknown option: $1  (valid: --replace)"; return 1 ;;
            *)
                [[ -n "${pin_path}" ]] && { log_error "Usage: gpg-agent-pinentry [path] [--replace]"; return 1; }
                pin_path="$1"; shift ;;
        esac
    done

    if [[ -z "${pin_path}" ]]; then
        if [[ "${replace}" == "true" ]]; then
            log_error "--replace needs a path: gpg-agent-pinentry <path> --replace"
            return 1
        fi
        local current; current="$(_gpg_agent_pinentry_current)"
        if [[ -n "${current}" ]]; then
            echo "pinentry-program ${current}  (from $(_gpg_agent_conf_path))"
            [[ -x "${current}" ]] || log_warn "${current} is not an executable file: gpg cannot ask for a passphrase"
        else
            echo "No pinentry-program in $(_gpg_agent_conf_path): gpg-agent uses its built-in default."
            if command -v pinentry-mac &>/dev/null; then
                echo "To ask in a macOS dialog, including from IDEs and GUI clients:"
                echo "  gpg-agent-pinentry \"$(command -v pinentry-mac)\""
            elif [[ "${WORKBENCH_OS:-}" == "Mac" ]]; then
                echo "On macOS that default only works in a terminal. For a macOS dialog,"
                echo "which also works from IDEs and GUI clients:"
                echo "  wb tools install pinentry"
            fi
        fi
        return 0
    fi

    _gpg_agent_pinentry_write "${pin_path}" "${replace}"
}
