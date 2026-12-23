#!/usr/bin/env bash
#
# Version control for Pluck. Sourced by build_and_run.sh and release.sh.
#
#   VERSION       marketing version (CFBundleShortVersionString), e.g. 1.2.0
#   BUILD_NUMBER  build number (CFBundleVersion); goes up by one on every build
#
# Both files live at the project root. The Xcode project's MARKETING_VERSION and
# CURRENT_PROJECT_VERSION are kept in step so builds from Xcode match script builds.

VERSION_FILE="$ROOT/VERSION"
BUILD_NUMBER_FILE="$ROOT/BUILD_NUMBER"
PBXPROJ="$ROOT/Pluck.xcodeproj/project.pbxproj"

current_version() {
    local version
    version="$(tr -d '[:space:]' <"$VERSION_FILE" 2>/dev/null || true)"
    # Betas carry a suffix: 1.9.0-beta.1.
    [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-beta\.[0-9]+)?$ ]] || { echo "VERSION must look like 1.2.3 or 1.2.3-beta.1 (found “$version”)" >&2; return 1; }
    echo "$version"
}

current_build_number() {
    local build
    build="$(tr -d '[:space:]' <"$BUILD_NUMBER_FILE" 2>/dev/null || echo 0)"
    [[ "$build" =~ ^[0-9]+$ ]] || build=0
    echo "$build"
}

# Writes both numbers into the Xcode project.
sync_project_versions() {
    local version="$1" build="$2"
    /usr/bin/sed -i '' -E \
        -e "s/MARKETING_VERSION = [^;]+;/MARKETING_VERSION = $version;/g" \
        -e "s/CURRENT_PROJECT_VERSION = [^;]+;/CURRENT_PROJECT_VERSION = $build;/g" \
        "$PBXPROJ"
}

# Build number for a local development build. It counts up in build/ (ignored by git),
# starting from BUILD_NUMBER, so everyday builds leave the working tree clean.
next_local_build_number() {
    local file="$ROOT/build/local-build-number" local_build tracked
    mkdir -p "$ROOT/build"
    local_build=0
    [[ -f "$file" ]] && local_build="$(tr -d '[:space:]' <"$file")"
    [[ "$local_build" =~ ^[0-9]+$ ]] || local_build=0
    tracked="$(current_build_number)"
    (( local_build > tracked )) || local_build="$tracked"
    local_build=$((local_build + 1))
    echo "$local_build" >"$file"
    echo "$local_build"
}

# Increments BUILD_NUMBER and returns the new value.
next_build_number() {
    local build
    build=$(( $(current_build_number) + 1 ))
    echo "$build" >"$BUILD_NUMBER_FILE"
    echo "$build"
}

# Bumps VERSION by major, minor or patch and returns the new value.
bump_version() {
    local level="$1" major minor patch
    local version
    version="$(current_version)" || return 1
    IFS=. read -r major minor patch <<<"${version%%-*}"
    case "$level" in
        major) major=$((major + 1)); minor=0; patch=0 ;;
        minor) minor=$((minor + 1)); patch=0 ;;
        patch) patch=$((patch + 1)) ;;
        *) echo "Unknown bump level: $level" >&2; return 1 ;;
    esac
    echo "$major.$minor.$patch" >"$VERSION_FILE"
    echo "$major.$minor.$patch"
}
