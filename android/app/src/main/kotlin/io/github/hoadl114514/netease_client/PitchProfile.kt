package io.github.hoadl114514.netease_client

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.pow
import kotlin.math.sqrt

/** One short mono window per timestamp. Fold four octaves into C..B pitch classes. */
internal class PitchProfile(private val sampleRate: Int) {
    private val signal = DoubleArray((sampleRate / 12).coerceIn(512, 8192))
    private val coefficients = DoubleArray(48) { note ->
        val hz = 440.0 * 2.0.pow((note - 21) / 12.0) // C3 to B6
        2.0 * cos(2.0 * PI * hz / sampleRate)
    }
    private val mel = MelCepstrum(sampleRate)
    private var count = 0

    fun add(sample: Double) {
        if (count < signal.size) signal[count++] = sample
    }

    fun timbre(): DoubleArray = mel.analyze(signal, count)

    // Goertzel evaluates only the note frequencies. Reset at every seek.
    fun finish(): DoubleArray {
        val n = count
        count = 0
        val pitch = DoubleArray(12)
        if (n < sampleRate / 50) return pitch
        for (i in 0 until n) signal[i] *= 0.5 - 0.5 * cos(2.0 * PI * i / (n - 1))
        for (note in coefficients.indices) {
            val c = coefficients[note]
            var prev = 0.0
            var older = 0.0
            for (i in 0 until n) {
                val current = signal[i] + c * prev - older
                older = prev
                prev = current
            }
            pitch[note % 12] += sqrt((prev * prev + older * older - c * prev * older).coerceAtLeast(0.0))
        }
        val norm = sqrt(pitch.sumOf { it * it })
        if (norm > 1e-6) for (i in pitch.indices) pitch[i] /= norm
        return pitch
    }
}
