import Foundation
import Testing
import simd
@testable import AeroApp

// The 3D view's camera, placement and wireframe edges (app-viewport.md, sections 5 and 8). Handedness is pinned
// here: wind axes are X downstream, Y starboard, Z up.

private let unitBox = PlacedBox(min: SIMD3(-1, -1, -1), max: SIMD3(1, 1, 1))
private func near(_ a: Double, _ b: Double, _ tolerance: Double = 1e-9) -> Bool { abs(a - b) <= tolerance }
private func near(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ tolerance: Double = 1e-9) -> Bool {
    simd_length(a - b) <= tolerance
}

@Test func frontViewPutsStarboardLeftAndUpUp() throws {
    let camera = ViewCamera(box: unitBox, view: .front, aspect: 4.0 / 3)
    let centre = try #require(camera.project(.zero, width: 400, height: 300))
    #expect(near(centre.x, 200) && near(centre.y, 150))
    #expect(try #require(camera.project(SIMD3(0, 0.5, 0), width: 400, height: 300)).x < 190)  // +Y left of centre
    #expect(try #require(camera.project(SIMD3(0, 0, 0.5), width: 400, height: 300)).y < 140)  // +Z above (rows from the top)
    #expect(centre.z > 0 && centre.z < 1)
    // The camera is upstream: a point further upstream is nearer.
    #expect(try #require(camera.project(SIMD3(-0.5, 0, 0), width: 400, height: 300)).z < centre.z)
    #expect(camera.eye.x < 0)
}

@Test func sideTopAndIsometricViews() throws {
    let side = ViewCamera(box: unitBox, view: .side, aspect: 1)
    #expect(side.eye.y > 0)
    #expect(try #require(side.project(SIMD3(0.5, 0, 0), width: 100, height: 100)).x < 45)  // downstream on the left
    let top = ViewCamera(box: unitBox, view: .top, aspect: 1)
    #expect(top.eye.z > 0)
    #expect(try #require(top.project(SIMD3(-0.5, 0, 0), width: 100, height: 100)).y < 45)  // the nose up the screen
    #expect(try #require(top.project(SIMD3(0, 0.5, 0), width: 100, height: 100)).x > 55)   // starboard on the right
    let iso = ViewCamera(box: unitBox, view: .isometric, aspect: 1)
    #expect(iso.eye.x < 0 && iso.eye.y > 0 && iso.eye.z > 0)
}

@Test func viewMatrixByHand() {
    var camera = ViewCamera(box: unitBox, view: .front, aspect: 1)
    camera.distance = 10
    let v = camera.viewMatrix
    let eye = v * SIMD4(camera.eye, 1)
    #expect(near(SIMD3(eye.x, eye.y, eye.z), .zero))
    let starboard = v * SIMD4(0, 1, 0, 1)
    #expect(near(SIMD3(starboard.x, starboard.y, starboard.z), SIMD3(-1, 0, -10)))
}

@Test func projectionMapsDepthToZeroOne() {
    let p = ViewCamera.projection(aspect: 1, near: 2, far: 10)
    let atNear = p * SIMD4(0, 0, -2, 1), atFar = p * SIMD4(0, 0, -10, 1), between = p * SIMD4(0, 0, -5, 1)
    #expect(near(atNear.z / atNear.w, 0) && near(atFar.z / atFar.w, 1))
    #expect(between.z / between.w > 0 && between.z / between.w < 1)
}

@Test func fitKeepsAnAsymmetricBoxInView() throws {
    let box = PlacedBox(min: SIMD3(10, -3, 0.5), max: SIMD3(14, -1, 1.5))
    for view in ViewCamera.StandardView.allCases {
        for aspect in [4.0 / 3, 3.0 / 4, 2.0] {
            let camera = ViewCamera(box: box, view: view, aspect: aspect)
            let (w, h) = (100 * aspect, 100.0)
            for x in [box.min.x, box.max.x] {
                for y in [box.min.y, box.max.y] {
                    for z in [box.min.z, box.max.z] {
                        let p = try #require(camera.project(SIMD3(x, y, z), width: w, height: h))
                        #expect(p.x > 0 && p.x < w && p.y > 0 && p.y < h && p.z > 0 && p.z < 1, "\(view) \(aspect)")
                    }
                }
            }
        }
    }
}

