import ProjectDescription

let ghosttyXCFrameworkPath: Path = ".build/ghostty/GhosttyKit.xcframework"
let ghosttyResourcesPath: Path = ".build/ghostty/share/ghostty"
let ghosttyTerminfoPath: Path = ".build/ghostty/share/terminfo"
let ghosttyBuildScriptPath: Path = "scripts/build-ghostty.sh"
let verifyGitWtScriptPath: Path = "scripts/verify-git-wt.sh"
let zmxBuildScriptPath: Path = "scripts/build-zmx.sh"
let zmxBinaryPath: Path = ".build/zmx/bin/zmx"
let embedGhosttyResourcesScriptPath: Path = "scripts/embed-ghostty-resources.sh"
let embedRuntimeAssetsScriptPath: Path = "scripts/embed-runtime-assets.sh"

func shellScript(_ path: Path) -> String {
  "\"${SRCROOT}/\(path.pathString)\""
}

let ghosttyFingerprintInputScript = """
"./\(ghosttyBuildScriptPath.pathString)" --print-fingerprint
"""

let appResources: ResourceFileElements = [
  "supacode/Assets.xcassets",
  "supacode/notification.wav",
  .folderReference(path: "Resources/ClaudeAnswers"),
]

let appBuildableFolders: [BuildableFolder] = [
  "supacode/App",
  "supacode/Clients",
  "supacode/Commands",
  "supacode/Domain",
  "supacode/Features",
  "supacode/Infrastructure",
  "supacode/Support",
  "supacode/RemoteFileProtocol",
  "supacode/DeviceGate",
  "supacode/ClaudeSession",
]

let appDependencies: [TargetDependency] = [
  .target(name: "SupacodeSettingsShared"),
  .target(name: "SupacodeSettingsFeature"),
  .target(name: "GhosttyKit"),
  .target(name: "supacode-cli"),
  .external(name: "ComposableArchitecture"),
  .external(name: "CustomDump"),
  .external(name: "Dependencies"),
  .external(name: "Highlightr"),
  .external(name: "IdentifiedCollections"),
  .external(name: "Kingfisher"),
  .target(name: "MarkdownUI"),
  .external(name: "OrderedCollections"),
  .external(name: "Sharing"),
  .external(name: "Sparkle"),
]

let testDependencies: [TargetDependency] = [
  .target(name: "GhosttyKit"),
  .target(name: "SupacodeSettingsShared"),
  .target(name: "SupacodeSettingsFeature"),
  .target(name: "supacode"),
  .external(name: "Clocks"),
  .external(name: "ComposableArchitecture"),
  .external(name: "ConcurrencyExtras"),
  .external(name: "CustomDump"),
  .external(name: "Dependencies"),
  .external(name: "DependenciesTestSupport"),
  .external(name: "IdentifiedCollections"),
  .external(name: "OrderedCollections"),
  .external(name: "PostHog"),
  .external(name: "Sharing"),
  .target(name: "MarkdownUI"),
  .external(name: "Kingfisher"),
]

// Tests are split into three host-app bundles so xcodebuild can run them in
// separate processes: most tests are MainActor-bound, so one bundle caps the
// whole suite at a single main thread.
let sharedTestSupportSources: [Path] = [
  "supacodeTests/AgentPresence+TestHelpers.swift",
  "supacodeTests/BrandedIDTestSupport.swift",
  "supacodeTests/LoginShellTestSupport.swift",
  "supacodeTests/ProcessTestSupport.swift",
  "supacodeTests/RemoteRepoTestSupport.swift",
  "supacodeTests/RepositoriesSidebarTestHelpers.swift",
  "supacodeTests/RepositoryLocalSettingsTestStorage.swift",
  "supacodeTests/RepositoriesStateTestHelpers.swift",
  "supacodeTests/SettingsTestStorage.swift",
  "supacodeTests/ShellInvocationTestSupport.swift",
  "supacodeTests/SidebarConsistency.swift",
  "supacodeTests/TabContentTestSupport.swift",
  "supacodeTests/WorktreeTestSupport.swift",
  "supacodeTests/WritableKeyPath+Sendable.swift",
]

// Real git / shell subprocess suites.
let gitTestSources: [Path] = [
  "supacodeTests/AgentHook*.swift",
  "supacodeTests/Git*.swift",
  "supacodeTests/RemoteSSHCommandTests.swift",
  "supacodeTests/ShellClient*.swift",
  "supacodeTests/SocketLivenessCLITests.swift",
  "supacodeTests/WorktreeEnvironmentTests.swift",
  "supacodeTests/WorktreeStatusCLITests.swift",
]

