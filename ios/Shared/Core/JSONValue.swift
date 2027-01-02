import Foundation

/// Any JSON. It's for requests where a null means something, because Swift leaves a nil out, and for figures that go back to the server as they came.
enum JSONValue: Codable, Hashable {
    case null, bool(Bool), int(Int), number(Double), text(String), list([JSONValue]), object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let x = try? c.decode(Bool.self) { self = .bool(x) }
        else if let x = try? c.decode(Int.self) { self = .int(x) }
        else if let x = try? c.decode(Double.self) { self = .number(x) }
        else if let x = try? c.decode(String.self) { self = .text(x) }
        else if let x = try? c.decode([JSONValue].self) { self = .list(x) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let x): try c.encode(x)
        case .int(let x): try c.encode(x)
        case .number(let x): try c.encode(x)
        case .text(let x): try c.encode(x)
        case .list(let x): try c.encode(x)
        case .object(let x): try c.encode(x)
        }
    }
}

extension JSONValue: ExpressibleByNilLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral, ExpressibleByStringLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    init(nilLiteral: ()) { self = .null }
    init(booleanLiteral x: Bool) { self = .bool(x) }
    init(integerLiteral x: Int) { self = .int(x) }
    init(floatLiteral x: Double) { self = .number(x) }
    init(stringLiteral x: String) { self = .text(x) }
    init(arrayLiteral x: JSONValue...) { self = .list(x) }
    init(dictionaryLiteral x: (String, JSONValue)...) { self = .object(Dictionary(x) { $1 }) }
}

/// A change to send to the server.
struct Change: Equatable {
    let method: String
    let path: String
    var body: JSONValue? = nil
}
