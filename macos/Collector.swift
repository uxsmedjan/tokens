import Foundation

struct Snapshot: Decodable, Sendable {
    struct Row: Decodable, Sendable {
        let date: String
        let tool: Int
        private let modelName: String
        var name: String { localized(modelName) }

        enum CodingKeys: String, CodingKey {
            case date, tool, unspecified, tokens, usd, method, premium
            case modelName = "name"
        }
        let unspecified: Int
        let tokens: [Int]
        let usd: [Double]
        let method: String
        let premium: Double
    }

    let tools: [String]
    let today: String
    let time: String
    let skipped: [Int]
    let rows: [Row]
    let unclassified: [String: Int]

    func summary(days: Int, rate: Double, hour: Bool) -> [Usage] {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "Europe/Stockholm")
        format.dateFormat = "yyyy-MM-dd"
        guard let date = format.date(from: today) else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = format.timeZone
        let start = calendar.date(byAdding: .day, value: 1 - days, to: date) ?? date
        let first = days == 0 ? "" : format.string(from: start)
        var totals = tools.enumerated().map { Usage(id: $0.offset, name: $0.element) }
        for row in rows where row.date >= first && row.date <= today && totals.indices.contains(row.tool) {
            totals[row.tool].tokens += row.tokens.reduce(0, +)
            totals[row.tool].cost += (row.usd.reduce(0, +) + (hour ? row.premium : 0)) * rate
            if row.method == "missing" { totals[row.tool].missing += row.tokens.reduce(0, +) }
        }
        return totals.sorted { $0.tokens > $1.tokens }
    }
}

struct Usage: Identifiable {
    let id: Int
    let name: String
    var tokens = 0
    var cost = 0.0
    var missing = 0
}

enum ReadError: Error {
    case unavailable, interrupted
}

// Keep the worker's per-file cache in memory. Only the aggregate JSON travels
// back to the app. A failed worker is discarded before the next request.
actor Collector {
    private var worker: Process?
    private var input: FileHandle?
    private var output: FileHandle?

    private func start() throws {
        let paths = ["/opt/homebrew/bin/python3", "/usr/local/bin/python3"]
        guard let path = paths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }),
              let script = Bundle.main.url(forResource: "collect", withExtension: "py")
        else { throw ReadError.unavailable }
        let task = Process()
        let stdin = Pipe(), stdout = Pipe()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = ["-I", "-S", "-B", script.path]
        task.standardInput = stdin
        task.standardOutput = stdout
        task.standardError = FileHandle.nullDevice
        task.environment = ["HOME": NSHomeDirectory(), "LANG": "en_US.UTF-8", "PATH": "/usr/bin:/bin"]
        try task.run()
        worker = task
        input = stdin.fileHandleForWriting
        output = stdout.fileHandleForReading
    }

    func read() throws -> Snapshot {
        if worker?.isRunning != true { try start() }
        guard let worker, let input, let output else { throw ReadError.interrupted }
        let timeout = DispatchWorkItem {
            if worker.isRunning { worker.terminate() }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 120, execute: timeout)
        defer { timeout.cancel() }
        do {
            try input.write(contentsOf: Data("refresh\n".utf8))
            var bytes = Data()
            while bytes.last != 10 {
                // The worker leaves stdout open between newline-delimited replies.
                // A fixed-size read can wait for the next refresh or EOF on macOS.
                let part = output.availableData
                guard !part.isEmpty, bytes.count + part.count <= 32 * 1024 * 1024
                else { throw ReadError.interrupted }
                bytes.append(part)
            }
            return try JSONDecoder().decode(Snapshot.self, from: bytes)
        } catch {
            if worker.isRunning { worker.terminate() }
            self.worker = nil
            self.input = nil
            self.output = nil
            throw error
        }
    }
}
