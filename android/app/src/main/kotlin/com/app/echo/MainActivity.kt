package com.app.echo

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Registers the echo/install channel used to unpack downloaded voice
        // models. Without this the neural install fails at the extract step
        // with MissingPluginException.
        //
        // Temporary: this moves into the echo_neural_tts plugin's own
        // registration in M2, at which point this override goes away.
        //
        // NOTE: `package_rename` regenerates this file as a bare
        // `class MainActivity : FlutterActivity()`. If the package is ever
        // renamed before M2 lands, this override has to be put back.
        NeuralInstaller.register(flutterEngine)
    }
}
