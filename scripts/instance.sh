#!/bin/bash
#
# Create, refresh or remove one Claude Desktop copy ("instance") with its own app identity.
# Approach adapted from TrackMyUsage (Apache-2.0) create-instance.sh / refresh-instance.sh;
# see NOTICE and their docs/findings.md for why each step exists.
#
#   instance.sh create  --app PATH --name NAME --bundle-id ID --data-dir DIR \
#                       [--code-dir DIR] [--icon FILE.icns]
#   instance.sh refresh (same flags as create; keeps the identity, re-clones from Claude.app)
#   instance.sh remove  --app PATH [--purge-data --data-dir DIR]
#
# The Swapdeck app calls this with values from its profiles.json; you can also run it
# by hand. It never touches /Applications/Claude.app and never edits app.asar.
#
set -euo pipefail

ACTION="${1:-}"; shift || true
APP=""; NAME=""; BUNDLE_ID=""; DATA_DIR=""; CODE_DIR=""; ICON=""; PURGE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --app) APP="$2"; shift 2 ;;
    --name) NAME="$2"; shift 2 ;;
    --bundle-id) BUNDLE_ID="$2"; shift 2 ;;
    --data-dir) DATA_DIR="$2"; shift 2 ;;
    --code-dir) CODE_DIR="$2"; shift 2 ;;
    --icon) ICON="$2"; shift 2 ;;
    --purge-data) PURGE=1; shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="${SRC:-/Applications/Claude.app}"
LAUNCHER_C="${LAUNCHER_C:-$HERE/../native/launcher.c}"
[ -f "$LAUNCHER_C" ] || LAUNCHER_C="$HERE/launcher.c"   # layout inside the built app
LSREG="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
REALBIN="Claude-Real"
EXEC="SwapdeckShim"

step() { printf '==> %s\n' "$1"; }
die()  { printf 'ERROR: %s\n' "$1" >&2; exit 1; }

is_running() {
  # Any process whose executable is inside this bundle. Plain string match (names may hold
  # ( ) etc.), and the path goes through the environment so the check never matches its own
  # command line. awk reads all of ps's output, so pipefail can't turn a SIGPIPE into "no".
  ps -axww -o command= | BUNDLE_BIN="$1/Contents/MacOS/" \
    awk 'index($0, ENVIRON["BUNDLE_BIN"]) == 1 { found = 1 } END { exit !found }'
}

# Path with its parent folder's symlinks and ".." resolved. Creates nothing: when the parent
# doesn't exist yet, the path is returned as given.
resolve() {
  local dir base
  dir="$(dirname "$1")"; base="$(basename "$1")"
  (cd "$dir" 2>/dev/null && printf '%s/%s\n' "$(pwd -P)" "$base") || printf '%s\n' "$1"
}

