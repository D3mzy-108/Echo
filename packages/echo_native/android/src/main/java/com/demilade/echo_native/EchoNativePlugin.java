package com.demilade.echo_native;

import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/**
 * Registered automatically into every FlutterEngine in the process, which is
 * the whole point: the overlay's service-hosted engine has no PlatformPlugin,
 * so Flutter's own Clipboard channel has no listener there. This shim talks
 * to ClipboardManager directly with the application context.
 */
public class EchoNativePlugin implements FlutterPlugin, MethodChannel.MethodCallHandler {
    private MethodChannel channel;
    private Context context;

    @Override
    public void onAttachedToEngine(FlutterPluginBinding binding) {
        context = binding.getApplicationContext();
        channel = new MethodChannel(binding.getBinaryMessenger(), "echo/native");
        channel.setMethodCallHandler(this);
    }

    @Override
    public void onMethodCall(MethodCall call, MethodChannel.Result result) {
        if ("readClipboard".equals(call.method)) {
            result.success(readClipboard());
        } else {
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

    @Override
    public void onDetachedFromEngine(FlutterPluginBinding binding) {
        channel.setMethodCallHandler(null);
        channel = null;
        context = null;
    }
}
