import Foundation
import PenLibraryCore
import SwiftUI

public enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system = "system"
    case en = "en"
    case de = "de"
    case fr = "fr"
    case it = "it"
    case nl = "nl"
    case ru = "ru"

    public var id: String { rawValue }

    public static func parse(_ raw: String?) -> AppLanguage {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !trimmed.isEmpty else {
            return .system
        }
        return allCases.first(where: { $0.rawValue == trimmed }) ?? .system
    }

    /// Native display name for the language picker (or localized "System language" for `.system`).
    public func displayName(using l10n: L10n) -> String {
        switch self {
        case .system: return l10n.s("ios_language_system")
        case .en: return "English"
        case .de: return "Deutsch"
        case .fr: return "Français"
        case .it: return "Italiano"
        case .nl: return "Nederlands"
        case .ru: return "Русский"
        }
    }

    public func resolvedCode(preferredLocalizations: [String] = Bundle.main.preferredLocalizations) -> String {
        switch self {
        case .en, .de, .fr, .it, .nl, .ru:
            return rawValue
        case .system:
            for tag in preferredLocalizations {
                let prefix = String(tag.prefix(2)).lowercased()
                if ["en", "de", "fr", "it", "nl", "ru"].contains(prefix) {
                    return prefix
                }
            }
            return "en"
        }
    }
}

/// Live in-app localization resolver backed by compiled `.lproj/Localizable.strings` and `.stringsdict`.
/// Switching `AppLanguage` takes effect immediately across SwiftUI views without restarting the app.
public struct L10n: @unchecked Sendable {
    public let language: AppLanguage
    public let languageCode: String
    public let bundle: Bundle
    public let locale: Locale

    public init(language: AppLanguage = .system, mainBundle: Bundle = .main) {
        self.language = language
        let code = language.resolvedCode(preferredLocalizations: mainBundle.preferredLocalizations)
        self.languageCode = code
        if let path = mainBundle.path(forResource: code, ofType: "lproj"),
           let localized = Bundle(path: path) {
            self.bundle = localized
        } else if let enPath = mainBundle.path(forResource: "en", ofType: "lproj"),
                  let enBundle = Bundle(path: enPath) {
            self.bundle = enBundle
        } else {
            self.bundle = mainBundle
        }
        self.locale = Locale(identifier: code)
    }

    public func s(_ key: String) -> String {
        bundle.localizedString(forKey: key, value: nil, table: nil)
    }

    public func f(_ key: String, _ args: CVarArg...) -> String {
        let format = s(key)
        return String(format: format, locale: locale, arguments: args)
    }

    public func plural(_ key: String, _ args: CVarArg...) -> String {
        let format = bundle.localizedString(forKey: key, value: nil, table: nil)
        return String(format: format, locale: locale, arguments: args)
    }

    public func formatBytes(_ bytes: Int64) -> String {
        let clamped = max(0, bytes)
        let gbThreshold: Int64 = 1_000_000_000
        if clamped >= gbThreshold {
            let gb = Double(clamped) / 1_000_000_000.0
            return f("ui_gb", gb)
        }
        let mb = Double(clamped) / 1_000_000.0
        if mb >= 0.1 || clamped == 0 {
            return f("ui_mb", mb)
        }
        return f("ui_mb", 0.1)
    }

