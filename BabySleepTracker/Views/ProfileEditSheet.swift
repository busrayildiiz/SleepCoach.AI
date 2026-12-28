//
//  ProfileEditSheet.swift
//  BabySleepTracker
//

import SwiftUI

struct ProfileEditSheet: View {
    let avatarImage: UIImage?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.dismiss) private var dismiss

    // MARK: - Protected profile values
    @SecureStorage("typicalWakeHour")   private var typicalWakeHour:   Double = 07.0
    @SecureStorage("typicalWakeMinute") private var typicalWakeMinute: Double = 0.0
    @SecureStorage("typicalBedHour")    private var typicalBedHour:    Double = 19.0  // 19:00
    @SecureStorage("typicalBedMinute")  private var typicalBedMinute:  Double = 30.0

    // MARK: - Local edit state
    @State private var editParentName:  String = ""
    @State private var editBabyName:    String = ""
    @State private var editBabyGender:  String = "Prefer not to say"
    @State private var editBirthDate:   Date   = Date()
    @State private var editWakeTime:    Date   = Date()
    @State private var editBedtime:     Date   = Date()

    // MARK: - UI state
    @State private var parentNameError: String? = nil
    @State private var babyNameError:   String? = nil
    @State private var showSavedBanner  = false
    @State private var storageError: String? = nil
    @State private var profileLoaded = false

    // Birth date is stored in the encrypted profile payload.
    private let birthDateKey = "babyBirthDate"

    // MARK: - Computed

    private var babyAgeText: String {
        let months = Calendar.current.dateComponents([.month], from: editBirthDate, to: Date()).month ?? 0
        if months < 1  { return "Newborn" }
        if months < 24 { return "\(months) months old" }
        return "\(months / 12) years old"
    }

    private var expectedNapCount: String {
        let months = Calendar.current.dateComponents([.month], from: editBirthDate, to: Date()).month ?? 0
        switch months {
        case 0...3:   return "Variable (newborn)"
        case 4...5:   return "3–4 naps/day"
        case 6...7:   return "2–3 naps/day"
        case 8...14:  return "2 naps/day"
        case 15...17: return "1–2 naps/day (transition)"
        default:      return "1 nap/day"
        }
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    avatarHeader
                    parentSection
                    babySection
                    sleepDefaultsSection
                    infoCard
                }
                .padding(.horizontal, 13)
                .padding(.top, 12)
                .padding(.bottom, 40)
            }
            .background(HomeColor.stage.ignoresSafeArea())
            .toolbarBackground(HomeColor.stage, for: .navigationBar)
            .foregroundStyle(HomeColor.ink)
            .fontDesign(.rounded)
            .navigationTitle("Edit Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Save") { saveIfValid() }
                        .font(.headline)
                        .disabled(!profileLoaded)
                }
            }
            .overlay(savedBanner, alignment: .top)
        }
        .tint(HomeColor.accent)
        .onAppear { loadCurrentValues() }
        .privacySensitive()
        .alert("Profile unavailable", isPresented: Binding(
            get: { storageError != nil },
            set: { if !$0 { storageError = nil } }
        )) {
            Button("Try Again") { loadCurrentValues() }
            Button("Cancel", role: .cancel) { dismiss() }
        } message: {
            Text(storageError ?? "Please unlock your device and try again.")
        }
    }

    private var avatarHeader: some View {
        VStack(spacing: 6) {
            SettingsAvatar(image: avatarImage)
            Text(editBabyName.isEmpty ? "Baby" : editBabyName)
                .homeFont(21, weight: .bold, relativeTo: .title3)
                .foregroundStyle(HomeColor.heading)
            Text(babyAgeText)
                .homeFont(14, relativeTo: .subheadline)
                .foregroundStyle(HomeColor.muted)
        }
        .multilineTextAlignment(.center)
        .padding(.vertical, 6)
    }

    private var parentSection: some View {
        SettingsSection("PARENT") {
            formRow("Your Name", icon: "person") {
                nameField("Your Name", prompt: "Full name", text: $editParentName, error: $parentNameError)
            }
        }
    }

    private var babySection: some View {
        SettingsSection("BABY") {
            formRow("Baby's Name", icon: "person.crop.circle") {
                nameField("Baby's Name", prompt: "Name", text: $editBabyName, error: $babyNameError)
            }
            SettingsDivider()
            formRow("Date of Birth", icon: "calendar") {
                DatePicker("Date of Birth", selection: $editBirthDate, in: ...Date(), displayedComponents: [.date])
                    .labelsHidden()
                    .environment(\.locale, Locale(identifier: "en_US"))
            }
            SettingsDivider()
            formRow("Gender", icon: "person.2") {
                Picker("Gender", selection: $editBabyGender) {
                    ForEach(["Girl", "Boy", "Prefer not to say"], id: \.self) { gender in
                        Text(gender).tag(gender)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }
            SettingsDivider()
            formRow("Expected Naps", icon: "moon.zzz") {
                Text(expectedNapCount)
                    .homeFont(14, weight: .medium, relativeTo: .subheadline)
                    .foregroundStyle(HomeColor.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var sleepDefaultsSection: some View {
        SettingsSection("TYPICAL SLEEP TIMES") {
            timeRow("Usually wakes up", art: .wake, selection: $editWakeTime)
            SettingsDivider()
            timeRow("Usually goes to bed", art: .night, selection: $editBedtime)
            Divider()
            Label("These times are used as defaults when no daily record is added. They improve nap and bedtime predictions.",
                  systemImage: "info.circle")
                .homeFont(13, relativeTo: .footnote)
                .foregroundStyle(HomeColor.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 10)
        }
    }

    private var infoCard: some View {
        SettingsTip(
            title: "Why do we ask?",
            message: "Typical wake and bedtimes help the AI Coach predict naps even on days you forget to log. The more data, the better the predictions."
        )
    }

    // MARK: - Saved Banner

    private var savedBanner: some View {
        Group {
            if showSavedBanner {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(HomeColor.live)
                    Text("Profile saved!")
                        .font(.subheadline.weight(.semibold))
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(
                    Capsule()
                        .fill(HomeColor.card)
                        .shadow(color: HomeColor.shadow, radius: 8, y: 4)
                )
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.4), value: showSavedBanner)
    }

    // MARK: - Fields

    private func nameField(_ label: LocalizedStringKey, prompt: LocalizedStringKey,
                           text: Binding<String>, error: Binding<String?>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField(label, text: text, prompt: Text(prompt))
                .homeFont(16)
                .padding(.horizontal, 10)
                .frame(minHeight: 44)
                .background(HomeColor.inset, in: RoundedRectangle(cornerRadius: 12))
                .onChange(of: text.wrappedValue) { _ in error.wrappedValue = nil }
            if let message = error.wrappedValue {
                Text(message).font(.caption).foregroundStyle(.red)
            }
        }
    }

    private func timeRow(_ label: LocalizedStringKey, art: SettingsArt, selection: Binding<Date>) -> some View {
        fieldRow(label, icon: art.image(size: 32)) {
            DatePicker(label, selection: selection, displayedComponents: [.hourAndMinute])
                .labelsHidden()
                .environment(\.locale, Locale(identifier: "en_US"))
        }
    }

    private func formRow(_ label: LocalizedStringKey, icon: String, @ViewBuilder value: () -> some View) -> some View {
        fieldRow(label, icon: SettingsSymbol(name: icon), value: value)
    }

    private func fieldRow(_ label: LocalizedStringKey, icon: some View, @ViewBuilder value: () -> some View) -> some View {
        let layout = typeSize >= .xLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 10))

        return layout {
            HStack(spacing: 9) {
                icon
                Text(label)
                    .homeFont(15, weight: .medium, relativeTo: .subheadline)
                    .foregroundStyle(HomeColor.heading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            value()
        }
        .frame(minHeight: 44)
        .padding(.vertical, 9)
    }

    // MARK: - Load / Save

    private func loadCurrentValues() {
        profileLoaded = false
        guard SecureDataStore.shared.isAvailable else {
            storageError = SecureDataStore.shared.failureMessage
                ?? "Please unlock your device and try again."
            return
        }
        editParentName = SecureDataStore.shared.string(forKey: "parentName") ?? ""
        editBabyName   = SecureDataStore.shared.string(forKey: "babyName") ?? ""
        editBabyGender = SecureDataStore.shared.string(forKey: "babyGender") ?? "Prefer not to say"

        // Doğum tarihi
        if let saved = SecureDataStore.shared.object(forKey: birthDateKey) as? Date {
            editBirthDate = saved
        } else if let ts = SecureDataStore.shared.object(forKey: birthDateKey) as? Double {
            editBirthDate = Date(timeIntervalSince1970: ts)
        } else {
            storageError = "Your saved birth date is unavailable. Please reopen profile setup."
            return
        }

        // Wake time
        editWakeTime = makeTime(
            hour:   Int(typicalWakeHour),
            minute: Int(typicalWakeMinute)
        )

        // Bedtime
        editBedtime = makeTime(
            hour:   Int(typicalBedHour),
            minute: Int(typicalBedMinute)
        )
        storageError = nil
        profileLoaded = true
    }

    private func saveIfValid() {
        var valid = true

        let pName = editParentName.trimmingCharacters(in: .whitespaces)
        if pName.count < 2 {
            parentNameError = "Please enter your name (min 2 chars)."
            valid = false
        }

        let bName = editBabyName.trimmingCharacters(in: .whitespaces)
        if bName.count < 2 {
            babyNameError = "Please enter baby's name (min 2 chars)."
            valid = false
        }

        guard valid, profileLoaded else { return }

        let wakeComps = Calendar.current.dateComponents([.hour, .minute], from: editWakeTime)
        let bedComps = Calendar.current.dateComponents([.hour, .minute], from: editBedtime)
        do {
            try SecureDataStore.shared.write([
                "parentName": pName,
                "babyName": bName,
                "babyGender": editBabyGender,
                birthDateKey: editBirthDate,
                "typicalWakeHour": Double(wakeComps.hour ?? 7),
                "typicalWakeMinute": Double(wakeComps.minute ?? 0),
                "typicalBedHour": Double(bedComps.hour ?? 19),
                "typicalBedMinute": Double(bedComps.minute ?? 30)
            ])
        } catch {
            storageError = SecureDataStore.shared.failureMessage
                ?? "Your profile could not be saved. Please try again."
            return
        }

        // Orchestrator'ı tetikle — yeni profil verisi ile snapshot yenile
        // SleepListView .onReceive ile bu notification'ı dinleyip generate() çağırıyor.
        NotificationCenter.default.post(name: .babyProfileDidChange, object: nil)
        
        // Banner göster, kapat
        withAnimation { showSavedBanner = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            withAnimation { showSavedBanner = false }
            dismiss()
        }
    }

    private func makeTime(hour: Int, minute: Int) -> Date {
        Calendar.current.date(
            bySettingHour:   hour,
            minute:          minute,
            second:          0,
            of:              Date()
        ) ?? Date()
    }
}
