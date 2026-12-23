#!/usr/bin/env bash
#
# Writes Pluck/Resources/Acknowledgements.txt: every third-party component compiled into
# Pluck (Swift packages and Harper's Rust crates) with its licence, plus full licence texts.
# Run after dependencies change: ./script/generate_acknowledgements.sh

set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/Pluck/Resources/Acknowledgements.txt"
CHECKOUTS="$ROOT/build/DerivedData/SourcePackages/checkouts"
export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$PATH"

[[ -d "$CHECKOUTS" ]] || { echo "Build Pluck once so Swift packages are checked out." >&2; exit 1; }

{
    echo "Pluck — Acknowledgements"
    echo "========================"
    echo
    echo "Pluck includes the following open-source software. Thank you to their authors."
    echo
    echo "Harper — grammar checking (https://github.com/automattic/harper)"
    echo "  Copyright Automattic and Harper contributors. Licensed under the Apache License 2.0."
    echo
    echo "Qwen 2.5 0.5B — optional prediction model, downloaded only on request from"
    echo "  https://huggingface.co/Qwen/Qwen2.5-0.5B. Copyright Alibaba Cloud. Apache License 2.0."
    echo
    echo "Swift packages"
    echo "--------------"
    for dir in "$CHECKOUTS"/*; do
        name="$(basename "$dir")"
        license_file="$(ls "$dir" | grep -i -E '^(licen[cs]e|copying)' | head -1 || true)"
        kind="see licence text"
        if [[ -n "$license_file" ]]; then
            if grep -q "Apache License" "$dir/$license_file"; then kind="Apache License 2.0"
            elif grep -q "MIT License\|Permission is hereby granted" "$dir/$license_file"; then kind="MIT License"; fi
        fi
        url="$(python3 -c 'import json,sys; pins=json.load(open(sys.argv[1]))["pins"]; print(next((p["location"] for p in pins if p["identity"].lower()==sys.argv[2].lower()), ""))' "$ROOT/Pluck.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved" "$name")"
        echo "  $name — $kind${url:+ — $url}"
    done
    echo
    echo "Rust crates compiled into Harper's library"
    echo "------------------------------------------"
    cargo metadata --format-version 1 --manifest-path "$ROOT/Vendor/HarperFFI/Cargo.toml" --filter-platform aarch64-apple-darwin 2>/dev/null \
        | python3 -c '
import json, sys
data = json.load(sys.stdin)
resolve = {node["id"]: node for node in data["resolve"]["nodes"]}
packages = {p["id"]: p for p in data["packages"]}
root = data["resolve"]["root"]
seen, stack = set(), [root]
while stack:
    current = stack.pop()
    for dep in resolve[current]["deps"]:
        if any(kind.get("kind") in (None, "normal") for kind in dep["dep_kinds"]) and dep["pkg"] not in seen:
            seen.add(dep["pkg"]); stack.append(dep["pkg"])
for pid in sorted(seen, key=lambda i: packages[i]["name"]):
    p = packages[pid]
    print("  %s %s — %s — %s" % (p["name"], p["version"], p.get("license") or "see repository", p.get("repository") or ""))
'
    echo
    echo "MIT-licensed Swift packages: licence texts"
    echo "------------------------------------------"
    for dir in "$CHECKOUTS"/*; do
        license_file="$(ls "$dir" | grep -i -E '^(licen[cs]e|copying)' | head -1 || true)"
        [[ -n "$license_file" ]] && grep -q "Permission is hereby granted" "$dir/$license_file" || continue
        echo
        echo "[$(basename "$dir")]"
        cat "$dir/$license_file"
    done
    echo
    echo "Apache License 2.0"
    echo "------------------"
    cat "$CHECKOUTS/swift-transformers/LICENSE"
} >"$OUT"
echo "Wrote $OUT ($(wc -l <"$OUT" | tr -d ' ') lines)"
