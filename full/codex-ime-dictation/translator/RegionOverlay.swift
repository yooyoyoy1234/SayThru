import AppKit
import CoreVideo
import Vision
import VisionKit

struct ScreenRegion {
    let display: CGDirectDisplayID
    let displayFrame: CGRect
    let frame: CGRect
    let scale: CGFloat

    // AppKit places the origin at the bottom left. ScreenCaptureKit measures
    // sourceRect from the top left of the selected display, in points.
    var sourceRect: CGRect {
        CGRect(x: frame.minX - displayFrame.minX, y: displayFrame.maxY - frame.maxY,
               width: frame.width, height: frame.height)
    }
    init?(screen: NSScreen, frame: NSRect) {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        let clipped = frame.standardized.intersection(screen.frame)
        guard !clipped.isNull, clipped.width >= 12, clipped.height >= 10 else { return nil }
        display = number.uint32Value; displayFrame = screen.frame; self.frame = clipped; scale = screen.backingScaleFactor
    }
}

@MainActor
private final class SelectionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
private final class RegionSelectionView: NSView {
    let completed: (CGRect?) -> Void
    private var anchor: NSPoint?
    private var selection = NSRect.zero
    init(frame: NSRect, completed: @escaping (CGRect?) -> Void) {
        self.completed = completed
        super.init(frame: frame)
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:completed:)") }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { completed(nil) } else { super.keyDown(with: event) }
    }
    override func cancelOperation(_ sender: Any?) { completed(nil) }
    override func mouseDown(with event: NSEvent) { anchor = convert(event.locationInWindow, from: nil); mouseDragged(with: event) }
    override func mouseDragged(with event: NSEvent) {
        guard let anchor else { return }
        let p = convert(event.locationInWindow, from: nil)
        selection = NSRect(x: min(anchor.x,p.x), y: min(anchor.y,p.y), width: abs(anchor.x-p.x), height: abs(anchor.y-p.y)).intersection(bounds)
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        guard let window, selection.width >= 12, selection.height >= 10 else { completed(nil); return }
        completed(window.convertToScreen(convert(selection, to: nil)))
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.22).setFill()
        let shade = NSBezierPath(rect: bounds)
        if !selection.isEmpty { shade.appendRect(selection) }
        shade.windingRule = .evenOdd; shade.fill()
        if !selection.isEmpty {
            NSColor.white.setStroke()
            let edge = NSBezierPath(rect: selection.insetBy(dx: 1, dy: 1))
            edge.lineWidth = 2; edge.stroke()
        } else {
            let text = "拖曳選擇持續翻譯範圍　·　Esc 取消" as NSString
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 16, weight: .medium),
                                                      .foregroundColor: NSColor.white, .backgroundColor: NSColor.black.withAlphaComponent(0.75)]
            let size = text.size(withAttributes: attrs)
            text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY), withAttributes: attrs)
        }
    }
}

@MainActor
final class RegionPicker {
    private var panels = [NSPanel]()
    private var previous: NSRunningApplication?
    func show(_ completion: @escaping (ScreenRegion?) -> Void) {
        close()
        previous = NSWorkspace.shared.frontmostApplication
        let screens = NSScreen.screens
        guard !screens.isEmpty else { completion(nil); return }
        let mouse = NSEvent.mouseLocation
        var key: NSPanel?
        for screen in screens {
            let p = SelectionPanel(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            p.title = "圈選持續翻譯範圍"; p.setFrame(screen.frame, display: false)
            p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
            p.level = .screenSaver; p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            let v = RegionSelectionView(frame: NSRect(origin: .zero, size: screen.frame.size)) { [weak self] rect in
                guard let self, !panels.isEmpty else { return }
                let region = rect.flatMap { ScreenRegion(screen: screen, frame: $0) }
                close(); completion(region)
            }
            p.contentView = v; p.makeFirstResponder(v)
            panels.append(p); p.orderFrontRegardless()
            if screen.frame.contains(mouse) { key = p }
        }
        NSApp.activate(ignoringOtherApps: true)
        (key ?? panels.first)?.makeKeyAndOrderFront(nil)
    }
    func close() {
        guard !panels.isEmpty else { return }
        for panel in panels { panel.orderOut(nil); panel.close() }
        panels.removeAll()
        if NSApp.isActive, let previous, previous.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previous.activate(options: [])
        }
        previous = nil
    }
}

