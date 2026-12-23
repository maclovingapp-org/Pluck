import Foundation
import Testing
import MLX
@testable import Pluck

/// Measures memory and cost of heavy components. Opt-in: `TEST_RUNNER_PLUCK_MEMORY_PROBE=1`
/// (add `TEST_RUNNER_PLUCK_MEMORY_VMMAP=1` for a region breakdown after unloading Qwen).
@Suite("Memory probes", .enabled(if: ProcessInfo.processInfo.environment["PLUCK_MEMORY_PROBE"] != nil))
struct MemoryProbeTests {
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return Double(info.phys_footprint) / 1e6
    }

    @Test func qwenLoadAndUnload() async throws {
        let directory = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/Pluck/Models/Qwen2.5-0.5B-4bit")
        try #require(FileManager.default.fileExists(atPath: directory.appending(path: "model.safetensors").path))
        let before = Self.footprintMB()
        let engine = QwenEngine(directory: directory)
        let started = ContinuousClock.now
        _ = try await engine.predict(context: "Thanks for getting back to me so")
        let loaded = Self.footprintMB()
        print("PROBE qwen first prediction \(Int((ContinuousClock.now - started).milliseconds)) ms; footprint \(Int(before)) → \(Int(loaded)) MB")
        await engine.unload()
        try await Task.sleep(for: .seconds(1))
        print("PROBE qwen after unload \(Int(Self.footprintMB())) MB; MLX active \(Memory.activeMemory / 1_000_000) MB, cache \(Memory.cacheMemory / 1_000_000) MB, peak \(Memory.peakMemory / 1_000_000) MB")
        if ProcessInfo.processInfo.environment["PLUCK_MEMORY_VMMAP"] != nil {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/vmmap")
            process.arguments = ["--summary", "\(getpid())"]
            let pipe = Pipe()
            process.standardOutput = pipe
            try process.run()
            let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            output.split(separator: "\n").forEach { print("VMMAP \($0)") }
        }
    }

    @Test func availabilityCheckCost() {
        let model = AppleWritingModel()
        _ = model.availability(language: "en")
        let started = ContinuousClock.now
        for _ in 0..<100 { _ = model.availability(language: "en") }
        print("PROBE availability check \(String(format: "%.3f", (ContinuousClock.now - started).milliseconds / 100)) ms each")
    }

    @Test func grammarHelperFootprint() async throws {
        let host = Self.footprintMB()
        let started = ContinuousClock.now
        _ = await GrammarChecker.shared.lints(in: "I has a idea.", dialect: .american)
        let cold = ContinuousClock.now - started
        let warmStart = ContinuousClock.now
        _ = await GrammarChecker.shared.lints(in: "We was late.", dialect: .american)
        let warm = ContinuousClock.now - warmStart
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/footprint")
        process.arguments = ["PluckGrammar"]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        let summary = output.split(separator: "\n").first { $0.contains("Footprint") } ?? "?"
        print("PROBE grammar cold \(Int(cold.milliseconds)) ms, warm \(String(format: "%.1f", warm.milliseconds)) ms; host \(Int(host)) → \(Int(Self.footprintMB())) MB; helper \(summary)")
    }

    /// Takes over three minutes. `TEST_RUNNER_PLUCK_IDLE_PROBE=1`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PLUCK_IDLE_PROBE"] != nil))
    func grammarHelperExitsWhenIdle() async throws {
        _ = await GrammarChecker.shared.lints(in: "I has a idea.", dialect: .american)
        #expect(Self.helperIsRunning())
        try await Task.sleep(for: .seconds(190))
        #expect(!Self.helperIsRunning())
        let issues = await GrammarChecker.shared.grammarIssues(in: "I has a idea.", dialect: .american)
        #expect(!issues.isEmpty, "The helper relaunches on demand")
        print("PROBE grammar helper exited when idle and relaunched with \(issues.count) issues")
    }

    static func helperIsRunning() -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        process.arguments = ["-f", "PluckGrammar.xpc/Contents/MacOS/PluckGrammar"]
        process.standardOutput = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}
