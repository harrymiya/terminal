package dev.remote.terminal.jarvis.perception

import kotlin.math.sqrt

internal object VoiceInputGate {
    fun isAudible(samples: FloatArray, bluetooth: Boolean): Boolean {
        val threshold = if (bluetooth) 0.0012 else 0.0018
        val minEnergy = threshold * threshold
        // Check 20 ms of actual signal before AGC. A quiet tail should not bury a short command.
        for (start in samples.indices step 320) {
            val end = minOf(start + 320, samples.size)
            var energy = 0.0
            for (index in start until end) energy += samples[index] * samples[index]
            if (energy >= minEnergy * (end - start)) return true
        }
        return false
    }

    fun matchesSpeaker(reference: FloatArray, sample: FloatArray, durationSeconds: Float): Boolean {
        if (reference.isEmpty() || reference.size != sample.size) return true
        var dot = 0.0
        var referenceEnergy = 0.0
        var sampleEnergy = 0.0
        for (i in reference.indices) {
            dot += reference[i] * sample[i]
            referenceEnergy += reference[i] * reference[i]
            sampleEnergy += sample[i] * sample[i]
        }
        val similarity = dot / sqrt(referenceEnergy * sampleEnergy)
        // Short confirmations are harder to verify. Reject only clear mismatches.
        val rejectionThreshold = if (durationSeconds < 0.85f) 0.15 else 0.30
        return !similarity.isFinite() || similarity >= rejectionThreshold
    }
}
