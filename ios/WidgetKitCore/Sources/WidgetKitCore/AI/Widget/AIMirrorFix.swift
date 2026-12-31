import Foundation

/// Arabic draws layers with `mirror: true` on the other side (ADR-010). When a reply mirrors some layers and forgets one, that one stays
/// behind: a ring lands on the number it stood beside, and a tap area leaves its button. Any layer whose neighbors change in Arabic is
/// mirrored with them (ADR-059). Twin of `AIMirrorFix.kt`.
enum AIMirrorFix {
    static func fix(_ spec: WidgetSpec) -> WidgetSpec {
        guard spec.layers.contains(where: { $0.mirror == true }) else { return spec }
        var fixed = spec
        let width = spec.canvas.width
        func drawn(_ layer: Layer) -> Frame { layer.mirror == true ? layer.frame.mirrored(canvasWidth: width) : layer.frame }
        // Mirroring one can leave the next one behind, so go on until nothing changes.
        for _ in fixed.layers.indices {
            let behind = fixed.layers.indices.first { index in
                let layer = fixed.layers[index]
                return layer.mirror != true && fixed.layers.contains { other in
                    other.mirror == true && SpecLayout.collide(layer.frame, other.frame) != SpecLayout.collide(layer.frame, drawn(other))
                }
            }
            guard let behind else { break }
            fixed.layers[behind].mirror = true
        }
        return fixed
    }
}
