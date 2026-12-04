import ARKit
import Metal
import simd

extension ARMeshClassification {
    /// What to say out loud for this surface type.
    var spoken: String? {
        switch self {
        case .wall: return "Wall"
        case .floor: return "Floor"
        case .ceiling: return "Ceiling"
        case .table: return "Table"
        case .seat: return "Seat"
        case .window: return "Window"
        case .door: return "Door"
        case .none: return nil
        @unknown default: return nil
        }
    }
}

enum MeshLabel {
    /// The labeled surface (door, wall, seat…) of the LiDAR mesh closest to a world point.
    static func classify(point: SIMD3<Float>, anchors: [ARMeshAnchor], radius: Float = 0.3) -> ARMeshClassification {
        var bestDistance = radius
        var best = ARMeshClassification.none
        for anchor in anchors {
            let g = anchor.geometry
            guard g.classification != nil else { continue }
            let lp4 = anchor.transform.inverse * SIMD4<Float>(point.x, point.y, point.z, 1)
            let local = SIMD3<Float>(lp4.x, lp4.y, lp4.z)
            for f in 0..<g.faces.count {
                let cls = g.classification(ofFace: f)
                guard cls != .none else { continue }
                let (a, b, c) = g.faceIndices(f)
                let centroid = (g.vertex(a) + g.vertex(b) + g.vertex(c)) / 3
                let d = simd_distance(centroid, local)
                if d < bestDistance {
                    bestDistance = d
                    best = cls
                }
            }
        }
        return best
    }
}

extension ARMeshGeometry {
    func vertex(_ index: UInt32) -> SIMD3<Float> {
        let p = vertices.buffer.contents().advanced(by: vertices.offset + vertices.stride * Int(index))
        let t = p.assumingMemoryBound(to: (Float, Float, Float).self).pointee
        return SIMD3(t.0, t.1, t.2)
    }

    func faceIndices(_ face: Int) -> (UInt32, UInt32, UInt32) {
        let perFace = faces.indexCountPerPrimitive
        let bytes = faces.bytesPerIndex
        let base = faces.buffer.contents()
        func index(_ k: Int) -> UInt32 {
            let p = base.advanced(by: (face * perFace + k) * bytes)
            return bytes == 2
                ? UInt32(p.assumingMemoryBound(to: UInt16.self).pointee)
                : p.assumingMemoryBound(to: UInt32.self).pointee
        }
        return (index(0), index(1), index(2))
    }

    func classification(ofFace face: Int) -> ARMeshClassification {
        guard let c = classification else { return .none }
        let p = c.buffer.contents().advanced(by: c.offset + c.stride * face)
        return ARMeshClassification(rawValue: Int(p.assumingMemoryBound(to: UInt8.self).pointee)) ?? .none
    }
}
