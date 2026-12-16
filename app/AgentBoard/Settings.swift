import AppKit
import SwiftUI

// The board's settings, opened from ⚙ in its header. Every value is read through Prefs.
struct SettingsView: View {
    let done: () -> Void
    let resetSize: () -> Void
    let resetPosition: () -> Void

    @AppStorage("fontScale") private var fontScale = 1.0
    @AppStorage("fontFamily") private var fontFamily = "system"
    @AppStorage("accent") private var accent = "Lime"
    @AppStorage("theme") private var theme = "Huddle"
    @AppStorage("solidBackground") private var solidBackground = false
    @AppStorage("backgroundOpacity") private var backgroundOpacity = 0.92
    @AppStorage("maxAgents") private var maxAgents = 4
    @AppStorage("stepsExpanded") private var stepsExpanded = false
    @AppStorage("autoScroll") private var autoScroll = true
    @AppStorage("replyMinutes") private var replyMinutes = 3.0
    @AppStorage("notifyNeedsYou") private var notifyNeedsYou = true
    @AppStorage("permissionsOnBoard") private var permissionsOnBoard = true
    @AppStorage("notifyFinished") private var notifyFinished = true
    @AppStorage("notifyFinishedAfter") private var notifyFinishedAfter = 60.0
    @AppStorage("hideIdleEnabled") private var hideIdleEnabled = false
    @AppStorage("hideIdleMinutes") private var hideIdleMinutes = 30

    private static let families = NSFontManager.shared.availableFontFamilies.sorted()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                section("Text") {
                    row("Size", value: "\(Int((fontScale * 100).rounded()))%") {
                        Slider(value: $fontScale, in: 0.8...1.4, step: 0.05)
                    }
                    row("Font") {
                        Picker("", selection: $fontFamily) {
                            Text("System").tag("system")
                            Text("Rounded").tag("rounded")
                            Text("Serif").tag("serif")
                            Text("Monospaced").tag("mono")
                            Divider()
                            ForEach(Self.families, id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 220)
                    }
                    Text("The quick brown fox jumps over the lazy dog.")
                        .font(.board(size: 13.5))
                        .foregroundStyle(.secondary)
                }

                section("Look") {
                    Text("Theme")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], spacing: 8) {
                        ForEach(Prefs.themes, id: \.name) { option in themeSwatch(option) }
                    }
                    row("Accent") {
                        HStack(spacing: 8) {
                            ForEach(Prefs.accents, id: \.name) { option in
                                Circle().fill(option.color).frame(width: 18, height: 18)
                                    .overlay(Circle().strokeBorder(.white, lineWidth: accent == option.name ? 2 : 0))
                                    .onTapGesture { accent = option.name }
                                    .help(option.name)
                            }
                        }
                    }
                    row("Background") {
                        Picker("", selection: $solidBackground) {
                            Text("Frosted").tag(false)
                            Text("Solid").tag(true)
                        }
                        .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 180)
                    }
                    if solidBackground {
                        row("Opacity", value: "\(Int((backgroundOpacity * 100).rounded()))%") {
                            Slider(value: $backgroundOpacity, in: 0.5...1, step: 0.02)
                        }
                    }
                }

                section("Agents") {
                    row("Show up to", value: "\(maxAgents)") {
                        Stepper("", value: $maxAgents, in: 2...8).labelsHidden()
                    }
                    Toggle("Hide agents that sit idle", isOn: $hideIdleEnabled)
                    if hideIdleEnabled {
                        row("after") {
                            HStack(spacing: 6) {
                                TextField("", value: $hideIdleMinutes, format: .number)
                                    .textFieldStyle(.roundedBorder)
                                    .multilineTextAlignment(.trailing)
                                    .frame(width: 56)
                                    .onChange(of: hideIdleMinutes) { _, v in hideIdleMinutes = min(480, max(1, v)) }
                                Text("min").foregroundStyle(.secondary)
                                Stepper("", value: $hideIdleMinutes, in: 1...480, step: 5).labelsHidden()
                            }
                        }
                        Text("An agent waiting on your answer is never hidden; a hidden one comes back when it works again.")
                            .font(.board(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Toggle("Show tool steps expanded", isOn: $stepsExpanded)
                    Toggle("Scroll to new messages", isOn: $autoScroll)
                    row("Fold a read reply after", value: "\(Int(replyMinutes)) min") {
                        Stepper("", value: $replyMinutes, in: 1...15, step: 1).labelsHidden()
                    }
                }

                section("Notifications") {
                    Toggle("Answer permissions on the board", isOn: $permissionsOnBoard)
                    Text("While the board is open, an agent's \"Allow this?\" waits here (up to 60s) instead of in its terminal.")
                        .font(.board(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Toggle("When an agent needs me", isOn: $notifyNeedsYou)
                    Toggle("When an agent finishes", isOn: $notifyFinished)
                    if notifyFinished {
                        row("only turns longer than", value: "\(Int(notifyFinishedAfter))s") {
                            Stepper("", value: $notifyFinishedAfter, in: 10...900, step: 10).labelsHidden()
                        }
                    }
                    Text("No ping while you are using the board. Click a notification to open that agent.")
                        .font(.board(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                section("Window") {
                    HStack(spacing: 8) {
                        Button("Reset size", action: resetSize)
                        Button("Move back to top right", action: resetPosition)
                    }
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(Huddle.lime)
            .padding(.horizontal, 2).padding(.bottom, 4)
        }
        // the page can be taller than the box: keep the scrollbar so the lower settings are findable
        .scrollIndicators(.visible)
    }

    // A tiny board in the theme's colours: its background, three bots and an accent bar.
    private func themeSwatch(_ option: Prefs.Theme) -> some View {
        let selected = theme == option.name
        let accentColor = Prefs.accents.first { $0.name == option.accent }?.color ?? .white
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 3, style: .continuous).fill(option.tiles[i]).frame(width: 14, height: 12)
                }
            }
            Capsule().fill(accentColor).frame(width: 46, height: 4)
            Text(option.name).font(.board(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(option.background))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .strokeBorder(selected ? accentColor : .white.opacity(0.1), lineWidth: selected ? 2 : 1))
        .contentShape(Rectangle())
        // picking a theme also takes its accent; the accent row can still change it after
        .onTapGesture { theme = option.name; accent = option.accent }
        .help(option.name)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased())
                .font(.board(size: 10.5, weight: .heavy, design: .rounded))
                .tracking(0.6)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 10, content: content)
                .font(.board(size: 13))
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Huddle.card))
        }
    }

    private func row<Control: View>(_ label: String, value: String? = nil, @ViewBuilder _ control: () -> Control) -> some View {
        HStack(spacing: 10) {
            Text(label)
            if let value { Text(value).foregroundStyle(.secondary).monospacedDigit() }
            Spacer(minLength: 8)
            control()
        }
    }
}
