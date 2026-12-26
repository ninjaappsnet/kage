import Foundation

/// The second guard after the places: files that hold keys or credentials, by their name and by how they start.
nonisolated enum DeviceKeyFiles {
  static let headLength = 4096

  private static let folders: Set<String> = [
    ".ssh", ".gnupg", ".aws", ".azure", ".gcloud", ".kube", ".docker", ".password-store", ".git",
  ]

  private static let names: Set<String> = [
    ".netrc", "_netrc", ".npmrc", ".yarnrc.yml", ".pypirc", ".pgpass", ".my.cnf", ".git-credentials", ".htpasswd",
    "htpasswd", ".dockercfg", ".dockerconfigjson", ".vault-token", ".boto", ".s3cfg", ".terraformrc", "auth.json",
    ".claude.json", "kubeconfig", "terraform.tfstate", "terraform.tfstate.backup", "master.key", ".bash_history",
    ".zsh_history", ".python_history", ".node_repl_history", ".psql_history", ".mysql_history",
  ]

  private static let beginnings = [
    ".env", "credentials", ".credentials", "client_secret", "id_rsa", "id_dsa", "id_ecdsa", "id_ed25519",
    "claude-accounts.json", "claude-mcp-servers.json", "claude-mcp-removed.json",
    ".claude-accounts.json", ".claude-mcp-servers.json", ".claude-mcp-removed.json",
  ]

  private static let extensions: Set<String> = [
    "env", "pem", "key", "p8", "p12", "pfx", "jks", "keystore", "ppk", "kdb", "kdbx", "keychain", "keychain-db",
    "agekey", "tfvars", "ovpn",
  ]

  static func isNamedLikeOne(_ place: String) -> Bool {
    guard let names = DevicePlace(place)?.folded, let name = names.last else { return true }
    let parts = name.split(separator: ".", omittingEmptySubsequences: false)
    return names.contains(where: folders.contains)
      || Self.names.contains(name)
      || beginnings.contains(where: name.hasPrefix)
      || parts.count > 1 && extensions.contains(String(parts[parts.count - 1]))
      || ["secret", "secrets"].contains(parts[0])
      || name.hasPrefix("id_") && parts.count == 1
  }

  private static let firstBytes = [
    Data("kych".utf8), Data("openssh-key-v1".utf8), Data([0x03, 0xD9, 0xA2, 0x9A]), Data([0xFE, 0xED, 0xFE, 0xED]),
  ]

  private static let markers = ["PuTTY-User-Key-File-", "AGE-SECRET-KEY-1"].map { Data($0.utf8) }

  static func startsLikeOne(_ file: Data) -> Bool {
    let head = Data(file.prefix(headLength))
    if firstBytes.contains(where: head.starts) { return true }
    let text = Data(head.filter { $0 != 0 })
    return markers.contains { text.range(of: $0) != nil } || holdsAPrivateKeyHeader(text)
  }

  private static func holdsAPrivateKeyHeader(_ text: Data) -> Bool {
    var rest = text[...]
    while let start = rest.range(of: Data("BEGIN ".utf8)) {
      rest = rest[start.upperBound...]
      let title = rest.prefix { $0 == UInt8(ascii: " ") || (0x30...0x39).contains($0) || (0x41...0x5A).contains($0) }
      if title.range(of: Data("PRIVATE KEY".utf8)) != nil { return true }
    }
    return false
  }
}
