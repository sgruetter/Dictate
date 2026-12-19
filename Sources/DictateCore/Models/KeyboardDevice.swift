import Foundation

public struct KeyboardDevice: Identifiable, Codable, Hashable, Sendable {
    public static let builtInID = "builtin"
    public static let maxNameLength = 120

    public let id: String
    public let name: String
    public let isBuiltIn: Bool
    public let vendorID: Int?
    public let productID: Int?
    public let serialNumber: String?
    public let transport: String?

    public init(
        id: String? = nil,
        name: String,
        isBuiltIn: Bool,
        vendorID: Int? = nil,
        productID: Int? = nil,
        serialNumber: String? = nil,
        transport: String? = nil
    ) {
        let normalizedName = Self.sanitizeName(name, isBuiltIn: isBuiltIn)
        let normalizedSerial = Self.sanitizeOptionalString(serialNumber)
        let normalizedTransport = Self.sanitizeOptionalString(transport)

        self.name = normalizedName
        self.isBuiltIn = isBuiltIn
        self.vendorID = vendorID
        self.productID = productID
        self.serialNumber = normalizedSerial
        self.transport = normalizedTransport

        if let explicitID = id?.trimmingCharacters(in: .whitespacesAndNewlines), !explicitID.isEmpty {
            self.id = explicitID
        } else {
            self.id = Self.makeID(
                name: normalizedName,
                isBuiltIn: isBuiltIn,
                vendorID: vendorID,
                productID: productID,
                serialNumber: normalizedSerial
            )
        }
    }

    public static func makeID(
        name: String,
        isBuiltIn: Bool,
        vendorID: Int?,
        productID: Int?,
        serialNumber: String?
    ) -> String {
        if isBuiltIn {
            return builtInID
        }
        let vendor = vendorID ?? 0
        let product = productID ?? 0
        if let serial = sanitizeOptionalString(serialNumber) {
            return "ext:\(vendor):\(product):s:\(serial)"
        }
        let normalizedName = sanitizeName(name, isBuiltIn: false).lowercased()
        return "ext:\(vendor):\(product):n:\(normalizedName)"
    }

    public static func sanitizeName(_ rawName: String, isBuiltIn: Bool) -> String {
        let trimmed = String(
            rawName
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .prefix(maxNameLength)
        )
        if !trimmed.isEmpty {
            return trimmed
        }
        return isBuiltIn ? "Built-in Keyboard" : "External Keyboard"
    }

    private static func sanitizeOptionalString(_ raw: String?) -> String? {
        guard let raw else {
            return nil
        }
        let trimmed = String(
            raw
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .prefix(maxNameLength)
        )
        return trimmed.isEmpty ? nil : trimmed
    }
}

public enum KeyboardScope: Codable, Hashable, Sendable {
    case anyKeyboard
    case specific(KeyboardDevice)

    public var keyboardID: String? {
        switch self {
        case .anyKeyboard:
            return nil
        case .specific(let device):
            return device.id
        }
    }

    public var isSpecific: Bool {
        if case .specific = self {
            return true
        }
        return false
    }

    public var displayName: String {
        switch self {
        case .anyKeyboard:
            return "Any Keyboard"
        case .specific(let device):
            return device.name
        }
    }

    /// Stable key identifying scope equality independently of mutable metadata like transport.
    public var matchKey: String {
        switch self {
        case .anyKeyboard:
            return "any"
        case .specific(let device):
            return "kbd:\(device.id)"
        }
    }
}

public struct ShortcutBinding: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var scope: KeyboardScope
    public var shortcut: ShortcutDescriptor

    public init(
        id: UUID = UUID(),
        scope: KeyboardScope,
        shortcut: ShortcutDescriptor
    ) {
        self.id = id
        self.scope = scope
        self.shortcut = shortcut
    }

    public static let defaultAnyKeyboard = ShortcutBinding(
        id: UUID(uuidString: "00000000-0000-4000-8000-000000000001") ?? UUID(),
        scope: .anyKeyboard,
        shortcut: .defaultShortcut
    )
}
