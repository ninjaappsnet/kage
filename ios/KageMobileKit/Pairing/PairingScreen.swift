import Foundation

struct PairingScreen: Equatable {
  enum Content: Equatable {
    case scanner
    case asking(String)
    case code(PairingCodeContent)
    case projects(MacProjectsContent)
    case problem(title: String, message: String)
  }

  var title: String
  var content: Content

  init(_ step: PairingFeature.State.Step) {
    switch step {
    case .scanning:
      title = Self.pairingTitle
      content = .scanner
    case .sendingRequest:
      title = Self.pairingTitle
      content = .asking("Asking your Mac…")
    case .showingCode(let code):
      title = Self.pairingTitle
      content = .code(PairingCodeContent(code: code))
    case .paired(let snapshot):
      title = snapshot.machineName
      content = .projects(MacProjectsContent(snapshot))
    case .failed(let message):
      title = Self.pairingTitle
      content = .problem(title: "Couldn't Pair", message: message)
    }
  }

  private static let pairingTitle = "Pair with a Mac"
}

struct PairingCodeContent: Equatable {
  var prompt = "Type this code on your Mac:"
  var digits: String
  var spokenDigits: String
  var waiting = "Waiting for your Mac…"

  init(code: String) {
    digits = code.count == 6 ? "\(code.prefix(3)) \(code.suffix(3))" : code
    spokenDigits = code.map(String.init).joined(separator: " ")
  }
}

struct MacProjectsContent: Equatable {
  struct Row: Equatable, Identifiable {
    var id: String
    var name: String
    var branches: String
  }

  enum List: Equatable {
    case empty(String)
    case rows([Row])
  }

  var heading = "Projects"
  var list: List

  init(_ snapshot: MacSnapshot) {
    let rows = snapshot.repositories.map { project in
      Row(
        id: project.id, name: project.name,
        branches: project.worktrees.map { $0.branch ?? $0.name }.joined(separator: " · "))
    }
    list = rows.isEmpty ? .empty("No projects on this Mac yet.") : .rows(rows)
  }
}
