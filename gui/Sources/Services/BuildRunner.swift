import Foundation

public protocol BuildRunnerDelegate: AnyObject {
    func buildRunner(_ runner: BuildRunner, didProduceLog entry: LogEntry)
    func buildRunner(_ runner: BuildRunner, didUpdateStage stage: String, index: Int, total: Int)
    func buildRunner(_ runner: BuildRunner, didUpdateStep step: String)
    func buildRunner(_ runner: BuildRunner, didUpdateProgress fraction: Double?, doneBytes: Double?, totalBytes: Double?, etaSeconds: Double?)
    func buildRunner(_ runner: BuildRunner, didEndStage stage: String, index: Int, ok: Bool, elapsed: Double?, summary: String?)
    func buildRunner(_ runner: BuildRunner, didFinishSuccess outputPath: String?)
    func buildRunner(_ runner: BuildRunner, didFinishWithError error: String)
}

public final class BuildRunner {
    private var process: Process?
    private var stdoutPipe: Pipe?
    private var stderrPipe: Pipe?
    private var isCancelled = false
    private var lastReportedError: String? = nil
    
    public weak var delegate: BuildRunnerDelegate?
    
    public init() {}
    
    public var isRunning: Bool {
        process?.isRunning ?? false
    }
    
    public struct CommandConfiguration {
        public let arguments: [String]
        public let defaultOutDir: URL
        public let expectedOutPath: String?
        public let configNotices: [String]
    }

    /// Resolves CLI arguments and output/work paths for `build_ipa_from_nsp.py` or `port_android.py`.
    public static func buildCommandConfiguration(
        scriptPath: String,
        gameDirectory: URL,
        prodKeysPath: String,
        platform: TargetPlatform,
        customOutputFolder: URL?,
        stagingWorkDirectory: URL? = nil,
        appName: String?,
        bundleId: String?,
        language: String?,
        showFps: Bool,
        keepExtracted: Bool,
        surveyOnly: Bool,
        romfsSeparate: Bool = false,
        allowOtherMetal: Bool = true
    ) -> CommandConfiguration {
        let fm = FileManager.default
        var isGameDirDirectory: ObjCBool = false
        _ = fm.fileExists(atPath: gameDirectory.path, isDirectory: &isGameDirDirectory)

        let hasNupInDir = isGameDirDirectory.boolValue &&
            ((try? fm.contentsOfDirectory(at: gameDirectory, includingPropertiesForKeys: nil)
                .contains { $0.pathExtension.lowercased() == "nup" && !$0.lastPathComponent.hasPrefix("._") }) == true)
        let isDump = gameDirectory.pathExtension.lowercased() == "nup" ||
                     hasNupInDir ||
                     fm.fileExists(atPath: gameDirectory.appendingPathComponent("base/exefs/main.npdm").path) ||
                     fm.fileExists(atPath: gameDirectory.appendingPathComponent("exefs/main.npdm").path) ||
                     fm.fileExists(atPath: gameDirectory.appendingPathComponent("updates").path)

        var arguments: [String] = [
            scriptPath,
            gameDirectory.path,
            "--progress", "json"
        ]
        var notices: [String] = []

        if !isDump && !prodKeysPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            arguments.append(contentsOf: ["-k", prodKeysPath])
        }

        let defaultOutDir = isGameDirDirectory.boolValue ? gameDirectory : gameDirectory.deletingLastPathComponent()
        let outDir = customOutputFolder ?? defaultOutDir
        var expectedOutPath: String? = nil

