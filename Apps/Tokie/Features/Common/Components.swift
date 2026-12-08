import AppKit
import SwiftUI
import TokieCore

/// A chip showing a project's color and name; opens a menu to pick another project.
struct ProjectPickerChip: View {
    @EnvironmentObject var model: AppModel
    @Binding var selection: Int64?
    var allowNone = true
    var noneLabel = "Uncategorized"

    var body: some View {
        Menu {
            if allowNone {
                Button(noneLabel) { selection = nil }
                Divider()
            }
            ForEach(model.pickerProjects, id: \.project.id) { item in
                Button {
                    selection = item.project.id
                } label: {
                    Text(String(repeating: "    ", count: item.depth) + item.project.title)
                }
            }
        } label: {
            HStack(spacing: 6) {
                ProjectDot(hex: selection == nil ? "#ADB5BD" : model.projectColor(selection), size: 8)
                Text(selection == nil ? noneLabel : model.projectName(selection))
                    .font(.system(size: 12, weight: .medium)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(Capsule().fill(Theme.canvas))
            .overlay(Capsule().stroke(Theme.border))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

/// Green pill switch from the prototype.
struct PillSwitch: View {
    @Binding var isOn: Bool
    var disabled = false
    var body: some View {
        Button { if !disabled { isOn.toggle() } } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule().fill(isOn ? Theme.green : Color(light: 0xCFCFD6, dark: 0x4A4A52))
                Circle().fill(.white).frame(width: 18, height: 18).padding(2)
                    .shadow(color: .black.opacity(0.15), radius: 1, y: 1)
            }
            .frame(width: 40, height: 22)
            .animation(.easeOut(duration: 0.12), value: isOn)
        }
        .buttonStyle(.plain)
        .opacity(disabled ? 0.45 : 1)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

/// Small 30×30 bordered icon button (timeline day navigation).
struct IconButton: View {
    let systemName: String
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: systemName).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.ink2)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 7).fill(Theme.canvas))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.border2))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

struct SmallBorderedButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 7).fill(Theme.canvas.opacity(configuration.isPressed ? 0.7 : 1)))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.border2))
            .contentShape(Rectangle())
    }
}

/// Monospaced code/preview block.
struct CodeBlock: View {
    let text: String
    var copyable = false
    var body: some View {
        ZStack(alignment: .topTrailing) {
            ScrollView([.vertical, .horizontal]) {
                Text(text)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color(light: 0xE9E9EE, dark: 0xE9E9EE))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(light: 0x1D1D1F, dark: 0x111113)))
            if copyable {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                } label: {
                    Image(systemName: "doc.on.doc").font(.system(size: 11)).foregroundStyle(.white.opacity(0.7)).padding(8)
                }
                .buttonStyle(.plain)
                .help("Copy")
            }
        }
    }
}

struct KPICard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.canvas))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border))
    }
}

/// Horizontal bar used in Overview lists and the inspector breakdown.
struct ValueBar: View {
    var fraction: Double
    var color: Color
    var height: CGFloat = 6
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: height / 2).fill(Theme.track)
                RoundedRectangle(cornerRadius: height / 2).fill(color)
                    .frame(width: max(height, g.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: height)
    }
}

/// Billing status badge with the prototype's tints.
struct BillingBadge: View {
    let status: BillingStatus
    var body: some View {
        let (bg, fg): (Color, Color) = switch status {
        case .unbilled: (Color(light: 0xFFF4E6, dark: 0x3A2A12), Color(light: 0x8A4B00, dark: 0xFFC078))
        case .billed: (Color(light: 0xEBFBEE, dark: 0x16301C), Color(light: 0x1E6B30, dark: 0x8CE99A))
        case .nonBillable: (Theme.segmentBg, Theme.ink3)
        }
        Text(status.label).font(.system(size: 11, weight: .semibold)).foregroundStyle(fg)
            .padding(.horizontal, 8).frame(height: 20)
            .background(Capsule().fill(bg))
    }
}

extension View {
    /// Card chrome matching the prototype sections.
    func sectionCard(padding: CGFloat = 16) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.canvas))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border))
    }
}

enum DateText {
    static func long(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "EEEE, MMMM d"; return f.string(from: d)
    }
    static func short(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "MMM d"; return f.string(from: d)
    }
    static func weekdayShort(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "EEE"; return f.string(from: d)
    }
    /// "Dec 2 – Dec 8, 2026"
    static func range(_ r: DayRange) -> String {
        let last = r.end.addingTimeInterval(-1)
        let y = DateFormatter(); y.dateFormat = "yyyy"
        if Calendar.current.isDate(r.start, inSameDayAs: last) { return long(r.start) }
        return "\(short(r.start)) – \(short(last)), \(y.string(from: last))"
    }
}

/// Keychain account for a provider's API key.
enum AIKeys {
    static func account(_ p: AIProviderKind) -> String { "api-key.\(p.rawValue)" }

    static func service(_ s: TokieSettings) -> AISummaryService {
        AISummaryService(provider: s.aiProvider, model: s.model(for: s.aiProvider),
                         apiKey: KeychainStore.get(account(s.aiProvider)), endpoint: s.aiEndpoint)
    }

    static func isConfigured(_ s: TokieSettings) -> Bool {
        !s.aiProvider.needsKey || !(KeychainStore.get(account(s.aiProvider)) ?? "").isEmpty
    }
}
