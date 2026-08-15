package com.demilade.echo_native;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.media.AudioAttributes;
import android.media.AudioFocusRequest;
import android.media.AudioManager;
import android.media.MediaMetadata;
import android.media.session.MediaSession;
import android.media.session.PlaybackState;
import android.os.Build;
import android.os.PowerManager;

/**
 * Everything needed to keep a long read alive with the screen off, and to
 * control it without looking at the phone.
 *
 * The overlay plugin already runs a mediaPlayback foreground service, so the
 * process itself is safe. What was missing:
 *
 *  - a PARTIAL_WAKE_LOCK. A foreground service stops the process being
 *    killed; it does NOT stop the CPU suspending when the screen goes off,
 *    which is what stalled the chunk loop and neural synthesis mid-message.
 *  - a MediaSession, which is what earns lock-screen controls and makes
 *    headphone / Bluetooth buttons work.
 *  - audio focus handling, so an incoming call pauses instead of being
 *    talked over.
 *
 * Deliberately not another foreground service: a second one would mean a
 * second permanent notification for the same activity.
 */
public class EchoPlayback {

    /** Commands originating from the notification, lock screen or headset. */
    public interface CommandListener {
        void onPlaybackCommand(String command);
    }

    static final String ACTION_PLAY = "com.demilade.echo_native.PLAY";
    static final String ACTION_PAUSE = "com.demilade.echo_native.PAUSE";
    static final String ACTION_STOP = "com.demilade.echo_native.STOP";

    private static final String CHANNEL_ID = "echo.playback";
    private static final int NOTIFICATION_ID = 0xEC40;
    private static final String WAKE_TAG = "echo:playback";

    private static EchoPlayback instance;

    private final Context context;
    private CommandListener listener;

    private PowerManager.WakeLock wakeLock;
    private MediaSession session;
    private AudioFocusRequest focusRequest;

    private String title = "Echo";
    private String line = "";
    private int index = 0;
    private int total = 0;
    private boolean playing = false;
    /** True when focus loss paused us, so focus regain can resume. */
    private boolean pausedByFocusLoss = false;

    private EchoPlayback(Context context) {
        this.context = context.getApplicationContext();
    }

    static synchronized EchoPlayback get(Context context) {
        if (instance == null) instance = new EchoPlayback(context);
        return instance;
    }

    /** Routes a notification/headset action to whichever engine is playing. */
    static void dispatch(String command) {
        EchoPlayback p = instance;
        if (p != null && p.listener != null) {
            p.listener.onPlaybackCommand(command);
        }
    }

    // ── lifecycle ───────────────────────────────────────────────────────────

    synchronized void start(CommandListener listener, String title, int total) {
        this.listener = listener;
        this.title = title == null || title.isEmpty() ? "Echo" : title;
        this.total = total;
        this.index = 0;
        this.playing = true;
        this.pausedByFocusLoss = false;

        acquireWakeLock();
        requestFocus();
        ensureSession();
        update(0, total, true, "");
    }

    synchronized void update(int index, int total, boolean playing, String line) {
        this.index = index;
        this.total = total;
        this.playing = playing;
        if (line != null) this.line = line;

        // The wake lock tracks playback, not the session: a paused read must
        // not hold the CPU awake indefinitely.
        if (playing) {
            acquireWakeLock();
        } else {
            releaseWakeLock();
        }

        ensureSession();
        applyState();
        postNotification();
    }

    synchronized void stop() {
        playing = false;
        pausedByFocusLoss = false;
        releaseWakeLock();
        abandonFocus();
        if (session != null) {
            session.setActive(false);
            session.release();
            session = null;
        }
        NotificationManager nm = notificationManager();
        if (nm != null) nm.cancel(NOTIFICATION_ID);
        listener = null;
    }

    // ── wake lock ───────────────────────────────────────────────────────────

