import Foundation

/// Safe, deterministic account slug generator (`[a-z0-9-]`, max 32 chars, collision-deduped).
public enum AccountSlug {
    public static let maxLength = 32
    public static let fallbackSlug = "account"

    /// Converts an arbitrary label (e.g., email or display name) into a safe `[a-z0-9-]` slug
    /// of at most 32 characters, deduplicating against `existingIds` with `-2`, `-3`, etc.
    public static func slugify(_ label: String, existingIds: Set<String> = []) -> String {
        let base = sanitize(label)
        if !existingIds.contains(base) {
            return base
        }

        var suffix = 2
        while true {
            let suffixStr = "-\(suffix)"
            let allowedBaseLen = max(1, maxLength - suffixStr.count)
            var prefix = String(base.prefix(allowedBaseLen))
            while prefix.hasSuffix("-") {
                prefix.removeLast()
            }
            if prefix.isEmpty {
                prefix = String(fallbackSlug.prefix(allowedBaseLen))
            }
            let candidate = prefix + suffixStr
            if !existingIds.contains(candidate) {
                return candidate
            }
            suffix += 1
        }
    }

    private static func sanitize(_ raw: String) -> String {
        let lower = raw.lowercased()
        var out = ""
        out.reserveCapacity(min(lower.count, maxLength))
        var lastWasDash = false

        for scalar in lower.unicodeScalars {
            let isAsciiLower = scalar.value >= 97 && scalar.value <= 122
            let isAsciiDigit = scalar.value >= 48 && scalar.value <= 57
            if isAsciiLower || isAsciiDigit {
                out.unicodeScalars.append(scalar)
                lastWasDash = false
            } else if !out.isEmpty && !lastWasDash {
                out.append("-")
                lastWasDash = true
            }
        }

        while out.hasSuffix("-") {
            out.removeLast()
        }

        if out.count > maxLength {
            out = String(out.prefix(maxLength))
            while out.hasSuffix("-") {
                out.removeLast()
            }
        }

        return out.isEmpty ? fallbackSlug : out
    }
}

/// Errors produced when building an isolated terminal login plan.
public enum ProfileLoginError: Error, Equatable, LocalizedError, Sendable {
    case unsupportedProvider(ProviderKind)

    public var errorDescription: String? {
        switch self {
        case .unsupportedProvider(.antigravity):
            return "Antigravity uses a single local login per host and does not support isolated multi-profile login. Sign in directly with the Antigravity CLI."
        case .unsupportedProvider(let provider):
            return "Provider '\(provider.rawValue)' does not support isolated terminal profile login."
        }
    }
}

/// Isolated profile directory and one-shot zsh login script for adding a Claude or Codex account.
public struct ProfileLoginPlan: Equatable, Hashable, Sendable {
    public let provider: ProviderKind
    public let slug: String
    public let accountId: String
    public let profileDir: String
    public let completionMarkerPath: String
    public let envVarName: String
    public let loginCommand: String
    public let scriptContents: String

    public init(
        provider: ProviderKind,
        slug: String,
        accountId: String,
        profileDir: String,
        completionMarkerPath: String? = nil,
        envVarName: String,
        loginCommand: String,
        scriptContents: String
    ) {
        self.provider = provider
        self.slug = slug
        self.accountId = accountId
        self.profileDir = profileDir
        self.completionMarkerPath = completionMarkerPath ?? "\(profileDir)/.vapor-login-complete"
        self.envVarName = envVarName
        self.loginCommand = loginCommand
        self.scriptContents = scriptContents
    }

