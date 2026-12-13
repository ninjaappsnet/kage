import ProjectDescription

let shared: [SourceFileGlob] = [
  "../supacode/DeviceGate/DeviceGateRequest.swift",
  "../supacode/DeviceGate/DeviceGateWire.swift",
  "../supacode/DeviceGate/DeviceKey.swift",
  "../supacode/DeviceGate/DevicePairingWire.swift",
  "../supacode/DeviceGate/DeviceWatchFrame.swift",
  "../SupacodeSettingsShared/Support/SupaLogger.swift",
]

let iOS = DeploymentTargets.iOS("26.0")

let project = Project(
  name: "KageMobile",
  packages: [
    .remote(url: "https://github.com/migueldeicaza/SwiftTerm.git", requirement: .exact("1.13.0")),
  ],
  settings: .settings(
    base: [
      "SWIFT_VERSION": "6.0",
      "SWIFT_STRICT_CONCURRENCY": "complete",
      "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
    ],
    defaultSettings: .recommended
  ),
  targets: [
    .target(
      name: "KageMobileKit",
      destinations: [.iPhone, .iPad],
      product: .framework,
      bundleId: "net.ninjaapps.kage.mobile.kit",
      deploymentTargets: iOS,
      sources: .sourceFilesList(globs: ["KageMobileKit/**"] + shared),
      dependencies: [
        .external(name: "NIOSSH"),
        .external(name: "NIOCore"),
        .external(name: "NIOPosix"),
        .package(product: "SwiftTerm"),
        .external(name: "ComposableArchitecture"),
      ]
    ),
    .target(
      name: "KageMobile",
      destinations: [.iPhone, .iPad],
      product: .app,
      bundleId: "net.ninjaapps.kage.mobile",
      deploymentTargets: iOS,
      infoPlist: .extendingDefault(with: [
        "UILaunchScreen": [:],
        "NSCameraUsageDescription": "Kage scans the pairing code a Mac shows.",
        "NSFaceIDUsageDescription": "Kage asks for Face ID before it opens and before you type into a session.",
      ]),
      sources: ["KageMobile/**"],
      dependencies: [.target(name: "KageMobileKit")]
    ),
    .target(
      name: "KageMobileTests",
      destinations: [.iPhone, .iPad],
      product: .unitTests,
      bundleId: "net.ninjaapps.kage.mobile.tests",
      deploymentTargets: iOS,
      sources: ["KageMobileTests/**"],
      dependencies: [.target(name: "KageMobile"), .target(name: "KageMobileKit")]
    ),
  ]
)
