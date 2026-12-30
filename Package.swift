// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name:"KeyboardShow",
    platforms:[.macOS(.v14)],
    products:[.executable(name:"KeyboardShow",targets:["KeyboardShow"]),
              .executable(name:"ks-probe",targets:["Probe"])],
    targets:[
        .target(name:"SignalCore"),
        .target(name:"KeyboardHID",publicHeadersPath:"include",
                linkerSettings:[.linkedFramework("IOKit"),.linkedFramework("Carbon"),.linkedFramework("CoreFoundation")]),
        .target(name:"MacSignals",dependencies:["SignalCore","KeyboardHID"]),
        .executableTarget(name:"Probe",dependencies:["SignalCore","MacSignals","KeyboardHID"]),
        .executableTarget(name:"KeyboardShow",dependencies:["SignalCore","MacSignals","KeyboardHID"]),
        .executableTarget(name:"Checks",dependencies:["SignalCore","MacSignals","KeyboardHID"],path:"Tests/SignalCoreTests")
    ],swiftLanguageModes:[.v5])
