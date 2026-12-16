import Cocoa
import FlutterMacOS

/// Jembatan MethodChannel "adblock/vpn" untuk macOS.
///
/// Android memblokir lewat VpnService. macOS tidak punya padanannya tanpa
/// Network Extension (butuh entitlement khusus + persetujuan Apple), jadi di
/// sini filter dijalankan dengan prinsip blocklist DNS yang sama: tiap domain
/// dipetakan ke 0.0.0.0 / ::1 di /etc/hosts, lalu cache resolver di-flush.
///
/// Edit /etc/hosts butuh root. Supaya tidak ada dialog admin di setiap toggle,
/// aplikasi memasang helper root SEKALI lewat tombol "Pasang helper":
///   /usr/local/libexec/adblock-dns/adblock.sh   (start|stop|status)
///   /etc/sudoers.d/adblock-dns                  (NOPASSWD, hanya 3 perintah itu)
///
/// Catatan keamanan: helper dan sudoers di-stage di folder temp milik user
/// (mode 700) lalu disalin sebagai root; yang boleh memicu pemasangan hanya
/// aplikasi ini sendiri, dan sudoers dibatasi ke satu helper + 3 argumen.
enum AdBlockChannel {
  static let name = "adblock/vpn"

  private static let helperDir = "/usr/local/libexec/adblock-dns"
  private static let helperPath = helperDir + "/adblock.sh"
  private static let sudoersPath = "/etc/sudoers.d/adblock-dns"
  private static let sudoersTmpPath = "/etc/sudoers.d/.adblock-dns.tmp"
  private static let payloadPath = "/var/tmp/adblock-dns-payload"

  private static let beginMark = "# >>> AdBlock DNS >>>"
  private static let endMark = "# <<< AdBlock DNS <<<"
  private static let hostsPath = "/etc/hosts"

  /// Semua kerja I/O dan dialog admin dijalankan di luar main thread supaya
  /// UI tidak membeku saat dialog otorisasi terbuka.
  private static let work = DispatchQueue(label: "com.example.adblock.work",
                                          qos: .userInitiated)