    /// Builds an isolated profile login plan for Claude or Codex.
    /// Rejects Antigravity and unknown providers with `ProfileLoginError.unsupportedProvider`.
    public static func build(
        provider: ProviderKind,
        label: String,
        homeDirectory: String,
        existingIds: Set<String> = []
    ) throws -> ProfileLoginPlan {
        let envVarName: String
        let loginCommand: String
        switch provider {
        case .claude:
            envVarName = "CLAUDE_CONFIG_DIR"
            loginCommand = "claude login"
        case .codex:
            envVarName = "CODEX_HOME"
            loginCommand = "codex login"
        case .antigravity, .unknown:
            throw ProfileLoginError.unsupportedProvider(provider)
        }

        // Normalize existingIds so both bare slugs and "<provider>:<slug>" forms prevent collisions.
        let prefix = "\(provider.rawValue):"
        var existingSlugs = Set<String>()
        for id in existingIds {
            if id.hasPrefix(prefix) {
                existingSlugs.insert(String(id.dropFirst(prefix.count)))
            } else {
                existingSlugs.insert(id)
            }
        }

        let slug = AccountSlug.slugify(label, existingIds: existingSlugs)
        let normalizedHome = homeDirectory.hasSuffix("/")
            ? String(homeDirectory.dropLast())
            : homeDirectory
        let profileDir = "\(normalizedHome)/.config/vapor/profiles/\(provider.rawValue)/\(slug)"
        let markerPath = "\(profileDir)/.vapor-login-complete"
        let quotedDir = shellSingleQuote(profileDir)
        let quotedMarker = shellSingleQuote(markerPath)

        let script = """
        #!/bin/zsh -l
        trap 'rm -f "$0"' EXIT
        mkdir -p \(quotedDir)
        rm -f \(quotedMarker)
        export \(envVarName)=\(quotedDir)
        if \(loginCommand); then
          touch \(quotedMarker)
          printf '\\n✓ Signed in — Vapor added this account automatically.\\n'
          sleep 1
        fi
        """

        return ProfileLoginPlan(
            provider: provider,
            slug: slug,
            accountId: "\(provider.rawValue):\(slug)",
            profileDir: profileDir,
            completionMarkerPath: markerPath,
            envVarName: envVarName,
            loginCommand: loginCommand,
            scriptContents: script + "\n"
        )
    }

    /// Reads an optional human-friendly email or username written by `claude login` or `codex login`
    /// inside `profileDir` so users don't even have to type a label before signing in.
    public static func extractDiscoveredIdentity(profileDir: String, provider: ProviderKind) -> String? {
        let fm = FileManager.default
        if provider == .claude {
            let claudeJSON = "\(profileDir)/.claude.json"
            if let data = fm.contents(atPath: claudeJSON),
               let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let oauth = root["oauthAccount"] as? [String: Any] {
                if let email = oauth["emailAddress"] as? String, !email.isEmpty {
                    return email
                }
                if let name = oauth["displayName"] as? String, !name.isEmpty {
                    return name
                }
            }
        }
        return nil
    }

    /// Escapes a string safely for single-quoted zsh/sh literals.
    public static func shellSingleQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// Human-friendly account label cleanup (removes noisy internal `(local)` / `(default)` suffixes).
public enum AccountDisplayFormatter {
    public static func cleanLabel(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in [" (local)", " (default)"] {
            if trimmed.lowercased().hasSuffix(suffix) {
                let stripped = String(trimmed.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
                if !stripped.isEmpty {
                    return stripped
                }
            }
        }
        return trimmed
    }

    public static func isSystemLogin(_ raw: String) -> Bool {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.hasSuffix(" (local)") || lower.hasSuffix(" (default)")
    }
}

/// Fixed-path local `vapord` discovery and macOS App Translocation / DMG mount detection.
public enum LocalDaemonDiscovery {
    public static let installCommand = "curl -fsSL https://raw.githubusercontent.com/hraness/vapor/main/scripts/install.sh | sh"

    /// Self-deleting zsh script launched in Terminal.app to install `vapor` & `vapord`.
    public static func installScript() -> String {
        """
        #!/bin/zsh -l
        trap 'rm -f "$0"' EXIT
        echo "Installing Vapor daemon (vapord)..."
        \(installCommand)
        """ + "\n"
    }

