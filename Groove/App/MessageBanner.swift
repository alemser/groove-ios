import SwiftUI
import UIKit

/// The window the message banner lives in. A `.sheet` is presented above the app's own
/// window, so a banner inside it would be hidden behind any open sheet; this window sits
/// above alerts and lets every touch outside the banner through to what's below.
@MainActor
final class MessageBannerWindow {
    private static var window: UIWindow?

    /// Hides the status bar and the home indicator. This window is above the app's,
    /// so UIKit asks it, not the app's screens, whether to show them: the
    /// full-screen Now Playing display sets this while it is open.
    static var hidesSystemOverlays = false {
        didSet {
            window?.rootViewController?.setNeedsStatusBarAppearanceUpdate()
            window?.rootViewController?.setNeedsUpdateOfHomeIndicatorAutoHidden()
        }
    }

    /// Installs the window once, on the scene the app runs in.
    static func install(_ messages: MessageCenter) {
        guard window == nil,
              let scene = UIApplication.shared.connectedScenes.first(where: { $0 is UIWindowScene }) as? UIWindowScene
        else { return }
        let host = BannerHostingController(rootView: AnyView(MessageBannerHost().environment(messages)))
        host.view.backgroundColor = .clear
        let banner = PassthroughWindow(windowScene: scene)
        banner.windowLevel = .alert + 1
        banner.rootViewController = host
        banner.isHidden = false
        window = banner
    }
}

/// The banner's host, answering for the status bar and home indicator as
/// `MessageBannerWindow.hidesSystemOverlays` says.
private final class BannerHostingController: UIHostingController<AnyView> {
    override var prefersStatusBarHidden: Bool { MessageBannerWindow.hidesSystemOverlays }
    override var prefersHomeIndicatorAutoHidden: Bool { MessageBannerWindow.hidesSystemOverlays }
}

/// Touches that land on no banner fall through to the app below.
private final class PassthroughWindow: UIWindow {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === rootViewController?.view ? nil : hit
    }
}

/// Shows the message center's current message as a banner under the status bar.
private struct MessageBannerHost: View {
    @Environment(MessageCenter.self) private var messages

    var body: some View {
        VStack {
            if let message = messages.current {
                MessageBannerView(message: message)
                    .id(message.id)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .animation(.spring(duration: 0.3), value: messages.current?.id)
    }
}

/// One message. Only its × or a swipe up dismisses it: a tap on the text does
/// nothing, so a tap meant for Undo that lands beside it doesn't lose the Undo.
/// VoiceOver reads it as one element whose action (Undo, Retry) and dismissal
/// are named actions.
private struct MessageBannerView: View {
    let message: Message
    @Environment(MessageCenter.self) private var messages
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        HStack(spacing: 10) {
            // Not colour alone: an error carries the warning sign.
            if message.isError {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Brand.warn)
            }
            Text(message.text)
                .font(.subheadline)
                .foregroundStyle(Brand.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let action = message.action {
                Button(action.title) { run(action) }
                    .font(.subheadline.weight(.semibold))
                    .tint(Brand.accent)
            }
            Button {
                messages.dismiss(message)
            } label: {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Brand.muted)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Brand.cardElevated, in: RoundedRectangle(cornerRadius: 14))
        .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
        .gesture(DragGesture(minimumDistance: 12).onEnded { drag in
            if drag.translation.height < 0 { messages.dismiss(message) }
        })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(message.isError ? "Error: \(message.text)" : message.text)
        .accessibilityActions {
            if let action = message.action {
                Button(action.title) { run(action) }
            }
            Button("Dismiss") { messages.dismiss(message) }
        }
        .task(id: voiceOver) {
            UIAccessibility.post(notification: .announcement, argument: message.text)
            guard let duration = message.displayDuration(voiceOverRunning: voiceOver) else { return }
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            messages.dismiss(message)
        }
    }

    private func run(_ action: MessageAction) {
        // Dismissed first: a retry that fails again must be able to say so.
        messages.dismiss(message)
        Task { await action.run() }
    }
}
