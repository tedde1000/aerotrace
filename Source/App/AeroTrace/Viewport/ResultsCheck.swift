import AeroApp
import AeroModel
import AeroServices
import CoreGraphics
import Foundation
import simd

/// The self-test's checks of the results colouring (`Documentation/reports/app-results.md`, section 5): real SU2
/// output through the window's draw path without a window, judged against the core's own ray cast. Writes
/// results-*.png into DIR.
@MainActor
enum ResultsCheck {
    struct Failed: Error, CustomStringConvertible { let description: String }

    static let width = 320, height = 240

    /// The two ends of Cool to warm, told apart by hue (the MSAA lesson: not by exact bytes).
    enum End { case low, high }

    static func end(_ p: SIMD4<Int>) -> End? {
        if p.z - p.x > 60 { return .low }  // (59, 76, 192)
        if p.x - p.z > 60 { return .high }  // (180, 4, 38)
        return nil
    }

    static func isMagenta(_ p: SIMD4<Int>) -> Bool { p.x > 200 && p.y < 80 && p.z > 200 }

    /// The triad's corner, left out of every pixel test.
    static func inTriad(_ x: Int, _ y: Int) -> Bool { x < 80 && y > height - 80 }

    private static func require(_ condition: Bool, _ message: @autoclosure () -> String) throws {
        if !condition { throw Failed(description: message()) }
    }

    private static func n(_ v: Double) -> String { v.formatted(.number.precision(.significantDigits(1...4))) }