  static func register(_ controller: FlutterViewController) {
    let channel = FlutterMethodChannel(
      name: name, binaryMessenger: controller.engine.binaryMessenger)

    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "start", "stop", "installHelper":
        work.async {
          switch call.method {
          case "start":
            let domains = loadBlocklist()
            guard !domains.isEmpty else {
              reply(result, false, "blocklist.txt kosong atau tidak ditemukan")
              return
            }
            do {
              try writePayload(domains: domains)
            } catch {
              reply(result, false,
                    "Gagal menulis payload: \(error.localizedDescription)")
              return
            }
            let ok = runHelper("start")
            reply(result, ok,
                  ok ? nil : "Gagal start: izin admin ditolak atau helper error")
          case "stop":
            let ok = runHelper("stop")
            reply(result, ok,
                  ok ? nil : "Gagal stop: izin admin ditolak atau helper error")
          default:
            let r = installHelper()
            reply(result, r.0, r.1)
          }
        }
      case "stats":
        // /etc/hosts world-readable: baca langsung, tanpa spawn proses.
        work.async {
          let domains = loadBlocklist().count
          let entries = hostsEntryCount()
          reply(result, [
            "running": entries > 0,
            "blocked": domains,
            "total": entries,
            "domains": domains,
            "entries": entries,
            "helperInstalled": helperInstalled(),
            "accessibility": false,
            "skipped": 0,
          ], nil)
        }
      case "openAccessibility":
        // Tidak ada padanan Accessibility service untuk auto-skip di macOS.
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func reply(_ result: @escaping FlutterResult,
                            _ value: Any?,
                            _ message: String?) {
    DispatchQueue.main.async {
      if let message = message {
        result(FlutterError(code: "adblock", message: message, details: nil))
      } else {
        result(value)
      }
    }
  }

  // MARK: - helper root

  private static func helperInstalled() -> Bool {
    FileManager.default.fileExists(atPath: sudoersPath)
      && FileManager.default.fileExists(atPath: helperPath)
  }

  /// Jalankan helper tanpa dialog bila sudoers sudah terpasang; kalau belum
  /// (atau sudo -n gagal) pakai osascript: satu dialog admin per toggle.
  private static func runHelper(_ command: String) -> Bool {
    if helperInstalled(),
       shell("/usr/bin/sudo", ["-n", helperPath, command]) == 0 {
      return true
    }
    return osascript("'\(helperPath)' \(command)") == 0
  }

  /// Pasang helper + sudoers sekali. Body skrip di-stage sebagai file dulu
  /// (bukan dikirim sebagai teks shell) supaya variabel seperti $HOSTS tidak
  /// diekspansi oleh shell pembungkus osascript.
  private static func installHelper() -> (Bool, String?) {
    do {
      try writePayload(domains: loadBlocklist())
    } catch {
      return (false, "Gagal menulis payload: \(error.localizedDescription)")
    }

    let staging = FileManager.default.temporaryDirectory
      .appendingPathComponent("adblock-dns-install", isDirectory: true)
    let stagedHelper = staging.appendingPathComponent("adblock.sh")
    let stagedSudoers = staging.appendingPathComponent("sudoers")

    do {
      try FileManager.default.createDirectory(
        at: staging, withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700])
      try helperScript().write(to: stagedHelper, atomically: true,
                               encoding: .utf8)
      try sudoersText().write(to: stagedSudoers, atomically: true,
                              encoding: .utf8)
    } catch {
      return (false, "Gagal menyiapkan file install: \(error.localizedDescription)")
    }
    defer { try? FileManager.default.removeItem(at: staging) }

    let script = """
    set -e
    /bin/mkdir -p '\(helperDir)'
    /bin/cp -f '\(stagedHelper.path)' '\(helperPath)'
    /usr/sbin/chown root:wheel '\(helperPath)'
    /bin/chmod 755 '\(helperPath)'
    /bin/cp -f '\(stagedSudoers.path)' '\(sudoersTmpPath)'
    /usr/sbin/chown root:wheel '\(sudoersTmpPath)'
    /bin/chmod 440 '\(sudoersTmpPath)'
    /usr/sbin/visudo -c -q -f '\(sudoersTmpPath)'
    /bin/mv -f '\(sudoersTmpPath)' '\(sudoersPath)'
    /bin/echo installed
    """

    if osascript(script) == 0 { return (true, nil) }
    return (false, "Instalasi helper dibatalkan atau gagal (visudo menolak?)")
  }

  private static func sudoersText() -> String {
    return """
    # Dibuat otomatis oleh AdBlock DNS. Hapus file ini untuk mencabut izin.
    Cmnd_Alias ADBLOCK_DNS = \(helperPath) start, \(helperPath) stop, \
    \(helperPath) status
    %admin ALL=(root) NOPASSWD: ADBLOCK_DNS
    Defaults:ADBLOCK_DNS !requiretty
    """
  }

  private static func helperScript() -> String {
    return """
    #!/bin/bash
    # Dibuat otomatis oleh AdBlock DNS (macOS). Jangan diedit manual.
    set -u
    BEGIN_MARK='\(beginMark)'
    END_MARK='\(endMark)'
    HOSTS='\(hostsPath)'
    PAYLOAD='\(payloadPath)'

    strip() {
      awk -v b="$BEGIN_MARK" -v e="$END_MARK" '
        $0 == b { skip = 1; next }
        $0 == e { skip = 0; next }
        !skip { print }
      ' "$HOSTS" > "$HOSTS.adblock_tmp" || exit 1
      cat "$HOSTS.adblock_tmp" > "$HOSTS" || exit 1
      rm -f "$HOSTS.adblock_tmp"
    }

    flush() {
      dscacheutil -flushcache >/dev/null 2>&1
      killall -HUP mDNSResponder >/dev/null 2>&1
      return 0
    }

    case "${1:-}" in
      start)
        [ -r "$PAYLOAD" ] || { echo "payload tidak ada: $PAYLOAD" >&2; exit 3; }
        tmp=$(mktemp) || exit 1
        printf '%s\\n' "$BEGIN_MARK" >> "$tmp"
        while IFS= read -r d; do
          d=$(printf '%s' "$d" | tr -d '[:space:]' | tr 'A-Z' 'a-z')
          [ -z "$d" ] && continue
          case "$d" in *[!a-z0-9._-]*) continue ;; esac
          case "$d" in *.*) ;; *) continue ;; esac
          printf '0.0.0.0 %s\\n::1 %s\\n' "$d" "$d" >> "$tmp"
        done < "$PAYLOAD"
        printf '%s\\n' "$END_MARK" >> "$tmp"
        strip || { rm -f "$tmp"; exit 1; }
        cat "$tmp" >> "$HOSTS" || { rm -f "$tmp"; exit 1; }
        rm -f "$tmp"
        flush
        echo ok
        ;;
      stop)
        strip || exit 1
        flush
        echo ok
        ;;
      status)
        if grep -qF "$BEGIN_MARK" "$HOSTS"; then
          n=$(awk -v b="$BEGIN_MARK" -v e="$END_MARK" '
            $0 == b { s = 1; next }
            $0 == e { s = 0; next }
            s && $1 == "0.0.0.0" { n++ }
            END { print n + 0 }
          ' "$HOSTS")
          echo "on $n"
        else
          echo "off 0"
        fi
        ;;
      *)
        echo "usage: $0 start|stop|status" >&2
        exit 2
        ;;
    esac
    """
  }

