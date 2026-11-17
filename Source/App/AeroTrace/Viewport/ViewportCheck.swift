import AeroApp
import AeroModel
import Foundation
import simd

/// The self-test's check of the 3D view (`Documentation/reports/app-viewport.md`, section 8): the real core's
/// meshes and placement matrix through the window's draw path, without a window. Writes viewport-*.png into DIR.
@MainActor
enum ViewportCheck {
    struct Failed: Error, CustomStringConvertible { let description: String }

    static func run(core: CoreBridge, directory: URL) async throws -> String {
        let renderer = try ViewportRenderer.makeDefault()
        let options = ViewportRenderer.Options()
        let background = SIMD4(237, 237, 237, 255)  // options.background in bytes
        let (w, h) = (320, 240)
        func require(_ condition: Bool, _ message: @autoclosure () -> String) throws {
            if !condition { throw Failed(description: message()) }
        }

        // 1. An L-shaped body off the origin, in millimetres, nose along file +y, file +z up: asymmetric in the
        // front view, so a mirrored, flipped or turned image shows.
        let file = directory.appendingPathComponent("selftest-l-body.stl")
        try Data(LBodySTL.text().utf8).write(to: file)
        let caseJSON = try CaseGeometryChange(unitScale: 0.001, forward: .plusY, up: .plusZ).apply(to: core.defaultCaseJSON())
        let numbers = try core.placementMatrix(caseJSON: caseJSON)
        guard let placement = Placement(columnMajor: numbers) else { throw Failed(description: "matrix \(numbers)") }
        let output = try core.checkGeometry(file: file, cases: [CaseJSON(id: "l", json: caseJSON)])
        let report = try GeometryCheck.parse(info: output.info, validation: output.validation)
        try require(report.meshable && report.orientation == "outward" && report.triangles == 20, "L body: \(report)")
        let meshes = try core.viewMeshes(file: file)
        try require(meshes.surface.indices.count == 60 && meshes.defects.indices.isEmpty, "L meshes")
        // The display's framing box is the core's placed bounds: catches a transposed or misread matrix.
        guard let coreBounds = output.placed["l"]?.bounds,
              let box = placement.placedBox(fileBounds: meshes.surface.bounds) else { throw Failed(description: "no bounds") }
        let mine = [box.min.x, box.max.x, box.min.y, box.max.y, box.min.z, box.max.z]
        try require(zip(mine, coreBounds).allSatisfy { abs($0 - $1) < 1e-9 }, "box \(mine), core \(coreBounds)")

        let camera = ViewCamera(box: box, view: .front, aspect: Double(w) / Double(h))
        renderer.setMeshes(meshes)
        let front = try renderer.renderImage(width: w, height: h, camera: camera, placement: placement, options: options,
                                             marker: nil)
        try front.writePNG(to: directory.appendingPathComponent("viewport-front.png"))
        // Points on the face towards the camera (file y = 22), projected by the package camera.
        func pixel(_ x: Double, _ z: Double) throws -> SIMD2<Int> {
            guard let p = camera.project(placement.place(SIMD3(x, 22, z)), width: Double(w), height: Double(h)) else {
                throw Failed(description: "(\(x), 22, \(z)) is behind the camera")
            }
            return SIMD2(Int(p.x), Int(p.y))
        }
        let column = try pixel(13.5, 32.5), foot = try pixel(10.5, 30.5), corner = try pixel(13.5, 30.5)
        let notch = try pixel(10.5, 32.5)
        let fraction = front.coveredFraction(background: background)
        try require(fraction > 0.05 && fraction < 0.8 && !front.borderCovered(background: background),
                    "front view: \(Int(fraction * 100)) % covered or touching the border")
        for (name, p) in [("column top", column), ("foot", foot), ("corner", corner)] {
            try require(front.block(p.x, p.y, covered: true, background: background), "\(name) at \(p) is not covered")
        }
        try require(front.block(notch.x, notch.y, covered: false, background: background), "the notch at \(notch) is covered")

        // 2. The pick path: a ray through the column top's pixel, taken into file coordinates, cast by the core.
        let target = placement.place(SIMD3(13.5, 22, 32.5))
        guard let projected = camera.project(target, width: Double(w), height: Double(h)),
              let raycaster = meshes.raycaster else { throw Failed(description: "no projection or raycaster") }
        let ray = camera.ray(ndc: SIMD2(projected.x / Double(w) * 2 - 1, 1 - projected.y / Double(h) * 2),
                             aspect: Double(w) / Double(h))
        let fileOrigin = placement.unplace(ray.origin), fileDirection = simd_normalize(placement.unplaceDirection(ray.direction))
        guard let distance = try raycaster.raycast(origin: fileOrigin, direction: fileDirection) else {
            throw Failed(description: "the ray through the column top missed")
        }
        let hit = placement.place(fileOrigin + fileDirection * distance)
        try require(simd_distance(hit, target) < 1e-9, "hit \(hit), expected \(target)")

        // 3. The open cube with wireframe and defect edges (the line pipelines headless) and the marker.
        let open = directory.appendingPathComponent("selftest-cube-open.stl")
        if !FileManager.default.fileExists(atPath: open.path) {
            try Data(CubeSTL.text(edge: 10, dropLast: true).utf8).write(to: open)
        }
        let cube = try core.viewMeshes(file: open)
        try require(cube.kindsPresent == [.open] && cube.defects.indices.count == 6, "open cube defects: \(cube.defectKinds)")
        renderer.setMeshes(cube)
        await renderer.prepareWireframe()
        try require(renderer.wireframeReady, "no wireframe")
        guard let cubeBox = Placement.identity.placedBox(fileBounds: cube.surface.bounds) else {
            throw Failed(description: "cube bounds")
        }
        let iso = ViewCamera(box: cubeBox, view: .isometric, aspect: Double(w) / Double(h))
        let centreRay = iso.ray(ndc: .zero, aspect: Double(w) / Double(h))
        let marker = try cube.raycaster?.raycast(origin: centreRay.origin, direction: centreRay.direction)
            .map { centreRay.origin + centreRay.direction * $0 }
        var all = options
        all.wireframe = true
        let image = try renderer.renderImage(width: w, height: h, camera: iso, placement: .identity, options: all,
                                             marker: marker)
        try image.writePNG(to: directory.appendingPathComponent("viewport-open-cube.png"))
        func outsideTriad(_ x: Int, _ y: Int) -> Bool { !(x < 80 && y > h - 80) }
        var red = 0, dark = 0
        for y in 0..<h {
            for x in 0..<w where outsideTriad(x, y) {
                let p = image.pixel(x, y)
                if p.x > 170 && p.y < 90 && p.z < 90 { red += 1 }
                if p.x < 100 && p.y < 100 && p.z < 110 { dark += 1 }
            }
        }
        let cubeFraction = image.coveredFraction(background: background)
        try require(cubeFraction > 0.05 && cubeFraction < 0.8 && !image.borderCovered(background: background),
                    "open cube: \(Int(cubeFraction * 100)) % covered or touching the border")
        try require(red > 10 && dark > 50 && marker != nil, "open cube: \(red) defect pixels, \(dark) wire pixels, marker \(String(describing: marker))")
        return "L body placed by the core (box = core bounds), front view \(Int(fraction * 100)) % covered, "
            + "column/foot/corner covered and notch empty; ray cast hit within \(String(format: "%.1e", simd_distance(hit, target))) m; "
            + "open cube: \(red) defect-edge and \(dark) wireframe pixels, marker at the centre hit"
    }
}

