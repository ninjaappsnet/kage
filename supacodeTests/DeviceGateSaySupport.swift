import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

/// Takes keys and pastes as Claude Code 2.1.353 did (measured on 2026-12-19). An event happens when the piece with its
/// number has been written and before Claude has read it, 0 is the start.
@MainActor
struct TalkingClaude {
  enum Event: String {
    case waits
    case reportsThenWaits
    case saysBlockedThenWaits
    case ends
    case suspends
    case clears
    case readsNoMore
    case reportsToolsWithoutPause
    case reportsToolsTwiceASecond
  }

  let host: DeviceGateHost
  let folder: URL
  let pid: pid_t

  static func start(
    in host: DeviceGateHost, draft: String = "", setAside: String = "", status: String = "idle",
    at events: [Int: Event] = [:],
    secondsBetweenReads: Double = 0, isListed: Bool = true
  ) async throws -> TalkingClaude {
    let folder = host.root.appending(path: "claude-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let sessions = host.paths.home.appending(path: ".claude/sessions")
    try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
    let program = try await host.program(copying: "/usr/bin/perl5.34")
    try Data(script.utf8).write(to: folder.appending(path: "claude.pl"))
    let told =
      ["draft=" + hexadecimal(draft), "aside=" + hexadecimal(setAside), "status=" + status]
      + ["pause=\(secondsBetweenReads)"] + events.map { "at=\($0.key):\($0.value.rawValue)" }
    let path = folder.path(percentEncoded: false)
    let surface = DeviceGateHost.session.dropFirst("supa-".count).uppercased()
    let words =
      [program.path(percentEncoded: false), path + "claude.pl", path, FakeClaude.first, FakeClaude.second] + told
    let line = "SUPACODE_SURFACE_ID=\(surface) " + words.map { "'\($0)'" }.joined(separator: " ")
    try Data(line.utf8).write(to: folder.appending(path: "line"))
    try await host.startSession(running: ".", path + "line")
    var pid: pid_t?
    let isReady = try await host.eventually {
      pid = (try? String(contentsOf: folder.appending(path: "pid"), encoding: .utf8)).flatMap { pid_t($0) }
      return pid != nil
    }
    try #require(isReady)
    let claude = TalkingClaude(host: host, folder: folder, pid: try #require(pid))
    host.sessionProcesses.withValue { $0 += [ProcessIdentity.of(claude.pid)].compactMap { $0 } }
    if isListed { host.lists(claude.pid) }
    return claude
  }

  private static func hexadecimal(_ text: String) -> String {
    text.utf8.map { String(format: "%02x", $0) }.joined()
  }

  var messages: [String] { kept("messages") }
  func forgetMessages() { try? Data().write(to: folder.appending(path: "messages")) }
  var commands: [String] { kept("commands") }
  var answers: [String] { kept("answers") }
  var draft: String { kept("draft").last ?? "" }
  var typed: String { kept("reads").joined() }

  private func kept(_ name: String) -> [String] {
    let text = (try? String(contentsOf: folder.appending(path: name), encoding: .utf8)) ?? ""
    return text.split(separator: "\n", omittingEmptySubsequences: false).dropLast().map { line in
      let bytes = stride(from: 0, to: line.utf8.count, by: 2).compactMap { offset in
        UInt8(line.dropFirst(offset).prefix(2), radix: 16)
      }
      return String(bytes: bytes, encoding: .utf8) ?? "not text"
    }
  }

  private static let script = #"""
    use strict; use warnings; use Time::HiRes qw(sleep time ualarm); use Encode;
    $| = 1;
    my ($folder, $session, $other, @told) = @ARGV;
    my ($box, $bang, $stash, $pieces, $paste, $status, $pause, %at) = ('', 0, undef, 0, undef, 'idle', 0);
    my ($images, $closed) = (0, 0);
    for (@told) {
      my ($name, $value) = split /=/, $_, 2;
      $box = pack 'H*', $value if $name eq 'draft';
      $stash = [$value =~ s/^21// ? 1 : 0, pack 'H*', $value] if $name eq 'aside' and $value;
      $status = $value if $name eq 'status';
      $pause = $value if $name eq 'pause';
      if ($name eq 'at') { my ($piece, $event) = split /:/, $value; $at{$piece} = $event }
    }
    $bang = 1 if $box =~ s/^!//;

    sub keep {
      my ($name, $text) = @_;
      open my $file, '>>', "$folder/$name" or die; print $file unpack('H*', $text), "\n";
    }
    sub say_state {
      my $path = "$ENV{HOME}/.claude/sessions/$$.json";
      if ($status eq 'none') { unlink $path; return }
      open my $file, '>', "$path.new" or die;
      printf $file '{"pid":%d,"sessionId":"%s","startedAt":%d,"status":"%s"}', $$, $session, time * 1000, $status;
      close $file; rename "$path.new", $path;
    }
    sub report { print "\e]3008;start=claude;event=busy;pid=$$\e\\" }
    sub report_every {
      my $time = shift; report(); return if fork;
      while (getppid != 1) { report(); sleep $time }
      exit 0;
    }
    sub say_blocked { print "\e]7501;state=blocked:app=claude-code:kind=question:msg=aGVsbG8=\a" }
    sub wait_now { $status = 'waiting'; say_state() }
    $SIG{ALRM} = \&wait_now;

    my %events = (
      waits => \&wait_now,
      reportsThenWaits => sub { report(); ualarm(60_000) },
      saysBlockedThenWaits => sub { say_blocked(); ualarm(60_000) },
      reportsToolsWithoutPause => sub { report_every(0.1) },
      reportsToolsTwiceASecond => sub { report_every(0.5) },
      ends => sub { exit 0 },
      suspends => sub { kill 'STOP', $$ },
      clears => sub { $session = $other; say_state() },
      readsNoMore => sub { sleep 60 while 1 },
    );
    sub happens { my $event = delete $at{shift()}; $events{$event}->() if $event }

    sub is_image {
      my $path = shift; $path =~ s/^["'\s]+|["'\s]+$//g;
      return 0 if $path !~ m{^/.*\.(png|jpe?g|gif)$}i;
      open my $file, '<', $path or return 0; read $file, my $start, 4; return $start eq "\x89PNG";
    }
    sub with_images_read {
      my ($names, @lines) = ('');
      for my $line (split /\n/, shift, -1) {
        my @paths = grep { /\S/ } split m{ (?=/)}, $line;
        if (@paths and !grep { !is_image($_) } @paths) { $names .= '[Image #' . ++$images . '] ' for @paths }
        else { push @lines, $line }
      }
      return $names . join "\n", @lines;
    }
    sub suggests_a_file { return $box =~ m{(?:^|\s)@(?:"(/.+)"|(/\S+))\z} && -e ($1 // $2) }
    sub pasted {
      my $text = shift; $text =~ s/\r\n?/\n/g; $text = with_images_read($text); $closed = 0;
      my $length = length(decode('UTF-8', $text));
      $text = "<pasted_content>$text</pasted_content>" if $length > 800 or ($text =~ tr/\n//) > 2;
      if ($status eq 'waiting') { keep('answers', $text) } else { $box .= $text }
      $pieces++; keep('draft', $box);
    }
    sub submit {
      if (suggests_a_file() and !$closed) { $closed = 1; return }
      if ($bang) { keep('commands', $box) }
      elsif ($box !~ /\S/) { return }
      elsif ($box =~ s/\\$/\n/) { return }
      elsif ($box =~ m{^\s*/[^\s/]*(\s|$)}) { keep('commands', $box) }
      else { keep('messages', $box) }
      ($bang, $box) = (0, '');
      if ($stash and !$stash->[0]) { $box = $stash->[1]; $stash = undef }
      keep('draft', $box);
    }
    sub set_aside {
      if ($box =~ /\S/) { $stash = [$bang, $box]; ($bang, $box) = (0, '') }
      elsif ($stash) { ($bang, $box) = @$stash; $stash = undef }
    }
    sub key {
      my $key = shift;
      if ($status eq 'waiting') { keep('answers', 'Return') if $key eq "\r"; return }
      if ($key eq "\r") { submit() }
      elsif ($key eq "\x13") { set_aside() }
      elsif ($key =~ /[\x15\x7f]/ and $box eq '') { $bang = 0 }
      elsif ($key eq "\x15") { $box =~ s/(\n|[^\n]+)\z// }
      elsif ($key eq "\x7f") { chop $box }
      else { $box .= $key }
    }
    sub take {
      my $read = shift;
      if (!defined $paste and length $read >= 64 and $read !~ /^\e\[200~/) {
        $read =~ s/\e\[20[01]~//g; $read =~ s/[\x00-\x09\x0b-\x1f\x7f]//g; return pasted($read);
      }
      while (length $read) {
        if (defined $paste) {
          $paste .= $read; $read = '';
          my $end = index $paste, "\e[201~"; next if $end < 0;
          my $text = substr $paste, 0, $end; $read = substr $paste, $end + 6; undef $paste; pasted($text);
        }
        elsif ($read =~ s/^\e\[200~//) { $paste = ''; }
        else { $read =~ s/^(.)//s; key($1) }
      }
    }

    system 'stty raw -echo'; say_state();
    open my $number, '>', "$folder/pid.new" or die; print $number $$; close $number;
    rename "$folder/pid.new", "$folder/pid";
    happens(0);
    while (1) {
      my $ready = ''; vec($ready, 0, 1) = 1; next if select($ready, undef, undef, undef) < 1;
      happens($pieces + 1) if !defined $paste;
      my $count = sysread STDIN, my $read, 1022;
      next if !defined $count; last if !$count;
      keep('reads', $read); sleep $pause if $pause; take($read);
    }
    """#
}

@MainActor
struct SayChannel {
  let stream: DeviceGateStream

  static func open(_ host: DeviceGateHost, as device: PairedDevice, lifetime: Double = 60) async throws -> SayChannel {
    let channel = SayChannel(
      stream: try host.openGate("kage1 say \(DeviceGateHost.session)", as: device, .typing, lifetime: lifetime))
    let isOpen = await channel.stream.waits { channel.lines.first?["opened"] != nil }
    try #require(isOpen, "the gate did not open the channel")
    return channel
  }

  var lines: [[String: Any]] {
    stream.bytes.split(separator: UInt8(ascii: "\n")).compactMap {
      try? JSONSerialization.jsonObject(with: Data($0)) as? [String: Any]
    }
  }

  func answers(to id: UUID) -> [String] {
    lines.compactMap { $0["answered"] as? [String: Any] }
      .filter { ($0["id"] as? String).flatMap(UUID.init(uuidString:)) == id }
      .compactMap { $0["outcome"] as? [String: Any] }
      .compactMap { outcome in
        outcome.first.map { name, reason in
          ([name] + [(reason as? [String: Any])?["_0"] as? String].compactMap { $0 }).joined(separator: " ")
        }
      }
  }

  @discardableResult
  func send(_ text: String, id: UUID = UUID(), conversation: String = FakeClaude.first + ":12:34") throws -> UUID {
    let message = ["id": id.uuidString, "conversation": conversation, "text": text]
    try stream.send(JSONSerialization.data(withJSONObject: message) + Data("\n".utf8))
    return id
  }

  func answer(to id: UUID) async -> String? {
    _ = await stream.waits { !answers(to: id).isEmpty }
    return answers(to: id).first
  }

  func say(_ text: String, conversation: String = FakeClaude.first + ":12:34") async throws -> String? {
    await answer(to: try send(text, conversation: conversation))
  }
}