// AppFeature and RepositoriesFeature suites, the two biggest TestStore
// families; without their own bundle the main bundle is the wall-clock pole.
let featureTestSources: [Path] = [
  "supacodeTests/AppFeature*.swift",
  "supacodeTests/RepositoriesFeature*.swift",
]

// Ghostty runtime, terminal manager, and zmx suites.
let terminalTestSources: [Path] = [
  "supacodeTests/Ghostty*.swift",
  "supacodeTests/LayoutFeature*.swift",
  "supacodeTests/Layouts*.swift",
  "supacodeTests/SplitTree*.swift",
  "supacodeTests/WorktreeTerminalManager*.swift",
  "supacodeTests/Zmx*.swift",
]

func testBundle(name: String, sources: [SourceFileGlob]) -> Target {
  .target(
    name: name,
    destinations: .macOS,
    product: .unitTests,
    bundleId: "net.ninjaapps.kage.\(name)",
    deploymentTargets: .macOS("26.1"),
    infoPlist: .default,
    sources: SourceFilesList.sourceFilesList(globs: sources),
    dependencies: testDependencies,
    settings: .settings(
      base: [
        "BUNDLE_LOADER": "$(TEST_HOST)",
        "TEST_HOST": "$(BUILT_PRODUCTS_DIR)/Kage.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/Kage",
      ],
      defaultSettings: .essential
    )
  )
}

let embedGhosttyResourcesInputPaths: [FileListGlob] = [
  "$(SRCROOT)/\(ghosttyResourcesPath.pathString)",
  "$(SRCROOT)/\(ghosttyTerminfoPath.pathString)",
]

let embedGhosttyResourcesOutputPaths: [Path] = [
  "$(TARGET_BUILD_DIR)/$(UNLOCALIZED_RESOURCES_FOLDER_PATH)/ghostty",
  "$(TARGET_BUILD_DIR)/$(UNLOCALIZED_RESOURCES_FOLDER_PATH)/terminfo",
]

let embedRuntimeAssetsInputPaths: [FileListGlob] = [
  "$(SRCROOT)/Resources/git-wt/wt",
  "$(SRCROOT)/\(zmxBinaryPath.pathString)",
  "$(SRCROOT)/supacode/Resources/Themes/Supacode Light",
  "$(SRCROOT)/supacode/Resources/Themes/Supacode Dark",
  "$(BUILT_PRODUCTS_DIR)/supacode",
  "$(UNINSTALLED_PRODUCTS_DIR)/$(PLATFORM_NAME)/supacode",
]

let embedRuntimeAssetsOutputPaths: [Path] = [
  "$(TARGET_BUILD_DIR)/$(UNLOCALIZED_RESOURCES_FOLDER_PATH)/git-wt/wt",
  "$(TARGET_BUILD_DIR)/$(UNLOCALIZED_RESOURCES_FOLDER_PATH)/zmx/zmx",
  "$(TARGET_BUILD_DIR)/$(UNLOCALIZED_RESOURCES_FOLDER_PATH)/Supacode Light",
  "$(TARGET_BUILD_DIR)/$(UNLOCALIZED_RESOURCES_FOLDER_PATH)/Supacode Dark",
  "$(TARGET_BUILD_DIR)/$(UNLOCALIZED_RESOURCES_FOLDER_PATH)/bin/supacode",
  "$(TARGET_BUILD_DIR)/$(UNLOCALIZED_RESOURCES_FOLDER_PATH)/bin/kage",
]

