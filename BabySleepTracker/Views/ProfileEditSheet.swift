import SwiftUI
import PhotosUI
import AVFoundation

private struct BabySilhouette: View {
    var body: some View {
        ZStack {
            // Keep the outline legible at avatar size with no facial features.
            Path { path in
                path.addEllipse(in: CGRect(x: 8, y: 6, width: 32, height: 30))
                path.addEllipse(in: CGRect(x: 4, y: 18, width: 8, height: 9))
                path.addEllipse(in: CGRect(x: 36, y: 18, width: 8, height: 9))
                path.move(to: CGPoint(x: 22, y: 8))
                path.addQuadCurve(to: CGPoint(x: 29, y: 1), control: CGPoint(x: 22, y: 1))
                path.addQuadCurve(to: CGPoint(x: 27, y: 8), control: CGPoint(x: 25, y: 4))
                path.closeSubpath()
                path.move(to: CGPoint(x: 13, y: 35))
                path.addQuadCurve(to: CGPoint(x: 35, y: 35), control: CGPoint(x: 24, y: 42))
                path.addCurve(to: CGPoint(x: 41, y: 44), control1: CGPoint(x: 39, y: 37), control2: CGPoint(x: 41, y: 41))
                path.addQuadCurve(to: CGPoint(x: 38, y: 47), control: CGPoint(x: 41, y: 47))
                path.addLine(to: CGPoint(x: 10, y: 47))
                path.addQuadCurve(to: CGPoint(x: 7, y: 44), control: CGPoint(x: 7, y: 47))
                path.addQuadCurve(to: CGPoint(x: 13, y: 35), control: CGPoint(x: 7, y: 39))
                path.closeSubpath()
            }
            .fill(HomeColor.accent.opacity(0.72))
            Capsule().fill(HomeColor.inset).frame(width: 14, height: 6).offset(y: 1)
            Circle().stroke(HomeColor.inset, lineWidth: 2).frame(width: 7, height: 7).offset(y: 5)
            Circle().fill(HomeColor.accent.opacity(0.75)).frame(width: 3, height: 3).offset(y: 1)
        }
        .frame(width: 48, height: 48)
        .accessibilityHidden(true)
    }
}

struct ProfileAvatar: View {
    let avatarImage: UIImage?

    var body: some View {
        ZStack {
            Circle().fill(HomeColor.inset)
            if let avatarImage {
                Image(uiImage: avatarImage)
                    .resizable().scaledToFill()
                    .frame(width: 68, height: 68)
                    .clipShape(Circle())
            } else {
                BabySilhouette()
            }
        }
        .frame(width: 68, height: 68)
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: "camera.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(HomeColor.primaryInk)
                .frame(width: 24, height: 24)
                .background(HomeColor.primary, in: Circle())
                .overlay(Circle().strokeBorder(HomeColor.card, lineWidth: 2))
        }
        .contentShape(Circle())
    }

    @MainActor
    static func photoData(from item: PhotosPickerItem) async throws -> Data {
        guard let data = try await item.loadTransferable(type: Data.self) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try Task.checkCancellation()
        guard let image = UIImage(data: data) else { throw CocoaError(.fileReadCorruptFile) }
        return try photoData(from: image)
    }

    @MainActor
    static func photoData(from image: UIImage) throws -> Data {
        guard image.size.width > 0, image.size.height > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        // Re-render a bounded copy so the original photo and its metadata stay out of the vault.
        let scale = min(1, 512 / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let rendered = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let png = rendered.pngData() else { throw CocoaError(.fileReadCorruptFile) }
        return png
    }
}

@MainActor
struct ProfilePhotoButton: View {
    let image: UIImage?
    let identifier: String
    @Binding var importing: Bool
    let apply: (Data, UUID) throws -> Void

    @Environment(\.openURL) private var openURL
    @State private var sources = false
    @State private var library = false
    @State private var camera = false
    @State private var requestingCamera = false
    @State private var selected: PhotosPickerItem?
    @State private var captured: UIImage?
    @State private var generation: UUID?
    @State private var failure: PhotoFailure?

    private enum PhotoFailure: String, Identifiable {
        case unavailable, denied, restricted, unreadable, unsaved
        var id: String { rawValue }
        var message: LocalizedStringKey {
            switch self {
            case .unavailable: return "This device has no available camera. Choose a photo from your library."
            case .denied: return "Allow camera access in Settings or choose a photo from your library."
            case .restricted: return "Camera access is restricted on this device. You can still choose a photo."
            case .unreadable: return "This photo couldn’t be opened. Try another photo."
            case .unsaved: return "Your photo couldn’t be saved. Please reopen the profile and try again."
            }
        }
    }

