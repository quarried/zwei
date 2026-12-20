#!/bin/sh
set -eu

repo='quarried/zwei'
case "${HOME:-}" in /?*) [ -d "$HOME" ] ;; *) false ;; esac || { echo "Set HOME to your home folder, then run this again." >&2; exit 1; }
[ "$(id -u)" -ne 0 ] || { echo "Run this without sudo. It asks for your password only if it needs it." >&2; exit 1; }
bundle_id='net.computatorium.zwei'
cache="$HOME/Library/Caches/Zwei/install"
builds="$cache/builds"
work=''
log="$HOME/Library/Logs/Zwei/install.log"
total=5
n=0
child=''
tailer=''
locked=no
interactive=yes

if [ -t 1 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-dumb}" != dumb ]; then
    e=$(printf '\033')
    B="$e[1m" D="$e[2m" R="$e[0m" RED="$e[31m" GRN="$e[32m" YLW="$e[33m" BLU="$e[34m" MAG="$e[35m" CYN="$e[36m" CL="$e[2K"
    tty=yes
else
    B='' D='' R='' RED='' GRN='' YLW='' BLU='' MAG='' CYN='' CL=''
    tty=no
fi

say() { printf '%s\n' "$*"; }
step() { n=$((n + 1)); printf '\n%s%s[%d/%d]%s %s%s%s\n' "$B" "$MAG" "$n" "$total" "$R" "$B" "$*" "$R"; }
ok() { printf '  %s✓%s %s\n' "$GRN" "$R" "$*"; }
note() { printf '  %s•%s %s\n' "$CYN" "$R" "$*"; }
warn() { printf '  %s!%s %s\n' "$YLW" "$R" "$*" >&2; }
hint() { printf '    %s%s%s\n' "$D" "$*" "$R" >&2; }
logged() { printf '\n[%s] $ %s\n' "$(date '+%H:%M:%S')" "$*" >> "$log"; }

fail() {
    printf '\n  %s%s✗ %s%s\n' "$RED" "$B" "$1" "$R" >&2
    shift
    for line in "$@"; do hint "$line"; done
    if [ -s "$log" ]; then hint "Full log: $log"; fi
    hint "After fixing the problem, run the same command again."
    if [ "$tty" = no ] && [ "$interactive" = no ]; then
        osascript -e 'display notification "See ~/Library/Logs/Zwei/install.log, then try again." with title "Zwei could not update"' >/dev/null 2>&1 || true
    fi
    exit 1
}

kill_tree() {
    for kid in $(pgrep -P "$1" 2>/dev/null); do kill_tree "$kid"; done
    kill -TERM "$1" 2>/dev/null || true
}

cleanup() {
    status=$?
    set +e
    if [ -n "$child" ]; then
        kill_tree "$child"
        wait "$child" 2>/dev/null
    fi
    [ -z "$tailer" ] || kill "$tailer" 2>/dev/null
    if [ "$locked" = yes ]; then
        if [ -n "$work" ] && [ "${src:-}" = "$builds/source" ] && [ ! -L "$src" ] && [ -f "$src/.zwei-source" ]; then
            mv "$src" "$work/checkout" || warn "Kept $src for recovery."
        fi
        [ -z "$work" ] || rm -rf "$work"
        rm -f "$cache.lock/pid"
        rmdir "$cache.lock" 2>/dev/null
    fi
    [ "$tty" = no ] || printf '\r%s' "$CL" 2>/dev/null
    exit "$status"
}

at_least() {
    awk -v version="$1" -v major="$2" -v minor="$3" 'BEGIN {
        split(version, v, ".")
        exit !(v[1]+0 > major || (v[1]+0 == major && v[2]+0 >= minor))
    }'
}

confirm() {
    [ "$interactive" = yes ] && ( : </dev/tty ) 2>/dev/null || return 1
    {
        printf '  %s?%s %s %s[y/N]%s ' "$BLU" "$R" "$1" "$D" "$R"
        IFS= read -r answer || return 1
        case "$answer" in y|Y|yes|YES) return 0 ;; *) return 1 ;; esac
    } </dev/tty >/dev/tty
}

