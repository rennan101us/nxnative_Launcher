import Foundation
import AppKit

extension AppViewModel {
    public static let availableLanguages: [(code: String, label: String)] = [
        ("auto", "Game Default"),
        ("en-US", "English (US)"),
        ("en-GB", "English (UK)"),
        ("ja", "Japanese"),
        ("pt-BR", "Portuguese (Brazil)"),
        ("es", "Spanish"),
        ("fr", "French"),
        ("de", "German"),
        ("it", "Italian"),
        ("zh-Hans", "Chinese (Simplified)"),
        ("ko", "Korean")
    ]

    public var appOutputDirectory: URL {
        if useCustomOutputFolder, let custom = customOutputFolder {
            return custom
        }
        if let lib = libraryFolder {
            return lib
        }
        if !defaultInstallPath.isEmpty {
            return URL(fileURLWithPath: defaultInstallPath).appendingPathComponent("Games")
        }
        return SystemDetector.shared.resolveRootDirectory().appendingPathComponent("Games")
    }

    var buildOutputDirectory: URL {
        repairOverrideOutputFolder ?? appOutputDirectory
    }

    public var availableDiskBytes: Int64? {
        BuildStorage(buildOutputDirectory, role: "Output").availableBytes
    }

    var buildStorageProblem: (title: String, description: String, isOutput: Bool)? {
        let targetBytes = (gameForPortModal ?? selectedGame)?.totalSizeBytes
        let requiredBytes = targetBytes.map { min($0, Int64.max - 300_000_000) + 300_000_000 }
        let output = BuildStorage(buildOutputDirectory, role: "Output", requiredBytes: requiredBytes)
        if output.problem == .insufficient, let targetBytes, let available = output.availableBytes {
            return (tr("build.disk_space_low"), tr("build.disk_space_short_desc",
                ByteCountFormatter.string(fromByteCount: targetBytes, countStyle: .file),
                ByteCountFormatter.string(fromByteCount: available, countStyle: .file)), true)
        }
        if let problem = output.problem {
            return (tr("build.storage_output_unavailable"),
                    tr(problem == .readOnly ? "build.storage_read_only" : "build.storage_unavailable_desc"), true)
        }

        // The engine sizes extraction on the staging volume using the actual files and reusable cache.
        let staging = BuildStorage(SystemDetector.shared.stagingDirectory, role: "Staging")
        if let problem = staging.problem {
            return (tr("build.storage_staging_unavailable"),
                    tr(problem == .readOnly ? "build.storage_read_only" : "build.storage_unavailable_desc"), false)
        }
        return nil
    }

    // MARK: - Modal Presentation & Navigation Guard
    public var isBuildErrorModalPresented: Bool {
        buildError != nil && !isBuilding
    }

    public var isAnyConfirmationDialogPresented: Bool {
        showHideConfirm ||
        showDeleteConfirm ||
        showRemoveConfirm ||
        showTrashConfirm ||
        showUninstallConfirm ||
        showCltInstallAlert
    }

    public var isAnyModalPresented: Bool {
        showControlsPlayerModal ||
        showControlsProfileModal ||
        showNewControllerProfileModal ||
        gameForPortModal != nil ||
        gameForSettingsSheet != nil ||
        isGameActionMenuPresented ||
        isBuildErrorModalPresented ||
        showAboutSheet ||
        showUpdateSheet ||
        showControlsGuideSheet ||
        showNxDeploymentBatchModal ||
        showInstallerSheet ||
        showRyujinxNotFoundSheet ||
        isAnyConfirmationDialogPresented ||
        (NSApp.keyWindow?.attachedSheet != nil) ||
        (NSApp.modalWindow != nil)
    }

    public var shouldShowProvisioningHeaderPill: Bool {
        guard !isShowingOnboarding else { return false }
        let isActiveTask = isInstallingDependency ||
            isCloningRepository ||
            (isProvisioningBusy && !provisioningStatus.isEmpty)
        if isActiveTask { return true }
        let needsClt = !prerequisites.xcode.isAvailable &&
            !prerequisites.allSatisfied(for: selectedOnboardingPlatforms) &&
            provisioningStatus == tr("provisioning.needs_clt")
        return needsClt
    }

    public var isNavigationHotkeysEnabled: Bool {
        !isAnyModalPresented && !isTextInputActive
    }

    public var hasHiddenGames: Bool {
        !hiddenGamePaths.isEmpty
    }

    public var hiddenGamesCount: Int {
        hiddenGamePaths.count
    }

    public var hasRemovedGames: Bool {
        !removedGamePaths.isEmpty
    }

    public var removedGamesCount: Int {
        removedGamePaths.count
    }

    public var macLibraryGames: [PortedGame] {
        libraryGames.filter { $0.isPlayableLocally }
    }

    public var switch1LibraryGames: [PortedGame] {
        libraryGames.filter { $0.platform == .macApp && !$0.isSwitch2 }
    }

    public var switch2LibraryGames: [PortedGame] {
        libraryGames.filter { $0.isSwitch2 }
    }

    public var iosLibraryGames: [PortedGame] {
        libraryGames.filter { $0.platform == .ios }
    }

    public var nonSwitchLibraryGames: [PortedGame] {
        libraryGames.filter { $0.platform == .nonSwitch }
    }

}
