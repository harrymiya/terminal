package dev.remote.terminal.update

import android.content.Context
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

data class AppUpdateState(
    val checking: Boolean = false,
    val downloading: Boolean = false,
    val progress: Int = 0,
    val offer: AppUpdate? = null,
    val downloadedFile: java.io.File? = null,
    val message: String = "",
    val error: String? = null,
)

/** Shared update lifecycle for Settings UI and Jarvis controls. */
object AppUpdateController {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val mutableState = MutableStateFlow(AppUpdateState())
    val state: StateFlow<AppUpdateState> = mutableState.asStateFlow()
    private var operation: Job? = null

    fun check(context: Context) {
        if (mutableState.value.checking || mutableState.value.downloading) return
        mutableState.value = mutableState.value.copy(checking = true, error = null, message = "正在检查版本")
        operation = scope.launch {
            AppUpdateClient.checkForUpdate(context.applicationContext, forceCheck = true)
                .onSuccess { update ->
                    mutableState.value = mutableState.value.copy(
                        checking = false,
                        offer = update,
                        downloadedFile = null,
                        message = update?.let { "发现新版本 ${it.versionName}" } ?: "当前已是最新版本",
                        error = null,
                    )
                }
                .onFailure { error ->
                    mutableState.value = mutableState.value.copy(checking = false, message = "版本检查失败", error = error.message)
                }
        }
    }

    fun download(context: Context, update: AppUpdate? = mutableState.value.offer) {
        val target = update ?: return
        if (mutableState.value.downloading) return
        mutableState.value = mutableState.value.copy(
            offer = target, downloading = true, progress = 0, error = null,
            downloadedFile = null, message = "正在下载 ${target.versionName}",
        )
        operation = scope.launch {
            val result = AppUpdateClient.download(context.applicationContext, target) { progress ->
                mutableState.value = mutableState.value.copy(progress = progress)
            }
            result.onSuccess { file ->
                mutableState.value = mutableState.value.copy(
                    downloading = false, progress = 100, downloadedFile = file,
                    message = "${target.versionName} 已下载并通过校验", error = null,
                )
            }.onFailure { error ->
                val cancelled = error is CancellationException || !operation?.isActive.orFalse()
                mutableState.value = mutableState.value.copy(
                    downloading = false,
                    message = if (cancelled) "下载已暂停，可继续下载" else "下载失败，可继续下载",
                    error = if (cancelled) null else error.message,
                )
            }
        }
    }

    fun cancelDownload() {
        if (!mutableState.value.downloading) return
        AppUpdateClient.cancelDownload()
        operation?.cancel()
        mutableState.value = mutableState.value.copy(
            downloading = false, message = "下载已暂停，可继续下载", error = null,
        )
    }

    private fun Boolean?.orFalse(): Boolean = this ?: false
}