valid_repo() {
    case "$1" in *[!A-Za-z0-9_./-]*|.*|*/.*|*/*/*) return 1 ;; ?*/?*) return 0 ;; esac
    return 1
}

valid_tag() {
    case "$1" in *[!A-Za-z0-9.+-]*) return 1 ;; esac
    printf '%s\n' "$1" | grep -Eq '^v(0|[1-9][0-9]*)[.](0|[1-9][0-9]*)[.](0|[1-9][0-9]*)(-[A-Za-z0-9-]+([.][A-Za-z0-9-]+)*)?([+][A-Za-z0-9-]+([.][A-Za-z0-9-]+)*)?$' || return 1
    case "${1%%+*}" in *-*) printf '%s\n' "${1%%+*}" | sed 's/^[^-]*-//' | grep -Eq '(^|[.])0[0-9]+([.]|$)' && return 1 ;; esac
    return 0
}

brew_path() {
    for b in "$(command -v brew 2>/dev/null || true)" /opt/homebrew/bin/brew /usr/local/bin/brew; do
        if [ -n "$b" ] && [ -x "$b" ]; then say "$b"; return 0; fi
    done
    return 1
}

homebrew() {
    b=$(brew_path) || return 127
    HOMEBREW_NO_AUTO_UPDATE=1 "$b" "$@"
}

cask_installed() { [ -d /opt/homebrew/Caskroom/zwei ] || [ -d /usr/local/Caskroom/zwei ]; }

run() {
    label=$1
    shift
    logged "$@"
    "$@" </dev/null >> "$log" 2>&1 &
    child=$!
    start=$(date +%s)
    if [ "$verbose" = yes ] || [ "$tty" = no ]; then
        note "$label"
        tail -n 0 -f "$log" 2>/dev/null &
        tailer=$!
        if wait "$child"; then rc=0; else rc=$?; fi
        { kill "$tailer" && wait "$tailer"; } 2>/dev/null || true
        child='' tailer=''
        return "$rc"
    fi
    i=0
    while kill -0 "$child" 2>/dev/null; do
        case $((i % 8)) in
            0) f='⠋' ;; 1) f='⠙' ;; 2) f='⠹' ;; 3) f='⠸' ;; 4) f='⠼' ;; 5) f='⠴' ;; 6) f='⠦' ;; *) f='⠧' ;;
        esac
        s=$(($(date +%s) - start))
        printf '\r%s  %s%s%s %s %s%d:%02d%s' "$CL" "$CYN" "$f" "$R" "$label" "$D" $((s / 60)) $((s % 60)) "$R"
        i=$((i + 1))
        sleep 0.1 2>/dev/null || sleep 1
    done
    if wait "$child"; then rc=0; else rc=$?; fi
    child=''
    s=$(($(date +%s) - start))
    printf '\r%s' "$CL"
    if [ "$rc" -eq 0 ]; then ok "$label ${D}($((s / 60)):$(printf '%02d' $((s % 60))))${R}"; fi
    return "$rc"
}

show_log_tail() {
    printf '\n  %sLast lines of the log:%s\n' "$D" "$R" >&2
    tail -n 25 "$log" | sed "s/^/    ${D}│${R} /" >&2
}

lock() {
    [ ! -L "$cache/install.lock" ] || fail "Move the linked installer lock aside."
    exec 9>> "$cache/install.lock"
    /usr/bin/lockf -s -t 0 9 || fail "Another Zwei install is running." "Wait for it to finish."
    if ! mkdir "$cache.lock" 2>/dev/null; then
        [ ! -L "$cache.lock" ] && [ -d "$cache.lock" ] && [ ! -L "$cache.lock/pid" ] || fail "Check $cache.lock before retrying."
        other=$(cat "$cache.lock/pid" 2>/dev/null || true)
        case "$other" in *[!0-9]*) fail "Invalid installer lock. Check $cache.lock." ;; esac
        if [ -n "$other" ] && kill -0 "$other" 2>/dev/null &&
            case "$(ps -o comm= -p "$other" 2>/dev/null)" in *sh) true ;; *) false ;; esac; then
            fail "Another Zwei install is running (process $other)." "Wait for it to finish."
        fi
        if [ -z "$other" ] && [ -z "$(find "$cache.lock" -maxdepth 0 -mmin +1 2>/dev/null)" ]; then
            fail "Another Zwei install is starting." "Wait a moment."
        fi
        rm -f "$cache.lock/pid"
        rmdir "$cache.lock" || fail "Check the files in $cache.lock."
        mkdir "$cache.lock" 2>/dev/null || fail "Another Zwei install is starting." "Wait a moment."
    fi
    locked=yes
    echo $$ > "$cache.lock/pid"
}

