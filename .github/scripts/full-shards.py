"""Partition the complete scheme on each simulator, including future tests."""
import sys

# Timings from #66 (52173151540 and 52163714589). The remaining group also
# runs the app-hosted unit tests, so spread the recording work across groups.
GROUPS = {
    'review': [
        'DaytimeCoverageReviewUITests', 'PrivacyUITests',
        'RecordingNavigationTests/testAddAwakeBreakFromRecordDoesNotOpenEditorAndRefreshesNetSleep',
    ],
    'navigation': [
        'TodaySleepHeroUITests', 'HomeDashboardCardUITests',
        'TodayPlanUITests/testHistoricalWakeEditorGatesSaveAndReturnsToSavedDayAtAccessibilitySize',
        'TodayPlanUITests/testLinkedMorningWakeRequiresUpdateBothConsentAndRefreshesTheSameDay',
        'TodayPlanUITests/testRecordedWakeAndNightCoachKeepTheirOwnContextWithoutAnEstimate',
    ],
    'plan': [
        'RecordingNavigationTests/testAddNapStillSleepingSavesAnActiveNapAndOffersFinish',
        'TodayPlanUITests/testHistoricalEmptyDayActionsRemainReachableAtAccessibilitySize',
        'TodayPlanUITests/testNapArcSurvivesAddingDeletingAndReaddingNightInBothAppearances',
        'TodayPlanUITests/testStandaloneMorningWakeEditPrefillsCancelsAndSavesRecordedAndVerifiedWake',
        'TodayPlanUITests/testLinkedMorningWakeEditAndConsentRemainReachableInDarkAccessibilitySize',
        'TodayPlanUITests/testUnifiedHomeCapturesPlanOverviewAndScopedCoachInBothAppearances',
        'TodayPlanUITests/testContextualBedtimeCoachFitsContentAndKeepsControlsReachable',
        'TodayPlanUITests/testHistoricalEmptyDayKeepsRecordingAndDetailsOnTheSelectedDate',
    ],
}


def filters(shard):
    # The complement includes unit tests, remaining recording and plan cases and
    # anything added to the scheme without an explicit assignment.
    if shard == 'remaining':
        return ['-skip-testing:BabySleepTrackerUITests/' + case
                for group in GROUPS.values() for case in group]
    if shard not in GROUPS:
        raise ValueError(f'Unknown full validation shard: {shard}')
    return ['-only-testing:BabySleepTrackerUITests/' + case for case in GROUPS[shard]]


if __name__ == '__main__':
    print('\n'.join(filters(sys.argv[1])))