        if platform == .android {
            arguments.append(contentsOf: ["-o", outDir.path])
            if let name = appName, !name.trimmingCharacters(in: .whitespaces).isEmpty {
                arguments.append(contentsOf: ["--app-name", name.trimmingCharacters(in: .whitespaces)])
            }
            if let lang = language, lang != "auto", !lang.isEmpty {
                arguments.append(contentsOf: ["-l", lang])
            }
            if showFps {
                arguments.append("--fps60")
            }
        } else {
            switch platform {
            case .ios:
                arguments.append(contentsOf: ["--platform", "ios"])
            case .macApp, .nonSwitch:
                arguments.append(contentsOf: ["--platform", "mac-app"])
            case .android:
                break
            }

            if let workDir = stagingWorkDirectory {
                arguments.append(contentsOf: ["--work-dir", workDir.path])
            }

            let rawName = (appName?.isEmpty == false ? appName! : gameDirectory.deletingPathExtension().lastPathComponent)
                .replacingOccurrences(of: "\\[[^\\]]+\\]", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanName = rawName.isEmpty ? "Game" : rawName
            let ext = (platform == .macApp ? ".app" : ".ipa")
            let outPath = outDir.appendingPathComponent(cleanName + ext).path
            expectedOutPath = outPath
            arguments.append(contentsOf: ["-o", outPath])

            if let name = appName, !name.trimmingCharacters(in: .whitespaces).isEmpty {
                arguments.append(contentsOf: ["--app-name", name.trimmingCharacters(in: .whitespaces)])
            }

            if let bid = bundleId, !bid.trimmingCharacters(in: .whitespaces).isEmpty {
                arguments.append(contentsOf: ["--bundle-id", bid.trimmingCharacters(in: .whitespaces)])
            }

            if let lang = language, lang != "auto", !lang.isEmpty {
                arguments.append(contentsOf: ["-l", lang])
            }

            if showFps {
                arguments.append("--show-fps")
            } else {
                arguments.append("--no-show-fps")
            }

            let shouldSeparateRomfs = (platform == .ios && romfsSeparate)
            if shouldSeparateRomfs {
                arguments.append(contentsOf: ["--romfs", "separate"])
                // --romfs separate strictly requires --keep-extracted (build_ipa_from_nsp.py:2222)
                arguments.append("--keep-extracted")
                notices.append("[Config] RomFS separate mode enabled: preserving extracted image for device transfer (--keep-extracted enforced).")
            } else if platform == .macApp {
                // Mac App runs natively from extracted engine files (build_ipa_from_nsp.py:2216)
                arguments.append("--keep-extracted")
                if !keepExtracted {
                    notices.append("[Config] Mac App runs directly from extracted game assets: enforcing --keep-extracted.")
                }
            } else {
                if keepExtracted {
                    arguments.append("--keep-extracted")
                } else {
                    arguments.append("--no-keep-extracted")
                    notices.append("[Config] Intermediate extracted files will be cleaned up upon completion (--no-keep-extracted).")
                }
            }

            if surveyOnly {
                arguments.append("--survey-only")
            }

            if allowOtherMetal {
                arguments.append("--allow-other-metal")
                notices.append("[Config] Allowing current Xcode Metal compiler version (--allow-other-metal).")
            }
        }

        return CommandConfiguration(
            arguments: arguments,
            defaultOutDir: defaultOutDir,
            expectedOutPath: expectedOutPath,
            configNotices: notices
        )
    }

