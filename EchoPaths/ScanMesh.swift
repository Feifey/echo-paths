import ARKit
import RealityKit
import SwiftUI

/// The LiDAR scan as one triangle mesh in room coordinates, so it can be saved next to a map and looked at later.
/// (ARKit's map file keeps only the feature points it needs to recognize the room, not the 3D surfaces.)
struct ScanMesh {
    var vertices: [SIMD3<Float>] = []
    /// Three vertex indices per triangle.
    var faces: [UInt32] = []
    /// ARMeshClassification raw value per triangle: 1 wall, 2 floor, 3 ceiling, 4 table, 5 seat, 6 window, 7 door.
    var classes: [UInt8] = []

    var isEmpty: Bool { faces.isEmpty }

    init() {}

    /// Collects every mesh piece ARKit has built so far.
    init(anchors: [ARMeshAnchor]) {
        for anchor in anchors {
            let g = anchor.geometry
            let base = UInt32(vertices.count)
            let v = g.vertices
            for i in 0..<v.count {
                let p = v.buffer.contents().advanced(by: v.offset + v.stride * i)
                    .assumingMemoryBound(to: (Float, Float, Float).self).pointee
                let w = anchor.transform * SIMD4<Float>(p.0, p.1, p.2, 1)
                vertices.append(SIMD3(w.x, w.y, w.z))
            }
            let f = g.faces
            let indexCount = f.count * f.indexCountPerPrimitive
            let raw = f.buffer.contents()
            for i in 0..<indexCount {
                let index: UInt32 = f.bytesPerIndex == 2
                    ? UInt32(raw.advanced(by: i * 2).assumingMemoryBound(to: UInt16.self).pointee)
                    : raw.advanced(by: i * 4).assumingMemoryBound(to: UInt32.self).pointee
                faces.append(base + index)
            }
            if let c = g.classification {
                for i in 0..<f.count {
                    classes.append(c.buffer.contents().advanced(by: c.offset + c.stride * i)
                        .assumingMemoryBound(to: UInt8.self).pointee)
                }
            } else {
                classes.append(contentsOf: repeatElement(0, count: f.count))
            }
        }
    }

    // MARK: File: "EPM1", vertex count, triangle count, vertices, indices, classes.

    func data() -> Data {
        var d = Data("EPM1".utf8)
        var vc = UInt32(vertices.count), fc = UInt32(classes.count)
        d.append(Data(bytes: &vc, count: 4))
        d.append(Data(bytes: &fc, count: 4))
        let flat = vertices.flatMap { [$0.x, $0.y, $0.z] }
        flat.withUnsafeBytes { d.append(contentsOf: $0) }
        faces.withUnsafeBytes { d.append(contentsOf: $0) }
        d.append(contentsOf: classes)
        return d
    }

    init?(data d: Data) {
        guard d.count >= 12, String(data: d.prefix(4), encoding: .utf8) == "EPM1" else { return nil }
        let vc = Int(d.subdata(in: 4..<8).withUnsafeBytes { $0.load(as: UInt32.self) })
        let fc = Int(d.subdata(in: 8..<12).withUnsafeBytes { $0.load(as: UInt32.self) })
        let vEnd = 12 + vc * 12, fEnd = vEnd + fc * 12
        guard d.count >= fEnd + fc else { return nil }
        let floats: [Float] = d.subdata(in: 12..<vEnd).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        vertices = stride(from: 0, to: floats.count, by: 3).map { SIMD3(floats[$0], floats[$0 + 1], floats[$0 + 2]) }
        faces = d.subdata(in: vEnd..<fEnd).withUnsafeBytes { Array($0.bindMemory(to: UInt32.self)) }
        classes = Array(d.subdata(in: fEnd..<(fEnd + fc)))
    }

    private func centroid(_ t: Int) -> SIMD3<Float> {
        (vertices[Int(faces[t * 3])] + vertices[Int(faces[t * 3 + 1])] + vertices[Int(faces[t * 3 + 2])]) / 3
    }

    /// The scan from earlier visits plus this visit's. Where this visit scanned again (20 cm cells),
    /// its newer surfaces replace the old ones, so rescanned areas don't pile up in layers.
    static func merged(base: ScanMesh, with new: ScanMesh, cell: Float = 0.2) -> ScanMesh {
        guard !base.isEmpty else { return new }
        guard !new.isEmpty else { return base }
        func key(_ p: SIMD3<Float>) -> SIMD3<Int32> {
            SIMD3<Int32>(Int32((p.x / cell).rounded(.down)), Int32((p.y / cell).rounded(.down)), Int32((p.z / cell).rounded(.down)))
        }
        var covered = Set<SIMD3<Int32>>()
        for t in new.classes.indices { covered.insert(key(new.centroid(t))) }
        var out = new
        var remap: [UInt32: UInt32] = [:]
        for t in base.classes.indices where !covered.contains(key(base.centroid(t))) {
            for k in 0..<3 {
                let i = base.faces[t * 3 + k]
                if let j = remap[i] {
                    out.faces.append(j)
                } else {
                    let j = UInt32(out.vertices.count)
                    out.vertices.append(base.vertices[Int(i)])
                    remap[i] = j
                    out.faces.append(j)
                }
            }
            out.classes.append(base.classes[t])
        }
        return out
    }

