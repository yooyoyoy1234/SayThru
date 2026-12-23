import AppKit

@main enum LiveRegionTest {
    // Draw synthetic labels. Never capture the user's desktop or query filenames.
    private static func sample(_ title: String, icon: Bool = true) -> CVPixelBuffer {
        let w = 192, h = 120
        var out: CVPixelBuffer?
        precondition(CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, nil, &out) == kCVReturnSuccess)
        let px = out!
        CVPixelBufferLockBaseAddress(px, [])
        defer { CVPixelBufferUnlockBaseAddress(px, []) }
        let context = CGContext(data: CVPixelBufferGetBaseAddress(px), width: w, height: h,
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(px), space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)!
        context.setFillColor(CGColor(red: 0.13, green: 0.19, blue: 0.37, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        if icon {
            context.setFillColor(CGColor(red: 0.28, green: 0.65, blue: 0.89, alpha: 1))
            context.fill(CGRect(x: 64, y: 54, width: 64, height: 50))
        }
        let text = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.white
        ])
        context.textPosition = CGPoint(x: CGFloat(w)/2 - text.size().width/2, y: 20)
        CTLineDraw(CTLineCreateWithAttributedString(text), context)
        return px
    }

    @MainActor private static func checkHint(_ region: ScreenRegion, _ screen: NSScreen,
                                             desktop: CaptionCoverage, mixed: CaptionCoverage) async {
        let unknown = CaptionCoverage(capture: region.frame, frames: nil)
        for initial in [nil, unknown, mixed, desktop] {
            var check = DesktopSkipCheck(selection: initial)
            precondition(check.shouldInspect(desktop) == (initial == desktop))
            precondition(!check.shouldInspect(desktop))
        }
        for change in [mixed, unknown] {
            var moved = DesktopSkipCheck(selection: desktop)
            precondition(!moved.shouldInspect(change) && !moved.shouldInspect(desktop))
        }
        for (title, icon) in [("", false), ("", true), ("Photos", true), ("Summer Trip.mp4", false), ("照片", true)] {
            let result = await DesktopSkipCheck.hasText(in: sample(title, icon: icon), scale: 1)
            precondition(result == !title.isEmpty, "Unexpected desktop detection for '\(title)', icon=\(icon)")
        }
        print("PASS blank, icon, folder, filename, short Chinese label, mixed, failed lookup, once per selection")
        let message = "已略過桌面檔名"
        let hint = RegionCaptions(region: region)
        defer { hint.close() }
        let previousKey = NSApp.keyWindow
        hint.showDesktopHint(message)
        guard let toast = hint.hintPanel, let body = toast.contentView,
              let label = body.subviews.first as? NSTextField else { fatalError("Missing hint") }
        precondition(toast.ignoresMouseEvents && !toast.isKeyWindow && previousKey === NSApp.keyWindow)
        precondition(toast.isVisible && toast.styleMask.contains(.nonactivatingPanel))
        precondition(screen.visibleFrame.contains(toast.frame) && !toast.frame.intersects(region.frame))
        precondition(label.stringValue == message && label.frame.width >= label.intrinsicContentSize.width)
        if let path = ProcessInfo.processInfo.environment["SAYTHRU_HINT_PREVIEW"] {
            let bitmap = body.bitmapImageRepForCachingDisplay(in: body.bounds)!
            body.cacheDisplay(in: body.bounds, to: bitmap)
            try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
        }
        hint.display([])
        precondition(hint.hintPanel === toast)
        try? await Task.sleep(for: .milliseconds(2800))
        precondition(hint.hintPanel == nil && !toast.isVisible && hint.panel.isVisible)
        for display in NSScreen.screens {
            let area = display.visibleFrame
            let edge = ScreenRegion(screen: display, frame: CGRect(x: area.maxX - 48, y: area.maxY - 20, width: 48, height: 20))!
            let next = RegionCaptions(region: edge)
            next.showDesktopHint(message)
            let transient = next.hintPanel!
            precondition(area.contains(transient.frame) && !edge.frame.intersects(transient.frame))
            next.display([], obstacles: [CGRect(x: 0, y: 0, width: 0.5, height: 0.5)])
            precondition(!transient.isVisible && next.hintPanel == nil)
            next.close()
        }
        let cancelled = RegionCaptions(region: region)
        cancelled.showDesktopHint(message)
        let window = cancelled.hintPanel!
        cancelled.close()
        precondition(cancelled.hintPanel == nil && !window.isVisible)
        print("PASS click-through, no activation, timeout, display edges, reselect, app text and cancellation")
    }

    @MainActor static func main() async {
        NSApplication.shared.setActivationPolicy(.prohibited)
        guard let screen = NSScreen.screens.first else { fatalError("Requires a display") }
        let offset = NSPoint(x: screen.frame.minX + 70, y: screen.frame.minY + 95)
        let area = CGRect(origin: offset, size: CGSize(width: 500, height: 160))
        let region = ScreenRegion(screen: screen, frame: area)!
        precondition(region.sourceRect.minX == 70 && region.sourceRect.minY == screen.frame.height - 95 - 160)
        precondition(ScreenRegion(screen: screen, frame: CGRect(origin: offset, size: CGSize(width: 2, height: 3))) == nil)
        let view = RegionCaptions(region: region)
        defer { view.close() }
        let first = ScreenLine(text: "駅はどこですか？", box: CGRect(x: 0.12, y: 0.58, width: 0.48, height: 0.16))
        let next = ScreenLine(text: "明日出発します。", box: CGRect(x: 0.3, y: 0.15, width: 0.42, height: 0.16))
        view.display([first, next])
        let fields = view.panel.contentView!.subviews.compactMap { $0 as? NSTextField }
        precondition(fields.map(\.stringValue) == [first.text, next.text])
        precondition(view.panel.ignoresMouseEvents && view.panel.frame == area)
        let light = CaptionSurface(corners: Array(repeating: 0xECF5F8, count: 4))
        let dark = CaptionSurface(corners: Array(repeating: 0x252934, count: 4))
        precondition(light.darkInk && !dark.darkInk)
        var lightLine = first; lightLine.bands = [CaptionBand(box: first.box, surface: light)]
        var darkLine = next; darkLine.bands = [CaptionBand(box: next.box, surface: dark)]
        view.display([lightLine, darkLine])
        let colors = fields.map { $0.attributedStringValue.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor }
        precondition(colors == [.black, .white])
        precondition(!fields[0].drawsBackground && view.panel.contentView!.subviews[0] === fields[0])
        for (field, original) in zip(fields, [first, next]) {
            let midpoint = CGPoint(x: (original.box.midX * area.width), y: (original.box.midY * area.height))
            precondition(field.frame.contains(midpoint), "Translation must cover the original line")
        }
        let p1 = ScreenLine(text: "我用測試字卡驗證過。第一句原位顯示「駅はどこですか？」",box:CGRect(x:0.03,y:0.60,width:0.84,height:0.10))
        let p2 = ScreenLine(text: "換句兼移位之後，譯文跟到新位置。",box:CGRect(x:0.03,y:0.46,width:0.72,height:0.10))
        let groups = ScreenLine.paragraphs([p1,p2])
        precondition(groups.count == 1 && groups[0].rowCount == 2)
        view.display(groups)
        let paragraph = view.panel.contentView!.subviews[0] as! NSTextField
        let font = paragraph.attributedStringValue.attribute(.font, at: 0, effectiveRange: nil) as! NSFont
        precondition(font.pointSize >= 11 && paragraph.maximumNumberOfLines == 2)
        precondition(paragraph.frame.maxX <= groups[0].box.maxX * area.width + 0.01,
                     "A long translation cannot square off the bubble corner")
        precondition(groups[0].sourceBands.count == 2, "Leave the interline background untouched")
        let bullet = ScreenLine(text: "• 第二條獨立嘅建議", box: p2.box)
        let items = ScreenLine.paragraphs([p1, bullet])
        precondition(items.count == 2 && items[1].marker == "•" && items[1].text == "第二條獨立嘅建議")
        let decimal = ScreenLine(text: "3.14", box: p2.box)
        precondition(ScreenLine.paragraphs([decimal])[0].marker.isEmpty)
        let button = ScreenLine(text: "儲存", box: CGRect(x: 0.73, y: 0.58, width: 0.1, height: 0.16))
        var long = first; long.text = "A translation that does not fit before the next button"
        var extraWidth = dark; extraWidth.clearWidthOnRight = 0.3
        long.bands = [CaptionBand(box: first.box, surface: extraWidth)]
        view.display([long], obstacles: [first.box, button.box])
        let clipped = view.panel.contentView!.subviews[0]
        precondition(clipped.frame.maxX <= button.box.minX * area.width + 0.01)
        view.display([next])
        precondition(view.panel.contentView!.subviews.count == 1)
        view.display([])
        precondition(view.panel.contentView!.subviews.isEmpty)
        // A crop on a second monitor, including two exposed desktop columns.
        let crop = CGRect(x:-1080,y:140,width:500,height:160)
        let appFrame = CGRect(x:-900,y:148,width:220,height:136)
        let coverage = CaptionCoverage(capture:crop,frames:[appFrame])
        let desktop = CaptionCoverage(capture:crop,frames:[])
        let names = [
            ScreenLine(text:"Walking in the",box:CGRect(x:0.06,y:0.72,width:0.20,height:0.08)),
            ScreenLine(text:"forest.mp4",box:CGRect(x:0.055,y:0.62,width:0.21,height:0.08)),
            ScreenLine(text:"Photos",box:CGRect(x:0.05,y:0.32,width:0.12,height:0.08)),
            ScreenLine(text:"Example 1",box:CGRect(x:0.79,y:0.40,width:0.17,height:0.09))
        ]
        var inside = ScreenLine(text:"Photos",box:CGRect(x:0.42,y:0.60,width:0.23,height:0.09))
        var wide = dark
        wide.clearWidthOnRight = 0.8
        inside.bands = [CaptionBand(box:inside.box,surface:wide)]
        let mixed = names + [inside]
        precondition(desktop.visibleRows(mixed).isEmpty)
        let filtered = coverage.visibleRows(mixed)
        precondition(filtered.count == 1 && filtered[0].box == inside.box)
        precondition(abs(filtered[0].bands[0].surface!.clearWidthOnRight - 0.15) < 0.001)
        precondition(desktop.visibleRows(filtered).isEmpty)
        view.display(filtered)
        precondition(view.panel.contentView!.subviews.count == 1)
        view.display(desktop.visibleRows(filtered))
        precondition(view.panel.contentView!.subviews.isEmpty)
        print("PASS wrapped name, folder, desktop-only crop, same text in app, window edge and move")
        // Dense bright glyphs used to win the background vote on a gradient.
        var sample: CVPixelBuffer?
        precondition(CVPixelBufferCreate(nil,500,160,kCVPixelFormatType_32BGRA,nil,&sample) == kCVReturnSuccess)
        let frame = sample!
        let row = ScreenLine(text:"照片",box:CGRect(x:0.1,y:0.5,width:0.24,height:0.10))
        func fill(_ split:Bool) {
            CVPixelBufferLockBaseAddress(frame,[])
            defer { CVPixelBufferUnlockBaseAddress(frame,[]) }
            let bytes = CVPixelBufferGetBaseAddress(frame)!.assumingMemoryBound(to:UInt8.self)
            let stride = CVPixelBufferGetBytesPerRow(frame)
            for y in 0..<160 {
                for x in 0..<500 {
                    let i = y * stride + x * 4
                    let letter = (50..<170).contains(x) && (64..<80).contains(y) && x % 4 != 0
                    let intensity = split ? (x > 110 ? 247 : 16) : 20 + x/5
                    bytes[i] = letter ? 255 : UInt8(intensity)
                    bytes[i+1] = letter ? 255 : UInt8(intensity)
                    bytes[i+2] = letter ? 255 : UInt8(intensity)
                    bytes[i+3] = 255
                }
            }
        }
        for split in [false,true] {
            fill(split)
            let painted = CaptionSurface.apply(to:[row],in:frame)
            let surface = painted[0].bands[0].surface!
            precondition(surface.corners.allSatisfy { $0 < 0x606060 })
            precondition(!surface.darkInk)
            if !split { precondition(surface.corners[0] != surface.corners[1]) }
            view.display(painted)
            let translated = view.panel.contentView!.subviews.first as! NSTextField
            precondition(translated.frame.width == 120 && translated.stringValue == "照片")
            let style = translated.attributedStringValue.attribute(.paragraphStyle,at:0,effectiveRange:nil) as! NSParagraphStyle
            precondition(style.alignment == .center)
        }
        print("PASS dense white ink excluded, gradient retained, split backdrop readable, short title centred")
        // Query only window geometry, never any contents. Our own overlay
        // must not make the whole crop eligible for translation.
        for display in NSScreen.screens {
            guard let visible = ScreenRegion(screen:display,frame:display.frame) else { continue }
            let covered = CaptionCoverage.current(in:visible)
            precondition(covered.windows.allSatisfy { CGRect(x:0,y:0,width:1,height:1).contains($0) })
            print("visible application rectangles:", covered.windows.count)
        }
        await checkHint(region, screen, desktop: desktop, mixed: coverage)
        print("PASS cropped display coordinates, text positions, click-through and clearing")
    }
}