    public func startBuild(
        nxnativePath: String,
        gameDirectory: URL,
        prodKeysPath: String,
        platform: TargetPlatform,
        customOutputFolder: URL?,
        stagingWorkDirectory: URL? = nil,
        temporaryInputRoot: URL? = nil,
        appName: String?,
        bundleId: String?,
        language: String?,
        showFps: Bool,
        keepExtracted: Bool,
        surveyOnly: Bool,
        romfsSeparate: Bool = false,
        allowOtherMetal: Bool = true,
        isOcarinaOfTime: Bool = false
    ) {
        var launched = false
        defer {
            if !launched, let temporaryInputRoot {
                try? FileManager.default.removeItem(at: temporaryInputRoot)
            }
        }
        guard !isRunning else { return }
        isCancelled = false
        lastReportedError = nil
        
        let scriptRelative = (platform == .android) ? "scripts/port_android.py" : "scripts/build_ipa_from_nsp.py"
        let scriptPath = URL(fileURLWithPath: nxnativePath)
            .appendingPathComponent(scriptRelative)
            .standardized.path
        
        guard FileManager.default.fileExists(atPath: scriptPath) else {
            delegate?.buildRunner(self, didFinishWithError: "Build script not found at: \(scriptPath)")
            return
        }
        
        let tempDirectory = SystemDetector.shared.stagingDirectory.appendingPathComponent(".tmp", isDirectory: true)
        guard BuildStorage(tempDirectory, role: "Staging").problem == nil else {
            delegate?.buildRunner(self, didFinishWithError: L10n.t("build.storage_staging_unavailable"))
            return
        }
        do {
            try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        } catch {
            delegate?.buildRunner(self, didFinishWithError: error.localizedDescription)
            return
        }

        // Ensure engine patches (60 FPS, allocators, shader fallback; OoT hooks isolated to 0400486024DEC000) are applied
        if platform != .android {
            PatchService.shared.applyPatchesIfNeeded(nxnativePath: nxnativePath, includeOotPatches: isOcarinaOfTime) { [weak self] message, isSuccess in
                guard let self = self else { return }
                self.delegate?.buildRunner(self, didProduceLog: LogEntry(level: isSuccess ? .success : .info, message: message))
            }
        }
        
        // Determina caminho do python usando deteccao centralizada e estavel
        let pythonPath = SystemDetector.findBestPythonPath()
        let effectivePlatform: TargetPlatform = platform

        let cmdConfig = Self.buildCommandConfiguration(
            scriptPath: scriptPath,
            gameDirectory: gameDirectory,
            prodKeysPath: prodKeysPath,
            platform: effectivePlatform,
            customOutputFolder: customOutputFolder,
            stagingWorkDirectory: stagingWorkDirectory,
            appName: appName,
            bundleId: bundleId,
            language: language,
            showFps: showFps,
            keepExtracted: keepExtracted,
            surveyOnly: surveyOnly,
            romfsSeparate: romfsSeparate,
            allowOtherMetal: allowOtherMetal
        )
        let arguments = cmdConfig.arguments
        let defaultOutDir = cmdConfig.defaultOutDir
        let expectedOutPath = cmdConfig.expectedOutPath
        for notice in cmdConfig.configNotices {
            delegate?.buildRunner(self, didProduceLog: LogEntry(level: .info, message: notice))
        }
        
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: pythonPath)
        proc.arguments = arguments
        proc.currentDirectoryURL = URL(fileURLWithPath: nxnativePath)
        
        // Augmented PATH ensuring bundled tools, bundled python, and system tools are available
        var env = ProcessInfo.processInfo.environment
        let brewPaths = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        let basePaths = env["PATH"] != nil ? "\(brewPaths):\(env["PATH"]!)" : brewPaths
        env["PATH"] = BundledTools.augmentedPath(base: basePaths, python: pythonPath)
        env["PYTHONUNBUFFERED"] = "1"
        env["DM_UPDATE_PROFILE_TABLES"] = "1"
        let tempDirPath = tempDirectory.path
        env["TMPDIR"] = tempDirPath
        env["TEMP"] = tempDirPath
        env["TMP"] = tempDirPath
        env["NXNATIVE_DATA_DIR"] = SystemDetector.shared.appSupportDirectory.path
        for (k, v) in BundledTools.environment(for: pythonPath) {
            env[k] = v
        }
        proc.environment = env
        
        let stdout = Pipe()
        let stderr = Pipe()
        proc.standardOutput = stdout
        proc.standardError = stderr
        
        self.process = proc
        self.stdoutPipe = stdout
        self.stderrPipe = stderr
        
        delegate?.buildRunner(self, didProduceLog: LogEntry(level: .info, message: "Starting: \(pythonPath) \(arguments.joined(separator: " "))"))
        