    /// Ordered fixed candidate paths for a locally installed `vapord` binary.
    public static func candidatePaths(homeDirectory: String) -> [String] {
        let normalizedHome = homeDirectory.hasSuffix("/")
            ? String(homeDirectory.dropLast())
            : homeDirectory
        return [
            "\(normalizedHome)/.local/bin/vapord",
            "/opt/homebrew/bin/vapord",
            "/usr/local/bin/vapord",
        ]
    }

    /// Returns the first executable candidate path, or `nil` if none exist.
    public static func findExecutable(
        homeDirectory: String,
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> String? {
        candidatePaths(homeDirectory: homeDirectory).first(where: isExecutable)
    }

    /// Detects whether the app bundle is running from a mounted DMG (`/Volumes/...`)
    /// or macOS Gatekeeper App Translocation (`/AppTranslocation/...`).
    public static func isTranslocatedOrDMG(bundlePath: String) -> Bool {
        if bundlePath.hasPrefix("/Volumes/") {
            return true
        }
        if bundlePath.contains("/AppTranslocation/") {
            return true
        }
        return false
    }
}

/// Fixed-path local `vapor-browser` discovery and 1-click Terminal installer script.
public enum LocalBrowserDiscovery {
    public static let defaultBaseURL = URL(string: "http://127.0.0.1:7846")!

    public static let installCommand = "curl -fsSL https://raw.githubusercontent.com/hraness/vapor-browser/main/scripts/install.sh | sh -s -- --from-release --vapor-plugin && ~/.local/bin/vapor-browser service install"

    /// Ordered fixed candidate `.app` bundle paths for `VaporBrowser.app`.
    public static func candidateAppPaths(homeDir: String) -> [String] {
        let normalizedHome = normalizeHome(homeDir)
        return [
            "\(normalizedHome)/Applications/VaporBrowser.app",
            "/Applications/VaporBrowser.app",
        ]
    }

    /// Ordered fixed candidate executable paths for `vapor-browser`.
    /// Prefers a helper bundled inside `Vapor.app/Contents/Helpers/VaporBrowser.app` when present.
    public static func candidateBinaryPaths(homeDir: String, bundlePath: String? = nil) -> [String] {
        let normalizedHome = normalizeHome(homeDir)
        var paths: [String] = []
        if let bundlePath, !bundlePath.isEmpty {
            let normalizedBundle = normalizeHome(bundlePath)
            paths.append("\(normalizedBundle)/Contents/Helpers/VaporBrowser.app/Contents/MacOS/vapor-browser")
        }
        paths.append(contentsOf: [
            "\(normalizedHome)/Applications/VaporBrowser.app/Contents/MacOS/vapor-browser",
            "/Applications/VaporBrowser.app/Contents/MacOS/vapor-browser",
            "\(normalizedHome)/.local/bin/vapor-browser",
            "/opt/homebrew/bin/vapor-browser",
        ])
        return paths
    }

    /// Returns the first executable `vapor-browser` binary path, or `nil` if not installed.
    public static func findExecutable(
        homeDir: String,
        bundlePath: String? = nil,
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> String? {
        candidateBinaryPaths(homeDir: homeDir, bundlePath: bundlePath).first(where: isExecutable)
    }

    /// Self-deleting zsh script launched in Terminal.app via `TerminalLauncher` to install Vapor Browser.
    public static func installScript() -> String {
        """
        #!/bin/zsh -l
        trap 'rm -f "$0"' EXIT
        echo "Installing Vapor Browser..."
        \(installCommand)
        """ + "\n"
    }

    private static func normalizeHome(_ homeDir: String) -> String {
        homeDir.hasSuffix("/") ? String(homeDir.dropLast()) : homeDir
    }
}

/// Fixed-path discovery and manifest provisioning for bundled/local Vapor plugins
/// such as `vapor-plugin-claude-reset`.
public enum LocalPluginDiscovery {
    public static let claudeResetPluginName = "claude-reset"
    public static let browserPluginName = "browser"

