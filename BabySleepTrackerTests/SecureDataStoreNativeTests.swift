import Foundation
import XCTest
import Security
import UIKit
import SwiftUI
@testable import BabySleepTracker

/// These tests require the hosted iOS XCTest target. Portable crypto tests do not
/// establish real Keychain entitlements or iOS file-protection behavior.
final class SecureDataStoreNativeTests: XCTestCase {
    func testRealKeychainRoundTripDuplicateCreateAndDeletion() throws {
        let service = "SleepCoachAI.SecurityTests." + UUID().uuidString
        let keys = KeychainVaultKey(service: service)
        defer { try? keys.delete() }
        XCTAssertNil(try keys.read())
        let original = Data(repeating: 7, count: 32)
        XCTAssertEqual(try keys.create(original), original)
        XCTAssertEqual(try keys.create(Data(repeating: 8, count: 32)), original)
        XCTAssertEqual(try keys.read(), original)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        XCTAssertEqual(SecItemCopyMatching(query as CFDictionary, &result), errSecSuccess)
        let attributes = try XCTUnwrap(result as? [String: Any])
        XCTAssertEqual(attributes[kSecAttrAccessible as String] as? String, kSecAttrAccessibleWhenUnlocked as String)
        XCTAssertNotEqual(attributes[kSecAttrSynchronizable as String] as? Bool, true)

        try keys.delete()
        XCTAssertNil(try keys.read())
    }

    func testEveryAtomicReplacementRequestsCompleteProtection() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let vaultURL = directory.appendingPathComponent("private-data-v1.bin")
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileManager = RecordingProtectionFileManager()
        var writes: [(url: URL, options: Data.WritingOptions, data: Data)] = []
        let files = ProtectedVaultFile(directory: directory, fileManager: fileManager) { data, url, options in
            writes.append((url, options, data))
            try data.write(to: url, options: options)
        }

        for (index, ciphertext) in [Data("encrypted-one".utf8), Data("encrypted-two".utf8)].enumerated() {
            try files.replace(with: ciphertext)
            XCTAssertEqual(fileManager.creations.count, index + 1)
            XCTAssertEqual(fileManager.attributeUpdates.count, index + 1)
            XCTAssertEqual(writes.count, index + 1)
            let creation = try XCTUnwrap(fileManager.creations.last)
            let update = try XCTUnwrap(fileManager.attributeUpdates.last)
            let write = try XCTUnwrap(writes.last)
            XCTAssertEqual(creation.url, directory)
            XCTAssertTrue(creation.intermediates)
            XCTAssertEqual(try protectionValue(creation.attributes), FileProtectionType.complete.rawValue)
            XCTAssertEqual(update.path, directory.path)
            XCTAssertEqual(try protectionValue(update.attributes), FileProtectionType.complete.rawValue)
            XCTAssertEqual(write.url, vaultURL)
            XCTAssertEqual(write.options, [.atomic, .completeFileProtection])
            XCTAssertEqual(write.data, ciphertext)
            XCTAssertEqual(try Data(contentsOf: vaultURL), ciphertext)
            XCTAssertEqual(try files.read(), ciphertext)
        }
    }

    func testEveryAtomicReplacementKeepsCompleteFileProtectionOnDevice() throws {
        #if targetEnvironment(simulator)
        throw XCTSkip("iOS Simulator does not provide the on-device file-protection metadata. " +
                      "The protection-request contract runs here; verify persisted Complete protection on a physical device.")
        #else
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = ProtectedVaultFile(directory: directory)
        for ciphertext in [Data("encrypted-one".utf8), Data("encrypted-two".utf8)] {
            try files.replace(with: ciphertext)
            let fileAttributes = try FileManager.default.attributesOfItem(
                atPath: directory.appendingPathComponent("private-data-v1.bin").path)
            let directoryAttributes = try FileManager.default.attributesOfItem(atPath: directory.path)
            let fileProtection = try protectionValue(fileAttributes)
            let directoryProtection = try protectionValue(directoryAttributes)
            XCTAssertEqual(fileProtection, FileProtectionType.complete.rawValue)
            XCTAssertEqual(directoryProtection, FileProtectionType.complete.rawValue)
        }
        #endif
    }

    private func protectionValue(_ attributes: [FileAttributeKey: Any]) throws -> String {
        try XCTUnwrap((attributes[.protectionKey] as? FileProtectionType)?.rawValue
                     ?? attributes[.protectionKey] as? String)
    }
}

private final class RecordingProtectionFileManager: FileManager, @unchecked Sendable {
    var creations: [(url: URL, intermediates: Bool, attributes: [FileAttributeKey: Any])] = []
    var attributeUpdates: [(path: String, attributes: [FileAttributeKey: Any])] = []

