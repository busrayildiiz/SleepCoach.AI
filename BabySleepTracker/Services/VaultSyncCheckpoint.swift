import Foundation
import OfflineSync

/// Bound to one unlocked vault generation. Never fall back to a fresh queue
/// when the ciphertext, checkpoint type or session is invalid.
struct VaultSyncCheckpoint: Checkpoint {
    private let store: SecureDataStore
    private let generation: UUID
    let key: String

    init(store: SecureDataStore, scope: Scope) {
        self.store = store
        generation = store.generation
        key = "offlineSync_v1.\(scope.account.uuidString).\(scope.profile.uuidString)"
    }

    func read() throws -> Data? {
        let raw = store.object(forKey: key)
        guard store.isAvailable else { throw SecureStorageFailure.unavailable }
        guard store.generation == generation else { throw SecureStorageFailure.staleOperation }
        guard let raw else { return nil }
        guard let bytes = raw as? Data else { throw SecureStorageFailure.corruptData }
        return bytes
    }

    func replace(with data: Data, expecting previous: Data?) throws {
        try store.write([key: data], ifGeneration: generation, matching: (key, previous))
    }
}

extension SecureDataStore {
    func offlineReplica(for scope: Scope) throws -> Replica {
        try Replica(scope: scope, storage: VaultSyncCheckpoint(store: self, scope: scope))
    }
}
