import Foundation
import SwiftUI

protocol AISettingsPreferences: AnyObject {
    func object(forKey key: String) -> Any?
    func set(_ value: Any, forKey key: String)
    func removeObject(forKey key: String)
}

final class UserDefaultsAISettingsPreferences: AISettingsPreferences {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func object(forKey key: String) -> Any? {
        defaults.object(forKey: key)
    }

    func set(_ value: Any, forKey key: String) {
        defaults.set(value, forKey: key)
    }

    func removeObject(forKey key: String) {
        defaults.removeObject(forKey: key)
    }
}

final class MemoryAISettingsPreferences: AISettingsPreferences {
    private var values: [String: Any] = [:]

    func object(forKey key: String) -> Any? {
        values[key]
    }

    func set(_ value: Any, forKey key: String) {
        values[key] = value
    }

    func removeObject(forKey key: String) {
        values.removeValue(forKey: key)
    }
}

struct AIConsentState: Equatable, Sendable {
    static let currentVersion = 1
    static let currentDisclosureRevision = "ai-meal-photo-disclosure-2026-07-14"
    static let maximumFutureClockSkew: TimeInterval = 5 * 60

    let version: Int
    let acceptedAt: Date
    let disclosureRevision: String

    func isCurrent(at now: Date) -> Bool {
        let acceptedTimestamp = acceptedAt.timeIntervalSince1970
        let currentTimestamp = now.timeIntervalSince1970
        return version == Self.currentVersion
            && disclosureRevision == Self.currentDisclosureRevision
            && acceptedTimestamp.isFinite
            && acceptedTimestamp > 0
            && currentTimestamp.isFinite
            && acceptedTimestamp <= currentTimestamp + Self.maximumFutureClockSkew
    }
}

@MainActor
final class AIConsentStore: ObservableObject {
    private enum Keys {
        static let version = "aiMealPhotoConsent.version"
        static let acceptedAt = "aiMealPhotoConsent.acceptedAt"
        static let disclosureRevision = "aiMealPhotoConsent.disclosureRevision"
    }

    @Published private(set) var state: AIConsentState?

    private let preferences: any AISettingsPreferences
    private let now: () -> Date

    init(
        preferences: any AISettingsPreferences,
        now: @escaping () -> Date = { Date() }
    ) {
        self.preferences = preferences
        self.now = now
        state = Self.load(from: preferences, now: now())
    }

    var hasCurrentConsent: Bool {
        state?.isCurrent(at: now()) == true
    }

    func accept() {
        let accepted = AIConsentState(
            version: AIConsentState.currentVersion,
            acceptedAt: now(),
            disclosureRevision: AIConsentState.currentDisclosureRevision
        )
        preferences.set(accepted.version, forKey: Keys.version)
        preferences.set(accepted.acceptedAt.timeIntervalSince1970, forKey: Keys.acceptedAt)
        preferences.set(accepted.disclosureRevision, forKey: Keys.disclosureRevision)
        state = accepted
    }

    func revoke() {
        Self.reset(preferences: preferences)
        state = nil
    }

    static func reset(preferences: any AISettingsPreferences) {
        preferences.removeObject(forKey: Keys.version)
        preferences.removeObject(forKey: Keys.acceptedAt)
        preferences.removeObject(forKey: Keys.disclosureRevision)
    }

    private static func load(
        from preferences: any AISettingsPreferences,
        now: Date
    ) -> AIConsentState? {
        let storedVersion = preferences.object(forKey: Keys.version)
        let storedTimestamp = preferences.object(forKey: Keys.acceptedAt)
        let storedRevision = preferences.object(forKey: Keys.disclosureRevision)
        guard storedVersion != nil || storedTimestamp != nil || storedRevision != nil else {
            return nil
        }
        guard
            let version = strictInteger(storedVersion),
            let acceptedTimestamp = strictTimestamp(storedTimestamp),
            let revision = storedRevision as? String
        else {
            reset(preferences: preferences)
            return nil
        }
        let loaded = AIConsentState(
            version: version,
            acceptedAt: Date(timeIntervalSince1970: acceptedTimestamp),
            disclosureRevision: revision
        )
        guard loaded.isCurrent(at: now) else {
            reset(preferences: preferences)
            return nil
        }
        return loaded
    }

