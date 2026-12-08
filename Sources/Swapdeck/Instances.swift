import AppKit

/// Runs scripts/instance.sh (bundled in the app's Resources) to create, refresh or remove copies.
enum InstanceManager {
    static var scriptURL: URL {
        Bundle.main.resourceURL!.appendingPathComponent("scripts/instance.sh")
    }

    /// Runs instance.sh. `onLine` gets each output line as it arrives (for the progress steps).
    static func run(_ args: [String], onLine: (@Sendable (String) -> Void)? = nil) async -> (ok: Bool, output: String) {
        let script = scriptURL.path
        return await withCheckedContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/bash")
            p.arguments = [script] + args
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            let buffer = OutputBuffer()
            pipe.fileHandleForReading.readabilityHandler = { h in
                let d = h.availableData
                guard !d.isEmpty else { return }
                let s = String(decoding: d, as: UTF8.self)
                buffer.append(s)
                for line in s.split(separator: "\n") { onLine?(String(line)) }
            }
            p.terminationHandler = { proc in
                pipe.fileHandleForReading.readabilityHandler = nil
                let rest = pipe.fileHandleForReading.readDataToEndOfFile()
                if !rest.isEmpty { buffer.append(String(decoding: rest, as: UTF8.self)) }
                let out = buffer.text
                Log.write("instance.sh \(args.first ?? "")\n\(out)")
                cont.resume(returning: (proc.terminationStatus == 0, out))
            }
            do { try p.run() } catch {
                pipe.fileHandleForReading.readabilityHandler = nil
                cont.resume(returning: (false, "could not start instance.sh: \(error)"))
            }
        }
    }

    @MainActor
    static func build(_ profile: Profile, refresh: Bool, onLine: (@Sendable (String) -> Void)? = nil) async -> (ok: Bool, output: String) {
        var args = [refresh ? "refresh" : "create",
                    "--app", profile.appPath,
                    "--name", profile.name,
                    "--bundle-id", profile.bundleID,
                    "--data-dir", profile.dataDir]
        if let code = profile.codeDir { args += ["--code-dir", code] }
        if let icon = IconMaker.makeIcns(for: profile) { args += ["--icon", icon.path] }
        return await run(args, onLine: onLine)
    }

    static func remove(_ profile: Profile, purgeData: Bool) async -> (ok: Bool, output: String) {
        var args = ["remove", "--app", profile.appPath]
        if purgeData { args += ["--purge-data", "--data-dir", profile.dataDir] }
        return await run(args)
    }
}

/// Draws Claude's own icon with a coloured letter badge, so copies are told apart in the Dock.
enum IconMaker {
    @MainActor
    static func makeIcns(for profile: Profile) -> URL? {
        let base = NSWorkspace.shared.icon(forFile: Paths.mainClaude.path)
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("swapdeck-icon-\(profile.id)-\(UUID().uuidString)")
        let set = tmp.appendingPathComponent("icon.iconset")
        do { try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true) } catch { return nil }

        let specs: [(String, Int)] = [
            ("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64),
            ("128x128", 128), ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512),
            ("512x512", 512), ("512x512@2x", 1024),
        ]
        let badgeColor = NSColor(hex: profile.colorHex) ?? .systemBlue

        for (name, px) in specs {
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
            else { return nil }
            rep.size = NSSize(width: px, height: px)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            let s = CGFloat(px)
            base.draw(in: NSRect(x: 0, y: 0, width: s, height: s))
            let d = s * 0.44
            let r = NSRect(x: s - d - s * 0.03, y: s * 0.03, width: d, height: d)
            NSColor.white.setFill()
            NSBezierPath(ovalIn: r.insetBy(dx: -s * 0.02, dy: -s * 0.02)).fill()
            badgeColor.setFill()
            NSBezierPath(ovalIn: r).fill()
            if px >= 32 {
                let font = NSFont.systemFont(ofSize: d * 0.58, weight: .bold)
                let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
                let str = NSAttributedString(string: profile.letter, attributes: attrs)
                let size = str.size()
                str.draw(at: NSPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2))
            }
            NSGraphicsContext.restoreGraphicsState()
            guard let png = rep.representation(using: .png, properties: [:]) else { return nil }
            try? png.write(to: set.appendingPathComponent("icon_\(name).png"))
        }

        let out = tmp.appendingPathComponent("icon.icns")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
        p.arguments = ["-c", "icns", set.path, "-o", out.path]
        do { try p.run(); p.waitUntilExit() } catch { return nil }
        return FileManager.default.fileExists(atPath: out.path) ? out : nil
    }
}

enum Log {
    static let url = Paths.support.appendingPathComponent("swapdeck.log")
    static func write(_ s: String) {
        let line = "[\(ISO8601DateFormatter().string(from: Date()))] \(s)\n"
        try? FileManager.default.createDirectory(at: Paths.support, withIntermediateDirectories: true)
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile()
            h.write(Data(line.utf8))
            try? h.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }
}

/// Collects a process's output from the pipe's background callbacks.
final class OutputBuffer: @unchecked Sendable {
    private var parts: [String] = []
    private let lock = NSLock()
    func append(_ s: String) { lock.lock(); parts.append(s); lock.unlock() }
    var text: String { lock.lock(); defer { lock.unlock() }; return parts.joined() }
}