    var body: some View {
        Button {
            generation = SecureDataStore.shared.generation
            sources = true
        } label: {
            ProfileAvatar(avatarImage: image)
                .overlay { if importing { ProgressView() } }
        }
        .buttonStyle(.plain)
        .disabled(importing || requestingCamera)
        .accessibilityLabel("Change profile photo")
        .accessibilityIdentifier(identifier)
        .confirmationDialog("Profile photo", isPresented: $sources, titleVisibility: .visible) {
            Button("Take Photo") { requestingCamera = true }
            Button("Choose from Library") { library = true }
            Button("Cancel", role: .cancel) {}
        }
        .photosPicker(isPresented: $library, selection: $selected, matching: .images)
        .task(id: selected) {
            guard let selected else { return }
            importing = true
            defer {
                if self.selected == selected {
                    self.selected = nil
                    importing = false
                }
            }
            do {
                let data = try await ProfileAvatar.photoData(from: selected)
                try Task.checkCancellation()
                receive(data)
            } catch {
                if !Task.isCancelled { failure = .unreadable }
            }
        }
        .task(id: requestingCamera) {
            guard requestingCamera else { return }
            defer { requestingCamera = false }
            guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
                failure = .unavailable
                return
            }
            if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .video)
            }
            guard !Task.isCancelled else { return }
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: camera = true
            case .denied: failure = .denied
            case .restricted: failure = .restricted
            default: failure = .unavailable
            }
        }
        .fullScreenCover(isPresented: $camera, onDismiss: finishCapture) {
            ProfileCamera { image in
                captured = image
                camera = false
            }
            .ignoresSafeArea()
        }
        .alert(item: $failure) { problem in
            let title = Text("Profile photo")
            let detail = Text(problem.message)
            if problem == .denied, let settings = URL(string: UIApplication.openSettingsURLString) {
                return Alert(title: title, message: detail,
                             primaryButton: .default(Text("Open Settings")) { openURL(settings) },
                             secondaryButton: .cancel())
            }
            if problem == .unavailable || problem == .restricted {
                return Alert(title: title, message: detail,
                             primaryButton: .default(Text("Choose from Library")) { library = true },
                             secondaryButton: .cancel())
            }
            return Alert(title: title, message: detail, dismissButton: .default(Text("OK")))
        }
    }

    private func finishCapture() {
        guard let captured else { return }
        self.captured = nil
        do { receive(try ProfileAvatar.photoData(from: captured)) }
        catch { failure = .unreadable }
    }

    private func receive(_ data: Data) {
        guard let generation, generation == SecureDataStore.shared.generation else {
            failure = .unsaved
            return
        }
        do { try apply(data, generation) }
        catch { failure = .unsaved }
    }
}

private struct ProfileCamera: UIViewControllerRepresentable {
    let finish: (UIImage?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.delegate = context.coordinator
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let finish: (UIImage?) -> Void
        init(finish: @escaping (UIImage?) -> Void) { self.finish = finish }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            finish(nil)
        }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            finish(info[.originalImage] as? UIImage)
        }
    }
}

struct ProfileEditDraft: Equatable {
    var babyName = ""
    var parentName = ""
    var gender = "Prefer not to say"
    var birthday: Date?
    var wake: Int?
    var bedtime: Int?
    var photo: Data?
    private var generation: UUID?

    init() {}

    init(store: SecureDataStore) throws {
        guard store.isAvailable else { throw SecureStorageFailure.unavailable }
        generation = store.generation
        babyName = store.string(forKey: "babyName") ?? ""
        parentName = store.string(forKey: "parentName") ?? ""
        gender = store.string(forKey: "babyGender") ?? gender
        let saved = store.object(forKey: "babyBirthDate")
        birthday = (saved as? Date) ?? (saved as? Double).flatMap { $0.isFinite ? Date(timeIntervalSince1970: $0) : nil }
        if let routine = SleepRoutine.load(defaults: store) {
            wake = routine.wakeHour.map { $0 * 60 + routine.wakeMinute }
            bedtime = routine.bedHour.map { $0 * 60 + routine.bedMinute }
        }
        photo = store.data(forKey: "avatarImageData")
    }

