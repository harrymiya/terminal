package dev.remote.terminal.jarvis.perception

import android.content.Context
import android.os.SystemClock
import android.util.Log
import com.k2fsa.sherpa.onnx.SpeakerEmbeddingExtractor
import com.k2fsa.sherpa.onnx.SpeakerEmbeddingExtractorConfig
import dev.remote.terminal.data.LocalStore

internal class LocalSpeakerGuard(private val context: Context) {
    private val store = LocalStore(context)
    private val account = store.accountScopedPreferenceKey("jarvis_speaker_profile")
    private var reference = store.loadJarvisSpeakerProfile(account)
    private var extractor: SpeakerEmbeddingExtractor? = null
    private var enrollmentUntil = 0L
    private var unavailable = false

    @Synchronized
    fun startEnrollment() {
        enrollmentUntil = SystemClock.elapsedRealtime() + 20_000L
    }

    @Synchronized
    fun clear() {
        enrollmentUntil = 0L
        reference = null
        store.saveJarvisSpeakerProfile(null, account)
    }

    @Synchronized
    fun check(
        samples: FloatArray, bluetooth: Boolean, onEnrollment: (String) -> Unit
    ): Boolean {
        if (store.accountScopedPreferenceKey("jarvis_speaker_profile") != account) return false
        val now = SystemClock.elapsedRealtime()
        val enrolling = enrollmentUntil > now
        if (!enrolling && enrollmentUntil != 0L) {
            enrollmentUntil = 0L
            onEnrollment("录入超时")
        }
        if (!VoiceInputGate.isAudible(samples, bluetooth)) return false

        val duration = samples.size / 16_000f
        if (enrolling) {
            if (duration < 2.2f) {
                onEnrollment("请连续说一段至少 3 秒的话")
                return false
            }
            enrollmentUntil = 0L
            val vector = embedding(samples)
            if (vector != null && store.accountScopedPreferenceKey("jarvis_speaker_profile") == account) {
                val saved = runCatching { store.saveJarvisSpeakerProfile(vector, account) }.isSuccess
                if (saved) reference = vector
                onEnrollment(if (saved) "已启用本人声纹" else "无法保存声纹")
            } else {
                onEnrollment("声纹录入失败，请重试")
            }
            return false
        }

        val saved = reference ?: return true
        // Very short segments provide too little speaker evidence to discard a valid response.
        if (duration < 0.35f) return true
        val candidate = embedding(samples) ?: return true
        return VoiceInputGate.matchesSpeaker(saved, candidate, duration)
    }

    private fun embedding(samples: FloatArray): FloatArray? {
        if (unavailable) return null
        return runCatching {
            val model = extractor ?: SpeakerEmbeddingExtractor(
                assetManager = context.assets,
                config = SpeakerEmbeddingExtractorConfig(model = "sherpa-speaker/campplus.onnx", numThreads = 2)
            ).also { extractor = it }
            val stream = model.createStream()
            try {
                stream.acceptWaveform(samples, 16_000)
                stream.inputFinished()
                if (model.isReady(stream)) model.compute(stream).takeIf { vector ->
                    vector.isNotEmpty() && vector.all(Float::isFinite)
                } else null
            } finally {
                stream.release()
            }
        }.getOrElse {
            unavailable = true
            Log.w("LocalSpeakerGuard", "Speaker embedding unavailable", it)
            null
        }
    }

    @Synchronized
    fun release() {
        enrollmentUntil = 0L
        extractor?.release()
        extractor = null
    }
}