    /// Square meters of floor that were scanned: a quick check of how much of the room was covered.
    var floorArea: Float {
        var total: Float = 0
        for t in classes.indices where classes[t] == 2 {
            let a = vertices[Int(faces[t * 3])], b = vertices[Int(faces[t * 3 + 1])], c = vertices[Int(faces[t * 3 + 2])]
            total += simd_length(simd_cross(b - a, c - a)) / 2
        }
        return total
    }
}

/// A place or QR code to show in the 3D view.
struct ScanMarker: Identifiable {
    enum Kind { case place, code }
    let id = UUID()
    let kind: Kind
    let name: String
    let position: SIMD3<Float>
}

/// Everything the 3D view shows for one map.
struct ScanSnapshot {
    var title: String
    var mesh: ScanMesh
    var markers: [ScanMarker]
    /// Feature points from the map file: shown only when an older map has no saved surfaces.
    var featurePoints: [SIMD3<Float>]
}

// MARK: - The 3D view

/// Drag to turn the scan, pinch to zoom. The ceiling is hidden so you can see into the room from above.
struct ScanViewer: View {
    let load: () async -> ScanSnapshot?
    @Environment(\.dismiss) private var dismiss
    @State private var snapshot: ScanSnapshot?
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let snapshot, !(snapshot.mesh.isEmpty && snapshot.featurePoints.isEmpty) {
                    ScanScene(snapshot: snapshot)
                        .accessibilityElement()
                        .accessibilityLabel(summary(snapshot))
                    legend(snapshot)
                } else if loaded {
                    ContentUnavailableView("Nothing Scanned Yet", systemImage: "cube.transparent",
                                           description: Text("Walk around slowly with the camera pointing at walls, floor and furniture, then look again."))
                } else {
                    ProgressView("Loading the scan…").frame(maxHeight: .infinity)
                }
            }
            .background(Color.black)
            .navigationTitle(snapshot?.title ?? "3D Scan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .task {
            snapshot = await load()
            loaded = true
        }
    }

    private func summary(_ s: ScanSnapshot) -> String {
        let places = s.markers.filter { $0.kind == .place }.count
        let codes = s.markers.filter { $0.kind == .code }.count
        var text = s.mesh.isEmpty
            ? "Only feature points were saved with this map, no surfaces."
            : String(format: "About %.0f square meters of floor scanned.", s.mesh.floorArea)
        text += " \(places) place\(places == 1 ? "" : "s"), \(codes) QR code\(codes == 1 ? "" : "s")."
        return text
    }

    private func legend(_ s: ScanSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(summary(s)).font(.headline)
            if !s.mesh.isEmpty {
                HStack(spacing: 14) {
                    swatch(.init(white: 0.75), "Wall"); swatch(.init(red: 0.35, green: 0.55, blue: 0.9), "Floor")
                    swatch(.orange, "Furniture"); swatch(.yellow, "Door")
                }
                .font(.subheadline)
            }
            Text("Gaps are spots the scan missed. Walk there with the camera to fill them in. Drag to turn, pinch to zoom.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(white: 0.1))
    }

    private func swatch(_ color: Color, _ name: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 14, height: 14).accessibilityHidden(true)
            Text(name)
        }
    }
}

/// RealityKit scene: the mesh colored by type, places as yellow balls, QR codes as white tiles, each with its name.
private struct ScanScene: View {
    let snapshot: ScanSnapshot

