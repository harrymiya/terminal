package dev.remote.terminal.jarvis.perception

import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.SystemClock
import android.util.Log
import androidx.core.content.ContextCompat
import com.k2fsa.sherpa.onnx.FeatureConfig
import com.k2fsa.sherpa.onnx.OfflineModelConfig
import com.k2fsa.sherpa.onnx.OfflineParaformerModelConfig
import com.k2fsa.sherpa.onnx.OfflineRecognizer
import com.k2fsa.sherpa.onnx.OfflineRecognizerConfig
import com.k2fsa.sherpa.onnx.SileroVadModelConfig
import com.k2fsa.sherpa.onnx.Vad
import com.k2fsa.sherpa.onnx.VadModelConfig
import dev.remote.terminal.jarvis.api.JarvisState
import dev.remote.terminal.jarvis.api.VoicePerceptor
import dev.remote.terminal.jarvis.api.VoicePerceptorCallback
import dev.remote.terminal.jarvis.audio.BluetoothScoManager
import dev.remote.terminal.jarvis.coordinator.JarvisCoordinator
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlin.math.sqrt
import java.util.concurrent.atomic.AtomicLong

/**
 * 基于 Silero 神经网络 VAD + Paraformer 高精离线中文识别器的语音感知引擎。
 * 1. Silero VAD (512 samples / 32ms 窗口) 智能区分人声与噪音，尾部静音容忍 1.45s，支持整段长句不停顿截断；
 * 2. Paraformer-zh-small 离线模型同时兼顾中英文混合与地方口音，整段转写精准率大幅优于极小流式模型；
 * 3. 自动绑定蓝牙耳机麦克风（OpenRock X 等），在播报与思考期间静默保护，杜绝自回声和打断。
 */