/// Desktop icon titles (including folders and names split over multiple rows)
/// are outside application windows. No filename list or extension guesses.
/// Convert global, top-left window bounds to bottom-left capture coordinates.
struct CaptionCoverage: Equatable, Sendable {
    let windows: [CGRect]

    let isDesktop: Bool

    init(capture: CGRect, frames: [CGRect]?) {
        windows = (frames ?? []).compactMap { frame in
            let box = frame.intersection(capture)
            guard !box.isNull, !box.isEmpty else { return nil }
            return CGRect(x: (box.minX - capture.minX) / capture.width,
                          y: (capture.maxY - box.maxY) / capture.height,
                          width: box.width / capture.width, height: box.height / capture.height)
        }
        // A failed window query also hides captions, but must never trigger a hint.
        isDesktop = frames != nil && windows.isEmpty
    }

    static func current(in region: ScreenRegion) -> Self {
        let display = CGDisplayBounds(region.display)
        let capture = region.sourceRect.offsetBy(dx: display.minX, dy: display.minY)
        let own = ProcessInfo.processInfo.processIdentifier
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements], kCGNullWindowID)
        let frames = (list as? [[String:Any]])?.compactMap { info -> CGRect? in
            guard let level = info[kCGWindowLayer as String] as? Int,
                  level >= 0, level <= Int(CGWindowLevelForKey(.popUpMenuWindow)),
                  let pid = info[kCGWindowOwnerPID as String] as? Int32, pid != own,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation:bounds as CFDictionary),
                  frame.intersects(capture) else { return nil }
            return frame
        }
        return Self(capture:capture,frames:frames)
    }

    func visibleRows(_ rows: [ScreenLine]) -> [ScreenLine] {
        rows.compactMap { row in
            // Require one window to contain the entire row. A desktop label
            // under the edge of a window must not be partially translated.
            guard let host = windows.first(where: { $0.contains(row.box) }) else { return nil }
            var kept = row
            kept.bands = row.bands.map { band in
                guard var surface = band.surface else { return band }
                surface.clearWidthOnRight = min(surface.clearWidthOnRight, max(0,host.maxX-band.box.maxX))
                return CaptionBand(box:band.box,surface:surface)
            }
            return kept
        }
    }
}

/// Only the first complete frame of a manual selection is eligible. Moving a
/// window away or changing the source language must not trigger another hint.
struct DesktopSkipCheck {
    private var pending: Bool

    init(selection: CaptionCoverage?) {
        pending = selection?.isDesktop == true
    }

    mutating func shouldInspect(_ coverage: CaptionCoverage) -> Bool {
        defer { pending = false }
        return pending && coverage.isDesktop
    }

    // Only ask whether the crop contains text. Never request a transcript,
    // enumerate desktop files, or pass these observations to translation.
    static func hasText(in pixel: CVPixelBuffer, scale: CGFloat) async -> Bool {
        let height = CGFloat(CVPixelBufferGetHeight(pixel)) / scale
        if ImageAnalyzer.isSupported,
           let result = try? await ImageAnalyzer().analyze(pixel, orientation: .up, configuration: .init(.text)) {
            if result.hasResults(for: .text) { return true }
            // Do not second-guess a negative result on a larger crop. Fast
            // recognition can treat the silhouette of a folder as a glyph.
            if height > 32 { return false }
        }
        guard !Task.isCancelled else { return false }
        // Covers older Macs and tightly cropped, single-character labels.
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        do {
            try VNImageRequestHandler(cvPixelBuffer: pixel).perform([request])
            return request.results?.contains { (5...30).contains($0.boundingBox.height * height) } == true
        } catch { return false }
    }
}

struct CaptionSurface: Equatable, Sendable {
    // Samples are sRGB, in image order (top left first).
    let corners: [UInt32]
    var clearWidthOnRight: CGFloat = 0

