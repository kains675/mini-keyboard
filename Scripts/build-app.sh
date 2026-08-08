#!/bin/zsh

set -euo pipefail

script_dir="${0:A:h}"
project_dir="${script_dir:h}"
configuration="release"
app_dir="$project_dir/dist/Mini Keyboard Mapper.app"
contents_dir="$app_dir/Contents"
macos_dir="$contents_dir/MacOS"
resources_dir="$contents_dir/Resources"

cd "$project_dir"
swift build -c "$configuration" --product MiniKeyboardMapper
binary_dir="$(swift build -c "$configuration" --show-bin-path)"

/bin/rm -rf "$app_dir"
mkdir -p "$macos_dir" "$resources_dir"
install -m 755 "$binary_dir/MiniKeyboardMapper" "$macos_dir/MiniKeyboardMapper"
install -m 644 "$project_dir/Resources/Info.plist" "$contents_dir/Info.plist"
install -m 644 "$project_dir/THIRD_PARTY_NOTICES.md" "$resources_dir/THIRD_PARTY_NOTICES.md"

/usr/bin/codesign --force --sign - --timestamp=none "$app_dir"
print "Built: $app_dir"
