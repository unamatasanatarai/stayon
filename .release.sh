#!/usr/bin/env bash
# Release configuration for grel / ggrel. Sourced from the repository root before each release.
# ${target_version} in TEST_CMD, BUILD_CMD and RELEASE_ASSETS is replaced with the release version;
# keep those values in single quotes.

APP_NAME=StayOn

# Pre-release tests; the release aborts if this fails.
TEST_CMD='make test'

# Runs after grel commits VERSION, before tagging: bump and commit BUILD_NUMBER,
# then build the universal (arm64 + x86_64) app and its DMG.
BUILD_CMD='echo $(( $(cat BUILD_NUMBER) + 1 )) > BUILD_NUMBER && git commit -q -m "chore(release): bump build number" -- BUILD_NUMBER && make dmg'

# Files to attach to the GitHub release.
RELEASE_ASSETS=(
    'build/StayOn-${target_version}.dmg'
)
