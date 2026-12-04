import ARKit
import simd

/// Where the phone is and which way the holder is facing, flattened to the floor plane.
struct Pose {
    let position: SIMD3<Float>
    let forward: SIMD3<Float>   // horizontal, unit length
    let right: SIMD3<Float>     // horizontal, unit length

    init(_ t: simd_float4x4) {
        position = SIMD3(t.columns.3.x, t.columns.3.y, t.columns.3.z)
        // The camera looks along its -Z axis (out of the back of the phone).
        var f = -SIMD3<Float>(t.columns.2.x, 0, t.columns.2.z)
        if simd_length(f) < 1e-3 { f = SIMD3(0, 0, -1) }
        forward = simd_normalize(f)
        right = simd_cross(forward, SIMD3(0, 1, 0))
    }

    /// A world point described relative to the holder.
    /// azimuth: radians, negative = left, positive = right. distance/ahead/lateral: meters along the floor.
    func relative(_ p: SIMD3<Float>) -> (azimuth: Float, distance: Float, height: Float, ahead: Float, lateral: Float) {
        let r = p - position
        let a = simd_dot(r, forward)
        let l = simd_dot(r, right)
        return (atan2(l, a), (a * a + l * l).squareRoot(), r.y, a, l)
    }
}

/// One analysis of the LiDAR depth map.
struct DepthReading {
    /// Distance (m) to the nearest obstacle in a body-wide corridor straight ahead. `DepthScan.maxRange` when clear.
    var ahead: Float
    /// Free distance (m) in each direction, left to right.
    var bins: [Float]
    var binAzimuths: [Float]
    /// The world point at the center of the screen, if the sensor sees one.
    var centerPoint: SIMD3<Float>?
}

enum DepthScan {
    static let binCount = 5
    static let halfFOV: Float = 0.45            // about ±26°, the camera's width in portrait
    static let maxRange: Float = 5              // LiDAR is reliable to about 5 m
    static let corridorHalfWidth: Float = 0.3   // a 60 cm wide walking corridor
    /// Ignore points lower than this below the phone (the floor) or higher above it (the ceiling).
    static let floorCutoff: Float = -1.1
    static let ceilingCutoff: Float = 0.5

    static let binAzimuths: [Float] = (0..<binCount).map { i in
        -halfFOV + (Float(i) + 0.5) * 2 * halfFOV / Float(binCount)
    }

    static func analyze(_ frame: ARFrame) -> DepthReading? {
        guard let depthData = frame.smoothedSceneDepth ?? frame.sceneDepth else { return nil }

        let depthMap = depthData.depthMap
        CVPixelBufferLockBaseAddress(depthMap, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(depthMap, .readOnly) }
        guard let depthBase = CVPixelBufferGetBaseAddress(depthMap) else { return nil }
        let w = CVPixelBufferGetWidth(depthMap)
        let h = CVPixelBufferGetHeight(depthMap)
        let depthRowBytes = CVPixelBufferGetBytesPerRow(depthMap)

        let confMap = depthData.confidenceMap
        var confBase: UnsafeMutableRawPointer?
        var confRowBytes = 0
        if let confMap {
            CVPixelBufferLockBaseAddress(confMap, .readOnly)
            confBase = CVPixelBufferGetBaseAddress(confMap)
            confRowBytes = CVPixelBufferGetBytesPerRow(confMap)
        }
        defer { if let confMap { CVPixelBufferUnlockBaseAddress(confMap, .readOnly) } }

        let camera = frame.camera
        let K = camera.intrinsics
        let sx = Float(camera.imageResolution.width) / Float(w)
        let sy = Float(camera.imageResolution.height) / Float(h)
        let fx = K[0][0], fy = K[1][1], cx = K[2][0], cy = K[2][1]
        let T = camera.transform
        let pose = Pose(T)

        func worldPoint(u: Int, v: Int, depth d: Float) -> SIMD3<Float> {
            let px = (Float(u) + 0.5) * sx
            let py = (Float(v) + 0.5) * sy
            // Camera space: x right, y up, looking down -z. Image y grows downward.
            let local = SIMD4<Float>((px - cx) / fx * d, -(py - cy) / fy * d, -d, 1)
            let wp = T * local
            return SIMD3(wp.x, wp.y, wp.z)
        }

        var binSamples = Array(repeating: [Float](), count: binCount)
        var corridor: [Float] = []
        let step = 3

        for v in stride(from: 0, to: h, by: step) {
            let row = (depthBase + v * depthRowBytes).assumingMemoryBound(to: Float32.self)
            let confRow = confBase.map { ($0 + v * confRowBytes).assumingMemoryBound(to: UInt8.self) }
            for u in stride(from: 0, to: w, by: step) {
                if let confRow, confRow[u] < 1 { continue }   // skip low-confidence pixels
                let d = row[u]
                guard d.isFinite, d > 0.15, d < maxRange else { continue }

                let rel = pose.relative(worldPoint(u: u, v: v, depth: d))
                guard rel.height > floorCutoff, rel.height < ceilingCutoff, rel.ahead > 0 else { continue }

                if abs(rel.lateral) < corridorHalfWidth { corridor.append(rel.ahead) }
                if abs(rel.azimuth) < halfFOV {
                    let i = min(binCount - 1, Int((rel.azimuth + halfFOV) / (2 * halfFOV) * Float(binCount)))
                    binSamples[i].append(rel.distance)
                }
            }
        }

        // Median depth of a small patch at the center of the screen.
        var centerDepths: [Float] = []
        for v in max(0, h / 2 - 2)...min(h - 1, h / 2 + 2) {
            let row = (depthBase + v * depthRowBytes).assumingMemoryBound(to: Float32.self)
            for u in max(0, w / 2 - 2)...min(w - 1, w / 2 + 2) {
                let d = row[u]
                if d.isFinite, d > 0.1 { centerDepths.append(d) }
            }
        }
        var center: SIMD3<Float>?
        if !centerDepths.isEmpty {
            let sorted = centerDepths.sorted()
            center = worldPoint(u: w / 2, v: h / 2, depth: sorted[sorted.count / 2])
        }

        return DepthReading(
            ahead: nearest(corridor) ?? maxRange,
            bins: binSamples.map { nearest($0) ?? maxRange },
            binAzimuths: binAzimuths,
            centerPoint: center
        )
    }

    /// A robust "nearest" value: the 5th percentile, so single noisy pixels don't trigger alerts.
    private static func nearest(_ values: [Float]) -> Float? {
        guard values.count >= 6 else { return nil }
        let s = values.sorted()
        return s[min(s.count - 1, Int(Float(s.count) * 0.05))]
    }
}

enum Direction {
    static func words(_ azimuth: Float) -> String {
        let a = abs(azimuth)
        let side = azimuth < 0 ? "left" : "right"
        if a < 0.2 { return "straight ahead" }
        if a < 0.7 { return "slightly \(side)" }
        if a < 2.2 { return "to your \(side)" }
        return "behind you"
    }
}
