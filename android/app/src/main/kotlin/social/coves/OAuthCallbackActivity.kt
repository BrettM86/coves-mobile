package social.coves

import android.app.Activity
import android.app.ActivityManager
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import com.linusu.flutter_web_auth_2.AuthenticationManagementActivity
import com.linusu.flutter_web_auth_2.FlutterWebAuth2Plugin

/**
 * Receives every link the OS delivers to the app: the social.coves:/callback
 * OAuth redirect, in place of flutter_web_auth_2's CallbackActivity, and
 * content links (other social.coves: URIs and, in the prod flavor, claimed
 * https://coves.social pages).
 *
 * Content links never touch the pending sign-in; see [forwardLink].
 *
 * With an empty taskAffinity this activity runs in its own task. When the
 * browser has no Auth Tab support (Firefox), sign-in runs in a plain Custom
 * Tab inside the app's task, and the plugin's CallbackActivity starts its
 * return intent from its own task, so the tab is never cleared and stays on
 * top of the app. This activity sends the return intent into the app task
 * that holds AuthenticationManagementActivity, which clears the tab and
 * finishes back to the app.
 *
 * Mirrors CallbackActivity.returnToAuthTask from flutter_web_auth_2 6.0.0
 * (MIT License, Copyright (c) 2019 Linus Unnebäck), which needs AGP 9. After
 * upgrading, only the return-to-auth-task mirroring can be simplified; this
 * class must stay, because it also forwards content links.
 */
class OAuthCallbackActivity : Activity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val url = intent?.data
        if (url != null && !isSignInCallback(url)) {
            forwardLink(url)
            finish()
            return
        }

        val scheme = url?.scheme
        if (scheme != null) {
            FlutterWebAuth2Plugin.callbacks.remove(scheme)?.success(url.toString())
        }

        val returnIntent = AuthenticationManagementActivity.createResponseHandlingIntent(this)
        // An AppTask throws IllegalArgumentException once its task is gone,
        // which can happen between listing the tasks and using one.
        val returnedToAuthTask = try {
            findAuthTask()?.startActivity(this, returnIntent, null) != null
        } catch (e: IllegalArgumentException) {
            false
        }
        if (!returnedToAuthTask) {
            startActivity(returnIntent)
        }
        finish()
    }

    private fun isSignInCallback(uri: Uri): Boolean =
        uri.scheme == CUSTOM_SCHEME && uri.authority == null && uri.path == "/callback"

    /**
     * Hands a content link to the running app without restarting
     * MainActivity.
     *
     * Restarting MainActivity with CLEAR_TOP or singleTask would destroy the
     * sign-in activity or Custom Tab above it and cancel a pending sign-in,
     * and with the empty taskAffinity a plain VIEW intent would start a
     * second MainActivity with its own signed-out engine. So the link goes
     * straight to the live engine as a new route (the Dart router holds it
     * while a sign-in is in progress), and the app's task is brought to the
     * front unchanged: MainActivity when nothing is on top of it, otherwise
     * the sign-in tab, which is left alone. When no engine is running, or
     * its task is gone before it can be brought forward, the link starts
     * MainActivity in a new task, as a cold start.
     */
    private fun forwardLink(uri: Uri) {
        if (!MainActivity.isAcceptedLink(uri)) {
            return
        }
        val main = MainActivity.liveInstance()
        if (main != null && main.deliverLink(uri) && moveTaskToFront(main.taskId)) {
            return
        }
        startActivity(
            Intent(Intent.ACTION_VIEW, uri, this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
    }

    /** Returns false when the task with [id] is gone. */
    private fun moveTaskToFront(id: Int): Boolean =
        // An AppTask throws IllegalArgumentException once its task is gone,
        // which can happen between listing the tasks and using one.
        try {
            // Each task is checked on its own, so an unrelated task that is
            // already gone cannot hide the target and cause a second open.
            val task = getSystemService(ActivityManager::class.java)?.appTasks?.firstOrNull { task ->
                runCatching { task.taskInfo.id() == id }.getOrDefault(false)
            }
            task?.moveToFront()
            task != null
        } catch (e: IllegalArgumentException) {
            false
        }

    // AuthenticationManagementActivity uses the standard launch mode, so it
    // sits in the task of MainActivity, which started it.
    private fun findAuthTask(): ActivityManager.AppTask? =
        getSystemService(ActivityManager::class.java)?.appTasks?.firstOrNull { task ->
            val info = task.taskInfo
            info.id() != taskId &&
                info.baseActivity?.className == MainActivity::class.java.name
        }

    private fun ActivityManager.RecentTaskInfo.id(): Int =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            taskId
        } else {
            @Suppress("DEPRECATION")
            persistentId
        }

    private companion object {
        const val CUSTOM_SCHEME = "social.coves"
    }
}