    private static func strictInteger(_ value: Any?) -> Int? {
        guard
            let number = value as? NSNumber,
            CFGetTypeID(number) == CFNumberGetTypeID(),
            !CFNumberIsFloatType(number)
        else {
            return nil
        }
        var integer: Int64 = 0
        guard
            CFNumberGetValue(number, .sInt64Type, &integer),
            integer >= Int64(Int.min),
            integer <= Int64(Int.max)
        else {
            return nil
        }
        return Int(integer)
    }

    private static func strictTimestamp(_ value: Any?) -> TimeInterval? {
        guard
            let number = value as? NSNumber,
            CFGetTypeID(number) == CFNumberGetTypeID()
        else {
            return nil
        }
        let timestamp = number.doubleValue
        guard timestamp.isFinite, timestamp > 0 else { return nil }
        return timestamp
    }
}

enum AIConsentDisclosure {
    static let dataControlsURL = URL(
        string: "https://developers.openai.com/api/docs/guides/your-data"
    )!

    static let statements = [
        "Your food photo and optional note are sent through your Vercel endpoint to OpenAI.",
        "The narrow request also includes your locale and language, time zone, local meal time, and a random request ID.",
        "No HealthKit records, profile details, diagnoses, habit data, or prior meals are attached.",
        "This app and its proxy do not retain the photo on a server.",
        "Under default controls, OpenAI may retain API content in abuse-monitoring logs for up to 30 days, with documented legal or safety exceptions.",
        "OpenAI does not use API data to train or improve models unless the account explicitly opts in.",
        "The analysis is an estimate. Review and edit it before confirming a meal."
    ]
}

struct AIConsentDisclosureView: View {
    let accessibilityIdentifier: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Before OpenAI analysis", systemImage: "hand.raised.fill")
                .font(.headline)
                .foregroundStyle(.cyan)
            ForEach(Array(AIConsentDisclosure.statements.enumerated()), id: \.offset) { _, statement in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "checkmark.shield.fill")
                        .foregroundStyle(.mint)
                        .frame(width: 20, height: 20)
                        .accessibilityHidden(true)
                    Text(statement)
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Link(destination: AIConsentDisclosure.dataControlsURL) {
                Label("Read OpenAI data controls", systemImage: "arrow.up.right.square")
                    .frame(minHeight: 44)
            }
            .accessibilityHint("Opens the official OpenAI data controls page")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .secondarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

struct AIConsentDetailsView: View {
    var body: some View {
        ScrollView {
            AIConsentDisclosureView(accessibilityIdentifier: "aiSettings.fullDisclosure")
                .padding(.bottom, 16)
        }
        .background(Color(uiColor: .systemBackground))
        .navigationTitle("AI disclosure")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.visible, for: .navigationBar)
        .preferredColorScheme(.dark)
    }
}

struct AIConsentView: View {
    @ObservedObject var consent: AIConsentStore
    let onAccept: () -> Void
    let onDecline: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 1) {
                    AIConsentDisclosureView(
                        accessibilityIdentifier: "mealCapture.awaitingConsent"
                    )
                    actionBand
                }
                .padding(.bottom, 16)
            }
            .background(Color(uiColor: .systemBackground))
            .navigationTitle("AI photo consent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
        }
        .preferredColorScheme(.dark)
    }

    private var actionBand: some View {
        VStack(spacing: 10) {
            Button {
                consent.accept()
                onAccept()
            } label: {
                Label("Allow AI analysis", systemImage: "checkmark.circle.fill")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(.mint)
            .foregroundStyle(.black)

            Button("Not now", action: onDecline)
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .frame(maxWidth: .infinity)
        .padding(16)
        .background(Color(uiColor: .tertiarySystemBackground))
    }
}
