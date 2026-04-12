import Testing
import AppKit
import ApplicationServices
@testable import EchoAct

// MARK: - Helpers

/// Creates an isolated named pasteboard for each test so we never touch NSPasteboard.general.
private func isolatedPasteboard() -> NSPasteboard {
    let pb = NSPasteboard(name: NSPasteboard.Name("com.echoact.test.\(UUID().uuidString)"))
    pb.clearContents()
    return pb
}

private extension NSPasteboard {
    /// Simulates what TextInsertionService does: clear + write the inserted text.
    /// One clearContents() call = changeCount + 1, matching the guard in ClipboardSnapshot.restore.
    func simulateInsertion(of text: String) {
        clearContents()
        setString(text, forType: .string)
    }
}

// MARK: - ClipboardSnapshot tests

@Suite("ClipboardSnapshot — media type round-trips")
@MainActor
struct ClipboardSnapshotTests {

    // MARK: Content types

    @Test("Empty pasteboard restores to empty")
    func emptyPasteboard() {
        let pb = isolatedPasteboard()
        defer { pb.releaseGlobally() }

        let snapshot = ClipboardSnapshot(pasteboard: pb)
        #expect(snapshot.isEmpty)

        pb.simulateInsertion(of: "transcription")
        let restored = snapshot.restore(to: pb)

        #expect(restored)
        #expect(pb.pasteboardItems?.isEmpty ?? true)
    }

    @Test("Plain UTF-8 string")
    func plainString() {
        let pb = isolatedPasteboard()
        defer { pb.releaseGlobally() }

        pb.setString("Hello, clipboard!", forType: .string)
        let snapshot = ClipboardSnapshot(pasteboard: pb)

        pb.simulateInsertion(of: "transcription")
        let restored = snapshot.restore(to: pb)

        #expect(restored)
        #expect(pb.string(forType: .string) == "Hello, clipboard!")
    }

    @Test("RTF data")
    func rtfData() {
        let pb = isolatedPasteboard()
        defer { pb.releaseGlobally() }

        let rtf = Data("{\\rtf1 \\b Bold text}".utf8)
        pb.clearContents()
        pb.setData(rtf, forType: .rtf)
        let snapshot = ClipboardSnapshot(pasteboard: pb)

        pb.simulateInsertion(of: "transcription")
        let restored = snapshot.restore(to: pb)

        #expect(restored)
        #expect(pb.data(forType: .rtf) == rtf)
    }

    @Test("HTML data")
    func htmlData() {
        let pb = isolatedPasteboard()
        defer { pb.releaseGlobally() }

        let html = Data("<b>Bold</b>".utf8)
        pb.clearContents()
        pb.setData(html, forType: .html)
        let snapshot = ClipboardSnapshot(pasteboard: pb)

        pb.simulateInsertion(of: "transcription")
        let restored = snapshot.restore(to: pb)

        #expect(restored)
        #expect(pb.data(forType: .html) == html)
    }

    @Test("TIFF image data")
    func tiffImage() {
        let pb = isolatedPasteboard()
        defer { pb.releaseGlobally() }

        let image = NSImage(size: NSSize(width: 2, height: 2))
        image.lockFocus()
        NSColor.blue.setFill()
        NSRect(x: 0, y: 0, width: 2, height: 2).fill()
        image.unlockFocus()
        guard let tiffData = image.tiffRepresentation else {
            Issue.record("Could not generate TIFF data")
            return
        }

        pb.clearContents()
        pb.setData(tiffData, forType: .tiff)
        let snapshot = ClipboardSnapshot(pasteboard: pb)

        pb.simulateInsertion(of: "transcription")
        let restored = snapshot.restore(to: pb)

        #expect(restored)
        #expect(pb.data(forType: .tiff) == tiffData)
    }

    @Test("PNG image data")
    func pngImage() {
        let pb = isolatedPasteboard()
        defer { pb.releaseGlobally() }

        let image = NSImage(size: NSSize(width: 2, height: 2))
        image.lockFocus()
        NSColor.green.setFill()
        NSRect(x: 0, y: 0, width: 2, height: 2).fill()
        image.unlockFocus()
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let pngData = rep.representation(using: .png, properties: [:]) else {
            Issue.record("Could not generate PNG data")
            return
        }

        let pngType = NSPasteboard.PasteboardType("public.png")
        pb.clearContents()
        pb.setData(pngData, forType: pngType)
        let snapshot = ClipboardSnapshot(pasteboard: pb)

        pb.simulateInsertion(of: "transcription")
        let restored = snapshot.restore(to: pb)

        #expect(restored)
        #expect(pb.data(forType: pngType) == pngData)
    }

    @Test("PDF data")
    func pdfData() {
        let pb = isolatedPasteboard()
        defer { pb.releaseGlobally() }

        let pdfData = Data("%PDF-1.4 fake content".utf8)
        let pdfType = NSPasteboard.PasteboardType("com.adobe.pdf")
        pb.clearContents()
        pb.setData(pdfData, forType: pdfType)
        let snapshot = ClipboardSnapshot(pasteboard: pb)

        pb.simulateInsertion(of: "transcription")
        let restored = snapshot.restore(to: pb)

        #expect(restored)
        #expect(pb.data(forType: pdfType) == pdfData)
    }

    @Test("File URL")
    func fileURL() {
        let pb = isolatedPasteboard()
        defer { pb.releaseGlobally() }

        let url = URL(fileURLWithPath: "/tmp/echoact-test.txt")
        pb.clearContents()
        pb.writeObjects([url as NSURL])
        let snapshot = ClipboardSnapshot(pasteboard: pb)

        pb.simulateInsertion(of: "transcription")
        let restored = snapshot.restore(to: pb)

        #expect(restored)
        let urls = pb.readObjects(forClasses: [NSURL.self]) as? [URL]
        #expect(urls?.first?.path == url.path)
    }