    /// `results.fixtureColour`: the pinned fixture of real SU2 output (fact 5), copied into DIR, opened through the
    /// bridge, coloured through the window's draw path and judged pixel by pixel against the core's ray cast.
    static func fixture(core: CoreBridge, workspace: URL?, directory: URL) throws -> String {
        guard let workspace else { return "skipped: no --workspace given" }
        let source = workspace.appendingPathComponent("Source/Core/tests/data/results/wing-draft", isDirectory: true)
        let run = directory.appendingPathComponent("results-fixture", isDirectory: true)
        try? FileManager.default.removeItem(at: run)
        try FileManager.default.createDirectory(at: run, withIntermediateDirectories: true)
        for name in ["case.snapshot.json", "surface_flow.vtu", "forces_breakdown.dat"] {
            try FileManager.default.copyItem(at: source.appendingPathComponent(name), to: run.appendingPathComponent(name))
        }
        let opened = Date()
        let output = try core.resultsSurface(runDirectory: run)
        let openSeconds = Date().timeIntervalSince(opened)
        let info = try ResultsInfo.parse(output.info)
        try require(output.fields.map(\.id) == info.surfaceFields.map(\.id),
                    "fields \(output.fields.map(\.id)), the info's \(info.surfaceFields.map(\.id))")
        try require(output.surface.vertexCount == info.surface?.points
                    && output.surface.indices.count == 3 * (info.surface?.triangles ?? -1), "the wall's counts")
        // Surface only (section 12.4): the info says so, and the handle refuses a slice with the core's reason.
        try require(!info.hasVolume && output.volume != nil, "the fixture's files.volume or handle")
        do {
            _ = try output.volume?.slice(origin: .zero, normal: SIMD3(0, 1, 0))
            throw Failed(description: "a slice on the surface-only fixture was not refused")
        } catch let failed as Failed {
            throw failed
        } catch {
            let why = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            try require(why.contains("no volume solution"), "the fixture's slice refused with: \(why)")
        }
        // The automatic range is the wall's own (fact 2): the core's minimum and maximum equal the copied values'.
        for field in output.fields {
            let finite = field.values.filter(\.isFinite)
            guard let low = finite.min(), let high = finite.max() else { throw Failed(description: "\(field.id) has no value") }
            try require(Double(low) == field.minimum && Double(high) == field.maximum,
                        "\(field.id): the core's range \(field.minimum)…\(field.maximum), the values' \(low)…\(high)")
        }
        guard let raycaster = output.raycaster else { throw Failed(description: "no ray caster") }
        let renderer = try ViewportRenderer.makeDefault()
        guard let geometry = renderer.fieldGeometry(output.surface), let table = renderer.colorTable(.coolToWarm) else {
            throw Failed(description: "no GPU buffers for the wall")
        }
        let (w, h) = (width, height)
        let b = output.surface.bounds
        let camera = ViewCamera(box: PlacedBox(min: SIMD3(b[0], b[2], b[4]), max: SIMD3(b[1], b[3], b[5])), view: .top,
                                aspect: Double(w) / Double(h))

        // The oracle (advisor): the core's ray cast through every 4th pixel's centre; one hit serves every field.
        let castStart = Date()
        var samples: [(x: Int, y: Int, hit: SurfaceHit)] = []
        for y in stride(from: 2, to: h - 2, by: 4) {
            for x in stride(from: 2, to: w - 2, by: 4) where !inTriad(x, y) {
                let ndc = SIMD2((Double(x) + 0.5) / Double(w) * 2 - 1, 1 - (Double(y) + 0.5) / Double(h) * 2)
                let ray = camera.ray(ndc: ndc, aspect: Double(w) / Double(h))
                if let hit = try raycaster.hit(origin: ray.origin, direction: ray.direction) { samples.append((x, y, hit)) }
            }
        }
        let castSeconds = Date().timeIntervalSince(castStart)

        func render(_ field: ResultsField, _ range: ColorRange, shading: Bool = false) throws -> OffscreenImage {
            guard let colors = renderer.fieldColors(ScalarColoring(values: field.values, range: range)) else {
                throw Failed(description: "no GPU colours for \(field.id)")
            }
            return try renderer.renderImage(width: w, height: h, camera: camera, placement: .identity,
                                            options: ViewportRenderer.Options(), marker: nil, model: false,
                                            fields: [.init(geometry: geometry, colors: colors, table: table, shading: shading)])
        }
        func noMagenta(_ image: OffscreenImage, _ name: String) throws {
            let count = image.count(where: isMagenta)
            try require(count == 0, "\(name): \(count) magenta pixels, but the fixture has no vertex without a value")
        }
        func field(_ id: String) throws -> ResultsField {
            guard let field = output.fields.first(where: { $0.id == id }) else { throw Failed(description: "no \(id)") }
            return field
        }

        // A step range at the median of the visible oracle values: every counted pixel must be on the core's side.
        func step(_ id: String, png: String) throws -> (ends: [Int: End], line: String) {
            let f = try field(id)
            let values = samples.map { $0.hit.interpolate(f.values) }
            let sorted = values.compactMap { $0 }.sorted()
            try require(sorted.count >= 300, "\(id): only \(sorted.count) rays hit the wall")
            let median = sorted[sorted.count / 2]
            let epsilon = 1e-6 * (f.maximum - f.minimum)
            let image = try render(f, ColorRange(lower: median - epsilon, upper: median + epsilon))
            try image.writePNG(to: directory.appendingPathComponent(png))
            try noMagenta(image, png)
            var ends: [Int: End] = [:]
            var low = 0, high = 0, disagree = 0
            for (i, s) in samples.enumerated() {
                guard let v = values[i], let e = end(image.pixel(s.x, s.y)) else { continue }
                var uniform = true
                for dy in -1...1 { for dx in -1...1 where end(image.pixel(s.x + dx, s.y + dy)) != e { uniform = false } }
                guard uniform else { continue }  // silhouettes and the step's own contour
                ends[i] = e
                if e == .low { low += 1 } else { high += 1 }
                if (v > median) != (e == .high) { disagree += 1 }
            }
            let counted = low + high
            try require(counted >= 300, "\(id): only \(counted) samples in uniform blocks")
            try require(Double(min(low, high)) >= 0.2 * Double(counted), "\(id): \(low) low and \(high) high samples")
            try require(Double(disagree) <= 0.01 * Double(counted),
                        "\(id): \(disagree) of \(counted) samples disagree with the core's ray cast")
            return (ends, "\(id) stepped at \(n(median)): \(counted) samples, \(disagree) disagree")
        }
        let cp = try step("pressureCoefficient", png: "results-fixture-cp-step.png")
        let vx = try step("velocityX", png: "results-fixture-vx-step.png")
        let shared = cp.ends.keys.filter { vx.ends[$0] != nil }
        let differ = shared.filter { cp.ends[$0] != vx.ends[$0] }.count
        try require(shared.count >= 100 && Double(differ) >= 0.1 * Double(shared.count),
                    "Cp and Vx differ at \(differ) of \(shared.count) samples: does the colouring follow the field?")

        // Exact colours (advisor): Cp with the automatic range, unlit, where the 3×3 block is flat.
        let cpField = try field("pressureCoefficient")
        let range = cpField.automaticRange
        let image = try render(cpField, range)
        try image.writePNG(to: directory.appendingPathComponent("results-fixture-cp.png"))
        try noMagenta(image, "results-fixture-cp.png")
        let colors = ColorMap.coolToWarm.table()
        var compared = 0, outside = 0, worst = 0.0
        var flatSamples: [(x: Int, y: Int, expected: SIMD3<Double>)] = []
        for s in samples {
            guard let v = s.hit.interpolate(cpField.values) else { continue }
            let centre = image.pixel(s.x, s.y)
            var flat = true
            for dy in -1...1 { for dx in -1...1 {
                let d = image.pixel(s.x + dx, s.y + dy) &- centre
                if max(abs(d.x), abs(d.y), abs(d.z)) > 8 { flat = false }
            } }
            guard flat else { continue }
            let expected = ColorMap.sample(colors, at: range.coordinate(v)) * 255
            let error = max(abs(Double(centre.x) - expected.x), abs(Double(centre.y) - expected.y),
                            abs(Double(centre.z) - expected.z))
            compared += 1
            worst = max(worst, error)
            if error > 4 { outside += 1 }
            flatSamples.append((s.x, s.y, expected))
        }
        try require(compared >= 200, "exact colours: only \(compared) flat samples")
        try require(Double(outside) <= 0.01 * Double(compared),
                    "exact colours: \(outside) of \(compared) samples differ by more than 4/255 (worst \(n(worst)))")

        // Shading (advisor): the same samples shaded are never brighter than the map's colour, never below the ambient
        // share of it, and visibly darker at a clear share of them (the toggle does something).
        let shaded = try render(cpField, range, shading: true)
        try shaded.writePNG(to: directory.appendingPathComponent("results-fixture-cp-shaded.png"))
        try noMagenta(shaded, "results-fixture-cp-shaded.png")
        var darker = 0, shadedOutside = 0
        let ambient = Double(ViewportRenderer.fieldAmbient)
        for s in flatSamples {
            let p = shaded.pixel(s.x, s.y), unlit = image.pixel(s.x, s.y)
            let got = SIMD3(Double(p.x), Double(p.y), Double(p.z))
            if (0..<3).contains(where: { got[$0] > s.expected[$0] + 4 || got[$0] < ambient * s.expected[$0] - 4 }) {
                shadedOutside += 1
            }
            if (0..<3).contains(where: { Double(unlit[$0] - p[$0]) > 4 }) { darker += 1 }
        }
        try require(Double(shadedOutside) <= 0.01 * Double(flatSamples.count),
                    "shading: \(shadedOutside) of \(flatSamples.count) samples outside the ambient share…the map's colour")
        try require(Double(darker) >= 0.2 * Double(flatSamples.count),
                    "shading: only \(darker) of \(flatSamples.count) samples darker than unlit")
        return "fixture opened in " + String(format: "%.2f s", openSeconds) + ", \(output.fields.count) fields, ranges "
            + "the wall's own; \(cp.line); \(vx.line); the class changes at \(differ) of \(shared.count) samples "
            + "between them; exact colours at \(compared) flat samples, \(outside) beyond 4/255 (worst \(n(worst))/255); "
            + "shaded: \(darker) of \(flatSamples.count) darker, \(shadedOutside) outside the ambient share…the colour; "
            + "\(samples.count) rays in " + String(format: "%.2f s", castSeconds)
    }

