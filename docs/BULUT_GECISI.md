# Migrating baby records to the cloud

The first step on the `cloud-profile-sync` branch is a preliminary review that runs on the device. The app does not yet connect to a cloud provider. There is no screen to start the review yet.

## Identity and records

The encrypted local vault stores sleep and morning wake records. UserDefaults stores preferences such as appearance and navigation settings. The `generation` value changes when the vault opens, blocking operations from a stale screen. This safeguard remains in place.

When the user opts into the review, the app will call `prepareCloudMigration(.reviewLocally(generation: ...))`. This method creates `babyProfileID_v1` once in the vault for a completed local profile. This random ID persists across launches and is removed when the profile is deleted. The profile ID alone does not prove account ownership. Matching the same baby across devices requires an authorized account link.

The preliminary review counts sleep records (including awake intervals) and morning wakes. Unreadable records, duplicate record IDs, or wake time corrections in progress halt the review. Records remain unchanged. This count does not authorize data transfer. Consent to use AI Coach does not authorize cloud backup either.

## Next decisions

1. Determine whether a single parent needs backup and restore or multiple caregivers need to sync records. Choose a provider based on device support, access control, data residency, deletion, and restore requirements.
2. Implement real account authentication and server-side authorization checks for each profile. Test account switching, permission revocation, and account deletion.
3. Add a preview of the transfer scope and a separate consent step for transfers in Settings. Limit the initial scope to sleep, awake interval, and wake records. Decide separately whether to include journal responses and plan history. Avoid sending the entire encrypted vault.
4. Use synthetic data to test interrupted transfers, retries, and conflicts, and verify that deleted records do not reappear. Preserve IDs, linked records, observation times, and provenance. Keep local data until you have verified the restore.