    public func formatDate(_ epochMs: Int64) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(epochMs) / 1000.0)
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    public func formatDateTime(_ epochMs: Int64) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(epochMs) / 1000.0)
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    public func demoCopy() -> DemoCopy {
        DemoCopy(
            homePenName: s("demo_home"),
            travelPenName: s("demo_travel"),
            forestTitle: s("demo_forest"),
            spaceTitle: s("demo_space"),
            musicTitle: s("demo_music"),
            series: s("demo_series"),
            description: s("demo_description")
        )
    }

    public func productKindLabel(_ kind: ProductKind) -> String {
        switch kind {
        case .book: return s("kind_book")
        case .game: return s("kind_game")
        case .audio: return s("kind_audio")
        case .custom: return s("kind_custom")
        case .title: return s("kind_title")
        }
    }

    public func catalogLanguageName(_ lang: CatalogLanguage) -> String {
        switch lang {
        case .de: return s("catalog_language_de")
        case .fr: return s("catalog_language_fr")
        case .it: return s("catalog_language_it")
        case .nl: return s("catalog_language_nl")
        case .ru: return s("catalog_language_ru")
        }
    }

    func penLanguageName(_ raw: String?) -> String? {
        if let code = GmeLanguage.canonicalCode(raw) {
            if code == "en" { return s("ios_pen_language_en") }
            if let language = CatalogLanguage(rawValue: code.uppercased()) {
                return catalogLanguageName(language)
            }
        }
        guard let name = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            return nil
        }
        return name.prefix(1).uppercased() + name.dropFirst().lowercased()
    }

    func penLanguageLabel(_ raw: String?) -> String? {
        penLanguageName(raw).map { f("ios_pen_language_1_s", $0) }
    }

    public func catalogUnavailableMessage(_ languages: Set<CatalogLanguage>) -> String {
        let names = CatalogLanguage.allCases
            .filter { languages.contains($0) }
            .map(catalogLanguageName)
            .joined(separator: ", ")
        return plural("catalog_feeds_unavailable_1_s_2_d", names, languages.count)
    }

    public func themeLabel(_ pref: ThemePreference) -> String {
        switch pref {
        case .system: return s("more_theme_system")
        case .light: return s("more_theme_light")
        case .dark: return s("more_theme_dark")
        }
    }

    public func retentionLabel(_ ret: AudioRetention) -> String {
        switch ret {
        case .transferOnly: return s("label_transfer_only")
        case .keep: return s("label_keep_downloads")
        }
    }

    public func penSortLabel(_ sort: PenSort) -> String {
        switch sort {
        case .title: return s("label_title")
        case .largest: return s("pen_sort_largest")
        case .newest: return s("pen_sort_newest")
        case .oldest: return s("pen_sort_oldest")
        }
    }

    // MARK: - Live Localized Transfer Rendering

    public func transferTitle(_ item: TransferItem) -> String {
        if item.filename == "@selection" {
            return s("msg_selected_books")
        }
        return item.title
    }

    public func transferAction(_ item: TransferItem) -> String {
        guard let kind = item.actionKind else {
            return item.action
        }
        switch kind {
        case .download: return s("task_download")
        case .install: return s("task_install")
        case .switchLanguage: return s("ios_switch_audio_language")
        case .sync: return s("task_sync")
        case .remove: return s("task_remove")
        case .restore: return s("task_restore")
        case .installLocal: return s("ui_install_gme")
        }
    }

    public func transferStage(_ item: TransferItem) -> String {
        guard let info = item.stageInfo else {
            return item.stage
        }
        let base = stageText(info)
        if let idx = info.stepIndex, let total = info.stepTotal {
            return "\(idx)/\(total) · \(base)"
        }
        return base
    }

    public func transferError(_ item: TransferItem) -> String? {
        guard let code = item.errorCode else {
            return item.error
        }
        switch code {
        case .demoReadOnly:
            return s("ui_demo_readonly")
        case .penNotConnected, .penDisconnected:
            return s("error_the_pen_disconnected")
        case .serialUnavailable:
            return s("error_this_pen_s_serial_could_not_be_read_collection_sync_needs_a_recogniz")
        case .destinationChanged:
            return s("error_the_selected_pen_changed_review_the_destination_again")
        case .transferOnlyRequiresConnectedPen:
            return s("error_transfer_only_is_selected_connect_a_pen_and_choose_download_install")
        case .planChangedReviewAgain:
            return s("error_the_pen_inventory_or_selection_changed_review_the_plan_again")
        case .unresolvedConflicts:
            return s("sync_blocked_conflicts")
        case .insufficientPenSpace:
            return s("error_the_selected_books_do_not_fit_free_space_and_review_again")
        case .insufficientPhoneBackupSpace:
            return s("msg_the_phone_needs_more_space_for_a_backup_nothing_was_removed_from_the")
        case .insufficientPhoneAdaptationSpace:
            return s("ios_error_phone_space_for_language_adaptation")
        case .filenameAlreadyOnPen:
            return s("error_this_filename_is_already_on_the_pen_existing_files_are_preserved")
        case .audioLanguageCollision:
            return s("ios_other_audio_language_on_pen")
        case .destinationAppearedDuringTransfer:
            return s("error_this_filename_is_already_on_the_pen_existing_files_are_preserved")
        case .invalidLocalGmeFile:
            return s("error_choose_a_gme_file")
        case .localGmeTooLarge:
            return s("error_local_gme_too_large")
        case .localGmeHashChanged:
            return s("error_this_file_changed_since_the_scan_scan_again_before_removing_it")
        case .unsupportedCustomProductId:
            return s("error_unsupported_custom_product_id")
        case let .customProductIdInUse(id, existingName):
            return f("error_custom_product_in_use", id, existingName)
        case .protectedSupportFile:
            return s("error_shared_support_files_cannot_be_removed_here")
        case .fileChangedSinceScan:
            return s("error_this_file_changed_since_the_scan_scan_again_before_removing_it")
        case .readBackUnavailable:
            return s("error_could_not_verify_the_transferred_file")
        case .readBackHashMismatch:
            return s("error_read_back_hash_differs_from_the_phone_copy")
        case .renameRefused:
            return s("error_could_not_finalize_the_verified_file")
        case .backupVerificationFailed:
            return s("error_backup_verification_failed_nothing_was_removed")
        case .penOrFileChangedAfterBackup:
            return s("msg_the_pen_or_file_changed_the_backup_is_safe_the_file_was_not_removed")
        case .penFileChangedDuringBackup:
            return s("error_the_pen_file_changed_during_backup_it_was_not_removed")
        case .removalNotConfirmed:
            return s("error_removal_was_not_confirmed_the_phone_backup_is_safe_scan_again")
        case .unexpectedInventoryChangeAfterRemoval:
            return s("msg_other_inventory_changes_were_observed_the_phone_backup_is_safe_scan")
        case .phoneBackupChanged:
            return s("error_the_phone_backup_changed_it_was_not_restored")
        case .gmeChecksumMismatch:
            return s("error_gme_checksum_failed_file_may_be_incomplete_or_corrupt")
        case .gmeInvalidHeader:
            return s("error_not_a_recognized_gme_file")
        case .gmeUnexpectedSize:
            return s("error_file_size_does_not_match_the_catalog")
        case .gmeUnexpectedProductId:
            return s("error_product_id_does_not_match_the_catalog")
        case .gmeAdaptationSourceChanged:
            return s("ios_error_the_phone_copy_changed_before_language_adaptation")
        case .gmeAdaptationFailed:
            return s("ios_error_gme_language_adaptation_failed")
        case .httpStatus(let status):
            return f("error_publisher_data_unavailable_http_1_d", status)
        case .httpDisallowedUrl:
            return s("error_download_source_must_be_the_ravensburger_https_cdn")
        case .httpResponseTooLarge:
            return s("error_download_exceeded_the_expected_size")
        case .httpIncompleteDownload:
            return s("error_download_ended_before_all_bytes_arrived")
        }
    }

    public func transferRecentSubtitle(_ item: TransferItem) -> String {
        if let stage = item.stageInfo, stage.code == .languageSwitchInterruptedAfterRemoval {
            return stageText(stage)
        }
        switch item.state {
        case .failed:
            return transferError(item) ?? s("msg_operation_failed_reconnect_and_try_again")
        case .canceled:
            return s("ui_transfer_canceled")
        case .completed, .queued, .running:
            return transferStage(item)
        }
    }

    private func stageText(_ info: TransferStageInfo) -> String {
        switch info.code {
        case .preparing:
            return s("msg_preparing")
        case .downloading:
            return s("msg_downloading")
        case .downloadingTemporary:
            return s("msg_downloading_temporary_copy")
        case .checkingDownload:
            return s("msg_checking_download")
        case .checkingCachedFile:
            return s("msg_checking_cached_file")
        case .adaptingLanguage:
            return s("ios_msg_adapting_language")
        case .checkingBackup:
            return s("msg_checking_backup")
        case .checkingLocalFile:
            return s("msg_checking_local_file")
        case .copyingToPen:
            return s("msg_copying_to_pen")
        case .readingBackFromPen:
            return s("msg_reading_back_from_pen")
        case .savingPhoneBackup:
            return s("msg_saving_phone_backup")
        case .checkingPhoneBackup:
            return s("msg_checking_phone_backup")
        case .recheckingPenFile:
            return s("msg_rechecking_pen_file")
        case .removingFromPen:
            return s("msg_removing_from_pen")
        case .savedOffline:
            return f("msg_saved_offline_1_s_size_product_id_and_checksum_verified", info.detail ?? "")
        case .switchedLanguage:
            return s("ios_audio_language_switched")
        case .languageSwitchInterruptedAfterRemoval:
            return s("ios_audio_language_switch_interrupted_after_removal")
        case .installedVerified:
            return f("msg_installed_and_read_back_verified_1_s_unplug_and_tap_the_book_to_chec", info.detail ?? "")
        case .installedTemporaryDeleted:
            return f("msg_installed_and_verified_1_s_temporary_phone_copy_deleted", info.detail ?? "")
        case .installedDownloadDeleted:
            return s("msg_installed_and_verified_phone_download_deleted")
        case .installedCleanupFailed:
            return s("msg_installed_and_verified_phone_cleanup_failed_use_phone_storage")
        case .syncCompleted:
            return plural("msg_1_d_files_added_read_back_verified", info.count ?? 0)
        case .syncCompletedCleanupNeeded:
            return s("msg_books_added_and_verified_phone_cleanup_needed")
        case .removedWithBackup:
            return s("msg_removed_from_pen_a_verified_backup_is_saved_on_this_phone")
        case .restoredVerified:
            return s("msg_restored_and_read_back_verified_phone_backup_retained")
        case .canceled:
            return s("ui_transfer_canceled")
        }
    }
}

private struct L10nKey: EnvironmentKey {
    static let defaultValue = L10n(language: .system)
}

public extension EnvironmentValues {
    var l10n: L10n {
        get { self[L10nKey.self] }
        set { self[L10nKey.self] = newValue }
    }
}