    /// `results.realSlice` (P10 step b): the slice y = 0 of the real wing run made through the app model, rendered alone
    /// and unlit with a step range at the median of the oracle values (the core's ray cast on the slice through a grid
    /// of pixels; samples within 0.1 % of the range from the median skipped); then the wall and the slice together on
    /// one range, for looking at (section 12.4).
    static func slice(document: ResultsDocument, slice: SceneMesh, directory: URL) throws -> String {
        guard let raycaster = slice.raycaster, let field = slice.field("pressureCoefficient"),
              let wallField = document.field("pressureCoefficient") else { throw Failed(description: "no Cp on the slice") }
        let renderer = try ViewportRenderer.makeDefault()
        guard let geometry = renderer.fieldGeometry(slice.mesh), let wallGeometry = renderer.fieldGeometry(document.surface),
              let table = renderer.colorTable(.coolToWarm) else { throw Failed(description: "no GPU buffers") }
        let (w, h) = (width, height)
        let b = document.surface.bounds, s = slice.mesh.bounds
        var camera = ViewCamera(box: PlacedBox(min: SIMD3(b[0], b[2], b[4]), max: SIMD3(b[1], b[3], b[5])), view: .side,
                                aspect: Double(w) / Double(h))
        camera.clipBox = PlacedBox(min: SIMD3(s[0], s[2], s[4]), max: SIMD3(s[1], s[3], s[5]))
        let castStart = Date()
        var samples: [(x: Int, y: Int, value: Double)] = []
        for y in stride(from: 2, to: h - 2, by: 4) {
            for x in stride(from: 2, to: w - 2, by: 4) where !inTriad(x, y) {
                let ndc = SIMD2((Double(x) + 0.5) / Double(w) * 2 - 1, 1 - (Double(y) + 0.5) / Double(h) * 2)
                let ray = camera.ray(ndc: ndc, aspect: Double(w) / Double(h))
                if let hit = try raycaster.hit(origin: ray.origin, direction: ray.direction),
                   let v = hit.interpolate(field.values) { samples.append((x, y, v)) }
            }
        }
        let castSeconds = Date().timeIntervalSince(castStart)
        let sorted = samples.map(\.value).sorted()
        try require(sorted.count >= 300, "only \(sorted.count) rays hit the slice")
        let median = sorted[sorted.count / 2], span = field.maximum - field.minimum
        func render(_ layers: [ViewportRenderer.FieldLayer]) throws -> OffscreenImage {
            try renderer.renderImage(width: w, height: h, camera: camera, placement: .identity,
                                     options: ViewportRenderer.Options(), marker: nil, model: false, fields: layers)
        }
        guard let stepColors = renderer.fieldColors(ScalarColoring(values: field.values,
                                                                   range: ColorRange(lower: median - 1e-6 * span,
                                                                                     upper: median + 1e-6 * span))) else {
            throw Failed(description: "no GPU colours")
        }
        let image = try render([.init(geometry: geometry, colors: stepColors, table: table, shading: false)])
        try image.writePNG(to: directory.appendingPathComponent("results-wing-slice-step.png"))
        let magenta = image.count(where: isMagenta)
        try require(magenta == 0, "the slice: \(magenta) magenta pixels")
        var low = 0, high = 0, disagree = 0
        for sample in samples where abs(sample.value - median) > 1e-3 * span {
            guard let e = end(image.pixel(sample.x, sample.y)) else { continue }
            var uniform = true
            for dy in -1...1 { for dx in -1...1 where end(image.pixel(sample.x + dx, sample.y + dy)) != e { uniform = false } }
            guard uniform else { continue }
            if e == .low { low += 1 } else { high += 1 }
            if (sample.value > median) != (e == .high) { disagree += 1 }
        }
        let counted = low + high
        try require(counted >= 300, "the slice: only \(counted) samples in uniform blocks")
        try require(Double(min(low, high)) >= 0.2 * Double(counted), "the slice: \(low) low and \(high) high samples")
        try require(Double(disagree) <= 0.01 * Double(counted),
                    "the slice: \(disagree) of \(counted) samples disagree with the core's ray cast")

        // The wall and the slice on one range (the union, as the view does), for looking at.
        let union = ColorRange.automatic(minimum: min(field.minimum, wallField.minimum),
                                         maximum: max(field.maximum, wallField.maximum))
        guard let sliceColors = renderer.fieldColors(ScalarColoring(values: field.values, range: union)),
              let wallColors = renderer.fieldColors(ScalarColoring(values: wallField.values, range: union)) else {
            throw Failed(description: "no GPU colours")
        }
        let scene = try render([.init(geometry: wallGeometry, colors: wallColors, table: table, shading: false),
                                .init(geometry: geometry, colors: sliceColors, table: table, shading: false)])
        try scene.writePNG(to: directory.appendingPathComponent("results-wing-slice.png"))
        return "slice y = 0: \(slice.mesh.vertexCount) vertices, \(slice.fields.count) fields; Cp stepped at "
            + "\(n(median)): \(counted) samples, \(disagree) disagree with the core's ray cast on the slice; \(samples.count) rays in "
            + String(format: "%.2f s", castSeconds) + "; results-wing-slice.png (wall and slice on one range)"
    }

