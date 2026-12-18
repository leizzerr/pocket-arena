import Foundation
import simd

struct ArenaGeometry {
    static let minimumSpacing: Float = 0.38
    static let maximumHeightDifference: Float = 0.14
    let corners: [SIMD3<Float>]
    let elevation: Float

    init?(_ corners: [SIMD3<Float>]) {
        guard corners.count == 4,
              corners.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }) else { return nil }

        let heights = corners.map(\.y)
        guard let lowest = heights.min(), let highest = heights.max(),
              highest - lowest <= Self.maximumHeightDifference else { return nil }

        let points = corners.map { SIMD2<Float>($0.x, $0.z) }
        let edges = points.indices.map { points[($0 + 1) % 4] - points[$0] }
        let turns = edges.indices.map { Self.cross(edges[$0], edges[($0 + 1) % 4]) }
        guard edges.allSatisfy({ simd_length($0) >= Self.minimumSpacing }),
              (turns.allSatisfy({ $0 > 0.035 }) || turns.allSatisfy({ $0 < -0.035 })) else { return nil }

        let twiceArea = points.indices.reduce(Float.zero) { total, index in
            total + Self.cross(points[index] - points[0], points[(index + 1) % 4] - points[0])
        }
        guard abs(twiceArea) >= 0.7 else { return nil }

        elevation = heights.reduce(0, +) / 4
        self.corners = corners
    }

    func point(u: Float, v: Float, lift: Float = 0) -> SIMD3<Float> {
        let first = simd_mix(corners[0], corners[1], SIMD3<Float>(repeating: u))
        let second = simd_mix(corners[3], corners[2], SIMD3<Float>(repeating: u))
        var point = simd_mix(first, second, SIMD3<Float>(repeating: v))
        point.y = elevation + lift
        return point
    }

    static func groundDistance(_ first: SIMD3<Float>, _ second: SIMD3<Float>) -> Float {
        simd_distance(SIMD2(first.x, first.z), SIMD2(second.x, second.z))
    }

    private static func cross(_ first: SIMD2<Float>, _ second: SIMD2<Float>) -> Float {
        first.x * second.y - first.y * second.x
    }
}
