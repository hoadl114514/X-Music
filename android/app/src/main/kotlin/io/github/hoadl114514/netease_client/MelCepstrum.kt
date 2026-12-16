package io.github.hoadl114514.netease_client

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.ln
import kotlin.math.sin

/** Short-time timbre descriptor. Omit C0 because loudness is already measured separately. */
internal class MelCepstrum(rate: Int) {
    companion object {
        const val DIM = 8
        private const val N = 1024
        private const val BANDS = 24
    }

    private val real = DoubleArray(N)
    private val imag = DoubleArray(N)
    private val window = DoubleArray(N) { 0.5 - 0.5 * cos(2 * PI * it / (N - 1)) }
    private val reversed = IntArray(N) { Integer.reverse(it) ushr (32 - Integer.numberOfTrailingZeros(N)) }
    private val re = DoubleArray(N / 2) { cos(2 * PI * it / N) }
    private val im = DoubleArray(N / 2) { -sin(2 * PI * it / N) }
    private val mel = DoubleArray(N / 2 + 1) {
        val hz = it.toDouble() * rate / N
        (BANDS + 1) * ln(1 + hz / 700) / ln(1 + minOf(rate / 2.0, 8000.0) / 700)
    }
    private val dct = Array(DIM) { k -> DoubleArray(BANDS) { b ->
        cos(PI * (k + 1) * (b + 0.5) / BANDS) / BANDS
    } }

    fun analyze(signal: DoubleArray, count: Int): DoubleArray {
        val output = DoubleArray(DIM)
        if (count < N / 2) return output
        // Use the center of the decoded window, with zero padding for short frames.
        val start = (count - N) / 2
        for (i in 0 until N) {
            val index = start + i
            real[reversed[i]] = if (index in 0 until count) signal[index] * window[i] else 0.0
        }
        imag.fill(0.0)
        var width = 2
        while (width <= N) {
            val half = width / 2
            for (base in 0 until N step width) {
                for (j in 0 until half) {
                    val a = base + j
                    val b = a + half
                    val w = j * (N / width)
                    val x = real[b] * re[w] - imag[b] * im[w]
                    val y = real[b] * im[w] + imag[b] * re[w]
                    real[b] = real[a] - x
                    imag[b] = imag[a] - y
                    real[a] += x
                    imag[a] += y
                }
            }
            width *= 2
        }
        val bands = DoubleArray(BANDS)
        for (k in mel.indices) {
            val left = mel[k].toInt()
            if (left > BANDS) break
            val fraction = mel[k] - left
            val power = real[k] * real[k] + imag[k] * imag[k]
            if (left > 0) bands[left - 1] += (1 - fraction) * power
            if (left < BANDS) bands[left] += fraction * power
        }
        for (b in bands.indices) bands[b] = ln(bands[b] + 1e-10)
        for (k in output.indices) {
            var value = 0.0
            for (b in bands.indices) value += bands[b] * dct[k][b]
            output[k] = (0.5 + value / 8).coerceIn(0.0, 1.0)
        }
        return output
    }
}