    var ink: UInt32?
    private static let linearChannel: [Double] = (0...255).map {
        let v = Double($0) / 255
        return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }
    private static func luminance(_ rgb: UInt32) -> Double {
        0.2126 * linearChannel[Int(rgb >> 16)] + 0.7152 * linearChannel[Int((rgb >> 8) & 255)] + 0.0722 * linearChannel[Int(rgb & 255)]
    }
    var darkInk: Bool {
        let values = corners.map(Self.luminance)
        return (values.min()! + 0.05) / 0.05 >= 1.05 / (values.max()! + 0.05)
    }
    var foreground: NSColor {
        guard let ink else { return darkInk ? .black : .white }
        return NSColor(srgbRed: CGFloat(ink >> 16)/255, green: CGFloat((ink >> 8) & 255)/255, blue: CGFloat(ink & 255)/255, alpha: 1)
    }

    fileprivate static func distance(_ a: UInt32, _ b: UInt32) -> Int {
        max(abs(Int(a >> 16) - Int(b >> 16)),
            abs(Int((a >> 8) & 255) - Int((b >> 8) & 255)),
            abs(Int(a & 255) - Int(b & 255)))
    }

    func image() -> CGImage? {
        let pixels = corners.flatMap { [UInt8(($0 >> 16) & 255), UInt8(($0 >> 8) & 255), UInt8($0 & 255), UInt8(255)] }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: 2, height: 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 8,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    static func apply(to rows: [ScreenLine], in pixel: CVPixelBuffer) -> [ScreenLine] {
        guard CVPixelBufferGetPixelFormatType(pixel) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(pixel, .readOnly) == kCVReturnSuccess else { return rows }
        defer { CVPixelBufferUnlockBaseAddress(pixel, .readOnly) }
        guard let bytes = CVPixelBufferGetBaseAddress(pixel)?.assumingMemoryBound(to: UInt8.self) else { return rows }
        let w = CVPixelBufferGetWidth(pixel), h = CVPixelBufferGetHeight(pixel), stride = CVPixelBufferGetBytesPerRow(pixel)
        func color(_ x: Int, _ y: Int) -> UInt32 {
            let i = min(h - 1, max(0, y)) * stride + min(w - 1, max(0, x)) * 4
            return UInt32(bytes[i+2]) << 16 | UInt32(bytes[i+1]) << 8 | UInt32(bytes[i])
        }
        return rows.map { row in
            let box = CGRect(x: row.box.minX * CGFloat(w), y: (1 - row.box.maxY) * CGFloat(h),
                             width: row.box.width * CGFloat(w), height: row.box.height * CGFloat(h))
            // Tight text bounds contain the strokes and their shadows. In a
            // gradient those strokes may be the only repeated colour. Use a
            // small strip outside each corner, keeping a real sampled RGB
            // value near the median, not the most common pixel inside a glyph.
            let pad = max(1, min(4, Int((box.height * 0.12).rounded())))
            func sample(_ right: Bool, _ bottom: Bool) -> UInt32 {
                let edgeX = right ? Int(ceil(box.maxX)) : Int(floor(box.minX)) - 1
                let edgeY = bottom ? Int(ceil(box.maxY)) : Int(floor(box.minY)) - 1
                let sx = right ? 1 : -1, sy = bottom ? 1 : -1
                let reach = min(0.33 * box.width, 1.4 * box.height)
                var pixels = [UInt32]()
                pixels.reserveCapacity(21)
                for i in 0..<7 {
                    let u = (CGFloat(i) + 0.5) / 7
                    let x = edgeX - sx * Int(ceil(u * reach))
                    let y = edgeY - sy * Int(ceil(u * 0.48 * box.height))
                    for offset in [0,pad] {
                        let v = edgeY + sy * offset
                        if v >= 0 && v < h { pixels.append(color(x,v)) }
                    }
                    let side = edgeX + sx * pad
                    if side >= 0 && side < w { pixels.append(color(side,y)) }
                }
                if pixels.isEmpty { return color(edgeX,edgeY) }
                pixels.sort { luminance($0) < luminance($1) }
                return pixels[pixels.count / 2]
            }
            var surface = CaptionSurface(corners: [sample(false,false), sample(true,false),
                                                    sample(false,true), sample(true,true)])
            let shades = surface.corners.map(luminance)
            let black = (shades.min()! + 0.05) / 0.05
            let white = 1.05 / (shades.max()! + 0.05)
            if max(black,white) < 4.5 {
                // A picture or split background has no single readable ink.
                // Keep the fallback local to the source band.
                surface = CaptionSurface(corners:Array(repeating:0x252932,count:4))
            } else if max(black,white) >= 7 {
                // Only retain original ink when it stays readable even at
                // the least favourable point. Never reuse washed-out grey.
                var palette = [UInt32:Int]()
                for y in 0..<8 {
                    for x in 0..<20 {
                        let rgb = color(Int(box.minX + (CGFloat(x)+0.5)*box.width/20),
                                        Int(box.minY + (CGFloat(y)+0.5)*box.height/8))
                        palette[rgb,default:0] += 1
                    }
                }
                surface.ink = palette.filter { rgb,count in
                    guard count >= 3 else { return false }
                    let ink = luminance(rgb)
                    return shades.allSatisfy { (max(ink,$0)+0.05)/(min(ink,$0)+0.05) >= 7 }
                }.max { a,b in a.value == b.value ? a.key < b.key : a.value < b.value }?.key
            }
            // A short form label may expand into verified empty space, up to the
            // first border, glyph or bubble corner. Erasure never expands with it.
            let start = max(0, Int(ceil(box.maxX)))
            let end = min(w, start + Int(min(160, box.height * 4)))
            if start < end {
                var x = start
                while x < end {
                    let clear = [0.08, 0.50, 0.92].allSatisfy { v in
                        let rgb = color(x, Int(box.minY + v * box.height))
                        return distance(rgb, surface.corners[v < 0.5 ? 1 : 3]) < 18
                    }
                    if !clear { break }
                    x += 1
                }
                surface.clearWidthOnRight = max(0, CGFloat(x - start) - box.height * 0.32) / CGFloat(w)
            }
            var line = row
            line.bands = [CaptionBand(box: row.box, surface: surface)]
            return line
        }
    }
}

struct CaptionBand: Equatable, Sendable {
    let box: CGRect
    let surface: CaptionSurface?
}

struct ScreenLine: Equatable, Sendable {
    var text: String
    let box: CGRect
    var lineHeight: CGFloat? = nil
    var rowCount: Int = 1
    var bands: [CaptionBand] = []
    var marker = ""