check_mac() {
    [ "$(uname -s)" = Darwin ] || fail "Zwei runs on macOS only."
    os=$(sw_vers -productVersion)
    at_least "$os" 26 0 || fail "Zwei needs macOS 26 or later. This Mac has macOS $os." "Update macOS in System Settings → General → Software Update."
    ok "macOS $os on $(uname -m)"
}

check_space() {
    free=$(df -Pk "$HOME" | awk 'NR == 2 { print int($4 / 1048576) }')
    if [ "${free:-0}" -lt 4 ]; then
        fail "Only ${free:-0} GB free. The build needs about 4 GB." "Free some space, then run this again."
    fi
    ok "${free} GB free"
}

check_apple_tools() {
    if ! xcode-select -p >/dev/null 2>&1; then
        if confirm "Install Apple's Command Line Tools now?"; then xcode-select --install >/dev/null 2>&1 || true; fi
        fail "Apple's Command Line Tools are missing." "Run: xcode-select --install" "Finish Apple's installer window first."
    fi
    if xcrun clang --version 2>&1 | grep -qi license; then
        fail "Xcode's license hasn't been accepted." "Run: sudo xcodebuild -license accept"
    fi
    xcrun --find clang >/dev/null 2>&1 || fail "Apple's compiler tools don't work." "Run: xcode-select --install"
    sdk=$(xcrun --sdk macosx --show-sdk-version 2>/dev/null) || sdk=''
    swiftc=$(xcrun --find swiftc 2>/dev/null) || swiftc=''
    swift_version=''
    if [ -n "$swiftc" ]; then
        swift_version=$("$swiftc" --version 2>&1 | sed -n 's/.*Swift version \([0-9][0-9.]*\).*/\1/p' | head -1)
    fi
    if ! at_least "$sdk" 26 0 || ! at_least "$swift_version" 6 2; then
        fail "Zwei needs the macOS 26 SDK and Swift 6.2 or later (found SDK ${sdk:-none}, Swift ${swift_version:-none})." \
            "Update Command Line Tools in System Settings → General → Software Update," \
            "or select Xcode 26 with: sudo xcode-select -s /Applications/Xcode.app"
    fi
    PATH="$(dirname "$swiftc"):$PATH"
    export PATH
    [ -d "${SDKROOT:-}" ] || SDKROOT=$(xcrun --sdk macosx --show-sdk-path) || SDKROOT=''
    [ -d "$SDKROOT" ] || fail "Could not find the macOS SDK." "Run: xcode-select --install"
    : "${CC:=/usr/bin/clang}" "${CXX:=/usr/bin/clang++}"
    export SDKROOT CC CXX
    case "$SDKROOT" in
        *[[:space:]]*) ;;
        *) : "${CFLAGS=-isysroot $SDKROOT}" "${CPPFLAGS=-isysroot $SDKROOT}" "${CXXFLAGS=-isysroot $SDKROOT}"
           export CFLAGS CPPFLAGS CXXFLAGS ;;
    esac
    probe="$work/probe"
    mkdir -p "$probe"
    printf '#include <string.h>\nint main(void) { return (int)strlen(""); }\n' > "$probe/t.c"
    if ! "$CC" -isysroot "$SDKROOT" -o "$probe/t" "$probe/t.c" > "$probe/out" 2>&1; then
        cat "$probe/out" >> "$log"
        if grep -q "file not found" "$probe/out" && [ "$(xcode-select -p)" = /Library/Developer/CommandLineTools ]; then
            fail "The C compiler can't find system headers." "Reinstall Command Line Tools:" \
                "  sudo rm -rf /Library/Developer/CommandLineTools && xcode-select --install"
        fi
        show_log_tail
        fail "The C compiler doesn't work."
    fi
    ok "macOS SDK $sdk, Swift $swift_version"
}

