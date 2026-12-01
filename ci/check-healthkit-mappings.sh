#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
build_dir=$(mktemp -d)
trap 'rm -rf "$build_dir"' EXIT
target="$(uname -m)-apple-macos27.0"
sdk=$(xcrun --sdk iphoneos --show-sdk-path)
headers="$sdk/System/Library/Frameworks/HealthKit.framework/Headers"
sed -nE 's/^HK_EXTERN HK(Quantity|Category)TypeIdentifier const (HK(Quantity|Category)TypeIdentifier[A-Za-z0-9]+).*/\2/p' \
    "$headers/HKTypeIdentifiers.h" > "$build_dir/identifiers"

xcrun swiftc -swift-version 6 -target "$target" -emit-module -emit-library -module-name HealthAnalysisCore \
    Core/Sources/HealthAnalysisCore/*.swift -o "$build_dir/libHealthAnalysisCore.dylib"

xcrun swiftc -swift-version 6 -target "$target" -I "$build_dir" -L "$build_dir" -lHealthAnalysisCore \
    App/HealthAnalysis/AppleHealthCategory.swift App/HealthAnalysis/Health{Catalog,CategoryValues,KitHistoryReader,SampleDefinitions,StructuredLabels,StructuredSamples}.swift \
    ci/healthkit-mapping-check.swift -o "$build_dir/check"

DYLD_LIBRARY_PATH="$build_dir" "$build_dir/check" "$build_dir/identifiers"
