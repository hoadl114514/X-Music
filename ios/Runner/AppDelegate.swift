import AVFoundation
import Accelerate
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var highlightChannel: AudioHighlightChannel?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    highlightChannel = AudioHighlightChannel(
      messenger: engineBridge.applicationRegistrar.messenger()
    )
  }
}

/// 离线完整缓存音频特征提取通道（iOS AVAssetReader + Accelerate vDSP）。
/// 后台串行队列执行（并发上限 1），仅返回 250ms 聚合的紧凑特征数组。
private final class AudioHighlightChannel {
  private static let channelName = "netease_client/audio_highlight"
  private static let targetSampleRate: Double = 22050.0
  private static let fftSize = 2048
  private static let hopSize = 512
  private static let bucketMs = 250
  private static let hopsPerBucket = 11
  private static let bassBinStart = 2
  private static let bassBinEnd = 24

  private let channel: FlutterMethodChannel
  private let queue = DispatchQueue(label: "xmusic.highlight.audio", qos: .utility)
  private let stateLock = NSLock()
  private var activeTaskId: Int = -1
  private var cancelledTasks = Set<Int>()

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: Self.channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "extractFeatures":
      guard let args = call.arguments as? [String: Any],
        let path = args["path"] as? String,
        let taskId = args["taskId"] as? Int,
        !path.isEmpty, taskId >= 0
      else {
        result(nil)
        return
      }
      stateLock.lock()
      let prev = activeTaskId
      if prev >= 0 && prev != taskId {
        cancelledTasks.insert(prev)
      }
      activeTaskId = taskId
      cancelledTasks.remove(taskId)
      stateLock.unlock()

      queue.async { [weak self] in
        guard let self = self else {
          DispatchQueue.main.async { result(nil) }
          return
        }
        let output = self.isCancelled(taskId) ? nil : self.extract(path: path, taskId: taskId)
        self.clearTask(taskId)
        DispatchQueue.main.async { result(output) }
      }
    case "cancel":
      if let args = call.arguments as? [String: Any], let taskId = args["taskId"] as? Int, taskId >= 0 {
        stateLock.lock()
        cancelledTasks.insert(taskId)
        if activeTaskId == taskId { activeTaskId = -1 }
        stateLock.unlock()
      }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func isCancelled(_ taskId: Int) -> Bool {
    stateLock.lock()
    defer { stateLock.unlock() }
    return activeTaskId != taskId || cancelledTasks.contains(taskId)
  }

  private func clearTask(_ taskId: Int) {
    stateLock.lock()
    cancelledTasks.remove(taskId)
    stateLock.unlock()
  }

  private func extract(path: String, taskId: Int) -> [String: Any]? {
    let url = URL(fileURLWithPath: path)
    guard FileManager.default.fileExists(atPath: path) else { return nil }

    let asset = AVURLAsset(url: url)
    guard let track = asset.tracks(withMediaType: .audio).first,
      let reader = try? AVAssetReader(asset: asset)
    else {
      return nil
    }

    let settings: [String: Any] = [
      AVFormatIDKey: kAudioFormatLinearPCM,
      AVSampleRateKey: Self.targetSampleRate,
      AVNumberOfChannelsKey: 1,
      AVLinearPCMBitDepthKey: 32,
      AVLinearPCMIsFloatKey: true,
      AVLinearPCMIsBigEndianKey: false,
      AVLinearPCMIsNonInterleaved: false,
    ]
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
    output.alwaysCopiesSampleData = false
    guard reader.canAdd(output) else { return nil }
    reader.add(output)
    guard reader.startReading() else { return nil }

    let log2n = vDSP_Length(log2(Double(Self.fftSize)))
    guard let fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
      reader.cancelReading()
      return nil
    }
    defer {
      vDSP_destroy_fftsetup(fftSetup)
      if reader.status == .reading { reader.cancelReading() }
    }

    var hann = [Float](repeating: 0, count: Self.fftSize)
    vDSP_hann_window(&hann, vDSP_Length(Self.fftSize), Int32(vDSP_HANN_NORM))

    var ring = [Float](repeating: 0, count: Self.fftSize)
    var ringCount = 0
    var totalSamples: Int64 = 0

    var windowed = [Float](repeating: 0, count: Self.fftSize)
    let half = Self.fftSize / 2
    var realp = [Float](repeating: 0, count: half)
    var imagp = [Float](repeating: 0, count: half)
    var prevMag = [Float](repeating: 0, count: half)
    var hasPrevMag = false

    var bucketRmsSum = 0.0
    var bucketFluxSum = 0.0
    var bucketBassSum = 0.0
    var bucketCount = 0

    var rmsList: [Float] = []
    var fluxList: [Float] = []
    var bassList: [Float] = []
    var lastEmittedBuckets = 0