    var trimmedBaby: String { babyName.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedParent: String { parentName.trimmingCharacters(in: .whitespacesAndNewlines) }

    func save(to store: SecureDataStore, original: Self, now: Date, calendar: Calendar) throws {
        guard let generation, generation == original.generation, trimmedBaby.count >= 2, trimmedParent.count >= 2,
              let birthday, calendar.startOfDay(for: birthday) <= calendar.startOfDay(for: now) else {
            throw SecureStorageFailure.invalidValue
        }
        var values: [String: Any] = [
            "babyName": trimmedBaby, "parentName": trimmedParent,
            "babyGender": gender, "babyBirthDate": birthday
        ]
        var removed = Set<String>()
        // An unrelated edit must not turn a picker suggestion into a saved routine.
        for (prefix, time, previous) in [("typicalWake", wake, original.wake), ("typicalBed", bedtime, original.bedtime)]
            where time != previous {
            if let time {
                guard (0..<1440).contains(time) else { throw SecureStorageFailure.invalidValue }
                values[prefix + "Hour"] = Double(time / 60)
                values[prefix + "Minute"] = Double(time % 60)
            } else {
                removed.formUnion([prefix + "Hour", prefix + "Minute"])
            }
        }
        if photo != original.photo {
            if let photo { values["avatarImageData"] = photo }
            else { removed.insert("avatarImageData") }
        }
        try store.write(values, removing: removed, ifGeneration: generation)
    }
}

@MainActor
struct ProfileEditSheet: View {
    let onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @State private var draft = ProfileEditDraft()
    @State private var original: ProfileEditDraft?
    @State private var importing = false
    @State private var storageError: String?
    @State private var confirmDiscard = false
    @State private var validating = false
    @State private var picker: ProfilePicker?
    @FocusState private var focused: NameField?

