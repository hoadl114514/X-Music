package io.github.hoadl114514.netease_client

import android.annotation.TargetApi
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaDataSource
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.os.SystemClock
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.RandomAccessFile
import java.nio.ByteOrder
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.pow
import kotlin.math.sqrt

// 独立解码缓存文件（支持完整文件与正在写入的 .part 流式追尾解码），不占用播放器的音频输出链路。
object HighlightChannel {
    private val worker = Executors.newSingleThreadExecutor()
    private val generation = AtomicInteger()
    private val main = Handler(Looper.getMainLooper())
    @Volatile private var activeStream: TailingDataSource? = null

    fun register(messenger: BinaryMessenger) {
        val channel = MethodChannel(messenger, "x_music/highlights")
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "cancel" -> {
                    generation.incrementAndGet()
                    activeStream?.abort()
                    activeStream = null
                    result.success(null)
                }
                "endStream" -> {
                    val args = call.arguments as? Map<*, *>
                    val streamId = (args?.get("id") as? Number)?.toInt()
                    val current = activeStream
                    if (current != null && (streamId == null || current.streamId == streamId)) {
                        current.finish()
                    }
                    result.success(null)
                }
                "startStream" -> {
                    val args = call.arguments as? Map<*, *>
                    val streamId = (args?.get("id") as? Number)?.toInt()
                    val partPath = args?.get("partPath") as? String
                    if (streamId == null || partPath == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
                        result.success(null)
                        return@setMethodCallHandler
                    }
                    val finalPath = (args["finalPath"] as? String) ?: partPath
                    val total = (args["total"] as? Number)?.toLong() ?: 0L
                    val id = generation.incrementAndGet()
                    activeStream?.abort()
                    val source = TailingDataSource(
                        genId = id,
                        streamId = streamId,
                        partFile = File(partPath),
                        finalFile = File(finalPath),
                        totalBytes = total,
                        generation = generation,
                    )
                    activeStream = source
                    result.success(null)
                    worker.execute {
                        Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
                        decodeStream(channel, source, id)
                    }
                }
                "spectrum" -> {
                    val id = generation.incrementAndGet()
                    activeStream?.abort()
                    activeStream = null
                    val path = call.arguments as String
                    worker.execute {
                        Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
                        val values = runCatching { decode(path, id) }.getOrNull()
                        main.post { result.success(values) }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun decode(path: String, id: Int): FloatArray? {
        if (id != generation.get()) return null
        val extractor = MediaExtractor()
        try {
            FileInputStream(path).use { extractor.setDataSource(it.fd) }
            val track = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: return null
            extractor.selectTrack(track)
            val format = extractor.getTrackFormat(track)
            val codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            try {
                codec.configure(format, null, null, 0)
                codec.start()
                return measure(extractor, codec, id)
            } finally {
                codec.release()
            }
        } finally {
            extractor.release()
        }
    }

    @TargetApi(Build.VERSION_CODES.M)
    private fun decodeStream(channel: MethodChannel, source: TailingDataSource, id: Int) {
        if (id != generation.get() || Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        val extractor = MediaExtractor()
        var emitted = false
        try {
            source.use { ds ->
                extractor.setDataSource(ds)
                val track = (0 until extractor.trackCount).firstOrNull {
                    extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
                } ?: return
                extractor.selectTrack(track)
                val format = extractor.getTrackFormat(track)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: return
                val codec = MediaCodec.createDecoderByType(mime)
                try {
                    codec.configure(format, null, null, 0)
                    codec.start()
                    measureStream(extractor, codec, ds, id) { chunk, done, complete ->
                        emitted = true
                        main.post {
                            if (id == generation.get()) {
                                channel.invokeMethod(
                                    "onSpectrumChunk",
                                    mapOf(
                                        "id" to ds.streamId,
                                        "data" to chunk,
                                        "done" to done,
                                        "complete" to complete,
                                    ),
                                )
                            }
                        }
                    }
                } finally {
                    runCatching { codec.stop() }
                    codec.release()
                }
            }
        } catch (_: Throwable) {
            if (emitted && id == generation.get()) {
                main.post {
                    if (id == generation.get()) {
                        channel.invokeMethod(
                            "onSpectrumChunk",
                            mapOf(
                                "id" to source.streamId,
                                "data" to FloatArray(0),
                                "done" to true,
                                "complete" to false,
                            ),
                        )
                    }
                }
            }
        } finally {
            if (activeStream === source) activeStream = null
            runCatching { extractor.release() }
        }
    }

    private fun measure(src: MediaExtractor, codec: MediaCodec, id: Int): FloatArray? {
        val info = MediaCodec.BufferInfo()
        var spectrum: Spectrum? = null
        var eof = false
        val deadline = SystemClock.elapsedRealtime() + 60000
        while (generation.get() == id && SystemClock.elapsedRealtime() < deadline) {
            if (!eof) {
                val input = codec.dequeueInputBuffer(2000)
                if (input >= 0) {
                    val size = src.readSampleData(codec.getInputBuffer(input)!!, 0)
                    if (size < 0) {
                        codec.queueInputBuffer(input, 0, 0, 0L, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                        eof = true
                    } else {
                        codec.queueInputBuffer(input, 0, size, src.sampleTime, 0)
                        src.advance()
                    }
                }
            }
            val index = codec.dequeueOutputBuffer(info, 2000)
            if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                val output = codec.outputFormat
                if (output.containsKey("pcm-encoding") &&
                    output.getInteger("pcm-encoding") != AudioFormat.ENCODING_PCM_16BIT) return null
                val rate = output.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                val channels = output.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                val current = spectrum
                if (current == null) {
                    spectrum = Spectrum(rate, channels)
                } else if (rate != current.rate || channels != current.channels) return null
            }
            if (index < 0) continue
            if (info.size > 0) {
                val target = spectrum ?: return null
                val pcm = codec.getOutputBuffer(index)!!.order(ByteOrder.nativeOrder()).asShortBuffer()
                while (pcm.hasRemaining()) target.add(pcm.get())
            }
            codec.releaseOutputBuffer(index, false)
            if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) return spectrum?.result()
        }
        return null
    }

    private fun measureStream(
        src: MediaExtractor,
        codec: MediaCodec,
        dataSource: TailingDataSource,
        id: Int,
        onChunk: (FloatArray, Boolean, Boolean) -> Unit,
    ) {
        val info = MediaCodec.BufferInfo()
        var spectrum: Spectrum? = null
        var eof = false
        var idleDeadline = SystemClock.elapsedRealtime() + 90_000L
        while (generation.get() == id && !dataSource.isAborted && SystemClock.elapsedRealtime() < idleDeadline) {
            if (!eof) {
                val input = codec.dequeueInputBuffer(2000)
                if (input >= 0) {
                    val size = src.readSampleData(codec.getInputBuffer(input)!!, 0)
                    if (size < 0) {
                        codec.queueInputBuffer(input, 0, 0, 0L, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                        eof = true
                    } else {
                        codec.queueInputBuffer(input, 0, size, src.sampleTime, 0)
                        src.advance()
                        idleDeadline = SystemClock.elapsedRealtime() + 90_000L
                    }
                }
            }
            val index = codec.dequeueOutputBuffer(info, 2000)
            if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                val output = codec.outputFormat
                if (output.containsKey("pcm-encoding") &&
                    output.getInteger("pcm-encoding") != AudioFormat.ENCODING_PCM_16BIT
                ) {
                    return
                }
                val rate = output.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                val channels = output.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                val current = spectrum
                if (current == null) {
                    spectrum = Spectrum(rate, channels)
                } else if (rate != current.rate || channels != current.channels) {
                    return
                }
            }
            if (index < 0) continue
            if (info.size > 0) {
                val target = spectrum ?: run {
                    codec.releaseOutputBuffer(index, false)
                    return
                }
                val pcm = codec.getOutputBuffer(index)!!.order(ByteOrder.nativeOrder()).asShortBuffer()
                while (pcm.hasRemaining() && !target.isFull) target.add(pcm.get())
                idleDeadline = SystemClock.elapsedRealtime() + 90_000L
                val chunk = target.drainChunk(32)
                if (chunk != null) onChunk(chunk, false, false)
                if (target.isFull) {
                    codec.releaseOutputBuffer(index, false)
                    onChunk(target.drainRemaining(), true, false)
                    return
                }
            }
            codec.releaseOutputBuffer(index, false)
            if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                val tail = spectrum?.drainRemaining() ?: FloatArray(0)
                onChunk(tail, true, dataSource.reachedFullLength())
                return
            }
        }
    }
}

// 追尾读取正在追加的 .part 文件；即使下载完成时 .part 被原子改名为正式文件，已打开的文件描述符仍继续读完同一 inode。
@TargetApi(Build.VERSION_CODES.M)
private class TailingDataSource(
    private val genId: Int,
    val streamId: Int,
    private val partFile: File,
    private val finalFile: File,
    private val totalBytes: Long,
    private val generation: AtomicInteger,
) : MediaDataSource() {
    private val lock = Object()
    private var raf: RandomAccessFile? = null
    @Volatile private var finished = false
    @Volatile var isAborted = false
        private set
    @Volatile private var maxObservedLength = 0L

    fun finish() {
        synchronized(lock) {
            finished = true
            lock.notifyAll()
        }
    }

    fun abort() {
        synchronized(lock) {
            isAborted = true
            lock.notifyAll()
        }
    }

    fun reachedFullLength(): Boolean =
        (totalBytes > 0L && maxObservedLength >= totalBytes) || finalFile.exists()

    private fun openIfNeeded(): RandomAccessFile? {
        raf?.let { return it }
        val target = when {
            finalFile.exists() -> finalFile
            partFile.exists() -> partFile
            else -> return null
        }
        return runCatching { RandomAccessFile(target, "r") }.getOrNull()?.also { raf = it }
    }

    override fun getSize(): Long = if (totalBytes > 0L) totalBytes else -1L

    override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
        if (position < 0L || (totalBytes > 0L && position >= totalBytes)) return -1
        if (size == 0) return 0
        val cap = if (totalBytes > 0L) minOf(totalBytes, position + size) else position + size
        val waitDeadline = SystemClock.elapsedRealtime() + 90_000L
        var file: RandomAccessFile? = null
        while (!isAborted && generation.get() == genId) {
            file = openIfNeeded()
            val available = runCatching { file?.length() ?: 0L }.getOrDefault(0L)
            if (available > maxObservedLength) maxObservedLength = available
            val filesGone = file == null && !partFile.exists() && !finalFile.exists()
            if (filesGone) return -1
            val done = finished || (totalBytes > 0L && available >= totalBytes) || finalFile.exists()
            if (available >= cap || (done && available > position)) break
            if (done && available <= position) return -1
            if (SystemClock.elapsedRealtime() >= waitDeadline) return -1
            synchronized(lock) {
                if (!isAborted && !finished && generation.get() == genId) {
                    lock.wait(40L)
                }
            }
        }
        if (isAborted || generation.get() != genId) return -1
        val active = file ?: openIfNeeded() ?: return -1
        val available = runCatching { active.length() }.getOrDefault(0L)
        if (available > maxObservedLength) maxObservedLength = available
        if (available <= position) return -1
        val toRead = minOf(size.toLong(), minOf(cap, available) - position).toInt()
        if (toRead <= 0) return -1
        return synchronized(this) {
            active.seek(position)
            var readTotal = 0
            while (readTotal < toRead) {
                val n = active.read(buffer, offset + readTotal, toRead - readTotal)
                if (n <= 0) break
                readTotal += n
            }
            if (readTotal == 0) -1 else readTotal
        }
    }

    override fun close() {
        abort()
        synchronized(this) {
            runCatching { raf?.close() }
            raf = null
        }
    }
}

// 与 iOS 共用帧格式：每 250 ms 取能量最大的声道，避免反相信号抵消。
// 对帧中央 2048 点做 Hann 加窗，用 Goertzel 直接测量 60 个半音频率。
private class Spectrum(val rate: Int, val channels: Int) {
    init {
        require(rate in 12000..384000 && channels in 1..8)
    }