    /// The probe through the app model's click path (section 12.4): at pixels of the slice's camera where the wall is not
    /// hit, the probe's interpolated Cp equals the slice oracle's there (both linear in the same tetrahedron of the draft
    /// mesh) within 1e-3 of the range; a click on the wing probes the wall's point and shows the wall's own value.
    static func probeThroughClicks(model: AppModel, document: ResultsDocument, slice: SceneMesh) async throws -> String {
        guard let sliceCaster = slice.raycaster, let wallCaster = document.raycaster, let field = slice.field("pressureCoefficient"),
              let wallField = model.resultsFieldID.flatMap(document.field) else { throw Failed(description: "no ray casters") }
        let (w, h) = (width, height)
        let b = document.surface.bounds, s = slice.mesh.bounds
        var camera = ViewCamera(box: PlacedBox(min: SIMD3(b[0], b[2], b[4]), max: SIMD3(b[1], b[3], b[5])), view: .side,
                                aspect: Double(w) / Double(h))
        camera.clipBox = PlacedBox(min: SIMD3(s[0], s[2], s[4]), max: SIMD3(s[1], s[3], s[5]))
        func ray(_ x: Int, _ y: Int) -> (origin: SIMD3<Double>, direction: SIMD3<Double>) {
            camera.ray(ndc: SIMD2((Double(x) + 0.5) / Double(w) * 2 - 1, 1 - (Double(y) + 0.5) / Double(h) * 2),
                       aspect: Double(w) / Double(h))
        }
        let span = field.maximum - field.minimum
        var compared = 0, worst = 0.0
        for y in stride(from: 6, to: h - 6, by: 24) {
            for x in stride(from: 6, to: w - 6, by: 24) where !inTriad(x, y) {
                let r = ray(x, y)
                guard try wallCaster.hit(origin: r.origin, direction: r.direction) == nil,
                      let hit = try sliceCaster.hit(origin: r.origin, direction: r.direction),
                      let oracle = hit.interpolate(field.values) else { continue }
                await model.probeResultsRay(origin: r.origin, direction: r.direction)
                guard case .loaded(let o) = model.resultsProbe, o.source == .slice else {
                    throw Failed(description: "pixel (\(x), \(y)): \(model.resultsProbe)")
                }
                guard o.result.inside, let value = o.result.values["pressureCoefficient"] else {
                    throw Failed(description: "pixel (\(x), \(y)): the slice's point is not inside the volume")
                }
                worst = max(worst, abs(value - oracle))
                compared += 1
            }
        }
        try require(compared >= 20 && worst <= 1e-3 * span,
                    "probe through clicks: \(compared) compared, worst \(worst) against the range \(span)")
        let centre = ray(w / 2, h / 2)
        guard let wallHit = try wallCaster.hit(origin: centre.origin, direction: centre.direction),
              let expected = wallHit.interpolate(wallField.values) else { throw Failed(description: "the centre misses the wing") }
        await model.probeResultsRay(origin: centre.origin, direction: centre.direction)
        guard case .loaded(let wall) = model.resultsProbe, wall.source == .wall, let shown = wall.wallValue,
              abs(shown - expected) <= 1e-9 * max(1, abs(expected)) else {
            throw Failed(description: "the click on the wing: \(model.resultsProbe)")
        }
        return "the probe through \(compared) clicks on the slice equals the slice's Cp within \(n(worst)) "
            + "(\(n(worst / span)) of the range); a click on the wing probed the wall's point (inside: \(wall.result.inside))"
    }