rust_ready() {
    command -v cargo >/dev/null 2>&1 && command -v rustc >/dev/null 2>&1 || return 1
    rust_version=$(rustc --version 2>/dev/null | awk '{print $2}')
    rust_host=$(rustc -vV 2>/dev/null | sed -n 's/^host: //p')
    at_least "$rust_version" 1 88 && [ -f "$(rustc --print sysroot)/share/doc/rust/COPYRIGHT-library.html" ] &&
        [ "$rust_host" = "$host" ]
}

check_rust() {
    for bin in "${CARGO_HOME:-$HOME/.cargo}/bin" /opt/homebrew/opt/rustup/bin /usr/local/opt/rustup/bin; do
        case ":$PATH:" in *":$bin:"*) ;; *) [ ! -d "$bin" ] || PATH="$bin:$PATH" ;; esac
    done
    export PATH
    case "$(uname -m)" in arm64) host=aarch64-apple-darwin ;; *) host=x86_64-apple-darwin ;; esac
    rust_host=''
    if rust_ready; then ok "Rust $rust_version"; return; fi
    case "$rust_host" in ''|"$host") ;; *) warn "Your Rust builds for $rust_host, but this Mac needs $host." ;; esac
    toolchain="stable-$host"
    manager=$(command -v rustup || true)
    if [ -z "$manager" ]; then
        brew_path >/dev/null ||
            fail "Zwei needs Rust 1.88 or later for $host." "Install it from https://rustup.rs and choose the default options."
        confirm "Install rustup with Homebrew?" ||
            fail "Zwei needs Rust 1.88 or later for $host." "Run: brew install rustup"
        run "Installing rustup" homebrew install rustup || { show_log_tail; fail "Homebrew could not install rustup."; }
        manager="$(homebrew --prefix rustup)/bin/rustup"
    fi
    confirm "Install the stable Rust toolchain for $host with rustup?" ||
        fail "Zwei needs Rust 1.88 or later for $host with rust-docs." "Run: rustup toolchain install $toolchain --profile minimal --component rust-docs"
    run "Installing Rust" "$manager" toolchain install "$toolchain" --profile minimal --component rust-docs ||
        { show_log_tail; fail "rustup could not install Rust."; }
    compiler=$("$manager" which --toolchain "$toolchain" rustc) || fail "rustup could not find the Rust it installed."
    PATH="$(dirname "$compiler"):$PATH"
    export PATH
    rust_ready || fail "Rust 1.88 or later for $host, Cargo and rust-docs are required." \
        "Run: rustup default $toolchain && rustup component add rust-docs"
    ok "Rust $rust_version"
}

download() {
    /usr/bin/curl -qfsSL --proto '=https' --proto-redir '=https' --globoff \
        --connect-timeout 15 --speed-limit 1024 --speed-time 60 --max-filesize "$3" -o "$2" "$1" 2>> "$log"
}

release_info() {
    tag=$want_tag
    archive=''
    manifest="$work/release.json"
    endpoint=latest
    [ -z "$tag" ] || endpoint="tags/$tag"
    if download "https://api.github.com/repos/$repo/releases/$endpoint" "$manifest" 2097152; then
        published=$(plutil -extract tag_name raw -o - "$manifest") || fail "Invalid release information."
        [ -z "$tag" ] || [ "$tag" = "$published" ] || fail "The requested release changed."
        tag=$published
    elif [ -n "$tag" ]; then
        manifest=''
    fi
    valid_tag "$tag" || fail "Could not find a published Zwei release." "Check your connection and https://github.com/$repo/releases or specify --tag vX.Y.Z."
    version=${tag#v}
    [ -n "$manifest" ] || return 0
    name="Zwei-$version-macos-$(uname -m).tar.gz"
    count=$(plutil -extract assets raw -o - "$manifest") || fail "Invalid release assets."
    case "$count" in ''|*[!0-9]*) fail "Invalid release asset count." ;; esac
    sum=''
    index=0
    while [ "$index" -lt "$count" ]; do
        asset=$(plutil -extract "assets.$index.name" raw -o - "$manifest") || fail "Invalid release asset."
        case "$asset" in
            "$name") archive=$name ;;
            "$name.sha256") sum=$asset ;;
        esac
        index=$((index + 1))
    done
    if [ -n "$archive$sum" ] && { [ -z "$archive" ] || [ -z "$sum" ]; }; then
        fail "The release is missing its archive or checksum." "Wait for the release to finish uploading."
    fi
}

