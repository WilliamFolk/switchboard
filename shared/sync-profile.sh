#!/usr/bin/env bash
# Brings a Claude Code config dir in line with the setup every Claude account on this PC shares,
# so each account Switchboard manages gets the same MCP servers, settings and personal skills
# without setting them up once per account.
#
# Switchboard installs this script as ~/.claude-launcher/sync-profile.sh and runs it for an
# account each time that account is picked. Run it by hand with --all after changing the shared
# setup.
#
# The shared setup is the folder ~/.claude-shared ($CLAUDE_SHARED_DIR when set). It holds your
# own servers, helper scripts and paths, so it is not part of the Switchboard repository: copy
# the folder to take it to another PC, where --import (or Setup-Switchboard) puts it in place.
# Without the folder this script does nothing.
#
#   mcp-servers.json  MCP servers by name, each in the form `claude mcp add-json` takes. Every
#                     one is registered at user scope: added when missing, replaced when
#                     different, never removed. A stdio server whose command is an absolute path
#                     that does not exist on this PC is skipped until it does.
#   settings.json     Settings every account gets. Only its "env" entries are applied.
#   bin/              Helper scripts the two files above point to, such as a headersHelper.
#   backups/          Written by this script: each config as it was before a change.
#
# In both files @HOME@ stands for the WSL home folder and @SHARED@ for the shared folder, so
# they work unchanged under another Linux user name.
#
# Skills: each personal skill in Default's ~/.claude/skills is symlinked into the account's own
# skills folder, so there is one copy to edit. Org skills from claude.ai sync into every account
# by themselves and are left alone.
#
# Usage:
#   sync-profile.sh [--quiet] [--dry-run] <config dir>   one account (Switchboard runs this)
#   sync-profile.sh [--quiet] [--dry-run] --plain        ~/.claude.json, which `claude` reads
#                                                        when CLAUDE_CONFIG_DIR is unset
#   sync-profile.sh [--quiet] [--dry-run] --all          Default, --plain and ~/.claude-profiles/*
#   sync-profile.sh --check [<folder>]                   what a shared setup holds and what it
#                                                        needs that this PC lacks; changes nothing
#   sync-profile.sh --import <folder>                    copies a shared setup brought from
#                                                        another PC into place, when there is none
#
# --quiet leaves out everything but changes and errors, which Switchboard shows and waits on.
# Safe to run any time: claude is only invoked for a server that is missing or differs, and a
# config is copied to backups/ before its first change in a run. A session that is already
# running sees new servers after /mcp or a restart.
set -uo pipefail

SHARED="${CLAUDE_SHARED_DIR:-$HOME/.claude-shared}"
SHARED="${SHARED%/}"
DEFAULT_DIR="$HOME/.claude"
CLAUDE_BIN="$(command -v claude 2>/dev/null || echo "$HOME/.local/bin/claude")"
STAMP="$(date +%Y%m%d-%H%M%S)"

MODE=sync
QUIET=0
DRY=0
TARGETS=()
FOLDERS=()

usage() {
    echo "Usage: sync-profile.sh [--quiet] [--dry-run] <config dir> | --plain | --all" >&2
    echo "       sync-profile.sh --check [<folder>] | --import <folder>" >&2
    exit 2
}