    /// The streamlines (section 12.4): the core's default seeds of the real run rendered alone and unlit with a step range
    /// at the median of the line vertices' velocity magnitude; at segment midpoints whose two ends lie on one side of the
    /// median by more than 0.1 % of the range, the pixel's hue class must match (lines are one pixel wide and cross).
    static func streamlines(document: ResultsDocument, lines: SceneMesh, directory: URL) throws -> String {
        guard let field = lines.field("velocityMagnitude"), let wallField = document.field("velocityMagnitude") else {
            throw Failed(description: "no velocity magnitude on the streamlines")
        }
        let renderer = try ViewportRenderer.makeDefault()
        guard let geometry = renderer.fieldGeometry(lines.mesh, lines: true), let wallGeometry = renderer.fieldGeometry(document.surface),
              let table = renderer.colorTable(.coolToWarm) else { throw Failed(description: "no GPU buffers") }
        let (w, h) = (width, height)
        let b = document.surface.bounds, s = lines.mesh.bounds
        var camera = ViewCamera(box: PlacedBox(min: SIMD3(b[0], b[2], b[4]), max: SIMD3(b[1], b[3], b[5])), view: .top,
                                aspect: Double(w) / Double(h))
        camera.clipBox = PlacedBox(min: SIMD3(s[0], s[2], s[4]), max: SIMD3(s[1], s[3], s[5]))
        // The segments in view, then the step at the median of their midpoints' values (advisor: as the slice check
        // takes its median over the visible samples).
        let p = lines.mesh.positions, idx = lines.mesh.indices
        var inView: [(va: Double, vc: Double, x: Int, y: Int)] = []
        for k in stride(from: 0, to: idx.count, by: 2) {
            let a = Int(idx[k]), c = Int(idx[k + 1])
            let va = Double(field.values[a]), vc = Double(field.values[c])
            let mid = SIMD3((Double(p[3 * a]) + Double(p[3 * c])) / 2, (Double(p[3 * a + 1]) + Double(p[3 * c + 1])) / 2,
                            (Double(p[3 * a + 2]) + Double(p[3 * c + 2])) / 2)
            guard va.isFinite, vc.isFinite, let q = camera.project(mid, width: Double(w), height: Double(h)), q.x >= 0,
                  q.y >= 0, q.x < Double(w), q.y < Double(h), !inTriad(Int(q.x), Int(q.y)) else { continue }
            inView.append((va, vc, Int(q.x), Int(q.y)))
        }
        let sorted = inView.map { ($0.va + $0.vc) / 2 }.sorted()
        try require(sorted.count >= 100, "only \(sorted.count) streamline segments in view")
        let median = sorted[sorted.count / 2], span = field.maximum - field.minimum
        func render(_ layers: [ViewportRenderer.FieldLayer]) throws -> OffscreenImage {
            try renderer.renderImage(width: w, height: h, camera: camera, placement: .identity,
                                     options: ViewportRenderer.Options(), marker: nil, model: false, fields: layers)
        }
        guard let colors = renderer.fieldColors(ScalarColoring(values: field.values,
                                                               range: ColorRange(lower: median - 1e-6 * span,
                                                                                 upper: median + 1e-6 * span))) else {
            throw Failed(description: "no GPU colours")
        }
        let image = try render([.init(geometry: geometry, colors: colors, table: table, shading: false)])
        try image.writePNG(to: directory.appendingPathComponent("results-wing-streamlines-step.png"))
        try require(image.count(where: isMagenta) == 0, "magenta on the streamlines")
        var low = 0, high = 0, disagree = 0
        for s in inView {
            guard (s.va - median) * (s.vc - median) > 0, min(abs(s.va - median), abs(s.vc - median)) > 1e-3 * span,
                  let e = end(image.pixel(s.x, s.y)) else { continue }
            if e == .low { low += 1 } else { high += 1 }
            if (s.va > median) != (e == .high) { disagree += 1 }
        }
        let counted = low + high
        try require(counted >= 100 && min(low, high) >= counted / 10,
                    "streamlines: \(low) low and \(high) high segment midpoints")
        try require(Double(disagree) <= 0.05 * Double(counted), "streamlines: \(disagree) of \(counted) disagree")
        // The wall and the lines on one range, for looking at.
        let union = ColorRange.automatic(minimum: min(field.minimum, wallField.minimum), maximum: max(field.maximum, wallField.maximum))
        guard let lineColors = renderer.fieldColors(ScalarColoring(values: field.values, range: union)),
              let wallColors = renderer.fieldColors(ScalarColoring(values: wallField.values, range: union)) else {
            throw Failed(description: "no GPU colours")
        }
        try render([.init(geometry: wallGeometry, colors: wallColors, table: table, shading: true),
                    .init(geometry: geometry, colors: lineColors, table: table, shading: false)])
            .writePNG(to: directory.appendingPathComponent("results-wing-streamlines.png"))
        return "streamlines: \(lines.mesh.vertexCount) vertices, velocity magnitude stepped at \(n(median)): \(counted) "
            + "segment midpoints (\(low) low, \(high) high), \(disagree) disagree; results-wing-streamlines.png"
    }