    var body: some View {
        RealityView { content in
            let root = Entity()
            var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude), hi = -lo
            let points = snapshot.mesh.isEmpty ? snapshot.featurePoints : snapshot.mesh.vertices
            for p in points { lo = simd_min(lo, p); hi = simd_max(hi, p) }
            let center = (lo + hi) / 2
            let size = max(2, simd_length(hi - lo))

            if !snapshot.mesh.isEmpty {
                for entity in Self.meshEntities(snapshot.mesh) { root.addChild(entity) }
            } else if let dots = Self.pointCloud(snapshot.featurePoints) {
                root.addChild(dots)
            }
            for m in snapshot.markers { root.addChild(Self.marker(m)) }
            root.position = -center
            content.add(root)

            let light = DirectionalLight()
            light.light.intensity = 3000
            light.look(at: .zero, from: [1, 3, 2], relativeTo: nil)
            content.add(light)

            let camera = PerspectiveCamera()
            camera.look(at: .zero, from: [0, size * 0.8, size * 0.7], relativeTo: nil)
            content.add(camera)
        }
        .realityViewCameraControls(.orbit)
    }

    private static func color(_ c: UInt8) -> UIColor {
        switch c {
        case 1: return UIColor(white: 0.75, alpha: 1)                               // wall
        case 2: return UIColor(red: 0.35, green: 0.55, blue: 0.9, alpha: 1)          // floor
        case 4, 5: return .orange                                                    // table, seat
        case 6: return .cyan                                                         // window
        case 7: return .yellow                                                       // door
        default: return UIColor(white: 0.5, alpha: 1)
        }
    }

    /// One mesh per kind of surface, with flat shading so the shapes are easy to read. Ceiling left out.
    private static func meshEntities(_ mesh: ScanMesh) -> [Entity] {
        var byClass: [UInt8: [Int]] = [:]
        for t in mesh.classes.indices where mesh.classes[t] != 3 { byClass[mesh.classes[t], default: []].append(t) }
        var entities: [Entity] = []
        for (cls, triangles) in byClass {
            // Large scans: show at most 120,000 triangles per kind.
            let step = max(1, triangles.count / 120_000)
            var positions: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = []
            for k in stride(from: 0, to: triangles.count, by: step) {
                let t = triangles[k]
                let a = mesh.vertices[Int(mesh.faces[t * 3])]
                let b = mesh.vertices[Int(mesh.faces[t * 3 + 1])]
                let c = mesh.vertices[Int(mesh.faces[t * 3 + 2])]
                var n = simd_cross(b - a, c - a)
                n = simd_length(n) > 0 ? simd_normalize(n) : [0, 1, 0]
                positions += [a, b, c]
                normals += [n, n, n]
            }
            var d = MeshDescriptor(name: "class\(cls)")
            d.positions = MeshBuffers.Positions(positions)
            d.normals = MeshBuffers.Normals(normals)
            d.primitives = .triangles((0..<UInt32(positions.count)).map { $0 })
            guard let resource = try? MeshResource.generate(from: [d]) else { continue }
            var material = SimpleMaterial(color: color(cls), roughness: 0.9, isMetallic: false)
            material.faceCulling = .none   // see walls from both sides
            entities.append(ModelEntity(mesh: resource, materials: [material]))
        }
        return entities
    }

    /// Older maps: the feature points ARKit saved, as tiny cubes.
    private static func pointCloud(_ points: [SIMD3<Float>]) -> Entity? {
        guard !points.isEmpty else { return nil }
        let step = max(1, points.count / 6000)
        let s: Float = 0.015
        let corners: [SIMD3<Float>] = [[-s, -s, -s], [s, -s, -s], [s, s, -s], [-s, s, -s],
                                       [-s, -s, s], [s, -s, s], [s, s, s], [-s, s, s]]
        let cube: [UInt32] = [0, 1, 2, 0, 2, 3, 4, 6, 5, 4, 7, 6, 0, 4, 5, 0, 5, 1,
                              3, 2, 6, 3, 6, 7, 0, 3, 7, 0, 7, 4, 1, 5, 6, 1, 6, 2]
        var positions: [SIMD3<Float>] = [], indices: [UInt32] = []
        for k in stride(from: 0, to: points.count, by: step) {
            let base = UInt32(positions.count)
            positions += corners.map { points[k] + $0 }
            indices += cube.map { base + $0 }
        }
        var d = MeshDescriptor(name: "points")
        d.positions = MeshBuffers.Positions(positions)
        d.primitives = .triangles(indices)
        guard let resource = try? MeshResource.generate(from: [d]) else { return nil }
        return ModelEntity(mesh: resource, materials: [UnlitMaterial(color: .cyan)])
    }

    private static func marker(_ m: ScanMarker) -> Entity {
        let root = Entity()
        root.position = m.position
        let shape: ModelEntity = m.kind == .place
            ? ModelEntity(mesh: .generateSphere(radius: 0.1), materials: [UnlitMaterial(color: .systemYellow)])
            : ModelEntity(mesh: .generateBox(size: [0.18, 0.18, 0.03]), materials: [UnlitMaterial(color: .white)])
        root.addChild(shape)
        let text = MeshResource.generateText(m.kind == .code ? "QR: \(m.name)" : m.name,
                                             extrusionDepth: 0.005, font: .boldSystemFont(ofSize: 0.14))
        let label = ModelEntity(mesh: text, materials: [UnlitMaterial(color: m.kind == .place ? .systemYellow : .white)])
        label.position = [-text.bounds.center.x, 0.18, 0]
        let billboard = Entity()
        billboard.components.set(BillboardComponent())
        billboard.addChild(label)
        root.addChild(billboard)
        return root
    }
}
