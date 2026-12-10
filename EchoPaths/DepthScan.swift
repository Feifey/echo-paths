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
    /// Free distance (m) along a body-wide corridor in each candidate heading, left to right.
    /// Uses the same test as `ahead`, so a heading that looks open is still open after you turn to it.
    var bins: [Float]
    var binAzimuths: [Float]
    /// The world point at the center of the screen, if the sensor sees one.
    var centerPoint: SIMD3<Float>?
    /// The lowest surface seen in this frame (world y), when it's low enough to be the floor.
    var lowestSurface: Float?
    /// Something is right in front of the camera, closer than LiDAR measures well (about 35 cm).
    /// Those readings are low-confidence and left out of `ahead`, so without this the view would look clear.
    var tooClose = false
}

enum DepthScan {
    static let maxRange: Float = 5              // LiDAR is reliable to about 5 m
    static let corridorHalfWidth: Float = 0.3   // a 60 cm wide walking corridor
    /// Headings to test, in radians from straight ahead. Kept inside the camera's view (about ±0.43 rad in portrait).
    static let headings: [Float] = [-0.3, -0.2, -0.1, 0, 0.1, 0.2, 0.3]
    /// Ignore anything this close above the floor (rugs, door thresholds, cables).
    static let floorClearance: Float = 0.12
    /// Ignore anything higher than this above the phone (ceiling, lights).
    static let ceilingCutoff: Float = 0.5
    /// Used until the floor has been seen: the phone at chest height.
    static let assumedPhoneHeight: Float = 1.3

    /// - Parameter floorY: the floor's world height if known (from ARKit planes or earlier frames).
    static func analyze(_ frame: ARFrame, floorY: Float?) -> DepthReading? {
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

        let unproject = Unprojector(frame: frame, depthWidth: w, depthHeight: h)
        let pose = Pose(frame.camera.transform)
        let phoneY = pose.position.y
        let floor = floorY ?? (phoneY - assumedPhoneHeight)
        let cosines = headings.map { cos($0) }, sines = headings.map { sin($0) }

        var corridors = Array(repeating: [Float](), count: headings.count)
        var lowHeights: [Float] = []
        let step = 3
        // The middle of the view, counted before the confidence filter: how much of it is very close.
        var centerSamples = 0, centerNear = 0

        for v in stride(from: 0, to: h, by: step) {
            let row = (depthBase + v * depthRowBytes).assumingMemoryBound(to: Float32.self)
            let confRow = confBase.map { ($0 + v * confRowBytes).assumingMemoryBound(to: UInt8.self) }
            for u in stride(from: 0, to: w, by: step) {
                let d = row[u]
                if u > w / 4, u < w * 3 / 4, v > h / 4, v < h * 3 / 4 {
                    centerSamples += 1
                    if d.isFinite, d > 0, d < 0.35 { centerNear += 1 }
                }
                if let confRow, confRow[u] < 1 { continue }   // skip low-confidence pixels
                guard d.isFinite, d > 0.15, d < maxRange else { continue }

                let p = unproject.world(u: u, v: v, depth: d)
                if p.y < phoneY - 0.6 { lowHeights.append(p.y) }
                // Floor and ceiling aren't obstacles.
                guard p.y > floor + floorClearance, p.y < phoneY + ceilingCutoff else { continue }

                let rel = pose.relative(p)
                guard rel.ahead > 0 else { continue }
                for k in headings.indices {
                    // Rotate into the corridor's frame: a = distance along it, l = sideways from its center.
                    let a = rel.ahead * cosines[k] + rel.lateral * sines[k]
                    let l = -rel.ahead * sines[k] + rel.lateral * cosines[k]
                    if a > 0.05, abs(l) < corridorHalfWidth { corridors[k].append(a) }
                }
            }
        }

        var lowest: Float?
        if lowHeights.count >= 40 {
            let s = lowHeights.sorted()
            lowest = s[Int(Float(s.count) * 0.03)]
        }

        let clearances = corridors.map { nearest($0) ?? maxRange }
        let centerIndex = headings.firstIndex(of: 0)!
        let tooClose = centerSamples > 0 && Float(centerNear) / Float(centerSamples) > 0.3
        return DepthReading(
            ahead: tooClose ? min(clearances[centerIndex], 0.3) : clearances[centerIndex],
            bins: clearances,
            binAzimuths: headings,
            centerPoint: worldPoint(frame, rawX: 0.5, rawY: 0.5),
            lowestSurface: lowest,
            tooClose: tooClose
        )
    }

