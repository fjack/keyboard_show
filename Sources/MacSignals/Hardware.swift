import Foundation
import KeyboardHID
import SignalCore

public final class MK870: BoardIO {
    private let handle: OpaquePointer
    public let location: UInt32
    public let registry: UInt64

    public static func check(_ code: Int32) throws {
        switch Int(code) {
        case KS_OK: return
        case KS_DISCONNECTED: throw DeviceProblem.offline
        case KS_MULTIPLE: throw DeviceProblem.ambiguous
        case KS_BUSY: throw DeviceProblem.busy
        case KS_SECURE: throw DeviceProblem.secure
        case KS_DENIED: throw DeviceProblem.permission
        case KS_TRANSPORT: throw DeviceProblem.usb
        case KS_UNSUPPORTED: throw DeviceProblem.unsupported
        case KS_CANCELLED: throw DeviceProblem.external
        case KS_WRITE_FAILED: throw DeviceProblem.unverified
        case KS_PARTIAL: throw DeviceProblem.partial
        default: throw DeviceProblem.unexpected
        }
    }
    public static func inventory() throws {
        var matches: Int32 = 0
        try check(ks_inventory(&matches))
        guard matches == 1 else { throw DeviceProblem.ambiguous }
    }
    public static func registryIdentity() throws -> UInt64 {
        var id: UInt64 = 0
        try check(ks_registry_id(&id))
        return id
    }
    public init() throws {
        var d: OpaquePointer?
        var reg: UInt64 = 0
        try Self.check(ks_open(&d,&reg))
        guard let d else { throw DeviceProblem.offline }
        handle = d
        registry = reg
        location = ks_location(d)
    }
    deinit { ks_close(handle) }
    public func readLight() throws -> [UInt8] {
        var light = [UInt8](repeating:0,count:7)
        try Self.check(ks_light_read(handle,&light,7))
        return light
    }
    public func read() throws -> BoardImage {
        // ks_board_read verifies the same light parameters at both boundaries.
        var light = [UInt8](repeating:0,count:7)
        var image = [UInt8](repeating:0,count:384)
        let result = ks_board_read(handle,&light,7,&image,384)
        if result == KS_UNSUPPORTED {
            // The high nibble can select a wave direction beyond the three
            // picture banks. Do not issue a picture read for such directions.
            let current = try readLight()
            guard current[3] >> 4 > 2, try readLight() == current else { throw DeviceProblem.external }
            return BoardImage(light:current,picture:[])
        }
        try Self.check(result)
        return BoardImage(light:light,picture:image)
    }
    public func light(from: BoardImage, to: [UInt8], initial:[UInt8]) throws {
        guard from.valid, to.count == 7, (to == Frame.ice && initial.isEmpty) || (to.first == 19 && ColumnLevels.valid(initial)) else { throw DeviceProblem.unsupported }
        // Guard the picture as well as the light before changing which slot is shown.
        guard try read() == from else { throw DeviceProblem.external }
        try Self.check(ks_light_set(handle,from.light,to,7,initial,initial.count))
    }
    public func columns(from: BoardImage, dark: [UInt8]) throws {
        guard from.isReminder, dark.count == 3 else { throw DeviceProblem.unsupported }
        try Self.check(ks_columns_set(handle,from.light,7,dark,3))
    }
    public func restoreFactoryPicture(from: BoardImage) throws {
        guard from.valid, from.light == Frame.ice, from.picture != Frame.factoryPicture else {throw DeviceProblem.unsupported}
        try Self.check(ks_restore_factory_picture(handle,from.light,from.picture,from.picture.count))
    }
}
