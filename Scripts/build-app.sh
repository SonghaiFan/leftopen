#!/bin/zsh
set -euo pipefail

project_dir="${0:A:h:h}"
# No explicit destination means a managed local test build. CI/releases set their own.
if [[ -z "${LEFTOPEN_OUTPUT_DIR:-}" ]]; then
  exec python3 "${project_dir}/Scripts/dev-app.py" build
fi
output_dir="${LEFTOPEN_OUTPUT_DIR}"
app_path="${output_dir}/LeftOpen.app"
bundle_id="${LEFTOPEN_BUNDLE_ID:-app.leftopen.mac}"

if [[ -e "$app_path" ]]; then
  print -u2 "Refusing to overwrite existing app: $app_path"
  print -u2 "Set LEFTOPEN_OUTPUT_DIR to a new directory for another build."
  exit 1
fi

cd "$project_dir"
python3 "${project_dir}/Scripts/prepare-portless-runtime.py"
# Build both slices even when packaging on an Apple Silicon or Intel host.
build_args=(-c release -debug-info-format none --disable-sandbox --arch arm64 --arch x86_64)
swift build "${build_args[@]}"
binary_dir="$(swift build "${build_args[@]}" --show-bin-path)"
for executable in LeftOpenApp leftopen; do
  if [[ ! -x "${binary_dir}/${executable}" ]]; then
    print -u2 "Missing release executable: ${binary_dir}/${executable}"
    exit 1
  fi
done

mkdir -p "${app_path}/Contents/MacOS"
for executable in LeftOpenApp leftopen; do
  cp "${binary_dir}/${executable}" "${app_path}/Contents/MacOS/${executable}"
  chmod 755 "${app_path}/Contents/MacOS/${executable}"
done
"${project_dir}/Scripts/verify-universal-app.sh" "$app_path"
cp "${project_dir}/Resources/Info.plist" "${app_path}/Contents/Info.plist"
mkdir -p "${app_path}/Contents/Resources"
swift "${project_dir}/Scripts/legacy-app-icon.swift" generate \
  "${project_dir}/Resources/AppIcon.icns" "${app_path}/Contents/Resources/AppIcon.icns"
resource_bundle="${binary_dir}/LeftOpen_LeftOpenApp.bundle"
if [[ -d "$resource_bundle" ]]; then
  mkdir -p "${app_path}/Contents/Resources"
  cp -R "$resource_bundle" "${app_path}/Contents/Resources/LeftOpen_LeftOpenApp.bundle"
else
  print -u2 "Missing generated resource bundle: ${resource_bundle}"
  exit 1
fi
mkdir -p "${app_path}/Contents/Resources/Portless"
cp -R "${project_dir}/.build/portless-runtime/." "${app_path}/Contents/Resources/Portless/"
zsh "${project_dir}/Scripts/sign-portless-runtime.sh" "${app_path}/Contents/Resources/Portless"
plutil -replace CFBundleIdentifier -string "$bundle_id" "${app_path}/Contents/Info.plist"
# Releases set the version in CI. A build of later source keeps the source plist's older number,
# so the update check would offer the release it already contains; mark it as a source build.
source_version="$(plutil -extract CFBundleShortVersionString raw "${app_path}/Contents/Info.plist")"
latest_tag="$(git -C "$project_dir" describe --tags --abbrev=0 --match 'v[0-9]*' --exclude '*-*' 2>/dev/null || true)"
if [[ -n "$latest_tag" ]] && python3 -c 'import sys; v=lambda s: tuple(map(int, s.lstrip("v").split("."))); sys.exit(0 if v(sys.argv[1]) < v(sys.argv[2]) else 1)' "$source_version" "$latest_tag" 2>/dev/null; then
  plutil -insert LeftOpenSourceBuild -string "$(git -C "$project_dir" describe --tags --dirty --always)" "${app_path}/Contents/Info.plist"
fi
if [[ -n "${LEFTOPEN_APP_DISPLAY_NAME:-}" ]]; then
  plutil -replace CFBundleDisplayName -string "$LEFTOPEN_APP_DISPLAY_NAME" "${app_path}/Contents/Info.plist"
  plutil -replace CFBundleName -string "$LEFTOPEN_APP_DISPLAY_NAME" "${app_path}/Contents/Info.plist"
fi
swift "${project_dir}/Scripts/legacy-app-icon.swift" verify "${project_dir}/Resources/AppIcon.icns" "$app_path"
# Sign nested code before the bundle, which signs the main executable too.
codesign --force --sign - "${app_path}/Contents/MacOS/leftopen"
codesign --force --sign - "$app_path"
codesign --verify --deep --strict --all-architectures "$app_path"
python3 "${project_dir}/Scripts/verify-portless-runtime.py" "${app_path}/Contents/Resources/Portless"
print "Built ad-hoc signed app: $app_path"