for arg in "$@"; do
    case "$arg" in
        --quiet)   QUIET=1 ;;
        --dry-run) DRY=1 ;;
        --check)   MODE=check ;;
        --import)  MODE=import ;;
        --plain)   TARGETS+=("plain") ;;
        --all)
            TARGETS+=("$DEFAULT_DIR" "plain")
            for dir in "$HOME"/.claude-profiles/*; do
                [ -d "$dir" ] && TARGETS+=("$dir")
            done
            ;;
        -*) usage ;;
        *)  FOLDERS+=("${arg%/}") ;;
    esac
done

case "$MODE" in
    sync)
        TARGETS+=("${FOLDERS[@]}")
        [ ${#TARGETS[@]} -gt 0 ] || usage
        ;;
    check)
        [ ${#TARGETS[@]} -eq 0 ] && [ ${#FOLDERS[@]} -le 1 ] || usage
        [ ${#FOLDERS[@]} -eq 0 ] || SHARED="${FOLDERS[0]}"
        ;;
    import)
        [ ${#TARGETS[@]} -eq 0 ] && [ ${#FOLDERS[@]} -eq 1 ] || usage
        ;;
esac

say()  { [ "$QUIET" -eq 1 ] || echo "$@"; }
warn() { echo "claude-shared: $*" >&2; }

# --check and --import report to a person, and Setup-Switchboard shows what they print: all of
# it, problems included, on one stream.
[ "$MODE" = sync ] || exec 2>&1

if [ "$MODE" = sync ] && [ ! -d "$SHARED" ]; then
    # No shared setup on this PC: nothing to do, and nothing worth saying.
    exit 0
fi

command -v jq >/dev/null 2>&1 || { warn "jq is not installed, so the shared setup cannot be read."; exit 1; }

# Reads one file of a shared setup folder with its placeholders filled in; {} when it is absent.
# Any other @NAME@ left in it fails the read, rather than being registered as it stands in
# every account.
read_shared() {
    local folder=$1 file="$1/$2" resolved unknown
    if [ ! -f "$file" ]; then
        echo '{}'
        return 0
    fi
    if ! resolved="$(jq -c --arg home "$HOME" --arg shared "$folder" \
        'walk(if type == "string" then gsub("@HOME@"; $home) | gsub("@SHARED@"; $shared) else . end)' \
        "$file" 2>/dev/null)"; then
        warn "$file is not valid JSON."
        return 1
    fi
    if [ "$(jq -r 'type' <<<"$resolved")" != "object" ]; then
        warn "$file should hold a JSON object."
        return 1
    fi
    unknown="$(jq -r '[.. | strings | scan("@[A-Z_]+@")] | unique | join(", ")' <<<"$resolved")"
    if [ -n "$unknown" ]; then
        warn "$file uses $unknown - only @HOME@ and @SHARED@ are known."
        return 1
    fi
    echo "$resolved"
}

# Prints why a server cannot run on this PC, or nothing when it can. Only a stdio command given
# as an absolute path is checked: a bare name is looked up on the PATH of the session that
# starts the server, which this script does not have.
missing_command() {
    local server=$1 command
    command="$(jq -r 'if (.type // "stdio") == "stdio" then .command // "" else "" end' <<<"$server")"
    case "$command" in
        /*) [ -x "$command" ] || echo "$command is not installed here" ;;
    esac
}

# What --check and --import take for a shared setup folder: one that holds at least one of its
# two files.
require_shared_folder() {
    local folder=$1
    if [ ! -d "$folder" ]; then
        warn "no such folder: $folder"
        return 1
    fi
    if [ ! -f "$folder/mcp-servers.json" ] && [ ! -f "$folder/settings.json" ]; then
        warn "$folder holds neither mcp-servers.json nor settings.json, so it is not a shared setup."
        return 1
    fi
}

# --import: copies a shared setup folder from another PC to $SHARED. Its backups stay behind:
# they are that PC's configs. Refuses to replace a shared setup that is already in place.
import_shared() {
    local source=$1
    require_shared_folder "$source" || return 1
    if [ -e "$SHARED" ]; then
        warn "$SHARED already exists - left as it is. Merge by hand, or move it away first."
        return 1
    fi
    read_shared "$source" mcp-servers.json >/dev/null || return 1
    read_shared "$source" settings.json >/dev/null || return 1

    mkdir -p -- "$SHARED" || return 1
    if ! (cd -- "$source" && tar --exclude=./backups -cf - .) | tar -xf - -C "$SHARED"; then
        rm -rf -- "$SHARED"
        warn "could not copy $source to $SHARED - nothing was kept."
        return 1
    fi
    # Private, as on the PC it came from; a copy that went through Windows has lost the modes,
    # and the helper scripts have to be executable for Claude to run them.
    find "$SHARED" -type d -exec chmod 700 {} +
    find "$SHARED" -type f -exec chmod 600 {} +
    [ ! -d "$SHARED/bin" ] || find "$SHARED/bin" -type f -exec chmod 700 {} +
    echo "Copied $source to $SHARED."
}

if [ "$MODE" = import ]; then
    import_shared "${FOLDERS[0]}"
    exit $?
fi

if [ "$MODE" = check ]; then
    require_shared_folder "$SHARED" || exit 1
fi
SHARED_SERVERS="$(read_shared "$SHARED" mcp-servers.json)" || { warn "nothing was done."; exit 1; }
SHARED_ENV="$(read_shared "$SHARED" settings.json)" || { warn "nothing was done."; exit 1; }
SHARED_ENV="$(jq -c '.env // {}' <<<"$SHARED_ENV")"

# --check: what the folder holds, in two lines ("MCP servers: ...", "Settings env: ..."), then a
# line for each part that cannot work on this PC yet.
check_shared() {
    local list name server reason script
    list="$(jq -r 'keys | join(", ")' <<<"$SHARED_SERVERS")"
    echo "MCP servers: ${list:-none}"
    list="$(jq -r 'keys | join(", ")' <<<"$SHARED_ENV")"
    echo "Settings env: ${list:-none}"

    while IFS= read -r name; do
        server="$(jq -c --arg n "$name" '.[$n]' <<<"$SHARED_SERVERS")"
        reason="$(missing_command "$server")"
        [ -z "$reason" ] || echo "Skipped until it is installed: $name - $reason."
    done < <(jq -r 'keys[]' <<<"$SHARED_SERVERS")

    # A script that picked up Windows line endings on the way fails with a confusing
    # "bad interpreter" when Claude runs it.
    for script in "$SHARED"/bin/*; do
        [ -f "$script" ] || continue
        if grep -q $'\r' -- "$script"; then
            printf '%s\n' "Has Windows line endings, so it will not run: bin/${script##*/} - fix with: sed -i 's/\r\$//' $script"
        fi
    done
    return 0
}