@Test func raysThroughPixels() throws {
    let camera = ViewCamera(box: PlacedBox(min: SIMD3(0, 0, 0), max: SIMD3(4, 2, 1)), view: .isometric, aspect: 1.5)
    let centre = camera.ray(ndc: .zero, aspect: 1.5)
    #expect(near(centre.origin + centre.direction * camera.distance, camera.target, 1e-9))
    let ray = camera.ray(ndc: SIMD2(0.3, -0.6), aspect: 1.5)
    let p = try #require(camera.project(ray.origin + ray.direction * 3, width: 150, height: 100))
    #expect(near(p.x / 150 * 2 - 1, 0.3, 1e-9) && near(1 - p.y / 100 * 2, -0.6, 1e-9))
}

@Test func orbitPanAndZoomLimits() {
    var camera = ViewCamera(box: unitBox, view: .front, aspect: 1)
    camera.orbit(dx: 0, dy: -1e6)
    #expect(near(camera.pitch, ViewCamera.pitchLimit))
    camera.orbit(dx: 0, dy: 1e6)
    #expect(near(camera.pitch, -ViewCamera.pitchLimit))
    camera.zoom(by: 1e-9)
    #expect(near(camera.distance, unitBox.radius * ViewCamera.closest))
    camera.zoom(by: 1e9)
    #expect(near(camera.distance, unitBox.radius * ViewCamera.farthest))
    var panned = ViewCamera(box: unitBox, view: .front, aspect: 1)
    let before = panned.target, right = panned.right
    let perPoint = 2 * panned.distance * tan(ViewCamera.verticalFieldOfView / 2) / 100
    panned.pan(dx: 10, dy: 0, viewHeight: 100)
    #expect(near(panned.target, before - right * 10 * perPoint))
}

@Test func uniqueEdgesOfACube() {
    let quads: [[UInt32]] = [[0, 3, 2, 1], [4, 5, 6, 7], [0, 1, 5, 4], [1, 2, 6, 5], [2, 3, 7, 6], [3, 0, 4, 7]]
    let lines = MeshEdges.unique(triangles: quads.flatMap { q in [q[0], q[1], q[2], q[0], q[2], q[3]] })
    #expect(lines.count == 36)
    #expect(Set(stride(from: 0, to: lines.count, by: 2).map { "\(lines[$0])-\(lines[$0 + 1])" }).count == 18)
}

@Test func placementFromTheCoresNumbers() throws {
    let scaled = try #require(Placement(columnMajor: [2, 0, 0, 0, 0, 2, 0, 0, 0, 0, 2, 0, 5, 6, 7, 1]))
    #expect(near(scaled.place(.zero), SIMD3(5, 6, 7)) && near(scaled.place(SIMD3(1, 0, 0)), SIMD3(7, 6, 7)))
    #expect(near(scaled.unplace(scaled.place(SIMD3(0.3, -2, 9))), SIMD3(0.3, -2, 9)))
    #expect(near(scaled.unplaceDirection(SIMD3(2, 0, 0)), SIMD3(1, 0, 0)))
    // Column 0 is where file +x goes: here +Y (a quarter turn about Z).
    let turned = try #require(Placement(columnMajor: [0, 1, 0, 0, -1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]))
    #expect(near(turned.place(SIMD3(1, 0, 0)), SIMD3(0, 1, 0)))
    let box = try #require(turned.placedBox(fileBounds: [0, 2, 0, 1, 0, 3]))
    #expect(near(box.min, SIMD3(-1, 0, 0)) && near(box.max, SIMD3(0, 2, 3)))
    #expect(Placement(columnMajor: Array(repeating: 1, count: 15)) == nil)
    #expect(Placement(columnMajor: [Double.nan] + Array(repeating: 0, count: 15)) == nil)
    #expect(Placement(columnMajor: Array(repeating: 0, count: 16))?.isInvertible == false)
}

@Test func theClipPlanesCoverTheClipBoxWhileTheViewFramesTheModel() {
    let wall = PlacedBox(min: SIMD3(0, -2, -0.06), max: SIMD3(1, 2, 0.06))
    var camera = ViewCamera(box: wall, view: .side, aspect: 4.0 / 3.0)
    let framed = camera.distance
    camera.clipBox = PlacedBox(min: SIMD3(-20, -22, -20), max: SIMD3(41, 22, 20))
    let (near, far) = camera.clipPlanes
    #expect(camera.distance == framed && near > 0 && near < far)
    for x in [-20.0, 41.0] { for y in [-22.0, 22.0] { for z in [-20.0, 20.0] {
        #expect(simd_distance(camera.eye, SIMD3(x, y, z)) <= far)
    } } }
}
