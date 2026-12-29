import AppKit
import Foundation

/// Displays a lightweight, non-activating translucent HUD pill near the top of the active screen
/// whenever the keyboard lock state toggles, then automatically fades out.
@MainActor
final class TransientHUDController {
    private var panel: NSPanel?
    private var hideWorkItem: DispatchWorkItem?

    func show(symbolName: String, title: String, subtitle: String? = nil, duration: TimeInterval = 1.1) {
        hideWorkItem?.cancel()
        hideWorkItem = nil

        let hudPanel = buildPanel(symbolName: symbolName, title: title, subtitle: subtitle)
        panel?.orderOut(nil)
        panel = hudPanel

        positionNearTopCenter(of: hudPanel)

        hudPanel.alphaValue = 0.0
        hudPanel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            hudPanel.animator().alphaValue = 1.0
        }

        let workItem = DispatchWorkItem { [weak self, weak hudPanel] in
            guard let self, let hudPanel, self.panel === hudPanel else { return }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.24
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                hudPanel.animator().alphaValue = 0.0
            }, completionHandler: { [weak self, weak hudPanel] in
                Task { @MainActor in
                    guard let self, let hudPanel else { return }
                    hudPanel.orderOut(nil)
                    if self.panel === hudPanel {
                        self.panel = nil
                    }
                }
            })
        }
        hideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: workItem)
    }

    func dismissImmediately() {
        hideWorkItem?.cancel()
        hideWorkItem = nil
        panel?.orderOut(nil)
        panel = nil
    }

    private func buildPanel(symbolName: String, title: String, subtitle: String?) -> NSPanel {
        let iconView = NSImageView()
        let symConfig = NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        if let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(symConfig)
        {
            image.isTemplate = true
            iconView.image = image
            iconView.contentTintColor = .labelColor
        }
        iconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 24),
            iconView.heightAnchor.constraint(equalToConstant: 24),
        ])

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail

        let textStack = NSStackView()
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        textStack.addArrangedSubview(titleLabel)

        if let subtitle, !subtitle.isEmpty {
            let subLabel = NSTextField(labelWithString: subtitle)
            subLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
            subLabel.textColor = .secondaryLabelColor
            subLabel.lineBreakMode = .byTruncatingTail
            textStack.addArrangedSubview(subLabel)
        }

        let rowStack = NSStackView(views: [iconView, textStack])
        rowStack.orientation = .horizontal
        rowStack.alignment = .centerY
        rowStack.spacing = 10
        rowStack.edgeInsets = NSEdgeInsets(top: 10, left: 16, bottom: 10, right: 18)
        rowStack.translatesAutoresizingMaskIntoConstraints = false

        let effectView = NSVisualEffectView()
        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 14
        effectView.layer?.masksToBounds = true
        effectView.layer?.borderWidth = 0.75
        effectView.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.14).cgColor
        effectView.addSubview(rowStack)

        NSLayoutConstraint.activate([
            rowStack.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
            rowStack.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
            rowStack.topAnchor.constraint(equalTo: effectView.topAnchor),
            rowStack.bottomAnchor.constraint(equalTo: effectView.bottomAnchor),
        ])

        let fittingSize = effectView.fittingSize
        let width = max(168, ceil(fittingSize.width))
        let height = max(44, ceil(fittingSize.height))
        let frame = NSRect(x: 0, y: 0, width: width, height: height)
        effectView.frame = frame

        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.contentView = effectView
        return panel
    }

    private func positionNearTopCenter(of panel: NSPanel) {
        let mouseLocation = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first

        guard let screen = targetScreen else { return }
        let visible = screen.visibleFrame
        let x = round(visible.midX - panel.frame.width / 2.0)
        let y = round(visible.maxY - panel.frame.height - 18.0)
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}
