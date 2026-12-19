import Foundation

/// What Claude asks of the reader, read from the input of the step that asks it.
enum ChatAsk: Equatable {
  struct Question: Equatable, Decodable {
    struct Option: Equatable, Decodable {
      var label: String
      var description: String?
    }

    var question: String
    var options: [Option]?
  }

  case questions([Question])
  case plan(String)

  private struct Input: Decodable {
    var questions: [Question]?
    var plan: String?
  }

  init?(tool: String, input: String) {
    guard let input = try? JSONDecoder().decode(Input.self, from: Data(input.utf8)) else { return nil }
    switch tool {
    case "AskUserQuestion":
      guard let questions = input.questions, !questions.isEmpty else { return nil }
      self = .questions(questions)
    case "ExitPlanMode":
      guard let plan = input.plan, !plan.isEmpty else { return nil }
      self = .plan(plan)
    default: return nil
    }
  }
}