    /// The uniform path (advisor, P10 done check): the wall drawn as an object that does not carry the field (Q-criterion
    /// is volume only) beside the slice coloured by it; the wall's flat pixels lie between the ambient share and the
    /// model colour, and nothing is magenta.
    static func uniform(document: ResultsDocument, slice: SceneMesh, directory: URL) throws -> String {
        guard let q = slice.field("qCriterion"), document.field("qCriterion") == nil, let wallCaster = document.raycaster else {
            throw Failed(description: "Q-criterion is not volume-only here")
        }
        let renderer = try ViewportRenderer.makeDefault()
        guard let wallGeometry = renderer.fieldGeometry(document.surface), let sliceGeometry = renderer.fieldGeometry(slice.mesh),
              let table = renderer.colorTable(.coolToWarm), let grey = renderer.uniformTable(),
              let greyColors = renderer.uniformColors(vertexCount: wallGeometry.vertexCount),
              let qColors = renderer.fieldColors(ScalarColoring(values: q.values, range: q.automaticRange)) else {
            throw Failed(description: "no GPU buffers")
        }
        let (w, h) = (width, height)
        let b = document.surface.bounds, s = slice.mesh.bounds
        var camera = ViewCamera(box: PlacedBox(min: SIMD3(b[0], b[2], b[4]), max: SIMD3(b[1], b[3], b[5])), view: .top,
                                aspect: Double(w) / Double(h))
        camera.clipBox = PlacedBox(min: SIMD3(s[0], s[2], s[4]), max: SIMD3(s[1], s[3], s[5]))
        let image = try renderer.renderImage(width: w, height: h, camera: camera, placement: .identity,
                                             options: ViewportRenderer.Options(), marker: nil, model: false,
                                             fields: [.init(geometry: wallGeometry, colors: greyColors, table: grey, shading: true),
                                                      .init(geometry: sliceGeometry, colors: qColors, table: table, shading: false)])
        try image.writePNG(to: directory.appendingPathComponent("results-wing-uniform.png"))
        try require(image.count(where: isMagenta) == 0, "the uniform wall: magenta pixels")
        let c = ViewportRenderer.surfaceColor, model = SIMD3(Double(c.x), Double(c.y), Double(c.z)) * 255
        let ambient = Double(ViewportRenderer.fieldAmbient)
        var checked = 0, outside = 0
        for y in stride(from: 2, to: h - 2, by: 4) {
            for x in stride(from: 2, to: w - 2, by: 4) where !inTriad(x, y) {
                let r = camera.ray(ndc: SIMD2((Double(x) + 0.5) / Double(w) * 2 - 1, 1 - (Double(y) + 0.5) / Double(h) * 2),
                                   aspect: Double(w) / Double(h))
                guard try wallCaster.hit(origin: r.origin, direction: r.direction) != nil else { continue }
                let centre = image.pixel(x, y)
                var flat = true
                for dy in -1...1 { for dx in -1...1 {
                    let d = image.pixel(x + dx, y + dy) &- centre
                    if max(abs(d.x), abs(d.y), abs(d.z)) > 8 { flat = false }
                } }
                guard flat else { continue }
                checked += 1
                let got = SIMD3(Double(centre.x), Double(centre.y), Double(centre.z))
                if (0..<3).contains(where: { got[$0] > model[$0] + 4 || got[$0] < ambient * model[$0] - 4 }) { outside += 1 }
            }
        }
        try require(checked >= 200 && Double(outside) <= 0.01 * Double(checked),
                    "the uniform wall: \(outside) of \(checked) flat pixels outside the ambient share…the model colour")
        return "the wall without Q-criterion drawn in the model colour, shaded: \(checked) flat pixels, \(outside) outside"
    }

