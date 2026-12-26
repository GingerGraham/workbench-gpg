#!/usr/bin/env bash
# shell/installers.sh — workbench-gpg
# install-pinentry and its per-distro helpers. Ported from
# workbench-precursor's lazy/installers-dev.sh (the pinentry slice — that
# file split five ways across Wave C modules, per the module map's own §7
# call-out).
#
# WORKBENCH_OS/WORKBENCH_DISTRO are workbench-core Core API platform facts
# (contracts/core-api.md), replacing the precursor's DOTFILES_OS/DOTFILES_DISTRO.

# _gpg_brew_missing — the stop message for a macOS install
# that needs Homebrew. `wb tools install brew` comes from workbench-distro
# (workbench-core D134), so it is named only on a host that has it; anywhere
# else the message links Homebrew. workbench_tools_lookup is core's own tool
# registry lookup, and is absent when this file is sourced outside `wb tools`.
_gpg_brew_missing() {
    if command -v workbench_tools_lookup &>/dev/null && workbench_tools_lookup brew &>/dev/null; then
        log_error "brew is required on macOS. Install it with: wb tools install brew"
    else
        log_error "brew is required on macOS. Install Homebrew from https://brew.sh, then run this again."
    fi
}

# GPG's passphrase-entry helper. Without it, gpg-agent fails key generation
# and signing with "No pinentry". Common gap on minimal/WSL images. Installs
# a terminal-capable frontend (curses/tty) — no GUI/display dependency.

_pinentry-install-rhel() {
    local elevation_cmd; elevation_cmd="$(get-elevation-command)" || return 1
    if command -v dnf &>/dev/null; then
        ${elevation_cmd} dnf install -y pinentry pinentry-tty
    else
        ${elevation_cmd} yum install -y pinentry pinentry-tty
    fi
}

_pinentry-install-debian() {
    local elevation_cmd; elevation_cmd="$(get-elevation-command)" || return 1
    ${elevation_cmd} apt-get update
    ${elevation_cmd} apt-get install -y pinentry-curses
}

_pinentry-install-suse() {
    local elevation_cmd; elevation_cmd="$(get-elevation-command)" || return 1
    ${elevation_cmd} zypper install -y pinentry
}

_pinentry-install-arch() {
    local elevation_cmd; elevation_cmd="$(get-elevation-command)" || return 1
    ${elevation_cmd} pacman -S --noconfirm pinentry
}

_pinentry-install-mac() {
    command -v brew &>/dev/null || { _gpg_brew_missing; return 1; }
    if command -v pinentry-mac &>/dev/null; then
        brew upgrade pinentry-mac 2>/dev/null || true
    else
        brew install pinentry-mac
    fi
}

# Some distros (Arch, macOS via Homebrew) install pinentry frontends without
# registering a generic `pinentry` binary via an alternatives system. Symlink
# the best available frontend into ~/.local/bin/pinentry so `command -v pinentry`
# resolves consistently everywhere, without touching system alternatives (root).
_pinentry_ensure_generic() {
    command -v pinentry &>/dev/null && return 0

    local candidate found=""
    for candidate in pinentry-tty pinentry-curses pinentry-gnome3 pinentry-qt pinentry-gtk-2 pinentry-mac; do
        if command -v "${candidate}" &>/dev/null; then
            found="$(command -v "${candidate}")"
            break
        fi
    done

    if [[ -z "${found}" ]]; then
        log_warn "pinentry: no frontend binary found after install"
        return 1
    fi

    mkdir -p "${HOME}/.local/bin"
    ln -sf "${found}" "${HOME}/.local/bin/pinentry"
    log_info "pinentry: linked $(basename "${found}") as ~/.local/bin/pinentry"

    if [[ ":${PATH}:" != *":${HOME}/.local/bin:"* ]]; then
        log_warn "${HOME}/.local/bin is not on PATH — add it in ~/.config/workbench/local/settings.sh"
    fi
}