if [ "$MODE" = check ]; then
    check_shared
    exit $?
fi

if [ "$SHARED_SERVERS" != "{}" ] && [ ! -x "$CLAUDE_BIN" ]; then
    warn "claude not found - nothing synced."
    exit 1
fi

# The comparison ignores what claude adds or drops by itself: an absent type means stdio, and
# empty or null fields carry nothing.
NORM='def norm: (if .type == null then .type = "stdio" else . end)
    | with_entries(select(.value != null and .value != {} and .value != [] and .value != ""));'

claude_in() {
    # Runs claude against one config: a config dir, or "plain" for CLAUDE_CONFIG_DIR unset.
    local target=$1
    shift
    if [ "$target" = "plain" ]; then
        env -u CLAUDE_CONFIG_DIR "$CLAUDE_BIN" "$@"
    else
        CLAUDE_CONFIG_DIR="$target" "$CLAUDE_BIN" "$@"
    fi
}

backup_dir() {
    local dest="$SHARED/backups/$STAMP"
    mkdir -p "$dest" && chmod 700 "$SHARED/backups" "$dest"
    echo "$dest"
}

sync_servers() {
    local target=$1 config=$2 label=$3
    [ "$SHARED_SERVERS" != "{}" ] || return 0
    if [ ! -f "$config" ]; then
        warn "$label: no $config yet - sign in to the account first."
        return 1
    fi

    local name want current action err reason backed_up=0
    while IFS= read -r name; do
        want="$(jq -c --arg n "$name" '.[$n]' <<<"$SHARED_SERVERS")"
        current="$(jq -c --arg n "$name" '.mcpServers[$n] // null' "$config")"
        if [ "$current" != "null" ] && [ "$(jq -cS -n --argjson v "$current" "$NORM \$v | norm")" \
            = "$(jq -cS -n --argjson v "$want" "$NORM \$v | norm")" ]; then
            continue
        fi

        reason="$(missing_command "$want")"
        if [ -n "$reason" ]; then
            say "$label: skipped MCP server $name - $reason"
            continue
        fi

        action="added"
        [ "$current" = "null" ] || action="updated"
        if [ "$DRY" -eq 1 ]; then
            echo "$label: would have $action MCP server $name"
            continue
        fi

        if [ "$backed_up" -eq 0 ]; then
            cp -p -- "$config" "$(backup_dir)/$label.claude.json"
            backed_up=1
        fi
        [ "$current" = "null" ] || claude_in "$target" mcp remove "$name" --scope user >/dev/null 2>&1
        if err="$(claude_in "$target" mcp add-json "$name" "$want" --scope user 2>&1 >/dev/null)"; then
            echo "$label: $action MCP server $name"
        else
            warn "$label: could not register $name: $err"
        fi
    done < <(jq -r 'keys[]' <<<"$SHARED_SERVERS")
}

