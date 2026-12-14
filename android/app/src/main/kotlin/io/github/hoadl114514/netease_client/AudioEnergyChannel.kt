package io.github.hoadl114514.netease_client

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.Executors
import kotlin.math.min
import kotlin.math.sqrt

/**
 * 轻量级音频能量包络提取（用于歌曲高潮 / 副歌多模态分析）。
 *
 * 在整首歌时间轴上均匀抽样 [bins] 个时间点，每个点通过 MediaExtractor + MediaCodec
 * 仅解码少量 PCM 帧计算 RMS 响度，单首歌曲通常在 100~250ms 内完成，不产生额外网络流量。
 */
class AudioEnergyChannel(messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, CHANNEL)
    private val executor = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "extractEnvelope" -> {
                    val path = call.argument<String>("path")
                    val bins = (call.argument<Int>("bins") ?: DEFAULT_BINS).coerceIn(24, 180)
                    if (path.isNullOrBlank()) {
                        result.success(null)
                        return@setMethodCallHandler
                    }
                    executor.execute {
                        val payload = try {
                            extractEnvelope(path, bins)
                        } catch (_: Throwable) {
                            null
                        }
                        main.post { result.success(payload) }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun extractEnvelope(path: String, bins: Int): Map<String, Any>? {
        val file = File(path)
        if (!file.isFile || file.length() <= 0L) return null

        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            extractor.setDataSource(path)
            var trackIndex = -1
            var format: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val f = extractor.getTrackFormat(i)
                val mime = f.getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("audio/")) {
                    trackIndex = i
                    format = f
                    break
                }
            }
            if (trackIndex < 0 || format == null) return null
            val mime = format.getString(MediaFormat.KEY_MIME) ?: return null
            val durationUs = if (format.containsKey(MediaFormat.KEY_DURATION)) {
                format.getLong(MediaFormat.KEY_DURATION)
            } else {
                0L
            }
            if (durationUs < MIN_DURATION_US) return null

            extractor.selectTrack(trackIndex)
            val decoder = MediaCodec.createDecoderByType(mime)
            codec = decoder
            decoder.configure(format, null, null, 0)
            decoder.start()

            var pcmEncoding = AudioFormat.ENCODING_PCM_16BIT
            val info = MediaCodec.BufferInfo()
            val raw = DoubleArray(bins)
            var nonZero = 0

            for (b in 0 until bins) {
                val targetUs = ((b + 0.5) * durationUs / bins).toLong().coerceIn(0L, durationUs - 1L)
                extractor.seekTo(targetUs, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
                decoder.flush()

                var sumSq = 0.0
                var samples = 0
                var fed = 0
                var drained = 0
                var inputDone = false

                while (drained < FRAMES_PER_BIN && (fed < MAX_INPUT_PACKETS || drained == 0)) {
                    if (!inputDone && fed < MAX_INPUT_PACKETS) {
                        val inIdx = decoder.dequeueInputBuffer(TIMEOUT_US)
                        if (inIdx >= 0) {
                            val inBuf = decoder.getInputBuffer(inIdx)
                            if (inBuf != null) {
                                val size = extractor.readSampleData(inBuf, 0)
                                if (size < 0) {
                                    decoder.queueInputBuffer(
                                        inIdx,
                                        0,
                                        0,
                                        0L,
                                        MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                                    )
                                    inputDone = true
                                } else {
                                    decoder.queueInputBuffer(
                                        inIdx,
                                        0,
                                        size,
                                        extractor.sampleTime.coerceAtLeast(0L),
                                        0,
                                    )
                                    extractor.advance()
                                    fed++
                                }
                            }
                        }
                    }

                    val outIdx = decoder.dequeueOutputBuffer(info, TIMEOUT_US)
                    if (outIdx >= 0) {
                        val outBuf = decoder.getOutputBuffer(outIdx)
                        if (outBuf != null && info.size > 0) {
                            val acc = accumulateSquares(outBuf, info.offset, info.size, pcmEncoding)
                            sumSq += acc.first
                            samples += acc.second
                            drained++
                        }
                        decoder.releaseOutputBuffer(outIdx, false)
                        if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) break
                    } else if (outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        val outFmt = decoder.outputFormat
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N &&
                            outFmt.containsKey(MediaFormat.KEY_PCM_ENCODING)
                        ) {
                            pcmEncoding = outFmt.getInteger(MediaFormat.KEY_PCM_ENCODING)
                        }
                    } else if (outIdx == MediaCodec.INFO_TRY_AGAIN_LATER) {
                        if (inputDone || fed >= MAX_INPUT_PACKETS) break
                    }
                }

                if (samples > 0) {
                    val rms = sqrt(sumSq / samples)
                    raw[b] = rms
                    if (rms > 1e-6) nonZero++
                }
            }

            if (nonZero < bins / 3) return null

            // 3 点平滑滤波，抑制单帧瞬态鼓点干扰。
            val smoothed = DoubleArray(bins)
            for (i in 0 until bins) {
                val prev = raw[(i - 1).coerceAtLeast(0)]
                val cur = raw[i]
                val next = raw[(i + 1).coerceAtMost(bins - 1)]
                smoothed[i] = prev * 0.25 + cur * 0.5 + next * 0.25
            }

            // 稳健分位归一化（p10 -> 0, p95 -> 1），避免静音段或爆音拉偏量程。
            val sorted = smoothed.sortedArray()
            val low = sorted[(bins * 0.10).toInt().coerceIn(0, bins - 1)]
            val high = sorted[(bins * 0.95).toInt().coerceIn(0, bins - 1)]
            val span = high - low
            if (span <= 1e-6) return null

            val normalized = List(bins) { i ->
                ((smoothed[i] - low) / span).coerceIn(0.0, 1.0)
            }
            return mapOf(
                "durationMs" to (durationUs / 1000L),
                "bins" to normalized,
            )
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
        }
    }

    private fun accumulateSquares(
        buffer: ByteBuffer,
        offset: Int,
        size: Int,
        encoding: Int,
    ): Pair<Double, Int> {
        val dup = buffer.duplicate().order(ByteOrder.LITTLE_ENDIAN)
        val end = min(offset + size, dup.capacity())
        if (end <= offset) return Pair(0.0, 0)
        dup.position(offset)
        dup.limit(end)

        var sumSq = 0.0
        var count = 0
        when (encoding) {
            AudioFormat.ENCODING_PCM_FLOAT -> {
                while (dup.remaining() >= 4) {
                    val v = dup.float.toDouble().coerceIn(-1.0, 1.0)
                    sumSq += v * v
                    count++
                }
            }
            AudioFormat.ENCODING_PCM_8BIT -> {
                while (dup.remaining() >= 1) {
                    val v = ((dup.get().toInt() and 0xFF) - 128) / 128.0
                    sumSq += v * v
                    count++
                }
            }
            else -> {
                // 默认按 16-bit signed little-endian PCM 处理。
                while (dup.remaining() >= 2) {
                    val v = dup.short.toDouble() / 32768.0
                    sumSq += v * v
                    count++
                }
            }
        }
        return Pair(sumSq, count)
    }

    companion object {
        const val CHANNEL = "netease_client/audio_energy"
        private const val DEFAULT_BINS = 96
        private const val MIN_DURATION_US = 15_000_000L
        private const val TIMEOUT_US = 10_000L
        private const val FRAMES_PER_BIN = 2
        private const val MAX_INPUT_PACKETS = 5
    }
}
