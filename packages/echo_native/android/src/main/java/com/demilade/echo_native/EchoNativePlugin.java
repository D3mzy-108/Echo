package com.demilade.echo_native;

import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.speech.tts.TextToSpeech;

import java.util.HashMap;
import java.util.Map;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/**
 * Registered automatically into every FlutterEngine in the process, which is
 * the whole point: the overlay's service-hosted engine has no PlatformPlugin,
 * so Flutter's own Clipboard channel has no listener there. This shim talks
 * to the platform directly with the application context.
 */
public class EchoNativePlugin implements FlutterPlugin, MethodChannel.MethodCallHandler,
        EchoPlayback.CommandListener {
    private MethodChannel channel;
    private Context context;

    private final Handler main = new Handler(Looper.getMainLooper());

    @Override
    public void onAttachedToEngine(FlutterPluginBinding binding) {
        context = binding.getApplicationContext();
        channel = new MethodChannel(binding.getBinaryMessenger(), "echo/native");
        channel.setMethodCallHandler(this);
    }

    @Override
    public void onMethodCall(MethodCall call, MethodChannel.Result result) {
        switch (call.method) {
            case "readClipboard":
                result.success(readClipboard());
                break;
            case "deviceInfo":
                Map<String, String> info = new HashMap<>();
                info.put("manufacturer", Build.MANUFACTURER);
                info.put("brand", Build.BRAND);
                info.put("model", Build.MODEL);
                result.success(info);
                break;
            case "filesDir":
                // path_provider is channel-based and therefore dead in the
                // overlay's service engine; this shim works in both.
                result.success(context.getFilesDir().getAbsolutePath());
                break;
            case "installTtsData":
                result.success(startActivitySafely(
                        new Intent(TextToSpeech.Engine.ACTION_INSTALL_TTS_DATA)));
                break;
            case "openBatterySettings":
                result.success(startActivitySafely(
                        new Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)));
                break;
            case "playbackStart": {
                String title = call.argument("title");
                Integer total = call.argument("total");
                EchoPlayback.get(context).start(this, title, total == null ? 0 : total);
                result.success(true);
                break;
            }
            case "playbackUpdate": {
                Integer index = call.argument("index");
                Integer total = call.argument("total");
                Boolean playing = call.argument("playing");
                String line = call.argument("line");
                EchoPlayback.get(context).update(
                        index == null ? 0 : index,
                        total == null ? 0 : total,
                        playing != null && playing,
                        line);
                result.success(true);
                break;
            }
            case "playbackStop":
                EchoPlayback.get(context).stop();
                result.success(true);
                break;
            default:
                result.notImplemented();
        }
    }

    /**
     * Null when empty or when Android denies the read (on API 29+ the app
     * must own the focused window; the overlay flips to a focusable flag
     * before calling this, and retries while the window manager catches up).
     */
    private String readClipboard() {
        try {
            ClipboardManager cm =
                    (ClipboardManager) context.getSystemService(Context.CLIPBOARD_SERVICE);
            if (cm == null || !cm.hasPrimaryClip()) return null;
            ClipData clip = cm.getPrimaryClip();
            if (clip == null || clip.getItemCount() == 0) return null;
            CharSequence text = clip.getItemAt(0).coerceToText(context);
            if (text == null) return null;
            String s = text.toString();
            return s.isEmpty() ? null : s;
        } catch (Exception e) {
            return null;
        }
    }

    /** NEW_TASK because we launch from an application (or service) context. */
    private boolean startActivitySafely(Intent intent) {
        try {
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            context.startActivity(intent);
            return true;
        } catch (Exception e) {
            return false;
        }
    }

    /**
     * A notification button, lock-screen control or headset button. Forwarded
     * to the engine that started playback, on the main thread because
     * MethodChannel calls must not come from the audio-focus thread.
     */
    @Override
    public void onPlaybackCommand(final String command) {
        main.post(() -> {
            if (channel != null) channel.invokeMethod("playbackCommand", command);
        });
    }

    @Override
    public void onDetachedFromEngine(FlutterPluginBinding binding) {
        channel.setMethodCallHandler(null);
        channel = null;
        context = null;
    }
}
