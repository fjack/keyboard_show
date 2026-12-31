import Foundation
import IOKit
import IOKit.hid
import IOKit.hidsystem
import SignalCore
import KeyboardHID

/// F23/F24 do not perform the macOS F14/F15 brightness actions. The shortcut
/// queue continues to observe the two original physical keys. No global map
/// is written. No permanent keyboard keymap or firmware report is involved.
public struct ShortcutPair:Equatable, Hashable, Codable, Sendable {
    public let source:UInt64
    public let destination:UInt64
    public init(_ source:UInt64,_ destination:UInt64){
        self.source=source
        self.destination=destination
    }
    public static let scrollLock = ShortcutPair(0x700000047,0x700000072)
    public static let pause = ShortcutPair(0x700000048,0x700000073)
    public static func desired(for keys:Set<LaunchKey>) -> [ShortcutPair] {
        var list=[ShortcutPair]()
        if keys.contains(.scrollLock) { list.append(.scrollLock) }
        if keys.contains(.pause) { list.append(.pause) }
        return list
    }
    public static func additions(to original:[ShortcutPair],for keys:Set<LaunchKey>) throws -> [ShortcutPair] {
        var result=[ShortcutPair]()
        for item in desired(for:keys) {
            if original.contains(where: { $0.source == item.source && $0.destination != item.destination ||
                $0.source == item.destination || $0.destination == item.source }) {
                throw ShortcutMappingIssue.conflict
            }
            if !original.contains(item){ result.append(item) }
        }
        return result
    }
    /// Preserve unrelated maps, including changes made after the launcher began.
    public static func removing(_ own:[ShortcutPair],from current:[ShortcutPair]) -> [ShortcutPair] {
        var next=current
        for item in own where item == .scrollLock || item == .pause {
            if let i=next.lastIndex(of:item) { next.remove(at:i) }
        }
        return next
    }
}

public enum ShortcutMappingIssue:Error,Equatable {
    case conflict, service, changed, rejected, recovery
}

struct ShortcutReceipt: Codable,Equatable {
    let location:UInt32
    var additions:[UInt64:[ShortcutPair]]
    var valid: Bool {
        location != 0 && !additions.isEmpty && additions.count <= 2 &&
        additions.allSatisfy { id,list in
            id != 0 && !list.isEmpty && list.count<=2 && Set(list).count == list.count &&
            list.allSatisfy{ $0 == .scrollLock || $0 == .pause }
        }
    }
}

