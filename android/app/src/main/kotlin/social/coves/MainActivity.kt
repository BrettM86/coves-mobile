package social.coves

import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ResolveInfo
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.view.View
import android.view.WindowInsets
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs.BackgroundMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterShellArgs
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference

class MainActivity : FlutterActivity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        // Flutter reads the intent's data as the initial route in onCreate.
        dropUnacceptedLink(intent)
        super.onCreate(savedInstanceState)
        live = WeakReference(this)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            // Android dispatches the target visibility before animating the
            // inset. Observe the parent so FlutterView keeps its own listener.
            val channel = MethodChannel(
                flutterEngine!!.dartExecutor.binaryMessenger, "social.coves/ime"
            )
            // A hide before the first composer opens must never be replayed.
            channel.resizeChannelBuffer(0)
            channel.setWarnsOnChannelOverflow(false)
            var visible = false
            findViewById<View>(android.R.id.content).setOnApplyWindowInsetsListener { view, insets ->
                val showing = insets.isVisible(WindowInsets.Type.ime())
                if (visible && !showing && view.hasWindowFocus()) {
                    channel.invokeMethod("hiding", null)
                }
                visible = showing
                view.onApplyWindowInsets(insets)
            }
        }
    }

    override fun onResume() {
        super.onResume()
        live = WeakReference(this)
    }

    override fun onNewIntent(intent: Intent) {
        dropUnacceptedLink(intent)
        super.onNewIntent(intent)
    }

    override fun onDestroy() {
        if (live?.get() === this) {
            live = null
        }
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, BROWSER_CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "openInBrowser") {
                    openInBrowser(call.argument<String>("url"), result)
                } else {
                    result.notImplemented()
                }
            }
    }

    // FlutterActivity reads these from launch-intent extras ("route",
    // "cached_engine_id", "cached_engine_group_id", "dart_entrypoint",
    // "dart_entrypoint_args", "background_mode"). Since MainActivity is
    // exported, any app could set them: "route" would bypass the link check
    // in dropUnacceptedLink, and unknown engine ids or background modes
    // crash the process. Fixed values make the initial route come only from
    // the checked intent data.
    override fun getInitialRoute(): String? = null

    override fun getCachedEngineId(): String? = null

    override fun getCachedEngineGroupId(): String? = null

    override fun getDartEntrypointFunctionName(): String = "main"

    override fun getDartEntrypointArgs(): List<String>? = null

    override fun getBackgroundMode(): BackgroundMode = BackgroundMode.opaque

    // FlutterActivity keeps its engine alive after the activity is destroyed
    // when the launch intent sets "destroy_engine_with_activity" to false,
    // which would leave an orphaned isolate running beside the next one.
    // MainActivity always creates its own engine, so it always destroys it.
    override fun shouldDestroyEngineWithHost(): Boolean = true

    // FlutterActivity also turns launch-intent extras into engine flags
    // (renderer, profiling, tracing). Release builds take none from outside;
    // debug and profile keep them because flutter run and the profile-mode
    // perf harness pass flags this way.
    @Suppress("DEPRECATION")
    override fun getFlutterShellArgs(): FlutterShellArgs =
        if (BuildConfig.BUILD_TYPE == "release") {
            FlutterShellArgs(emptyArray<String>())
        } else {
            super.getFlutterShellArgs()
        }

    /**
     * Hands [uri] to this activity's running engine as a new route, as
     * onNewIntent would, without starting or reordering any activity.
     * Returns false when the engine is gone.
     */
    fun deliverLink(uri: Uri): Boolean {
        if (isFinishing || isDestroyed) {
            return false
        }
        val engine = flutterEngine ?: return false
        engine.navigationChannel.pushRouteInformation(uri.toString())
        return true
    }

    // MainActivity is exported, so an explicit intent can carry any data.
    // Flutter turns that data into a route; a location with no scheme (for
    // example "/settings") would reach go_router as a raw app route, which
    // release builds must never open from outside.
    private fun dropUnacceptedLink(intent: Intent?) {
        val data = intent?.data ?: return
        if (!isAcceptedLink(data)) {
            intent.data = null
        }
    }

    // url_launcher's ACTION_VIEW can resolve back to this app's own https
    // claim, so the unsupported-path fallback would loop. The intent is
    // targeted at a browser package instead.
    private fun openInBrowser(url: String?, result: MethodChannel.Result) {
        val uri = url?.let(Uri::parse)
        if (uri == null || !uri.scheme.equals("https", ignoreCase = true) || uri.host.isNullOrEmpty()) {
            result.error("invalid_url", "Only https URLs open in the browser", null)
            return
        }
        val browser = browserPackage()
        if (browser == null) {
            result.error("no_browser", "No browser is installed", null)
            return
        }
        val intent = Intent(Intent.ACTION_VIEW, uri)
            .addCategory(Intent.CATEGORY_BROWSABLE)
            .setPackage(browser)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            startActivity(intent)
            result.success(true)
        } catch (e: ActivityNotFoundException) {
            result.error("no_browser", "The browser could not be opened", null)
        }
    }

    /**
     * The default browser, or else any browser, other than this app. Probes
     * with a URL on a reserved host that no app claims, so only browsers
     * match it.
     */
    private fun browserPackage(): String? {
        val probe = Intent(Intent.ACTION_VIEW, Uri.parse("https://example.invalid/"))
            .addCategory(Intent.CATEGORY_BROWSABLE)
        val browsers = queryActivities(probe)
            .map { it.activityInfo.packageName }
            .filter { it != packageName }
            .distinct()
        // With no default set this resolves to the system chooser, which is
        // not in the list.
        val default = resolveDefault(probe)?.activityInfo?.packageName
        return default?.takeIf { it in browsers } ?: browsers.firstOrNull()
    }

    // MATCH_DEFAULT_ONLY keeps only activities a package-targeted
    // startActivity can launch; MATCH_ALL stops it narrowing web intents to
    // the default handler alone.
    private fun queryActivities(intent: Intent): List<ResolveInfo> {
        val flags = PackageManager.MATCH_DEFAULT_ONLY or PackageManager.MATCH_ALL
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.queryIntentActivities(intent, PackageManager.ResolveInfoFlags.of(flags.toLong()))
        } else {
            @Suppress("DEPRECATION")
            packageManager.queryIntentActivities(intent, flags)
        }
    }

    private fun resolveDefault(intent: Intent) =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.resolveActivity(
                intent,
                PackageManager.ResolveInfoFlags.of(PackageManager.MATCH_DEFAULT_ONLY.toLong()),
            )
        } else {
            @Suppress("DEPRECATION")
            packageManager.resolveActivity(intent, PackageManager.MATCH_DEFAULT_ONLY)
        }

    companion object {
        private const val BROWSER_CHANNEL = "social.coves/browser"
        private const val CUSTOM_SCHEME = "social.coves"

        /** The MainActivity whose engine is running, if any. */
        private var live: WeakReference<MainActivity>? = null

        fun liveInstance(): MainActivity? =
            live?.get()?.takeIf { !it.isFinishing && !it.isDestroyed }

        /**
         * Whether [uri] is a link the app routes: the custom scheme, or the
         * flavor's configured https web origin (none in the dev flavor).
         *
         * The custom scheme must match exactly and its path must have no "."
         * or ".." segment. Dart's Uri.parse lowercases the scheme and removes
         * dot segments, so "SOCIAL.COVES:/callback" or
         * "social.coves:/x/../callback" would reach the router as the sign-in
         * callback, which OAuthCallbackActivity (deciding on the raw form)
         * forwarded as a content link.
         */
        fun isAcceptedLink(uri: Uri): Boolean {
            val scheme = uri.scheme ?: return false
            if (scheme == CUSTOM_SCHEME) {
                return uri.pathSegments.none { it == "." || it == ".." }
            }
            if (BuildConfig.WEB_LINK_ORIGIN.isEmpty() || !uri.userInfo.isNullOrEmpty()) {
                return false
            }
            val origin = Uri.parse(BuildConfig.WEB_LINK_ORIGIN)
            return scheme.equals(origin.scheme, ignoreCase = true) &&
                uri.host.equals(origin.host, ignoreCase = true) &&
                effectivePort(uri) == effectivePort(origin)
        }

        // Uri.getPort is -1 when the URI names no port; https means 443.
        private fun effectivePort(uri: Uri): Int =
            if (uri.port == -1 && uri.scheme.equals("https", ignoreCase = true)) 443 else uri.port
    }
}
