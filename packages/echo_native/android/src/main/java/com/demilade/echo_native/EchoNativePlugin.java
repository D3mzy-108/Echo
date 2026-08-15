package com.demilade.echo_native;

import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.media.AudioAttributes;
import android.media.AudioFormat;
import android.media.AudioManager;
import android.media.AudioTrack;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.speech.tts.TextToSpeech;

import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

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

    /// Neural TTS hands back raw PCM, so Echo has to play it itself. This
    /// lives here rather than in an audio plugin because it must work inside
    /// the overlay's service-hosted engine, where only auto-registered
    /// plugins are reachable.
    private final ExecutorService audioExec = Executors.newSingleThreadExecutor();
    private final Handler main = new Handler(Looper.getMainLooper());
    private volatile AudioTrack track;
    private volatile boolean cancelled;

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
            case "pcmPlay": {
                byte[] pcm = call.argument("pcm");
                Integer rate = call.argument("sampleRate");
                if (pcm == null || rate == null) {
                    result.success(false);
                } else {
                    playPcm(pcm, rate, result);
                }
                break;
            }
            case "pcmStop":
                stopPcm();
                result.success(true);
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
     * Plays 16-bit mono PCM and completes only once the audio has actually
     * finished — the caller awaits this to advance its own chunk cursor, so
     * returning when the buffer is merely queued would race ahead of the
     * sound. Returns false if stopped mid-way.
     */
    private void playPcm(final byte[] pcm, final int sampleRate,
                         final MethodChannel.Result result) {
        stopPcm();
        cancelled = false;
        audioExec.execute(() -> {
            boolean completed = false;
            AudioTrack t = null;
            try {
                int minBuf = AudioTrack.getMinBufferSize(sampleRate,
                        AudioFormat.CHANNEL_OUT_MONO,
                        AudioFormat.ENCODING_PCM_16BIT);
                if (minBuf <= 0) minBuf = sampleRate; // sane fallback
                int bufSize = Math.max(minBuf * 2, 32 * 1024);

                t = new AudioTrack.Builder()
                        .setAudioAttributes(new AudioAttributes.Builder()
                                // Ducks music rather than talking over it,
                                // matching what the system TTS path gave us.
                                .setUsage(AudioAttributes.USAGE_ASSISTANCE_ACCESSIBILITY)
                                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                                .build())
                        .setAudioFormat(new AudioFormat.Builder()
                                .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                                .setSampleRate(sampleRate)
                                .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                                .build())
                        .setBufferSizeInBytes(bufSize)
                        .setTransferMode(AudioTrack.MODE_STREAM)
                        .build();
                track = t;
                requestFocus();
                t.play();

                int offset = 0;
                while (offset < pcm.length && !cancelled) {
                    int n = t.write(pcm, offset, Math.min(bufSize, pcm.length - offset));
                    if (n <= 0) break;
                    offset += n;
                }

                if (!cancelled) {
                    // write() returns once the data is buffered, not once it
                    // is audible; wait for the head to reach the last frame.
                    int totalFrames = pcm.length / 2;
                    while (!cancelled && t.getPlaybackHeadPosition() < totalFrames) {
                        Thread.sleep(20);
                    }
                    completed = !cancelled;
                }
            } catch (Exception e) {
                completed = false;
            } finally {
                releaseTrack(t);
                abandonFocus();
            }
            final boolean done = completed;
            main.post(() -> result.success(done));
        });
    }

    private void stopPcm() {
        cancelled = true;
        AudioTrack t = track;
        if (t != null) {
            try {
                if (t.getPlayState() != AudioTrack.PLAYSTATE_STOPPED) t.pause();
                t.flush();
            } catch (Exception ignored) {
            }
        }
    }

    private void releaseTrack(AudioTrack t) {
        if (t == null) return;
        try {
            t.stop();
        } catch (Exception ignored) {
        }
        try {
            t.release();
        } catch (Exception ignored) {
        }
        if (track == t) track = null;
    }

    private AudioManager audioManager() {
        return (AudioManager) context.getSystemService(Context.AUDIO_SERVICE);
    }

    @SuppressWarnings("deprecation")
    private void requestFocus() {
        try {
            AudioManager am = audioManager();
            if (am != null) {
                am.requestAudioFocus(null, AudioManager.STREAM_MUSIC,
                        AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK);
            }
        } catch (Exception ignored) {
        }
    }

    @SuppressWarnings("deprecation")
    private void abandonFocus() {
        try {
            AudioManager am = audioManager();
            if (am != null) am.abandonAudioFocus(null);
        } catch (Exception ignored) {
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
