import AVFoundation
import Accelerate
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    HighlightChannel.register(engineBridge.applicationRegistrar.messenger())
  }
}

private final class HighlightChannel {
  private final class SpectrumResult { var values: [Float]? }
  private let queue = OperationQueue()
  private let lock = NSLock()
  private var generation = 0
  private var finishedIds = Set<Int>()

  private func nextGeneration() -> Int {
    lock.lock()
    defer { lock.unlock() }
    generation += 1
    finishedIds.removeAll()
    return generation
  }

  private func isCurrent(_ gen: Int) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    return generation == gen
  }

  private func markFinished(_ id: Int) {
    lock.lock()
    defer { lock.unlock() }
    finishedIds.insert(id)
  }

  private func isFinished(_ id: Int) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    return finishedIds.contains(id)
  }

  static func register(_ messenger: FlutterBinaryMessenger) {
    let handler = HighlightChannel()
    handler.queue.maxConcurrentOperationCount = 1
    handler.queue.qualityOfService = .utility
    let channel = FlutterMethodChannel(name: "x_music/highlights", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      if call.method == "endStream" {
        if let args = call.arguments as? [String: Any], let id = args["id"] as? Int {
          handler.markFinished(id)
        }
        result(nil)
        return
      }
      let gen = handler.nextGeneration()
      handler.queue.cancelAllOperations()
      if call.method == "cancel" {
        result(nil)
        return
      }
      if call.method == "startStream" {
        guard let args = call.arguments as? [String: Any],
              let streamId = args["id"] as? Int,
              let partPath = args["partPath"] as? String else {
          result(nil)
          return
        }
        let finalPath = (args["finalPath"] as? String) ?? partPath
        let totalBytes = (args["total"] as? NSNumber)?.int64Value ?? 0
        result(nil)
        let task = BlockOperation()
        task.addExecutionBlock { [weak task] in
          measureStream(
            partPath: partPath,
            finalPath: finalPath,
            totalBytes: totalBytes,
            cancelled: { task?.isCancelled != false || !handler.isCurrent(gen) },
            finished: { handler.isFinished(streamId) },
            emit: { floats, done, complete in
              let typed = floats.withUnsafeBytes { FlutterStandardTypedData(float32: Data($0)) }
              DispatchQueue.main.async {
                guard handler.isCurrent(gen) else { return }
                channel.invokeMethod(
                  "onSpectrumChunk",
                  arguments: [
                    "id": streamId,
                    "data": typed,
                    "done": done,
                    "complete": complete,
                  ]
                )
              }
            }
          )
        }
        handler.queue.addOperation(task)
        return
      }
      guard call.method == "spectrum", let path = call.arguments as? String else {
        result(FlutterMethodNotImplemented)
        return
      }
      let task = BlockOperation()
      let output = SpectrumResult()
      task.addExecutionBlock { [weak task] in
        output.values = try? measure(path) { task?.isCancelled != false || !handler.isCurrent(gen) }
      }
      task.completionBlock = {
        let values = output.values
        DispatchQueue.main.async {
          result(values.map { floats in
            floats.withUnsafeBytes { FlutterStandardTypedData(float32: Data($0)) }
          })
        }
      }
      handler.queue.addOperation(task)
    }
  }

  private static func fileSize(_ path: String) -> Int64 {
    (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value ?? 0
  }

  private static func appendFrame(
    buffer: AVAudioPCMBuffer,
    count: Int,
    channelCount: Int,
    step: Int,
    window: [Double],
    coefficients: [Double],
    signal: inout [Double],
    output: inout [Float]
  ) -> Bool {
    guard let channels = buffer.floatChannelData else { return false }
    var sum: Float = 0
    var strongest: Float = -1
    var channel = 0
    for c in 0..<channelCount {
      var mean: Float = 0
      vDSP_measqv(channels[c], 1, &mean, vDSP_Length(count))
      sum += mean
      if mean > strongest {
        strongest = mean
        channel = c
      }
    }
    output.append(sum / Float(channelCount))
    // 与 Android 一致：中心采样、Hann 窗、半音频率 Goertzel。
    var pos = (count - step * 2048) / 2
    for i in signal.indices {
      var sample = 0.0
      for _ in 0..<step {
        sample += Double(channels[channel][pos])
        pos += 1
      }
      signal[i] = window[i] * sample / Double(step)
    }
    for coefficient in coefficients {
      var a = 0.0
      var b = 0.0
      for value in signal {
        let next = value + coefficient * a - b
        b = a
        a = next
      }
      let power = a * a + b * b - coefficient * a * b
      output.append(Float(sqrt(max(0, power)) / 1024))
    }
    return true
  }

  private static func measureStream(
    partPath: String,
    finalPath: String,
    totalBytes: Int64,
    cancelled: () -> Bool,
    finished: () -> Bool,
    emit: ([Float], Bool, Bool) -> Void
  ) {
    func activePath() -> String? {
      if FileManager.default.fileExists(atPath: finalPath) { return finalPath }
      if FileManager.default.fileExists(atPath: partPath) { return partPath }
      return nil
    }
    guard let initialPath = activePath(),
          let firstFile = try? AVAudioFile(forReading: URL(fileURLWithPath: initialPath)) else {
      return
    }
    let format = firstFile.processingFormat
    let rate = Int(format.sampleRate)
    let channelCount = Int(format.channelCount)
    guard (12000...384000).contains(rate), channelCount > 0,
          let buffer = AVAudioPCMBuffer(
            pcmFormat: format,
            frameCapacity: AVAudioFrameCount((rate + 3) / 4)
          ) else { return }

    let step = rate / 12000
    let window = (0..<2048).map { 0.5 - 0.5 * cos(2 * Double.pi * Double($0) / 2047) }
    let coefficients: [Double] = (0..<60).map { k in
      let frequency = 440.0 * pow(2.0, Double(k - 21) / 12.0)
      return 2 * cos(2 * Double.pi * frequency * Double(step) / Double(rate))
    }
    var signal = [Double](repeating: 0, count: 2048)
    var chunk = [Float]()
    chunk.reserveCapacity(32 * 61)
    var currentFile: AVAudioFile? = firstFile
    var openedSize = fileSize(initialPath)
    var openedFinal = initialPath == finalPath
    var frame = 0
    var emittedAny = false

    while frame < 4800 && !cancelled() {
      let count = (frame + 1) * rate / 4 - frame * rate / 4
      var gotFrame = false
      if let file = currentFile {
        buffer.frameLength = 0
        if (try? file.read(into: buffer, frameCount: AVAudioFrameCount(count))) != nil,
           Int(buffer.frameLength) == count {
          if !appendFrame(
            buffer: buffer,
            count: count,
            channelCount: channelCount,
            step: step,
            window: window,
            coefficients: coefficients,
            signal: &signal,
            output: &chunk
          ) { return }
          gotFrame = true
          frame += 1
          if chunk.count >= 32 * 61 {
            emittedAny = true
            emit(chunk, false, false)
            chunk.removeAll(keepingCapacity: true)
          }
        }
      }
      if gotFrame { continue }

      currentFile = nil
      var waited = 0.0
      while !cancelled() {
        guard let path = activePath() else {
          if emittedAny || !chunk.isEmpty { emit(chunk, true, false) }
          return
        }
        let isFinalFile = path == finalPath
        let sizeNow = fileSize(path)
        let reachedEnd = isFinalFile || (totalBytes > 0 && sizeNow >= totalBytes)
        let grewEnough = sizeNow >= openedSize + 131072 || (isFinalFile && !openedFinal) ||
            (reachedEnd && sizeNow > openedSize)
        if grewEnough {
          if let reopened = try? AVAudioFile(forReading: URL(fileURLWithPath: path)),
             Int(reopened.processingFormat.sampleRate) == rate,
             Int(reopened.processingFormat.channelCount) == channelCount {
            let targetSample = Int64(frame) * Int64(rate) / 4
            if reopened.length >= targetSample + Int64(count) {
              reopened.framePosition = targetSample
              currentFile = reopened
              openedSize = sizeNow
              openedFinal = isFinalFile
              break
            }
          }
        }
        if reachedEnd || finished() || waited >= 90.0 {
          if emittedAny || !chunk.isEmpty { emit(chunk, true, reachedEnd) }
          return
        }
        Thread.sleep(forTimeInterval: 0.05)
        waited += 0.05
      }
    }
    if !cancelled() && (emittedAny || !chunk.isEmpty) {
      emit(chunk, true, false)
    }
  }

  private static func measure(_ path: String, cancelled: () -> Bool) throws -> [Float]? {
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
    let format = file.processingFormat
    let rate = Int(format.sampleRate)
    guard (12000...384000).contains(rate), format.channelCount > 0,
          let buffer = AVAudioPCMBuffer(pcmFormat: format,
              frameCapacity: AVAudioFrameCount((rate + 3) / 4)) else { return nil }
    let step = rate / 12000
    let window = (0..<2048).map { 0.5 - 0.5 * cos(2 * Double.pi * Double($0) / 2047) }
    let coefficients: [Double] = (0..<60).map { k in
      let frequency = 440.0 * pow(2.0, Double(k - 21) / 12.0)
      return 2 * cos(2 * Double.pi * frequency * Double(step) / Double(rate))
    }
    var signal = [Double](repeating: 0, count: 2048)
    var output = [Float]()
    for frame in 0...4800 {
      if cancelled() { return nil }
      let count = (frame + 1) * rate / 4 - frame * rate / 4
      try file.read(into: buffer, frameCount: AVAudioFrameCount(count))
      if Int(buffer.frameLength) < count { return output }
      if !appendFrame(
        buffer: buffer,
        count: count,
        channelCount: Int(format.channelCount),
        step: step,
        window: window,
        coefficients: coefficients,
        signal: &signal,
        output: &output
      ) { return nil }
    }
    return nil
  }
}