install-pinentry() {
    log_info "Installing pinentry (GPG passphrase prompt)..."

    case "${WORKBENCH_OS}" in
        Mac) _pinentry-install-mac || return 1 ;;
        Linux)
            case "${WORKBENCH_DISTRO}" in
                rhel)   _pinentry-install-rhel   || return 1 ;;
                debian) _pinentry-install-debian || return 1 ;;
                suse)   _pinentry-install-suse   || return 1 ;;
                arch)   _pinentry-install-arch   || return 1 ;;
                *) log_error "pinentry: unknown distro (${WORKBENCH_DISTRO}) — install manually"; return 1 ;;
            esac
            ;;
        *) log_error "Unsupported OS for pinentry install"; return 1 ;;
    esac

    _pinentry_ensure_generic

    if ! command -v pinentry &>/dev/null; then
        log_warn "pinentry not on PATH after install — check ~/.local/bin is in PATH"
        return 1
    fi

    log_info "pinentry installed: $(command -v pinentry)"
    # An `if`, not `[[ … ]] && …`: as the last command, a false test would
    # become the function's exit code and fail the install on Linux.
    if [[ "${WORKBENCH_OS}" == "Mac" ]]; then
        _pinentry_offer_mac_agent
    fi
    return 0
}

# _pinentry_can_ask — a person can answer: /dev/tty opens. Works under
# `curl … | bash`, where stdin is the pipe (the D84 rule core uses).
_pinentry_can_ask() {
    { : </dev/tty; } 2>/dev/null
}

# _pinentry_offer_mac_agent — on macOS, offer to point gpg-agent at
# pinentry-mac (workbench-core D162). Homebrew's gnupg brings a terminal
# pinentry, which can't ask from an IDE, a GUI client or a script, so
# signing fails there with "Inappropriate ioctl for device". Asks only when
# a person can answer (/dev/tty opens) and gpg-agent.conf sets no pinentry;
# otherwise it prints the command. Never fails the install: always returns 0.
_pinentry_offer_mac_agent() {
    local pm current answer
    pm="$(command -v pinentry-mac 2>/dev/null)"
    [[ -n "${pm}" ]] || return 0
    if ! command -v _gpg_agent_pinentry_write &>/dev/null; then
        # shellcheck source=shell/gpg-agent-conf.sh
        . "${BASH_SOURCE[0]%/*}/gpg-agent-conf.sh" 2>/dev/null || {
            log_info "macOS: to use pinentry-mac from IDEs and GUI clients, run: gpg-agent-pinentry \"${pm}\""
            return 0
        }
    fi
    current="$(_gpg_agent_pinentry_current)"
    if [[ "${current}" == "${pm}" ]]; then
        log_info "macOS: gpg-agent already uses pinentry-mac"
        return 0
    fi
    if [[ -n "${current}" ]]; then
        log_info "macOS: $(_gpg_agent_conf_path) sets pinentry-program ${current}. To use pinentry-mac instead: gpg-agent-pinentry \"${pm}\" --replace"
        return 0
    fi
    if ! _pinentry_can_ask; then
        log_info "macOS: to use pinentry-mac from IDEs and GUI clients, run: gpg-agent-pinentry \"${pm}\""
        return 0
    fi
    _read_prompt "Use pinentry-mac for gpg-agent, so IDEs and GUI clients can ask for your passphrase? [Y/n]: " answer
    case "${answer}" in
        n|N|no|No|NO)
            log_info "Left gpg-agent.conf alone. Later: gpg-agent-pinentry \"${pm}\"" ;;
        *)
            _gpg_agent_pinentry_write "${pm}" false \
                && log_info "Test it, and tick Save in Keychain if you want: gpg-test-sign <signing-subkey-id>" ;;
    esac
    return 0
}

installed-pinentry() {
    # On macOS the tool this installs is pinentry-mac. Homebrew's gnupg brings
    # a terminal-only `pinentry` with it, which must not count as installed.
    if [[ "${WORKBENCH_OS:-}" == "Mac" ]]; then
        command -v pinentry-mac &>/dev/null
        return
    fi
    command -v pinentry &>/dev/null || [[ -x "${HOME}/.local/bin/pinentry" ]]
}
