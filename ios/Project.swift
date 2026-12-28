import ProjectDescription

let shared: [SourceFileGlob] = [
  "../supacode/ClaudeSession/ClaudeChange.swift",
  "../supacode/ClaudeSession/ClaudeCommand.swift",
  "../supacode/ClaudeSession/ClaudePlan.swift",
  "../supacode/ClaudeSession/ClaudeQuestions.swift",
  "../supacode/ClaudeSession/ClaudeRequestWire.swift",
  "../supacode/ClaudeSession/DeviceSubagents.swift",
  "../supacode/DeviceGate/ClaudeConversation.swift",
  "../supacode/DeviceGate/ClaudeNamedPath.swift",
  "../supacode/DeviceGate/ClaudeTextPaths.swift",
  "../supacode/DeviceGate/DeviceChatWire.swift",
  "../supacode/DeviceGate/DeviceClaudeRequestsWire.swift",
  "../supacode/DeviceGate/DeviceClaudeStart.swift",
  "../supacode/DeviceGate/DeviceGateRequest.swift",
  "../supacode/DeviceGate/DeviceGateWire.swift",
  "../supacode/DeviceGate/DeviceImageInbox.swift",
  "../supacode/DeviceGate/DeviceKey.swift",
  "../supacode/DeviceGate/DeviceNamedFilesWire.swift",
  "../supacode/DeviceGate/DevicePairingWire.swift",
  "../supacode/DeviceGate/DevicePushWire.swift",
  "../supacode/DeviceGate/DevicePathInText.swift",
  "../supacode/DeviceGate/DeviceSayText.swift",
  "../supacode/DeviceGate/DeviceSayWire.swift",
  "../supacode/DeviceGate/DeviceVideoWire.swift",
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
let pushKeychainGroup = "$(AppIdentifierPrefix)net.ninjaapps.kage.mobile.push"

let project = Project(
  name: "KageMobile",
  settings: .settings(
    base: [
      "SWIFT_VERSION": "6.0",
      "SWIFT_STRICT_CONCURRENCY": "complete",
      "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
      "EXCLUDED_ARCHS[sdk=iphonesimulator*]": "x86_64",
      "ARCHS": "arm64",
      "MARKETING_VERSION": "1.0",
      "CURRENT_PROJECT_VERSION": "1",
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
      sources: .sourceFilesList(globs: ["KageMobileKit/**", "KagePush/**"] + shared),
      dependencies: [
        .external(name: "NIOSSH"),
        .external(name: "NIOCore"),
        .external(name: "NIOPosix"),
        .xcframework(path: "../.build/ghostty-vt/ghostty-vt.xcframework"),
        .external(name: "ComposableArchitecture"),
        .target(name: "MarkdownUI"),
      ],
      settings: .settings(base: ["OTHER_LDFLAGS": "$(inherited) -all_load"])
    ),
    .target(
      name: "MarkdownUI",
      destinations: [.iPhone, .iPad],
      product: .staticFramework,
      bundleId: "net.ninjaapps.kage.mobile.markdownui",
      deploymentTargets: iOS,
      infoPlist: .default,
      sources: ["../ThirdParty/swift-markdown-ui/Sources/MarkdownUI/**"],
      dependencies: [
        .external(name: "cmark-gfm"),
        .external(name: "cmark-gfm-extensions"),
        .external(name: "NetworkImage"),
      ],
      settings: .settings(
        base: [
          "GCC_WARN_INHIBIT_ALL_WARNINGS": "YES",
          "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "$(inherited) SWIFT_PACKAGE",
          // -O miscompiles MarkdownUI, see the same target in the root Project.swift.
          "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
          "SWIFT_STRICT_CONCURRENCY": "minimal",
          "SWIFT_SUPPRESS_WARNINGS": "YES",
          "SWIFT_VERSION": "5.0",
        ],
        defaultSettings: .essential
      )
    ),
    .target(
      name: "KageMobile",
      destinations: [.iPhone, .iPad],
      product: .app,
      bundleId: "net.ninjaapps.kage.mobile",
      deploymentTargets: iOS,
      infoPlist: .extendingDefault(with: [
        "CFBundleDisplayName": "Kage",
        "CFBundleShortVersionString": "$(MARKETING_VERSION)",
        "CFBundleVersion": "$(CURRENT_PROJECT_VERSION)",
        "UILaunchScreen": [:],
        "UIRequiredDeviceCapabilities": ["arm64"],
        "UISupportedInterfaceOrientations": [
          "UIInterfaceOrientationPortrait",
          "UIInterfaceOrientationLandscapeLeft",
          "UIInterfaceOrientationLandscapeRight",
        ],
        "UISupportedInterfaceOrientations~ipad": [
          "UIInterfaceOrientationPortrait",
          "UIInterfaceOrientationPortraitUpsideDown",
          "UIInterfaceOrientationLandscapeLeft",
          "UIInterfaceOrientationLandscapeRight",
        ],
        "NSLocalNetworkUsageDescription": "Kage connects to your Mac over your local network.",
        "NSCameraUsageDescription": "Kage scans the pairing code a Mac shows.",
        "NSFaceIDUsageDescription": "Kage asks for Face ID to open, and again to type after 5 minutes without use.",
        "ITSAppUsesNonExemptEncryption": false,
        "KagePushKeychainGroup": .string(pushKeychainGroup),
      ]),
      sources: ["KageMobile/**"],
      resources: ["KageMobile/PrivacyInfo.xcprivacy", "Assets.xcassets"],
      entitlements: .dictionary([
        "aps-environment": "development",
        "keychain-access-groups": ["$(AppIdentifierPrefix)net.ninjaapps.kage.mobile", .string(pushKeychainGroup)],
      ]),
      dependencies: [.target(name: "KageMobileKit"), .target(name: "KageNotifications")],
      settings: .settings(base: ["ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon"])
    ),
    .target(
      name: "KageNotifications",
      destinations: [.iPhone, .iPad],
      product: .appExtension,
      bundleId: "net.ninjaapps.kage.mobile.notifications",
      deploymentTargets: iOS,
      infoPlist: .extendingDefault(with: [
        "CFBundleDisplayName": "Kage",
        "CFBundleShortVersionString": "$(MARKETING_VERSION)",
        "CFBundleVersion": "$(CURRENT_PROJECT_VERSION)",
        "KagePushKeychainGroup": .string(pushKeychainGroup),
        "NSExtension": [
          "NSExtensionPointIdentifier": "com.apple.usernotifications.service",
          "NSExtensionPrincipalClass": "$(PRODUCT_MODULE_NAME).NotificationService",
        ],
      ]),
      sources: ["KageNotifications/**", "KagePush/**", "../supacode/DeviceGate/DevicePushWire.swift"],
      entitlements: .dictionary(["keychain-access-groups": [.string(pushKeychainGroup)]])
    ),
    .target(
      name: "KageMobileTests",
      destinations: [.iPhone, .iPad],
      product: .unitTests,
      bundleId: "net.ninjaapps.kage.mobile.tests",
      deploymentTargets: iOS,
      sources: [
        "KageMobileTests/**", "../supacode/DeviceGate/DeviceSilenceLimits.swift", "../supacodeTests/InputZmxHolds.swift",
        "../supacodeTests/OwnLog.swift", "../supacodeTests/OwnLogTests.swift",
        "../supacode/Features/RemoteKage/Models/HostSnapshot.swift",
        "../supacode/ClaudeSession/DeviceSubagents.swift",
      ],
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
    ),
  ]
)
