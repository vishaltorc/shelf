#!/bin/zsh
set -eu
cd "${0:A:h}"
destination="${1:-$HOME/Applications/ClipShelf.app}"
destination="${destination:A}"
mkdir -p "${destination:h}"
build_dir="$(mktemp -d "${destination:h}/.clipshelf.XXXXXXXX")"
bundle="$build_dir/ClipShelf.app"
backup="$build_dir/previous.app"
cleanup() {
    if [[ -e "$backup" && ! -e "$destination" ]]; then
        if ! mv -- "$backup" "$destination"; then
            print -u2 -r -- "Previous app is still available at $backup"
            return
        fi
    fi
    rm -rf -- "$build_dir"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
mkdir -p "$bundle/Contents/MacOS"
cp Info.plist "$bundle/Contents/"
if [[ -n "${CLIPSHELF_RELEASE_REPOSITORY:-}" ]]; then
    plutil -insert ClipShelfReleaseRepository -string "$CLIPSHELF_RELEASE_REPOSITORY" "$bundle/Contents/Info.plist"
else
    plutil -insert ClipShelfSourceDirectory -string "$PWD" "$bundle/Contents/Info.plist"
fi
binary="$bundle/Contents/MacOS/ClipShelf"
if [[ "${CLIPSHELF_UNIVERSAL:-0}" == 1 ]]; then
    for arch in arm64 x86_64; do
        /usr/bin/swiftc -O -target "$arch-apple-macos14.0" ClipShelf.swift ShelfView.swift -o "$build_dir/ClipShelf-$arch"
    done
    /usr/bin/lipo -create "$build_dir/ClipShelf-arm64" "$build_dir/ClipShelf-x86_64" -output "$binary"
else
    /usr/bin/swiftc -O -target "$(uname -m)-apple-macos14.0" ClipShelf.swift ShelfView.swift -o "$binary"
fi
if [[ -n "${CLIPSHELF_SIGNING_IDENTITY:-}" ]]; then
    codesign --force --options runtime --timestamp --sign "$CLIPSHELF_SIGNING_IDENTITY" "$bundle"
else
    codesign --force --sign - "$bundle"
fi
codesign --verify --strict "$bundle"
if [[ -e "$destination" ]]; then
    mv -- "$destination" "$backup"
fi
mv -- "$bundle" "$destination"
print -r -- "$destination"