/// An L-shaped prism off the origin: the outline (x, z) = (10,30) (14,30) (14,33) (13,33) (13,31) (10,31),
/// counterclockwise, extruded over y 20…22; outward triangles, closed.
enum LBodySTL {
    static func text() -> String {
        let outline: [SIMD2<Double>] = [SIMD2(10, 30), SIMD2(14, 30), SIMD2(14, 33), SIMD2(13, 33), SIMD2(13, 31),
                                        SIMD2(10, 31)]
        func p(_ q: SIMD2<Double>, _ y: Double) -> SIMD3<Double> { SIMD3(q.x, y, q.y) }
        var triangles: [[SIMD3<Double>]] = []
        // Caps: a fan around the inner corner (13, 31). Counterclockwise in (x, z) faces −y.
        for (a, b, c) in [(4, 5, 0), (4, 0, 1), (4, 1, 2), (4, 2, 3)] {
            triangles.append([p(outline[a], 20), p(outline[b], 20), p(outline[c], 20)])
            triangles.append([p(outline[a], 22), p(outline[c], 22), p(outline[b], 22)])
        }
        for i in 0..<outline.count {
            let a = outline[i], b = outline[(i + 1) % outline.count]
            let (A, B, C, D) = (p(a, 20), p(b, 20), p(b, 22), p(a, 22))
            triangles.append([A, C, B])
            triangles.append([A, D, C])
        }
        var text = "solid l_body\n"
        for t in triangles {
            text += " facet normal 0 0 0\n  outer loop\n"
            for v in t { text += "   vertex \(v.x) \(v.y) \(v.z)\n" }
            text += "  endloop\n endfacet\n"
        }
        return text + "endsolid l_body\n"
    }
}
