package com.playlistscraper.playlist_scraper

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Cuts stretches of a video's soundtrack into 16 kHz mono 16-bit WAV files, the format
 * song recognition (ShazamKit) takes.
 */
object AudioClips {
    const val RATE = 16000

    /** Length of the video's soundtrack in seconds; 0 if it has none. */
    fun duration(path: String): Double {
        val ex = MediaExtractor()
        try {
            ex.setDataSource(path)
            val t = audioTrack(ex) ?: return 0.0
            val f = ex.getTrackFormat(t)
            return if (f.containsKey(MediaFormat.KEY_DURATION)) f.getLong(MediaFormat.KEY_DURATION) / 1e6 else 0.0
        } finally {
            ex.release()
        }
    }

    /** Writes [length] seconds from [start] to [out]; false if the video has no audio. */
    fun clip(path: String, start: Double, length: Double, out: File): Boolean {
        val ex = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            ex.setDataSource(path)
            val t = audioTrack(ex) ?: return false
            ex.selectTrack(t)
            val format = ex.getTrackFormat(t)
            val startUs = (start * 1e6).toLong()
            val endUs = ((start + length) * 1e6).toLong()
            ex.seekTo(startUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)

            val c = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            codec = c
            c.configure(format, null, null, 0)
            c.start()

            var rate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            var channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            var float = false
            val mono = FloatList()
            val info = MediaCodec.BufferInfo()
            var inputDone = false
            var outputDone = false
            while (!outputDone) {
                if (!inputDone) {
                    val i = c.dequeueInputBuffer(10_000)
                    if (i >= 0) {
                        val buf = c.getInputBuffer(i)!!
                        val n = ex.readSampleData(buf, 0)
                        if (n < 0 || ex.sampleTime > endUs) {
                            c.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            c.queueInputBuffer(i, 0, n, ex.sampleTime, 0)
                            ex.advance()
                        }
                    }
                }
                val o = c.dequeueOutputBuffer(info, 10_000)
                when {
                    o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        val f = c.outputFormat
                        rate = f.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        channels = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                        float = f.containsKey(MediaFormat.KEY_PCM_ENCODING) &&
                            f.getInteger(MediaFormat.KEY_PCM_ENCODING) == AudioFormat.ENCODING_PCM_FLOAT
                    }
                    o >= 0 -> {
                        if (info.size > 0) {
                            val buf = c.getOutputBuffer(o)!!.order(ByteOrder.nativeOrder())
                            buf.position(info.offset)
                            buf.limit(info.offset + info.size)
                            collect(buf, float, channels, rate, info.presentationTimeUs, startUs, endUs, mono)
                        }
                        c.releaseOutputBuffer(o, false)
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outputDone = true
                    }
                }
            }
            writeWav(out, resample(mono.toArray(), rate, RATE))
            return true
        } finally {
            try { codec?.stop() } catch (_: Exception) {}
            codec?.release()
            ex.release()
        }
    }

    private fun audioTrack(ex: MediaExtractor): Int? =
        (0 until ex.trackCount).firstOrNull {
            ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
        }

    /** Appends the frames of [buf] that fall inside [startUs, endUs), mixed down to mono. */
    private fun collect(
        buf: ByteBuffer, float: Boolean, channels: Int, rate: Int,
        ptsUs: Long, startUs: Long, endUs: Long, mono: FloatList,
    ) {
        val bytes = if (float) 4 else 2
        val frames = buf.remaining() / (bytes * channels)
        for (f in 0 until frames) {
            val t = ptsUs + f * 1_000_000L / rate
            var sum = 0f
            for (ch in 0 until channels) {
                sum += if (float) buf.float else buf.short / 32768f
            }
            if (t in startUs until endUs) mono.add(sum / channels)
        }
    }

    /** Linear-interpolation resampling; plenty for song recognition. */
    private fun resample(x: FloatArray, from: Int, to: Int): FloatArray {
        if (from == to || x.isEmpty()) return x
        val n = (x.size.toLong() * to / from).toInt()
        val out = FloatArray(n)
        val ratio = from.toDouble() / to
        for (i in 0 until n) {
            val p = i * ratio
            val a = p.toInt().coerceAtMost(x.size - 1)
            val b = (a + 1).coerceAtMost(x.size - 1)
            val frac = (p - a).toFloat()
            out[i] = x[a] * (1 - frac) + x[b] * frac
        }
        return out
    }

    private fun writeWav(out: File, samples: FloatArray) {
        val data = ByteBuffer.allocate(samples.size * 2).order(ByteOrder.LITTLE_ENDIAN)
        for (s in samples) data.putShort((s.coerceIn(-1f, 1f) * 32767).toInt().toShort())
        val header = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN).apply {
            put("RIFF".toByteArray()); putInt(36 + data.capacity()); put("WAVE".toByteArray())
            put("fmt ".toByteArray()); putInt(16); putShort(1); putShort(1)
            putInt(RATE); putInt(RATE * 2); putShort(2); putShort(16)
            put("data".toByteArray()); putInt(data.capacity())
        }
        FileOutputStream(out).use { it.write(header.array()); it.write(data.array()) }
    }

    private class FloatList {
        private var a = FloatArray(1 shl 16)
        private var n = 0
        fun add(v: Float) {
            if (n == a.size) a = a.copyOf(n * 2)
            a[n++] = v
        }
        fun toArray(): FloatArray = a.copyOf(n)
    }
}