/// The service must be on the exact USB path of the already checked keyboard.
/// Only modified pairs and ephemeral service IDs are kept for crash recovery.
public final class ShortcutMapping {
    private let store:LocalStore
    private let src = "HIDKeyboardModifierMappingSrc"
    private let dst = "HIDKeyboardModifierMappingDst"
    private let property = "UserKeyMapping" as CFString
    private let client:IOHIDEventSystemClient
    private var current:[UInt64:IOHIDServiceClient]=[:]
    private var currentLocation:UInt32=0
    private var expected:[ShortcutPair]=[]
    private func requireUnprotectedInput() throws {
        if ks_secure() != 0 { throw DeviceProblem.secure }
    }
    public init(store:LocalStore) {
        self.store=store
        self.client=IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
    }
    private func services(location:UInt32) throws -> [UInt64:IOHIDServiceClient] {
        try requireUnprotectedInput()
        guard location != 0,let list=IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] else {
            throw ShortcutMappingIssue.service
        }
        var result=[UInt64:IOHIDServiceClient]()
        for item in list {
            func value(_ key:String)->Any? {IOHIDServiceClientCopyProperty(item,key as CFString)}
            func number(_ key:String)->NSNumber? { value(key) as? NSNumber }
            guard number("LocationID")?.uint32Value == location,
                  number("VendorID")?.intValue == 0x05ac, number("ProductID")?.intValue == 0x024f,
                  value("Product") as? String == "Gaming Keyboard",value("Transport") as? String == "USB",
                  IOHIDServiceClientConformsTo(item,1,6) != 0,
                  let page=number("PrimaryUsagePage")?.intValue, let usage=number("PrimaryUsage")?.intValue,
                  (page == 1 && usage == 6) || (page == 12 && usage == 1),
                  let id=(IOHIDServiceClientGetRegistryID(item) as? NSNumber)?.uint64Value, id != 0
            else { continue }
            result[id]=item
        }
        guard result.count<=2 else { throw ShortcutMappingIssue.service }
        return result
    }
    private func pairs(_ service:IOHIDServiceClient) throws -> [ShortcutPair] {
        try requireUnprotectedInput()
        guard let p=IOHIDServiceClientCopyProperty(service,property) else { return [] }
        guard let items=p as? [[String:NSNumber]],items.count<=512 else {throw ShortcutMappingIssue.conflict}
        return try items.map { item in
            guard let a=item[src],let b=item[dst],item.count==2 else {throw ShortcutMappingIssue.conflict}
            return ShortcutPair(a.uint64Value,b.uint64Value)
        }
    }
    private func change(_ service:IOHIDServiceClient,from before:[ShortcutPair],to after:[ShortcutPair]) throws {
        guard before != after else { return }
        guard try pairs(service)==before else {throw ShortcutMappingIssue.changed}
        let value=after.map{[src:NSNumber(value:$0.source),dst:NSNumber(value:$0.destination)]}
        try requireUnprotectedInput()
        guard IOHIDServiceClientSetProperty(service,property,value as CFArray),
              try pairs(service)==after else { throw ShortcutMappingIssue.rejected }
    }
    public func install(location:UInt32, for keys:Set<LaunchKey>) throws {
        try requireUnprotectedInput()
        try restore()
        let request=ShortcutPair.desired(for:keys)
        guard !request.isEmpty else {return}
        let targets=try services(location:location)
        guard !targets.isEmpty else {throw ShortcutMappingIssue.service}
        var original=[UInt64:[ShortcutPair]]()
        var receipt=ShortcutReceipt(location:location,additions:[:])
        for (id,service) in targets {
            let map=try pairs(service)
            original[id]=map
            let owned=try ShortcutPair.additions(to:map,for:keys)
            if !owned.isEmpty {receipt.additions[id]=owned}
        }
        if !receipt.additions.isEmpty {
            try store.recordShortcutReceipt(receipt)
            do {
                for (id,owned) in receipt.additions {
                    guard let old=original[id],let service=targets[id] else {throw ShortcutMappingIssue.service}
                    try change(service,from:old,to:old+owned)
                }
            } catch {
                do {try restore()}
                catch DeviceProblem.secure {throw DeviceProblem.secure}
                catch {throw ShortcutMappingIssue.recovery}
                throw error
            }
        }
        current=targets
        currentLocation=location
        expected=request
    }
    public func verify() throws {
        try requireUnprotectedInput()
        for (id,service) in current {
            let actual=try pairs(service)
            guard expected.allSatisfy({actual.contains($0)}) else {
                // A retired HID service can read back as an empty map. Only
                // reconnect if the original service itself has disappeared.
                let available = try services(location:currentLocation)
                guard available[id] != nil else { throw ShortcutMappingIssue.service }
                throw ShortcutMappingIssue.changed
            }
        }
    }
    public func restore() throws {
        try requireUnprotectedInput()
        defer {current.removeAll();currentLocation=0;expected.removeAll()}
        guard let receipt=try store.shortcutReceipt() else {return}
        let targets=try services(location:receipt.location)
        for (id,own) in receipt.additions {
            // macOS drops service-local mappings on unplug. Never apply a
            // receipt to a newly attached device, even on the same port.
            guard let service=targets[id] else {continue}
            let current=try pairs(service)
            try change(service,from:current,to:ShortcutPair.removing(own,from:current))
        }
        try store.removeShortcutReceipt()
    }
}