        // Read stdout
        let stdoutHandle = stdout.fileHandleForReading
        stdoutHandle.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let self = self else { return }
            self.processOutputData(data, isError: false)
        }
        
        // Leitura de stderr
        let stderrHandle = stderr.fileHandleForReading
        stderrHandle.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let self = self else { return }
            self.processOutputData(data, isError: true)
        }
        
        proc.terminationHandler = { [weak self] p in
            let inputCleanupWarning = temporaryInputRoot.flatMap {
                Self.finishTemporaryInputs($0, gameDirectory: gameDirectory, workDirectory: stagingWorkDirectory)
            }
            guard let self = self else { return }
            stdoutHandle.readabilityHandler = nil
            stderrHandle.readabilityHandler = nil
            UpdateCheckerService.shared.isBuildActive = false
            
            DispatchQueue.main.async {
                if let inputCleanupWarning {
                    self.delegate?.buildRunner(self, didProduceLog: LogEntry(level: .warning, message: inputCleanupWarning))
                }
                if self.isCancelled {
                    self.delegate?.buildRunner(self, didFinishWithError: "Build cancelled by user.")
                } else if p.terminationStatus == 0 {
                    let outPath = self.resolveFinalOutputPath(gameDir: defaultOutDir, customOut: customOutputFolder, platform: effectivePlatform, expectedOutPath: expectedOutPath)
                    self.delegate?.buildRunner(self, didFinishSuccess: outPath)
                } else {
                    if let specificError = self.lastReportedError, !specificError.isEmpty {
                        self.delegate?.buildRunner(self, didFinishWithError: specificError)
                    } else {
                        self.delegate?.buildRunner(self, didFinishWithError: "Process exited with error (code: \(p.terminationStatus)). Check logs for details.")
                    }
                }
            }
        }
        
        do {
            UpdateCheckerService.shared.isBuildActive = true
            try proc.run()
            launched = true
        } catch {
            UpdateCheckerService.shared.isBuildActive = false
            delegate?.buildRunner(self, didFinishWithError: "Failed to start build process: \(error.localizedDescription)")
        }
    }
    
    static func finishTemporaryInputs(_ root: URL, gameDirectory: URL, workDirectory: URL?) -> String? {
        let fm = FileManager.default
        do {
            // Older engines leave diagnostic surveys beside the input files.
            if let staging = workDirectory?.deletingLastPathComponent() {
                let entries = try fm.contentsOfDirectory(at: gameDirectory, includingPropertiesForKeys: [.isDirectoryKey])
                for survey in entries where survey.lastPathComponent.hasSuffix("_survey") {
                    guard try survey.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else { continue }
                    var target = staging.appendingPathComponent(survey.lastPathComponent, isDirectory: true)
                    if fm.fileExists(atPath: target.path) {
                        target = staging.appendingPathComponent("\(root.lastPathComponent)-\(survey.lastPathComponent)", isDirectory: true)
                    }
                    try fm.moveItem(at: survey, to: target)
                }
            }
            try fm.removeItem(at: root)
            return nil
        } catch {
            return "Could not finish temporary input cleanup at \(root.path): \(error.localizedDescription)"
        }
    }

    public func cancel() {
        guard isRunning else { return }
        isCancelled = true
        UpdateCheckerService.shared.isBuildActive = false
        delegate?.buildRunner(self, didProduceLog: LogEntry(level: .warning, message: "Cancelling build process..."))
        process?.terminate()
    }
    
    private var stdoutBuffer = ""
    private var stderrBuffer = ""
    private let decoder = JSONDecoder()
    
    private func processOutputData(_ data: Data, isError: Bool) {
        guard let text = String(data: data, encoding: .utf8) else { return }
        
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if isError {
                self.stderrBuffer += text
                while let newlineRange = self.stderrBuffer.range(of: "\n") {
                    let line = String(self.stderrBuffer[..<newlineRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                    self.stderrBuffer.removeSubrange(..<newlineRange.upperBound)
                    if !line.isEmpty {
                        self.handleOutputLine(line, isError: true)
                    }
                }
            } else {
                self.stdoutBuffer += text
                while let newlineRange = self.stdoutBuffer.range(of: "\n") {
                    let line = String(self.stdoutBuffer[..<newlineRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                    self.stdoutBuffer.removeSubrange(..<newlineRange.upperBound)
                    if !line.isEmpty {
                        self.handleOutputLine(line, isError: false)
                    }
                }
            }
        }
    }
    
    private func handleOutputLine(_ line: String, isError: Bool) {
        if line.hasPrefix("{") && line.hasSuffix("}"),
           let jsonData = line.data(using: .utf8),
           let event = try? decoder.decode(ProgressEvent.self, from: jsonData) {
            
            switch event.ev {
            case "stage":
                let stageName = event.name ?? "Processing"
                let k = event.k ?? 1
                let n = event.n ?? 1
                delegate?.buildRunner(self, didUpdateStage: stageName, index: k, total: n)
                if let step = event.step, !step.isEmpty {
                    delegate?.buildRunner(self, didUpdateStep: step)
                }
                delegate?.buildRunner(self, didProduceLog: LogEntry(level: .step, message: "[\(k)/\(n)] \(stageName)"))
                
            case "step":
                if let step = event.step {
                    delegate?.buildRunner(self, didUpdateStep: step)
                    delegate?.buildRunner(self, didProduceLog: LogEntry(level: .info, message: "↳ \(step)"))
                }
                
            case "progress":
                delegate?.buildRunner(self, didUpdateProgress: event.frac, doneBytes: event.done, totalBytes: event.total, etaSeconds: event.eta)
                
            case "stage_end":
                let ok = event.ok ?? true
                let name = event.name ?? ""
                let summary = event.summary ?? ""
                let k = event.k ?? 1
                delegate?.buildRunner(self, didEndStage: name, index: k, ok: ok, elapsed: event.elapsed, summary: summary)
                let msg = ok ? "[OK] \(name) completed \(summary)" : "[FAIL] \(name) failed \(summary)"
                delegate?.buildRunner(self, didProduceLog: LogEntry(level: ok ? .success : .error, message: msg))
                
            case "say":
                if let msg = event.msg {
                    let isRed = msg.hasPrefix("[RED]")
                    if isRed {
                        let cleanMsg = String(msg.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !cleanMsg.isEmpty {
                            self.lastReportedError = cleanMsg
                        }
                    }
                    delegate?.buildRunner(self, didProduceLog: LogEntry(level: isRed ? .error : .info, message: msg))
                }
                
            default:
                break
            }
        } else {
            let level: LogLevel = isError ? .error : .info
            delegate?.buildRunner(self, didProduceLog: LogEntry(level: level, message: line))
        }
    }
    
    private func resolveFinalOutputPath(gameDir: URL, customOut: URL?, platform: TargetPlatform, expectedOutPath: String?) -> String {
        let fm = FileManager.default
        if let expected = expectedOutPath, fm.fileExists(atPath: expected) {
            return expected
        }
        let searchDir = customOut ?? gameDir
        let ext: String
        switch platform {
        case .android:
            ext = "apk"
        case .macApp, .nonSwitch:
            ext = "app"
        case .ios:
            ext = "ipa"
        }
        
        // Search for newly generated file in destination folder
        if let items = try? fm.contentsOfDirectory(at: searchDir, includingPropertiesForKeys: [.contentModificationDateKey]) {
            let matching = items.filter { $0.pathExtension.lowercased() == ext }
                .sorted {
                    let date1 = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date.distantPast
                    let date2 = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date.distantPast
                    return date1 > date2
                }
            if let first = matching.first {
                return first.path
            }
        }
        
        return searchDir.path
    }
}