    var sourceBands: [CaptionBand] { bands.isEmpty ? [CaptionBand(box: box, surface: nil)] : bands }
    var displayText: String { marker.isEmpty ? text : marker + " " + text }

    private static let cjk = CharacterSet(charactersIn: "\u{3000}"..."\u{30ff}").union(CharacterSet(charactersIn: "\u{3400}"..."\u{9fff}"))
    private static let listStart = try! NSRegularExpression(pattern: #"^(?:[•●▪◦‣]|[-*–](?=\s)|[0-9０-９]{1,3}[.)、](?![0-9０-９])|[（(][0-9０-９]{1,3}[）)])\s*"#)

    static func paragraphs(_ rows: [ScreenLine]) -> [ScreenLine] {
        var groups = [ScreenLine]()
        var last: ScreenLine?
        for var row in rows {
            if let prefix = listStart.firstMatch(in: row.text, range: NSRange(row.text.startIndex..., in: row.text)),
               let range = Range(prefix.range, in: row.text), range.upperBound != row.text.endIndex {
                row.marker = row.text[range].trimmingCharacters(in: .whitespaces)
                row.text = String(row.text[range.upperBound...])
            }
            defer { last = row }
            guard let previous = last, let group = groups.last else { groups.append(row); continue }
            let h = max(previous.box.height, row.box.height)
            let gap = previous.box.minY - row.box.maxY
            let advance = previous.box.width / CGFloat(max(1, previous.text.count))
            let indent = row.box.minX - group.box.minX
            let aligned = abs(indent) <= 0.012 || (!group.marker.isEmpty && indent >= 0 && indent < advance * 3)
            let left = min(row.box.minX, previous.box.minX), right = max(row.box.maxX, previous.box.maxX)
            let touchesColumn = rows.contains { other in
                guard other.box != row.box && other.box != previous.box,
                      other.box.midY > row.box.minY && other.box.midY < previous.box.maxY else { return false }
                return other.box.minX < right + advance * 2 && other.box.maxX > left - advance * 2
            }
            let surfacesMatch: Bool
            if let upper = previous.bands.last?.surface, let lower = row.bands.first?.surface {
                surfacesMatch = CaptionSurface.distance(upper.corners[2], lower.corners[0]) < 30
            } else { surfacesMatch = true }
            guard row.marker.isEmpty, previous.text.count >= 12, previous.box.width >= 0.23, aligned,
                  min(previous.box.height,row.box.height) >= h * 0.72, gap >= -0.12*h, gap <= 0.78*h,
                  surfacesMatch, !touchesColumn, group.rowCount < 12 else { groups.append(row); continue }
            let tight = group.text.unicodeScalars.last.map(cjk.contains) == true && row.text.unicodeScalars.first.map(cjk.contains) == true
            groups[groups.count-1] = ScreenLine(text: group.text + (tight ? "" : " ") + row.text,
                box: group.box.union(row.box), lineHeight: group.lineHeight ?? previous.box.height,
                rowCount: group.rowCount + 1, bands: group.sourceBands + row.sourceBands, marker: group.marker)
        }
        return groups
    }
}

/// Only paint behind the original lines. The space between them and the area
/// into which the translation wraps remain transparent to the real app.
private final class CaptionCanvas: NSView {
    var bands: [CaptionBand] = [] { didSet { needsDisplay = true } }
    func physical(_ b: CGRect) -> CGRect {
        CGRect(x: b.minX*bounds.width, y: b.minY*bounds.height, width: b.width*bounds.width, height: b.height*bounds.height)
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.clear(dirtyRect)
        for band in bands {
            let rect = physical(band.box)
            guard rect.intersects(dirtyRect) else { continue }
            if let surface = band.surface, let image = surface.image() {
                context.interpolationQuality = .high
                context.draw(image, in: rect)
            } else { NSColor.windowBackgroundColor.setFill(); rect.fill() }
        }
    }
}

@MainActor
final class RegionCaptions {
    let panel: NSPanel
    private let canvas: CaptionCanvas
    private(set) var hintPanel: NSPanel?
    private var dismissHint: Task<Void, Never>?
    private var previous = [ScreenLine]()
    private var previousObstacles = [CGRect]()
    init(region: ScreenRegion) {
        panel = NSPanel(contentRect: region.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.setFrame(region.frame, display: false)
        panel.title = "原位畫面譯文"; panel.isOpaque = false; panel.backgroundColor = .clear
        panel.hasShadow = false; panel.ignoresMouseEvents = true; panel.isReleasedWhenClosed = false
        panel.level = .statusBar; panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        canvas = CaptionCanvas(frame: NSRect(origin: .zero, size: region.frame.size))
        canvas.setAccessibilityElement(false)
        panel.contentView = canvas
        panel.orderFrontRegardless()
    }

    func showDesktopHint(_ message: String) {
        guard hintPanel == nil, let screen = panel.screen else { return }
        let label = NSTextField(labelWithString: message)
        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.textColor = .white
        label.alignment = .center
        label.sizeToFit()
        let safe = screen.visibleFrame.insetBy(dx: 8, dy: 8)
        let width = min(ceil(label.frame.width) + 32, safe.width)
        let height = ceil(label.frame.height) + 18
        let crop = panel.frame
        let x = min(max(crop.midX - width / 2, safe.minX), safe.maxX - width)
        let above = crop.maxY + 8
        let below = crop.minY - height - 8
        let y = above + height <= safe.maxY ? above : (below >= safe.minY ? below : safe.maxY - height)
        let frame = CGRect(x: x.rounded(), y: y.rounded(), width: width, height: height)
        let hint = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        hint.isOpaque = false
        hint.backgroundColor = .clear
        hint.isReleasedWhenClosed = false
        hint.ignoresMouseEvents = true
        hint.hidesOnDeactivate = false
        hint.level = panel.level
        hint.collectionBehavior = panel.collectionBehavior
        let body = NSView(frame: CGRect(origin: .zero, size: frame.size))
        body.wantsLayer = true
        body.layer?.backgroundColor = NSColor(white: 0.10, alpha: 0.96).cgColor
        body.layer?.cornerRadius = 12
        label.frame = body.bounds.insetBy(dx: 12, dy: 9)
        body.addSubview(label)
        hint.contentView = body
        hintPanel = hint
        hint.orderFrontRegardless()
        dismissHint = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(2500)) } catch { return }
            self?.hideDesktopHint()
        }
    }

