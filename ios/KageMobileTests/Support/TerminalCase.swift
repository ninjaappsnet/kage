import Foundation
import Testing

struct TerminalCase: CustomTestStringConvertible, Sendable {
  var name: String
  var writes: [String]

  init(_ name: String, _ writes: [String]) {
    self.name = name
    self.writes = writes
  }

  var testDescription: String { name }
  var pieces: [Data] { writes.map { Data($0.utf8) } }

  private static let esc = "\u{1B}"
  private static let csi = "\u{1B}["

  private static func lines(_ count: Int, _ mark: String = "line") -> String {
    (0..<count).map { "\(mark) \($0)\r\n" }.joined()
  }

  private static func colours(_ codes: [Int]) -> String {
    codes.map { "\(csi)\($0)m c\($0) " }.joined() + "\(csi)0m\r\n"
  }

  static let all = text + drawing + screens + characters + controls

  private static let text = [
    TerminalCase(
      "colours",
      [
        colours(Array(30..<38) + Array(90..<98)),
        colours(Array(40..<48) + Array(100..<108)),
        (0..<256).map { "\(csi)38;5;\($0)m\($0 % 10)" }.joined() + "\(csi)0m\r\n",
        stride(from: 0, to: 250, by: 5).map { "\(csi)48;2;\($0);\(255 - $0);128mT" }.joined() + "\(csi)0m\r\n",
        "\(csi)38:2::10:20:30mcolon\(csi)0m \(csi)1mbold\(csi)22m \(csi)2mdim\(csi)22m \(csi)3mitalic\(csi)23m ",
        "\(csi)7minverse\(csi)27m \(csi)4munder\(csi)24m \(csi)4:3mcurly\(csi)4:0m \(csi)9mstrike\(csi)29m end",
      ]),
    TerminalCase("erased with a colour", ["\(csi)44m\(csi)2J\(csi)3;3Hblue\(csi)48;2;9;8;7m\(csi)K\(csi)0m\r\nplain"]),
    TerminalCase(
      "wrap",
      [
        String(repeating: "w", count: 80), "x\r\n", String(repeating: "y", count: 200) + "\r\n",
        String(repeating: "z", count: 80) + "\r\nnext\r\n", String(repeating: "q", count: 80) + "\(csi)Dback\r\n",
        "\(csi)?7l" + String(repeating: "n", count: 100) + "END\(csi)?7h\r\n", String(repeating: "v", count: 80),
      ]),
    TerminalCase("history", [lines(60), "tail"]),
    TerminalCase("history, then a cleared screen", [lines(60), "\(csi)2J\(csi)H", "prompt $ "]),
    TerminalCase("history, then a part cleared", [lines(60), "\(csi)10;1H\(csi)J", "cut here"]),
    TerminalCase("cleared history", [lines(60), "\(csi)3J\(csi)2J\(csi)H", "clean"]),
  ]

  private static let drawing = [
    TerminalCase(
      "cursor moves",
      [
        "\(csi)2J\(csi)H", "\(csi)10;20Hhere\(csi)3Aup\(csi)2Bdown\(csi)5Cright\(csi)40Dleft",
        "\(csi)12;1Habc\(csi)Gz\(csi)5Gq\(csi)3dV\(csi)2Enext",
        "\(csi)Fprev\(esc)7\(csi)20;1Hfar\(esc)8back\(csi)s\(csi)22;3Hlow\(csi)uagain",
        "\(csi)15;5Habcdef\(csi)3D\(csi)K", "\(csi)1K\(csi)16;1Hxyz\u{8}\u{8}Q",
        "\(csi)18;1Herase me\(csi)18;3H\(csi)4X",
        "\(csi)5;5H\(esc)Mri\(esc)Dind\(esc)Enel", "\(csi)6 q\(csi)3;4H",
      ]),
    TerminalCase(
      "box drawing",
      [
        "\u{256D}" + String(repeating: "\u{2500}", count: 78) + "\u{256E}\r\n",
        "\u{2502}" + String(repeating: " ", count: 78) + "\u{2502}\r\n",
        "\u{2570}" + String(repeating: "\u{2500}", count: 78) + "\u{256F}\r\n",
        "\(esc)(0lqqqk\r\nx   x\r\nmqqqj\(esc)(B\r\n",
        "\u{2590}\u{259B}\u{2588}\u{2588}\u{2588}\u{259C}\u{258C} \r\n",
        "\u{23FA} \u{23BF} \u{276F} \u{273B} \u{2733} \u{00B7}\r\n", "\(esc))0\u{E}lqk\u{F} plain\r\n",
      ]),
    TerminalCase(
      "synchronized updates",
      [
        "before\r\n", "\(csi)?2026h\(csi)2J\(csi)Hframe one\r\nsecond\(csi)?2026l",
        "\(csi)?2026h\(csi)Hframe two\(csi)K\r\n\(csi)Jdone\(csi)?2026l", "\(csi)?2026h\(csi)5;1Hopen frame",
        "\(csi)6;1Hstill open", "\(csi)?2026l\r\nfinished",
      ]),
    TerminalCase(
      "scrolling regions",
      [
        lines(20), "\(csi)5;15r", "\(csi)15;1H\nafter scroll", "\(csi)5;1H\(esc)Mreverse",
        "\(csi)10;1H\(csi)2Linserted", "\(csi)7;1H\(csi)3M", "\(csi)2S", "\(csi)1T",
        "\(csi)r\(csi)24;1Hbottom\r\nscrolled",
      ]),
    TerminalCase(
      "left and right margins",
      [
        "\(csi)?69h\(csi)10;40s\(csi)3;10H", "words that wrap inside the left and right margins only\r\n", "\(csi)1S",
        "\(csi)s\(csi)?69l",
      ]),
    TerminalCase(
      "inserted and deleted",
      [
        lines(10), "\(csi)4;1H\(csi)2L", "\(csi)8;1H\(csi)M", "\(csi)1;3H\(csi)3@", "\(csi)2;1H\(csi)2P",
        "\(csi)4h\(csi)3;1Hins\(csi)4l", "\(csi)10;1Habc\(csi)3b",
      ]),
  ]

