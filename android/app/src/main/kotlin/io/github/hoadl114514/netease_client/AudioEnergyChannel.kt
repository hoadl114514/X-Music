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
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.min
import kotlin.math.sqrt

/**
 * 轻量级多频段音频特征包络提取（用于歌曲高潮 / 副歌自相似矩阵与多模态分析）。
 *
 * 默认每 500 ms 取一个样本，限制长音频的解码次数。时间轴由本地文件时长决定。
 */
class AudioEnergyChannel(messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, CHANNEL)
    private val executor = Executors.newSingleThreadExecutor()
    private val generation = AtomicInteger()
    private val main = Handler(Looper.getMainLooper())

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "extractEnvelope" -> {
                    val path = call.argument<String>("path")
                    val bins = call.argument<Int>("bins")
                    if (path.isNullOrBlank()) {
                        result.success(null)
                        return@setMethodCallHandler
                    }
                    val request = generation.incrementAndGet()
                    executor.execute {
                        val payload = try {
                            extractEnvelope(path, bins, request)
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

    private fun extractEnvelope(path: String, requestedBins: Int?, request: Int): Map<String, Any>? {
        if (generation.get() != request) return null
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

            val bins = (requestedBins ?: ((durationUs + STEP_US - 1) / STEP_US).toInt())
                .coerceIn(24, 900)
            extractor.selectTrack(trackIndex)
            val decoder = MediaCodec.createDecoderByType(mime)
            codec = decoder
            decoder.configure(format, null, null, 0)
            decoder.start()

            var pcmEncoding = AudioFormat.ENCODING_PCM_16BIT
            val info = MediaCodec.BufferInfo()
            val rawRms = DoubleArray(bins)
            val rawLow = DoubleArray(bins)
            val rawMid = DoubleArray(bins)
            val rawHigh = DoubleArray(bins)
            var channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
            var pitch = PitchProfile(format.getInteger(MediaFormat.KEY_SAMPLE_RATE))
            val mfcc = DoubleArray(MelCepstrum.DIM * bins)
            val chroma = DoubleArray(12 * bins)
            var nonZero = 0

            for (b in 0 until bins) {
                // 频繁切歌时，及时释放旧解码器，避免新歌在队列里等待。
                if (generation.get() != request) return null
                val targetUs = ((b + 0.5) * durationUs / bins).toLong().coerceIn(0L, durationUs - 1L)
                extractor.seekTo(targetUs, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
                decoder.flush()

                val acc = BandAccumulator()
                var fed = 0
                var drained = 0
                var inputDone = false

                var attempts = 0
                while (drained < FRAMES_PER_BIN && attempts++ < MAX_INPUT_PACKETS * 3) {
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

                    // 优先填充解码器，避免每个输入包都阻塞等待输出。
                    val waitUs = if (!inputDone && fed < MAX_INPUT_PACKETS) 0L else TIMEOUT_US
                    val outIdx = decoder.dequeueOutputBuffer(info, waitUs)
                    if (outIdx >= 0) {
                        val outBuf = decoder.getOutputBuffer(outIdx)
                        if (outBuf != null && info.size > 0) {
                            accumulateBands(outBuf, info.offset, info.size, pcmEncoding, acc, channels, pitch)
                            drained++
                        }
                        decoder.releaseOutputBuffer(outIdx, false)
                        if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) break
                    } else if (outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        val outFmt = decoder.outputFormat
                        channels = outFmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
                        pitch = PitchProfile(outFmt.getInteger(MediaFormat.KEY_SAMPLE_RATE))
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N &&
                            outFmt.containsKey(MediaFormat.KEY_PCM_ENCODING)
                        ) {
                            pcmEncoding = outFmt.getInteger(MediaFormat.KEY_PCM_ENCODING)
                        }
                    } else if (outIdx == MediaCodec.INFO_TRY_AGAIN_LATER) {
                        if (inputDone || fed >= MAX_INPUT_PACKETS) break
                    }
                }

                pitch.timbre().copyInto(mfcc, b * MelCepstrum.DIM)
                pitch.finish().copyInto(chroma, b * 12)
                if (acc.samples > 0) {
                    val rms = sqrt(acc.sumSq / acc.samples)
                    rawRms[b] = rms
                    rawLow[b] = sqrt(acc.sumLowSq / acc.samples)
                    rawMid[b] = sqrt(acc.sumMidSq / acc.samples)
                    rawHigh[b] = sqrt(acc.sumHighSq / acc.samples)
                    if (rms > 1e-6) nonZero++
                }
            }

            if (nonZero < bins / 3) return null

            val normalizedRms = smoothAndNormalize(rawRms) ?: List(bins) { 0.5 }
            val payload = mutableMapOf<String, Any>(
                "durationMs" to (durationUs / 1000L),
                "bins" to normalizedRms,
                "mfcc" to mfcc,
            )
            if (chroma.any { it > 0.0 }) payload["chroma"] = chroma
            smoothAndNormalize(rawLow)?.let { payload["low"] = it }
            smoothAndNormalize(rawMid)?.let { payload["mid"] = it }
            smoothAndNormalize(rawHigh)?.let { payload["high"] = it }
            return payload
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

    private fun smoothAndNormalize(raw: DoubleArray): List<Double>? {
        val bins = raw.size
        if (bins == 0) return null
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
        return List(bins) { i ->
            ((smoothed[i] - low) / span).coerceIn(0.0, 1.0)
        }
    }

    private class BandAccumulator {
        var sumSq = 0.0
        var sumLowSq = 0.0
        var sumMidSq = 0.0
        var sumHighSq = 0.0
        var lp = 0.0
        var prev = 0.0
        var samples = 0

        fun add(v: Double) {
            sumSq += v * v
            lp += 0.12 * (v - lp)
            val hp = (v - prev) * 0.5
            val mid = v - lp - hp
            prev = v
            sumLowSq += lp * lp
            sumMidSq += mid * mid
            sumHighSq += hp * hp
            samples++
        }
    }

    private fun accumulateBands(
        buffer: ByteBuffer,
        offset: Int,
        size: Int,
        encoding: Int,
        acc: BandAccumulator,
        channels: Int,
        pitch: PitchProfile,
    ) {
        val dup = buffer.duplicate().order(ByteOrder.LITTLE_ENDIAN)
        val end = min(offset + size, dup.capacity())
        if (end <= offset) return
        dup.position(offset)
        dup.limit(end)

        val bytes = when (encoding) {
            AudioFormat.ENCODING_PCM_FLOAT -> 4
            AudioFormat.ENCODING_PCM_8BIT -> 1
            else -> 2
        }
        // Downmix before filtering: adjacent interleaved samples may be different channels.
        while (dup.remaining() >= bytes * channels) {
            var mono = 0.0
            repeat(channels) {
                mono += when (bytes) {
                    4 -> dup.float.toDouble().coerceIn(-1.0, 1.0)
                    1 -> ((dup.get().toInt() and 0xFF) - 128) / 128.0
                    else -> dup.short.toDouble() / 32768.0
                }
            }
            mono /= channels
            acc.add(mono)
            pitch.add(mono)
        }
    }

    companion object {
        const val CHANNEL = "netease_client/audio_energy"
        private const val STEP_US = 500_000L
        private const val MIN_DURATION_US = 15_000_000L
        private const val TIMEOUT_US = 10_000L
        private const val FRAMES_PER_BIN = 4
        private const val MAX_INPUT_PACKETS = 8
    }
}
