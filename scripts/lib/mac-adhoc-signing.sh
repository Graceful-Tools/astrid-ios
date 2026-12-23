#!/bin/bash
# Build settings that sign a Mac test build ad hoc. Sourced by every script that builds the Mac app
# to test it: run-mac-tests.sh (unit and --ui), parity-check.sh and monkey-test.sh.
#
# With the project's own signing, a build needs the Apple Development private key, which the CI
# runner's session cannot use: "Mac UI Tests" failed with errSecInternalComponent before any test
# ran (ADEV-1173). The UI runs lose nothing by this, because lib/mac-uitest-identity.sh re-signs
# the app ad hoc, sandboxed, straight after the build. The hardened runtime is off because it
# refuses to load an ad hoc signed test bundle or debug dylib.
#
# Pinned by scripts/test-mac-uitest-identity.sh.

MAC_ADHOC_SIGNING=(
    CODE_SIGN_IDENTITY=-
    CODE_SIGNING_ALLOWED=YES
    CODE_SIGN_ENTITLEMENTS=
    ENABLE_APP_SANDBOX=NO
    ENABLE_HARDENED_RUNTIME=NO
)