  /// Hitung entri aktif langsung dari blok marker di /etc/hosts.
  private static func hostsEntryCount() -> Int {
    guard let text = try? String(contentsOfFile: hostsPath, encoding: .utf8)
    else { return 0 }
    var inside = false
    var count = 0
    for line in text.split(whereSeparator: \.isNewline) {
      if line == beginMark { inside = true; continue }
      if line == endMark { inside = false; continue }
      if inside, line.hasPrefix("0.0.0.0 ") { count += 1 }
    }
    return count
  }

  // MARK: - proses & blocklist

  @discardableResult
  private static func shell(_ launchPath: String, _ args: [String]) -> Int32 {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: launchPath)
    task.arguments = args
    task.standardOutput = FileHandle.nullDevice
    task.standardError = FileHandle.nullDevice
    do {
      try task.run()
    } catch {
      return -1
    }
    task.waitUntilExit()
    return task.terminationStatus
  }

  private static func osascript(_ command: String) -> Int32 {
    // AppleScript literal tidak boleh mengandung newline mentah; escape jadi \n
    // supaya shell penerima tetap melihat baris-baris asli.
    let escaped = command
      .replacingOccurrences(of: "\\", with: "\\\\")
      .replacingOccurrences(of: "\"", with: "\\\"")
      .replacingOccurrences(of: "\n", with: "\\n")
      .replacingOccurrences(of: "\r", with: "")
    let source = "do shell script \"\(escaped)\" with administrator privileges"
    guard let script = NSAppleScript(source: source) else { return -1 }
    var error: NSDictionary?
    script.executeAndReturnError(&error)
    return error == nil ? 0 : 1
  }

  /// Payload = daftar domain satu per baris, ditulis tanpa root. Helper tetap
  /// memvalidasi tiap baris sebelum menyentuh /etc/hosts.
  private static func writePayload(domains: [String]) throws {
    let text = domains.joined(separator: "\n") + "\n"
    try text.write(toFile: payloadPath, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o644],
                                          ofItemAtPath: payloadPath)
  }

  private static func loadBlocklist() -> [String] {
    guard let url = Bundle.main.url(forResource: "blocklist", withExtension: "txt"),
          let text = try? String(contentsOf: url, encoding: .utf8)
    else { return [] }

    var seen = Set<String>()
    var out: [String] = []
    for raw in text.split(whereSeparator: \.isNewline) {
      let body = raw.split(separator: "#", maxSplits: 1).first.map(String.init) ?? ""
      let line = body.trimmingCharacters(in: .whitespaces).lowercased()
      if line.isEmpty { continue }
      let parts = line.split(whereSeparator: \.isWhitespace)
      let domain = parts.count >= 2 ? String(parts[1]) : line
      // domain lokal / "localhost dkk" tidak boleh ikut diblokir
      if domain == "localhost" || !domain.contains(".") { continue }
      if seen.insert(domain).inserted { out.append(domain) }
    }
    return out
  }
}
