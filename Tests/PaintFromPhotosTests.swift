import XCTest
import AppKit

/// Paint from photos: the option only applies to shapes made from two or more views, staging
/// hands the shape's own view snapshots to the engine, with the probed camera azimuths.
@MainActor
final class PaintFromPhotosTests: XCTestCase {
    private var root: URL!
    private var store: ProjectStore!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("pfp-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        store = ProjectStore(rootDir: root)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func viewImage(_ shade: UInt8) -> CGImage {
        let w = 8, h = 8
        var px = [UInt8](repeating: 0, count: w * h * 4)
        for y in 2..<6 { for x in 2..<6 { let i = (y * w + x) * 4; px[i] = shade; px[i + 1] = shade; px[i + 2] = shade; px[i + 3] = 255 } }
        let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return ctx.makeImage()!
    }

    /// A committed multi-view shape made from `sides`.
    private func multiviewShape(_ sides: [ViewSide]) async throws -> Project.ID {
        let p = store.newProject()
        store.setInputMode(.multiView, for: p.id)
        for (i, side) in sides.enumerated() {
            await store.setViewImage(viewImage(UInt8(10 + i * 20)), side: side, for: p.id)
        }
        let staged = try store.stageShapeRun(for: p.id)
        try Data(repeating: 7, count: 64).write(to: staged.mesh)
        XCTAssertNil(store.commitShapeRun(staged))
        return p.id
    }

    func testStagingUsesTheShapesViewsInModelOrderWhenOn() async throws {
        let id = try await multiviewShape([.back, .front, .left])
        XCTAssertTrue(store.project(id)!.canPaintFromPhotos)

        XCTAssertTrue(try store.stagePaintRun(for: id).photoViews.isEmpty, "off by default")

        store.setPaintFromPhotos(true, for: id)
        let run = try store.stagePaintRun(for: id)
        XCTAssertEqual(run.photoViews.map(\.side), [.front, .left, .back])
        for v in run.photoViews {
            XCTAssertTrue(FileManager.default.fileExists(atPath: v.url.path))
            XCTAssertTrue(v.url.lastPathComponent.hasPrefix("gen_"), "the shape's snapshot, not the live view")
        }
        XCTAssertFalse(run.isPBR, "photo runs never write a metallic-roughness map")
    }

    func testOneViewFallsBackToThePaintModel() async throws {
        let id = try await multiviewShape([.front])
        XCTAssertFalse(store.project(id)!.canPaintFromPhotos)
        store.setPaintFromPhotos(true, for: id)
        XCTAssertTrue(try store.stagePaintRun(for: id).photoViews.isEmpty)
    }

    func testOptionStaysAvailableOnAPaintVersion() async throws {
        let id = try await multiviewShape([.front, .back])
        store.setPaintFromPhotos(true, for: id)
        let run = try store.stagePaintRun(for: id)
        try Data(repeating: 8, count: 64).write(to: run.outMesh)
        try Data(repeating: 9, count: 64).write(to: run.outTexture)
        XCTAssertNil(store.commitPaintRun(run))
        XCTAssertEqual(store.project(id)!.currentGeneration?.kind, .paint)
        XCTAssertTrue(store.project(id)!.canPaintFromPhotos, "repaint textures the source shape")
        XCTAssertEqual(try store.stagePaintRun(for: id).photoViews.count, 2)
    }

    func testCameraAzimuthsMatchTheProbedConvention() {
        XCTAssertEqual(ViewSide.allCases.map(\.paintAzimuth), [0, 90, 180, 270])
    }
}