signed_bundle() {
    base="https://github.com/$repo/releases/download/$tag/$archive"
    download "$base.sha256" "$work/checksum" 1024 && download "$base" "$work/$archive" 268435456 ||
        fail "Could not download the signed release."
    actual=$(cd "$work" && /usr/bin/shasum -a 256 "$archive")
    [ "$actual" = "$(cat "$work/checksum")" ] || fail "The release checksum did not match."
    mkdir "$work/unpacked"
    /usr/bin/tar -xzf "$work/$archive" -C "$work/unpacked" || fail "Could not unpack the release."
    built="$work/unpacked/Zwei.app"
    is_zwei "$built" && [ "$(plutil -extract CFBundleShortVersionString raw -o - "$built/Contents/Info.plist")" = "$version" ] ||
        fail "The downloaded application does not match Zwei $version."
    team=$(signing_team "$built")
    [ -n "$team" ] || fail "This archive has no Developer ID signature."
    [ -z "$installed_team" ] || [ "$team" = "$installed_team" ] || fail "The release was signed by a different Apple developer team."
    requirement="=anchor apple generic and identifier \"$bundle_id\" and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"$team\""
    for code in "$built" "$built/Contents/Helpers/zwei"; do
        [ ! -L "$code" ] && /usr/bin/codesign --verify --deep --strict -R "$requirement" "$code" 2>> "$log" ||
            fail "Could not verify the Developer ID signature of $code."
    done
    /usr/bin/syspolicy_check distribution "$built" >> "$log" 2>&1 || fail "macOS could not verify this release."
    ok "Verified Zwei $version"
}

signing_team() {
    /usr/bin/codesign -d --verbose=4 "$1" 2>&1 | sed -nE 's/^TeamIdentifier=([A-Z0-9]{10})$/\1/p'
}