    func emitProgressIfNeeded() {
      let count = rmsList.count
      guard count >= 96 && count - lastEmittedBuckets >= 48 else { return }
      lastEmittedBuckets = count
      let decodedMs = max(
        Int(Double(totalSamples) * 1000.0 / Self.targetSampleRate),
        count * Self.bucketMs
      )
      let rmsCopy = rmsList
      let fluxCopy = fluxList
      let bassCopy = bassList
      let payload: [String: Any] = [
        "taskId": taskId,
        "frameDurationMs": Self.bucketMs,
        "decodedDurationMs": decodedMs,
        "rms": FlutterStandardTypedData(
          float32: rmsCopy.withUnsafeBufferPointer { Data(buffer: $0) }
        ),
        "flux": FlutterStandardTypedData(
          float32: fluxCopy.withUnsafeBufferPointer { Data(buffer: $0) }
        ),
        "bass": FlutterStandardTypedData(
          float32: bassCopy.withUnsafeBufferPointer { Data(buffer: $0) }
        ),
      ]
      DispatchQueue.main.async { [weak self] in
        guard let self = self, !self.isCancelled(taskId) else { return }
        self.channel.invokeMethod("onProgress", arguments: payload)
      }
    }

    func flushBucket() {
      guard bucketCount > 0 else { return }
      rmsList.append(Float(bucketRmsSum / Double(bucketCount)))
      fluxList.append(Float(bucketFluxSum / Double(bucketCount)))
      bassList.append(Float(bucketBassSum / Double(bucketCount)))
      bucketRmsSum = 0
      bucketFluxSum = 0
      bucketBassSum = 0
      bucketCount = 0
      emitProgressIfNeeded()
    }

    func processFrame() {
      var meanSq: Float = 0
      vDSP_measqv(ring, 1, &meanSq, vDSP_Length(Self.fftSize))
      let rms = Double(sqrt(max(0, meanSq)))

      vDSP_vmul(ring, 1, hann, 1, &windowed, 1, vDSP_Length(Self.fftSize))

      realp.withUnsafeMutableBufferPointer { rBuf in
        imagp.withUnsafeMutableBufferPointer { iBuf in
          var split = DSPSplitComplex(realp: rBuf.baseAddress!, imagp: iBuf.baseAddress!)
          windowed.withUnsafeBufferPointer { wBuf in
            wBuf.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { cPtr in
              vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(half))
            }
          }
          vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
        }
      }

      var flux = 0.0
      var bassEnergy = 0.0
      var totalEnergy = 0.0
      for k in 1..<half {
        let re = Double(realp[k]) * 0.5
        let im = Double(imagp[k]) * 0.5
        let power = re * re + im * im
        let mag = sqrt(power)
        totalEnergy += power
        if k >= Self.bassBinStart && k <= Self.bassBinEnd {
          bassEnergy += power
        }
        if hasPrevMag {
          let diff = mag - Double(prevMag[k])
          if diff > 0 { flux += diff }
        }
        prevMag[k] = Float(mag)
      }
      hasPrevMag = true

      let bass = totalEnergy > 1e-12 ? sqrt(bassEnergy / totalEnergy) * rms : 0.0
      let normFlux = flux / Double(half)

      bucketRmsSum += rms
      bucketFluxSum += normFlux
      bucketBassSum += bass
      bucketCount += 1
      if bucketCount >= Self.hopsPerBucket {
        flushBucket()
      }
    }

    while let sampleBuffer = output.copyNextSampleBuffer() {
      if isCancelled(taskId) {
        reader.cancelReading()
        return nil
      }
      guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
      var length = 0
      var dataPointer: UnsafeMutablePointer<Int8>?
      let status = CMBlockBufferGetDataPointer(
        blockBuffer,
        atOffset: 0,
        lengthAtOffsetOut: nil,
        totalLengthOut: &length,
        dataPointerOut: &dataPointer
      )
      guard status == kCMBlockBufferNoErr, let ptr = dataPointer, length > 0 else { continue }

      let count = length / MemoryLayout<Float>.size
      totalSamples += Int64(count)
      ptr.withMemoryRebound(to: Float.self, capacity: count) { floatPtr in
        for i in 0..<count {
          ring[ringCount] = floatPtr[i]
          ringCount += 1
          if ringCount == Self.fftSize {
            processFrame()
            let keep = Self.fftSize - Self.hopSize
            for k in 0..<keep {
              ring[k] = ring[k + Self.hopSize]
            }
            ringCount = keep
          }
        }
      }
    }

    if isCancelled(taskId) { return nil }
    flushBucket()
    guard !rmsList.isEmpty else { return nil }

    let decodedDurationMs = max(
      Int(Double(totalSamples) * 1000.0 / Self.targetSampleRate),
      rmsList.count * Self.bucketMs
    )
    return [
      "frameDurationMs": Self.bucketMs,
      "decodedDurationMs": decodedDurationMs,
      "rms": FlutterStandardTypedData(
        float32: rmsList.withUnsafeBufferPointer { Data(buffer: $0) }
      ),
      "flux": FlutterStandardTypedData(
        float32: fluxList.withUnsafeBufferPointer { Data(buffer: $0) }
      ),
      "bass": FlutterStandardTypedData(
        float32: bassList.withUnsafeBufferPointer { Data(buffer: $0) }
      ),
    ]
  }
}
