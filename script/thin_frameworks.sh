#!/usr/bin/env bash
#
# Pluck is built for Apple silicon only. Swift packages such as Sparkle embed Universal frameworks,
# so the Pluck target runs this as its last build phase: it strips every slice but arm64 from the
# embedded frameworks and re-signs them inside-out (helpers, then the framework).

set -euo pipefail
FRAMEWORKS="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH"
[ -d "$FRAMEWORKS" ] || exit 0

sign() {
    [ "${CODE_SIGNING_ALLOWED:-YES}" = YES ] || return 0
    # shellcheck disable=SC2086
    codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" --options runtime \
        --preserve-metadata=entitlements ${OTHER_CODE_SIGN_FLAGS:-} "$1"
}

for framework in "$FRAMEWORKS"/*.framework; do
    [ -d "$framework" ] || continue
    thinned=false
    while IFS= read -r -d '' file; do
        file -b "$file" | grep -q "Mach-O universal" || continue
        lipo -archs "$file" | tr ' ' '\n' | grep -qx arm64 \
            || { echo "error: $file has no arm64 slice" >&2; exit 1; }
        lipo "$file" -thin arm64 -output "$file.arm64"
        mv "$file.arm64" "$file"
        thinned=true
    done < <(find "$framework" -type f -print0)
    $thinned || continue

    while IFS= read -r -d '' bundle; do
        sign "$bundle"
    done < <(find "$framework" -depth \( -name "*.xpc" -o -name "*.app" \) -print0)
    executable="$(basename "$framework" .framework)"
    for file in "$framework"/Versions/Current/*; do
        [ -f "$file" ] && [ "$(basename "$file")" != "$executable" ] && file -b "$file" | grep -q Mach-O && sign "$file"
    done
    sign "$framework"
    echo "Thinned $(basename "$framework") to arm64"
done