# Copies may only live in Swapdeck's own folder, never at Claude's own path.
check_app_path() {
  local real; real="$(resolve "$1")"
  [ "$real" != "$(resolve "$SRC")" ] || die "refusing to touch the main Claude app"
  case "$real" in
    "$(resolve "$HOME/Applications/Swapdeck")"/*.app|\
    "$(resolve "$HOME/Applications/Claude Switcher")"/*.app) ;;   # 2nd: pre-rename installs
    *) die "refusing: copies live in ~/Applications/Swapdeck/, not $1" ;;
  esac
}

# Claude reads per-profile policy from <data-dir>-3p/configLibrary. Writing
# disableAutoUpdates there stops the copy's own updater, which would otherwise replace the
# copy and relaunch it outside its profile. Only written when that folder does not exist,
# because it is also where Claude keeps a user's own third-party inference setup.
# Technique from claude-multiprofile (MIT).
block_updates() {
  local root="$1-3p" lib="$1-3p/configLibrary"
  [ -e "$lib" ] && { echo "    update policy folder exists; left alone"; return 0; }
  mkdir -p "$lib"
  local id; id="$(uuidgen | tr '[:upper:]' '[:lower:]')"
  printf '{\n  "disableAutoUpdates": true\n}\n' > "$lib/$id.json"
  printf '{"appliedId":"%s","entries":[{"id":"%s","name":"Default"}]}\n' "$id" "$id" > "$lib/_meta.json"
  printf '{"entryId":"%s","writtenBy":"swapdeck"}\n' "$id" > "$root/.swapdeck"
  echo "    copy's self-update disabled (rebuilt from Claude.app instead)"
}

build_bundle() {
  local out="$1"
  step "Cloning $SRC"
  cp -Rpc "$SRC" "$out"
  codesign --verify --deep --strict "$out" 2>/dev/null || { rm -rf "$out"; die "clone is not byte-faithful"; }

  step "Stamping identity ($BUNDLE_ID)"
  local pl="$out/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE_ID" "$pl"
  /usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName Claude $NAME" "$pl" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Add :CFBundleDisplayName string Claude $NAME" "$pl"
  /usr/libexec/PlistBuddy -c "Set :CFBundleExecutable $EXEC" "$pl"
  # CFBundleName must stay "Claude": Electron finds its helpers by it.
  rm -f "$out/Contents/embedded.provisionprofile"

  step "Installing launcher shim"
  mv "$out/Contents/MacOS/Claude" "$out/Contents/MacOS/$REALBIN"
  local code_def=()
  [ -n "$CODE_DIR" ] && code_def=(-DCODE_CONFIG_DIR="\"$CODE_DIR\"")
  clang -arch arm64 -arch x86_64 -O2 -Wall \
    -DREAL_BINARY="\"$REALBIN\"" -DUSER_DATA_DIR="\"$DATA_DIR\"" ${code_def[@]+"${code_def[@]}"} \
    -o "$out/Contents/MacOS/$EXEC" "$LAUNCHER_C"

  if [ -n "$ICON" ] && [ -f "$ICON" ]; then
    step "Badging icon"
    local icon_file
    icon_file=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconFile' "$pl" 2>/dev/null) || icon_file="electron"
    [ "${icon_file##*.}" = "icns" ] || icon_file="$icon_file.icns"
    if [ -f "$out/Contents/Resources/$icon_file" ]; then
      cp "$ICON" "$out/Contents/Resources/$icon_file"
    else
      echo "    $icon_file not in bundle; icon left as is"
    fi
  fi

  step "Signing (ad-hoc, inside-out)"
  local log; log="$(mktemp)"
  # Run through bash so a missing execute bit (e.g. files copied without modes) cannot break it.
  if ! DST="$out" SRC="$SRC" IDENTITY="${IDENTITY:--}" bash "$HERE/sign-clone.sh" >"$log" 2>&1; then
    grep -E 'FAILED|RESULT' "$log" >&2 || tail -n 5 "$log" >&2
    rm -f "$log"; rm -rf "$out"
    die "signing failed"
  fi
  rm -f "$log"
  xattr -dr com.apple.quarantine "$out" 2>/dev/null || true
}

case "$ACTION" in
  create|refresh)
    [ -n "$APP" ] && [ -n "$NAME" ] && [ -n "$BUNDLE_ID" ] && [ -n "$DATA_DIR" ] \
      || die "create/refresh need --app --name --bundle-id --data-dir"
    [ -d "$SRC" ] || die "Claude is not installed at $SRC"
    command -v clang >/dev/null || die "clang not found: run  xcode-select --install"
    case "$APP" in *.app) ;; *) die "--app must end in .app" ;; esac
    check_app_path "$APP"
    if [ "$ACTION" = create ]; then
      [ -e "$APP" ] && die "already exists: $APP"
    else
      [ -d "$APP" ] || die "nothing to refresh at $APP"
      is_running "$APP" && die "quit Claude $NAME before refreshing it"
    fi
    mkdir -p "$(dirname "$APP")" "$DATA_DIR"
    [ -n "$CODE_DIR" ] && mkdir -p "$CODE_DIR"
    STAGE="$(dirname "$APP")/.staging-$(basename "$APP")"
    rm -rf "$STAGE"
    build_bundle "$STAGE"
    if [ "$ACTION" = refresh ]; then
      # The build takes a while: the copy may have been opened since the first check.
      if is_running "$APP"; then rm -rf "$STAGE"; die "quit Claude $NAME before refreshing it"; fi
      OLD="$(dirname "$APP")/.old-$(basename "$APP")"
      rm -rf "$OLD"; mv "$APP" "$OLD"
      mv "$STAGE" "$APP"
      "$LSREG" -u "$OLD" >/dev/null 2>&1 || true
      rm -rf "$OLD"
    else
      mv "$STAGE" "$APP"
    fi
    "$LSREG" -f "$APP"
    block_updates "$DATA_DIR"
    VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")
    echo "OK $ACTION $APP version=$VERSION"
    ;;
  remove)
    [ -n "$APP" ] || die "remove needs --app"
    check_app_path "$APP"
    if [ -d "$APP" ]; then
      is_running "$APP" && die "quit it before removing"
      "$LSREG" -u "$APP" >/dev/null 2>&1 || true
      rm -rf "$APP"
    fi
    if [ "$PURGE" = 1 ] && [ -n "$DATA_DIR" ]; then
      case "$DATA_DIR" in */../*|*/..|*/./*) die "refusing a data folder path with . or .." ;; esac
      DATA_REAL="$(resolve "$DATA_DIR")"
      case "$DATA_REAL" in
        "$(resolve "$HOME/Library/Application Support/Swapdeck/Profiles")"/?*|\
        "$(resolve "$HOME/Library/Application Support/Claude Switcher/Profiles")"/?*) rm -rf "$DATA_REAL" "$DATA_REAL-3p" ;;   # 2nd: pre-rename installs
        *) die "refusing to delete a data folder outside Swapdeck's own" ;;
      esac
    fi
    echo "OK remove $APP"
    ;;
  *)
    echo "usage: instance.sh create|refresh|remove ..." >&2; exit 2 ;;
esac