fetch_source() (
    git_clean() {
        env -i PATH="$PATH" HOME="$HOME" TMPDIR="${TMPDIR:-/tmp}" GIT_ALLOW_PROTOCOL=https \
            GIT_TERMINAL_PROMPT=0 GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 \
            /usr/bin/git -c core.hooksPath=/dev/null -c http.followRedirects=false "$@"
    }
    archive="$builds/source.tar.gz"
    receipt="$builds/source.sha256"
    if [ "$clean" = no ] && [ -f "$archive" ] && [ -f "$receipt" ] &&
        [ "$(cat "$receipt")" = "$repo $tag $(shasum -a 256 "$archive")" ]; then
        mkdir "$src" && tar -xzf "$archive" -C "$src" || exit 1
    else
        git_clean init --quiet --template= "$src" || exit 1
        git_clean -C "$src" fetch --quiet --depth=1 --no-tags "https://github.com/$repo.git" "refs/tags/$tag" || exit 1
        git_clean -C "$src" checkout --quiet --detach FETCH_HEAD || exit 1
        git_clean -C "$src" archive --format=tar.gz -o "$work/source.tar.gz" HEAD || exit 1
        mv -f "$work/source.tar.gz" "$archive" || exit 1
        printf '%s %s %s\n' "$repo" "$tag" "$(shasum -a 256 "$archive")" > "$work/receipt" || exit 1
        mv -f "$work/receipt" "$receipt" || exit 1
    fi
    [ "v$(sed -n 's/^version = "\([^"]*\)"$/\1/p' "$src/Cargo.toml" | head -1)" = "$tag" ]
)

get_source() {
    if [ "$version" = 0.3.0 ]; then
        note "On upgrade, 0.3.0 resets init.lua and init.lua.bak once. Recover the old files from Trash or your config folder. Packages, workflows and data stay in place."
    fi
    prepare_builds
    src="$work/source"
    if ! run "Preparing Zwei $version" fetch_source; then
        show_log_tail
        fail "Could not prepare Zwei $version from GitHub." "Check your connection and release tag."
    fi
    [ -d "$src/app" ] && [ ! -L "$src/app" ] && [ ! -e "$src/app/.build" ] && [ ! -L "$src/app/.build" ] ||
        fail "Invalid application source directory."
    (set -C; echo 'Zwei checkout' > "$src/.zwei-source")
    mv "$src" "$builds/source"
    src="$builds/source"
    if [ -d "$builds/swift" ]; then mv "$builds/swift" "$src/app/.build"; fi
}

prepare_builds() {
    if mkdir "$builds" 2>/dev/null; then
        printf '%s\n' 'Zwei build cache' > "$builds/.owner"
    fi
    [ -d "$builds" ] && [ ! -L "$builds" ] && [ ! -L "$builds/.owner" ] &&
        [ -f "$builds/.owner" ] && [ "$(cat "$builds/.owner")" = 'Zwei build cache' ] ||
        fail "Move $builds aside before building."
    for dir in "$builds/target" "$builds/swift" "$builds/source" "$builds/source.tar.gz" "$builds/source.sha256"; do
        [ ! -L "$dir" ] || fail "Move the linked build cache at $dir aside."
    done
    for file in "$builds/source.tar.gz" "$builds/source.sha256"; do
        [ ! -e "$file" ] || [ -f "$file" ] || fail "Check $file before continuing."
    done
    if [ -e "$builds/source" ]; then
        marker="$builds/source/.zwei-source"
        [ ! -L "$marker" ] && [ -f "$marker" ] && [ "$(cat "$marker")" = 'Zwei checkout' ] ||
            fail "Move $builds/source aside before building."
        mv "$builds/source" "$work/interrupted"
    fi
    if [ "$clean" = yes ]; then rm -rf "$builds/target" "$builds/swift"; fi
}

bundle() { run "$1" sh -c 'cd "$1" && if [ -f scripts/dev ]; then sh scripts/dev bundle; else ./scripts/bundle.sh; fi' sh "$src"; }

build() {
    export CARGO_TARGET_DIR="$builds/target" ZWEI_REPO="$repo"
    if bundle "Building Zwei $version (first builds take a few minutes)"; then return; fi
    warn "The build failed. Trying once more."
    if bundle "Building Zwei $version again"; then return; fi
    warn "The build failed again. Clearing the Swift build cache."
    rm -rf "$src/app/.build"
    if ! bundle "Rebuilding Zwei $version"; then
        show_log_tail
        fail "Zwei $version did not build." "If the log names a missing tool or header, reinstall Command Line Tools:" \
            "  sudo rm -rf /Library/Developer/CommandLineTools && xcode-select --install" \
            "Report other errors at https://github.com/$repo/issues with the log attached."
    fi
}

is_zwei() {
    [ ! -L "$1" ] && [ -d "$1" ] && [ -x "$1/Contents/MacOS/Zwei" ] || return 1
    case "$(plutil -extract CFBundleIdentifier raw -o - "$1/Contents/Info.plist" 2>/dev/null)" in
        "$bundle_id") return 0 ;;
    esac
    return 1
}

select_destination() {
    target_dir=$want_dir
    if [ -z "$target_dir" ]; then
        for candidate in /Applications "$HOME/Applications"; do
            if is_zwei "$candidate/Zwei.app"; then target_dir=$candidate; break; fi
        done
    fi
    if [ -z "$target_dir" ]; then
        if [ -w /Applications ]; then target_dir=/Applications; else target_dir="$HOME/Applications"; fi
    fi
    mkdir -p "$target_dir" 2>/dev/null || fail "Could not create $target_dir." "Choose another folder with --dir."
    [ -w "$target_dir" ] || fail "Can't write to $target_dir." "Choose another folder with --dir, for example --dir ~/Applications"
    [ ! -L "$target_dir/Zwei.app" ] || fail "Choose a destination without a linked Zwei.app."
    if [ -e "$target_dir/Zwei.app" ] && ! is_zwei "$target_dir/Zwei.app"; then
        fail "$target_dir/Zwei.app exists but isn't Zwei." "Move it away, then run this again."
    fi
    app="$target_dir/Zwei.app"
    installed_team=''
    if is_zwei "$app"; then installed_team=$(signing_team "$app"); fi
}

install_app() {
    is_zwei "$built" || fail "The build did not produce Zwei.app."
    if cask_installed; then
        fail "Homebrew manages a Zwei installation." "Update it with brew upgrade --cask zwei."
    fi
    helper="$built/Contents/Helpers/zwei"
    case "$version" in
        0.[012].*) "$helper" app stop </dev/null >> "$log" 2>&1 || fail "Quit Zwei and try again." ;;
    esac
    set -- install --from-app "$built" --dir "$target_dir"
    if [ "$launch" = no ]; then set -- "$@" --no-launch; fi
    logged zwei "$@"
    if ! "$helper" "$@" </dev/null > "$work/install-result" 2>&1; then
        cat "$work/install-result" >> "$log"
        show_log_tail
        fail "Check the installation at $app." "If the new version was installed, open it in Finder."
    fi
    ok "Installed $app"
    cat "$work/install-result" >> "$log"
    grep '^Previous ' "$work/install-result" || true
}

finish() {
    printf '\n  %s%s✨ Zwei %s is installed.%s\n\n' "$B" "$GRN" "$version" "$R"
    if [ "$launch" = no ]; then note "Open $app in Finder to start Zwei."; fi
    case "$version" in
        0.[012].*|0.3.0|0.3.1) note "Use the Zwei menu bar icon to open Settings and check your launcher shortcut." ;;
        *) note "Open Permissions from the Zwei menu bar icon to choose access. Everything is optional." ;;
    esac
    note "Accessibility enables window controls. Screen Recording enables previews and screenshots."
    if [ -z "$(signing_team "$app")" ]; then note "macOS may ask again when a locally built copy changes."; fi
    note "Press ⌘, in the launcher to change the hotkey, theme and more."
    link="$HOME/.local/bin/zwei"
    if [ -L "$link" ] && [ "$(readlink "$link")" = "$app/Contents/Helpers/zwei" ]; then
        note "Update with $link update, or run this installer again."
        case ":$PATH:" in
            *":$HOME/.local/bin:"*) ;;
            *) hint "Add ~/.local/bin to your PATH to use the zwei command." ;;
        esac
    else
        note "Your CLI is at $app/Contents/Helpers/zwei. Existing commands were kept."
    fi
}

