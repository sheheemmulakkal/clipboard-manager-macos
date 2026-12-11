import XCTest
@testable import ClipCore

final class StoreTests: XCTestCase {
    var db: AppDatabase!
    var images: ImageStore!
    var ingestor: ClipIngestor!
    var tempDir: URL!

    override func setUpWithError() throws {
        db = try AppDatabase.inMemory()
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        images = try ImageStore(directory: tempDir)
        ingestor = ClipIngestor(database: db, images: images)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    private let slack = SourceApp(bundleID: "com.tinyspeck.slackmacgap", name: "Slack")

    func testIngestClassifiesAndDeduplicates() throws {
        let t0 = Date(timeIntervalSince1970: 1000)
        let a = try ingestor.ingest(.text("#F2B544"), source: slack, date: t0)
        XCTAssertEqual(a.kind, .color)
        _ = try ingestor.ingest(.text("hello world"), source: slack, date: t0.addingTimeInterval(1))
        let again = try ingestor.ingest(.text("#F2B544"), source: .unknown, date: t0.addingTimeInterval(2))
        XCTAssertEqual(again.id, a.id)
        XCTAssertEqual(again.sourceName, "Slack", "unknown source keeps the earlier one")
        let all = try db.clips(in: .history)
        XCTAssertEqual(all.map(\.text), ["#F2B544", "hello world"])
    }

    func testSearchMatchesPrefixesSourceAndOCR() throws {
        let note = try ingestor.ingest(.text("Launch review moved to Thursday"), source: slack)
        _ = try ingestor.ingest(.text("git rebase -i origin/main"), source: SourceApp(bundleID: nil, name: "Terminal"))
        XCTAssertEqual(try db.clips(in: .history, matching: "laun thur").map(\.id), [note.id])
        XCTAssertEqual(try db.clips(in: .history, matching: "terminal").count, 1)
        XCTAssertEqual(try db.clips(in: .history, matching: "nothing-here").count, 0)

        let img = try ingestor.ingest(.image(Self.pngData()), source: .unknown)
        try db.updateOCR("Welcome to Clip", clipID: try XCTUnwrap(img.id))
        XCTAssertEqual(try db.clips(in: .history, matching: "welcome").map(\.id), [img.id])
        XCTAssertEqual(try db.clips(in: .history, matching: "\"").count, 0, "punctuation-only query is safe")
    }

    func testScopesPinsAndPinboards() throws {
        let a = try ingestor.ingest(.text("alpha"), source: .unknown)
        let b = try ingestor.ingest(.text("beta"), source: .unknown)
        try db.setPinned(true, clipID: a.id!)
        let board = try db.createPinboard(named: "Launch kit")
        try db.setPinboard(board.id, clipID: b.id!)
        XCTAssertEqual(try db.clips(in: .pinned).map(\.text), ["alpha"])
        XCTAssertEqual(try db.clips(in: .pinboard(board.id!)).map(\.text), ["beta"])
        try db.deletePinboard(id: board.id!)
        XCTAssertNil(try db.clip(id: b.id!)?.pinboardID, "clips survive their pinboard")
    }

    func testPruneKeepsPinnedAndReturnsImages() throws {
        let base = Date(timeIntervalSince1970: 10_000)
        let img = try ingestor.ingest(.image(Self.pngData()), source: .unknown, date: base)
        let pinned = try ingestor.ingest(.text("keep me"), source: .unknown, date: base.addingTimeInterval(1))
        try db.setPinned(true, clipID: pinned.id!)
        for i in 0..<5 {
            _ = try ingestor.ingest(.text("item \(i)"), source: .unknown, date: base.addingTimeInterval(Double(10 + i)))
        }
        let removed = try db.prune(maxCount: 3, maxAge: nil)
        XCTAssertEqual(removed, [img.imageName!])
        let left = try db.clips(in: .history).map(\.text)
        XCTAssertEqual(left, ["item 4", "item 3", "item 2", "keep me"])

        try db.prune(maxCount: nil, maxAge: 60, now: base.addingTimeInterval(3600))
        XCTAssertEqual(try db.clips(in: .history).map(\.text), ["keep me"])
    }

    func testRecordUseMovesToFront() throws {
        let a = try ingestor.ingest(.text("first"), source: .unknown, date: Date(timeIntervalSince1970: 1))
        _ = try ingestor.ingest(.text("second"), source: .unknown, date: Date(timeIntervalSince1970: 2))
        try db.recordUse(clipID: a.id!, at: Date(timeIntervalSince1970: 3))
        let clips = try db.clips(in: .history)
        XCTAssertEqual(clips.first?.text, "first")
        XCTAssertEqual(clips.first?.useCount, 1)
    }

    func testFilesAndImagesOnDisk() throws {
        let f = try ingestor.ingest(.files([URL(fileURLWithPath: "/tmp/a.pdf"), URL(fileURLWithPath: "/tmp/b.txt")]), source: .unknown)
        XCTAssertEqual(f.kind, .file)
        XCTAssertEqual(f.text, "a.pdf, b.txt")
        XCTAssertEqual(f.fileURLs.map(\.lastPathComponent), ["a.pdf", "b.txt"])

        let img = try ingestor.ingest(.image(Self.pngData()), source: .unknown)
        let name = try XCTUnwrap(img.imageName)
        XCTAssertTrue(FileManager.default.fileExists(atPath: images.url(for: name).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: images.thumbnailURL(for: name).path))
        XCTAssertEqual(try db.deleteClip(id: img.id!), name)
    }

    func testNotesAndSnippets() throws {
        XCTAssertNil(try db.addNote("   "))
        let older = try XCTUnwrap(try db.addNote("Vendor call\nAsk about net-30", at: Date(timeIntervalSince1970: 1)))
        let newer = try XCTUnwrap(try db.addNote("Idea\nRemember shelf height", at: Date(timeIntervalSince1970: 2)))
        XCTAssertEqual(try db.notes().map(\.id), [newer.id, older.id])
        try db.setNotePinned(true, id: older.id!)
        XCTAssertEqual(try db.notes().first?.id, older.id)
        XCTAssertEqual(try db.notes(matching: "net").map(\.id), [older.id])
        try db.updateNote(id: newer.id!, body: "Idea\n- [ ] try it", at: Date(timeIntervalSince1970: 3))
        XCTAssertEqual(try db.note(id: newer.id!)?.progress?.total, 1)

        let s = try db.saveSnippet(Snippet(title: "Sign-off", body: "Thanks,\nSam"))
        try db.recordSnippetUse(id: s.id!)
        XCTAssertEqual(try db.snippets(matching: "thanks").first?.useCount, 1)
        try db.deleteSnippet(id: s.id!)
        XCTAssertTrue(try db.snippets().isEmpty)
    }

    func testDetailsTagsAndSearch() throws {
        let a = try ingestor.ingest(.text("quarterly numbers"), source: .unknown)
        let b = try ingestor.ingest(.text("dinner plans"), source: .unknown)
        try db.updateDetails(clipID: a.id!, label: "Q3 report", tag: "Work", colorName: "blue", note: "send to finance")
        try db.updateDetails(clipID: b.id!, label: "  ", tag: "Personal", colorName: nil, note: nil)
        let saved = try XCTUnwrap(try db.clip(id: a.id!))
        XCTAssertEqual(saved.displayTitle, "Q3 report")
        XCTAssertEqual(saved.color, .blue)
        XCTAssertNil(try db.clip(id: b.id!)?.label, "blank label is cleared")
        XCTAssertEqual(try db.clips(in: .history, matching: "finance").map(\.id), [a.id], "notes are searchable")
        XCTAssertEqual(try db.clips(in: .history, matching: "report").map(\.id), [a.id], "labels are searchable")
        XCTAssertEqual(try db.clips(in: .history, tag: "Personal").map(\.id), [b.id])
        XCTAssertEqual(Set(try db.tags()), ["Work", "Personal"])
    }

    func testKindFilter() throws {
        _ = try ingestor.ingest(.text("hello"), source: .unknown)
        let link = try ingestor.ingest(.text("https://example.com"), source: .unknown)
        let shell = try ingestor.ingest(.text("git status"), source: .unknown)
        XCTAssertEqual(try db.clips(in: .history, kinds: [.link]).map(\.id), [link.id])
        XCTAssertEqual(Set(try db.clips(in: .history, kinds: [.code, .shell]).map(\.id)), [shell.id])
    }

    func testEditTextReclassifiesAndMerges() throws {
        let a = try ingestor.ingest(.text("draft text"), source: .unknown, rich: RichText(type: "public.rtf", data: Data("{\\rtf1}".utf8)))
        XCTAssertNotNil(a.richData)
        let dup = try ingestor.ingest(.text("https://example.com"), source: .unknown)
        try db.updateText(clipID: a.id!, text: "https://example.com")
        let edited = try XCTUnwrap(try db.clip(id: a.id!))
        XCTAssertEqual(edited.kind, .link)
        XCTAssertNil(edited.richData, "formatted copy no longer matches")
        XCTAssertNil(try db.clip(id: dup.id!), "the duplicate is merged away")
    }

    func testEditKeepsWhatTheDuplicateHad() throws {
        let a = try ingestor.ingest(.text("draft"), source: .unknown)
        let b = try ingestor.ingest(.text("final"), source: .unknown)
        try db.setPinned(true, clipID: b.id!)
        try db.updateDetails(clipID: b.id!, label: "Keeper", tag: "Work", colorName: nil, note: "important")
        try db.updateText(clipID: a.id!, text: "final")
        let merged = try XCTUnwrap(try db.clip(id: a.id!))
        XCTAssertTrue(merged.pinned)
        XCTAssertEqual(merged.label, "Keeper")
        XCTAssertEqual(merged.note, "important")
        XCTAssertEqual(try db.clipCount(), 1)
    }

    func testRecopyReplacesFormatting() throws {
        _ = try ingestor.ingest(.text("styled"), source: .unknown, rich: RichText(type: "public.rtf", data: Data("{\\rtf1}".utf8)))
        let again = try ingestor.ingest(.text("styled"), source: .unknown)
        XCTAssertNil(try db.clip(id: again.id!)?.richData)
    }

    func testListsLoadPreviewsOnly() throws {
        let long = String(repeating: "a", count: AppDatabase.previewLength + 500)
        let clip = try ingestor.ingest(.text(long), source: .unknown, rich: RichText(type: "public.rtf", data: Data("{\\rtf1}".utf8)))
        let listed = try XCTUnwrap(try db.clips(in: .history).first)
        XCTAssertEqual(listed.text.count, AppDatabase.previewLength)
        XCTAssertNil(listed.richData)
        XCTAssertEqual(listed.richType, "public.rtf")
        XCTAssertEqual(try db.clip(id: clip.id!)?.text.count, long.count)
    }

    func testImportRejectsUnsafeImageNames() throws {
        var bad = Clip(kind: .image, text: "", imageName: "../../escape", contentHash: "i:bad")
        bad.id = 99
        let archive = ClipArchive(exportedAt: Date(), clips: [.init(clip: bad, image: Self.pngData(), pinboardName: nil)],
                                  pinboards: [], snippets: [], notes: [])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.dataEncodingStrategy = .base64
        let result = try db.importArchive(try encoder.encode(archive), images: images)
        XCTAssertEqual(result.clips, 0)
        XCTAssertTrue(images.storedNames().isEmpty)
        XCTAssertFalse(images.url(for: "../x").path.contains(".."))
    }

    func testClearHistoryCanBeUndone() throws {
        let a = try ingestor.ingest(.text("one"), source: .unknown)
        let pinned = try ingestor.ingest(.text("two"), source: .unknown)
        try db.setPinned(true, clipID: pinned.id!)
        let removed = try db.clearHistory()
        XCTAssertEqual(removed.map(\.id), [a.id])
        XCTAssertEqual(try db.clips(in: .history).map(\.text), ["two"])
        try db.restore(removed)
        XCTAssertEqual(Set(try db.clips(in: .history).map(\.text)), ["one", "two"])
        try db.restore(removed)  // restoring twice is harmless
        XCTAssertEqual(try db.clipCount(), 2)
    }

    func testLimitsAndImageSize() throws {
        XCTAssertThrowsError(try ingestor.ingest(.text(String(repeating: "x", count: 20)), source: .unknown,
                                                 limits: IngestLimits(maxTextBytes: 10, maxImageSide: 100))) {
            XCTAssertEqual($0 as? IngestError, .tooLarge)
        }
        XCTAssertThrowsError(try ingestor.ingest(.image(Self.pngData()), source: .unknown,
                                                 limits: IngestLimits(maxTextBytes: 10, maxImageSide: 4)))
        let img = try ingestor.ingest(.image(Self.pngData()), source: SourceApp(bundleID: "com.apple.screencaptureui", name: "Screenshot"))
        XCTAssertEqual(img.dimensionsText, "8 × 6 · PNG")
        XCTAssertEqual(img.displayTitle, "Screenshot")
        XCTAssertEqual(try db.imageNamesInUse(), [img.imageName!])
    }

    func testOrphanImagesAreRemoved() throws {
        let img = try ingestor.ingest(.image(Self.pngData()), source: .unknown)
        try images.save(Self.pngData(width: 3), name: "orphan")
        XCTAssertEqual(images.storedNames(), [img.imageName!, "orphan"])
        XCTAssertEqual(images.removeOrphans(keeping: try db.imageNamesInUse()), 1)
        XCTAssertEqual(images.storedNames(), [img.imageName!])
    }

    func testArchiveRoundTrip() throws {
        let board = try db.createPinboard(named: "Launch kit")
        let a = try ingestor.ingest(.text("keep this"), source: slack)
        try db.setPinboard(board.id, clipID: a.id!)
        try db.updateDetails(clipID: a.id!, label: "Keeper", tag: "Work", colorName: "green", note: nil)
        _ = try ingestor.ingest(.image(Self.pngData()), source: .unknown)
        _ = try db.addNote("Idea\n- [ ] try it")
        _ = try db.saveSnippet(Snippet(title: "Sig", body: "Thanks"))
        let data = try db.exportArchive(images: images)

        let otherDB = try AppDatabase.inMemory()
        let otherDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: otherDir) }
        let otherImages = try ImageStore(directory: otherDir)
        let result = try otherDB.importArchive(data, images: otherImages)
        XCTAssertEqual(result, ClipArchive.ImportResult(clips: 2, snippets: 1, notes: 1, pinboards: 1))
        let boards = try otherDB.pinboards()
        XCTAssertEqual(boards.map(\.name), ["Launch kit"])
        let kept = try otherDB.clips(in: .pinboard(boards[0].id!))
        XCTAssertEqual(kept.map(\.displayTitle), ["Keeper"])
        XCTAssertEqual(otherImages.storedNames().count, 1)

        let again = try otherDB.importArchive(data, images: otherImages)
        XCTAssertEqual(again, ClipArchive.ImportResult(), "importing twice adds nothing")
    }

    func testPasteStackOrder() {
        var stack = PasteStack()
        stack.push(1); stack.push(2); stack.push(3); stack.push(1)
        XCTAssertEqual(stack.ids, [2, 3, 1])
        XCTAssertEqual(stack.position(of: 1), 3)
        XCTAssertEqual(stack.popNext(), 2)
        XCTAssertEqual(stack.count, 2)
    }

    static func pngData(width: Int = 8) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: 6, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return rep.representation(using: .png, properties: [:])!
    }
}
