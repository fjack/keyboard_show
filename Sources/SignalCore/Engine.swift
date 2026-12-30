import Foundation

public struct Detector:Equatable,Sendable {
    public private(set) var reading:Reading = .unknown(.unavailable)
    public private(set) var lastSuccess:Date?
    public private(set) var active=false
    public init(){}
    public mutating func accept(_ value:Reading,at now:Date) {
        reading=value
        switch value {
        case .active,.clear,.syncing:
            lastSuccess=now
            active=value == .active
        case .unknown:
            if let lastSuccess, now.timeIntervalSince(lastSuccess)>=0, now.timeIntervalSince(lastSuccess)<15 {return}
            active=false
        case .disabled,.closed:
            lastSuccess=nil
            active=false
        }
    }
}
public struct SignalState: Sendable {
    public var sources:[Origin:Detector]=[:]
    public init(){}
    public mutating func update(_ values:[Origin:Reading], enabled:Set<Origin>,at now:Date) {
        for key in Origin.allCases {
            let r:Reading=enabled.contains(key) ? (values[key] ?? .unknown(.unavailable)) : .disabled
            sources[key,default:Detector()].accept(r,at:now)
        }
    }
    public var active:Set<Origin>{Set(sources.compactMap{$0.value.active ? $0.key : nil})}
    public var running: Set<Origin> {
        Set(sources.compactMap { key, source in
            source.reading == .active || source.reading == .clear || source.reading == .syncing ? key : nil
        })
    }
}

// A single desired state, never an event backlog. The caller serialises all I/O.
public struct FrameQueue:Sendable {
    public private(set) var desired:Frame?
    public private(set) var applied:Frame?
    public private(set) var inFlight:Frame?
    public private(set) var stopped=false
    public private(set) var changedAt:TimeInterval=0
    public init(){}
    public mutating func update(_ value:Frame, at t:TimeInterval){
        guard desired != value else {return}
        desired=value;changedAt=t
    }
    public mutating func begin(at t:TimeInterval, allowed:Bool)->Frame?{
        guard allowed,!stopped,inFlight==nil, let next=desired, next != applied,t-changedAt>=1 else {return nil}
        inFlight=next
        return next
    }
    public mutating func finish(success:Bool){
        guard let value=inFlight else{return}
        if success {applied=value}
        else {stopped=true}
        inFlight=nil
    }
    public mutating func deferWrite(){inFlight=nil}
    public mutating func reset(current:Frame?=nil) {
        desired=nil; applied=current;inFlight=nil;stopped=false
    }
}
