package com.demilade.echo_native;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/**
 * Turns the notification's Pause / Resume / Stop buttons into commands for
 * whichever Flutter engine is currently reading. Lock-screen and headset
 * controls arrive through the MediaSession callback instead; both end up in
 * EchoPlayback.dispatch.
 */
public class EchoPlaybackReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        if (intent == null || intent.getAction() == null) return;
        switch (intent.getAction()) {
            case EchoPlayback.ACTION_PLAY:
                EchoPlayback.dispatch("play");
                break;
            case EchoPlayback.ACTION_PAUSE:
                EchoPlayback.dispatch("pause");
                break;
            case EchoPlayback.ACTION_STOP:
                EchoPlayback.dispatch("stop");
                break;
            default:
                break;
        }
    }
}