    override func createDirectory(at url: URL, withIntermediateDirectories intermediates: Bool,
                                  attributes: [FileAttributeKey: Any]? = nil) throws {
        creations.append((url, intermediates, attributes ?? [:]))
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: intermediates,
                                                attributes: attributes)
    }

    override func setAttributes(_ attributes: [FileAttributeKey: Any], ofItemAtPath path: String) throws {
        attributeUpdates.append((path, attributes))
        try FileManager.default.setAttributes(attributes, ofItemAtPath: path)
    }
}

final class ProfileEditDraftTests: XCTestCase {
    private final class MemoryFiles: PrivateVaultFiles {
        var data: Data?
        func read() throws -> Data? { data }
        func replace(with ciphertext: Data) throws { data = ciphertext }
        func delete() throws { data = nil }
    }

    private final class MemoryKeys: PrivateVaultKeys {
        var key: Data?
        func read() throws -> Data? { key }
        func create(_ proposed: Data) throws -> Data { key = proposed; return proposed }
        func delete() throws { key = nil }
    }

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let calendar = Calendar(identifier: .gregorian)

    private func fixture() throws -> SecureDataStore {
        let store = SecureDataStore(files: MemoryFiles(), keys: MemoryKeys())
        try store.write(["babyName": "Luna", "parentName": "Alex", "babyBirthDate": 1_730_000_000.0,
                         "avatarImageData": Data([1, 2]), "sleepRecords": Data([3, 4])])
        return store
    }

    @MainActor
    func testProfileAvatarAndCameraPhotoConversion() throws {
        let fallback = try XCTUnwrap(ImageRenderer(content: ProfileAvatar(avatarImage: nil)).uiImage)
        XCTAssertEqual(fallback.size, CGSize(width: 68, height: 68))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 1200, height: 900)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.purple.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        let saved = try XCTUnwrap(UIImage(data: ProfileAvatar.photoData(from: image)))
        XCTAssertEqual(saved.size, CGSize(width: 512, height: 384))
        XCTAssertThrowsError(try ProfileAvatar.photoData(from: UIImage()))
    }

    func testNameEditPreservesMissingRoutineAndLegacyBirthDate() throws {
        let store = try fixture()
        let original = try ProfileEditDraft(store: store)
        var draft = original
        draft.babyName = "  Maya "
        try draft.save(to: store, original: original, now: now, calendar: calendar)
        XCTAssertEqual(store.string(forKey: "babyName"), "Maya")
        XCTAssertEqual(store.object(forKey: "babyBirthDate") as? Date, Date(timeIntervalSince1970: 1_730_000_000))
        XCTAssertNil(SleepRoutine.load(defaults: store))
        XCTAssertEqual(store.data(forKey: "avatarImageData"), Data([1, 2]))
    }

    func testPhotoAndRoutineEditsStayLocalUntilSavedTogether() throws {
        let store = try fixture()
        try store.write(["typicalWakeHour": 7.0, "typicalWakeMinute": 30.0])
        let original = try ProfileEditDraft(store: store)
        XCTAssertEqual(original.wake, 450)
        var draft = original
        draft.photo = nil
        draft.wake = nil
        draft.bedtime = 20 * 60 + 15
        XCTAssertEqual(try ProfileEditDraft(store: store), original)
        try draft.save(to: store, original: original, now: now, calendar: calendar)
        XCTAssertNil(store.data(forKey: "avatarImageData"))
        XCTAssertNil(store.object(forKey: "typicalWakeHour"))
        XCTAssertNil(store.object(forKey: "typicalWakeMinute"))
        XCTAssertEqual(SleepRoutine.load(defaults: store)?.bedHour, 20)
        XCTAssertEqual(SleepRoutine.load(defaults: store)?.bedMinute, 15)
        XCTAssertEqual(store.data(forKey: "sleepRecords"), Data([3, 4]))
    }

    func testOpenDraftCannotOverwriteNewerRoutine() throws {
        let store = try fixture()
        let original = try ProfileEditDraft(store: store)
        var draft = original
        draft.wake = 450
        try store.write(["typicalWakeHour": 8.0, "typicalWakeMinute": 15.0])
        XCTAssertThrowsError(try draft.save(to: store, original: original, now: now, calendar: calendar))
        XCTAssertEqual(try ProfileEditDraft(store: store).wake, 495)
    }

    func testInvalidOrStaleEditCannotReplaceProfile() throws {
        let store = try fixture()
        let original = try ProfileEditDraft(store: store)
        var draft = original
        draft.photo = Data([7])
        draft.babyName = " "
        XCTAssertThrowsError(try draft.save(to: store, original: original, now: now, calendar: calendar))
        XCTAssertEqual(try ProfileEditDraft(store: store), original)
        draft.babyName = "Maya"
        store.reload()
        XCTAssertThrowsError(try draft.save(to: store, original: original, now: now, calendar: calendar))
        XCTAssertEqual(store.string(forKey: "babyName"), "Luna")
        XCTAssertEqual(store.data(forKey: "avatarImageData"), Data([1, 2]))
    }
}
