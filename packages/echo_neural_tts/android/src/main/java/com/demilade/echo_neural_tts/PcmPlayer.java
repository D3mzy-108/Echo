package com.demilade.echo_neural_tts;

import android.content.Context;
import android.media.AudioAttributes;
import android.media.AudioFormat;
import android.media.AudioManager;
import android.media.AudioTrack;
import android.os.Handler;
import android.os.Looper;

import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import io.flutter.plugin.common.MethodChannel;

/**
 * Plays 16-bit mono PCM through AudioTrack.
 *
 * Lives in this package rather than using an off-the-shelf audio plugin for
 * two reasons. It must work inside a service-hosted Flutter engine, where
 * only auto-registered plugins are reachable. And {@link #play} must complete
 * only once the audio has genuinely finished, so a caller can synthesise the
 * next sentence while the current one is still audible.
 */
final class PcmPlayer {
    private final Context context;
    private final ExecutorService audioExec = Executors.newSingleThreadExecutor();
    private final Handler main = new Handler(Looper.getMainLooper());
    private volatile AudioTrack track;
    private volatile boolean cancelled;

    PcmPlayer(Context context) {
        this.context = context;
    }

    /**
     * Completes only once the audio has actually finished — the caller awaits
     * this to advance its own chunk cursor, so returning when the buffer is
     * merely queued would race ahead of the sound. Returns false if stopped.
     *
     * @param usage       an AudioAttributes.USAGE_* constant
     * @param manageFocus whether to take audio focus for the duration. False
     *                    when the host app already owns a playback session;
     *                    otherwise two focus registrations fight each other.
     */
    void play(final byte[] pcm, final int sampleRate, final int usage,
              final boolean manageFocus, final MethodChannel.Result result) {
        stop();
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
                                .setUsage(usage)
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
                if (manageFocus) requestFocus();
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
                if (manageFocus) abandonFocus();
            }
            final boolean done = completed;
            main.post(() -> result.success(done));
        });
    }

    void stop() {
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
}