    /// Health state of a `plugin.toml` manifest on disk.
    public enum ManifestHealth: Equatable, Sendable {
        case missing
        case ok(executablePath: String)
        case stale(executablePath: String)
        case translocated(executablePath: String)

        public var summaryLabel: String {
            switch self {
            case .missing: return "missing"
            case .ok: return "ok"
            case .stale: return "stale"
            case .translocated: return "translocated"
            }
        }

        public var needsRepair: Bool {
            switch self {
            case .ok: return false
            case .missing, .stale, .translocated: return true
            }
        }
    }

    /// Path to the `vapord` plugin manifest for `claude-reset`.
    public static func claudeResetManifestPath(homeDir: String) -> String {
        let normalizedHome = normalizePath(homeDir)
        return "\(normalizedHome)/.config/vapor/plugins/\(claudeResetPluginName)/plugin.toml"
    }

    /// Path to the `vapord` plugin manifest for `browser`.
    public static func browserManifestPath(homeDir: String) -> String {
        let normalizedHome = normalizePath(homeDir)
        return "\(normalizedHome)/.config/vapor/plugins/\(browserPluginName)/plugin.toml"
    }

    /// Inspects a `plugin.toml` manifest on disk to verify its `command` executable
    /// exists, is executable, and does not point into a DMG or AppTranslocation path.
    public static func inspectManifest(
        atPath path: String,
        readContents: (String) -> String? = { try? String(contentsOfFile: $0, encoding: .utf8) },
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> ManifestHealth {
        guard let contents = readContents(path) else {
            return .missing
        }
        guard let commandPath = extractFirstCommandPath(from: contents), !commandPath.isEmpty else {
            return .stale(executablePath: "")
        }
        if LocalDaemonDiscovery.isTranslocatedOrDMG(bundlePath: commandPath) {
            return .translocated(executablePath: commandPath)
        }
        // Absolute path: verify executable directly. Bare binary names rely on PATH.
        if commandPath.hasPrefix("/") {
            return isExecutable(commandPath) ? .ok(executablePath: commandPath) : .stale(executablePath: commandPath)
        }
        return .ok(executablePath: commandPath)
    }

    /// Extracts the first string element from `command = ["...", ...]`.
    public static func extractFirstCommandPath(from manifestContents: String) -> String? {
        for rawLine in manifestContents.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("command"),
                  let bracketStart = line.firstIndex(of: "["),
                  let firstQuote = line[bracketStart...].firstIndex(of: "\"") else {
                continue
            }
            let afterFirst = line.index(after: firstQuote)
            var result = ""
            var escaping = false
            for ch in line[afterFirst...] {
                if escaping {
                    result.append(ch)
                    escaping = false
                } else if ch == "\\" {
                    escaping = true
                } else if ch == "\"" {
                    return result
                } else {
                    result.append(ch)
                }
            }
        }
        return nil
    }

    /// Renders a valid `plugin.toml` manifest wiring `vapor-browser` MCP to `executablePath`.
    public static func renderBrowserManifest(executablePath: String) -> String {
        let escaped = executablePath
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return """
        name = "browser"
        command = ["\(escaped)", "mcp"]
        mode = "mcp"
        enabled = true
        """ + "\n"
    }

    /// Ordered fixed candidate executable paths for `vapor-plugin-claude-reset`.
    /// Prefers the helper bundled inside `Vapor.app/Contents/Helpers/VaporClaudeReset.app`.
    public static func candidateClaudeResetPaths(homeDir: String, bundlePath: String? = nil) -> [String] {
        let normalizedHome = normalizePath(homeDir)
        var paths: [String] = []
        if let bundlePath, !bundlePath.isEmpty {
            let normalizedBundle = normalizePath(bundlePath)
            paths.append("\(normalizedBundle)/Contents/Helpers/VaporClaudeReset.app/Contents/MacOS/vapor-plugin-claude-reset")
        }
        paths.append(contentsOf: [
            "\(normalizedHome)/Applications/VaporClaudeReset.app/Contents/MacOS/vapor-plugin-claude-reset",
            "/Applications/VaporClaudeReset.app/Contents/MacOS/vapor-plugin-claude-reset",
            "\(normalizedHome)/.local/bin/vapor-plugin-claude-reset",
            "/opt/homebrew/bin/vapor-plugin-claude-reset",
        ])
        return paths
    }

