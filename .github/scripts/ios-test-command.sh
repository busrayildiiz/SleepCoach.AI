#!/usr/bin/env bash
# Sourced by both the launch preflight and the selected test step.
if [[ "$TIER" == full ]]; then
  test_command=(xcodebuild test-without-building -xctestrun "${XCTESTRUN:?missing shared test plan}"
    -enableCodeCoverage YES)
else
  test_command=(xcodebuild test -project BabySleepTracker.xcodeproj -scheme BabySleepTracker
    -configuration Debug -sdk iphonesimulator
    -derivedDataPath "$RUNNER_TEMP/DerivedData"
    -clonedSourcePackagesDirPath "$RUNNER_TEMP/SourcePackages"
    -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile
    -enableCodeCoverage NO
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=YES
    CODE_SIGNING_REQUIRED=NO AD_HOC_CODE_SIGNING_ALLOWED=YES
    DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER=)
fi
test_command+=(-parallel-testing-enabled NO -destination "platform=iOS Simulator,id=$SIMULATOR_UDID")
