import Foundation

/// Takes out points of a detected body that cannot be where they were put, before anything is measured with them.
enum StrayJoints {
    /// Feet below the picture. The detector puts them somewhere all the same: just inside the lower edge.
    ///
    /// - Parameters:
    ///   - people: as they were seen, in the video's own picture.
    ///   - height: of the picture, in the same unit.
    static func removeCutFeet(_ people: inout [[Skeleton]], height: Double) {
        for f in people.indices {
            for i in people[f].indices {
                guard let neck = people[f][i].neckPoint, let root = people[f][i].rootPoint else { continue }
                let size = neck.distance(to: root) / BodyModel.torsoRatio
                for side in Side.allCases {
                    if let p = people[f][i][.ankle(side)] {
                        let below = height - p.y
                        if below < BodyModel.ankleHeightRatio * size || (below < 0.15 * size && people[f][i].confidence(.ankle(side)) < 0.65) { people[f][i].remove(.ankle(side)) }
                    }
                    if let p = people[f][i][.knee(side)], height - p.y < 0.02 * size { people[f][i].remove(.knee(side)) }
                }
            }
        }
    }

    /// A nose, eye or ear far away from the neck belongs to somebody else, or to nobody.
    static func removeFarHead(_ frames: inout [Skeleton?], bodyHeight: [Double]) {
        for f in frames.indices {
            guard let neck = frames[f]?.neckPoint, bodyHeight[f].isFinite, bodyHeight[f] > 1 else { continue }
            for j in [Joint.nose] + Joint.headJoints {
                if let p = frames[f]?[j], p.distance(to: neck) > 0.24 * bodyHeight[f] { frames[f]?.remove(j) }
            }
        }
    }
}
