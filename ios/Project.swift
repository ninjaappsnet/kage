import ProjectDescription

let shared: [SourceFileGlob] = [
  "../supacode/DeviceGate/DeviceGateRequest.swift",
  "../supacode/DeviceGate/DeviceGateWire.swift",
  "../supacode/DeviceGate/DeviceImageInbox.swift",
  "../supacode/DeviceGate/DeviceKey.swift",
  "../supacode/DeviceGate/DevicePairingWire.swift",
  "../supacode/DeviceGate/DeviceWatchFrame.swift",
  "../supacode/RemoteFileProtocol/RemoteFileWire.swift",
  "../SupacodeSettingsShared/Support/SupaLogger.swift",
  "../supacode/Clients/Forge/ForgeMergeQueueEntry.swift",
  "../supacode/Clients/Forge/ForgePullRequest.swift",
  "../supacode/Clients/Forge/ForgePullRequestCheckState.swift",
  "../supacode/Clients/Forge/ForgePullRequestStatusCheck.swift",
  "../supacode/Clients/Forge/PullRequestMergeReadiness.swift",
  "../supacode/Clients/Forge/PullRequestReviewDecision.swift",
  "../supacode/Clients/Forge/PullRequestState.swift",
]

let iOS = DeploymentTargets.iOS("26.0")

let project = Project(
  name: "KageMobile",
  settings: .settings(
    base: [
      "SWIFT_VERSION": "6.0",
      "SWIFT_STRICT_CONCURRENCY": "complete",
      "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
      "EXCLUDED_ARCHS[sdk=iphonesimulator*]": "x86_64",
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
        .xcframework(path: "../.build/ghostty-vt/ghostty-vt.xcframework"),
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
    .target(
      name: "KageMobileUITests",
      destinations: [.iPhone, .iPad],
      product: .uiTests,
      bundleId: "net.ninjaapps.kage.mobile.uitests",
      deploymentTargets: iOS,
      sources: ["KageMobileUITests/**"],
      dependencies: [.target(name: "KageMobile")]
    ),
  ],
  schemes: [
    .scheme(
      name: "KageMobile",
      shared: true,
      buildAction: .buildAction(targets: ["KageMobile"]),
      testAction: .targets(["KageMobileTests"]),
      runAction: .runAction(executable: "KageMobile")
    ),
    .scheme(
      name: "KageMobileUITests",
      shared: true,
      buildAction: .buildAction(targets: ["KageMobile", "KageMobileUITests"]),
      testAction: .targets(["KageMobileUITests"])
    )
  ]
)
