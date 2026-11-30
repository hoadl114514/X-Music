package io.github.hoadl114514.netease_client

import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioPlaybackCaptureConfiguration
import android.media.AudioRecord
import android.media.MediaRecorder
import android.media.projection.MediaProjection
import android.os.Build
import androidx.annotation.RequiresApi
import kotlin.math.PI
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * 听歌识曲的录音：麦克风或手机内部播放的声音（AudioPlaybackCapture），单声道 16 位。
 *
 * 录到的样本放进一个最长 [MAX_SECONDS] 秒的环形缓冲区；识别时用 [snapshot] 取最近几秒，
 * 重采样成指纹算法要的 8 kHz 单声道浮点。由 [RecognitionService] 在前台服务里启动和停止。
 */
object SongCapture {
    const val TARGET_RATE = 8000
    private const val MAX_SECONDS = 24

    // 优先 16 kHz（语音场景各机型都支持，降到 8 kHz 只需对半抽取），不行再用 48 / 44.1 kHz。
    private val RATES = intArrayOf(16000, 48000, 44100, 8000)

    private val lock = Any()
    private var record: AudioRecord? = null
    private var thread: Thread? = null
    private var rate = TARGET_RATE
    private var ring = FloatArray(0)
    private var written = 0L

    /** 最近一块（约 50 ms）的音量，0..1。 */
    @Volatile var level = 0f
        private set

    /** 本次录音到目前为止的最大音量，用来判断是不是一直没声音。 */
    @Volatile var peak = 0f
        private set

    val isRecording: Boolean get() = synchronized(lock) { record != null }

    /** 已经录到的秒数。 */
    val seconds: Double get() = synchronized(lock) { if (record == null) 0.0 else written.toDouble() / rate }

    /** 麦克风。调用前要有 RECORD_AUDIO 权限。 */
    @SuppressLint("MissingPermission")
    fun startMic() = start { rate, size ->
        AudioRecord(MediaRecorder.AudioSource.MIC, rate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, size)
    }

    /**
     * 手机内部播放的声音。只能录到 USAGE_MEDIA / GAME / UNKNOWN 的声音，
     * 而且播放的应用要允许被录制（targetSdk 29 以上默认允许，可以用 allowAudioPlaybackCapture 关掉）。
     */
    @SuppressLint("MissingPermission")
    @RequiresApi(Build.VERSION_CODES.Q)
    fun startPlayback(projection: MediaProjection) = start { rate, size ->
        val config = AudioPlaybackCaptureConfiguration.Builder(projection)
            .addMatchingUsage(android.media.AudioAttributes.USAGE_MEDIA)
            .addMatchingUsage(android.media.AudioAttributes.USAGE_GAME)
            .addMatchingUsage(android.media.AudioAttributes.USAGE_UNKNOWN)
            .build()
        AudioRecord.Builder()
            .setAudioFormat(
                AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setSampleRate(rate)
                    .setChannelMask(AudioFormat.CHANNEL_IN_MONO)
                    .build(),
            )
            .setBufferSizeInBytes(size)
            .setAudioPlaybackCaptureConfig(config)
            .build()
    }

    private fun start(create: (rate: Int, size: Int) -> AudioRecord) {
        stop()
        var created: AudioRecord? = null
        var createdRate = 0
        for (r in RATES) {
            val min = AudioRecord.getMinBufferSize(r, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
            if (min <= 0) continue
            val rec = try {
                create(r, maxOf(min, r / 5 * 2)) // 至少 200 ms 的缓冲
            } catch (e: Exception) {
                null
            } ?: continue
            if (rec.state == AudioRecord.STATE_INITIALIZED) {
                created = rec
                createdRate = r
                break
            }
            rec.release()
        }
        val rec = created ?: throw IllegalStateException("无法打开录音")
        try {
            rec.startRecording()
        } catch (e: Exception) {
            rec.release()
            throw IllegalStateException("无法开始录音：${e.message}")
        }
        if (rec.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
            rec.release()
            throw IllegalStateException("录音被占用，可能有别的应用正在录音")
        }
        synchronized(lock) {
            record = rec
            rate = createdRate
            ring = FloatArray(createdRate * MAX_SECONDS)
            written = 0
            level = 0f
            peak = 0f
        }
        thread = Thread({ loop(rec) }, "song-capture").apply { start() }
    }

    private fun loop(rec: AudioRecord) {
        val chunk = ShortArray(rate / 20)
        while (true) {
            val n = try {
                rec.read(chunk, 0, chunk.size)
            } catch (e: Exception) {
                -1
            }
            if (n < 0) break
            if (n == 0) continue
            var sum = 0.0
            synchronized(lock) {
                if (record !== rec) return
                val size = ring.size
                for (i in 0 until n) {
                    val v = chunk[i] / 32768f
                    ring[((written + i) % size).toInt()] = v
                    sum += v * v
                }
                written += n
            }
            val rms = sqrt(sum / n).toFloat()
            // 音乐的 RMS 一般在 0.05..0.3，放大一些让界面上的波动明显。
            level = (rms * 4f).coerceIn(0f, 1f)
            if (rms > peak) peak = rms
        }
    }

    fun stop() {
        val rec: AudioRecord?
        synchronized(lock) {
            rec = record
            record = null
        }
        rec ?: return
        try {
            rec.stop()
        } catch (_: Exception) {
        }
        thread?.join(500)
        thread = null
        rec.release()
        level = 0f
    }

    /** 最近 [seconds] 秒（不足时取全部），重采样到 8 kHz。 */
    fun snapshot(seconds: Double): FloatArray {
        val src: FloatArray
        val srcRate: Int
        synchronized(lock) {
            srcRate = rate
            val n = minOf((seconds * rate).toLong(), written, ring.size.toLong()).toInt()
            src = FloatArray(n)
            val size = ring.size
            val begin = written - n
            for (i in 0 until n) src[i] = ring[((begin + i) % size).toInt()]
        }
        return resample(src, srcRate, TARGET_RATE)
    }

    /** 带低通（截止 3.6 kHz）的加窗 sinc 重采样。 */
    fun resample(src: FloatArray, from: Int, to: Int): FloatArray {
        if (from == to || src.isEmpty()) return src
        val outLen = (src.size.toLong() * to / from).toInt()
        val out = FloatArray(outLen)
        val step = from.toDouble() / to
        val fc = 3600.0 / from // 归一化截止频率
        val half = ceil(8.0 / fc).toInt() // 每边约 16 个过零点
        for (i in 0 until outLen) {
            val t = i * step
            val center = floor(t).toInt()
            var acc = 0.0
            var norm = 0.0
            for (k in center - half + 1..center + half) {
                if (k < 0 || k >= src.size) continue
                val x = t - k
                val w = 0.5 + 0.5 * cos(PI * x / half) // Hann
                val s = if (x == 0.0) 2 * fc else sin(2 * PI * fc * x) / (PI * x)
                val h = s * w
                acc += src[k] * h
                norm += h
            }
            out[i] = if (norm == 0.0) 0f else (acc / norm).toFloat()
        }
        return out
    }
}