let project = Project(
  name: "supacode",
  settings: .settings(
    base: [
      "CLANG_ENABLE_MODULES": "YES",
      "CODE_SIGN_STYLE": "Automatic",
      "DEVELOPMENT_TEAM": "745BCAQCQ4",
      "ENABLE_USER_SCRIPT_SANDBOXING": "NO",
      "SWIFT_APPROACHABLE_CONCURRENCY": "YES",
      "SWIFT_DEFAULT_ACTOR_ISOLATION": "MainActor",
      "SWIFT_UPCOMING_FEATURE_MEMBER_IMPORT_VISIBILITY": "YES",
      "SWIFT_VERSION": "6.0",
    ],
    configurations: [
      .debug(name: .debug, xcconfig: "Configurations/Project.xcconfig"),
      .release(name: .release, xcconfig: "Configurations/Project.xcconfig"),
    ],
    defaultSettings: .essential
  ),
  targets: [
    .target(
      name: "supacode-cli",
      destinations: .macOS,
      product: .commandLineTool,
      bundleId: "net.ninjaapps.kage.cli",
      deploymentTargets: .macOS("26.0"),
      infoPlist: .default,
      buildableFolders: [
        "supacode-cli",
        "supacode/RemoteFileProtocol",
        "supacode/DeviceGate",
        "supacode/ClaudeSession",
      ],
      dependencies: [
        .external(name: "ArgumentParser"),
      ],
      settings: .settings(
        base: [
          "CODE_SIGNING_ALLOWED": "NO",
          "ENABLE_HARDENED_RUNTIME": "YES",
          "PRODUCT_MODULE_NAME": "supacode_cli",
          "PRODUCT_NAME": "supacode",
          "SKIP_INSTALL": "YES",
          "SWIFT_DEFAULT_ACTOR_ISOLATION": "MainActor",
        ],
        defaultSettings: .essential
      )
    ),
    .foreignBuild(
      name: "GhosttyKit",
      destinations: .macOS,
      script: """
        "${SRCROOT}/\(ghosttyBuildScriptPath.pathString)"
        """,
      inputs: [
        .file("mise.toml"),
        .file(ghosttyBuildScriptPath),
        .script(ghosttyFingerprintInputScript),
      ],
      output: .xcframework(path: ghosttyXCFrameworkPath, linking: .static)
    ),
    // Vendored swift-markdown-ui 2.4.1 with Kage's patches (see
    // ThirdParty/swift-markdown-ui/KAGE-PATCHES.md). Built here rather than as a
    // local package: a `.package(path:)` in Tuist/Package.swift made SwifterPM fail
    // most fresh `tuist install` runs ("Could not find Package.swift").
    // The settings reproduce the package build: Swift 5 mode, no MainActor default
    // isolation or other project-wide Swift 6 settings, warnings suppressed.
    .target(
      name: "MarkdownUI",
      destinations: .macOS,
      product: .staticFramework,
      bundleId: "net.ninjaapps.kage.markdownui",
      deploymentTargets: .macOS("12.0"),
      infoPlist: .default,
      buildableFolders: [
        "ThirdParty/swift-markdown-ui/Sources/MarkdownUI",
      ],
      dependencies: [
        .external(name: "cmark-gfm"),
        .external(name: "cmark-gfm-extensions"),
        .external(name: "NetworkImage"),
      ],
      settings: .settings(
        base: [
          "GCC_WARN_INHIBIT_ALL_WARNINGS": "YES",
          "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "$(inherited) SWIFT_PACKAGE",
          "SWIFT_APPROACHABLE_CONCURRENCY": "NO",
          "SWIFT_DEFAULT_ACTOR_ISOLATION": "nonisolated",
          // Optimizing MarkdownUI miscompiles the associated-type witness for its
          // `Markdown: View` conformance: at -O the runtime reads a corrupt mangled
          // name for `Body` and aborts the first time a Markdown view's body is
          // built — "failed to demangle witness for associated type 'Body' ...
          // subject type q_ does not conform to protocol View". Release-only, so it
          // never shows up in a Debug build or in tests; it crashed every .md file
          // in the viewer. -Onone costs nothing measurable (markdown rendering is
          // not hot) and leaves the app itself optimized. Revisit on a MarkdownUI or
          // Xcode bump. MarkdownRenderSmokeCheck proves it on the Release build.
          "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
          "SWIFT_SUPPRESS_WARNINGS": "YES",
          "SWIFT_UPCOMING_FEATURE_MEMBER_IMPORT_VISIBILITY": "NO",
          "SWIFT_VERSION": "5.0",
        ],
        debug: ["SWIFT_COMPILATION_MODE": "singlefile"],
        release: ["SWIFT_COMPILATION_MODE": "wholemodule"],
        defaultSettings: .essential
      )
    ),
    .target(
      name: "SupacodeSettingsShared",
      destinations: .macOS,
      product: .staticFramework,
      bundleId: "net.ninjaapps.kage.settings-shared",
      deploymentTargets: .macOS("26.0"),
      infoPlist: .default,
      resources: [
        .folderReference(path: "Resources/Skills"),
      ],
      buildableFolders: [
        "SupacodeSettingsShared",
      ],
      dependencies: [
        .external(name: "ComposableArchitecture"),
        .external(name: "Dependencies"),
        .external(name: "Sharing"),
      ],
      settings: .settings(
        base: [
          "SWIFT_DEFAULT_ACTOR_ISOLATION": "MainActor",
        ],
        defaultSettings: .essential
      )
    ),
    .target(
      name: "SupacodeSettingsFeature",
      destinations: .macOS,
      product: .staticFramework,
      bundleId: "net.ninjaapps.kage.settings-feature",
      deploymentTargets: .macOS("26.0"),
      infoPlist: .default,
      buildableFolders: [
        "SupacodeSettingsFeature",
      ],
      dependencies: [
        .target(name: "SupacodeSettingsShared"),
        .external(name: "ComposableArchitecture"),
        .external(name: "Dependencies"),
        .external(name: "Sharing"),
      ],
      settings: .settings(
        base: [
          "SWIFT_DEFAULT_ACTOR_ISOLATION": "MainActor",
        ],
        defaultSettings: .essential
      )
    ),
    .target(
      name: "supacode",
      destinations: .macOS,
      product: .app,
      bundleId: "net.ninjaapps.kage",
      deploymentTargets: .macOS("26.0"),
      infoPlist: .file(path: "supacode/Info.plist"),
      resources: appResources,
      buildableFolders: appBuildableFolders,
      scripts: [
        .pre(
          script: shellScript(verifyGitWtScriptPath),
          name: "Verify git-wt",
          basedOnDependencyAnalysis: false
        ),
        .pre(
          script: shellScript(zmxBuildScriptPath),
          name: "Build zmx",
          basedOnDependencyAnalysis: false
        ),
        .post(
          script: shellScript(embedGhosttyResourcesScriptPath),
          name: "Embed Ghostty Resources",
          inputPaths: embedGhosttyResourcesInputPaths,
          outputPaths: embedGhosttyResourcesOutputPaths,
          basedOnDependencyAnalysis: false
        ),
        .post(
          script: shellScript(embedRuntimeAssetsScriptPath),
          name: "Embed Runtime Assets",
          inputPaths: embedRuntimeAssetsInputPaths,
          outputPaths: embedRuntimeAssetsOutputPaths,
          basedOnDependencyAnalysis: false
        ),
      ],
      dependencies: appDependencies,
      settings: .settings(
        base: [
          "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
          "PRODUCT_NAME": "Kage",
          "PRODUCT_MODULE_NAME": "supacode",
          "ENABLE_HARDENED_RUNTIME": "YES",
          "LD_RUNPATH_SEARCH_PATHS": "$(inherited) @executable_path/../Frameworks",
          "OTHER_LDFLAGS": "$(inherited) -lc++",
        ],
        debug: [
          "CODE_SIGN_ENTITLEMENTS": "supacode/supacodeDebug.entitlements",
          // Own identity for Debug builds: an ad-hoc build under the release id
          // takes over the installed Kage's privacy grants (DebugBundleIdentifierTests).
          "PRODUCT_BUNDLE_IDENTIFIER": "net.ninjaapps.kage.debug",
        ],
        release: [
          "CODE_SIGN_ENTITLEMENTS": "supacode/supacode.entitlements",
        ],
        defaultSettings: .essential
      )
    ),
    testBundle(
      name: "supacodeTests",
      sources: [
        SourceFileGlob.glob(
          "supacodeTests/**",
          excluding: featureTestSources + gitTestSources + terminalTestSources
        ),
      ]
    ),
    testBundle(
      name: "supacodeFeatureTests",
      sources: (featureTestSources + sharedTestSupportSources).map { SourceFileGlob.glob($0) }
    ),
    testBundle(
      name: "supacodeGitTests",
      sources: (gitTestSources + sharedTestSupportSources).map { SourceFileGlob.glob($0) }
    ),
    testBundle(
      name: "supacodeTerminalTests",
      sources: (terminalTestSources + sharedTestSupportSources).map { SourceFileGlob.glob($0) }
    ),
  ],
  schemes: [
    // Explicit all-bundles test scheme: the autogenerated `supacode` scheme
    // only tests supacodeTests, and custom workspace schemes do not generate.
    .scheme(
      name: "supacode-tests",
      buildAction: .buildAction(targets: ["supacode"]),
      testAction: .targets(
        [
          .testableTarget(target: "supacodeTests", parallelization: .enabled),
          .testableTarget(target: "supacodeFeatureTests", parallelization: .enabled),
          .testableTarget(target: "supacodeGitTests", parallelization: .enabled),
          .testableTarget(target: "supacodeTerminalTests", parallelization: .enabled),
        ],
        configuration: .debug
      )
    ),
  ],
  additionalFiles: [
    "Configurations/**",
  ],
  resourceSynthesizers: []
)
