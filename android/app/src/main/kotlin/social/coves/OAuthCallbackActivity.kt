package social.coves

import android.app.Activity
import android.app.ActivityManager
import android.content.Intent
import android.os.Build
import android.os.Bundle
import com.linusu.flutter_web_auth_2.AuthenticationManagementActivity
import com.linusu.flutter_web_auth_2.FlutterWebAuth2Plugin

/**
 * Receives the social.coves:/callback OAuth redirect in place of
 * flutter_web_auth_2's CallbackActivity.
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
 * (MIT License, Copyright (c) 2019 Linus Unnebäck), which needs AGP 9. Drop this class and point the manifest back at
 * the plugin's CallbackActivity after upgrading.
 */
class OAuthCallbackActivity : Activity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val url = intent?.data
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
}
