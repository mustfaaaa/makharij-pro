package com.makharijpro.frontend

import android.media.AudioManager
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Otherwise the volume keys change the ringtone whenever nothing is
        // playing, which is just when someone turns up a clip they could not hear.
        volumeControlStream = AudioManager.STREAM_MUSIC
    }
}