    /// The world point seen at a spot in the camera image (0...1, in the sensor's own landscape orientation),
    /// using the median depth of a small patch so one noisy pixel doesn't matter.
    static func worldPoint(_ frame: ARFrame, rawX: CGFloat, rawY: CGFloat) -> SIMD3<Float>? {
        guard let depthMap = (frame.smoothedSceneDepth ?? frame.sceneDepth)?.depthMap else { return nil }
        CVPixelBufferLockBaseAddress(depthMap, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(depthMap, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(depthMap) else { return nil }
        let w = CVPixelBufferGetWidth(depthMap), h = CVPixelBufferGetHeight(depthMap)
        let rowBytes = CVPixelBufferGetBytesPerRow(depthMap)
        let cu = min(w - 1, max(0, Int(rawX * CGFloat(w)))), cv = min(h - 1, max(0, Int(rawY * CGFloat(h))))

        var depths: [Float] = []
        for v in max(0, cv - 2)...min(h - 1, cv + 2) {
            let row = (base + v * rowBytes).assumingMemoryBound(to: Float32.self)
            for u in max(0, cu - 2)...min(w - 1, cu + 2) where row[u].isFinite && row[u] > 0.1 {
                depths.append(row[u])
            }
        }
        guard !depths.isEmpty else { return nil }
        let d = depths.sorted()[depths.count / 2]
        return Unprojector(frame: frame, depthWidth: w, depthHeight: h).world(u: cu, v: cv, depth: d)
    }

    /// A robust "nearest" value: the 5th percentile, so single noisy pixels don't trigger alerts.
    private static func nearest(_ values: [Float]) -> Float? {
        guard values.count >= 6 else { return nil }
        let s = values.sorted()
        return s[min(s.count - 1, Int(Float(s.count) * 0.05))]
    }
}

/// Turns a depth-map pixel plus its depth into a world point, using the camera intrinsics.
private struct Unprojector {
    let fx, fy, cx, cy, sx, sy: Float
    let T: simd_float4x4

    init(frame: ARFrame, depthWidth w: Int, depthHeight h: Int) {
        let camera = frame.camera
        let K = camera.intrinsics
        sx = Float(camera.imageResolution.width) / Float(w)
        sy = Float(camera.imageResolution.height) / Float(h)
        fx = K[0][0]; fy = K[1][1]; cx = K[2][0]; cy = K[2][1]
        T = camera.transform
    }

    func world(u: Int, v: Int, depth d: Float) -> SIMD3<Float> {
        let px = (Float(u) + 0.5) * sx
        let py = (Float(v) + 0.5) * sy
        // Camera space: x right, y up, looking down -z. Image y grows downward.
        let wp = T * SIMD4<Float>((px - cx) / fx * d, -(py - cy) / fy * d, -d, 1)
        return SIMD3(wp.x, wp.y, wp.z)
    }
}

/// Directions as clock positions, the convention taught in orientation and mobility training:
/// 12 o'clock is straight ahead, 3 o'clock is right, 6 o'clock is behind, 9 o'clock is left.
enum Direction {
    static func clock(_ azimuth: Float) -> Int {
        let hour = Int((azimuth / (.pi / 6)).rounded())
        let wrapped = ((hour % 12) + 12) % 12
        return wrapped == 0 ? 12 : wrapped
    }

    static func words(_ azimuth: Float) -> String { "\(clock(azimuth)) o'clock" }

    static func isBehind(_ azimuth: Float) -> Bool { [5, 6, 7].contains(clock(azimuth)) }
}