    /// `results.realAnalysis` (P11, section 13.4): the Analysis rows the app builds for the real run, against
    /// `forces.json` read from disk and a direct call of the core's integration; the saved history against the verdict;
    /// then the project reopened by a fresh app model (a relaunch): the same rows, the run folder unchanged, no new engine
    /// run.
    static func analysis(model: AppModel, core: CoreBridge, ref: RunRef, folder: URL, cancelled: RunRef,
                         directory: URL) async throws -> String {
        await model.showAnalysis(ref)
        guard let document = model.analysis.document else { throw Failed(description: "analysis: \(model.analysis)") }
        let file = try SolverForces.parse(Data(contentsOf: folder.appendingPathComponent(RunRecord.forcesFile)))
        let snapshot = try Data(contentsOf: folder.appendingPathComponent(RunRecord.snapshotFile))
        let direct = try SolverForces.parse(core.integrateForces(runDirectory: folder, caseJSON: snapshot))
        let rows = document.comparison.rows
        try require(rows.count == 9, "\(rows.count) rows")
        var worst = 0.0
        for row in rows {
            try require(row.solver == file.coefficients[row.id], "\(row.id): SU2's columns are not forces.json's")
            try require(row.core == direct.coefficients[row.id]?.total, "\(row.id): the core's column is not its integration")
            guard let d = row.difference else { throw Failed(description: "\(row.id): no difference") }
            worst = max(worst, abs(d))
        }
        try require(worst <= 2e-6, "the integration differs from SU2's coefficients by up to \(worst)")
        try require(rows.first { $0.id == "cd" }?.dragMarked == true, "CD is not marked (draft, inviscid)")
        guard let su2 = document.forces, let mine = document.integration else { throw Failed(description: "no forces") }
        // Forces in N are the coefficients times q S, so they carry the coefficients' tolerance (SU2's 6-decimal file):
        // 2e-6 q S, about 4.4e-3 N here (a relative 1e-5 failed on drag, −28.7 N: section 13.4).
        let qS = su2.dynamicPressure * (su2.referenceArea ?? 1)
        for (a, b, name) in [(su2.lift, mine.lift, "lift"), (su2.drag, mine.drag, "drag"), (su2.side, mine.side, "side")] {
            try require(abs(a - b) <= 2e-6 * qS, "\(name): SU2 \(a) N, the core \(b) N (tolerance \(2e-6 * qS) N)")
        }
        guard let history = document.history, let status = document.status,
              let lastCL = history.values("cl").last, let statusCL = status.coefficients["cl"] else {
            throw Failed(description: "no history or verdict")
        }
        try require(history.rows == status.iterations && abs(lastCL - statusCL) <= 1e-12 * max(1, abs(statusCL)),
                    "history \(history.rows) rows, CL \(lastCL); verdict \(status.iterations), CL \(statusCL)")

        // Reopen (advisor): a fresh model, as after a relaunch; nothing in the run folder changes, no engine runs.
        guard let projectURL = model.project?.url else { throw Failed(description: "no project") }
        func listing(_ url: URL) -> [String] {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
            return names.sorted().map { name in
                let a = try? FileManager.default.attributesOfItem(atPath: url.appendingPathComponent(name).path)
                return "\(name) \((a?[.size] as? NSNumber)?.int64Value ?? -1) \((a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? -1)"
            }
        }
        let engineRuns = SolverTools.enginesDirectory.appendingPathComponent("runs", isDirectory: true)
        let before = (listing(folder), listing(engineRuns))
        let fresh = AppModel(core: core, registry: .standard(environment: [:]), backend: MemoryBackend(),
                             projectStore: ProjectStore(trash: { try FileManager.default.removeItem(at: $0) }),
                             appVersion: "self-test")
        await fresh.openProject(projectURL)
        await fresh.showAnalysis(ref)
        guard let again = fresh.analysis.document else { throw Failed(description: "reopened: \(fresh.analysis)") }
        try require(again.comparison.rows == rows && again.history?.rows == history.rows && fresh.runJob == nil,
                    "reopened: other rows or history, or a run started")
        fresh.closeProject()
        try require(listing(folder) == before.0, "the run folder changed while it was read")
        try require(listing(engineRuns) == before.1, "a new engine run folder appeared")
        // The loader's reason (advisor, done check), on real runs: a copy of the run without its result files keeps its
        // forces and history, and only the integration fails, with the core's message; then the cancelled run.
        let bare = directory.appendingPathComponent("analysis-without-result-files", isDirectory: true)
        try? FileManager.default.removeItem(at: bare)
        try FileManager.default.createDirectory(at: bare, withIntermediateDirectories: true)
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path)
            where name != "flow.vtu" && name != "surface_flow.vtu" {
            try FileManager.default.copyItem(at: folder.appendingPathComponent(name), to: bare.appendingPathComponent(name))
        }
        let withoutFiles = try AnalysisDocument.load(ref: ref, folder: bare, core: core)
        let failure = withoutFiles.integrationFailure ?? ""
        try require(withoutFiles.integration == nil && failure.contains("not found"),
                    "without result files: integration \(String(describing: withoutFiles.integration)), \(failure)")
        try require(withoutFiles.forces == su2 && withoutFiles.history?.rows == status.iterations,
                    "without result files: the forces or the history were lost")
        try? FileManager.default.removeItem(at: bare)
        await model.showAnalysis(cancelled)
        guard let stopped = model.analysis.document, let stoppedHistory = stopped.history,
              let stoppedStatus = stopped.status, let stoppedForces = stopped.forces else {
            throw Failed(description: "the cancelled run's analysis: \(model.analysis)")
        }
        try require(stopped.labels.first?.text.hasPrefix("Cancelled after") == true
                    && stoppedHistory.rows == stoppedStatus.iterations,
                    "the cancelled run: labels \(stopped.labels.map(\.text)), history \(stoppedHistory.rows) rows")
        let realChecks = "; without its result files the run kept its forces and history and only the integration failed "
            + "(\(failure.prefix(80))…); the cancelled run: \"\(stopped.labels.first?.text ?? "")\", \(stoppedHistory.rows) history "
            + "rows, forces from \(stoppedForces.source)"
        return "9 coefficient rows: SU2's columns equal forces.json, the core's its integration, differences up to "
            + "\(n(worst)); lift, drag and side within 2e-6 q S; CD marked not reliable; history \(history.rows) rows ending at the "
            + "verdict's CL; reopened by a fresh model: the same rows, the folder unchanged, no engine run" + realChecks
    }

    /// `results.legendImage`: the legend's bar, drawn back into an sRGB bitmap, holds the GPU table's colours with the
    /// upper end at the top, for every map (section 3.5; advisor: one table for shader and legend).
    static func legendImage() throws -> String {
        for map in ColorMap.allCases {
            guard let image = ResultsLegend.barImage(map), let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: 1, height: image.height, bitsPerComponent: 8, bytesPerRow: 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
                  let data = { context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: image.height)); return context.data }()
            else { throw Failed(description: "\(map.title): no bar image") }
            let bytes = data.bindMemory(to: UInt8.self, capacity: 4 * image.height)
            let table = map.table()
            try require(image.height == table.count, "\(map.title): \(image.height) rows")
            for row in 0..<image.height {
                // The context's first row is the image's top row; the top row is the table's last entry.
                let expected = table[table.count - 1 - row] * 255
                let got = SIMD3(Double(bytes[4 * row]), Double(bytes[4 * row + 1]), Double(bytes[4 * row + 2]))
                let error = max(abs(got.x - expected.x), abs(got.y - expected.y), abs(got.z - expected.z))
                try require(error <= 1, "\(map.title): row \(row) is \(got), the table's \(expected)")
            }
        }
        return "the bar of every map (\(ColorMap.allCases.map(\.title).joined(separator: ", "))) equals the GPU's table "
            + "within 1/255, the upper end at the top"
    }

    /// `results.noValue`: a hand-built wall of two triangles, one touching a vertex without a value; then a zero-width
    /// range (section 3.3).
    static func noValue(directory: URL) throws -> String {
        let renderer = try ViewportRenderer.makeDefault()
        let mesh = RenderMeshData(positions: [0, 0, 0, 1, 0, 0, 0, 1, 0, 1, 1, 0],
                                  normals: [0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1], indices: [0, 1, 2, 1, 3, 2],
                                  bounds: [0, 1, 0, 1, 0, 0])
        guard let geometry = renderer.fieldGeometry(mesh), let table = renderer.colorTable(.coolToWarm) else {
            throw Failed(description: "no GPU buffers")
        }
        let (w, h) = (width, height)
        let camera = ViewCamera(box: PlacedBox(min: .zero, max: SIMD3(1, 1, 0)), view: .top, aspect: Double(w) / Double(h))
        func pixel(_ p: SIMD3<Double>) throws -> SIMD2<Int> {
            guard let q = camera.project(p, width: Double(w), height: Double(h)) else { throw Failed(description: "\(p) behind") }
            return SIMD2(Int(q.x), Int(q.y))
        }
        let clean = try pixel(SIMD3(1.0 / 3, 1.0 / 3, 0)), touching = try pixel(SIMD3(2.0 / 3, 2.0 / 3, 0))
        func render(_ coloring: ScalarColoring) throws -> OffscreenImage {
            guard let colors = renderer.fieldColors(coloring) else { throw Failed(description: "no GPU colours") }
            return try renderer.renderImage(width: w, height: h, camera: camera, placement: .identity,
                                            options: ViewportRenderer.Options(), marker: nil, model: false,
                                            fields: [.init(geometry: geometry, colors: colors, table: table, shading: false)])
        }
        let image = try render(ScalarColoring(values: [0, 1, 0.5, .nan], range: .automatic(minimum: 0, maximum: 1)))
        try image.writePNG(to: directory.appendingPathComponent("results-novalue.png"))
        try require(!isMagenta(image.pixel(clean.x, clean.y)) && isMagenta(image.pixel(touching.x, touching.y)),
                    "clean \(image.pixel(clean.x, clean.y)), touching \(image.pixel(touching.x, touching.y))")
        let constant = try render(ScalarColoring(values: [2, 2, 2, 2], range: .automatic(minimum: 2, maximum: 2)))
        let middle = ColorMap.sample(ColorMap.coolToWarm.table(), at: 0.5) * 255
        for p in [clean, touching] {
            let c = constant.pixel(p.x, p.y)
            let error = max(abs(Double(c.x) - middle.x), abs(Double(c.y) - middle.y), abs(Double(c.z) - middle.z))
            try require(error <= 4, "zero width: \(c) at \(p), the map's middle \(middle)")
        }
        return "the triangle touching the vertex without a value is magenta, the other is not; a zero-width range "
            + "draws the map's middle (\(Int(middle.x.rounded())), \(Int(middle.y.rounded())), \(Int(middle.z.rounded())))"
    }
}