uninstall_zwei() {
    if [ -z "$want_dir" ] && cask_installed; then
        confirm "Homebrew installed Zwei. Remove it with Homebrew now?" ||
            fail "Homebrew installed Zwei." "Run: brew uninstall --cask zwei"
        run "Removing Homebrew's Zwei" homebrew uninstall --cask zwei ||
            { show_log_tail; fail "Homebrew could not remove Zwei."; }
        if [ "$purge" = yes ]; then warn "Homebrew removed the app. Review your settings and data manually."; fi
        return
    fi
    dir=$want_dir
    if [ -z "$dir" ]; then
        for candidate in /Applications "$HOME/Applications"; do
            if is_zwei "$candidate/Zwei.app"; then dir=$candidate; break; fi
        done
    fi
    [ -n "$dir" ] || fail "No Zwei installation found. Use uninstall --dir folder to select one."
    app="$dir/Zwei.app"
    helper="$app/Contents/Helpers/zwei"
    is_zwei "$app" && [ -x "$helper" ] && [ ! -L "$helper" ] &&
        /usr/bin/codesign --verify --deep --strict -R "=identifier \"$bundle_id\"" "$app" &&
        /usr/bin/codesign --verify --strict -R "=identifier \"$bundle_id\"" "$helper" ||
        fail "Could not verify $app." "Quit Zwei and move only the intended app to the Trash in Finder. Settings and data were kept."
    version=$(plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist")
    case "$version" in
        0.[012].*) fail "This older helper may also remove other copies." "Update first, or quit Zwei and move $app to the Trash in Finder." ;;
    esac
    set -- uninstall --yes
    if [ "$purge" = yes ]; then set -- "$@" --purge; fi
    logged zwei "$@"
    "$helper" "$@" </dev/null || fail "Uninstall stopped. Review the paths above before trying again."
    [ ! -e "$app" ] || fail "Move $app to the Trash in Finder."
    ok "Removed $app"
    if [ "$purge" = no ]; then hint "Your settings are kept."; fi
}