    private void acquireWakeLock() {
        if (wakeLock == null) {
            PowerManager pm = (PowerManager) context.getSystemService(Context.POWER_SERVICE);
            if (pm == null) return;
            wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, WAKE_TAG);
            wakeLock.setReferenceCounted(false);
        }
        if (!wakeLock.isHeld()) {
            // Bounded so a crash mid-read cannot pin the CPU awake forever.
            // Long reads re-acquire on every chunk advance.
            wakeLock.acquire(60 * 60 * 1000L);
        }
    }

    private void releaseWakeLock() {
        if (wakeLock != null && wakeLock.isHeld()) {
            try {
                wakeLock.release();
            } catch (Exception ignored) {
            }
        }
    }

    // ── audio focus ─────────────────────────────────────────────────────────

    private final AudioManager.OnAudioFocusChangeListener focusListener = change -> {
        switch (change) {
            case AudioManager.AUDIOFOCUS_LOSS:
                dispatch("stop");
                break;
            case AudioManager.AUDIOFOCUS_LOSS_TRANSIENT:
                // A call, or another app taking over briefly.
                if (playing) {
                    pausedByFocusLoss = true;
                    dispatch("pause");
                }
                break;
            case AudioManager.AUDIOFOCUS_GAIN:
                if (pausedByFocusLoss) {
                    pausedByFocusLoss = false;
                    dispatch("play");
                }
                break;
            default:
                break;
        }
    };

    private AudioManager audioManager() {
        return (AudioManager) context.getSystemService(Context.AUDIO_SERVICE);
    }

    private void requestFocus() {
        AudioManager am = audioManager();
        if (am == null) return;
        try {
            AudioAttributes attrs = new AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build();
            focusRequest = new AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                    .setAudioAttributes(attrs)
                    .setOnAudioFocusChangeListener(focusListener)
                    .setWillPauseWhenDucked(false)
                    .build();
            am.requestAudioFocus(focusRequest);
        } catch (Exception ignored) {
        }
    }

    private void abandonFocus() {
        AudioManager am = audioManager();
        if (am == null || focusRequest == null) return;
        try {
            am.abandonAudioFocusRequest(focusRequest);
        } catch (Exception ignored) {
        }
        focusRequest = null;
    }

    // ── media session ───────────────────────────────────────────────────────

    private void ensureSession() {
        if (session != null) return;
        session = new MediaSession(context, "Echo");
        session.setCallback(new MediaSession.Callback() {
            @Override
            public void onPlay() {
                dispatch("play");
            }

            @Override
            public void onPause() {
                dispatch("pause");
            }

            @Override
            public void onStop() {
                dispatch("stop");
            }

            @Override
            public void onSkipToNext() {
                dispatch("next");
            }

            @Override
            public void onSkipToPrevious() {
                dispatch("previous");
            }
        });
        session.setActive(true);
    }

    private void applyState() {
        if (session == null) return;
        long actions = PlaybackState.ACTION_PLAY
                | PlaybackState.ACTION_PAUSE
                | PlaybackState.ACTION_PLAY_PAUSE
                | PlaybackState.ACTION_STOP
                | PlaybackState.ACTION_SKIP_TO_NEXT
                | PlaybackState.ACTION_SKIP_TO_PREVIOUS;

        session.setPlaybackState(new PlaybackState.Builder()
                .setActions(actions)
                .setState(
                        playing ? PlaybackState.STATE_PLAYING : PlaybackState.STATE_PAUSED,
                        // Sentence index doubles as position so the system has
                        // something monotonic to show.
                        index,
                        playing ? 1f : 0f)
                .build());

        session.setMetadata(new MediaMetadata.Builder()
                .putString(MediaMetadata.METADATA_KEY_TITLE, title)
                .putString(MediaMetadata.METADATA_KEY_ARTIST, progressLabel())
                .putLong(MediaMetadata.METADATA_KEY_DURATION, total)
                .build());
    }

    private String progressLabel() {
        if (total <= 0) return "Echo";
        return "Sentence " + Math.min(index + 1, total) + " of " + total;
    }

    // ── notification ────────────────────────────────────────────────────────

    private NotificationManager notificationManager() {
        return (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
    }

    private void ensureChannel() {
        NotificationManager nm = notificationManager();
        if (nm == null) return;
        if (nm.getNotificationChannel(CHANNEL_ID) != null) return;
        NotificationChannel channel = new NotificationChannel(
                CHANNEL_ID, "Playback", NotificationManager.IMPORTANCE_LOW);
        channel.setDescription("Controls for the message being read aloud");
        channel.setShowBadge(false);
        channel.setSound(null, null);
        nm.createNotificationChannel(channel);
    }

    private PendingIntent actionIntent(String action) {
        Intent intent = new Intent(action).setPackage(context.getPackageName());
        int flags = PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE;
        return PendingIntent.getBroadcast(context, action.hashCode(), intent, flags);
    }

    private void postNotification() {
        NotificationManager nm = notificationManager();
        if (nm == null) return;
        ensureChannel();

        Notification.Action toggle = playing
                ? new Notification.Action.Builder(
                        Icon(android.R.drawable.ic_media_pause), "Pause",
                        actionIntent(ACTION_PAUSE)).build()
                : new Notification.Action.Builder(
                        Icon(android.R.drawable.ic_media_play), "Resume",
                        actionIntent(ACTION_PLAY)).build();

        Notification.Action stop = new Notification.Action.Builder(
                Icon(android.R.drawable.ic_menu_close_clear_cancel), "Stop",
                actionIntent(ACTION_STOP)).build();

        Notification.MediaStyle style = new Notification.MediaStyle()
                .setShowActionsInCompactView(0, 1);
        if (session != null) style.setMediaSession(session.getSessionToken());

        Notification.Builder b = new Notification.Builder(context, CHANNEL_ID)
                .setSmallIcon(context.getApplicationInfo().icon)
                .setContentTitle(line.isEmpty() ? title : line)
                .setContentText(progressLabel())
                .setStyle(style)
                .setOngoing(playing)
                .setOnlyAlertOnce(true)
                // The title carries the sentence being read, which is the
                // user's private message. PRIVATE keeps it out of a locked
                // screen — Android redacts the content there while leaving
                // the transport controls usable, which is exactly the point
                // of the notification when the phone is in a pocket.
                .setVisibility(Notification.VISIBILITY_PRIVATE)
                .addAction(toggle)
                .addAction(stop);

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            b.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE);
        }

        nm.notify(NOTIFICATION_ID, b.build());
    }

    /** Small helper so the action builders read cleanly. */
    private android.graphics.drawable.Icon Icon(int res) {
        return android.graphics.drawable.Icon.createWithResource(context, res);
    }
}