    private val step = rate / 12000
    private val length = (rate + 3) / 4
    private val samples = ShortArray(length * channels)
    private val power = DoubleArray(channels)
    private val window = DoubleArray(2048) { 0.5 - 0.5 * cos(2 * PI * it / 2047) }
    private val signal = DoubleArray(2048)
    private val coefficients = DoubleArray(60) {
        2 * cos(2 * PI * 440 * 2.0.pow((it - 21) / 12.0) * step / rate)
    }
    private var output = FloatArray(61 * 1024)
    private var frames = 0
    private var emittedFrames = 0
    private var used = 0
    private fun frameSize() = ((frames + 1) * rate / 4 - frames * rate / 4) * channels

    val isFull: Boolean get() = frames >= 4800

    fun add(value: Short) {
        if (frames >= 4800) return
        val x = value / 32768.0
        power[used % channels] += x * x
        samples[used++] = value
        if (used < frameSize()) return
        val offset = frames * 61
        if (offset == output.size) output = output.copyOf(output.size * 2)
        output[offset] = (power.sum() / used).toFloat()
        val channel = power.indices.maxByOrNull { power[it] } ?: 0
        var pos = (used / channels - step * 2048) / 2 * channels + channel
        for (i in signal.indices) {
            var sum = 0
            repeat(step) {
                sum += samples[pos].toInt()
                pos += channels
            }
            signal[i] = window[i] * sum / (32768.0 * step)
        }
        for (k in coefficients.indices) {
            val coefficient = coefficients[k]
            var a = 0.0
            var b = 0.0
            for (v in signal) {
                val next = v + coefficient * a - b
                b = a
                a = next
            }
            val magnitude = sqrt(maxOf(0.0, a * a + b * b - coefficient * a * b))
            output[offset + k + 1] = (magnitude / 1024).toFloat()
        }
        frames++
        used = 0
        power.fill(0.0)
    }

    fun drainChunk(minFrames: Int): FloatArray? {
        if (frames - emittedFrames < minFrames) return null
        val chunk = output.copyOfRange(emittedFrames * 61, frames * 61)
        emittedFrames = frames
        return chunk
    }

    fun drainRemaining(): FloatArray {
        if (frames <= emittedFrames) return FloatArray(0)
        val chunk = output.copyOfRange(emittedFrames * 61, frames * 61)
        emittedFrames = frames
        return chunk
    }

    fun result() = output.copyOf(frames * 61)
}