class OfflineJarvisPerceptor(
    private val context: Context,
    private val wakeWord: String = "贾维斯"
) : VoicePerceptor {

    companion object {
        private const val TAG = "OfflineVoicePerceptor"
        private const val SAMPLE_RATE = 16000
        private const val CHANNEL_CONFIG = AudioFormat.CHANNEL_IN_MONO
        private const val AUDIO_FORMAT = AudioFormat.ENCODING_PCM_16BIT
        private const val VAD_WINDOW_SAMPLES = 512 // 32ms @ 16kHz (Silero VAD exact window)
        private const val PARTIAL_DECODE_INTERVAL_MS = 900L
        private const val PARTIAL_DECODE_MIN_SAMPLES = SAMPLE_RATE * 3 / 5
        private const val PARTIAL_DECODE_NEW_SAMPLES = SAMPLE_RATE / 2
        private const val PARTIAL_DECODE_TRAILING_AUDIO_MS = 450L
        private const val POST_SPEAKING_ECHO_GUARD_MS = 650L
        private const val BT_POLL_INTERVAL_MS = 1500L
        private const val BT_MIC_GAIN = 1.6f
    }

    private val scope = CoroutineScope(Dispatchers.IO)
    private var recordJob: Job? = null
    private var audioRecord: AudioRecord? = null
    private val audioRecordLock = Any()

    private var sileroVad: Vad? = null
    private var offlineRecognizer: OfflineRecognizer? = null
    private val decoderLock = Any()
    private val finalDecodeMutex = Mutex()
    private val speakerGuard = LocalSpeakerGuard(context.applicationContext)
    var onSpeakerEnrollment: ((String) -> Unit)? = null

    fun enrollSpeaker() = speakerGuard.startEnrollment()
    fun clearSpeaker() = speakerGuard.clear()

    @Volatile override var isRunning: Boolean = false
        private set

    @Volatile private var resetRequested: Boolean = false
    @Volatile private var lastSpeakingSeenAtMs: Long = 0L
    @Volatile private var scoExternallyDropped: Boolean = false

    private var callback: VoicePerceptorCallback? = null
    var scoManager: BluetoothScoManager? = null
    var preferBluetoothMicProvider: () -> Boolean = { true }
    var wakeWordProvider: () -> String = { wakeWord }
    var isAwakeProvider: () -> Boolean = { false }
    var cloudAsrConfigProvider: (() -> Triple<String, String, String>?)? = null
    var hotwordsPromptProvider: (() -> String)? = null
    var onDiagnosticChanged: ((String) -> Unit)? = null

    override fun start(callback: VoicePerceptorCallback) {
        if (isRunning) return
        val hasAudioPermission = ContextCompat.checkSelfPermission(
            context, android.Manifest.permission.RECORD_AUDIO
        ) == PackageManager.PERMISSION_GRANTED
        if (!hasAudioPermission) {
            Log.w(TAG, "Cannot start OfflineJarvisPerceptor: RECORD_AUDIO not granted")
            onDiagnosticChanged?.invoke("未授予麦克风权限")
            callback.onError("缺少麦克风权限")
            return
        }
        this.callback = callback
        isRunning = true
        onDiagnosticChanged?.invoke("正在加载高精离线语音引擎...")
        startAudioCaptureLoop()
    }

    private fun ensureEnginesInitialized(): Boolean {
        if (sileroVad != null && offlineRecognizer != null) return true
        return try {
            val vadConfig = VadModelConfig(
                sileroVadModelConfig = SileroVadModelConfig(
                    model = "sherpa-onnx-zh/silero_vad.int8.onnx",
                    threshold = 0.42f,
                    minSilenceDuration = 1.15f,
                    minSpeechDuration = 0.22f,
                    windowSize = VAD_WINDOW_SAMPLES,
                    maxSpeechDuration = 24.0f
                ),
                sampleRate = SAMPLE_RATE,
                numThreads = 1,
                provider = "cpu",
                debug = false
            )
            val vad = Vad(context.assets, vadConfig)

            val offModel = OfflineModelConfig(
                paraformer = OfflineParaformerModelConfig(
                    model = "sherpa-onnx-zh/model.int8.onnx"
                ),
                tokens = "sherpa-onnx-zh/tokens.txt",
                numThreads = 4,
                debug = false,
                provider = "cpu",
                modelType = "paraformer"
            )
            val recConfig = OfflineRecognizerConfig(
                featConfig = FeatureConfig(sampleRate = SAMPLE_RATE, featureDim = 80, dither = 0f),
                modelConfig = offModel,
                decodingMethod = "greedy_search"
            )
            val recognizer = OfflineRecognizer(context.assets, recConfig)
            runSelfTestSample(recognizer)

            sileroVad = vad
            offlineRecognizer = recognizer
            Log.i(TAG, "Silero VAD + Paraformer offline recognizer initialized (WakeWord=\"${wakeWordProvider()}\")")
            true
        } catch (e: Throwable) {
            Log.e(TAG, "Failed to initialize Silero/Paraformer: ${e.message}", e)
            onDiagnosticChanged?.invoke("语音引擎加载失败: ${e.message ?: "unknown"}")
            false
        }
    }

    private fun startAudioCaptureLoop() {
        recordJob = scope.launch {
            if (!ensureEnginesInitialized()) {
                isRunning = false
                callback?.onError("sherpa_init_failed")
                return@launch
            }

            val vad = sileroVad ?: return@launch
            val recognizer = offlineRecognizer ?: return@launch

            val minBufSize = AudioRecord.getMinBufferSize(SAMPLE_RATE, CHANNEL_CONFIG, AUDIO_FORMAT)
            val bufferSize = maxOf(minBufSize, VAD_WINDOW_SAMPLES * 8)

            try {
                if (!isActive || !isRunning) return@launch
                scoExternallyDropped = false
                var activeBtDevice = if (preferBluetoothMicProvider()) scoManager?.findBluetoothInputDevice() else null
                val initialRecord = createConfiguredAudioRecord(activeBtDevice, bufferSize)
                synchronized(audioRecordLock) {
                    audioRecord = initialRecord
                }

                if (!isActive || !isRunning) {
                    safeReleaseAudioRecord()
                    return@launch
                }
                if (initialRecord?.state != AudioRecord.STATE_INITIALIZED) {
                    Log.e(TAG, "AudioRecord initialization failed")
                    onDiagnosticChanged?.invoke("录音硬件初始化失败")
                    callback?.onError("录音硬件初始化失败")
                    return@launch
                }

                initialRecord.startRecording()
                logAudioRouting(initialRecord, activeBtDevice)
                updateIdleDiagnostic(activeBtDevice != null)

                val frameBuffer = ShortArray(VAD_WINDOW_SAMPLES)
                var speechSegmentPending = false
                var wasInSpeech = false
                var wasInEchoGuard = false
                val speechSequence = AtomicLong(0L)
                val speechFrames = mutableListOf<FloatArray>()
                var speechSampleCount = 0
                var lastPartialDecodeAtMs = 0L
                var lastPartialSubmittedSamples = 0
                var partialDecodeJob: Job? = null
                var lastSpeechActiveAtMs = 0L
                var lastBtPollAtMs = SystemClock.elapsedRealtime()
                var hpPrevIn = 0f
                var hpPrevOut = 0f
                var preEmphPrev = 0f

                while (isActive && isRunning) {
                    val now = SystemClock.elapsedRealtime()
                    val coordState = JarvisCoordinator.state.value
                    val isBusy = coordState == JarvisState.SPEAKING ||
                        coordState == JarvisState.PROCESSING ||
                        coordState == JarvisState.EXECUTING
                    if (coordState == JarvisState.SPEAKING) {
                        lastSpeakingSeenAtMs = now
                    }
                    // 对话思考/执行/播报期间禁止拾音打断，并在播报后保留回声保护窗口
                    val inEchoGuard = isBusy || (now - lastSpeakingSeenAtMs) < POST_SPEAKING_ECHO_GUARD_MS

                    if (resetRequested) {
                        resetRequested = false
                        vad.clear()
                        wasInSpeech = false
                        speechSegmentPending = false
                        speechSequence.incrementAndGet()
                        speechFrames.clear()
                        speechSampleCount = 0
                        lastPartialSubmittedSamples = 0
                        lastSpeechActiveAtMs = 0L
                    }

                    // 思考/播报结束恢复待命后，按需重连蓝牙耳机麦克风通道并刷新诊断状态
                    if (wasInEchoGuard && !inEchoGuard) {
                        wasInEchoGuard = false
                        vad.clear()
                        wasInSpeech = false
                        speechSegmentPending = false
                        speechSequence.incrementAndGet()
                        speechFrames.clear()
                        speechSampleCount = 0
                        lastPartialSubmittedSamples = 0
                        lastSpeechActiveAtMs = 0L
                        val desiredBt = if (!scoExternallyDropped && preferBluetoothMicProvider()) scoManager?.findBluetoothInputDevice() else null
                        if (desiredBt != null && scoManager?.isScoActive != true) {
                            scoManager?.startChannel()
                            delay(150)
                            audioRecord?.preferredDevice = desiredBt
                            activeBtDevice = desiredBt
                            logAudioRouting(audioRecord, desiredBt)
                        }
                        updateIdleDiagnostic(activeBtDevice != null)
                    }

                    // 空闲期定期检查蓝牙耳机热插拔（若外部挂断 SCO 则立即切回手机麦），自动在耳机麦/手机麦间无缝切换
                    val needImmediateScoFallback = scoExternallyDropped && activeBtDevice != null
                    if (needImmediateScoFallback || (!wasInSpeech && !speechSegmentPending && !inEchoGuard && (now - lastBtPollAtMs) >= BT_POLL_INTERVAL_MS)) {
                        lastBtPollAtMs = now
                        val btInput = if (preferBluetoothMicProvider()) scoManager?.findBluetoothInputDevice() else null
                        if (btInput == null) {
                            // 耳机已断开后重置外部挂断标记，下次重连可重新使用耳机通道
                            scoExternallyDropped = false
                        }
                        val desiredBt = if (scoExternallyDropped) null else btInput
                        if (desiredBt?.id != activeBtDevice?.id) {
                            Log.i(TAG, "Audio input device changed: ${activeBtDevice?.productName} -> ${desiredBt?.productName}")
                            safeReleaseAudioRecord()
                            if (desiredBt == null) {
                                scoManager?.stopChannel()
                            }
                            activeBtDevice = desiredBt
                            val newRecord = createConfiguredAudioRecord(activeBtDevice, bufferSize)
                            synchronized(audioRecordLock) {
                                audioRecord = newRecord
                            }
                            if (isActive && isRunning && newRecord?.state == AudioRecord.STATE_INITIALIZED) {
                                newRecord.startRecording()
                                logAudioRouting(newRecord, activeBtDevice)
                                updateIdleDiagnostic(activeBtDevice != null)
                            }
                            vad.clear()
                        }
                    }

                    val record = synchronized(audioRecordLock) { audioRecord } ?: break
                    if (record.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
                        try {
                            record.startRecording()
                        } catch (_: Exception) {
                        }
                    }

                    val readCount = readExactSamples(record, frameBuffer)
                    if (readCount < VAD_WINDOW_SAMPLES) {
                        delay(15)
                        continue
                    }

                    if (inEchoGuard) {
                        wasInEchoGuard = true
                        if (wasInSpeech || speechSegmentPending || !vad.empty()) {
                            vad.clear()
                            wasInSpeech = false
                            speechSegmentPending = false
                            speechSequence.incrementAndGet()
                            speechFrames.clear()
                            speechSampleCount = 0
                            lastPartialSubmittedSamples = 0
                            lastSpeechActiveAtMs = 0L
                        }
                        continue
                    }

                    val gain = if (activeBtDevice != null) BT_MIC_GAIN else 1.0f
                    val isBt = activeBtDevice != null
                    val floatSamples = FloatArray(VAD_WINDOW_SAMPLES) { idx ->
                        val rawX = (frameBuffer[idx] / 32768.0f) * gain
                        // 1. 高通 DC 去偏置与低频嗡鸣滤波
                        val hp = rawX - hpPrevIn + 0.995f * hpPrevOut
                        hpPrevIn = rawX
                        hpPrevOut = hp
                        // 2. 蓝牙 HFP/SCO 窄带辅音预加重补偿
                        val outSample = if (isBt) {
                            val pre = hp - 0.35f * preEmphPrev
                            preEmphPrev = hp
                            hp * 0.72f + pre * 0.28f
                        } else {
                            hp
                        }
                        outSample.coerceIn(-0.99f, 0.99f)
                    }

                    vad.acceptWaveform(floatSamples)
                    val speechActiveNow = vad.isSpeechDetected()
                    if (speechActiveNow) {
                        lastSpeechActiveAtMs = now
                        if (!wasInSpeech) {
                            wasInSpeech = true
                            speechSegmentPending = true
                            if (speechFrames.isEmpty()) {
                                speechSequence.incrementAndGet()
                                speechSampleCount = 0
                                lastPartialDecodeAtMs = 0L
                                lastPartialSubmittedSamples = 0
                            }
                            callback?.onSpeechStart()
                        }
                    } else if (wasInSpeech && now - lastSpeechActiveAtMs >= PARTIAL_DECODE_TRAILING_AUDIO_MS) {
                        // Ignore short word pauses so interim decoding keeps the whole utterance as context.
                        wasInSpeech = false
                    }

                    val shouldAppendSpeechFrame = speechActiveNow ||
                        (speechFrames.isNotEmpty() && now - lastSpeechActiveAtMs <= PARTIAL_DECODE_TRAILING_AUDIO_MS)
                    if (shouldAppendSpeechFrame) {
                        speechFrames.add(floatSamples.copyOf())
                        speechSampleCount += floatSamples.size
                    }

                    if (speechFrames.isNotEmpty() && isAwakeProvider()) {
                        val canDecodePartial = speechSampleCount >= PARTIAL_DECODE_MIN_SAMPLES &&
                            speechSampleCount - lastPartialSubmittedSamples >= PARTIAL_DECODE_NEW_SAMPLES &&
                            now - lastPartialDecodeAtMs >= PARTIAL_DECODE_INTERVAL_MS &&
                            partialDecodeJob?.isActive != true
                        if (canDecodePartial) {
                            val audioSnapshot = flattenSpeechFrames(speechFrames, speechSampleCount)
                            val sequence = speechSequence.get()
                            lastPartialDecodeAtMs = now
                            lastPartialSubmittedSamples = speechSampleCount
                            partialDecodeJob = launch(Dispatchers.IO) {
                                finalDecodeMutex.withLock {
                                    if (!isRunning || speechSequence.get() != sequence) return@withLock
                                    val rawPartial = decodeAudioSamples(recognizer, conditionAudioSegment(audioSnapshot))
                                    val partialText = JarvisSpeechCorrector.correct(rawPartial, isFinal = false).correctedText
                                    if (partialText.isNotBlank() && isRunning && speechSequence.get() == sequence) {
                                        callback?.onSpeechRecognized(partialText, isFinal = false)
                                    }
                                }
                            }
                        }
                    }

                    while (!vad.empty()) {
                        val segment = vad.front()
                        vad.pop()
                        speechSegmentPending = false
                        speechSequence.incrementAndGet()
                        speechFrames.clear()
                        speechSampleCount = 0
                        wasInSpeech = false
                        lastSpeechActiveAtMs = 0L
                        val samples = segment.samples
                        val durationSec = samples.size / SAMPLE_RATE.toFloat()
                        if (samples.size < SAMPLE_RATE / 5) {
                            // 过滤低于 200ms 的极短杂音
                            continue
                        }
                        val samplesCopy = samples.copyOf()
                        val routed = record.routedDevice
                        val isBtNow = routed?.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                            routed?.type == AudioDeviceInfo.TYPE_BLE_HEADSET
                        val awakeNow = isAwakeProvider()
                        launch(Dispatchers.IO) {
                            finalDecodeMutex.withLock {
                                if (!isRunning || !speakerGuard.check(samplesCopy, isBtNow) { onSpeakerEnrollment?.invoke(it) }) {
                                    return@withLock
                                }
                                val decodeT0 = SystemClock.elapsedRealtime()
                                val conditioned = conditionAudioSegment(samplesCopy)
                                val cloudCfg = if (awakeNow) cloudAsrConfigProvider?.invoke() else null
                                var usedCloud = false
                                var rawFinal = ""
                                if (cloudCfg != null && cloudCfg.third.isNotBlank()) {
                                    val hotwords = hotwordsPromptProvider?.invoke().orEmpty()
                                    val cloudRes = CloudAsrClient.transcribe(
                                        baseUrl = cloudCfg.first,
                                        model = cloudCfg.second,
                                        apiKey = cloudCfg.third,
                                        samples = conditioned,
                                        sampleRate = SAMPLE_RATE,
                                        hotwordsPrompt = hotwords
                                    )
                                    if (cloudRes.isSuccess) {
                                        rawFinal = cloudRes.getOrNull().orEmpty()
                                        usedCloud = rawFinal.isNotBlank()
                                    } else {
                                        Log.w(TAG, "Cloud ASR fallback to Paraformer: ${cloudRes.exceptionOrNull()?.message}")
                                    }
                                }
                                if (!usedCloud) {
                                    rawFinal = decodeAudioSamples(recognizer, conditioned)
                                }

                                val correction = JarvisSpeechCorrector.correct(rawFinal, isFinal = true)
                                val finalText = correction.correctedText
                                val decodeMs = SystemClock.elapsedRealtime() - decodeT0
                                val engineLabel = if (usedCloud) "CloudASR" else "Paraformer"

                                Log.i(TAG, "$engineLabel decoded ${"%.2f".format(durationSec)}s of audio in ${decodeMs}ms")
                                if (finalText.isNotBlank()) {
                                    onDiagnosticChanged?.invoke("已完成语音识别")
                                    if (isActive && isRunning) callback?.onSpeechRecognized(finalText, isFinal = true)
                                } else {
                                    updateIdleDiagnostic(isBtNow)
                                    callback?.onError("empty_result")
                                }
                            }
                        }
                    }

                }
            } catch (_: kotlinx.coroutines.CancellationException) {
                Log.d(TAG, "Audio capture loop cancelled")
            } catch (e: SecurityException) {
                Log.e(TAG, "RECORD_AUDIO permission missing: ${e.message}")
                onDiagnosticChanged?.invoke("缺少麦克风权限")
                callback?.onError("缺少麦克风权限")
            } catch (e: Exception) {
                Log.e(TAG, "Error in audio capture loop: ${e.message}", e)
                onDiagnosticChanged?.invoke("拾音异常: ${e.message}")
            } finally {
                isRunning = false
                safeReleaseAudioRecord()
                scoManager?.stopChannel()
            }
        }
    }

    private fun readExactSamples(record: AudioRecord, dst: ShortArray): Int {
        var offset = 0
        while (offset < dst.size && isRunning) {
            val n = record.read(dst, offset, dst.size - offset)
            if (n <= 0) return offset
            offset += n
        }
        return offset
    }

    /**
     * 外部手动唤醒触发点（如测试按钮或耳机物理按键触发）
     */
    fun triggerWakeWordDetected() {
        val currentWake = wakeWordProvider().ifBlank { "贾维斯" }
        Log.i(TAG, "Manual wake triggered (WakeWord=\"$currentWake\")")
        callback?.onWakeWordDetected(currentWake)
    }

    /**
     * 对话激活窗口内免唤醒词再次开启识别（Silero VAD 常驻连续监听，仅通知状态进入 LISTENING）
     */
    fun openCommandWindow() {
        val currentWake = wakeWordProvider().ifBlank { "贾维斯" }
        Log.d(TAG, "Command follow-up listening window ready (WakeWord=\"$currentWake\")")
        callback?.onListeningWindowOpened()
    }

    fun cancelListening() {
        resetRequested = true
    }

    fun returnToWakeListening() {
        resetRequested = true
        updateIdleDiagnostic(!scoExternallyDropped && preferBluetoothMicProvider() && scoManager?.findBluetoothInputDevice() != null)
    }

    /**
     * 当蓝牙耳机外部挂断或 SCO 被系统断开时，立刻释放已阻塞的 SCO 录音句柄并平滑回落到手机麦，
     * 防止 AudioRecord 卡死导致系统长时间停留在 MODE_IN_COMMUNICATION。
     */
    fun onScoExternallyDisconnected() {
        scoExternallyDropped = true
        synchronized(audioRecordLock) {
            runCatching { audioRecord?.stop() }
        }
    }

    private suspend fun createConfiguredAudioRecord(btInput: AudioDeviceInfo?, bufferSize: Int): AudioRecord? {
        if (!isRunning) return null
        if (btInput != null) {
            scoManager?.startChannel()
            delay(150)
            if (!isRunning) {
                scoManager?.stopChannel()
                return null
            }
        }
        val source = if (btInput != null) {
            MediaRecorder.AudioSource.VOICE_COMMUNICATION
        } else {
            MediaRecorder.AudioSource.VOICE_RECOGNITION
        }
        return AudioRecord(source, SAMPLE_RATE, CHANNEL_CONFIG, AUDIO_FORMAT, bufferSize).apply {
            if (btInput != null && state == AudioRecord.STATE_INITIALIZED) {
                preferredDevice = btInput
            }
        }
    }

    private fun logAudioRouting(record: AudioRecord?, targetBt: AudioDeviceInfo?) {
        val routed = runCatching { record?.routedDevice }.getOrNull()
        Log.i(
            TAG,
            "AudioRecord route: targetBt=${targetBt?.productName}(type=${targetBt?.type}), actualRouted=${routed?.productName}(type=${routed?.type})"
        )
    }

    private fun updateIdleDiagnostic(usingBluetoothMic: Boolean) {
        val currentWake = wakeWordProvider().ifBlank { "贾维斯" }
        val micLabel = if (usingBluetoothMic) "蓝牙耳机麦 · Paraformer" else "手机麦克风 · Paraformer"
        onDiagnosticChanged?.invoke("监听唤醒中 ($micLabel · 唤醒词: $currentWake)")
    }

    private fun runSelfTestSample(recognizer: OfflineRecognizer) {
        try {
            val bytes = context.assets.open("sherpa-onnx-zh/0.wav").use { it.readBytes() }
            if (bytes.size <= 44) return
            val sampleCount = (bytes.size - 44) / 2
            val floats = FloatArray(sampleCount) { i ->
                val lo = bytes[44 + i * 2].toInt() and 0xFF
                val hi = bytes[44 + i * 2 + 1].toInt()
                ((hi shl 8) or lo).toShort() / 32768.0f
            }
            val testStream = recognizer.createStream()
            testStream.acceptWaveform(floats, SAMPLE_RATE)
            recognizer.decode(testStream)
            val resultText = normalizeRecognizedText(recognizer.getResult(testStream).text)
            testStream.release()
            Log.i(TAG, "Paraformer self-test 0.wav -> \"$resultText\"")
        } catch (e: Throwable) {
            Log.w(TAG, "Paraformer self-test skipped/failed: ${e.message}")
        }
    }

    private fun conditionAudioSegment(samples: FloatArray): FloatArray {
        if (samples.isEmpty()) return samples
        var sumSq = 0.0
        for (s in samples) {
            sumSq += s * s
        }
        val rms = sqrt(sumSq / samples.size).toFloat()
        if (rms < 0.003f || rms >= 0.135f) return samples
        val agcGain = (0.145f / rms).coerceIn(1.0f, 3.6f)
        return FloatArray(samples.size) { i ->
            kotlin.math.tanh((samples[i] * agcGain).toDouble()).toFloat()
        }
    }

    private fun decodeAudioSamples(recognizer: OfflineRecognizer, samples: FloatArray): String {
        return synchronized(decoderLock) {
            val stream = recognizer.createStream()
            try {
                stream.acceptWaveform(samples, SAMPLE_RATE)
                recognizer.decode(stream)
                normalizeRecognizedText(recognizer.getResult(stream).text)
            } finally {
                stream.release()
            }
        }
    }

    private fun flattenSpeechFrames(frames: List<FloatArray>, sampleCount: Int): FloatArray {
        val samples = FloatArray(sampleCount)
        var offset = 0
        for (frame in frames) {
            val length = minOf(frame.size, samples.size - offset)
            if (length <= 0) break
            frame.copyInto(samples, destinationOffset = offset, endIndex = length)
            offset += length
        }
        return if (offset == samples.size) samples else samples.copyOf(offset)
    }

    private fun normalizeRecognizedText(raw: String): String {
        return raw.trim()
            .replace(Regex("""(?<=[\u4e00-\u9fa5])\s+(?=[\u4e00-\u9fa5])"""), "")
            .replace(Regex("""\s+"""), " ")
    }

    private fun safeReleaseAudioRecord() {
        synchronized(audioRecordLock) {
            try {
                audioRecord?.stop()
                audioRecord?.release()
            } catch (e: Exception) {
                Log.w(TAG, "Error releasing AudioRecord: ${e.message}")
            }
            audioRecord = null
        }
    }

    override fun stop() {
        isRunning = false
        resetRequested = false
        recordJob?.cancel()
        recordJob = null
        safeReleaseAudioRecord()
        scoManager?.stopChannel()
    }

    override fun release() {
        val previousCapture = recordJob
        stop()
        callback = null
        scope.launch {
            previousCapture?.join()
            runCatching { sileroVad?.release() }
            runCatching { offlineRecognizer?.release() }
            sileroVad = null
            offlineRecognizer = null
            speakerGuard.release()
        }
    }
}
