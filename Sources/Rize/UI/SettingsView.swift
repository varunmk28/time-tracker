import SwiftUI
import ServiceManagement

struct SettingsView: View {
    @ObservedObject var monitor: ActivityMonitor
    @ObservedObject var ai: AICategorizationService
    @AppStorage("idleThreshold") private var idleThreshold: Double = 120
    @AppStorage("sampleInterval") private var sampleInterval: Double = 4
    @AppStorage("launchAtLogin") private var launchAtLogin: Bool = false

    @AppStorage("aiEnabled") private var aiEnabled: Bool = false
    @AppStorage("aiProvider") private var aiProvider: String = "claude"
    @AppStorage("aiModel") private var aiModel: String = ""
    @AppStorage("aiDenyList") private var aiDenyList: String = ""
    @State private var deepseekKey: String = Keychain.get("deepseek_api_key") ?? ""

    @State private var axTrusted = AXIsProcessTrusted()
    private let refresh = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {

                aiCard

                // Permissions
                Card {
                    VStack(alignment: .leading, spacing: 14) {
                        SectionHeader(title: "Permissions",
                                      subtitle: "Required to read window titles and browser tabs")
                        permissionRow(
                            name: "Accessibility",
                            detail: "Reads the active window title and Zen/Firefox tab URLs",
                            granted: axTrusted,
                            action: { monitor.requestAccessibilityPermission() },
                            actionLabel: "Request"
                        )
                        Divider().overlay(Theme.stroke)
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "info.circle").foregroundStyle(Theme.textSecondary)
                            Text("For Chrome, Safari, Arc, Brave & Edge, macOS will ask for **Automation** permission the first time tracking reads a tab. Click Allow. Zen & Firefox use Accessibility instead.")
                                .font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                        }
                        Button("Open System Settings → Privacy") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(.borderless).foregroundStyle(Theme.accent).font(.system(size: 12))
                    }
                }

                // Tracking behaviour
                Card {
                    VStack(alignment: .leading, spacing: 16) {
                        SectionHeader(title: "Tracking",
                                      subtitle: "Time is never counted while asleep, locked, or idle")

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Idle timeout").font(.system(size: 13)).foregroundStyle(Theme.textPrimary)
                                Spacer()
                                Text("\(Int(idleThreshold))s").font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            Slider(value: $idleThreshold, in: 30...600, step: 10)
                                .tint(Theme.accent)
                                .onChange(of: idleThreshold) { _, v in monitor.idleThreshold = v }
                            Text("Pause tracking after this much keyboard/mouse inactivity.")
                                .font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Sample interval").font(.system(size: 13)).foregroundStyle(Theme.textPrimary)
                                Spacer()
                                Text("\(Int(sampleInterval))s").font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            Slider(value: $sampleInterval, in: 2...15, step: 1)
                                .tint(Theme.accent)
                                .onChange(of: sampleInterval) { _, v in monitor.sampleInterval = v }
                            Text("How often the active app & tab are sampled. Lower = more precise, slightly more CPU.")
                                .font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
                        }

                        Toggle(isOn: $launchAtLogin) {
                            Text("Launch at login").font(.system(size: 13)).foregroundStyle(Theme.textPrimary)
                        }
                        .tint(Theme.accent)
                        .onChange(of: launchAtLogin) { _, v in setLaunchAtLogin(v) }
                    }
                }

                // Supported browsers
                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader(title: "Browser tab tracking")
                        browserRow("Zen", "app.zen-browser.zen", "Accessibility API", Theme.productive)
                        browserRow("Firefox", "org.mozilla.firefox", "Accessibility API", Theme.productive)
                        browserRow("Safari", "com.apple.Safari", "AppleScript", Theme.accent)
                        browserRow("Chrome", "com.google.Chrome", "AppleScript", Theme.accent)
                        browserRow("Arc", "company.thebrowser.Browser", "AppleScript", Theme.accent)
                        browserRow("Brave", "com.brave.Browser", "AppleScript", Theme.accent)
                    }
                }

                // Data
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeader(title: "Data")
                        Text("Stored locally at:").font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                        Text(Database.shared.fileURL.path)
                            .font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.textTertiary)
                            .textSelection(.enabled)
                        Button("Reveal in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([Database.shared.fileURL])
                        }
                        .buttonStyle(.borderless).foregroundStyle(Theme.accent).font(.system(size: 12))
                    }
                }
            }
            .padding(20)
        }
        .background(Theme.bg)
        .onReceive(refresh) { _ in axTrusted = AXIsProcessTrusted() }
    }

    private var aiCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    SectionHeader(title: "AI categorization",
                                  subtitle: "Auto-categorize by what you're actually doing, with intent")
                    Spacer()
                    Toggle("", isOn: $aiEnabled).labelsHidden().tint(Theme.accent)
                }

                if aiEnabled {
                    // Provider
                    Picker("Provider", selection: $aiProvider) {
                        Text("Claude · Haiku").tag("claude")
                        Text("DeepSeek").tag("deepseek")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    if aiProvider == "claude" {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "checkmark.seal.fill").foregroundStyle(Theme.productive)
                            Text("Uses your **Claude Code subscription** via the `claude` CLI — no API key needed. Only app names, window titles and URLs of *unclassified* activity are sent (same trust boundary as your code).")
                                .font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("DeepSeek API key").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                            HStack {
                                SecureField("sk-…", text: $deepseekKey)
                                    .textFieldStyle(.roundedBorder)
                                    .onSubmit { Keychain.set(deepseekKey, for: "deepseek_api_key") }
                                Button("Save") { Keychain.set(deepseekKey, for: "deepseek_api_key") }
                                    .buttonStyle(.bordered)
                            }
                            Text("Stored in your macOS Keychain. Titles & URLs are sent to api.deepseek.com.")
                                .font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
                        }
                    }

                    // Deny-list
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Never send (deny-list)").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                        TextField("e.g. 1password, mail.google.com, Messages", text: $aiDenyList, axis: .vertical)
                            .textFieldStyle(.roundedBorder).lineLimit(1...3)
                        Text("Comma- or line-separated apps/domains that are never sent to the AI.")
                            .font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
                    }

                    Divider().overlay(Theme.stroke)

                    HStack(spacing: 12) {
                        Button {
                            ai.categorizeNow()
                        } label: {
                            HStack(spacing: 6) {
                                if ai.isRunning { ProgressView().controlSize(.small) }
                                Text(ai.isRunning ? "Categorizing…" : "Categorize now")
                            }
                        }
                        .buttonStyle(.borderedProminent).tint(Theme.accent).disabled(ai.isRunning)

                        VStack(alignment: .leading, spacing: 1) {
                            if !ai.lastSummary.isEmpty {
                                Text(ai.lastSummary).font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                            }
                            if !ai.lastError.isEmpty {
                                Text(ai.lastError).font(.system(size: 11)).foregroundStyle(Theme.distracting).lineLimit(2)
                            }
                            Text("Also runs automatically every few minutes.")
                                .font(.system(size: 10)).foregroundStyle(Theme.textTertiary)
                        }
                        Spacer()
                    }
                } else {
                    Text("When on, unknown apps & websites are categorized automatically and given an intent (e.g. a YouTube tutorial → Learning, a meme reel → Entertainment). Off by default for privacy.")
                        .font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
                }
            }
        }
    }

    private func permissionRow(name: String, detail: String, granted: Bool,
                               action: @escaping () -> Void, actionLabel: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(granted ? Theme.productive : Color(hex: "#FF9F0A"))
                .font(.system(size: 18))
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                Text(detail).font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            if granted {
                Text("Granted").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.productive)
            } else {
                Button(actionLabel, action: action)
                    .buttonStyle(.borderedProminent).tint(Theme.accent)
            }
        }
    }

    private func browserRow(_ name: String, _ bundle: String, _ method: String, _ tint: Color) -> some View {
        let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) != nil
        return HStack(spacing: 10) {
            AppIconView(bundleId: bundle, name: name, size: 20)
            Text(name).font(.system(size: 12)).foregroundStyle(Theme.textPrimary)
            Spacer()
            Text(method).font(.system(size: 10, weight: .medium))
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(tint.opacity(0.16)).foregroundStyle(tint)
                .clipShape(Capsule())
            Text(installed ? "Installed" : "Not installed")
                .font(.system(size: 11)).foregroundStyle(installed ? Theme.textSecondary : Theme.textTertiary)
                .frame(width: 80, alignment: .trailing)
        }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Launch-at-login error: \(error)")
        }
    }
}
