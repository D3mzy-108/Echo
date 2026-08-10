package com.app.echo

import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Standard-flavour stub. The neural runtime is stripped from this build, so
 * there is nothing to install; the Dart side is fenced off behind
 * kNeuralVoicesAvailable and should never call this.
 */
object NeuralInstaller {
    fun register(engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, "echo/install")
            .setMethodCallHandler { _, result ->
                result.error(
                    "unsupported",
                    "Neural voices are not included in this build of Echo.",
                    null,
                )
            }
    }
}