  private static let screens = [
    TerminalCase(
      "alternate screen",
      [
        lines(5, "shell"), "\(csi)?1049h\(csi)2J\(csi)Hfull screen", "\r\n\(csi)31mred\(csi)0m", "\(csi)?1049l",
        "shell again\r\n", "\(csi)?1049h", "second", "\(csi)?1049l", "end",
      ]),
    TerminalCase(
      "older alternate screens",
      ["shell\r\n", "\(csi)?1047hinside", "\(csi)?1047l", "out", "\(csi)?47halt", "\(csi)?47l", "end"]),
  ]

  private static let characters = [
    TerminalCase(
      "wide",
      [
        "\u{4F60}\u{597D}\u{4E16}\u{754C}|\r\n", "\u{C548}\u{B155}|\u{FF21}\u{FF22}|\r\n",
        String(repeating: "a", count: 79) + "\u{754C}|\r\n", "\u{65E5}\u{672C}\u{8A9E}\(csi)3GX\r\n",
        "\u{65E5}\u{672C}\u{8A9E}\(csi)4GX\r\n", "\u{65E5}\u{672C}\(csi)2G\(csi)P\r\n",
        "\u{65E5}\u{672C}\(csi)3G\(csi)1@\r\n",
      ]),
    TerminalCase("emoji", ["\u{1F600}|\r\n", "\u{2705}|\u{26A1}|\u{2B50}|\r\n"]),
    TerminalCase("emoji joined", ["\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}|\r\n"]),
    TerminalCase("emoji skin tone and flag", ["\u{1F44D}\u{1F3FD}|\r\n", "\u{1F1F9}\u{1F1F7}|\r\n"]),
    TerminalCase(
      "emoji variants", ["\u{26A0}\u{FE0F}|\r\n", "\u{2764}\u{FE0F}|1\u{FE0F}\u{20E3}|\u{26A1}\u{FE0E}|\r\n"]),
    TerminalCase(
      "emoji as clusters",
      [
        "\(csi)?2027h", "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}|\r\n",
        "\u{1F44D}\u{1F3FD}|\u{1F1F9}\u{1F1F7}|\r\n",
        "\u{26A0}\u{FE0F}|1\u{FE0F}\u{20E3}|\u{26A1}\u{FE0E}|\r\n",
      ]),
    TerminalCase("combining", ["e\u{301}|\r\n", "n\u{303}o\u{308}|\r\n", "a\u{301}\u{323}\u{302}|\r\n"]),
    TerminalCase(
      "scripts", ["\u{E01}\u{E33}|\r\n", "\u{915}\u{94D}\u{937}|\r\n", "\u{627}\u{644}\u{639}|\r\n"]),
  ]

  private static let controls = [
    TerminalCase(
      "tab stops",
      [
        "a\tb\tc\r\n", "\(csi)3g\(csi)5G\(esc)H\(csi)1G\tfive\r\n", "\(csi)20G\(esc)H\r\tx\ty\r\n", "x\ty\r\n",
        "\(csi)30G\(csi)Zback",
      ]),
    TerminalCase("origin mode", [lines(6), "\(csi)3;5r\(csi)?6h", "\(csi)1;1Horigin", "\(csi)?6l\(csi)r\(csi)Htop"]),
    TerminalCase(
      "links and titles",
      [
        "\(esc)]8;;https://example.com\(esc)\\link\(esc)]8;;\(esc)\\ text\r\n",
        "\(esc)]0;title\u{7}\(esc)]7;file:///tmp\(esc)\\after",
      ]),
    queries,
    TerminalCase("reset", ["\(csi)31m\(csi)5;10rtext", "\(esc)c", "after reset"]),
    TerminalCase("soft reset", ["\(csi)31m\(csi)5;10r", "\(csi)!p", "after"]),
    TerminalCase("screen test pattern", ["\(esc)#8", "\(csi)5;5H\(csi)J"]),
  ]

  static let queries = TerminalCase(
    "queries",
    [
      "\(csi)c\(csi)>c\(csi)6n\(csi)5n\(csi)?2026$p\(esc)]10;?\u{7}\(esc)]11;?\u{7}\(csi)?u\(csi)>0q\(csi)18t\(csi)14t",
      "visible", "\(esc)P$qm\(esc)\\", "\(esc)]52;c;?\u{7}\u{5}",
    ])
}
