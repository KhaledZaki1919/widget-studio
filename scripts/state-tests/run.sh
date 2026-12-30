#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
vectors=ios/WidgetKitCore/Tests/WidgetKitCoreTests/Fixtures/WidgetState/vectors.json
core=ios/WidgetKitCore/Sources/WidgetKitCore
swiftc "$core/AI/JSONValue.swift" "$core/AI/Widget/TrackerMigration.swift" ios/WidgetKitCore/Sources/WidgetKitCore/Spec/WidgetState.swift scripts/state-tests/main.swift -o "$tmp/state"
"$tmp/state" "$vectors"
cp="${SERIALIZATION_LIB:?Set to directory with kotlinx serialization 1.9.0 jars}/kotlinx-serialization-core-jvm-1.9.0.jar:$SERIALIZATION_LIB/kotlinx-serialization-json-jvm-1.9.0.jar"
kotlinc -classpath "$cp" android/app/src/main/java/com/khaled/widgetstudio/ai/TrackerMigration.kt android/app/src/main/java/com/khaled/widgetstudio/spec/WidgetState.kt scripts/state-tests/Main.kt -d "$tmp/state.jar"
kotlin -classpath "$cp:$tmp/state.jar" MainKt "$vectors"
