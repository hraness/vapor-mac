import AppKit
import SwiftUI

// MARK: - GPU-Composited, 120Hz Smooth Native NSScrollView

/// Flipped `NSClipView` with GPU-backed layer compositing (`layerContentsRedrawPolicy = .onSetNeedsDisplay`)
/// so scrolling composites existing GPU layers at 120Hz ProMotion without
/// re-rasterizing the viewport on every scroll tick.
final class VaporGPUClipView: NSClipView {
    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        drawsBackground = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// Ultra-minimal matte overlay scrollbar matching Zed/Rex aesthetics (zero Aqua chrome).
final class VaporOverlayScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        // Draw only the matte thumb; omit stock Aqua track/slot chrome completely.
        drawKnob()
    }

    override func drawKnob() {
        let knobRect = rect(for: .knob)
        guard !knobRect.isEmpty, knobRect.height > 4 else { return }

        let insetRect = NSRect(
            x: knobRect.maxX - 6,
            y: knobRect.minY + 2,
            width: 4,
            height: max(knobRect.height - 4, 16)
        )
        let path = NSBezierPath(roundedRect: insetRect, xRadius: 2, yRadius: 2)
        NSColor(white: 1.0, alpha: 0.24).setFill()
        path.fill()
    }
}

/// Custom layer-backed `NSScrollView` that hosts a flipped `NSHostingView`,
/// sizes its document cleanly to the viewport width, and maintains scroll position
/// across SwiftUI state updates with zero layout jitter.
private final class VaporHostingScrollView<Content: View>: NSScrollView {
    private let hostingController: NSHostingController<VaporScrollDocument<Content>>
    private var hostingView: NSView { hostingController.view }
    private var lastScrollResetToken: Int = 0
    private let heightRelay = VaporScrollHeightRelay()

    init(rootView: Content) {
        self.hostingController = NSHostingController(
            rootView: VaporScrollDocument(content: rootView, relay: heightRelay)
        )
        super.init(frame: .zero)
        // Content can change height on its own, with no update from the view that owns
        // this scroll view: a list that loads, a row that expands. The document frame
        // must follow, or SwiftUI centres the taller content in the old frame and its
        // top slides out of reach.
        heightRelay.onChange = { [weak self] in
            self?.needsLayout = true
        }

        let clipView = VaporGPUClipView(frame: .zero)
        self.contentView = clipView

        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        drawsBackground = false
        borderType = .noBorder
        hasVerticalScroller = true
        hasHorizontalScroller = false
        autohidesScrollers = true
        scrollerStyle = .overlay
        verticalScroller = VaporOverlayScroller()
        verticalScrollElasticity = .automatic
        horizontalScrollElasticity = .none
        usesPredominantAxisScrolling = true

        hostingView.wantsLayer = true
        hostingView.layerContentsRedrawPolicy = .onSetNeedsDisplay
        hostingView.translatesAutoresizingMaskIntoConstraints = true
        hostingView.autoresizingMask = [.width]

        documentView = hostingView
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// AppKit resets the style to the system preference (legacy on Macs without a
    /// trackpad or with "Show scroll bars: Always"), which reserves a gutter and
    /// narrows the document. The matte scroller always floats over the content.
    override var scrollerStyle: NSScroller.Style {
        get { .overlay }
        set { super.scrollerStyle = .overlay }
    }

    func update(rootView: Content, scrollToTopTrigger: Int) {
        hostingController.rootView = VaporScrollDocument(content: rootView, relay: heightRelay)
        syncDocumentFrame()

        if scrollToTopTrigger != lastScrollResetToken {
            lastScrollResetToken = scrollToTopTrigger
            contentView.scroll(to: .zero)
            reflectScrolledClipView(contentView)
        }
    }

    override func layout() {
        super.layout()
        syncDocumentFrame()
    }

    private func syncDocumentFrame() {
        let viewportWidth = max(contentView.bounds.width, bounds.width)
        guard viewportWidth > 0 else { return }

        let fitted = hostingController.sizeThatFits(
            in: NSSize(width: viewportWidth, height: .greatestFiniteMagnitude)
        )
        let targetHeight = max(ceil(fitted.height), 1)
        let newSize = NSSize(width: viewportWidth, height: targetHeight)
        if abs(hostingView.frame.origin.x) > 0.5
            || abs(hostingView.frame.origin.y) > 0.5
            || abs(hostingView.frame.width - newSize.width) > 0.5
            || abs(hostingView.frame.height - newSize.height) > 0.5
        {
            hostingView.frame = NSRect(origin: .zero, size: newSize)
        }
        hostingView.layoutSubtreeIfNeeded()
    }
}

/// Carries "the content's height changed" from SwiftUI back to the scroll view.
@MainActor
private final class VaporScrollHeightRelay {
    var onChange: (() -> Void)?
}

private struct VaporScrollHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// The scrolled content, reporting its own height whenever it changes.
private struct VaporScrollDocument<Content: View>: View {
    let content: Content
    let relay: VaporScrollHeightRelay

