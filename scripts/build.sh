#!/usr/bin/env bash

set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
project_dir="$(cd "${script_dir}/.." && pwd)"
cd "$project_dir"

source "${script_dir}/config.sh"

app_name_lower="$(printf '%s' "${APP_NAME:-StayOn}" | tr '[:upper:]' '[:lower:]')"
cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/${app_name_lower}"
mkdir -p "$cache_dir"

sdk_file="${cache_dir}/sdk_path.tmp"
xcrun --show-sdk-path >"$sdk_file" 2>/dev/null
if [[ ! -s "$sdk_file" ]]; then
    rm -f "$sdk_file"
    printf '%s\n' "Error: Failed to obtain SDK path from xcrun" >&2
    exit 1
fi
IFS= read -r sdk_path <"$sdk_file"
rm -f "$sdk_file"

# BUILD_NUMBER is read-only here; the BUILD_CMD in .release.sh increments and commits it.
build_number="${BUILD_NUMBER}"
if [[ ! "$build_number" =~ ^[0-9]+$ ]]; then
    printf '%s\n' "Error: BUILD_NUMBER must be a positive integer, got '${build_number}'" >&2
    exit 1
fi

build_dir="build"
app_name="${APP_NAME}"
bundle_id="${BUNDLE_ID}"
app_dir="${build_dir}/${app_name}.app"
contents_dir="${app_dir}/Contents"
macos_dir="${contents_dir}/MacOS"
resources_dir="${contents_dir}/Resources"

rm -rf "$app_dir"
mkdir -p "$macos_dir" "$resources_dir"

# Only the app icon ships in the bundle; the rest of Resources/ are build-time inputs.
cp Resources/AppIcon.icns "${resources_dir}/"

sources=()
while IFS= read -r file; do
    sources+=("$file")
done < <(find Sources/App -type f -name "*.swift" | sort)

printf '%s\n' "Compiling ${app_name} v${VERSION} (Build ${BUILD_NUMBER}) (${#sources[@]} source files)..."
# Universal binary: Apple silicon (arm64) and Intel (x86_64).
arch_dir="${build_dir}/arch"
rm -rf "$arch_dir"
mkdir -p "$arch_dir"
slices=()
for arch in arm64 x86_64; do
    swiftc -sdk "$sdk_path" \
        -target "${arch}-apple-macos${MIN_MACOS_VERSION}" \
        -O \
        -whole-module-optimization \
        -Xlinker -dead_strip \
        "${sources[@]}" \
        -o "${arch_dir}/${app_name}-${arch}"
    slices+=("${arch_dir}/${app_name}-${arch}")
done
lipo -create "${slices[@]}" -output "${macos_dir}/${app_name}"
lipo "${macos_dir}/${app_name}" -verify_arch arm64 x86_64
lipo -info "${macos_dir}/${app_name}"
rm -rf "$arch_dir"

printf '%s\n' "Generating ${app_name} Info.plist..."
cat <<EOF >"${contents_dir}/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>${app_name}</string>
    <key>CFBundleIdentifier</key>
    <string>${bundle_id}</string>
    <key>CFBundleName</key>
    <string>${app_name}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon.icns</string>
    <key>CFBundleIconName</key>
    <string>AppIcon</string>
    <key>LSMinimumSystemVersion</key>
    <string>${MIN_MACOS_VERSION}</string>
    <key>LSUIElement</key>
    <${LS_UI_ELEMENT}/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>${COPYRIGHT}</string>
</dict>
</plist>
EOF

printf '%s\n' "Signing ${app_name} bundle..."
codesign --force --deep --sign - --requirements "=designated => identifier \"${bundle_id}\"" "$app_dir"

printf '%s\n' "Refreshing macOS LaunchServices cache..."
touch "$app_dir"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f -R "$app_dir" >/dev/null 2>&1 || true
qlmanage -r cache >/dev/null 2>&1 || true

printf '%s\n' "✅ Build complete:"
printf '%s\n' "   - ${app_dir}"
