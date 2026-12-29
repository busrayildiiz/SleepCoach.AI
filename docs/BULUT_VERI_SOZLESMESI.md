# Draft data contract for cloud records v1

This draft will be tested with synthetic data before a provider is selected. The local preliminary review only counts records. Network transfers require a separate user opt-in, a verified account, and active profile membership.

## Portable fields

| Record | Fields | Rule |
|---|---|---|
| Profile | profileID | Preserve the babyProfileID_v1 value. Do not grant access to an existing profile based on its UUID alone. Profile details stay on the device pending a separate decision. |
| Sleep and awake interval | id, date, duration, kind, parentNapID, isOngoing, createdAt, endDate | Express duration in minutes. Do not add an end time to an ongoing record. Link each awake interval to a sleep record in the same profile. |
| Morning wake | id, day, wakeTime | Store the two timestamps separately. Do not rewrite day based on the new device’s time zone. |
| Provenance | record type, record ID, verified source label, local revision | Do not treat missing provenance or provenance that does not match the content as verified. Do not use the local revision to determine server ordering. |
| Night and wake relationship | nightID, wakeID, nightRevision, wakeRevision | Both records must belong to the same profile and have compatible revisions. If calendar information is present, verify that it survives a round trip without loss. |

Transfer UUIDs as standard hyphenated strings. For timestamps, the proposal is to store Swift’s Date.timeIntervalSinceReferenceDate as a JSON number that can be read back without loss (seconds since 2001-01-01 UTC). Reject nonfinite values. Use the raw data to detect a missing createdAt in a legacy record. Do not send the decoder’s fallback value of date as the actual creation time.

The raw vault, the full contents of ObservationProvenance, operation permissions, journal responses, photos, plans, and AI text are out of scope. Do not silently discard provenance or calendar data that cannot be transferred. Halt the transfer until an equivalent restore has been demonstrated.

## Operations and restore

1. Capture the account, profile, and vault generation at the start of the operation. If any of them change, discard the stale response. Save the source record and the pending operation in the same local write.
2. Include schemaVersion, operationID, profileID, recordType, recordID, baseVersion, and the operation type with each operation. Obtain the account ID from the authenticated session. Reuse the same operation ID and content on retry.
3. The server checks membership and the expected version within the transaction. It applies each operation only once and rejects retries with different content. It processes linked records together and preserves both versions in the event of a conflict.
4. A write from an old device cannot clear a deletion marker. If the change cursor is invalid, download a full snapshot and revalidate pending operations.
5. Compare ID sets, timestamps, provenance, and relationships in a temporary vault. Halt migration if you find an orphaned awake interval, a duplicate ID, a pending observation, or any data loss. Preserve the original vault.

The first trial will include two parents, an unauthorized third account, two offline devices, an interrupted transfer, duplicate delivery, membership revocation, and an old device attempting to restore a deleted record.
