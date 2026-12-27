"""Partition the complete scheme on each simulator, including future tests."""
import sys

# Balanced using iOS CI runs 51630236881 and 51827284517. Keep whole suites together except
# TodayPlan, which alone accounted for nearly half the UI run time.
GROUPS = {
    'review': ['DaytimeCoverageReviewUITests', 'PrivacyUITests'],
    'navigation': [
        'TodaySleepHeroUITests', 'HomeDashboardCardUITests',
        'TodayPlanUITests/testHistoricalWakeEditorGatesSaveAndReturnsToSavedDayAtAccessibilitySize',
        'TodayPlanUITests/testLinkedMorningWakeRequiresUpdateBothConsentAndRefreshesTheSameDay',
        'TodayPlanUITests/testRecordedWakeAndNightCoachKeepTheirOwnContextWithoutAnEstimate',
    ],
    'plan': [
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
    # The complement includes unit tests, recording, remaining plan cases and
    # anything added to the scheme without an explicit assignment.
    if shard == 'remaining':
        return ['-skip-testing:BabySleepTrackerUITests/' + case
                for group in GROUPS.values() for case in group]
    if shard not in GROUPS:
        raise ValueError(f'Unknown full validation shard: {shard}')
    return ['-only-testing:BabySleepTrackerUITests/' + case for case in GROUPS[shard]]


if __name__ == '__main__':
    print('\n'.join(filters(sys.argv[1])))
