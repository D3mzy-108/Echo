package com.demilade.echo_neural_tts

import android.content.Context
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Registered automatically into every FlutterEngine in the process. That
 * matters: synthesis and playback run in the host app's background or
 * service-hosted engine, where only auto-registered plugins are reachable.
 *
 * A host adds a dependency on this package and gets the channel. There is no
 * MainActivity edit to forget.
 */
class EchoNeuralTtsPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private var channel: MethodChannel? = null
    private var context: Context? = null
    private var player: PcmPlayer? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        player = PcmPlayer(binding.applicationContext)
        channel = MethodChannel(binding.binaryMessenger, CHANNEL).apply {
            setMethodCallHandler(this@EchoNeuralTtsPlugin)
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "extractTarBz2" -> {
                val archive = call.argument<String>("archive")
                val destDir = call.argument<String>("destDir")
                if (archive == null || destDir == null) {
                    result.error("args", "archive and destDir required", null)
                } else {
                    TarBz2Extractor.extractAsync(archive, destDir, result)
                }
            }

            "pcmPlay" -> {
                val pcm = call.argument<ByteArray>("pcm")
                val rate = call.argument<Int>("sampleRate")
                if (pcm == null || rate == null) {
                    result.error("args", "pcm and sampleRate required", null)
                } else {
                    player?.play(
                        pcm,
                        rate,
                        call.argument<Int>("usage") ?: DEFAULT_USAGE,
                        call.argument<Boolean>("manageAudioSession") ?: true,
                        result,
                    ) ?: result.error("state", "plugin detached", null)
                }
            }

            "pcmStop" -> {
                player?.stop()
                result.success(null)
            }

            else -> result.notImplemented()
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        player?.stop()
        player = null
        channel?.setMethodCallHandler(null)
        channel = null
        context = null
    }

    private companion object {
        const val CHANNEL = "echo_neural_tts"

        /** AudioAttributes.USAGE_ASSISTANCE_ACCESSIBILITY — ducks music
         *  rather than talking over it, which is what a reader wants. */
        const val DEFAULT_USAGE = 11
    }
}