main() {
    mode=install
    if [ "${1:-}" = uninstall ]; then mode=uninstall; shift; fi
    want_dir=''
    want_tag=''
    verbose=no
    launch=yes
    clean=no
    purge=no
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --dir)
                [ "$#" -ge 2 ] || fail "Supply a folder after --dir."
                case "$2" in ''|-*) fail "Supply a folder after --dir." ;; esac
                want_dir=$2; shift 2 ;;
            --repo)
                [ "$#" -ge 2 ] && valid_repo "$2" || fail "Supply owner/name after --repo."
                repo=$2; shift 2 ;;
            --tag)
                [ "$#" -ge 2 ] && valid_tag "$2" || fail "Supply a release tag such as v1.2.3 after --tag."
                want_tag=$2; shift 2 ;;
            --no-launch) launch=no; shift ;;
            --non-interactive) interactive=no; shift ;;
            --verbose) verbose=yes; shift ;;
            --clean) clean=yes; shift ;;
            --purge) purge=yes; shift ;;
            *) fail "Unknown option $1." "Install or update: sh install.sh [--dir folder] [--repo owner/name] [--tag vX.Y.Z] [--no-launch] [--non-interactive] [--verbose] [--clean]" \
                "Uninstall: sh install.sh uninstall [--dir folder] [--purge]" ;;
        esac
    done
    if [ "$mode" = install ] && [ "$interactive" = no ]; then exec 1>&2; fi
    unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS
    case "$want_dir" in ''|/*) ;; "~"/*) want_dir="$HOME/${want_dir#\~/}" ;; *) want_dir="$PWD/$want_dir" ;; esac
    [ "$mode" = uninstall ] || [ "$purge" = no ] || fail "--purge is only valid for uninstall."
    for path in "$HOME/Library" "$HOME/Library/Logs" "$HOME/Library/Logs/Zwei" "$log" "$HOME/Library/Caches" "$HOME/Library/Caches/Zwei" "$cache"; do
        [ ! -L "$path" ] || fail "Move the symlink at $path aside before continuing."
    done
    mkdir -p "$(dirname "$log")"
    (umask 077; mkdir -p "$cache")
    chmod 700 "$cache"
    printf '\n==== Zwei %s %s ====\n' "$mode" "$(date)" >> "$log"
    trap cleanup EXIT
    trap 'exit 130' INT
    trap 'exit 143' HUP TERM
    printf '\n  %s%sZwei%s %s%ser%s\n' "$B" "$MAG" "$R" "$D" "$mode" "$R"
    lock
    if [ "$mode" = uninstall ]; then say ""; uninstall_zwei; return; fi
    if cask_installed; then
        fail "Homebrew manages a Zwei installation." "Update it with brew upgrade --cask zwei."
    fi
    work=$(mktemp -d "$cache/work.XXXXXXXX")

    note "Checking your Mac and the latest release"
    check_mac
    select_destination
    release_info
    if [ -n "$archive" ]; then
        total=2
        step "Downloading the signed app"
        signed_bundle
        step "Installing"
        install_app
        finish
        return
    fi
    [ -z "$installed_team" ] || fail "This installation is signed." "Wait for a signed release for this Mac."
    note "No signed archive for this Mac. Building Zwei $version from source."
    check_space
    step "Checking Apple's developer tools"
    check_apple_tools
    step "Checking Rust"
    check_rust
    step "Getting the source"
    get_source
    step "Building"
    build
    built="$src/dist/Zwei.app"
    step "Installing"
    install_app
    if [ "$(du -sk "$builds/target" "$src/app/.build" 2>/dev/null | awk '{ size += $1 } END { print size + 0 }')" -gt 8388608 ]; then
        if rm -rf "$builds/target" "$src/app/.build"; then
            note "Cleared build caches that exceeded 8 GB"
        fi
    elif [ -d "$src/app/.build" ] && [ ! -L "$src/app/.build" ]; then
        mv "$src/app/.build" "$builds/swift" || warn "Could not keep the Swift build cache."
    fi
    finish
}

main "$@"
