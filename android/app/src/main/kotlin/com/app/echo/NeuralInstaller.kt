package com.app.echo

import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.apache.commons.compress.archivers.tar.TarArchiveInputStream
import org.apache.commons.compress.compressors.bzip2.BZip2CompressorInputStream
import java.io.BufferedInputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.concurrent.Executors

/**
 * Unpacks a downloaded sherpa-onnx voice model.
 *
 * Streams rather than buffering: a voice is a ~64MB .tar.bz2 that expands to
 * ~78MB, and decoding that in memory (as a pure-Dart implementation would)
 * peaks near 140MB and gets the app killed on the budget phones this is
 * aimed at. Streaming keeps it to a fixed buffer.
 */
object NeuralInstaller {
    private val exec = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    fun register(engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, "echo/install")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "extractTarBz2" -> {
                        val archive = call.argument<String>("archive")
                        val destDir = call.argument<String>("destDir")
                        if (archive == null || destDir == null) {
                            result.error("args", "archive and destDir required", null)
                        } else {
                            extractAsync(archive, destDir, result)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun extractAsync(archive: String, destDir: String, result: MethodChannel.Result) {
        exec.execute {
            try {
                val root = File(destDir)
                root.mkdirs()
                BufferedInputStream(FileInputStream(archive)).use { fileIn ->
                    BZip2CompressorInputStream(fileIn).use { bz ->
                        TarArchiveInputStream(bz).use { tar ->
                            val buf = ByteArray(64 * 1024)
                            while (true) {
                                val entry = tar.nextEntry ?: break
                                val out = safeChild(root, entry.name) ?: continue
                                if (entry.isDirectory) {
                                    out.mkdirs()
                                    continue
                                }
                                out.parentFile?.mkdirs()
                                FileOutputStream(out).use { fos ->
                                    while (true) {
                                        val n = tar.read(buf)
                                        if (n <= 0) break
                                        fos.write(buf, 0, n)
                                    }
                                }
                            }
                        }
                    }
                }
                main.post { result.success(true) }
            } catch (e: Exception) {
                main.post { result.error("extract", e.message, null) }
            }
        }
    }

    /**
     * Guards against path traversal: a tar entry named "../.." would
     * otherwise write outside the install directory.
     */
    private fun safeChild(root: File, name: String): File? {
        val child = File(root, name)
        val rootPath = root.canonicalPath + File.separator
        return if (child.canonicalPath.startsWith(rootPath)) child else null
    }
}
