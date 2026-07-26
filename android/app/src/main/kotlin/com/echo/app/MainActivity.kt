package com.echo.app

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Neural-model install lives on the launcher side only, so it is
        // registered here rather than in echo_native. NeuralInstaller has a
        // real implementation in the hd flavour and a stub in standard —
        // commons-compress ships only with hd.
        NeuralInstaller.register(flutterEngine)
    }
}