    private func hideDesktopHint() {
        dismissHint?.cancel()
        dismissHint = nil
        hintPanel?.close()
        hintPanel = nil
    }

    func display(_ translations: [ScreenLine], obstacles: [CGRect] = []) {
        if hintPanel != nil && (!obstacles.isEmpty || !translations.isEmpty) { hideDesktopHint() }
        guard translations != previous || obstacles != previousObstacles else { return }
        previous = translations; previousObstacles = obstacles
        let bounds = canvas.bounds
        let occupied = (obstacles.isEmpty ? translations.map(\.box) : obstacles).map(canvas.physical)
        var painted = [CaptionBand]()
        var renderedCount = 0
        for line in translations {
            let source = canvas.physical(line.box)
            let right = occupied.filter { $0.minX >= source.maxX && $0.minY < source.maxY && $0.maxY > source.minY }
                                .map(\.minX).min() ?? bounds.maxX
            let extra = line.rowCount == 1 ? (line.bands.first?.surface?.clearWidthOnRight ?? 0) * bounds.width : 0
            let width = min(right - source.minX, source.width + extra)
            var rect = CGRect(x: source.minX, y: source.minY, width: max(1, width), height: source.height).intersection(bounds)
            guard !rect.isEmpty else { continue }
            let label: NSTextField
            if renderedCount < canvas.subviews.count, let field = canvas.subviews[renderedCount] as? NSTextField { label = field }
            else {
                label = NSTextField(wrappingLabelWithString: "")
                label.isBezeled = false; label.drawsBackground = false
                label.setAccessibilityIdentifier("onscreen-translation")
                canvas.addSubview(label)
            }
            let content = line.displayText
            label.setAccessibilityLabel(content)
            label.maximumNumberOfLines = line.rowCount
            label.lineBreakMode = line.rowCount == 1 ? .byTruncatingTail : .byWordWrapping
            label.cell?.truncatesLastVisibleLine = true
            let color: NSColor = line.bands.first?.surface?.foreground ?? .labelColor
            let rowHeight = (line.lineHeight ?? line.box.height) * bounds.height
            let size = min(32, max(11, (rowHeight * 0.83).rounded()))
            let minimum = min(size, max(11, ceil(size * 0.85)))
            let style = NSMutableParagraphStyle()
            style.alignment = .natural
            // Short icon captions should stay centred over the original text,
            // not over the original plus any empty space found to its right.
            if line.rowCount == 1 && line.marker.isEmpty && content.count <= 16 {
                let natural = (content as NSString).size(withAttributes:[.font:NSFont.systemFont(ofSize:size)])
                if natural.width + 4 <= source.width {
                    style.alignment = .center
                    rect = source.intersection(bounds)
                }
            }
            var pointSize = size
            while true {
                let font = NSFont.systemFont(ofSize: pointSize)
                style.headIndent = line.marker.isEmpty ? 0 : ((line.marker + " ") as NSString).size(withAttributes: [.font:font]).width
                let value = NSAttributedString(string: content, attributes: [.font:font, .foregroundColor:color, .paragraphStyle:style])
                label.attributedStringValue = value
                let measure = CGSize(width: max(1, rect.width - 4), height: CGFloat.greatestFiniteMagnitude)
                let measured = value.boundingRect(with: measure, options: [.usesLineFragmentOrigin, .usesFontLeading])
                let fits = measured.height <= rect.height + 1 && measured.width <= measure.width + 1
                if fits || pointSize <= minimum { break }
                pointSize -= 1
            }
            if line.rowCount == 1 {
                // Text fields clip descenders if the recognized ink is shorter
                // than the font line box. Keep the extra padding transparent.
                let height = ceil(label.intrinsicContentSize.height)
                if height > 0 && height <= source.height + 6 {
                    rect.origin.y = (source.midY - height / 2).rounded()
                    rect.size.height = height
                    rect = rect.intersection(bounds)
                }
            }
            guard !rect.isEmpty else { continue }
            label.frame = rect
            painted.append(contentsOf:line.sourceBands)
            renderedCount += 1
        }
        canvas.bands = painted
        for extra in canvas.subviews.dropFirst(renderedCount) { extra.removeFromSuperview() }
    }
    func close() { hideDesktopHint(); panel.orderOut(nil); panel.close() }
}