    /// Returns the first executable `vapor-plugin-claude-reset` binary path, or `nil` if unavailable.
    public static func findClaudeResetExecutable(
        homeDir: String,
        bundlePath: String? = nil,
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> String? {
        candidateClaudeResetPaths(homeDir: homeDir, bundlePath: bundlePath).first(where: isExecutable)
    }

    /// Renders a valid `plugin.toml` manifest wiring `claim_reset:claude` to `executablePath`.
    public static func renderClaudeResetManifest(executablePath: String) -> String {
        let escaped = executablePath
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return """
        name = "claude-reset"
        command = ["\(escaped)"]
        mode = "hook"
        events = ["reset_eligible"]
        capabilities = ["claim_reset:claude"]
        timeout_secs = 90
        max_concurrency = 1
        enabled = true
        """ + "\n"
    }

    /// Returns true when `vapord` reported that no `claim_reset` plugin handler is loaded.
    public static func isMissingClaimResetHandler(status: String, reason: String?) -> Bool {
        guard status == "unavailable", let reason else { return false }
        return reason.localizedCaseInsensitiveContains("no claim_reset handler")
    }

    /// Returns true when the `claude-reset` plugin needs an interactive `claude.ai` sign-in.
    public static func needsClaudeResetSignIn(status: String, reason: String?) -> Bool {
        guard status == "not_claimed", let reason else { return false }
        let lower = reason.lowercased()
        return lower.contains("sign-in") || lower.contains("sign in") || lower.contains("login")
    }

    private static func normalizePath(_ path: String) -> String {
        path.hasSuffix("/") ? String(path.dropLast()) : path
    }
}

/// Human-readable reset countdown formatting.
public enum DurationFormatter {
    /// Formats the remaining time until `resetsAtSecs` relative to `nowSecs`.
    public static func formatResetCountdown(resetsAtSecs: UInt64, nowSecs: UInt64) -> String {
        guard resetsAtSecs > nowSecs else {
            return "now"
        }
        return formatRemaining(seconds: resetsAtSecs - nowSecs)
    }

    /// Formats elapsed time since `startSecs` relative to `nowSecs` (e.g. `"now"`, `"12s"`, `"4m"`, `"2h 14m"`).
    public static func formatElapsed(since startSecs: UInt64, nowSecs: UInt64) -> String {
        guard nowSecs > startSecs else {
            return "now"
        }
        let elapsed = nowSecs - startSecs
        if elapsed < 60 {
            return "\(elapsed)s"
        }
        return formatRemaining(seconds: elapsed)
    }

    /// Formats a positive duration in seconds (e.g. `"2h 14m"`, `"45m"`, `"<1m"`, `"now"`).
    public static func formatRemaining(seconds: UInt64) -> String {
        if seconds == 0 {
            return "now"
        }
        if seconds < 60 {
            return "<1m"
        }
        let totalMinutes = seconds / 60
        if totalMinutes < 60 {
            return "\(totalMinutes)m"
        }
        let totalHours = totalMinutes / 60
        let remainingMinutes = totalMinutes % 60
        if totalHours < 24 {
            if remainingMinutes == 0 {
                return "\(totalHours)h"
            }
            return "\(totalHours)h \(remainingMinutes)m"
        }
        let days = totalHours / 24
        let remainingHours = totalHours % 24
        if remainingHours == 0 {
            return "\(days)d"
        }
        return "\(days)d \(remainingHours)h"
    }
}
