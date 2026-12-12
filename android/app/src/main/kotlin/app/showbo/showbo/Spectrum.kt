package app.showbo.showbo

import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import android.os.Build
import java.io.ByteArrayOutputStream
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin

/**
 * Real music visualizer data: decodes the song on the device (read-only) and measures how loud each
 * frequency band is, [FPS] times a second. The app animates these numbers in step with playback.
 * Output: one byte (0–255) per band per frame. Nothing is recorded or sent anywhere; no microphone needed.
 */
object Spectrum {
    const val FPS = 30
    const val BANDS = 32
    private const val N = 1024 // FFT size
    const val MAX_US = 30L * 60 * 1_000_000 // longer songs are skipped: the visualizer then rests
    const val MAX_US_LONG = 4L * 60 * 60 * 1_000_000 // films, for subtitle auto sync

    @Volatile var generation = 0 // a newer request cancels an older one

    fun analyse(context: Context, uri: Uri, gen: Int, maxUs: Long = MAX_US): ByteArray? {
        val ex = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            ex.setDataSource(context, uri, null)
            val track = (0 until ex.trackCount).firstOrNull { ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true } ?: return null
            ex.selectTrack(track)
            val fmt = ex.getTrackFormat(track)
            if (fmt.containsKey(MediaFormat.KEY_DURATION) && fmt.getLong(MediaFormat.KEY_DURATION) > maxUs) return null
            codec = MediaCodec.createDecoderByType(fmt.getString(MediaFormat.KEY_MIME)!!).apply { configure(fmt, null, null, 0); start() }

            var rate = fmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            var channels = fmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            var isFloat = false
            val ring = FloatArray(N)
            var ringPos = 0
            var sinceHop = 0
            val out = ByteArrayOutputStream()
            val window = DoubleArray(N) { 0.5 - 0.5 * cos(2 * PI * it / (N - 1)) }
            val re = DoubleArray(N)
            val im = DoubleArray(N)
            val frame = ByteArray(BANDS)
            val info = MediaCodec.BufferInfo()
            var inDone = false
            while (true) {
                if (gen != generation) return null
                if (!inDone) {
                    val i = codec.dequeueInputBuffer(10_000)
                    if (i >= 0) {
                        val size = ex.readSampleData(codec.getInputBuffer(i)!!, 0)
                        if (size < 0) {
                            codec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inDone = true
                        } else {
                            codec.queueInputBuffer(i, 0, size, ex.sampleTime, 0)
                            ex.advance()
                        }
                    }
                }
                val o = codec.dequeueOutputBuffer(info, 10_000)
                if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    val f = codec.outputFormat
                    rate = f.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                    channels = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                    isFloat = Build.VERSION.SDK_INT >= 24 && f.containsKey(MediaFormat.KEY_PCM_ENCODING) &&
                        f.getInteger(MediaFormat.KEY_PCM_ENCODING) == AudioFormat.ENCODING_PCM_FLOAT
                } else if (o >= 0) {
                    val b = codec.getOutputBuffer(o)!!.order(ByteOrder.nativeOrder())
                    b.position(info.offset)
                    b.limit(info.offset + info.size)
                    val hop = rate / FPS
                    val frames = info.size / (if (isFloat) 4 else 2) / max(1, channels)
                    repeat(frames) {
                        var s = 0f
                        repeat(channels) { s += if (isFloat) b.float else b.short / 32768f }
                        ring[ringPos] = s / channels
                        ringPos = (ringPos + 1) % N
                        if (++sinceHop >= hop) {
                            sinceHop = 0
                            bands(ring, ringPos, window, re, im, rate, frame)
                            out.write(frame)
                        }
                    }
                    codec.releaseOutputBuffer(o, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                }
            }
            return out.toByteArray()
        } catch (e: Exception) {
            return null // unreadable or unsupported: the visualizer simply rests
        } finally {
            runCatching { codec?.stop() }
            runCatching { codec?.release() }
            ex.release()
        }
    }

    /** Hann-windowed FFT of the last N samples, grouped into log-spaced bands, as 0–255 over a 60 dB range. */
    private fun bands(ring: FloatArray, start: Int, window: DoubleArray, re: DoubleArray, im: DoubleArray, rate: Int, out: ByteArray) {
        for (i in 0 until N) {
            re[i] = ring[(start + i) % N] * window[i]
            im[i] = 0.0
        }
        fft(re, im)
        val lo = 40.0
        val hi = min(16000.0, rate / 2.0)
        for (k in 0 until BANDS) {
            val f0 = lo * (hi / lo).pow(k.toDouble() / BANDS)
            val f1 = lo * (hi / lo).pow((k + 1).toDouble() / BANDS)
            val b0 = max(1, (f0 * N / rate).toInt())
            val b1 = max(b0 + 1, (f1 * N / rate).toInt())
            var peak = 0.0
            for (j in b0 until min(b1, N / 2)) peak = max(peak, hypot(re[j], im[j]))
            val db = 20 * log10(peak / (N / 4.0) + 1e-9) // 0 dB ≈ full-scale sine
            out[k] = (((db + 60) / 60).coerceIn(0.0, 1.0) * 255).toInt().toByte()
        }
    }

    /** In-place iterative radix-2 FFT. */
    private fun fft(re: DoubleArray, im: DoubleArray) {
        val n = re.size
        var j = 0
        for (i in 1 until n) {
            var bit = n shr 1
            while (j and bit != 0) {
                j = j xor bit
                bit = bit shr 1
            }
            j = j xor bit
            if (i < j) {
                var t = re[i]; re[i] = re[j]; re[j] = t
                t = im[i]; im[i] = im[j]; im[j] = t
            }
        }
        var len = 2
        while (len <= n) {
            val ang = -2 * PI / len
            val wr = cos(ang)
            val wi = sin(ang)
            var i = 0
            while (i < n) {
                var cr = 1.0
                var ci = 0.0
                for (k in 0 until len / 2) {
                    val a = i + k
                    val b = a + len / 2
                    val vr = re[b] * cr - im[b] * ci
                    val vi = re[b] * ci + im[b] * cr
                    re[b] = re[a] - vr
                    im[b] = im[a] - vi
                    re[a] += vr
                    im[a] += vi
                    val ncr = cr * wr - ci * wi
                    ci = cr * wi + ci * wr
                    cr = ncr
                }
                i += len
            }
            len = len shl 1
        }
    }
}