    private enum NameField { case baby, parent }
    private var changed: Bool { original.map { $0 != draft } ?? false }
    private var stacked: Bool { type >= .xxLarge }
    private var validBirthday: Bool {
        guard let date = draft.birthday else { return false }
        return Calendar.current.startOfDay(for: date) <= Calendar.current.startOfDay(for: Date())
    }
    private var months: Int? {
        guard validBirthday, let birthday = draft.birthday else { return nil }
        return DefaultBabyAgeCalculator().ageInMonths(birthDate: birthday, on: Date())
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    babyCard
                    routineCard
                    parentCard
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 14)
                .disabled(original == nil)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(HomeColor.stage.ignoresSafeArea())
            .navigationTitle("Edit Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(HomeColor.stage, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if changed || importing { confirmDiscard = true }
                        else { dismiss() }
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focused = nil }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button("Save changes", action: save)
                    .buttonStyle(HomeActionStyle(primary: true, minHeight: 50))
                    .disabled(!changed || importing)
                    .opacity(changed && !importing ? 1 : 0.55)
                    .accessibilityIdentifier("profile.save")
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(HomeColor.stage)
            }
        }
        .interactiveDismissDisabled(changed || importing)
        .privacySensitive()
        .tint(HomeColor.primary)
        .foregroundStyle(HomeColor.ink)
        .onAppear { if original == nil { load() } }
        .sheet(item: $picker) { field in
            ProfileValuePicker(field: field, draft: $draft)
        }
        .confirmationDialog("Discard profile changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard changes", role: .destructive) { dismiss() }
            Button("Keep editing", role: .cancel) {}
        }
        .alert("Profile unavailable", isPresented: Binding(
            get: { storageError != nil }, set: { if !$0 { storageError = nil } }
        )) {
            Button("Reload profile") { load() }
            Button("Cancel", role: .cancel) { dismiss() }
        } message: {
            Text(storageError ?? "Please unlock your device and try again.")
        }
    }

    // MARK: - Baby

    private var babyCard: some View {
        HistoryCard(hero: true) {
            let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                 : AnyLayout(HStackLayout(spacing: 14))
            layout {
                ProfilePhotoButton(image: draft.photo.flatMap { UIImage(data: $0) },
                                   identifier: "profile.photo", importing: $importing) { data, _ in
                    draft.photo = data
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(draft.trimmedBaby.isEmpty ? "Your baby" : draft.trimmedBaby)
                        .homeFont(22, weight: .bold, relativeTo: .title2)
                        .foregroundStyle(HomeColor.heading)
                        .fixedSize(horizontal: false, vertical: true)
                    if let months {
                        Text(ageLabel(months)).homeFont(14, relativeTo: .subheadline)
                            .foregroundStyle(HomeColor.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if draft.photo != nil {
                    Button(role: .destructive) { draft.photo = nil } label: {
                        Image(systemName: "trash").frame(width: 44, height: 44)
                    }
                    .disabled(importing)
                    .accessibilityLabel("Remove profile photo")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            nameField("Baby’s name", value: $draft.babyName, field: .baby)
            row("Date of birth", symbol: "calendar") {
                valueButton(validBirthday ? draft.birthday?.formatted(date: .abbreviated, time: .omitted) : nil,
                            field: .birthday)
            }
            if validating && !validBirthday { validation("Choose a birth date up to today.") }
            divider
            row("Gender", symbol: "person") {
                Menu {
                    Picker("Gender", selection: $draft.gender) {
                        ForEach(["Girl", "Boy", "Prefer not to say"], id: \.self) { Text($0).tag($0) }
                    }
                } label: {
                    valueLabel(draft.gender)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Gender")
                .accessibilityValue(draft.gender)
                .accessibilityIdentifier("profile.gender")
            }
        }
    }

    private func ageLabel(_ months: Int) -> String {
        if months == 0 { return "Newborn" }
        if months == 1 { return "1 month" }
        if months < 24 { return "\(months) months" }
        return "\(months / 12) years"
    }

    // MARK: - Routine and parent

    private var routineCard: some View {
        HistoryCard {
            heading("Sleep routine")
            row("Usual wake", art: .morningWake) {
                valueButton(clock(draft.wake), field: .wake)
            }
            divider
            row("Usual bedtime", art: .bedtime) {
                valueButton(clock(draft.bedtime), field: .bedtime)
            }
            if let months {
                HStack(spacing: 10) {
                    HomeArt.nap.image(size: 38)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Typical naps for this age").homeFont(13, relativeTo: .footnote)
                        Text(napLabel(months)).homeFont(15, weight: .semibold, relativeTo: .subheadline)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(10)
                .background(HomeColor.coach, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(HomeColor.coachLine))
                .accessibilityElement(children: .combine)
            }
            Text("These times help plan the day. They don’t add sleep records.")
                .homeFont(13, relativeTo: .footnote).foregroundStyle(HomeColor.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func napLabel(_ months: Int) -> String {
        guard let range = DefaultAgeBasedSleepProfileProvider.profiles.first(where: {
            $0.ageRange.contains(months)
        })?.expectedNapCount else { return "Varies by child" }
        if range.lowerBound != range.upperBound { return "\(range.lowerBound)–\(range.upperBound) naps a day" }
        return range.lowerBound == 1 ? "1 nap a day" : "\(range.lowerBound) naps a day"
    }

    private var parentCard: some View {
        HistoryCard {
            heading("Parent")
            nameField("Your name", value: $draft.parentName, field: .parent)
        }
    }

    // MARK: - Controls

    private func heading(_ title: LocalizedStringKey) -> some View {
        Text(title).homeFont(17, weight: .semibold, relativeTo: .headline)
            .foregroundStyle(HomeColor.heading).accessibilityAddTraits(.isHeader)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var divider: some View { HomeColor.line.frame(height: 1).padding(.leading, 46) }

    private func row<Control: View>(_ label: LocalizedStringKey, symbol: String = "", art: HomeArt? = nil,
                                    @ViewBuilder control: () -> Control) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                             : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            HStack(spacing: 10) {
                if let art { art.image(size: 36) }
                else {
                    Image(systemName: symbol).foregroundStyle(HomeColor.accent)
                        .frame(width: 36, height: 36)
                        .background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityHidden(true)
                }
                Text(label).homeFont(15, weight: .medium, relativeTo: .subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !stacked { Spacer(minLength: 0) }
            control()
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }

    private func nameField(_ label: LocalizedStringKey, value: Binding<String>, field: NameField) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).homeFont(14, weight: .medium, relativeTo: .subheadline)
            TextField(label, text: value)
                .homeFont(16)
                .focused($focused, equals: field)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit { focused = nil }
                .padding(.leading, 12)
                .padding(.trailing, 46)
                .frame(minHeight: 46)
                .background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 14))
                .overlay {
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(LinearGradient(colors: [.clear, HomeColor.warm.opacity(0.48)],
                                                     startPoint: .center, endPoint: .trailing))
                        .allowsHitTesting(false)
                }
                .overlay(alignment: .trailing) {
                    Button { focused = field } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(HomeColor.warm)
                            .frame(width: 28, height: 28)
                            .background(HomeColor.breakTile, in: Circle())
                            .frame(width: 46, height: 46)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHidden(true)
                }
                .accessibilityIdentifier(field == .baby ? "profile.babyName" : "profile.parentName")
            if validating && value.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).count < 2 {
                validation("Enter at least two characters.")
            }
        }
    }

    private func validation(_ message: LocalizedStringKey) -> some View {
        Text(message).homeFont(13, relativeTo: .footnote).foregroundStyle(Color(uiColor: .systemRed))
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func clock(_ value: Int?) -> String? {
        value.map { String(format: "%02d:%02d", $0 / 60, $0 % 60) }
    }

    private func valueButton(_ value: String?, field: ProfilePicker) -> some View {
        Button {
            focused = nil
            picker = field
        } label: {
            valueLabel(value ?? "Not set")
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(field.title))
        .accessibilityValue(value ?? "Not set")
        .accessibilityIdentifier("profile." + field.rawValue)
    }

    private func valueLabel(_ value: String) -> some View {
        HStack(spacing: 5) {
            Text(value).homeFont(15, weight: .semibold).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
            Image(systemName: "chevron.down").font(.caption.weight(.medium))
        }
        .padding(.horizontal, 9).padding(.vertical, 7)
        .foregroundStyle(HomeColor.accent)
        .background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 12))
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private func load() {
        do {
            let profile = try ProfileEditDraft(store: .shared)
            original = profile
            draft = profile
            validating = false
        } catch {
            storageError = SecureDataStore.shared.failureMessage ?? "Please unlock your device and try again."
        }
    }

    private func save() {
        guard let original, !importing else { return }
        validating = true
        if draft.trimmedBaby.count < 2 { focused = .baby; return }
        if draft.trimmedParent.count < 2 { focused = .parent; return }
        guard validBirthday else { picker = .birthday; return }
        do {
            try draft.save(to: .shared, original: original, now: Date(), calendar: .current)
            NotificationCenter.default.post(name: .babyProfileDidChange, object: nil)
            onSaved()
            dismiss()
        } catch {
            storageError = SecureDataStore.shared.failureMessage ?? "Couldn’t save the profile. Reload to check your saved details."
        }
    }
}

private enum ProfilePicker: String, Identifiable {
    case birthday, wake, bedtime
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .birthday: return "Date of birth"
        case .wake: return "Usual wake"
        case .bedtime: return "Usual bedtime"
        }
    }
}

private struct ProfileValuePicker: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    let field: ProfilePicker
    @Binding var draft: ProfileEditDraft
    @State private var selection: Date

    init(field: ProfilePicker, draft: Binding<ProfileEditDraft>) {
        self.field = field
        _draft = draft
        let value = draft.wrappedValue
        switch field {
        case .birthday: _selection = State(initialValue: min(value.birthday ?? Date(), Date()))
        case .wake, .bedtime:
            // Picker suggestions stay local until the user confirms the time.
            let minutes = field == .wake ? (value.wake ?? 7 * 60) : (value.bedtime ?? 19 * 60 + 30)
            _selection = State(initialValue: Date(timeIntervalSinceReferenceDate: Double(minutes * 60)))
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                Text(field.title).homeFont(19, weight: .semibold).accessibilityAddTraits(.isHeader)
                if field == .birthday {
                    DatePicker(field.title, selection: $selection, in: ...Date(), displayedComponents: .date)
                        .datePickerStyle(.wheel).labelsHidden()
                } else {
                    DatePicker(field.title, selection: $selection, displayedComponents: .hourAndMinute)
                        .datePickerStyle(.wheel).labelsHidden()
                        .environment(\.timeZone, TimeZone(secondsFromGMT: 0)!)
                }
                HStack(spacing: 12) {
                    Button("Cancel") { dismiss() }.buttonStyle(HomeActionStyle())
                    Button("Done") {
                        if field == .birthday {
                            draft.birthday = selection
                        } else {
                            var clock = Calendar(identifier: .gregorian)
                            clock.timeZone = TimeZone(secondsFromGMT: 0)!
                            let minutes = clock.component(.hour, from: selection) * 60 + clock.component(.minute, from: selection)
                            if field == .wake { draft.wake = minutes } else { draft.bedtime = minutes }
                        }
                        dismiss()
                    }
                    .buttonStyle(HomeActionStyle(primary: true))
                }
                if (field == .wake && draft.wake != nil) || (field == .bedtime && draft.bedtime != nil) {
                    Button("Clear time") {
                        if field == .wake { draft.wake = nil } else { draft.bedtime = nil }
                        dismiss()
                    }.frame(minHeight: 44)
                }
            }
            .padding(.horizontal, 14).padding(.top, 24)
        }
        .tint(HomeColor.accent)
        .background(HomeColor.stage.ignoresSafeArea())
        .presentationDetents(type.isAccessibilitySize ? [.large] : [.height(410), .large])
        .presentationDragIndicator(.visible)
    }
}
