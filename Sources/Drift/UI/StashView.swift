import AppKit
import SwiftUI

/// Stash: the clipboard manager. Type to search, arrows to move, ↩ to copy, ⌥↩ to paste.
/// The keys themselves are handled in `ClipboardModel.handleKey` so they work while the search box has focus.
struct ClipboardTool: View {
    @ObservedObject var clipboard: ClipboardModel
    @ObservedObject var settings: AppSettings

    var body: some View {
        if !settings.clipboardHistory {
            MessageView(icon: "doc.on.clipboard", title: "Stash is off",
                        subtitle: "Turn on “Stash: keep clipboard history” in Settings → General.")
        } else {
            VStack(spacing: 0) {
                header
                if clipboard.items.isEmpty {
                    MessageView(icon: "doc.on.clipboard", title: "Nothing stashed yet",
                                subtitle: clipboard.paused ? "Paused. Press play to start recording."
                                                           : "Copy text, images or files and they land here. Passwords are skipped.")
                } else if clipboard.shown.isEmpty {
                    MessageView(icon: "magnifyingglass", title: "No matches", subtitle: "Esc clears the search.")
                } else {
                    list
                }
                footer
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white.opacity(0.5))
            FocusTextField(text: $clipboard.query, placeholder: "Search your stash", focusToken: clipboard.focusToken)
                .frame(height: 20)
            IconButton(systemName: clipboard.paused ? "play.circle.fill" : "pause.circle", size: 13,
                       color: clipboard.paused ? .orange : .white.opacity(0.5),
                       help: clipboard.paused ? "Resume recording" : "Pause recording") { clipboard.togglePaused() }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.1)))
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 0) {
                    ForEach(Array(clipboard.shown.enumerated()), id: \.element.id) { i, c in
                        ClipRow(item: c, number: i < 9 ? i + 1 : nil, selected: clipboard.selection == c.id, clipboard: clipboard)
                            .id(c.id)
                    }
                }
                .padding(.horizontal, 8)
            }
            .onChange(of: clipboard.selection) { id in
                if let id = id { withAnimation(Anim.quick) { proxy.scrollTo(id) } }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let n = clipboard.notice {
                Text(n).font(.system(size: 11)).foregroundColor(.orange).lineLimit(2)
            } else {
                Text("↩ copy   ⌥↩ paste   ⌘1–9 quick   ⌥⌫ delete   ⌥P pin")
                    .font(.system(size: 10.5)).foregroundColor(.dim).lineLimit(1)
            }
            Spacer(minLength: 6)
            Button("Clear") { clipboard.clear() }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.dim)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }
}

struct ClipRow: View {
    let item: ClipItem
    let number: Int?
    let selected: Bool
    @ObservedObject var clipboard: ClipboardModel

    var body: some View {
        let copied = clipboard.copiedId == item.id
        HStack(spacing: 10) {
            if copied {
                Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundColor(.green).frame(width: 22)
            } else {
                Text(number.map { "⌘\($0)" } ?? "")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundColor(.white.opacity(0.35))
                    .frame(width: 22)
            }
            switch item.kind {
            case .image:
                if let t = StashStore.thumb(item.id) {
                    Image(nsImage: t).resizable().scaledToFit().frame(width: 40, height: 28)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
            case .files:
                Image(nsImage: NSWorkspace.shared.icon(forFile: item.paths.first ?? "")).resizable().frame(width: 22, height: 22)
            case .text:
                EmptyView()
            }
            Text(item.text.trimmingCharacters(in: .whitespacesAndNewlines))
                .font(.system(size: 12))
                .foregroundColor(.white)
                .lineLimit(item.kind == .text ? 2 : 1)
            Spacer(minLength: 6)
            if item.pinned { Image(systemName: "pin.fill").font(.system(size: 9)).foregroundColor(.yellow) }
            Text(item.date, style: .relative).font(.system(size: 10)).foregroundColor(.white.opacity(0.35))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(HoverFill(selected: selected || copied))
        .contentShape(Rectangle())
        .onTapGesture { clipboard.copy(item) }
        .contextMenu {
            Button("Copy") { clipboard.copy(item) }
            Button("Paste") { clipboard.paste(item) }
            Button(item.pinned ? "Unpin" : "Pin") { clipboard.togglePin(item) }
            Button("Delete") { clipboard.remove(item) }
        }
    }
}

/// Plain AppKit text field: SwiftUI's own field can't get focus reliably inside the notch's non-activating panel.
struct FocusTextField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let focusToken: Int

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let f = NSTextField()
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = .systemFont(ofSize: 13)
        f.textColor = .white
        f.usesSingleLineMode = true
        f.maximumNumberOfLines = 1
        f.cell?.isScrollable = true
        f.cell?.wraps = false
        f.setContentHuggingPriority(.defaultLow, for: .horizontal)
        f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        f.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [.foregroundColor: NSColor.white.withAlphaComponent(0.4), .font: NSFont.systemFont(ofSize: 13)])
        f.delegate = context.coordinator
        f.stringValue = text
        context.coordinator.lastToken = focusToken
        DispatchQueue.main.async { f.window?.makeFirstResponder(f) }
        return f
    }

    func updateNSView(_ f: NSTextField, context: Context) {
        context.coordinator.parent = self
        if f.stringValue != text { f.stringValue = text }
        if context.coordinator.lastToken != focusToken {
            context.coordinator.lastToken = focusToken
            DispatchQueue.main.async {
                f.window?.makeKey()
                f.window?.makeFirstResponder(f)
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: FocusTextField
        var lastToken = 0
        init(_ p: FocusTextField) { parent = p }

        func controlTextDidChange(_ obj: Notification) {
            guard let f = obj.object as? NSTextField else { return }
            parent.text = f.stringValue
        }
    }
}
