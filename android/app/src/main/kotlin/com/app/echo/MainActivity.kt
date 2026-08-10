package com.app.echo

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Registers the echo/install channel used to unpack downloaded voice
        // models. Without this the neural install fails at the extract step
        // with MissingPluginException. NeuralInstaller has a real
        // implementation in the hd flavour and a stub in standard, because
        // commons-compress ships only with hd.
        //
        // NOTE: `package_rename` regenerates this file as a bare
        // `class MainActivity : FlutterActivity()`. If the package is ever
        // renamed again, this override has to be put back.
        NeuralInstaller.register(flutterEngine)
    }
}
