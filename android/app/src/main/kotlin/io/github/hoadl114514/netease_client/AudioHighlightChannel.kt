package io.github.hoadl114514.netease_client

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaCodecList
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.Process
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.nio.ByteOrder
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * 离线完整缓存或增量 `.part` 音频特征提取通道（Android MediaExtractor + 纯软件 MediaCodec）。
 *
 * - 独立于 just_audio 渲染链，显式选用纯软件解码器（避免与播放器的硬件/DSP 解码器冲突导致静音）。
 * - 在最低优先级单线程后台运行（并发上限 1），并周期性让出 CPU，优先保障播放流畅。
 * - 降采样到 22050 Hz 单声道，FFT 2048、hop 512，按 250ms 聚合 RMS / Spectral Flux / Bass。
 * - 解码期间每累计一段新特征即通过 `onProgress` 回调通知 Dart 层实时定位并展示高潮。
 * - 不经 MethodChannel 传原始 PCM，只返回紧凑的 FloatArray 特征数组和解码时长。
 */
class AudioHighlightChannel(messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, CHANNEL)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val executor = Executors.newSingleThreadExecutor { runnable ->
        Thread({
            Process.setThreadPriority(Process.THREAD_PRIORITY_LOWEST)
            runnable.run()
        }, "xmusic-highlight-audio").apply { isDaemon = true }
    }
    private val activeTaskId = AtomicInteger(-1)
    private val cancelledTasks = ConcurrentHashMap<Int, AtomicBoolean>()

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "extractFeatures" -> {
                val path = call.argument<String>("path")
                val taskId = call.argument<Int>("taskId") ?: -1
                val maxBytes = call.argument<Number>("maxBytes")?.toLong()
                if (path.isNullOrBlank() || taskId < 0) {
                    result.success(null)
                    return
                }
                // 取消此前正在排队或执行的任务，保证同时最多只有 1 个有效任务。
                val prevId = activeTaskId.getAndSet(taskId)
                if (prevId >= 0 && prevId != taskId) {
                    cancelledTasks[prevId]?.set(true)
                }
                val cancelFlag = AtomicBoolean(false)
                cancelledTasks[taskId] = cancelFlag

                executor.execute {
                    try {
                        val output = if (cancelFlag.get() || activeTaskId.get() != taskId) {
                            null
                        } else {
                            extract(path, taskId, maxBytes, cancelFlag)
                        }
                        mainHandler.post { result.success(output) }
                    } catch (_: Throwable) {
                        mainHandler.post { result.success(null) }
                    } finally {
                        cancelledTasks.remove(taskId)
                    }
                }
            }
            "cancel" -> {
                val taskId = call.argument<Int>("taskId") ?: -1
                if (taskId >= 0) {
                    cancelledTasks[taskId]?.set(true)
                    activeTaskId.compareAndSet(taskId, -1)
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    fun dispose() {
        val current = activeTaskId.getAndSet(-1)
        if (current >= 0) cancelledTasks[current]?.set(true)
        cancelledTasks.values.forEach { it.set(true) }
        cancelledTasks.clear()
        executor.shutdownNow()
        channel.setMethodCallHandler(null)
    }

    /**
     * 显式寻找支持 [mime] 的纯软件解码器（如 `c2.android.*` / `OMX.google.*`），
     * 绝不抢占硬件/DSP 解码器实例，防止导致正在播放的音频静音或卡顿。
     */
    private fun findSoftwareDecoderName(mime: String): String? {
        val list = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
        var fallback: String? = null
        for (info in list) {
            if (info.isEncoder) continue
            val supportsMime = info.supportedTypes.any { it.equals(mime, ignoreCase = true) }
            if (!supportsMime) continue
            val name = info.name
            val isSoft = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                info.isSoftwareOnly
            } else {
                name.startsWith("OMX.google.", ignoreCase = true) ||
                    name.startsWith("c2.android.", ignoreCase = true)
            }
            if (isSoft) {
                if (name.startsWith("c2.android.", ignoreCase = true) ||
                    name.startsWith("OMX.google.", ignoreCase = true)
                ) {
                    return name
                }
                if (fallback == null) fallback = name
            }
        }
        return fallback
    }

    private fun extract(
        filePath: String,
        taskId: Int,
        maxBytes: Long?,
        cancelled: AtomicBoolean,
    ): Map<String, Any>? {
        val file = File(filePath)
        val fileLen = file.length()
        if (!file.exists() || !file.isFile || fileLen <= 0L) return null

        val extractor = MediaExtractor()
        var fis: FileInputStream? = null
        var codec: MediaCodec? = null
        try {
            if (maxBytes != null && maxBytes > 0L && maxBytes < fileLen) {
                fis = FileInputStream(file)
                extractor.setDataSource(fis.fd, 0L, maxBytes)
            } else {
                extractor.setDataSource(filePath)
            }
            var trackIndex = -1
            var trackFormat: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val fmt = extractor.getTrackFormat(i)
                val mime = fmt.getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("audio/")) {
                    trackIndex = i
                    trackFormat = fmt
                    break
                }
            }
            if (trackIndex < 0 || trackFormat == null) return null
            val mime = trackFormat.getString(MediaFormat.KEY_MIME) ?: return null
            val decoderName = findSoftwareDecoderName(mime) ?: return null

            extractor.selectTrack(trackIndex)
            codec = MediaCodec.createByCodecName(decoderName)
            codec.configure(trackFormat, null, null, 0)
            codec.start()

            var sampleRate = trackFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            var channels = trackFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            var pcmEncoding = AudioFormat.ENCODING_PCM_16BIT
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N &&
                trackFormat.containsKey(MediaFormat.KEY_PCM_ENCODING)
            ) {
                pcmEncoding = trackFormat.getInteger(MediaFormat.KEY_PCM_ENCODING)
            }

            val accumulator = FeatureAccumulator { snapshot ->
                if (!cancelled.get() && activeTaskId.get() == taskId) {
                    val payload = HashMap<String, Any>(snapshot).apply {
                        put("taskId", taskId)
                    }
                    mainHandler.post {
                        if (!cancelled.get() && activeTaskId.get() == taskId) {
                            channel.invokeMethod("onProgress", payload)
                        }
                    }
                }
            }
            val bufferInfo = MediaCodec.BufferInfo()
            var inputEos = false
            var outputEos = false
            var decodedFramesTotal = 0L
            var decodedBuffers = 0

            // 线性重采样状态（源采样率 -> 22050 Hz）。
            var resamplePos = 0.0
            var prevSample = 0.0f
            var hasPrevSample = false

            while (!outputEos) {
                if (cancelled.get() || activeTaskId.get() != taskId) return null

                if (!inputEos) {
                    val inIdx = codec.dequeueInputBuffer(TIMEOUT_US)
                    if (inIdx >= 0) {
                        val inBuf = codec.getInputBuffer(inIdx)
                        if (inBuf != null) {
                            val read = extractor.readSampleData(inBuf, 0)
                            if (read < 0) {
                                codec.queueInputBuffer(
                                    inIdx,
                                    0,
                                    0,
                                    0L,
                                    MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                                )
                                inputEos = true
                            } else {
                                codec.queueInputBuffer(inIdx, 0, read, extractor.sampleTime, 0)
                                extractor.advance()
                            }
                        }
                    }
                }

                val outIdx = codec.dequeueOutputBuffer(bufferInfo, TIMEOUT_US)
                when {
                    outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        val outFmt = codec.outputFormat
                        if (outFmt.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                            sampleRate = outFmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        }
                        if (outFmt.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                            channels = outFmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                        }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N &&
                            outFmt.containsKey(MediaFormat.KEY_PCM_ENCODING)
                        ) {
                            pcmEncoding = outFmt.getInteger(MediaFormat.KEY_PCM_ENCODING)
                        }
                    }
                    outIdx >= 0 -> {
                        val outBuf = codec.getOutputBuffer(outIdx)
                        if (outBuf != null && bufferInfo.size > 0 && sampleRate > 0 && channels > 0) {
                            outBuf.position(bufferInfo.offset)
                            outBuf.limit(bufferInfo.offset + bufferInfo.size)
                            val chunk = outBuf.slice().order(ByteOrder.LITTLE_ENDIAN)

                            val isFloat = pcmEncoding == AudioFormat.ENCODING_PCM_FLOAT
                            val bytesPerSample = if (isFloat) 4 else 2
                            val frameBytes = bytesPerSample * channels
                            val frameCount = bufferInfo.size / frameBytes
                            decodedFramesTotal += frameCount

                            val step = sampleRate.toDouble() / TARGET_SAMPLE_RATE
                            for (f in 0 until frameCount) {
                                // 多声道混合：取算术平均与反相保护能量混合，避免纯反相声道完全抵消。
                                var sum = 0.0f
                                var sqSum = 0.0f
                                for (c in 0 until channels) {
                                    val s = if (isFloat) {
                                        chunk.float.coerceIn(-1.0f, 1.0f)
                                    } else {
                                        chunk.short / 32768.0f
                                    }
                                    sum += s
                                    sqSum += s * s
                                }
                                val avg = sum / channels
                                val mono = if (channels > 1 && kotlin.math.abs(avg) < 1e-4f && sqSum > 1e-6f) {
                                    sqrt(sqSum / channels)
                                } else {
                                    avg
                                }

                                if (!hasPrevSample) {
                                    prevSample = mono
                                    hasPrevSample = true
                                }
                                while (resamplePos < 1.0) {
                                    val t = resamplePos.toFloat()
                                    val sample = prevSample + (mono - prevSample) * t
                                    accumulator.pushSample(sample)
                                    resamplePos += step
                                }
                                resamplePos -= 1.0
                                prevSample = mono
                            }
                        }
                        codec.releaseOutputBuffer(outIdx, false)
                        decodedBuffers++
                        if ((decodedBuffers and 31) == 0) Thread.yield()
                        if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                            outputEos = true
                        }
                    }
                }
            }

            if (cancelled.get() || activeTaskId.get() != taskId) return null
            val decodedDurationMs = if (sampleRate > 0) {
                ((decodedFramesTotal * 1000L) / sampleRate).toInt()
            } else {
                0
            }
            return accumulator.finish(decodedDurationMs)
        } finally {
            try {
                codec?.stop()
            } catch (_: Throwable) {
            }
            try {
                codec?.release()
            } catch (_: Throwable) {
            }
            try {
                extractor.release()
            } catch (_: Throwable) {
            }
            try {
                fis?.close()
            } catch (_: Throwable) {
            }
        }
    }

    private class FeatureAccumulator(
        private val onProgress: ((Map<String, Any>) -> Unit)? = null,
    ) {
        private val ring = FloatArray(FFT_SIZE)
        private var ringCount = 0

        private val real = FloatArray(FFT_SIZE)
        private val imag = FloatArray(FFT_SIZE)
        private val prevMag = FloatArray(FFT_SIZE / 2 + 1)
        private var hasPrevMag = false

        // 250ms 桶聚合器
        private var bucketRmsSum = 0.0
        private var bucketFluxSum = 0.0
        private var bucketBassSum = 0.0
        private var bucketCount = 0

        private val rmsList = ArrayList<Float>(1024)
        private val fluxList = ArrayList<Float>(1024)
        private val bassList = ArrayList<Float>(1024)
        private var lastEmittedBuckets = 0

        fun pushSample(sample: Float) {
            ring[ringCount++] = sample
            if (ringCount == FFT_SIZE) {
                processFftFrame()
                System.arraycopy(ring, HOP_SIZE, ring, 0, FFT_SIZE - HOP_SIZE)
                ringCount = FFT_SIZE - HOP_SIZE
            }
        }

        private fun processFftFrame() {
            var energy = 0.0
            for (i in 0 until FFT_SIZE) {
                val s = ring[i]
                energy += s * s
                real[i] = s * HANN[i]
                imag[i] = 0.0f
            }
            val rms = sqrt(energy / FFT_SIZE)

            fft(real, imag)

            val half = FFT_SIZE / 2
            var flux = 0.0
            var bassEnergy = 0.0
            var totalEnergy = 0.0
            for (k in 1..half) {
                val re = real[k].toDouble()
                val im = imag[k].toDouble()
                val mag = sqrt(re * re + im * im)
                val power = re * re + im * im
                totalEnergy += power
                if (k in BASS_BIN_START..BASS_BIN_END) {
                    bassEnergy += power
                }
                if (hasPrevMag) {
                    val diff = mag - prevMag[k]
                    if (diff > 0.0) flux += diff
                }
                prevMag[k] = mag.toFloat()
            }
            hasPrevMag = true

            val bass = if (totalEnergy > 1e-12) sqrt(bassEnergy / totalEnergy) * rms else 0.0
            val normFlux = flux / half

            bucketRmsSum += rms
            bucketFluxSum += normFlux
            bucketBassSum += bass
            bucketCount++

            if (bucketCount >= HOPS_PER_BUCKET) {
                flushBucket()
            }
        }

        private fun flushBucket() {
            if (bucketCount <= 0) return
            rmsList.add((bucketRmsSum / bucketCount).toFloat())
            fluxList.add((bucketFluxSum / bucketCount).toFloat())
            bassList.add((bucketBassSum / bucketCount).toFloat())
            bucketRmsSum = 0.0
            bucketFluxSum = 0.0
            bucketBassSum = 0.0
            bucketCount = 0
            emitProgressIfNeeded()
        }

        private fun emitProgressIfNeeded() {
            val cb = onProgress ?: return
            val count = rmsList.size
            if (count < PROGRESS_MIN_BUCKETS || count - lastEmittedBuckets < PROGRESS_STEP_BUCKETS) {
                return
            }
            lastEmittedBuckets = count
            cb(
                mapOf(
                    "frameDurationMs" to BUCKET_MS,
                    "decodedDurationMs" to count * BUCKET_MS,
                    "rms" to rmsList.toFloatArray(),
                    "flux" to fluxList.toFloatArray(),
                    "bass" to bassList.toFloatArray(),
                ),
            )
        }

        fun finish(decodedDurationMs: Int): Map<String, Any>? {
            if (bucketCount > 0) flushBucket()
            if (rmsList.isEmpty()) return null
            return mapOf(
                "frameDurationMs" to BUCKET_MS,
                "decodedDurationMs" to max(decodedDurationMs, rmsList.size * BUCKET_MS),
                "rms" to rmsList.toFloatArray(),
                "flux" to fluxList.toFloatArray(),
                "bass" to bassList.toFloatArray(),
            )
        }
    }

    private companion object {
        const val CHANNEL = "netease_client/audio_highlight"
        const val TIMEOUT_US = 10_000L
        const val TARGET_SAMPLE_RATE = 22050
        const val FFT_SIZE = 2048
        const val HOP_SIZE = 512
        const val BUCKET_MS = 250
        // 22050 / 512 ≈ 43.066 hops/s -> 每 250ms 约 11 个 hop。
        const val HOPS_PER_BUCKET = 11
        // 至少解码 24 秒（96 帧）后开始增量上报，此后每新增约 12 秒（48 帧）上报一次。
        const val PROGRESS_MIN_BUCKETS = 96
        const val PROGRESS_STEP_BUCKETS = 48
        // 20 Hz .. 250 Hz 对应的 FFT bin（df = 22050 / 2048 ≈ 10.77 Hz）。
        const val BASS_BIN_START = 2
        const val BASS_BIN_END = 24

        val HANN = FloatArray(FFT_SIZE) { i ->
            (0.5 * (1.0 - cos(2.0 * PI * i / (FFT_SIZE - 1)))).toFloat()
        }

        fun fft(real: FloatArray, imag: FloatArray) {
            val n = real.size
            var j = 0
            for (i in 1 until n) {
                var bit = n shr 1
                while (j and bit != 0) {
                    j = j xor bit
                    bit = bit shr 1
                }
                j = j xor bit
                if (i < j) {
                    val tr = real[i]
                    real[i] = real[j]
                    real[j] = tr
                    val ti = imag[i]
                    imag[i] = imag[j]
                    imag[j] = ti
                }
            }

            var len = 2
            while (len <= n) {
                val half = len shr 1
                val ang = -2.0 * PI / len
                val wLenRe = cos(ang)
                val wLenIm = sin(ang)
                var i = 0
                while (i < n) {
                    var wRe = 1.0
                    var wIm = 0.0
                    for (k in 0 until half) {
                        val uRe = real[i + k].toDouble()
                        val uIm = imag[i + k].toDouble()
                        val vRe = real[i + k + half] * wRe - imag[i + k + half] * wIm
                        val vIm = real[i + k + half] * wIm + imag[i + k + half] * wRe
                        real[i + k] = (uRe + vRe).toFloat()
                        imag[i + k] = (uIm + vIm).toFloat()
                        real[i + k + half] = (uRe - vRe).toFloat()
                        imag[i + k + half] = (uIm - vIm).toFloat()
                        val nextRe = wRe * wLenRe - wIm * wLenIm
                        wIm = wRe * wLenIm + wIm * wLenRe
                        wRe = nextRe
                    }
                    i += len
                }
                len = len shl 1
            }
        }
    }
}
