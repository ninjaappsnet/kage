import Testing

@testable import KageMobileKit

extension HostedNewsPhone {
  /// Opens the page of a project of Studio.
  func openPage(_ project: MacSnapshot.Project.ID = "/app") async throws {
    await goTo([.project(ProjectPlace(mac: phone.phone.studio.id, project: project))])
    try #require(await reader.finds { $0.hasPrefix("New Tab in ") } != nil, "no page: \(reader.labels)")
  }

  func leavePage() async throws {
    await goTo([])
    try #require(await reader.finds("Add Mac") != nil, "\(reader.labels)")
  }

  private func goTo(_ pages: [SessionListPage]) async {
    await phone.phone.send(.projects(.sessionList(.pagesChanged(pages))))
  }
}

extension AppWithMac {
  /// Opens the page of a project of the paired Mac.
  func openPage(_ project: MacSnapshot.Project.ID = "/app") async throws {
    send(.projects(.sessionList(.pagesChanged([.project(ProjectPlace(mac: paired.id, project: project))]))))
    let reader = AccessibilityClient(window)
    try #require(await reader.finds { $0.hasPrefix("New Tab in ") } != nil, "no page: \(reader.labels)")
  }

  func tap(_ label: String) async throws { try await tap { $0 == label } }

  func tap(where isWanted: (String) -> Bool) async throws {
    let reader = AccessibilityClient(window)
    let button = try #require(await reader.finds(where: isWanted), "not shown: \(reader.labels)")
    try #require(button.accessibilityActivate())
  }
}
