# Migrating baby records to the cloud

Open **Settings → Privacy & data → Cloud & Family** to check sync, family sharing, and restore availability for the local profile. Opening this screen does not count records or create a profile ID. Cloud transfers are disabled for real profiles.

## Identity and records

The encrypted local vault stores sleep and morning wake records. UserDefaults stores preferences such as appearance and navigation settings. The `generation` value changes when the vault opens, blocking operations from a stale screen. This safeguard remains in place.

When the user taps **Review local records**, the app calls `prepareCloudMigration(.reviewLocally(generation: ...))`. This method creates `babyProfileID_v1` once in the vault for a completed local profile. This random ID persists across launches and is removed when the profile is deleted. The profile ID alone does not prove account ownership. Matching the same baby across devices requires an authorized account link.

The review counts sleep sessions, awake breaks, and morning wakes separately on the device. Unreadable records, duplicate record IDs, or wake time corrections in progress halt the review. Records remain unchanged. This count does not authorize data transfer. Consent to use AI Coach does not authorize cloud backup either.

## Next decisions

1. Determine whether a single parent needs backup and restore or multiple caregivers need to sync records. Choose a provider based on device support, access control, data residency, deletion, and restore requirements.
2. Implement real account authentication and server-side authorization checks for each profile. Test account switching, permission revocation, and account deletion.
3. Once authentication and profile authorization are in place, add a separate consent step for transfers in Settings. Limit the initial scope to sleep, awake interval, and wake records. Decide separately whether to include journal responses and plan history. Avoid sending the entire encrypted vault.
4. Use synthetic data to test interrupted transfers, retries, and conflicts, and verify that deleted records do not reappear. Preserve IDs, linked records, observation times, and provenance. Keep local data until you have verified the restore.
