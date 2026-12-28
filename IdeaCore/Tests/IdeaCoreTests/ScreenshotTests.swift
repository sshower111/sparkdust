import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Testing
@testable import IdeaCore

/// A made-up checkout page, or colored noise, which hardly compresses.
func madeUpPicture(width: Int = 700, height: Int = 900, noise: Bool = false, type: String = "public.png",
                   lines: [String] = ["Lantern Shop checkout", "Paper lantern, set of 3    $18.00", "Shipping    $4.50", "Total    $22.50", "[ Pay in one tap ]", "No account needed"]) -> Data {
    let page = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    page.setFillColor(CGColor(gray: 1, alpha: 1))
    page.fill(CGRect(x: 0, y: 0, width: width, height: height))
    if noise {
        var seed: UInt32 = 7
        let bytes = page.data!.assumingMemoryBound(to: UInt8.self)
        for index in 0..<(width * height * 4) { seed = seed &* 1_664_525 &+ 1_013_904_223; bytes[index] = UInt8(seed >> 24) }
    } else {
        for (row, line) in lines.enumerated() {
            let font = CTFontCreateWithName("Helvetica" as CFString, 34, nil)
            let text = NSAttributedString(string: line, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            page.textPosition = CGPoint(x: 50, y: height - 120 - row * 90)
            CTLineDraw(CTLineCreateWithAttributedString(text), page)
        }
    }
    let data = NSMutableData()
    let target = CGImageDestinationCreateWithData(data, type as CFString, 1, nil)!
    CGImageDestinationAddImage(target, page.makeImage()!, nil)
    CGImageDestinationFinalize(target)
    return data as Data
}

@Suite struct ScreenshotTests {
    private let utc = TimeZone(identifier: "UTC")!
    private let idea = Idea(createdAt: Date(timeIntervalSince1970: 1_798_416_000), transcript: "I like this button", status: .waiting, hasScreenshot: true)

    private func vault() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func picturesAreShrunkEnoughForTheGatekeeper() throws {
        #expect(Screenshot.prepared(from: Data("not a picture".utf8)) == nil)
        #expect(Screenshot.prepared(from: Data()) == nil)
        let small = try #require(Screenshot.prepared(from: madeUpPicture()))
        #expect(small.prefix(2) == Data([0xFF, 0xD8]))
        let hard = try #require(Screenshot.prepared(from: madeUpPicture(width: 1200, height: 1500, noise: true)))
        #expect(hard.count <= Screenshot.largest)
    }

    private func size(of picture: Data) throws -> CGSize {
        let image = try #require(CGImageSourceCreateWithData(picture as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        return CGSize(width: image.width, height: image.height)
    }

    /// How bright the picture is on average, from 0 to 1.
    private func brightness(of picture: Data) throws -> Double {
        let image = try #require(CGImageSourceCreateWithData(picture as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        let dot = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
        dot.interpolationQuality = .high
        dot.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Double(dot.data!.load(as: UInt8.self)) / 255
    }

    @Test func unusualPicturesAreReadOrRefused() throws {
        for type in ["public.png", "public.jpeg", "public.heic", "public.tiff", "com.compuserve.gif"] {
            #expect(Screenshot.prepared(from: madeUpPicture(type: type))?.prefix(2) == Data([0xFF, 0xD8]), "\(type)")
        }
        #expect(try size(of: #require(Screenshot.prepared(from: madeUpPicture(width: 1, height: 1)))) == CGSize(width: 1, height: 1))
        // Cut off halfway, as after a broken download: never a crash.
        let whole = madeUpPicture()
        for part in [1, 8, 40, whole.count / 2, whole.count - 1] { _ = Screenshot.prepared(from: whole.prefix(part)) }
        #expect(Screenshot.prepared(from: whole.prefix(40)) == nil)
        #expect(Screenshot.prepared(from: Data("%PDF-1.4".utf8)) == nil)
    }

    @Test func seeThroughPicturesGetAWhiteBackground() throws {
        let clear = CGContext(data: nil, width: 200, height: 200, bitsPerComponent: 8, bytesPerRow: 800, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        clear.setFillColor(CGColor(gray: 0, alpha: 1))
        clear.fill(CGRect(x: 90, y: 90, width: 20, height: 20))
        let data = NSMutableData()
        let target = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(target, clear.makeImage()!, nil)
        CGImageDestinationFinalize(target)
        #expect(try brightness(of: #require(Screenshot.prepared(from: data as Data))) > 0.8)
    }

    @Test func sidewaysPhotosAreTurnedAndLoseWhereTheyWereTaken() throws {
        let image = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(madeUpPicture() as CFData, nil)!, 0, nil)!
        let data = NSMutableData()
        let target = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(target, image, [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 48.2, kCGImagePropertyGPSLatitudeRef: "N"],
        ] as CFDictionary)
        CGImageDestinationFinalize(target)
        let ready = try #require(Screenshot.prepared(from: data as Data))
        #expect(try size(of: ready) == CGSize(width: 900, height: 700))
        let details = CGImageSourceCopyPropertiesAtIndex(CGImageSourceCreateWithData(ready as CFData, nil)!, 0, nil) as? [CFString: Any]
        #expect(details?[kCGImagePropertyGPSDictionary] == nil)
    }

    /// A whole page as one picture. Shrunk by its height, its words would be too narrow to read.
    @Test func longScreenshotsStayReadable() throws {
        let ready = try #require(Screenshot.prepared(from: madeUpPicture(width: 1200, height: 12_000)))
        #expect(try size(of: ready).width >= 600)
        #expect(ready.count <= Screenshot.largest)
    }

    @Test func theNoteShowsThePictureAndSaysWhatIsInIt() throws {
        let vault = try vault()
        defer { try? FileManager.default.removeItem(at: vault) }
        let tidy = CleanedIdea(title: "One-tap checkout", summary: "I like this button.", text: "I like this button.", topic: "App Ideas", picture: "A checkout page with [[a trick]] and $22.50.")
        let note = Note(tidy, of: idea, vault: VaultContents(), picture: Data([1, 2, 3]))
        let writer = VaultWriter(vault: vault, timeZone: utc)
        #expect(try writer.write(note) == "Sparkdust/App Ideas/2026-12-28 One-tap checkout.md")
        let markdown = try String(contentsOf: vault.appending(path: "Sparkdust/App Ideas/2026-12-28 One-tap checkout.md"), encoding: .utf8)
        #expect(markdown.contains("# One-tap checkout\n\n![[2026-12-28 One-tap checkout.jpg]]\n\nI like this button.\n\n## In the screenshot\n\nA checkout page with \\[\\[a trick]] and $22.50.\n"))
        #expect(try Data(contentsOf: vault.appending(path: "Sparkdust/Attachments/2026-12-28 One-tap checkout.jpg")) == Data([1, 2, 3]))
        // A second one gets its own picture, and the folder for pictures never becomes a topic.
        _ = try writer.write(note)
        let second = try String(contentsOf: vault.appending(path: "Sparkdust/App Ideas/2026-12-28 One-tap checkout 2.md"), encoding: .utf8)
        #expect(second.contains("![[2026-12-28 One-tap checkout 2.jpg]]"))
        #expect(try VaultReader(vault: vault).contents().topics == ["App Ideas"])
        #expect(Note(CleanedIdea(title: "A", summary: "", text: "B", topic: "attachments"), of: idea, vault: VaultContents()).topic == Note.noTopic)
    }

    @Test func aFailedNoteLeavesNoPictureBehind() throws {
        let vault = try vault()
        defer { try? FileManager.default.removeItem(at: vault) }
        // A file where the topic folder should be.
        try FileManager.default.createDirectory(at: vault.appending(path: "Sparkdust"), withIntermediateDirectories: true)
        try Data().write(to: vault.appending(path: "Sparkdust/Blocked"))
        let note = Note(title: "A", topic: "Blocked", body: "B", date: idea.createdAt, picture: Data([1]))
        #expect(throws: (any Error).self) { try VaultWriter(vault: vault).write(note) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: vault.appending(path: "Sparkdust/Attachments").path).isEmpty)
    }

    @Test func aSilentScreenshotIsStillKept() async throws {
        let folder = try vault()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try IdeaStore(folder: folder)
        let silent = Idea(hasScreenshot: true)
        try await store.save(silent)
        try await store.saveScreenshot(Data([9]), for: silent.id)
        try await store.recoverInterrupted()
        #expect(try await store.all().map(\.status) == [.waiting])
        #expect(await store.screenshot(for: silent.id) == Data([9]))
        let note = Note(plain: silent, picture: Data([9]))
        #expect(note.title == "Screenshot")
        #expect(note.markdown(pictureName: "a.jpg").hasSuffix("# Screenshot\n\n![[a.jpg]]\n"))
        try await store.delete(silent.id)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @Test func thePictureFieldIsOnlyAskedForWithAPicture() {
        #expect((Tidying.schema["properties"] as? [String: Any])?["picture"] == nil)
        #expect((Tidying.schema(hasScreenshot: true)["required"] as? [String])?.contains("picture") == true)
        #expect(Tidying.screenshotInstructions.hasPrefix(Tidying.instructions))
    }
}

@Suite(.enabled(if: ProcessInfo.processInfo.environment["SPARKDUST_LIVE"] != nil), .serialized)
struct LiveScreenshotTests {
    private let mac = OllamaCleaner(server: URL(string: "http://localhost:11434")!)

    @Test func combinesTheReasonWithWhatIsVisible() async throws {
        let picture = try #require(Screenshot.prepared(from: madeUpPicture()))
        let vault = VaultContents(topics: ["App Ideas", "Garden"])
        let idea = try await mac.clean("um I like that this uh button means nobody needs an account I want that for my candle shop page", screenshot: picture, vault: vault)
        print("PICTURE \(idea)\n")
        #expect(idea.text.lowercased().contains("candle"))
        #expect(!idea.text.contains("22.50"))
        #expect(idea.picture?.isEmpty == false && idea.isTest != true)

        let silent = try await mac.clean("", screenshot: picture, vault: vault)
        print("SILENT  \(silent)\n")
        #expect((silent.title + silent.text + (silent.picture ?? "")).lowercased().contains("lantern"))
        #expect(silent.actionItems.isEmpty)
    }
}
