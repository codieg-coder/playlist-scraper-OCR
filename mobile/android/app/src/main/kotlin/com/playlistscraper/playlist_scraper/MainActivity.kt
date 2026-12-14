package com.playlistscraper.playlist_scraper

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

/**
 * Grabs still frames from a video for the on-screen text reader.
 *
 * Channel "playlist_scraper/video":
 *   open(path)                -> duration in seconds
 *   frame(seconds, maxWidth)  -> path of a JPEG of the frame closest to that time
 *   close()
 * Channel "playlist_scraper/audio" (see AudioClips):
 *   duration(path)               -> soundtrack length in seconds (0 = no audio)
 *   clip(path, start, length)    -> path of a 16 kHz mono WAV of that stretch, or null
 * Work runs on a background thread; results come back on the main thread.
 */
class MainActivity : FlutterActivity() {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var retriever: MediaMetadataRetriever? = null
    private var frameDir: File? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "playlist_scraper/video")
            .setMethodCallHandler { call, result ->
                worker.execute {
                    try {
                        val value: Any? = when (call.method) {
                            "open" -> open(call.argument<String>("path")!!)
                            "frame" -> frame(
                                call.argument<Double>("seconds")!!,
                                call.argument<Int>("maxWidth") ?: 1080,
                            )
                            "close" -> { close(); null }
                            else -> { main.post { result.notImplemented() }; return@execute }
                        }
                        main.post { result.success(value) }
                    } catch (e: Exception) {
                        main.post { result.error("video", e.message ?: e.toString(), null) }
                    }
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "playlist_scraper/audio")
            .setMethodCallHandler { call, result ->
                worker.execute {
                    try {
                        val path = call.argument<String>("path")!!
                        val value: Any? = when (call.method) {
                            "duration" -> AudioClips.duration(path)
                            "clip" -> {
                                val dir = File(cacheDir, "clips").apply { mkdirs() }
                                val start = call.argument<Double>("start")!!
                                val out = File(dir, "clip%07d.wav".format((start * 1000).toLong()))
                                if (AudioClips.clip(path, start, call.argument<Double>("length")!!, out)) {
                                    out.absolutePath
                                } else null
                            }
                            else -> { main.post { result.notImplemented() }; return@execute }
                        }
                        main.post { result.success(value) }
                    } catch (e: Exception) {
                        main.post { result.error("audio", e.message ?: e.toString(), null) }
                    }
                }
            }
    }

    private fun open(path: String): Double {
        close()
        val r = MediaMetadataRetriever()
        r.setDataSource(path)
        retriever = r
        frameDir = File(cacheDir, "frames").apply { deleteRecursively(); mkdirs() }
        val ms = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
        return ms / 1000.0
    }

    private fun frame(seconds: Double, maxWidth: Int): String? {
        val r = retriever ?: throw IllegalStateException("No video open")
        val us = (seconds * 1_000_000).toLong()
        // OPTION_CLOSEST decodes the exact frame, not just the nearest keyframe: list
        // overlays change between keyframes.
        val bmp: Bitmap = (if (Build.VERSION.SDK_INT >= 27) {
            val w = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 0
            val h = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 0
            if (w > maxWidth && h > 0) {
                r.getScaledFrameAtTime(us, MediaMetadataRetriever.OPTION_CLOSEST, maxWidth, h * maxWidth / w)
            } else {
                r.getFrameAtTime(us, MediaMetadataRetriever.OPTION_CLOSEST)
            }
        } else {
            r.getFrameAtTime(us, MediaMetadataRetriever.OPTION_CLOSEST)
        }) ?: return null
        val out = File(frameDir, "f%07d.jpg".format((seconds * 1000).toLong()))
        FileOutputStream(out).use { bmp.compress(Bitmap.CompressFormat.JPEG, 92, it) }
        bmp.recycle()
        return out.absolutePath
    }

    private fun close() {
        retriever?.release()
        retriever = null
    }

    override fun onDestroy() {
        worker.execute { close() }
        worker.shutdown()
        super.onDestroy()
    }
}
