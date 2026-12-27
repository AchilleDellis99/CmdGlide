import Foundation

/// Un punto sul trackpad. x e y vanno da 0 a 1, con l'origine in basso a sinistra.
public struct PadPoint: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }

    func distance(to p: PadPoint) -> Double { hypot(x - p.x, y - p.y) }

    /// Corregge le proporzioni: il trackpad è più largo che alto.
    public static let aspect = 1.6
    var physical: PadPoint { PadPoint(x * Self.aspect, y) }
}

func pathLength(_ points: [PadPoint]) -> Double {
    zip(points, points.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
}

/// Un contatto letto dal driver del trackpad.
public struct Touch: Equatable, Sendable {
    public var id: Int32
    public var point: PadPoint
    public init(id: Int32, point: PadPoint) { self.id = id; self.point = point }

    /// Dimensione della struct `MTTouch` del framework privato MultitouchSupport.
    public static let stride = 96

    /// Decodifica i contatti grezzi, tenendo solo le dita davvero appoggiate.
    public static func decode(_ raw: UnsafeRawPointer, count: Int) -> [Touch] {
        (0..<count).compactMap { i in
            let t = raw + i * stride
            let state = t.loadUnaligned(fromByteOffset: 20, as: Int32.self)
            guard state == 4 || state == 5 else { return nil } // appoggio, contatto
            let x = Double(t.loadUnaligned(fromByteOffset: 32, as: Float.self))
            let y = Double(t.loadUnaligned(fromByteOffset: 36, as: Float.self))
            guard x.isFinite, y.isFinite else { return nil }
            return Touch(id: t.loadUnaligned(fromByteOffset: 16, as: Int32.self), point: PadPoint(x, y))
        }
    }
}
