#!/bin/bash
set -euo pipefail

unset CDPATH
cd "$(dirname "$0")/.."
name="Photo Review"
app="dist/$name.app"
archive="dist/$name.zip"
plist="Resources/Info.plist"

plutil -lint "$plist"
bundle_id=$(plutil -extract CFBundleIdentifier raw "$plist")
icon=$(plutil -extract CFBundleIconFile raw "$plist")
if [[ -L dist || -L "$app" || -L "$archive" || ( -e "$archive" && ! -f "$archive" ) ]]; then
    echo "Refusing to replace unexpected paths in dist." >&2
    exit 1
fi

swift build -c release --product PhotoReview
bin_dir=$(swift build -c release --show-bin-path)

mkdir -p dist
stage="dist/.package.$$"
mkdir "$stage"
cleanup() {
    if [[ -d "$stage/previous.app" && ! -e "$app" ]]; then
        mv "$stage/previous.app" "$app" || return 1
    fi
    rm -rf "$stage"
}
trap cleanup EXIT
bundle="$stage/$name.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
install -m 644 "$plist" "$bundle/Contents/Info.plist"
install -m 644 "Resources/$icon" "$bundle/Contents/Resources/$icon"
install -m 755 "$bin_dir/PhotoReview" "$bundle/Contents/MacOS/PhotoReview"

# SwiftPM's debug map contains absolute source and object paths.
xcrun strip -S "$bundle/Contents/MacOS/PhotoReview"
codesign --force --sign - "$bundle"
codesign --verify --strict --verbose=2 "$bundle"
ditto -c -k --norsrc --noextattr --noacl --keepParent "$bundle" "$stage/$name.zip"

if [[ -e "$app" ]]; then
    existing_id=$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")
    if [[ "$existing_id" != "$bundle_id" ]]; then
        echo "Refusing to replace a different app at $app." >&2
        exit 1
    fi
    mv "$app" "$stage/previous.app"
fi
mv "$bundle" "$app"
mv -f "$stage/$name.zip" "$archive"
printf 'Created %s and %s\n' "$app" "$archive"
