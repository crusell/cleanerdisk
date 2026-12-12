import AppKit
import DiskCore
import Metal
import SwiftUI

/// The sunburst (PLAN 3.4): a layer-backed `NSView` with a `CAMetalLayer`. It draws only when something changed: a new
/// snapshot, the hovered or selected slice, a size or appearance change, and the frames of a zoom.
final class SunburstView: NSView {
    weak var model: MapModel?

    private(set) var snapshot: MapSnapshot?
    private var renderer: SunburstRenderer?
    private let metalLayer = CAMetalLayer()
    private var instances: MTLBuffer?
    private var instanceCount = 0
    private var uniforms = Uniforms()
    private var hovered: Int?
    private var selected: Set<NodeID> = []

    // A zoom or fade in progress.
    private var link: CADisplayLink?
    private var transitionStart: CFTimeInterval = 0
    private var transitionLength: CFTimeInterval = 0

    /// Counted for `--bench-idle`; `onFrame` is set by `--bench-frames` and `--bench-scan --first-snapshot`.
    static var framesDrawn = 0
    static var onFrame: ((_ cpuSeconds: Double, _ buffer: MTLCommandBuffer, _ arcs: Int) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        metalLayer.pixelFormat = SunburstRenderer.pixelFormat
        metalLayer.isOpaque = false
        metalLayer.framebufferOnly = true
        metalLayer.presentsWithTransaction = true
        metalLayer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer = metalLayer
        layerContentsRedrawPolicy = .never
        Task { [weak self] in
            let renderer = await SunburstRenderer.shared.value
            guard let self, let renderer else { return }
            self.renderer = renderer
            self.metalLayer.device = renderer.device
            self.rebuild()
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }

    // MARK: Input from SwiftUI

    func update(snapshot new: MapSnapshot?, selection: Set<NodeID>) {
        if selection != selected {
            selected = selection
            if new?.generation == snapshot?.generation && new?.focus == snapshot?.focus { updateSelection(); draw() }
        }
        guard let new, new.generation != snapshot?.generation || new.focus != snapshot?.focus
                || new.geometry != snapshot?.geometry else { return }
        let kind = Transition.kind(from: snapshot, to: new,
                                   reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        let old = snapshot
        snapshot = new
        setHovered(nil)
        guard kind != .none, renderer != nil, window != nil else { rebuild(); return }
        build(from: old, kind: kind)
        transitionLength = kind == .fade ? 0.12 : 0.25
        transitionStart = CACurrentMediaTime()
        uniforms.t = 0
        if link == nil {
            let link = displayLink(target: self, selector: #selector(step))
            link.add(to: .main, forMode: .common)
            self.link = link
        }
        draw()
        if kind != .fade, let model {
            let crumb = new.breadcrumb.last.map(model.displayName) ?? ""
            NSAccessibility.post(element: NSApp.mainWindow as Any, notification: .announcementRequested,
                                 userInfo: [.announcement: "Now in \(crumb), \(Format.bytes(new.focusSize))",
                                            .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
    }

    @objc private func step(_ link: CADisplayLink) {
        let x = min((CACurrentMediaTime() - transitionStart) / transitionLength, 1)
        uniforms.t = Float(x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2)
        if x >= 1 {
            link.invalidate()
            self.link = nil
            rebuild()
        } else {
            draw()
        }
    }

    private var animating: Bool { link != nil }

    /// Static instances for the current snapshot, then one frame.
    private func rebuild() {
        build(from: nil, kind: .none)
        uniforms.t = 1
        draw()
    }

    private func build(from old: MapSnapshot?, kind: Transition) {
        guard let renderer, let snapshot else { instanceCount = 0; return }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let list = Transition.instances(from: old, to: snapshot, kind: kind) { Palette.colour(for: $0, dark: dark) }
        instanceCount = list.count
        instances = list.isEmpty ? nil : list.withUnsafeBytes {
            renderer.device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)
        }
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        uniforms.centreRadius = Float(snapshot.geometry.centreRadius)
        uniforms.ringWidth = Float(snapshot.geometry.ringWidth)
        uniforms.contrast = contrast ? 1 : 0
        uniforms.inset = contrast ? 0.5 : 0.25
        uniforms.separator = dark ? [0, 0, 0, 1] : [0.1, 0.1, 0.1, 1]
        uniforms.stripe = dark ? [0, 0, 0, contrast ? 0.6 : 0.35] : [1, 1, 1, contrast ? 0.8 : 0.5]
        updateSelection()
    }

    private func updateSelection() {
        uniforms.selected = ArcInstance.none
        guard selected.count == 1, let id = selected.first, let snapshot else { return }
        if let i = snapshot.arcs.firstIndex(where: { $0.id == id && !$0.isSmallerItems }) { uniforms.selected = UInt32(i) }
    }

    // MARK: Drawing

    override func layout() {
        super.layout()
        updateDrawableSize()
        model?.radius = max(min(bounds.width, bounds.height) / 2 - 16, 40)
        draw()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateDrawableSize()
        draw()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if !animating { rebuild() }
    }

    private func updateDrawableSize() {
        let scale = window?.backingScaleFactor ?? 2
        metalLayer.contentsScale = scale
        let size = CGSize(width: max(bounds.width * scale, 1), height: max(bounds.height * scale, 1))
        if metalLayer.drawableSize != size { metalLayer.drawableSize = size }
    }

    private func draw() {
        guard let renderer, window != nil, bounds.width > 0, bounds.height > 0 else { return }
        let t0 = CACurrentMediaTime()
        guard let drawable = metalLayer.nextDrawable(), let buffer = renderer.queue.makeCommandBuffer() else { return }
        uniforms.viewSize = SIMD2(Float(bounds.width), Float(bounds.height))
        uniforms.scale = Float(metalLayer.contentsScale)
        renderer.encode(buffer, texture: drawable.texture, instances: instances, count: instanceCount, uniforms: uniforms)
        Self.framesDrawn += 1
        Self.onFrame?(CACurrentMediaTime() - t0, buffer, snapshot?.arcs.count ?? 0)
        buffer.commit()
        // Presented with the window's next Core Animation commit, so the map and the SwiftUI text above it change
        // together, and a frame drawn while nothing else changes still reaches the screen.
        buffer.waitUntilScheduled()
        drawable.present()
    }

    // MARK: Hit testing and the pointer

    /// The slice or centre under a point in view coordinates.
    func hit(_ point: CGPoint) -> MapSnapshot.Hit? {
        snapshot?.hit(x: point.x - bounds.midX, y: point.y - bounds.midY)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }

    override func mouseMoved(with event: NSEvent) { hover(at: convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { setHovered(nil) }

    /// Hovers the slice under a point; also used by UIShots.
    func hover(at point: CGPoint) {
        guard !animating else { return }
        if case .arc(let i)? = hit(point) { setHovered(i) } else { setHovered(nil) }
        model?.hover.point = point
    }

    private func setHovered(_ index: Int?) {
        guard index != hovered else { return }
        hovered = index
        uniforms.hovered = index.map(UInt32.init) ?? ArcInstance.none
        guard let model else { return }
        if let index, let arc = snapshot?.arcs[index] {
            uniforms.hoverAngle = Float((arc.start + arc.end) / 2)
            uniforms.hoverInner = Float(arc.ring) - 1
            model.hover.arc = arc
            model.hover.name = ""
            if !arc.isSmallerItems {
                Task { [model] in
                    let name = await model.store.name(arc.id)
                    if model.hover.arc == arc { model.hover.name = name }
                }
            }
        } else {
            model.hover.arc = nil
        }
        if !animating { draw() }
        NSAccessibility.post(element: self, notification: .selectedChildrenChanged)
    }

    /// A slice under the button: pressed on release, or dragged out once the pointer moves (PLAN 2.4).
    private var pressed: (arc: Arc, point: CGPoint, clicks: Int)?
    /// The pressed slice's paths, or the selection's when the slice is in it; fetched on mouse down.
    private var dragURLs: [URL] = []

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        pressed = nil
        dragURLs = []
        let point = convert(event.locationInWindow, from: nil)
        guard let model, !animating, let hit = hit(point), let snapshot else { return }
        switch hit {
        case .centre:
            if event.clickCount == 1 { model.up() }
        case .arc(let i):
            let arc = snapshot.arcs[i]
            pressed = (arc, point, event.clickCount)
            guard !arc.isSmallerItems else { return }
            let ids = model.selection.contains(arc.id) ? model.selection.sorted() : [arc.id]
            Task { [weak self, model] in
                let paths = await model.store.paths(ids)
                if let self, self.pressed?.arc == arc { self.dragURLs = paths.map { URL(fileURLWithPath: $0) } }
            }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let pressed, !dragURLs.isEmpty, hypot(point.x - pressed.point.x, point.y - pressed.point.y) > 4 else { return }
        self.pressed = nil
        let items = dragURLs.map { url in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            item.setDraggingFrame(NSRect(x: point.x - 16, y: point.y - 16, width: 32, height: 32),
                                  contents: Icons.icon(name: url.lastPathComponent, flags: pressed.arc.flags))
            return item
        }
        beginDraggingSession(with: items, event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        guard let pressed else { return }
        self.pressed = nil
        press(pressed.arc, clicks: pressed.clicks)
    }

    /// A click on a slice: folders become the centre, files are selected, double-click opens Quick Look.
    private func press(_ arc: Arc, clicks: Int = 1) {
        guard let model else { return }
        if arc.isSmallerItems {
            // Shows the folder whose small items these are, so the list lists them.
            if arc.id != model.focus { model.open(arc.id) }
        } else if arc.flags.isFolder && !arc.flags.contains(.dataless) {
            model.open(arc.id)
        } else if clicks >= 2 {
            model.quickLook([arc.id])
        } else {
            model.selection = [arc.id]
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard case .arc(let i)? = hit(convert(event.locationInWindow, from: nil)), let arc = snapshot?.arcs[i],
              !arc.isSmallerItems, let model else { return nil }
        model.selection = [arc.id]
        return ItemMenu.make(for: [arc.id], model: model)
    }

    // MARK: Keyboard (PLAN 2.8)

    override func keyDown(with event: NSEvent) {
        guard let model, let snapshot else { return super.keyDown(with: event) }
        switch event.specialKey {
        case .leftArrow?: moveSelection(by: -1, in: snapshot)
        case .rightArrow?: moveSelection(by: 1, in: snapshot)
        case .downArrow?, .carriageReturn?, .enter?:
            if let id = model.selection.first, model.canOpen(id) { model.open(id) }
        case .upArrow?: model.up()
        default:
            if event.keyCode == 53 { model.up() }  // Escape
            else if event.charactersIgnoringModifiers == " " { model.quickLook(model.selection) }
            else { super.keyDown(with: event) }
        }
    }

    /// Previous or next slice in the selected slice's ring; the first slice of ring 1 when nothing is selected.
    private func moveSelection(by step: Int, in snapshot: MapSnapshot) {
        guard let model else { return }
        let current = model.selection.count == 1
            ? snapshot.arcs.firstIndex { $0.id == model.selection.first && !$0.isSmallerItems } : nil
        guard let current else {
            if let first = snapshot.arcs(ring: 1).first(where: { !$0.isSmallerItems }) { model.selection = [first.id] }
            return
        }
        let ring = Int(snapshot.arcs[current].ring)
        let range = snapshot.ringStarts[ring - 1]..<snapshot.ringStarts[ring]
        var i = current
        repeat {
            i = range.lowerBound + (i - range.lowerBound + step + range.count) % range.count
        } while snapshot.arcs[i].isSmallerItems && i != current
        model.selection = [snapshot.arcs[i].id]
    }

    // MARK: Accessibility (PLAN 2.10)

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { "Disk map of \(model?.title ?? "")" }

    /// Up to 60 slices of ring 1. Ring 1 holds the focus's children in the order of the list's rows.
    override func accessibilityChildren() -> [Any]? {
        guard let snapshot, let model else { return [] }
        let ring = Array(snapshot.arcs(ring: 1).prefix(60))
        return ring.enumerated().map { position, arc in
            let element = SliceElement(index: snapshot.ringStarts[0] + position) { [weak self] in self?.press(arc) }
            element.setAccessibilityRole(.button)
            element.setAccessibilityLabel(SliceElement.label(for: arc, name: snapshot.rows[safe: position]?.name,
                                                             focusSize: snapshot.focusSize, position: position + 1,
                                                             of: ring.count))
            element.setAccessibilityParent(self)
            element.setAccessibilityFrameInParentSpace(bounds(of: arc))
            if !arc.isSmallerItems {
                element.setAccessibilityCustomActions([
                    NSAccessibilityCustomAction(name: "Quick Look") { model.quickLook([arc.id]); return true },
                    NSAccessibilityCustomAction(name: "Reveal in Finder") { model.reveal([arc.id]); return true },
                    NSAccessibilityCustomAction(name: "Add to Collector") {
                        Task { await model.collector?.add([arc.id]) }
                        return true
                    },
                ])
            }
            return element
        }
    }

    override func accessibilitySelectedChildren() -> [Any]? {
        guard let hovered, let children = accessibilityChildren() as? [SliceElement] else { return [] }
        return children.filter { $0.index == hovered }
    }

    /// The slice's bounding box in view coordinates (y down).
    func bounds(of arc: Arc) -> CGRect {
        guard let geometry = snapshot?.geometry else { return .zero }
        let r0 = geometry.innerRadius(ring: Int(arc.ring)), r1 = r0 + geometry.ringWidth
        var points: [CGPoint] = []
        let steps = max(Int((arc.end - arc.start) / 0.2), 1)
        for k in 0...steps {
            let a = arc.start + (arc.end - arc.start) * Double(k) / Double(steps)
            for r in [r0, r1] { points.append(CGPoint(x: bounds.midX + sin(a) * r, y: bounds.midY - cos(a) * r)) }
        }
        let xs = points.map(\.x), ys = points.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }
}

extension SunburstView: NSDraggingSource {
    /// Copy only: Finder copies, and never moves, what is dragged out of the map.
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

/// One slice of the first ring for VoiceOver: "Movies, folder, 212 GB, 31 per cent, 3 of 23".
nonisolated final class SliceElement: NSAccessibilityElement {
    let index: Int
    private let action: @MainActor @Sendable () -> Void

    init(index: Int, action: @escaping @MainActor @Sendable () -> Void) {
        self.index = index
        self.action = action
        super.init()
    }

    static func label(for arc: Arc, name: String?, focusSize: UInt64, position: Int, of count: Int) -> String {
        let kind = arc.isSmallerItems ? "smaller items" : arc.flags.isFolder ? "folder" : "file"
        let share = focusSize == 0 ? 0 : Int((Double(arc.size) / Double(focusSize) * 100).rounded())
        let title = arc.isSmallerItems ? "Smaller items" : name ?? ""
        let parts = arc.isSmallerItems ? [title] : [title, kind]
        return (parts + [Format.bytes(arc.size), "\(share) per cent", "\(position) of \(count)"]).joined(separator: ", ")
    }

    override func accessibilityPerformPress() -> Bool {
        let action = action
        MainActor.assumeIsolated { action() }
        return true
    }
}

struct SunburstMap: NSViewRepresentable {
    let model: MapModel
    let snapshot: MapSnapshot?
    let selection: Set<NodeID>

    func makeNSView(context: Context) -> SunburstView {
        let view = SunburstView()
        view.model = model
        return view
    }

    func updateNSView(_ view: SunburstView, context: Context) {
        view.update(snapshot: snapshot, selection: selection)
    }
}
