package com.lightwave.wait.fire

import android.content.res.AssetManager
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTimestamp
import android.media.AudioTrack

/**
 * The fire's voice. The crackles are one recording made in code by Fire/crackle.py, cut into single pops;
 * each is played at the moment its pop is seen, allowing for how long this TV takes to let sound out. Under
 * them is the soft roar of the flames, made here as it goes and as loud as the flames are big.
 *
 * It never asks Android for the sound to itself, so music from another app keeps playing alongside.
 */
class FireSound(private val assets: AssetManager) {
    @Volatile private var going: Thread? = null
    private val mixer = FireMixer()
    /** Seconds from handing sound over to hearing it. */
    @Volatile var delay = 0.15
        private set

    fun start() {
        if (going != null) return
        going = Thread({ work() }, "yule-log-sound").also {
            it.isDaemon = true
            it.priority = Thread.MAX_PRIORITY
            it.start()
        }
    }

    fun stop() {
        going = null
    }

    /** Plays [cue] so that it is heard at [at] (System.nanoTime). */
    fun play(cue: Cue, at: Long) = mixer.add(cue, at)

    fun roar(strength: Float) { mixer.strength = strength }

    private fun work() {
        val me = Thread.currentThread()
        var track: AudioTrack? = null
        try {
            val wav = assets.open("fire/crackle.wav").use { it.readBytes() }
            val index = assets.open("fire/crackle.json").use { it.readBytes().toString(Charsets.UTF_8) }
            mixer.load(wav, index)
            val shape = AudioFormat.Builder().setSampleRate(FireMixer.RATE).setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO).build()
            val least = AudioTrack.getMinBufferSize(FireMixer.RATE, AudioFormat.CHANNEL_OUT_STEREO, AudioFormat.ENCODING_PCM_16BIT)
            if (least <= 0) return
            track = AudioTrack(
                AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build(),
                shape, maxOf(least, CHUNK * 4 * 2), AudioTrack.MODE_STREAM, 0,
            )
            if (track.state != AudioTrack.STATE_INITIALIZED) return
            track.play()
            val out = ShortArray(CHUNK * 2)
            val stamp = AudioTimestamp()
            var written = 0L
            var guess = System.nanoTime() + 120_000_000L
            while (going === me) {
                // When the first sample of this piece will be heard.
                val heard = if (track.getTimestamp(stamp) && stamp.framePosition > 0) {
                    stamp.nanoTime + (written - stamp.framePosition) * 1_000_000_000L / FireMixer.RATE
                } else {
                    guess + written * 1_000_000_000L / FireMixer.RATE
                }
                delay = ((heard - System.nanoTime()) / 1e9).coerceIn(0.02, 1.5)
                mixer.mix(out, CHUNK, heard)
                var at = 0
                while (at < out.size && going === me) {
                    val n = track.write(out, at, out.size - at)
                    if (n <= 0) return
                    at += n
                }
                if (written == 0L) guess = System.nanoTime() + 60_000_000L
                written += CHUNK
            }
            // Fades out rather than stopping dead.
            mixer.hush(out, CHUNK)
            track.write(out, 0, out.size)
            track.stop()
        } catch (e: Exception) {
            // No sound on this TV: the fire burns on without it.
        } finally {
            track?.release()
            if (going === me) going = null
        }
    }

    private companion object {
        const val CHUNK = 512
    }
}
