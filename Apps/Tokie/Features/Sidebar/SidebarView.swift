import SwiftUI
import TokieCore

struct SidebarView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 20) {
                Color.clear.frame(height: 22) // traffic lights
                HStack(spacing: 10) {
                    LogoMark()
                    Text("Tokie").font(.system(size: 16, weight: .bold)).tracking(-0.2)
                }
                .padding(.horizontal, 6)
                .allowsHitTesting(false)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 14)
            .background(WindowDragArea())

            VStack(spacing: 2) {
                ForEach(AppModel.Screen.allCases) { s in
                    let on = model.screen == s
                    Button { model.screen = s } label: {
                        HStack(spacing: 10) {
                            Image(systemName: s.icon).font(.system(size: 13)).frame(width: 16)
                            Text(s.title).font(.system(size: 13, weight: on ? .semibold : .medium))
                            Spacer()
                        }
                        .foregroundStyle(on ? Theme.ink : Theme.ink2)
                        .padding(.horizontal, 10)
                        .frame(height: 32)
                        .background(RoundedRectangle(cornerRadius: 7).fill(on ? Theme.selectedRow : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer(minLength: 0)
            HelperStatusCard()
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 16)
        .frame(width: 232)
        .frame(maxHeight: .infinity)
        .background(Theme.sidebar)
        .overlay(alignment: .trailing) { Rectangle().fill(Theme.border).frame(width: 1) }
    }
}

struct HelperStatusCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle().fill(dotColor).frame(width: 8, height: 8)
                Text(title).font(.system(size: 12, weight: .semibold))
            }
            Text(detail).font(.system(size: 11)).foregroundStyle(Theme.muted).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            if model.helper == nil {
                HStack(spacing: 8) {
                    Button("Start helper") { HelperManager.shared.ensureRunning(); HelperManager.shared.launchDirectly()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { model.refreshHelper() }
                    }
                    if HelperManager.shared.requiresApproval {
                        Button("Login Items…") { HelperManager.shared.openLoginItemsSettings() }
                    }
                }
                .controlSize(.small)
            } else if let h = model.helper, h.paused {
                Button("Resume tracking") { model.helperCall("resume") }.controlSize(.small)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.canvas))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border))
    }

    private var dotColor: Color {
        guard let h = model.helper else { return Theme.red }
        return h.paused ? Theme.amber : Theme.green
    }

    private var title: String {
        guard let h = model.helper else { return "Not tracking" }
        if h.paused { return h.pausedUntil.map { "Paused until \(TimeFormat.clock(Date(unix: $0)))" } ?? "Paused" }
        return h.idle ? "Idle" : "Tracking"
    }

    private var detail: String {
        guard let h = model.helper else {
            return "TokieHelper isn’t running, so nothing is being recorded."
        }
        var parts = [String(format: "%.1f%% CPU", h.cpuPercent)]
        if let w = h.lastWriteAt {
            let ago = max(0, Int(Date().unix - w))
            parts.append(ago < 90 ? "last write \(ago)s ago" : "last write \(ago / 60)m ago")
        }
        return parts.joined(separator: " · ")
    }
}