sync_skills() {
    local target=$1 label=$2
    # Default's own folder is the source, and plain shares it.
    if [ "$target" = "$DEFAULT_DIR" ] || [ "$target" = "plain" ]; then
        return 0
    fi

    local src name dest
    for src in "$DEFAULT_DIR"/skills/*/; do
        src="${src%/}"
        name="$(basename "$src")"
        [ "$name" = "synced" ] && continue
        [ -f "$src/SKILL.md" ] || continue
        dest="$target/skills/$name"

        if [ -L "$dest" ]; then
            [ "$(readlink -f "$dest")" = "$(readlink -f "$src")" ] && continue
            warn "$label: skills/$name links somewhere else - left as it is."
            continue
        fi
        if [ -e "$dest" ]; then
            if ! diff -rq -- "$src" "$dest" >/dev/null 2>&1; then
                warn "$label: skills/$name differs from Default's copy - left as it is."
                continue
            fi
            if [ "$DRY" -eq 1 ]; then
                echo "$label: would have replaced its identical copy of skill $name with a link"
                continue
            fi
            local keep
            keep="$(backup_dir)/$label.skills"
            mkdir -p "$keep" && mv -- "$dest" "$keep/$name" || { warn "$label: could not move skills/$name aside"; continue; }
        elif [ "$DRY" -eq 1 ]; then
            echo "$label: would have linked skill $name"
            continue
        fi

        mkdir -p "$target/skills"
        ln -s -- "$src" "$dest" && echo "$label: linked skill $name"
    done
}

sync_settings() {
    local target=$1 label=$2
    # plain has no settings file of its own: it reads Default's.
    [ "$target" = "plain" ] && return 0
    [ "$SHARED_ENV" != "{}" ] || return 0

    local file="$target/settings.json" current changed
    current="$(jq -c '.env // {}' "$file" 2>/dev/null || echo '{}')"
    changed="$(jq -r -n --argjson want "$SHARED_ENV" --argjson have "$current" \
        '[$want | to_entries[] | select($have[.key] != .value) | .key] | join(", ")')"
    [ -n "$changed" ] || return 0

    if [ "$DRY" -eq 1 ]; then
        echo "$label: would have set env $changed in settings.json"
        return 0
    fi

    if [ -f "$file" ]; then
        cp -p -- "$file" "$(backup_dir)/$label.settings.json"
    else
        printf '{}\n' > "$file"
        chmod 600 "$file"
    fi
    local tmp="$file.tmp.$$"
    if jq --argjson want "$SHARED_ENV" '.env = ((.env // {}) + $want)' "$file" > "$tmp"; then
        chmod --reference="$file" "$tmp" 2>/dev/null || chmod 600 "$tmp"
        mv -- "$tmp" "$file" && echo "$label: set env $changed in settings.json"
    else
        rm -f -- "$tmp"
        warn "$label: could not update $file"
    fi
}

status=0
for target in "${TARGETS[@]}"; do
    if [ "$target" = "plain" ]; then
        config="$HOME/.claude.json"
        label="plain"
    else
        if [ ! -d "$target" ]; then
            warn "no such config dir: $target"
            status=1
            continue
        fi
        config="$target/.claude.json"
        label="$(basename "$target")"
        [ "$target" = "$DEFAULT_DIR" ] && label="Default"
    fi

    say "== $label"
    sync_servers "$target" "$config" "$label" || status=1
    sync_skills "$target" "$label"
    sync_settings "$target" "$label"
done
exit $status