    @Test("Multiple types on one item (rich-text editor copy)")
    func multipleTypesPerItem() {
        let pb = isolatedPasteboard()
        defer { pb.releaseGlobally() }

        let htmlData = Data("<b>Hello</b>".utf8)
        let item = NSPasteboardItem()
        item.setString("Hello", forType: .string)
        item.setData(htmlData, forType: .html)
        pb.clearContents()
        pb.writeObjects([item])
        let snapshot = ClipboardSnapshot(pasteboard: pb)

        pb.simulateInsertion(of: "transcription")
        let restored = snapshot.restore(to: pb)

        #expect(restored)
        #expect(pb.string(forType: .string) == "Hello")
        #expect(pb.data(forType: .html) == htmlData)
    }

    @Test("Multiple items (e.g. multiple files selected in Finder)")
    func multipleItems() {
        let pb = isolatedPasteboard()
        defer { pb.releaseGlobally() }

        let item1 = NSPasteboardItem()
        item1.setString("First", forType: .string)
        let item2 = NSPasteboardItem()
        item2.setString("Second", forType: .string)
        pb.clearContents()
        pb.writeObjects([item1, item2])
        let snapshot = ClipboardSnapshot(pasteboard: pb)

        pb.simulateInsertion(of: "transcription")
        let restored = snapshot.restore(to: pb)

        #expect(restored)
        let items = pb.pasteboardItems
        #expect(items?.count == 2)
        #expect(items?[0].string(forType: .string) == "First")
        #expect(items?[1].string(forType: .string) == "Second")
    }

    // MARK: Change-count guard

    @Test("Restores when only our write modified the pasteboard")
    func restoresWhenUnmodified() {
        let pb = isolatedPasteboard()
        defer { pb.releaseGlobally() }

        pb.setString("Original", forType: .string)
        let snapshot = ClipboardSnapshot(pasteboard: pb)

        pb.simulateInsertion(of: "transcription")
        let restored = snapshot.restore(to: pb)

        #expect(restored)
        #expect(pb.string(forType: .string) == "Original")
    }

    @Test("Skips restore when user copied new content after our write")
    func skipsRestoreWhenUserCopiedAfter() {
        let pb = isolatedPasteboard()
        defer { pb.releaseGlobally() }

        pb.setString("Original", forType: .string)
        let snapshot = ClipboardSnapshot(pasteboard: pb)

        pb.simulateInsertion(of: "transcription") // changeCount + 1

        // User copies something new before restore fires
        pb.clearContents()                         // changeCount + 2
        pb.setString("User's new copy", forType: .string)

        let restored = snapshot.restore(to: pb)

        #expect(!restored)
        #expect(pb.string(forType: .string) == "User's new copy")
    }

    @Test("Skips restore when multiple writes occurred before restore")
    func skipsRestoreWithExtraWrites() {
        let pb = isolatedPasteboard()
        defer { pb.releaseGlobally() }

        pb.setString("Original", forType: .string)
        let snapshot = ClipboardSnapshot(pasteboard: pb)

        pb.clearContents()                         // changeCount + 1
        pb.clearContents()                         // changeCount + 2 — two clears, not one
        pb.setString("transcription", forType: .string)

        let restored = snapshot.restore(to: pb)

        // changeCount is now snapshotCount + 2, guard requires exactly + 1
        #expect(!restored)
    }
}

// MARK: - TextInsertionService.insert() tests

@Suite("TextInsertionService — insert behavior")
@MainActor
struct TextInsertionServiceTests {

    @Test("autoInsert off: text is written to clipboard, no failure")
    func autoInsertOffWritesToClipboard() {
        let service = TextInsertionService()
        let pb = NSPasteboard.general
        let saved = pb.string(forType: .string)
        defer {
            pb.clearContents()
            if let saved { pb.setString(saved, forType: .string) }
        }

        service.insert(text: "Dictated text", autoInsert: false)

        #expect(pb.string(forType: .string) == "Dictated text")
        #expect(service.lastInsertionFailed == false)
    }

    @Test("preserveClipboard has no effect when autoInsert is off")
    func preserveClipboardIgnoredWithAutoInsertOff() {
        let service = TextInsertionService()
        let pb = NSPasteboard.general
        let saved = pb.string(forType: .string)
        defer {
            pb.clearContents()
            if let saved { pb.setString(saved, forType: .string) }
        }

        // autoInsert: false → goes to the simple copy path regardless of preserveClipboard
        service.insert(text: "Dictated text", autoInsert: false, preserveClipboard: true)

        #expect(pb.string(forType: .string) == "Dictated text")
        #expect(service.lastInsertionFailed == false)
    }

    @Test("autoInsert on without accessibility permission sets lastInsertionFailed")
    func autoInsertWithoutAxFails() {
        guard !AXIsProcessTrusted() else { return }

        let service = TextInsertionService()
        service.insert(text: "Test", autoInsert: true, preserveClipboard: false)

        #expect(service.lastInsertionFailed == true)
    }

    @Test("preserveClipboard + autoInsert on without accessibility sets lastInsertionFailed")
    func preserveClipboardWithoutAxFails() {
        guard !AXIsProcessTrusted() else { return }

        let service = TextInsertionService()
        service.insert(text: "Test", autoInsert: true, preserveClipboard: true)

        #expect(service.lastInsertionFailed == true)
    }
}