    var body: some View {
        content
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(key: VaporScrollHeightKey.self, value: proxy.size.height)
                }
            )
            .onPreferenceChange(VaporScrollHeightKey.self) { [relay] _ in
                Task { @MainActor in relay.onChange?() }
            }
    }
}

/// Programmatic Core-Animation scroll controller for `VaporSmoothScrollView`.
@MainActor
final class VaporScrollController {
    fileprivate weak var scrollView: NSScrollView?

    func scrollToTop(animated: Bool = true) {
        scrollTo(y: 0, animated: animated)
    }

    /// Scrolls just far enough that the band from `top` to `bottom` (document coordinates)
    /// is visible. Does nothing when it already is.
    func reveal(top: CGFloat, bottom: CGFloat) {
        guard let scrollView else { return }
        let visible = scrollView.contentView.bounds
        if top < visible.minY {
            scrollTo(y: top, animated: false)
        } else if bottom > visible.maxY {
            scrollTo(y: bottom - visible.height, animated: false)
        }
    }

    func scrollTo(y: CGFloat, animated: Bool = true) {
        guard let scrollView else { return }
        scrollView.needsLayout = true
        scrollView.layoutSubtreeIfNeeded()
        let clipView = scrollView.contentView
        let docHeight = scrollView.documentView?.bounds.height ?? 0
        let maxY = max(0, docHeight - clipView.bounds.height)
        let clampedY = min(max(0, y), maxY)
        let target = NSPoint(x: 0, y: clampedY)

        if animated {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.18
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                clipView.animator().setBoundsOrigin(target)
            }, completionHandler: { [weak scrollView] in
                Task { @MainActor in
                    guard let scrollView else { return }
                    scrollView.reflectScrolledClipView(scrollView.contentView)
                }
            })
        } else {
            clipView.scroll(to: target)
            scrollView.reflectScrolledClipView(clipView)
        }
    }
}

/// High-performance, GPU-composited vertical scroll container for all Vapor macOS views.
/// Replaces stock SwiftUI `ScrollView` to deliver Zed-grade 120Hz responsiveness and
/// zero Aqua scrollbar chrome.
struct VaporSmoothScrollView<Content: View>: NSViewRepresentable {
    var scrollToTopTrigger: Int = 0
    var controller: VaporScrollController? = nil
    @ViewBuilder let content: () -> Content

    func makeNSView(context: Context) -> NSScrollView {
        let root = content()
        let scrollView = VaporHostingScrollView(rootView: root)
        controller?.scrollView = scrollView
        scrollView.update(rootView: root, scrollToTopTrigger: scrollToTopTrigger)
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let scrollView = nsView as? VaporHostingScrollView<Content> else { return }
        controller?.scrollView = scrollView
        scrollView.update(rootView: content(), scrollToTopTrigger: scrollToTopTrigger)
    }
}
