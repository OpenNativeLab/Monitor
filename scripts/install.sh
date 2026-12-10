#!/bin/bash
set -euo pipefail

project_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
destination="$HOME/Applications"
build_dir="${CORETELEMETRY_BUILD_DIR:-$project_dir/.build/release}"
app=''
replace=false

fail() { printf '%s\n' "$*" >&2; exit 1; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        --app|--destination)
            [[ $# -ge 2 ]] || fail "Missing value for $1."
            if [[ "$1" == --app ]]; then app="$2"; else destination="$2"; fi
            shift 2
            ;;
        --replace) replace=true; shift ;;
        --help)
            printf 'Usage: %s [--app /path/to/CoreTelemetry.app] [--destination /path] [--replace]\n' "$0"
            exit 0
            ;;
        *) fail "Unknown option: $1" ;;
    esac
done

if [[ -z "$app" ]]; then
    "$project_dir/scripts/build.sh"
    app="$build_dir/Build/Products/Release/CoreTelemetry.app"
fi

app_id() { /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist"; }
binary="$app/Contents/MacOS/CoreTelemetry"
[[ -x "$binary" && "$(app_id "$app")" == com.parkmonitor.app ]] || fail "Invalid CoreTelemetry app."
/usr/bin/codesign --verify --deep --strict "$app"

check_running() {
    local running
    running="$("$1" --running-version)" || fail "Could not check whether CoreTelemetry is running."
    [[ "$running" == 'No running CoreTelemetry instance visible.' ]] ||
        fail "Quit the running monitor before installing: $running"
}

check_running "$binary"
mkdir -p -- "$destination"
destination="$(cd -- "$destination" && pwd -P)"
target="$destination/CoreTelemetry.app"

if [[ -e "$target" || -L "$target" ]]; then
    "$replace" || fail "CoreTelemetry.app already exists. Quit it, then use --replace to preserve a backup."
    [[ ! -L "$target" && "$(app_id "$target")" == com.parkmonitor.app ]] ||
        fail "The existing app is not a replaceable CoreTelemetry bundle."
    [[ "$(cd -- "$app" && pwd -P)" != "$(cd -- "$target" && pwd -P)" ]] ||
        fail "Choose a candidate outside the installation path."
fi

stage="$(mktemp -d "$destination/.CoreTelemetry-install.XXXXXXXX")"
backup=''
cleanup() {
    local result=$?
    if [[ -n "$backup" && -d "$backup/CoreTelemetry.app" && ! -e "$target" && ! -L "$target" ]]; then
        /bin/mv -n -- "$backup/CoreTelemetry.app" "$destination/" ||
            printf 'Previous bundle remains at %s\n' "$backup/CoreTelemetry.app" >&2
    fi
    /bin/rm -rf -- "$stage"
    return "$result"
}
trap cleanup EXIT

/usr/bin/ditto "$app" "$stage/CoreTelemetry.app"
/usr/bin/codesign --verify --deep --strict "$stage/CoreTelemetry.app"
check_running "$stage/CoreTelemetry.app/Contents/MacOS/CoreTelemetry"
if [[ -e "$target" || -L "$target" ]]; then
    "$replace" && [[ ! -L "$target" && "$(app_id "$target")" == com.parkmonitor.app ]] ||
        fail "An app appeared at the destination before installation."
    backup="$(mktemp -d "$destination/CoreTelemetry-backup.XXXXXXXX")"
    /bin/mv -n -- "$target" "$backup/"
fi
/bin/mv -n -- "$stage/CoreTelemetry.app" "$destination/"
[[ ! -e "$stage/CoreTelemetry.app" ]] || fail "An app appeared at the destination during installation."
trap - EXIT
rmdir -- "$stage"
printf 'Installed: %s\n' "$target"
if [[ -n "$backup" ]]; then printf 'Previous bundle: %s\n' "$backup/CoreTelemetry.app"; fi
printf 'Launch: open %q\n' "$target"
